import {createHash} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type AffiliateScope={userId:string;brandId:string};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const op=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const clip=(v:any,max:number)=>typeof v==="string"?v.replace(/[\x00-\x08\x0b-\x1f\x7f]/g," ").slice(0,max):"";
const fields=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");};
const count=(v:any)=>v!=null&&Number.isSafeInteger(Number(v))&&Number(v)>=0?Number(v):null;
const cents=(v:any):number|null=>{
 if(v==null)return null;const m=/^(-?)(\d+)(?:\.(\d{1,2}))?$/.exec(String(v));if(!m)return null;
 const n=BigInt(m[2])*100n+BigInt((m[3]||"").padEnd(2,"0")||"0"),signed=m[1]?-n:n;
 return signed<=BigInt(Number.MAX_SAFE_INTEGER)&&signed>=BigInt(Number.MIN_SAFE_INTEGER)?Number(signed):null;
};
const commissionValue=(v:any)=>v!=null&&/^\d+(\.\d{1,4})?$/.test(String(v))?String(v):null;
const modes=["percentage","fixed_per_order","fixed_per_unit","fixed_per_kg"];
const enumValue=(v:any,values:string[])=>values.includes(v)?v:"unknown";
const kinds=["network","programs","applications","sales","payouts"];
const dispositions=["needs_review","needs_evidence","ready_for_review","hold"];
const affView=(r:any)=>({id:r.id,title:clip(r.display_name,120),status:enumValue(r.status,["active","pending","suspended","inactive","blocked","rejected"]),region:clip(r.region,120),city:clip(r.city,120),code:clip(r.code,60),coupon_code:clip(r.coupon_code,40),
 clicks:count(r.total_clicks),sales:count(r.total_sales),commission_cents:cents(r.total_commission),commission_mode:modes.includes(r.commission_mode)?r.commission_mode:null,commission_value:commissionValue(r.commission_value),commission_pct:commissionValue(r.commission_pct),rank:count(r.rank_position),created_at:r.created_at,updated_at:r.updated_at});
