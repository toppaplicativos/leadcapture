import {createHash} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type TaskScope={userId:string;brandId:string};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const op=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const rev=(v:any)=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const hash=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const fields=(raw:any,keys:string[])=>{if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!keys.includes(k)))fail("invalid_input");};
const clean=(v:any,n:number)=>typeof v==="string"?v.replace(/[\x00-\x1f\x7f]/g," ").trim().slice(0,n):"";
const active=["open","in_progress","waiting","escalated"];
const end=["completed","cancelled","expired","reassigned"];
const transitions:Record<string,string[]>={open:["in_progress","waiting","completed","cancelled"],in_progress:["waiting","completed","cancelled"],waiting:["in_progress","completed","cancelled"],escalated:["in_progress","waiting","completed","cancelled"]};
const scopeWhere="organization_id=? AND assigned_to_user_id=? AND app_context='admin' AND id ~ '^[a-zA-Z0-9_-]{1,64}$'";
const format="YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"";
const projection=`SELECT id,title,description,status,priority,action_type,requires_confirmation,requires_evidence,sla_minutes,
 to_char(created_at,'${format}') AS created_key,to_char(due_at,'${format}') AS due_key,to_char(updated_at,'${format}') AS updated_key,to_char(completed_at,'${format}') AS completed_key,
 metadata_json::text AS private_meta,entity_type,entity_id,source_event_key,
 due_at IS NOT NULL AND due_at<clock_timestamp() AT TIME ZONE 'UTC' AND status IN ('open','in_progress','waiting','escalated') AS overdue
 FROM platform_actions`;
