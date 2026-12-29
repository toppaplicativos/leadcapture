import {createHash} from "crypto";
import bcrypt from "bcryptjs";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,100}$/.test(v);
const op=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const requestId=(v:any)=>typeof v==="string"&&/^[a-f0-9]{48}$/.test(v);
const fields=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");};
const projection="id,operation_id,status,revision,created_at,updated_at,request_type";
const out=(r:any)=>r?{id:r.id,operation_id:r.operation_id,status:r.status,revision:Number(r.revision),created_at:new Date(r.created_at).toISOString(),updated_at:new Date(r.updated_at).toISOString(),request_type:"delete_account",deletion_completed:false}:null;
function validPassword(p:any){return typeof p==="string"&&!!p.trim()&&Buffer.byteLength(p,"utf8")<=72&&!p.includes("\0");}
function key(u:string,operation:string){return createHash("sha256").update(JSON.stringify(["privacy-request-v1",u,operation])).digest("hex").slice(0,48);}
export class NativePrivacyIntake{
 constructor(private pool=getPool){}
 private async tx<T>(work:(db:Db)=>Promise<T>,write=false){
  const db=await this.pool().getConnection();try{await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");const r=await work(db);await db.query("COMMIT");return r;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async context(db:Db,user:string,write=false,withHash=false){
  if(!id(user))fail("account_required",403);
  // Rights belong to the account, not a brand/plan. The current Flutter client
  // supports organization owners. No plan/maintenance/brand admission here.
  const [rows]=await db.query<any[]>(`SELECT id${withHash?",password_hash":""} FROM users WHERE id=? AND account_kind='org' AND role IN ('org','admin') AND is_active=TRUE AND COALESCE(is_super_admin,FALSE)=FALSE${write?" FOR UPDATE":""}`,[user]);if(rows.length!==1)fail("account_required",403);
  const [t]=await db.query<any[]>("SELECT to_regclass('native_privacy_pilot_users') AS p,to_regclass('native_privacy_requests') AS r,to_regclass('native_privacy_rate') AS a");
  const available=!!(t[0].p&&t[0].r&&t[0].a);let enabled=false;if(available&&process.env.NATIVE_PRIVACY_INTAKE_ENABLED==="true"){const [r]=await db.query<any[]>("SELECT enabled FROM native_privacy_pilot_users WHERE user_id=?"+(write?" FOR SHARE":""),[user]);enabled=r[0]?.enabled===true;}
  return {user:rows[0],available,enabled};
 }
 private async checkPassword(db:Db,user:string,password:string,hash:string){
  await db.query("DELETE FROM native_privacy_rate WHERE user_id=? AND bucket<now()-interval '2 days'",[user]);
  await db.query(`INSERT INTO native_privacy_rate(user_id,bucket,attempts) VALUES(?,date_trunc('hour',now())+floor(extract(minute from now())/15)*interval '15 min',1)
  ON CONFLICT(user_id,bucket) DO UPDATE SET attempts=native_privacy_rate.attempts+1 WHERE native_privacy_rate.attempts<5`,[user]);
  const [rows]=await db.query<any[]>("SELECT attempts FROM native_privacy_rate WHERE user_id=? AND bucket=date_trunc('hour',now())+floor(extract(minute from now())/15)*interval '15 min'",[user]);
  if(Number(rows[0]?.attempts??5)>=5)return "rate_limited";
  let ok=false;try{ok=await bcrypt.compare(password.trim(),hash);}catch{}return ok?"ok":"password_invalid";
 }
 async read(user:string,raw:any){
  fields(raw,[]);
  return this.tx(async db=>{const ctx=await this.context(db,user);const [r]=ctx.available?await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE user_id=? AND status<>'retired' ORDER BY created_at DESC,id LIMIT 21`,[user]):[[]];
   return {scope:"account_org",intake_enabled:ctx.enabled,history_available:ctx.available,requests:r.slice(0,20).map(out),more:r.length>20,automatic_deletion:false,request_not_deletion:true};
  });
 }
 async create(user:string,raw:any){
  fields(raw,["operation_id","request_type","confirm","password","phrase"]);
  if(!op(raw.operation_id)||raw.request_type!=="delete_account"||raw.confirm!==true||raw.phrase!=="SOLICITAR EXCLUSAO"||!validPassword(raw.password))fail("invalid_request");
  return this.tx(async db=>{const ctx=await this.context(db,user,true,true);if(!ctx.available||!ctx.enabled)fail("pilot_disabled",403);
   const [existing]=await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE user_id=? AND operation_id=?`,[user,raw.operation_id]);if(existing.length)return {outcome:existing[0].status==="retired"?"retired":"recorded",request:out(existing[0])};
   const [active]=await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE user_id=? AND status IN ('pending','acknowledged')`,[user]);if(active.length){await db.query("INSERT INTO native_privacy_requests(id,user_id,operation_id,status) VALUES(?,?,?,'retired')",[key(user,raw.operation_id),user,raw.operation_id]);return {outcome:"already_open",request:out(active[0])};}
   const checked=await this.checkPassword(db,user,raw.password,ctx.user.password_hash);if(checked!=="ok")return {outcome:checked,request:null};
   const target=key(user,raw.operation_id);await db.query("INSERT INTO native_privacy_requests(id,user_id,operation_id,status) VALUES(?,?,?,'pending')",[target,user,raw.operation_id]);
   const [saved]=await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE user_id=? AND id=?`,[user,target]);return {outcome:"recorded",request:out(saved[0])};
  },true);
 }
 async receipt(user:string,raw:any){
  fields(raw,["operation_id","retire"]);if(!op(raw.operation_id)||typeof raw.retire!=="boolean")fail("invalid_request");
  return this.tx(async db=>{const ctx=await this.context(db,user,raw.retire);if(!ctx.available)fail("receipt_unavailable",503);
   const [r]=await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE user_id=? AND operation_id=?`,[user,raw.operation_id]);
   if(r.length)return {outcome:r[0].status==="retired"?"retired":"recorded",request:out(r[0])};
   if(!raw.retire)return {outcome:"unconfirmed",request:null};
   await db.query("INSERT INTO native_privacy_requests(id,user_id,operation_id,status) VALUES(?,?,?,'retired')",[key(user,raw.operation_id),user,raw.operation_id]);return {outcome:"retired",request:null};
  },raw.retire);
 }
 async withdraw(user:string,raw:any){
  fields(raw,["id","revision","confirm","password"]);
  if(!requestId(raw.id)||!Number.isInteger(raw.revision)||raw.revision<1||raw.confirm!==true||!validPassword(raw.password))fail("invalid_request");
  return this.tx(async db=>{const ctx=await this.context(db,user,true,true);if(!ctx.available)fail("request_unavailable",503);
   const [r]=await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE user_id=? AND id=? FOR UPDATE`,[user,raw.id]);if(r.length!==1||r[0].status==="retired")fail("request_unavailable",404);
   if(r[0].status==="withdrawn")return {outcome:"recorded",request:out(r[0])};
   if(Number(r[0].revision)!==raw.revision)fail("revision_conflict",409);
   const checked=await this.checkPassword(db,user,raw.password,ctx.user.password_hash);if(checked!=="ok")return {outcome:checked,request:null};
   await db.query("UPDATE native_privacy_requests SET status='withdrawn',revision=revision+1,updated_at=NOW() WHERE user_id=? AND id=?",[user,raw.id]);
   const [after]=await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE user_id=? AND id=?`,[user,raw.id]);return {outcome:"recorded",request:out(after[0])};
  },true);
 }
 private async admin(db:Db,user:string,write=false){
  if(!id(user))fail("platform_required",403);
  const [r]=await db.query<any[]>("SELECT id FROM users WHERE id=? AND account_kind='platform' AND is_super_admin=TRUE AND is_active=TRUE"+(write?" FOR SHARE":""),[user]);if(r.length!==1)fail("platform_required",403);
 }
 async queue(admin:string,raw:any){
  fields(raw,["offset"]);const offset=raw.offset??0;if(!Number.isInteger(offset)||offset<0||offset>2000)fail("invalid_input");
  return this.tx(async db=>{await this.admin(db,admin);const [r]=await db.query<any[]>(`SELECT user_id,${projection} FROM native_privacy_requests WHERE status IN ('pending','acknowledged') ORDER BY created_at,id LIMIT 41 OFFSET ?`,[offset]);
   return {items:r.slice(0,40).map(row=>{const {operation_id,...item}=out(row)!;return {...item,subject_user_id:row.user_id};}),more:r.length>40,automatic_deletion:false,retention_review_required:true};
  });
 }
 async acknowledge(admin:string,raw:any){
  fields(raw,["id","revision","confirm"]);if(!requestId(raw.id)||!Number.isInteger(raw.revision)||raw.confirm!==true)fail("invalid_input");
  return this.tx(async db=>{await this.admin(db,admin,true);const [r]=await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE id=? AND status IN ('pending','acknowledged') FOR UPDATE`,[raw.id]);if(r.length!==1)fail("request_unavailable",404);if(r[0].status==="acknowledged")return {request:out(r[0]),automatic_deletion:false};if(Number(r[0].revision)!==raw.revision)fail("revision_conflict",409);
   await db.query("UPDATE native_privacy_requests SET status='acknowledged',acknowledged_by=?,revision=revision+1,updated_at=NOW() WHERE id=? AND status='pending'",[admin,raw.id]);
   const [after]=await db.query<any[]>(`SELECT ${projection} FROM native_privacy_requests WHERE id=?`,[raw.id]);return {request:out(after[0]),automatic_deletion:false};
  },true);
 }
}
