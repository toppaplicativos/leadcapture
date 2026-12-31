import {createHash} from "crypto";
import bcrypt from "bcryptjs";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type AccountSettingsScope={userId:string;brandId:string};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const rev=(v:any)=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const op=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const fields=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");};
const profileCols="id,name,email,to_jsonb(u)->>'phone' AS phone,role,account_kind,is_active,updated_at::text AS updated_revision";
const revision=(r:any)=>createHash("sha256").update(JSON.stringify([r.id,r.name??null,r.email??null,r.phone??null,r.role,r.account_kind,r.is_active,r.updated_revision])).digest("hex");
const view=(r:any)=>({id:r.id,name:String(r.name??"").slice(0,120),email:String(r.email??"").slice(0,190),phone:String(r.phone??"").slice(0,30),role:r.role,account_kind:"org",revision:revision(r)});
export class NativeAccountSettings{
 constructor(private pool=getPool){}
 private async context(db:Db,s:AccountSettingsScope,write=false,includeHash=false,allowRetire=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);if(b.length!==1)fail("brand_scope_required",403);
  const [u]=await db.query<any[]>(`SELECT ${profileCols}${includeHash?",password_hash":""} FROM users u WHERE id=? AND account_kind='org' AND role IN ('org','admin') AND is_active=TRUE AND COALESCE(is_super_admin,FALSE)=FALSE`+(write?" FOR UPDATE":""),[s.userId]);if(u.length!==1)fail("account_unavailable",403);
  const [t]=await db.query<any[]>("SELECT to_regclass('native_account_settings_pilot_users') AS pilot,to_regclass('native_account_password_rate') AS rate,to_regclass('native_account_password_receipts') AS receipts");
  let enabled=false;
  if(t[0].pilot&&t[0].rate&&t[0].receipts&&process.env.NATIVE_ACCOUNT_SETTINGS_ENABLED==="true"){
   const [p]=await db.query<any[]>("SELECT enabled FROM native_account_settings_pilot_users WHERE user_id=?"+(write?" FOR SHARE":""),[s.userId]);enabled=p.length===1&&p[0].enabled===true;
  }
  if(write&&!enabled&&!allowRetire)fail("pilot_disabled",403);
  return {user:u[0],enabled,receipts:!!t[0].receipts};
 }
 private async tx<T>(work:(db:Db)=>Promise<T>,write=false){
  const db=await this.pool().getConnection();try{await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");const out=await work(db);await db.query("COMMIT");return out;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private output(ctx:any){return {scope:"account_org",profile:view(ctx.user),mutation_enabled:ctx.enabled,email_editable:false,legacy_sessions_revoked:false};}
 async read(s:AccountSettingsScope,raw:any){
  fields(raw,[]);
  return this.tx(async db=>{
   const ctx=await this.context(db,s);
   const [brands]=await db.query<any[]>(`SELECT id,name,status,slug,COALESCE(is_default,FALSE) AS is_default
    FROM brand_units WHERE user_id=? ORDER BY is_default DESC,name,id LIMIT 101`,[s.userId]);
   const [active]=await db.query<any[]>("SELECT active_brand_id FROM user_brand_context WHERE user_id=?",[s.userId]);
   if(brands.length>100)fail("brand_list_limit",503);
   return {...this.output(ctx),brands:brands.map(b=>({id:b.id,name:String(b.name??"").slice(0,120),status:["active","suspended","archived"].includes(b.status)?b.status:"unknown",slug:String(b.slug??"").slice(0,140),is_default:b.is_default===true})),active_brand_id:active[0]?.active_brand_id??null};
  });
 }
 async save(s:AccountSettingsScope,raw:any){
  fields(raw,["scope","revision","confirm","name","phone"]);
  if(raw.scope!=="account_org"||!rev(raw.revision)||raw.confirm!==true||typeof raw.name!=="string"||!raw.name.trim()||raw.name.length>120||/[\x00-\x1f\x7f]/.test(raw.name)||typeof raw.phone!=="string"||raw.phone.length>30||raw.phone.trim()&&(!/^\+?[0-9 ()-]+$/.test(raw.phone.trim())||raw.phone.replace(/\D/g,"").length<8||raw.phone.replace(/\D/g,"").length>15))fail("invalid_profile");
  return this.tx(async db=>{
   const ctx=await this.context(db,s,true);
   if(revision(ctx.user)!==raw.revision)fail("revision_conflict",409);
   await db.query("UPDATE users SET name=?,phone=?,updated_at=NOW() WHERE id=? AND account_kind='org' AND is_active=TRUE",[raw.name.trim(),raw.phone.trim()||null,s.userId]);
   const [updated]=await db.query<any[]>(`SELECT ${profileCols} FROM users u WHERE id=?`,[s.userId]);if(updated.length!==1)fail("account_unavailable",503);
   return this.output({...ctx,user:updated[0]});
  },true);
 }
 async password(s:AccountSettingsScope,raw:any){
  fields(raw,["scope","revision","confirm","operation_id","current_password","new_password"]);
  if(raw.scope!=="account_org"||!rev(raw.revision)||raw.confirm!==true||!op(raw.operation_id)||typeof raw.current_password!=="string"||typeof raw.new_password!=="string"||
    !raw.current_password.trim()||Buffer.byteLength(raw.current_password,"utf8")>72||raw.current_password.includes("\0")||raw.new_password!==raw.new_password.trim()||
    [...raw.new_password].length<12||Buffer.byteLength(raw.new_password,"utf8")>72||raw.new_password.includes("\0")||raw.new_password===raw.current_password.trim())fail("invalid_password");
  return this.tx(async db=>{
   const ctx=await this.context(db,s,true,true);
   const [existing]=await db.query<any[]>("SELECT operation_id,state FROM native_account_password_receipts WHERE user_id=? AND operation_id=?",[s.userId,raw.operation_id]);
   // Receipt proves operation committed, never verifies supplied secrets again.
   if(existing.length)return {outcome:existing[0].state,operation_id:raw.operation_id,legacy_sessions_revoked:false};
   if(revision(ctx.user)!==raw.revision)fail("revision_conflict",409);
   await db.query("DELETE FROM native_account_password_rate WHERE user_id=? AND bucket<now()-interval '2 days'",[s.userId]);
   await db.query(`INSERT INTO native_account_password_rate(user_id,bucket,attempts)
    VALUES(?,date_trunc('hour',now())+floor(extract(minute from now())/15)*interval '15 min',1)
    ON CONFLICT(user_id,bucket) DO UPDATE SET attempts=native_account_password_rate.attempts+1 WHERE native_account_password_rate.attempts<5`,[s.userId]);
   const [r]=await db.query<any[]>("SELECT attempts FROM native_account_password_rate WHERE user_id=? AND bucket=date_trunc('hour',now())+floor(extract(minute from now())/15)*interval '15 min'",[s.userId]);
   // At most 4 bcrypt checks in a bucket (the fifth reserves the cooldown).
   if(Number(r[0]?.attempts??5)>=5)return {outcome:"rate_limited"};
   let ok=false;try{ok=await bcrypt.compare(raw.current_password.trim(),ctx.user.password_hash);}catch{}
   if(!ok)return {outcome:"current_password_invalid"};
   const hash=await bcrypt.hash(raw.new_password,12);
   await db.query("UPDATE users SET password_hash=?,updated_at=NOW() WHERE id=? AND account_kind='org' AND is_active=TRUE",[hash,s.userId]);
   await db.query("INSERT INTO native_account_password_receipts(user_id,operation_id) VALUES(?,?)",[s.userId,raw.operation_id]);
   return {outcome:"committed",operation_id:raw.operation_id,legacy_sessions_revoked:false};
  },true);
 }
 async receipt(s:AccountSettingsScope,raw:any){
  fields(raw,["operation_id","retire"]);if(!op(raw.operation_id)||typeof raw.retire!=="boolean")fail("invalid_input");
  return this.tx(async db=>{
   const ctx=await this.context(db,s,raw.retire,false,true);if(!ctx.receipts)fail("receipt_unavailable",503);
   const [r]=await db.query<any[]>("SELECT operation_id,state FROM native_account_password_receipts WHERE user_id=? AND operation_id=?",[s.userId,raw.operation_id]);
   if(r.length)return {outcome:r[0].state,operation_id:raw.operation_id,legacy_sessions_revoked:false};
   if(!raw.retire)return {outcome:"unconfirmed",operation_id:raw.operation_id,legacy_sessions_revoked:false};
   await db.query("INSERT INTO native_account_password_receipts(user_id,operation_id,state) VALUES(?,?,'retired')",[s.userId,raw.operation_id]);
   return {outcome:"retired",operation_id:raw.operation_id,legacy_sessions_revoked:false};
  },raw.retire);
 }
}
