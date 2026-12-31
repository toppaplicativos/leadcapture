import { createHash, randomUUID } from "crypto";
import { getPool } from "../config/database";

export type OrgScope = { userId: string; brandId: string };
type Db = Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type AccessArea = "administrative" | "stock";
export const mobTabs = ["overview", "dispatch", "settings", "couriers", "fleet", "deliveries", "map", "finance"] as const;
export type MobTab = typeof mobTabs[number];
export class OrgOperationsError extends Error {
  constructor(public code: string, public status = 400) { super(code); }
}
const err = (code: string, status = 400): never => { throw new OrgOperationsError(code, status); };
const scope = (s: OrgScope) => [s.userId, s.brandId];
const id = (v: unknown): v is string => typeof v === "string" && /^[a-zA-Z0-9_-]{1,64}$/.test(v);
const key = (v: unknown): v is string => typeof v === "string" && /^[a-f0-9]{64}$/.test(v);
const revision = (values: unknown) => createHash("sha256").update(JSON.stringify(values)).digest("hex");
const json = (v: any): any => typeof v === "string" ? JSON.parse(v) : v;
const flag = (v:unknown):boolean|null => typeof v==="boolean"?v:null;
const money = (v: any): number | null => v == null || v === "" || !Number.isFinite(Number(v)) ? null : Number(v);
const own = (s: OrgScope, row: any) => row.user_id === s.userId || row.actor_id === s.userId;
const protectedUser = (row: any) => row.is_super_admin === true || !["staff"].includes(String(row.account_kind || "")) || !["manager", "operator", "staff"].includes(String(row.user_role || ""));
const allowedAccess = (s: OrgScope, row: any) => !own(s,row) && !protectedUser(row);
const activeStatus = "status NOT IN ('delivered','cancelled')";
const maxResults = 100;
const q = async (db: Db, query: string, params: any[] = []) => (await db.query<any[]>(query, params))[0];
const toDate = (v: any) => v instanceof Date ? v.toISOString() : String(v || "");
const receiptFields = "owner_user_id,brand_id,operation_id,fingerprint,result";
function checkedPage(page: unknown): number {
  if (typeof page !== "number" || !Number.isInteger(page) || page < 1 || page > 1000) err("invalid_page");
  return Number(page);
}

function adminRow(s: OrgScope, r: any) {
  return { id: String(r.user_id), name: String(r.user_name || "Usuário"), email: String(r.user_email || ""), role_name: String(r.role_name || "Perfil"), role_slug: String(r.role_slug || ""), blocked: r.is_blocked === true, manageable: allowedAccess(s,r), revision: revision([r.assignment_id,r.user_id,r.role_id,r.is_blocked,r.updated_epoch]), updated_at: toDate(r.updated_at) };
}
function stockRow(s: OrgScope, r: any) {
  return { id: String(r.id), name: String(r.manager_name || "Gestor"), email: String(r.email || ""), role_name: "Gestor de estoque", blocked: r.is_active !== true, manageable: allowedAccess(s,r), revision: revision([r.id,r.user_id,r.is_active,r.updated_epoch]), updated_at: toDate(r.updated_at) };
}
const adminSelect = `SELECT a.id AS assignment_id,a.user_id,a.role_id,a.is_blocked,a.updated_at,extract(epoch from a.updated_at)::text AS updated_epoch,
  u.name AS user_name,u.email AS user_email,u.account_kind,u.role AS user_role,u.is_super_admin,r.name AS role_name,r.slug AS role_slug
  FROM user_brand_roles a JOIN users u ON u.id=a.user_id JOIN roles r ON r.id=a.role_id AND r.brand_id=a.brand_id
  WHERE a.brand_id=?`;
const stockSelect = `SELECT c.id,c.manager_user_id AS user_id,c.email,c.is_active,c.updated_at,extract(epoch from c.updated_at)::text AS updated_epoch,
  u.name AS manager_name,u.account_kind,u.role AS user_role,u.is_super_admin
  FROM stock_app_credentials c JOIN users u ON u.id=c.manager_user_id
  WHERE c.owner_user_id=? AND c.brand_id=? AND c.credential_type='estoque'`;