const affCols="a.id,a.display_name,a.status,a.region,to_jsonb(a)->>'city' AS city,a.code,a.coupon_code,a.total_clicks,a.total_sales,a.total_commission,to_jsonb(a)->>'commission_mode' AS commission_mode,to_jsonb(a)->>'commission_value' AS commission_value,a.commission_pct,a.rank_position,a.created_at,a.updated_at";
const pCols="p.id,p.name,p.description,p.status,p.commission_mode,p.commission_value,p.cookie_days,p.min_withdrawal,p.payment_days,p.accept_applications,p.auto_approve_applications,p.is_default,p.is_marketplace_visible,p.updated_at";
const programView=(r:any)=>({id:r.id,title:clip(r.name,160),description:clip(r.description,600),status:enumValue(r.status,["draft","active","inactive","closed"]),commission_mode:modes.includes(r.commission_mode)?r.commission_mode:null,commission_value:commissionValue(r.commission_value),cookie_days:count(r.cookie_days),min_withdrawal_cents:cents(r.min_withdrawal),payment_days:count(r.payment_days),accept_applications:r.accept_applications===true,auto_approve:r.auto_approve_applications===true,default_program:r.is_default===true,marketplace_visible:r.is_marketplace_visible===true,updated_at:r.updated_at});
const appView=(r:any)=>({id:r.id,program_id:r.program_id,program_title:clip(r.program_name,160),title:clip(r.display_name||r.user_name,120)||"Identidade não confirmada",identity_confirmed:!!r.credential_id,status:enumValue(r.status,["pending","approved","rejected","withdrawn"]),created_at:r.created_at,updated_at:r.updated_at});
const payoutView=(r:any)=>({id:r.id,affiliate_id:r.affiliate_id,title:clip(r.display_name,120),amount_cents:cents(r.amount),status:enumValue(r.status,["requested","processing","paid","cancelled","rejected"]),paid_at:r.paid_at,created_at:r.created_at,updated_at:r.updated_at,review_required:!["requested","processing","paid","cancelled","rejected"].includes(r.status)||(r.status==="paid")!==!!r.paid_at});
function saleView(r:any,ordersAvailable:boolean){
 const status=enumValue(r.commission_status,["pending","approved","cancelled","paid"]);
 const linked=!!r.linked_order,canonical=clip(r.canonical_status,40)||null;
 const cancel=["cancelado","estornado","abandonado"].includes(canonical??"");
 const marked=linked&&!cancel&&["pago","em_preparacao","em_entrega","entregue"].includes(canonical??"")&&!!r.data_pagamento;
 const orderEvidence=!ordersAvailable?"unavailable":!linked?"unlinked":cancel?"cancel_or_refund_recorded":marked?"marked_paid":"not_confirmed";
 const review=status==="approved"&&!marked||status==="pending"&&marked||status==="paid"&&!marked||status==="unknown"||status==="cancelled"&&marked;
 return {id:r.id,affiliate_id:r.affiliate_id,title:clip(r.display_name,120),order_id:linked?r.linked_order:null,order_total_cents:cents(r.order_total),commission_cents:cents(r.commission_amount),commission_status:status,recorded_order_status:clip(r.order_status,40),order_evidence:orderEvidence,canonical_status:canonical,review_required:review,created_at:r.created_at,updated_at:r.updated_at};
}
const entityRevision=(item:any)=>createHash("sha256").update(JSON.stringify(item)).digest("hex");
const noteView=(r:any,current:string)=>r?{revision:Number(r.revision),disposition:enumValue(r.disposition,dispositions),note:clip(r.note,400),updated_at:r.updated_at,stale:r.entity_revision!==current}:null;
export class NativeAffiliateConsole{
 constructor(private pool=getPool){}
 private async tx<T>(s:AffiliateScope,fn:(db:Db,ctx:any)=>Promise<T>,write=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);if(b.length!==1)fail("brand_scope_required",403);
   const [rows]=await db.query<any[]>(`SELECT
    to_regclass('affiliates') AS network,to_regclass('affiliate_programs') AS programs,to_regclass('affiliate_program_applications') AS applications,to_regclass('affiliate_app_credentials') AS credentials,to_regclass('users') AS users,
    to_regclass('affiliate_sales') AS sales,to_regclass('affiliate_payouts') AS payouts,to_regclass('commerce_orders') AS orders,
    to_regclass('affiliate_program_enrollments') AS enrollments,to_regclass('affiliate_program_offers') AS offers,to_regclass('affiliate_program_steps') AS steps,to_regclass('affiliate_program_trainings') AS trainings,
    to_regclass('native_affiliate_review_notes') AS notes,to_regclass('native_affiliate_review_receipts') AS receipts,to_regclass('native_affiliate_review_pilot_brands') AS pilot`);
   const t=rows[0];let enabled=false;
   if(t.notes&&t.receipts&&t.pilot&&process.env.NATIVE_AFFILIATE_REVIEW_ENABLED==="true"){
    const [p]=await db.query<any[]>("SELECT enabled FROM native_affiliate_review_pilot_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),[s.userId,s.brandId]);enabled=p.length===1&&p[0].enabled===true;
   }
   if(write&&!enabled)fail("pilot_disabled",403);
   const out=await fn(db,{...t,enabled});await db.query("COMMIT");return out;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private source(t:any,k:string){
  if(k==="network")return !!t.network;
  if(k==="programs")return !!t.programs;
  if(k==="applications")return !!t.applications&&!!t.programs;
  return !!t[k]&&!!t.network;
 }
 private async scopeCount(db:Db,s:AffiliateScope,table:string){
  const [r]=await db.query<any[]>(`SELECT COUNT(*)::bigint AS count FROM ${table} WHERE owner_user_id=? AND brand_id=?`,[s.userId,s.brandId]);return count(r[0]?.count);
 }
 async summary(s:AffiliateScope,raw:any){
  fields(raw,[]);
  return this.tx(s,async(db,t)=>{
   const sources=Object.fromEntries(kinds.map(k=>[k,this.source(t,k)?"available":"unavailable"]));
   let network:any=null,programs:any=null,applications:any=null,sales:any=null,payouts:any=null;
   if(t.network){const [r]=await db.query<any[]>("SELECT COUNT(*)::bigint AS total,COUNT(*) FILTER(WHERE status='active')::bigint AS active FROM affiliates WHERE owner_user_id=? AND brand_id=?",[s.userId,s.brandId]);network={total:count(r[0].total),active:count(r[0].active)};}
   if(t.programs){const [r]=await db.query<any[]>("SELECT COUNT(*)::bigint AS total,COUNT(*) FILTER(WHERE status='active')::bigint AS active FROM affiliate_programs WHERE owner_user_id=? AND brand_id=?",[s.userId,s.brandId]);programs={total:count(r[0].total),active:count(r[0].active)};}
   if(this.source(t,"applications")){
    const total=await this.scopeCount(db,s,"affiliate_program_applications");const [r]=await db.query<any[]>("SELECT COUNT(*)::bigint AS total,COUNT(*) FILTER(WHERE a.status='pending')::bigint AS pending FROM affiliate_program_applications a JOIN affiliate_programs p ON p.id=a.program_id AND p.owner_user_id=a.owner_user_id AND p.brand_id=a.brand_id WHERE a.owner_user_id=? AND a.brand_id=?",[s.userId,s.brandId]);applications={total:count(r[0].total),pending:count(r[0].pending),excluded:total!=null&&count(r[0].total)!=null?total-Number(r[0].total):null};
   }
   if(this.source(t,"sales")){
    const total=await this.scopeCount(db,s,"affiliate_sales");
    const [r]=await db.query<any[]>(`SELECT COUNT(*)::bigint AS total,COALESCE(SUM(s.order_total),0)::text AS placed,
      COALESCE(SUM(s.commission_amount) FILTER(WHERE s.commission_status='pending'),0)::text AS pending,
      COALESCE(SUM(s.commission_amount) FILTER(WHERE s.commission_status='approved'),0)::text AS approved,
      COALESCE(SUM(s.commission_amount) FILTER(WHERE s.commission_status='cancelled'),0)::text AS cancelled,
      COUNT(*) FILTER(WHERE s.commission_status NOT IN ('pending','approved','cancelled','paid') OR s.commission_status IS NULL)::bigint AS unknown_count
      FROM affiliate_sales s JOIN affiliates a ON a.id=s.affiliate_id AND a.owner_user_id=s.owner_user_id AND a.brand_id=s.brand_id WHERE s.owner_user_id=? AND s.brand_id=?`,[s.userId,s.brandId]);
    sales={total:count(r[0].total),placed_cents:cents(r[0].placed),pending_cents:cents(r[0].pending),approved_cents:cents(r[0].approved),cancelled_cents:cents(r[0].cancelled),unknown_count:count(r[0].unknown_count),excluded:total!=null&&count(r[0].total)!=null?total-Number(r[0].total):null,settled_net_cents:null};
   }
   if(this.source(t,"payouts")){
    const total=await this.scopeCount(db,s,"affiliate_payouts");
    const [r]=await db.query<any[]>(`SELECT COUNT(*)::bigint AS total,COALESCE(SUM(p.amount) FILTER(WHERE p.status='requested'),0)::text AS requested,
     COALESCE(SUM(p.amount) FILTER(WHERE p.status='processing'),0)::text AS processing,COALESCE(SUM(p.amount) FILTER(WHERE p.status='paid'),0)::text AS marked_paid
     FROM affiliate_payouts p JOIN affiliates a ON a.id=p.affiliate_id AND a.owner_user_id=p.owner_user_id AND a.brand_id=p.brand_id WHERE p.owner_user_id=? AND p.brand_id=?`,[s.userId,s.brandId]);
    payouts={total:count(r[0].total),requested_cents:cents(r[0].requested),processing_cents:cents(r[0].processing),marked_paid_cents:cents(r[0].marked_paid),excluded:total!=null&&count(r[0].total)!=null?total-Number(r[0].total):null};
   }
   return {sources,network,programs,applications,sales,payouts,currency_basis:"legacy_brl_not_recorded_per_entry",financial_actions_enabled:false,review_enabled:t.enabled};
  });
 }
 private async listRows(db:Db,s:AffiliateScope,t:any,kind:string,offset:number,entityId?:string){
  if(!this.source(t,kind))fail("source_unavailable",503);
  let query="",args:any[]=[s.userId,s.brandId],view:(r:any)=>any;
  if(kind==="network"){
   query=`SELECT ${affCols} FROM affiliates a WHERE a.owner_user_id=? AND a.brand_id=?`+(entityId?" AND a.id=?":"")+" ORDER BY a.created_at DESC,a.id";view=affView;
  }else if(kind==="programs"){
   query=`SELECT ${pCols} FROM affiliate_programs p WHERE p.owner_user_id=? AND p.brand_id=?`+(entityId?" AND p.id=?":"")+" ORDER BY p.sort_order,p.id";view=programView;
  }else if(kind==="applications"){
   const people=t.credentials&&t.users;
   query=`SELECT a.id,a.program_id,a.status,a.created_at,a.updated_at,a.application_note,p.name AS program_name,${people?"c.id AS credential_id,u.name AS user_name":"NULL AS credential_id,NULL AS user_name"},${t.network?"af.display_name":"NULL AS display_name"}
    FROM affiliate_program_applications a JOIN affiliate_programs p ON p.id=a.program_id AND p.owner_user_id=a.owner_user_id AND p.brand_id=a.brand_id
    ${people?"LEFT JOIN affiliate_app_credentials c ON c.id=a.credential_id AND c.owner_user_id=a.owner_user_id AND c.brand_id=a.brand_id AND c.affiliate_user_id=a.affiliate_user_id LEFT JOIN users u ON u.id=c.affiliate_user_id":""}
    ${t.network?"LEFT JOIN affiliates af ON af.id=a.affiliate_id AND af.owner_user_id=a.owner_user_id AND af.brand_id=a.brand_id AND af.affiliate_user_id=a.affiliate_user_id":""}
    WHERE a.owner_user_id=? AND a.brand_id=?`+(entityId?" AND a.id=?":"")+" ORDER BY a.created_at DESC,a.id";view=appView;
  }else if(kind==="sales"){
   query=`SELECT s.id,s.affiliate_id,s.order_status,s.commission_status,s.order_total,s.commission_amount,s.created_at,s.updated_at,a.display_name,
    ${t.orders?"o.id AS linked_order,o.status_pedido::text AS canonical_status,o.data_pagamento":"NULL AS linked_order,NULL AS canonical_status,NULL AS data_pagamento"}
    FROM affiliate_sales s JOIN affiliates a ON a.id=s.affiliate_id AND a.owner_user_id=s.owner_user_id AND a.brand_id=s.brand_id
    ${t.orders?"LEFT JOIN commerce_orders o ON o.id=s.order_id AND o.user_id=s.owner_user_id AND o.brand_id=s.brand_id":""}
    WHERE s.owner_user_id=? AND s.brand_id=?`+(entityId?" AND s.id=?":"")+" ORDER BY s.created_at DESC,s.id";view=r=>saleView(r,!!t.orders);
  }else{
   query=`SELECT p.id,p.affiliate_id,p.amount,p.status,p.paid_at,p.created_at,p.updated_at,a.display_name
    FROM affiliate_payouts p JOIN affiliates a ON a.id=p.affiliate_id AND a.owner_user_id=p.owner_user_id AND a.brand_id=p.brand_id WHERE p.owner_user_id=? AND p.brand_id=?`+(entityId?" AND p.id=?":"")+" ORDER BY p.created_at DESC,p.id";view=payoutView;
  }
  if(entityId)args.push(entityId);
  const [rows]=await db.query<any[]>(query+" LIMIT 51 OFFSET ?",[...args,offset]);
  return {items:rows.slice(0,50).map(view),rows:rows.slice(0,50),more:rows.length>50};
 }
 async list(s:AffiliateScope,raw:any){
  fields(raw,["kind","offset"]);const k=raw.kind,offset=raw.offset??0;if(!kinds.includes(k)||!Number.isInteger(offset)||offset<0||offset>10000)fail("invalid_input");
  return this.tx(s,async(db,t)=>{if(!this.source(t,k))return {kind:k,source_state:"unavailable",items:[],more:false};const r=await this.listRows(db,s,t,k,offset);return {kind:k,source_state:"available",items:r.items,more:r.more};});
 }
 async detail(s:AffiliateScope,raw:any){
  fields(raw,["kind","id"]);const k=raw.kind,key=raw.id;if(!kinds.includes(k)||!id(key))fail("invalid_input");
  return this.tx(s,async(db,t)=>{
   const r=await this.listRows(db,s,t,k,0,key);if(r.items.length!==1)fail("entity_not_found",404);
   const item=r.items[0],ext:any={};
   if(k==="programs"){
    const definitions=[["offers","affiliate_program_offers","id,title,offer_type AS type,is_active AS enabled"],["steps","affiliate_program_steps","id,title,step_type AS type,is_required AS enabled"],["trainings","affiliate_program_trainings","id,title,content_type AS type,is_required AS enabled"]];
    for(const [name,table,cols] of definitions){const [v]=t[name]?await db.query<any[]>(`SELECT ${cols} FROM ${table} WHERE program_id=? ORDER BY sort_order,id LIMIT 51`,[key]):[[]];ext[name]={available:!!t[name],more:v.length>50,items:v.slice(0,50).map(x=>({id:x.id,title:clip(x.title,160),type:clip(x.type,50),enabled:x.enabled===true}))};}
   }
   if(k==="network"&&t.enrollments&&t.programs){
    const [v]=await db.query<any[]>(`SELECT e.id,p.name AS title,e.status,e.onboarding_completed_at,e.resources_unlocked_at FROM affiliate_program_enrollments e JOIN affiliate_programs p ON p.id=e.program_id AND p.owner_user_id=e.owner_user_id AND p.brand_id=e.brand_id
     WHERE e.owner_user_id=? AND e.brand_id=? AND e.affiliate_id=? ORDER BY e.updated_at DESC,e.id LIMIT 51`,[s.userId,s.brandId,key]);ext.enrollments={available:true,more:v.length>50,items:v.slice(0,50).map(x=>({id:x.id,title:clip(x.title,160),status:enumValue(x.status,["active","suspended","revoked","onboarding"]),onboarding_completed_at:x.onboarding_completed_at,resources_unlocked_at:x.resources_unlocked_at}))};
   }else if(k==="network")ext.enrollments={available:false,items:[],more:false};
   if(k==="applications")ext.application_note=clip(r.rows[0].application_note,1200);
   if(k==="applications"||k==="sales"){
    const entity=k==="applications"?"application":"sale";ext.review_enabled=t.enabled;ext.review=null;ext.entity_revision=entityRevision(item);
    if(t.notes){const [n]=await db.query<any[]>("SELECT revision,disposition,note,updated_at,entity_revision FROM native_affiliate_review_notes WHERE user_id=? AND brand_id=? AND entity_kind=? AND entity_id=?",[s.userId,s.brandId,entity,key]);ext.review=noteView(n[0],ext.entity_revision);}
   }
   return {kind:k,item,...ext,financial_actions_enabled:false};
  });
 }
 async saveReview(s:AffiliateScope,raw:any){
  fields(raw,["kind","id","revision","entity_revision","disposition","note","operation_id","confirm"]);const k=raw.kind,key=raw.id;
  if(!["application","sale"].includes(k)||!id(key)||!op(raw.operation_id)||typeof raw.entity_revision!=="string"||!/^[a-f0-9]{64}$/.test(raw.entity_revision)||raw.confirm!==true||!Number.isSafeInteger(raw.revision)||raw.revision<0||raw.revision>1000000||!dispositions.includes(raw.disposition)||typeof raw.note!=="string"||!raw.note.trim()||raw.note.length>400||/[\x00-\x08\x0b-\x1f\x7f]/.test(raw.note))fail("invalid_review");
  const input={kind:k,id:key,revision:raw.revision,entity_revision:raw.entity_revision,disposition:raw.disposition,note:raw.note.trim()},fingerprint=createHash("sha256").update(JSON.stringify(input)).digest("hex");
  return this.tx(s,async(db,t)=>{
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native_affiliate_review"]);
   const [old]=await db.query<any[]>("SELECT fingerprint,entity_kind,entity_id,revision FROM native_affiliate_review_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,raw.operation_id]);
   if(old.length){if(old[0].fingerprint!==fingerprint)fail("idempotency_conflict",409);return {receipt:{operation_id:raw.operation_id,kind:old[0].entity_kind,id:old[0].entity_id,revision:Number(old[0].revision)}};}
   const host=await this.listRows(db,s,t,k==="application"?"applications":"sales",0,key);if(host.items.length!==1)fail("entity_not_found",404);if(entityRevision(host.items[0])!==input.entity_revision)fail("entity_revision_conflict",409);
   const [cur]=await db.query<any[]>("SELECT revision FROM native_affiliate_review_notes WHERE user_id=? AND brand_id=? AND entity_kind=? AND entity_id=? FOR UPDATE",[s.userId,s.brandId,k,key]);
   if(raw.revision===0&&cur.length||raw.revision!==0&&Number(cur[0]?.revision)!==raw.revision)fail("revision_conflict",409);
   if(raw.revision===0)await db.query("INSERT INTO native_affiliate_review_notes(user_id,brand_id,entity_kind,entity_id,disposition,note,entity_revision) VALUES(?,?,?,?,?,?,?)",[s.userId,s.brandId,k,key,input.disposition,input.note,input.entity_revision]);
   else await db.query("UPDATE native_affiliate_review_notes SET disposition=?,note=?,entity_revision=?,revision=revision+1,updated_at=NOW() WHERE user_id=? AND brand_id=? AND entity_kind=? AND entity_id=? AND revision=?",[input.disposition,input.note,input.entity_revision,s.userId,s.brandId,k,key,raw.revision]);
   const revision=raw.revision+1;await db.query("INSERT INTO native_affiliate_review_receipts(user_id,brand_id,operation_id,fingerprint,entity_kind,entity_id,revision) VALUES(?,?,?,?,?,?,?)",[s.userId,s.brandId,raw.operation_id,fingerprint,k,key,revision]);
   return {receipt:{operation_id:raw.operation_id,kind:k,id:key,revision}};
  },true);
 }
 async receipt(s:AffiliateScope,raw:any){
  fields(raw,["operation_id"]);if(!op(raw.operation_id))fail("invalid_input");
  return this.tx(s,async(db,t)=>{if(!t.receipts)fail("review_unavailable",503);const [r]=await db.query<any[]>("SELECT entity_kind,entity_id,revision FROM native_affiliate_review_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,raw.operation_id]);return {receipt:r.length?{operation_id:raw.operation_id,kind:r[0].entity_kind,id:r[0].entity_id,revision:Number(r[0].revision)}:null};});
 }
}