const revision=(s:TaskScope,r:any)=>hash([s.userId,s.brandId,r.id,r.title,r.description,r.status,r.priority,r.action_type,r.requires_confirmation,r.requires_evidence,r.sla_minutes,r.created_key,r.due_key,r.updated_key,r.completed_key,r.private_meta,r.entity_type,r.entity_id,r.source_event_key]);
const routeFor=(type:string)=>({
 reply_lead:"/mensagens",send_proposal:"/leads",call_customer:"/clientes",reconnect_whatsapp:"/whatsapp",
 separate_order:"/pedidos",update_stock:"/estoque",perform_post_sale:"/clientes",
} as Record<string,string>)[type]??null;
function view(s:TaskScope,r:any,enabled:boolean){
 let completionNote:string|null=null;
 try{const meta=JSON.parse(r.private_meta||"{}");if(typeof meta?.completion_notes==="string")completionNote=clean(meta.completion_notes,400)||null;}catch{}
 const actions=enabled?(transitions[r.status]??[]).filter(a=>!r.requires_evidence||!["completed","cancelled"].includes(a)):[];
 return {id:r.id,title:clean(r.title,190)||"Tarefa",description:clean(r.description,2500),status:r.status,priority:["low","normal","high","urgent","critical"].includes(r.priority)?r.priority:"normal",action_type:clean(r.action_type,64),
  created_at:r.created_key,due_at:r.due_key,completed_at:r.completed_key,overdue:r.overdue===true,
  requires_confirmation:r.requires_confirmation===true,requires_evidence:r.requires_evidence===true,sla_minutes:r.sla_minutes==null?null:Number(r.sla_minutes),
  revision:revision(s,r),actions,completion_note:completionNote,route:routeFor(r.action_type)};
}
export class NativePlatformActions{
 constructor(private pool=getPool){}
 private async tx<T>(fn:(db:Db)=>Promise<T>,write=false){
  const db=await this.pool().getConnection();
  try{await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");const result=await fn(db);await db.query("COMMIT");return result;}
  catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async context(db:Db,s:TaskScope,write=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const [brand]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);
  if(brand.length!==1)fail("brand_scope_required",403);
  const [tables]=await db.query<any[]>("SELECT to_regclass('platform_actions') AS actions,to_regclass('action_logs') AS logs,to_regclass('native_platform_action_receipts') AS receipts,to_regclass('native_notifications_pilot_brands') AS pilot");
  if(!tables[0]?.actions)fail("actions_unavailable",503);
  let enabled=false;
  if(tables[0].logs&&tables[0].receipts&&tables[0].pilot&&process.env.NATIVE_PLATFORM_ACTIONS_ENABLED==="true"){
   const [rows]=await db.query<any[]>("SELECT enabled FROM native_notifications_pilot_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),[s.userId,s.brandId]);
   enabled=rows.length===1&&rows[0].enabled===true;
  }
  if(write&&!enabled)fail("pilot_disabled",403);
  return {enabled,receipts:!!tables[0].receipts};
 }
 private args(s:TaskScope){return [s.brandId,s.userId];}
 async list(s:TaskScope,raw:any){
  fields(raw,["filter","search","offset"]);
  const filter=raw.filter??"open",search=raw.search??"",offset=raw.offset??0;
  if(!["open","overdue","closed","all"].includes(filter)||typeof search!=="string"||search.length>120||/[\x00-\x1f\x7f]/.test(search)||!Number.isInteger(offset)||offset<0||offset>1000)fail("invalid_filter");
  return this.tx(async db=>{
   const ctx=await this.context(db,s),args=this.args(s);
   const [counts]=await db.query<any[]>(`SELECT COUNT(*) FILTER(WHERE status IN ('open','in_progress','waiting','escalated'))::int AS open,
    COUNT(*) FILTER(WHERE status IN ('open','in_progress','waiting','escalated') AND due_at IS NOT NULL AND due_at<clock_timestamp() AT TIME ZONE 'UTC')::int AS overdue,
    COUNT(*) FILTER(WHERE status IN ('completed','cancelled','expired','reassigned'))::int AS closed FROM platform_actions WHERE ${scopeWhere} AND created_at IS NOT NULL`,args);
   let where=scopeWhere+" AND created_at IS NOT NULL AND status IN ('open','in_progress','waiting','escalated','completed','cancelled','expired','reassigned')";
   if(filter==="open"||filter==="overdue")where+=" AND status IN ('open','in_progress','waiting','escalated')";
   if(filter==="closed")where+=" AND status IN ('completed','cancelled','expired','reassigned')";
   if(filter==="overdue")where+=" AND due_at IS NOT NULL AND due_at<clock_timestamp() AT TIME ZONE 'UTC'";
   const p=[...args] as any[];
   if(search.trim()){where+=" AND position(lower(?) in lower(title||' '||COALESCE(description,'')))>0";p.push(search.trim());}
   const [rows]=await db.query<any[]>(projection+" WHERE "+where+
    " ORDER BY CASE priority WHEN 'critical' THEN 0 WHEN 'urgent' THEN 1 WHEN 'high' THEN 2 WHEN 'normal' THEN 3 ELSE 4 END,due_at ASC NULLS LAST,created_at DESC,id DESC LIMIT 26 OFFSET ?",[...p,offset]);
   const c=counts[0];return {filter,offset,mutation_enabled:ctx.enabled,counts:{open:Number(c.open),overdue:Number(c.overdue),closed:Number(c.closed)},items:rows.slice(0,25).map(r=>view(s,r,ctx.enabled)),more:rows.length>25&&offset+25<=1000};
  });
 }
 private async receipt(db:Db,s:TaskScope,operation:string){
  await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native-task:"+operation]);
  const [rows]=await db.query<any[]>("SELECT fingerprint,result FROM native_platform_action_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,operation]);
  return rows[0]??null;
 }
 private result(row:any){return typeof row.result==="string"?JSON.parse(row.result):row.result;}
 async recover(s:TaskScope,raw:any){
  fields(raw,["operation_id","retire"]);if(!op(raw.operation_id)||typeof raw.retire!=="boolean")fail("invalid_input");
  return this.tx(async db=>{
   const ctx=await this.context(db,s);if(!ctx.receipts)fail("actions_unavailable",503);
   const old=await this.receipt(db,s,raw.operation_id);
   if(old)return this.result(old);
   if(!raw.retire)return {operation_id:raw.operation_id,state:"unknown"};
   if(!ctx.enabled)fail("pilot_disabled",403);
   const result={operation_id:raw.operation_id,state:"retired"};
   await db.query("INSERT INTO native_platform_action_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES (?,?,?,'retired',?::jsonb)",[s.userId,s.brandId,raw.operation_id,JSON.stringify(result)]);
   return result;
  },raw.retire===true);
 }
 async transition(s:TaskScope,key:string,raw:any){
  fields(raw,["operation_id","revision","status","note","confirm"]);
  const target=raw.status,note=raw.note??"";
  if(!id(key)||!op(raw.operation_id)||!rev(raw.revision)||raw.confirm!==true||!["in_progress","waiting","completed","cancelled"].includes(target)||typeof note!=="string"||note.trim().length>400||/[\x00-\x1f\x7f]/.test(note))fail("confirmation_required");
  const fingerprint=hash([key,raw.revision,target,note.trim()]);
  return this.tx(async db=>{
   await this.context(db,s,true);
   const old=await this.receipt(db,s,raw.operation_id);
   if(old){if(old.fingerprint!==fingerprint)fail("operation_conflict",409);return this.result(old);}
   const [rows]=await db.query<any[]>(projection+" WHERE "+scopeWhere+" AND id=? FOR UPDATE",[...this.args(s),key]);
   if(rows.length!==1)fail("task_not_found",404);
   const cur=rows[0];
   if(revision(s,cur)!==raw.revision)fail("revision_conflict",409);
   if(!(transitions[cur.status]??[]).includes(target)||cur.completed_key!==null)fail("invalid_transition",409);
   if(cur.requires_evidence===true&&["completed","cancelled"].includes(target))fail("evidence_required",409);
   const terminal=["completed","cancelled"].includes(target);
   if(note.trim()&&!terminal)fail("invalid_input");
   let meta:Record<string,unknown>={};
   if(cur.private_meta){try{const val=JSON.parse(cur.private_meta);if(val&&typeof val==="object"&&!Array.isArray(val))meta=val;else fail("invalid_task_metadata",409);}catch{fail("invalid_task_metadata",409);}}
   const hasNote=terminal&&!!note.trim();
   if(hasNote)meta.completion_notes=note.trim();
   await db.query(`UPDATE platform_actions SET status=?,completed_at=CASE WHEN ? THEN NOW() ELSE completed_at END,updated_at=NOW()${hasNote?",metadata_json=?::jsonb":""}
     WHERE ${scopeWhere} AND id=?`,[target,terminal,...(hasNote?[JSON.stringify(meta)]:[]),...this.args(s),key]);
   const [updated]=await db.query<any[]>(projection+" WHERE "+scopeWhere+" AND id=?",[...this.args(s),key]);
   if(updated.length!==1||updated[0].status!==target)fail("transition_unconfirmed",503);
   await db.query("INSERT INTO action_logs(action_id,user_id,event_type,message,metadata_json) VALUES (?,?,'native_status_changed','Estado da tarefa atualizado',?::jsonb)",[key,s.userId,JSON.stringify({operation_id:raw.operation_id,from:cur.status,to:target})]);
   const result={operation_id:raw.operation_id,state:"committed",task:view(s,updated[0],true)};
   await db.query("INSERT INTO native_platform_action_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES (?,?,?,?,?::jsonb)",[s.userId,s.brandId,raw.operation_id,fingerprint,JSON.stringify(result)]);
   return result;
  },true);
 }
}