function publicSettings(raw: any) {
  if (!raw) return null;
  const p = json(raw.pricing_config_json) || {};
  const pricing: Record<string,unknown> = {};
  for (const k of ["fixed_fee","free_above","base_fee","per_km","free_km","min_fee","max_fee","min_order"]) {
    const value = money(p[k]); if (value !== null && value >= 0) pricing[k] = value;
  }
  if (Array.isArray(p.bands)&&p.bands.length<=50&&p.bands.every((x:any)=>money(x?.up_to_km)!==null&&money(x?.fee)!==null&&Number(x.up_to_km)>=0&&Number(x.fee)>=0)) pricing.bands=p.bands.map((b:any)=>({up_to_km:Number(b.up_to_km),fee:Number(b.fee)}));
  const modes=json(raw.modes_json)||{};
  return { enabled: raw.enabled===true, operation_name: raw.operation_name, contact_phone: raw.contact_phone, revision: revision(raw), logistics_manager_name: raw.logistics_manager_name, default_origin_address: raw.default_origin_address,
    prep_time_minutes: money(raw.prep_time_minutes), max_radius_km: money(raw.max_radius_km), distribution_mode:raw.distribution_mode,
    max_concurrent_per_courier:money(raw.max_concurrent_per_courier), pricing_model:raw.pricing_model, pricing,
    own: flag(modes.own), pickup:flag(modes.pickup), third_party:flag(modes.third_party),
    show_courier_location_to_customer:flag(raw.show_courier_location_to_customer),
    proof_mode:raw.proof_mode, default_sla_minutes:money(raw.default_sla_minutes), require_signature:flag(raw.require_signature),
    require_otp:flag(raw.require_otp),geo_fraud_mode:raw.geo_fraud_mode,gps_retention_days:money(raw.gps_retention_days),
    geofence_pickup_m:money(raw.geofence_pickup_m),geofence_dropoff_m:money(raw.geofence_dropoff_m),require_shift_checkin:flag(raw.require_shift_checkin),
    geofence_auto_status:flag(raw.geofence_auto_status),require_package_scan:flag(raw.require_package_scan),pin_max_attempts:money(raw.pin_max_attempts),
  };
}
// Use to_jsonb projections for optional Mob schema fields from older installations.
// NEVER return the row's entire JSON object (secrets and customer contacts live there).
const cfgSql = `SELECT enabled,operation_name,contact_phone,logistics_manager_name,default_origin_address,prep_time_minutes,max_radius_km,distribution_mode,max_concurrent_per_courier,pricing_model,pricing_config_json,modes_json,show_courier_location_to_customer,
  extract(epoch from s.updated_at)::text AS updated_epoch,to_jsonb(s)->>'proof_mode' AS proof_mode,to_jsonb(s)->>'default_sla_minutes' AS default_sla_minutes,
  (to_jsonb(s)->>'require_signature')::boolean AS require_signature,
  (to_jsonb(s)->>'require_otp')::boolean AS require_otp,
  to_jsonb(s)->>'geo_fraud_mode' AS geo_fraud_mode,to_jsonb(s)->>'gps_retention_days' AS gps_retention_days,
  to_jsonb(s)->>'geofence_pickup_m' AS geofence_pickup_m,to_jsonb(s)->>'geofence_dropoff_m' AS geofence_dropoff_m,
  (to_jsonb(s)->>'require_shift_checkin')::boolean AS require_shift_checkin,
  (to_jsonb(s)->>'geofence_auto_status')::boolean AS geofence_auto_status,
  (to_jsonb(s)->>'require_package_scan')::boolean AS require_package_scan,to_jsonb(s)->>'pin_max_attempts' AS pin_max_attempts
  FROM mob_settings s WHERE owner_user_id=? AND brand_id=?`;
const deliverSql = `SELECT d.id,d.order_id,d.modality,d.status,d.priority,d.courier_id,d.customer_name,d.distance_km,d.delivery_fee,d.eta_minutes,
   d.created_at,d.updated_at,to_jsonb(d)->>'sla_deadline_at' AS sla_deadline_at,
   CASE WHEN m.id IS NOT NULL THEN c.full_name ELSE NULL END AS courier_name
   FROM mob_deliveries d
   LEFT JOIN mob_courier_memberships m ON m.courier_id=d.courier_id AND m.owner_user_id=d.owner_user_id AND m.brand_id=d.brand_id
   LEFT JOIN mob_couriers c ON c.id=m.courier_id WHERE d.owner_user_id=? AND d.brand_id=?`;
