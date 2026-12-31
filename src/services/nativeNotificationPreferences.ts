import {createHash,randomUUID} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type PreferenceScope={userId:string;brandId:string};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const eventKey=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_.-]{1,120}$/.test(v);
const rev=(v:any)=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const clean=(v:any,max:number)=>typeof v==="string"?v.replace(/[\x00-\x1f\x7f]/g," ").trim().slice(0,max):"";
const keys=["in_app_enabled","push_enabled","sound_enabled"] as const;
type PreferenceKey=typeof keys[number];
const fields=(raw:any,allowed:string[])=>{if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!allowed.includes(k)))fail("invalid_input");};
const eventCols="e.event_key,e.name,e.description,e.category,e.default_priority,e.default_channel,e.can_push,e.can_sound,e.can_be_disabled_by_user,e.is_critical,e.sound_key,e.updated_at::text AS event_revision";
const prefCols="p.id AS pref_id,p.in_app_enabled,p.push_enabled,p.sound_enabled,p.email_enabled,p.silent_hours_enabled,p.updated_at::text AS pref_revision";
const hash=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
function revision(s:PreferenceScope,r:any){
 return hash([s.userId,r.event_key,r.name,r.description,r.category,r.default_priority,r.default_channel,r.can_push,r.can_sound,r.can_be_disabled_by_user,r.is_critical,r.sound_key,r.event_revision,r.pref_id??null,r.in_app_enabled??null,r.push_enabled??null,r.sound_enabled??null,r.email_enabled??null,r.silent_hours_enabled??null,r.pref_revision??null]);
}
function capabilities(r:any){
 const channels=String(r.default_channel||"").split(",").map(x=>x.trim());
 return {in_app_enabled:channels.includes("in_app"),push_enabled:channels.includes("push")&&r.can_push===true,sound_enabled:r.can_sound===true&&!!r.sound_key};
}
function locked(r:any,key:PreferenceKey){return key==="sound_enabled"?r.is_critical===true:r.can_be_disabled_by_user!==true;}
function view(s:PreferenceScope,r:any,enabled:boolean){
 const cap=capabilities(r);
 const channels=Object.fromEntries(keys.map(key=>{
  const supported=cap[key],mandatory=supported&&locked(r,key);
  // Mirrors shouldDeliverToUser/shouldPlaySound. Inconsistent legacy values
  // remain visible instead of pretending a non-critical notice is delivered.
  const forced=key==="sound_enabled"?r.is_critical===true:r.is_critical===true&&r.can_be_disabled_by_user!==true;
  const value=supported&&(forced||r[key]!==false);
  return [key,{supported,mandatory,value,editable:enabled&&supported&&(!mandatory||!value)}];
 }));
 return {event_key:r.event_key,title:clean(r.name,190)||r.event_key,description:clean(r.description,300),category:clean(r.category,64)||"system",
  priority:["critical","high","normal","low"].includes(r.default_priority)?r.default_priority:"normal",critical:r.is_critical===true,
  inherited:!r.pref_id,revision:revision(s,r),channels};
}
export class NativeNotificationPreferences{
 constructor(private pool=getPool){}
 private async tx<T>(fn:(db:Db)=>Promise<T>,write=false){
  const db=await this.pool().getConnection();
  try{await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");const x=await fn(db);await db.query("COMMIT");return x;}
  catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async ctx(db:Db,s:PreferenceScope,write=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);
  if(b.length!==1)fail("brand_scope_required",403);
  const [tables]=await db.query<any[]>("SELECT to_regclass('notification_event_types') AS events,to_regclass('notification_user_preferences') AS prefs,to_regclass('native_notification_preference_pilot_users') AS pilot,to_regclass('push_subscriptions') AS devices");
  const t=tables[0];
  if(!t.events||!t.prefs)fail("preferences_unavailable",503);
  let enabled=false;
  if(t.pilot&&process.env.NATIVE_NOTIFICATION_PREFERENCES_ENABLED==="true"){
   const [rows]=await db.query<any[]>("SELECT enabled FROM native_notification_preference_pilot_users WHERE user_id=?"+(write?" FOR SHARE":""),[s.userId]);enabled=rows.length===1&&rows[0].enabled===true;
  }
  if(write&&!enabled)fail("pilot_disabled",403);
  return {enabled,devices:!!t.devices};
 }
 private async snapshot(db:Db,s:PreferenceScope,ctx:{enabled:boolean;devices:boolean}){
  const [rows]=await db.query<any[]>(`SELECT ${eventCols},${prefCols}
   FROM notification_event_types e LEFT JOIN notification_user_preferences p ON p.event_key=e.event_key AND p.user_id=? AND p.app_context='admin'
   WHERE e.app_target='admin' AND e.is_active=TRUE AND e.event_key ~ '^[a-zA-Z0-9_.-]{1,120}$'
   ORDER BY e.category,e.name,e.event_key LIMIT 201`,[s.userId]);
  if(!rows.length||rows.length>200||new Set(rows.map(r=>r.event_key)).size!==rows.length)fail("preferences_unavailable",503);
  let count:number|null=null;
  if(ctx.devices){
   const [devices]=await db.query<any[]>("SELECT COUNT(*)::int AS count FROM push_subscriptions WHERE user_id=? AND app_context='admin' AND is_active=TRUE AND permission_status='granted'",[s.userId]);
   count=Number(devices[0]?.count??0);
  }
  return {scope:"account_admin",mutation_enabled:ctx.enabled,events:rows.map(r=>view(s,r,ctx.enabled)),registered_admin_devices:count,
   native_device_registration:"pending_brand_isolation",native_push_enabled:false};
 }
 async list(s:PreferenceScope,raw:any){
  fields(raw,[]);
  return this.tx(async db=>this.snapshot(db,s,await this.ctx(db,s)));
 }
 async save(s:PreferenceScope,raw:any){
  fields(raw,["scope","confirm","changes"]);
  if(raw.scope!=="account_admin"||raw.confirm!==true||!Array.isArray(raw.changes)||!raw.changes.length||raw.changes.length>80)fail("confirmation_required");
  const seen=new Set();
  const changes=raw.changes.map((c:any)=>{
   fields(c,["event_key","revision","patch"]);fields(c.patch,[...keys]);
   if(!eventKey(c.event_key)||seen.has(c.event_key)||!rev(c.revision)||!Object.keys(c.patch).length||Object.values(c.patch).some(v=>typeof v!=="boolean"))fail("invalid_input");
   seen.add(c.event_key);return c as {event_key:string;revision:string;patch:Partial<Record<PreferenceKey,boolean>>};
  }).sort((a:any,b:any)=>a.event_key.localeCompare(b.event_key));
  return this.tx(async db=>{
   const ctx=await this.ctx(db,s,true);
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext('native_account_notification_preferences'))",[s.userId]);
   for(const c of changes){
    const [events]=await db.query<any[]>(`SELECT ${eventCols} FROM notification_event_types e
     WHERE e.event_key=? AND e.app_target='admin' AND e.is_active=TRUE FOR SHARE OF e`,[c.event_key]);
    if(events.length!==1)fail("event_not_found",404);
    const [prefs]=await db.query<any[]>(`SELECT ${prefCols} FROM notification_user_preferences p WHERE p.user_id=? AND p.app_context='admin' AND p.event_key=? FOR UPDATE OF p`,[s.userId,c.event_key]);
    if(prefs.length>1)fail("preferences_unavailable",503);
    const r={...events[0],...(prefs[0]??{})};
    if(revision(s,r)!==c.revision)fail("revision_conflict",409);
    const cap=capabilities(r);
    for(const key of Object.keys(c.patch) as PreferenceKey[]){
     if(!cap[key])fail("unsupported_channel",409);
     if(locked(r,key)&&c.patch[key]===false)fail("mandatory_event",409);
    }
    if(prefs[0]){
     const update=Object.keys(c.patch) as PreferenceKey[];
     await db.query("UPDATE notification_user_preferences SET "+update.map(k=>k+"=?").join(",")+",updated_at=NOW() WHERE id=? AND user_id=? AND app_context='admin' AND event_key=?",[...update.map(k=>c.patch[k]),prefs[0].pref_id,s.userId,c.event_key]);
    }else{
     await db.query(`INSERT INTO notification_user_preferences(id,user_id,app_context,event_key,category,push_enabled,in_app_enabled,sound_enabled,email_enabled,silent_hours_enabled)
      VALUES (?,?,'admin',?,?,?,?,?,FALSE,TRUE)`,[randomUUID(),s.userId,c.event_key,r.category,c.patch.push_enabled??true,c.patch.in_app_enabled??true,c.patch.sound_enabled??true]);
    }
   }
   return this.snapshot(db,s,ctx);
  },true);
 }
}