const courierSql = `SELECT m.id,m.courier_id,m.status,c.full_name,c.ops_status,c.cadastro_status,c.rating_avg,c.vehicle_json->>'type' AS vehicle_type,
 (SELECT count(*)::int FROM mob_deliveries d WHERE d.owner_user_id=m.owner_user_id AND d.brand_id=m.brand_id AND d.courier_id=m.courier_id
   AND d.status NOT IN ('delivered','cancelled')) AS active_load
 FROM mob_courier_memberships m JOIN mob_couriers c ON c.id=m.courier_id WHERE m.owner_user_id=? AND m.brand_id=?`;
const cleanDelivery = (d: any) => ({...d, assigned: !!d.courier_id,
  is_late: d.status!=="delivered"&&d.status!=="cancelled"&&d.sla_deadline_at!=null&&Number.isFinite(Date.parse(d.sla_deadline_at))&&Date.parse(d.sla_deadline_at)<Date.now()});

export function previewMobQuote(settings: ReturnType<typeof publicSettings>, distance: unknown, total: unknown) {
  if (typeof distance !== "number" || !Number.isFinite(distance) || distance < 0 || distance > 1000 || typeof total !== "number" || !Number.isFinite(total) || total<0 || total>1e7) err("invalid_quote_inputs");
  const d=distance as number,t=total as number;
  const unavailable=(reason:string)=>({available:false,reason,delivery_fee:null,eta_minutes:null,distance_km:d});
  if (!settings || !settings.enabled) return unavailable("Operação Mob não habilitada");
  if (settings.max_radius_km!==null && d>settings.max_radius_km) return unavailable("Fora do raio de atendimento");
  const p = settings.pricing as any;
  let fee: number | null=null;
  if(settings.pricing_model==="fixed") fee=money(p.fixed_fee);
  else if(settings.pricing_model==="per_km"){
    if(money(p.base_fee)===null||money(p.per_km)===null||money(p.free_km)===null)return unavailable("Tarifa por km não configurada");
    fee=Number(p.base_fee)+Math.max(0,d-Number(p.free_km))*Number(p.per_km);
    if(money(p.min_fee)!==null)fee=Math.max(fee,Number(p.min_fee));
    if(money(p.max_fee)!==null)fee=Math.min(fee,Number(p.max_fee));
  }else if(settings.pricing_model==="distance_bands"&&Array.isArray(p.bands)){
    const match=[...p.bands].sort((a,b)=>a.up_to_km-b.up_to_km).find(b=>d<=b.up_to_km);
    if(!match)return unavailable("Distância fora das faixas");
    fee=money(match.fee);
  }
  if(fee===null||fee<0)return unavailable("Modelo ou tarifa ainda não configurados");
  if(money(p.min_order)!==null&&t<Number(p.min_order))return unavailable("Pedido abaixo do mínimo");
  if(money(p.free_above)!==null&&Number(p.free_above)>0&&t>=Number(p.free_above))fee=0;
  return {available:true,delivery_fee:Math.round(fee*100)/100,eta_minutes:settings.prep_time_minutes===null?null:settings.prep_time_minutes+Math.ceil(d/25*60),distance_km:d,reason:null};
}

export class NativeOrgOperations {
  constructor(private pool = getPool,private allowWrite=()=>process.env.NATIVE_ORG_ACCESS_MUTATIONS_ENABLED==="true",private allowSettings=()=>process.env.NATIVE_ORG_MOB_SETTINGS_ENABLED==="true") {}
  private async transaction<T>(s:OrgScope,write:boolean,fn:(db:Db,brand:any)=>Promise<T>):Promise<T> {
    if(!id(s.brandId)||!id(s.userId))err("invalid_scope",403);
    const db=await this.pool().getConnection();
    try {
      await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
      const b=(await q(db,`SELECT b.id,b.name,b.slug,b.user_id FROM brand_units b JOIN users u ON u.id=b.user_id AND u.is_active=TRUE AND COALESCE(u.is_super_admin,FALSE)=FALSE AND COALESCE(u.account_kind,'')<>'platform' WHERE b.id=? AND b.user_id=? AND b.status='active'${write?" FOR UPDATE OF b":""}`,[s.brandId,s.userId]))[0];
      if(!b)err("scope_required",403);
      const result=await fn(db,b);await db.query("COMMIT");return result;
    }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}
    finally{db.release();}
  }
  private async permits(db:Db,s:OrgScope,settings=false,write=false) {
    if(!(settings?this.allowSettings():this.allowWrite()))return false;
    const tables=await q(db,"SELECT to_regclass('native_org_operations_pilot_brands') AS pilot,to_regclass('native_org_operations_receipts') AS receipts,to_regclass('administrative_audit_log') AS audit");
    if(!tables[0]?.pilot||!tables[0]?.receipts||!tables[0]?.audit)return false;
    return (await q(db,"SELECT "+(settings?"settings_enabled":"enabled")+" AS allowed FROM native_org_operations_pilot_brands WHERE owner_user_id=? AND brand_id=?"+(write?" FOR SHARE":""),scope(s)))[0]?.allowed===true;
  }
  private async previous(db:Db,s:OrgScope,operation:string,fingerprint:string){
    // A committed receipt remains readable by its authenticated owner even if
    // the mutation gate has since been disabled. Never rerun accepted work.
    const exists=(await q(db,"SELECT to_regclass('native_org_operations_receipts') AS receipts"))[0]?.receipts;
    if(!exists)return null;
    const old=(await q(db,"SELECT fingerprint,result FROM native_org_operations_receipts WHERE owner_user_id=? AND brand_id=? AND operation_id=?",[...scope(s),operation]))[0];
    if(old&&old.fingerprint!==fingerprint)err("operation_conflict",409);
    return old?json(old.result):null;
  }
  async access(s:OrgScope,area:AccessArea,page=1) {
    if(!["administrative","stock"].includes(area))err("invalid_area");
    page=checkedPage(page);
    return this.transaction(s,false,async(db,b)=>{
      const args=area==="administrative"?[s.brandId]:scope(s), sql=area==="administrative"?adminSelect:stockSelect;
      const rows=await q(db,sql+" ORDER BY "+(area==="administrative"?"a":"c")+".updated_at DESC,"+(area==="administrative"?"a":"c")+".id LIMIT ? OFFSET ?",[...args,maxResults+1,(page-1)*maxResults]);
      const stats=area==="administrative"?await q(db,`SELECT count(*)::int AS total,count(*) FILTER(WHERE a.is_blocked)::int AS blocked FROM user_brand_roles a JOIN roles r ON r.id=a.role_id AND r.brand_id=a.brand_id JOIN users u ON u.id=a.user_id WHERE a.brand_id=?`,args):
       await q(db,"SELECT count(*)::int AS total,count(*) FILTER(WHERE NOT is_active)::int AS blocked FROM stock_app_credentials WHERE owner_user_id=? AND brand_id=? AND credential_type='estoque'",args);
      const roles=area==="administrative"?await q(db,"SELECT id,name,slug,description FROM roles WHERE brand_id=? AND is_active=TRUE ORDER BY name LIMIT 100",[s.brandId]):[];
      return {area,brand_id:s.brandId,brand_name:b.name,brand_slug:b.slug??null,page,more:rows.length>maxResults,items:rows.slice(0,maxResults).map(r=>area==="administrative"?adminRow(s,r):stockRow(s,r)),roles,summary:stats[0],mutation_enabled:await this.permits(db,s)};
    });
  }
  async updateAccess(s:OrgScope,area:AccessArea,target:unknown,raw:any) {
    if(!["administrative","stock"].includes(area)||!id(target)||!raw||Object.keys(raw).some(x=>!["operation_id","revision","blocked","confirm"].includes(x))||!/^[a-f0-9]{32}$/.test(String(raw.operation_id||""))||!key(raw.revision)||typeof raw.blocked!=="boolean"||raw.confirm!==true)err("invalid_confirmation");
    return this.transaction(s,true,async db=>{
      const f=revision([area,target,raw.revision,raw.blocked]);
      const old=await this.previous(db,s,raw.operation_id,f);
      if(old)return old;
      if(!await this.permits(db,s,false,true))err("pilot_disabled",403);
      const args=area==="administrative"?[s.brandId,target]:[...scope(s),target];
      const select=area==="administrative"?adminSelect+" AND a.user_id=? FOR UPDATE OF a":stockSelect+" AND c.id=? FOR UPDATE OF c";
      const r=(await q(db,select,args))[0];if(!r)err("access_not_found",404);
      if(!allowedAccess(s,r))err("principal_protected",403);
      const current=area==="administrative"?adminRow(s,r):stockRow(s,r);
      if(current.revision!==raw.revision)err("revision_conflict",409);
      if(current.blocked!==raw.blocked){
        if(area==="administrative")await db.query("UPDATE user_brand_roles SET is_blocked=?,updated_at=NOW() WHERE brand_id=? AND user_id=?",[raw.blocked,s.brandId,target]);
        else await db.query("UPDATE stock_app_credentials SET is_active=?,updated_at=NOW() WHERE owner_user_id=? AND brand_id=? AND id=? AND credential_type='estoque'",[!raw.blocked,...scope(s),target]);
        await db.query("INSERT INTO administrative_audit_log(id,brand_id,actor_user_id,action,resource_type,resource_id,summary) VALUES(?,?,?,?,?,?,?)",
          [randomUUID(),s.brandId,s.userId,area+"."+(raw.blocked?"block":"restore"),area==="administrative"?"user":"stock_access",target,raw.blocked?"Acesso bloqueado na organização":"Acesso restaurado na organização"]);
      }
      const changed=(await q(db,select,args))[0];
      const result={operation_id:raw.operation_id,area,item:area==="administrative"?adminRow(s,changed):stockRow(s,changed)};
      await db.query(`INSERT INTO native_org_operations_receipts(${receiptFields}) VALUES(?,?,?,?,?::jsonb)`,[...scope(s),raw.operation_id,f,JSON.stringify(result)]);
      return result;
    });
  }

  async updateSettings(s:OrgScope,raw:any){
    if(!raw||Object.keys(raw).some(k=>!["operation_id","revision","confirm","draft"].includes(k))||!/^([a-f0-9]{32})$/.test(String(raw.operation_id||""))||!key(raw.revision)||raw.confirm!==true||!raw.draft||typeof raw.draft!=="object"||Array.isArray(raw.draft))err("invalid_confirmation");
    const d=raw.draft;
    const textFields=["operation_name","contact_phone","logistics_manager_name","default_origin_address"];
    if(Object.keys(d).some(k=>![...textFields,"prep_time_minutes","max_radius_km","max_concurrent_per_courier","pricing_model","pricing"].includes(k)))err("invalid_settings");
    const bounded=(x:any,min:number,max:number,integer=false)=>typeof x==="number"&&Number.isFinite(x)&&x>=min&&x<=max&&(!integer||Number.isInteger(x));
    if(textFields.some(k=>typeof d[k]!=="string"||d[k].length>(k==="default_origin_address"?500:k==="contact_phone"?40:160))||
      !bounded(d.prep_time_minutes,0,1440,true)||(d.max_radius_km!==null&&!bounded(d.max_radius_km,0,1000))||!bounded(d.max_concurrent_per_courier,1,50,true)||!["fixed","per_km","distance_bands","zones"].includes(d.pricing_model))err("invalid_settings");
    const p=d.pricing;
    if(!p||typeof p!=="object"||Array.isArray(p)||Object.keys(p).some(k=>!["fixed_fee","base_fee","per_km","free_km","free_above"].includes(k))||
      Object.entries(p).some(([k,v])=>v!==null&&!bounded(v,0,k==="free_km"?1000:1000000)))err("invalid_settings");
    if(d.pricing_model==="fixed"&&!bounded(p.fixed_fee,0,1000000)||d.pricing_model==="per_km"&&(!bounded(p.base_fee,0,1000000)||!bounded(p.per_km,0,1000000)||!bounded(p.free_km,0,1000)))err("invalid_settings");
    return this.transaction(s,true,async db=>{
      const fingerprint=revision(["mob-settings",raw.revision,d]);
      const prior=await this.previous(db,s,raw.operation_id,fingerprint);
      if(prior)return prior;
      if(!await this.permits(db,s,true,true))err("pilot_disabled",403);
      const old=(await q(db,cfgSql+" FOR UPDATE",scope(s)))[0];
      if(!old)err("settings_not_found",404);
      if(publicSettings(old)?.revision!==raw.revision)err("revision_conflict",409);
      if(["distance_bands","zones"].includes(d.pricing_model)&&old.pricing_model!==d.pricing_model)err("specialized_pricing_required",409);
      const prices=JSON.stringify(p);
      // Preserve existing advanced price bands/min/max and all provider, proof,
      // geofence, distribution/enable parameters. No scheduler or push side effects.
      await db.query(`UPDATE mob_settings SET operation_name=?,contact_phone=?,logistics_manager_name=?,default_origin_address=?,prep_time_minutes=?,max_radius_km=?,max_concurrent_per_courier=?,pricing_model=?,pricing_config_json=COALESCE(pricing_config_json,'{}'::jsonb)||?::jsonb,updated_at=NOW()
        WHERE owner_user_id=? AND brand_id=?`,[d.operation_name,d.contact_phone,d.logistics_manager_name,d.default_origin_address,d.prep_time_minutes,d.max_radius_km,d.max_concurrent_per_courier,d.pricing_model,prices,...scope(s)]);
      await db.query("INSERT INTO administrative_audit_log(id,brand_id,actor_user_id,action,resource_type,resource_id,summary) VALUES(?,?,?,?,?,?,?)",
        [randomUUID(),s.brandId,s.userId,"mob.settings","mob_settings",s.brandId,"Parâmetros logísticos atualizados por organização"]);
      const result={operation_id:raw.operation_id,settings:publicSettings((await q(db,cfgSql,scope(s)))[0])};
      await db.query(`INSERT INTO native_org_operations_receipts(${receiptFields}) VALUES(?,?,?,?,?::jsonb)`,[...scope(s),raw.operation_id,fingerprint,JSON.stringify(result)]);
      return result;
    });
  }
  async quote(s:OrgScope,distance:unknown,total:unknown){
    return this.transaction(s,false,async db=>previewMobQuote(publicSettings((await q(db,cfgSql,scope(s)))[0]),distance,total));
  }
  async mob(s:OrgScope,tab:MobTab,page=1,days=14){
    if(!mobTabs.includes(tab))err("invalid_tab");
    page=checkedPage(page);
    if(![7,14,30,90].includes(days))err("invalid_days");
    return this.transaction(s,false,async(db)=>{
      const a=scope(s);let payload:any={tab,page};
      if(tab==="settings"||tab==="overview"||tab==="dispatch"){
        payload.settings=publicSettings((await q(db,cfgSql,a))[0]);
        if(tab==="settings")payload.settings_mutation_enabled=!!payload.settings&&await this.permits(db,s,true);
      }
      if(tab==="overview"||tab==="dispatch"){
        payload.summary=(await q(db,`SELECT count(*)::int AS total,count(*) FILTER(WHERE status='delivered')::int AS delivered,count(*) FILTER(WHERE status='cancelled')::int AS cancelled,
          count(*) FILTER(WHERE ${activeStatus})::int AS active,
          count(*) FILTER(WHERE ${activeStatus} AND courier_id IS NULL AND modality<>'pickup')::int AS unassigned,
          count(*) FILTER(WHERE ${activeStatus} AND to_jsonb(d)->>'sla_deadline_at' IS NOT NULL AND (to_jsonb(d)->>'sla_deadline_at')::timestamp < NOW())::int AS late,
          count(*) FILTER(WHERE status='ready_for_dispatch')::int AS ready
          FROM mob_deliveries d WHERE owner_user_id=? AND brand_id=?`,a))[0];
        payload.courier_summary=(await q(db,`SELECT count(*)::int AS total,count(*) FILTER(WHERE m.status='approved')::int AS approved,
            count(*) FILTER(WHERE m.status='pending')::int AS pending,count(*) FILTER(WHERE m.status='approved' AND c.ops_status='available')::int AS available
            FROM mob_courier_memberships m JOIN mob_couriers c ON c.id=m.courier_id WHERE m.owner_user_id=? AND m.brand_id=?`,a))[0];
      }
      if(["overview","dispatch","deliveries"].includes(tab)){
        const rows=await q(db,deliverSql+(tab==="dispatch"?" AND d.status IN ('ready_for_dispatch','awaiting_courier','offered_to_courier') AND d.modality<>'pickup'":"")+" ORDER BY d.priority DESC, d.created_at DESC,d.id LIMIT ? OFFSET ?",[...a,maxResults+1,(page-1)*maxResults]);
        payload.deliveries=rows.slice(0,maxResults).map(cleanDelivery);payload.more=rows.length>maxResults;
      }
      if(tab==="couriers"||tab==="dispatch"){
        const rows=await q(db,courierSql+(tab==="dispatch"?" AND m.status='approved' AND c.cadastro_status='approved' AND c.ops_status='available'":"")+" ORDER BY m.created_at DESC,m.id LIMIT ? OFFSET ?",[...a,maxResults+1,tab==="dispatch"?0:(page-1)*maxResults]);
        payload.couriers=rows.slice(0,maxResults);
        if(tab==="couriers")payload.more=rows.length>maxResults;
      }
      if(tab==="fleet"){
        const v=await q(db,`SELECT v.id,v.label,v.make,v.model,v.year,v.status,v.ownership,v.capacity_kg,v.capacity_m3,t.name AS type_name
          FROM mob_vehicles v LEFT JOIN mob_vehicle_types t ON t.id=v.vehicle_type_id AND (t.is_system=TRUE OR (t.owner_user_id=v.owner_user_id AND t.brand_id=v.brand_id))
          WHERE v.owner_user_id=? AND v.brand_id=? ORDER BY v.updated_at DESC,v.id LIMIT ? OFFSET ?`,[...a,maxResults+1,(page-1)*maxResults]);
        payload.vehicles=v.slice(0,maxResults);payload.more=v.length>maxResults;
        payload.summary=(await q(db,`SELECT count(*)::int AS total,count(*) FILTER(WHERE status='available')::int AS available,count(*) FILTER(WHERE status<>'available')::int AS non_available FROM mob_vehicles WHERE owner_user_id=? AND brand_id=?`,a))[0];
        payload.maintenances=await q(db,`SELECT m.id,m.vehicle_id,m.kind,m.status,m.scheduled_at,m.next_due_at,v.label AS vehicle_name FROM mob_vehicle_maintenances m JOIN mob_vehicles v ON v.id=m.vehicle_id AND v.owner_user_id=m.owner_user_id AND v.brand_id=m.brand_id
          WHERE m.owner_user_id=? AND m.brand_id=? AND m.status IN ('scheduled','in_progress') ORDER BY m.scheduled_at ASC NULLS LAST,m.id LIMIT 50`,a);
      }
      if(tab==="map"){
        // Never use the globally shared courier last_lat/last_lng; only a recent
        // point linked to a currently active, exact-brand delivery and membership.
        payload.points=await q(db,`SELECT DISTINCT ON (p.courier_id) p.courier_id,p.delivery_id,c.full_name,p.lat,p.lng,p.recorded_at
          FROM mob_location_points p JOIN mob_deliveries d ON d.id=p.delivery_id AND d.brand_id=p.brand_id AND d.courier_id=p.courier_id
          JOIN mob_courier_memberships m ON m.courier_id=p.courier_id AND m.brand_id=d.brand_id AND m.owner_user_id=d.owner_user_id AND m.status='approved'
          JOIN mob_couriers c ON c.id=p.courier_id
          WHERE d.owner_user_id=? AND d.brand_id=? AND d.status NOT IN ('delivered','cancelled') AND p.recorded_at >= NOW()-interval '15 minutes'
            AND p.lat BETWEEN -90 AND 90 AND p.lng BETWEEN -180 AND 180
          ORDER BY p.courier_id,p.recorded_at DESC,p.id DESC LIMIT 100`,a);
        payload.routes=await q(db,`SELECT id,status,total_distance_km,total_stops,updated_at FROM mob_routes WHERE owner_user_id=? AND brand_id=? AND status IN ('planning','active') ORDER BY updated_at DESC,id LIMIT 50`,a);
      }
      if(tab==="finance"){
        // Financial values are operational projections, not proof of payment.
        // No 70% default payout, no billing or transfer. Explicitly count unknown payouts.
        payload.days=days;
        const f=` FROM mob_deliveries d WHERE owner_user_id=? AND brand_id=? AND created_at::date>=CURRENT_DATE-(?::int-1) AND created_at::date<=CURRENT_DATE`;
        const fields=`count(*)::int AS total,count(*) FILTER(WHERE status='delivered')::int AS delivered,
            count(*) FILTER(WHERE status='cancelled')::int AS cancelled,
            COALESCE(sum(delivery_fee) FILTER(WHERE status='delivered'),0)::text AS fees_recorded,
            COALESCE(sum(courier_payout) FILTER(WHERE status='delivered' AND courier_payout IS NOT NULL),0)::text AS payouts_recorded,
            count(*) FILTER(WHERE status='delivered' AND courier_payout IS NULL)::int AS payouts_unknown,
            COALESCE(sum(distance_km) FILTER(WHERE status='delivered'),0)::float AS km`;
        payload.summary=(await q(db,"SELECT "+fields+f,[...a,days]))[0];
        payload.daily=await q(db,"SELECT created_at::date::text AS day,"+fields+f+" GROUP BY created_at::date ORDER BY created_at::date DESC",[...a,days]);
      }
      return {brand_id:s.brandId,...payload};
    });
  }
}
