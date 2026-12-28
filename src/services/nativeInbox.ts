import { createHash } from "crypto";
import { getPool, query, queryOne, update } from "../config/database";

export type InboxScope = { userId: string; brandId: string };
export type SendReceipt = { operation_id: string; conversation_id: string; state: "pending"|"confirmed"|"uncertain"|"blocked"|"cancelled"|"reviewed"; remote_id?: string|null; updated_at?: string; reason?: string|null };
export class NativeInboxError extends Error {
  constructor(public code:string, public status=400){ super(code); }
}
const scopeSql = "i.created_by = ? AND i.brand_id = ? AND i.owner_type = 'admin'";
const args = (s:InboxScope)=>[s.userId,s.brandId];
const receiptSql = "user_id = ? AND brand_id = ? AND conversation_id = ?";
const projection = "operation_id, conversation_id, state, remote_id, reason, updated_at";
const ownedSql = `SELECT c.id,c.instance_id,c.remote_jid,c.contact_phone,c.status,c.is_group,i.status AS instance_status,to_jsonb(i)->>'phone' AS instance_phone
  FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id
  WHERE ${scopeSql} AND c.id=? LIMIT 1`;
const validOp = (v:unknown)=>typeof v==="string"&&/^[0-9a-f]{32}$/.test(v);
const validId = (v:unknown)=>typeof v==="string"&&/^[a-zA-Z0-9_:-]{1,120}$/.test(v);
export function parseReply(body:any) {
  const text=typeof body?.message==="string"?body.message.trim():"";
  if(!validOp(body?.operationId)||!text||text.length>4096)throw new NativeInboxError("invalid_reply");
  return {operationId:String(body.operationId),text,hash:createHash("sha256").update(text).digest("hex")};
}
export function directReplyPhone(c:any):string|null {
  const match=String(c?.remote_jid||"").match(/^([1-9][0-9]{9,14})@s\.whatsapp\.net$/);
  const phone=String(c?.contact_phone||"").replace(/\D/g,"");
  const self=String(c?.instance_phone||"").replace(/\D/g,"");
  if (!match || (self&&self===match[1]) || (phone && phone!==match[1]) || c?.is_group===true || c?.is_group===1 || c?.is_group==="1" || c?.is_group==="true") return null;
  return match[1];
}
let init:Promise<void>|undefined;
async function schema(){
  if(!init)init=(async()=>{
    await query(`CREATE TABLE IF NOT EXISTS native_inbox_replies (
      user_id TEXT NOT NULL,brand_id TEXT NOT NULL,conversation_id TEXT NOT NULL,operation_id TEXT NOT NULL,
      fingerprint TEXT NOT NULL,state TEXT NOT NULL CHECK(state IN ('pending','confirmed','uncertain','blocked','cancelled','reviewed')),
      remote_id TEXT NULL,reason TEXT NULL,created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),PRIMARY KEY(user_id,brand_id,conversation_id,operation_id)
    )`);
    await query("ALTER TABLE native_inbox_replies ENABLE ROW LEVEL SECURITY");
    await query(`CREATE UNIQUE INDEX IF NOT EXISTS native_inbox_one_pending ON native_inbox_replies(user_id,brand_id,conversation_id)
      WHERE state IN ('pending','uncertain')`);
  })().catch(e=>{init=undefined;throw e;});
  await init;
}
export class NativeInboxStore {
  async owned(s:InboxScope,id:string){
    if(!validId(id))throw new NativeInboxError("invalid_conversation");
    const c=await queryOne<any>(ownedSql,[...args(s),id]);
    if(!c)throw new NativeInboxError("conversation_not_found",404);
    return c;
  }
  async list(s:InboxScope,opts:{search:string;filter:string;offset:number;limit:number}){
    let where=scopeSql + " AND (c.remote_jid LIKE '%@s.whatsapp.net' OR c.remote_jid LIKE '%@g.us' OR c.remote_jid LIKE '%@lid')";
    const params:any[]=args(s);
    if(opts.search){where+=" AND (c.contact_name ILIKE ? OR c.contact_phone LIKE ? OR c.remote_jid LIKE ? OR to_jsonb(c)->>'contact_push_name' ILIKE ?)";
      const term="%"+opts.search+"%";params.push(term,term,term,term);}
    if(opts.filter==="unread")where+=" AND c.unread_count>0";
    if(opts.filter==="open")where+=" AND c.status='open'";
    if(opts.filter==="closed")where+=" AND c.status='closed'";
    // Pagination occurs after exact scope and filters, not after client filtering.
    const rows=await query<any[]>(`SELECT c.id,c.contact_name,to_jsonb(c)->>'contact_push_name' AS contact_push_name,c.contact_phone,c.status,c.last_message_text,c.last_message_at,
      c.last_message_from_me,c.unread_count,c.is_group,c.notes,c.tags,c.pipeline_stage,COALESCE(to_jsonb(c)->>'ai_mode','manual') AS ai_mode,i.name AS instance_name,
      i.status AS instance_status,to_jsonb(i)->>'phone' AS instance_phone,c.remote_jid
      FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id WHERE ${where}
      ORDER BY COALESCE(c.last_message_at,c.updated_at,c.created_at) DESC,c.id DESC LIMIT ? OFFSET ?`,[...params,opts.limit+1,opts.offset]);
    const counts=await queryOne<any>(`SELECT COUNT(*)::int AS total,COUNT(*) FILTER(WHERE c.unread_count>0)::int AS unread,
      COUNT(*) FILTER(WHERE c.status='open')::int AS open,COUNT(*) FILTER(WHERE c.status='closed')::int AS closed
      FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id WHERE ${scopeSql} AND (c.remote_jid LIKE '%@s.whatsapp.net' OR c.remote_jid LIKE '%@g.us' OR c.remote_jid LIKE '%@lid')`,args(s));
    return {conversations:rows.slice(0,opts.limit).map(c=>({...c,can_reply:!!directReplyPhone(c)&&c.instance_status==="connected"&&c.status==="open"})),more:rows.length>opts.limit,counts};
  }
  async history(s:InboxScope,id:string,cursor?:{at:string;id:string}){
    const c=await this.owned(s,id);
    const params:any[]=[...args(s),id];
    let where="";
    if(cursor){where=" AND (m.created_at,m.id)<(?,?)";params.push(cursor.at,cursor.id);}
    const rows=await query<any[]>(`SELECT m.id,m.from_me,m.message_type,COALESCE(to_jsonb(m)->>'body',to_jsonb(m)->>'message_text') AS body,
      m.status,m.message_timestamp,m.created_at,m.created_at::text AS cursor_at,to_jsonb(m)->>'media_filename' AS media_filename
      FROM whatsapp_messages m JOIN whatsapp_conversations c ON c.id=m.conversation_id
      JOIN whatsapp_instances i ON i.id=c.instance_id WHERE ${scopeSql} AND c.id=?
      AND m.instance_id=c.instance_id AND m.remote_jid=c.remote_jid ${where}
      ORDER BY m.created_at DESC,m.id DESC LIMIT 51`,params);
    const messages=rows.slice(0,50).reverse();
    const oldest=messages[0];
    const hasInbound=!!await queryOne<any>(`SELECT m.id FROM whatsapp_messages m JOIN whatsapp_conversations c ON c.id=m.conversation_id
      JOIN whatsapp_instances i ON i.id=c.instance_id WHERE ${scopeSql} AND c.id=? AND m.instance_id=c.instance_id
      AND m.remote_jid=c.remote_jid AND m.from_me=FALSE LIMIT 1`,[...args(s),id]);
    await schema();
    const receipts=await query<SendReceipt[]>(`SELECT ${projection} FROM native_inbox_replies WHERE ${receiptSql}
      ORDER BY updated_at DESC LIMIT 25`,[...args(s),id]);
    const pending=await queryOne<SendReceipt>(`SELECT ${projection} FROM native_inbox_replies WHERE ${receiptSql} AND state IN ('pending','uncertain')`,[...args(s),id]);
    return {messages,receipts,pending,can_reply:hasInbound&&!!directReplyPhone(c)&&c.status==="open"&&c.instance_status==="connected",
      cursor:rows.length>50?{at:oldest.cursor_at,id:oldest.id}:null};
  }
  async receipt(s:InboxScope,id:string,op:string){
    await this.owned(s,id);await schema();
    if(!validOp(op))throw new NativeInboxError("invalid_reply");
    return queryOne<SendReceipt>(`SELECT ${projection} FROM native_inbox_replies WHERE ${receiptSql} AND operation_id=?`,[...args(s),id,op]);
  }
  async claim(s:InboxScope,id:string,input:ReturnType<typeof parseReply>){
    await schema();
    const db=await getPool().getConnection();
    try{
      await db.query("BEGIN");
      await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId+":"+s.brandId,id]);
      const [owned]=await db.query<any[]>(ownedSql,[...args(s),id]);
      if(!owned[0])throw new NativeInboxError("conversation_not_found",404);
      const [rows]=await db.query<any[]>(`SELECT ${projection},fingerprint FROM native_inbox_replies WHERE ${receiptSql} AND operation_id=?`,[...args(s),id,input.operationId]);
      if(rows[0]){
        if(rows[0].state!=="cancelled" && rows[0].fingerprint!==input.hash)throw new NativeInboxError("reply_payload_mismatch",409);
        await db.query("COMMIT");const {fingerprint:_,...receipt}=rows[0];return {owned:false,receipt:receipt as SendReceipt};
      }
      const [unresolved]=await db.query<any[]>(`SELECT operation_id FROM native_inbox_replies WHERE ${receiptSql} AND state IN ('pending','uncertain')`,[...args(s),id]);
      if(unresolved.length)throw new NativeInboxError("reply_unresolved",409);
      await db.query(`INSERT INTO native_inbox_replies(user_id,brand_id,conversation_id,operation_id,fingerprint,state) VALUES(?,?,?,?,?,'pending')`,[...args(s),id,input.operationId,input.hash]);
      await db.query("COMMIT");return {owned:true,receipt:{operation_id:input.operationId,conversation_id:id,state:"pending"} as SendReceipt};
    }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
  }
  async finish(s:InboxScope,id:string,op:string,state:SendReceipt["state"],remoteId:string|null,reason:string|null){
    await update(`UPDATE native_inbox_replies SET state=?,remote_id=?,reason=?,updated_at=NOW()
      WHERE ${receiptSql} AND operation_id=? AND state='pending'`,[state,remoteId,reason,...args(s),id,op]);
    return this.receipt(s,id,op);
  }
  // Provider ACK is authoritative; use its exact ID to ensure history has
  // the outgoing text even if the socket's own upsert arrives late. No
  // duplicate synthetic "sent_" row. Never overwrite an existing event.
  async recordConfirmed(s:InboxScope,id:string,remoteId:string,text:string,dispatchAt:Date){
    if(!validId(remoteId))return;
    const col=await queryOne<any>(`SELECT data_type FROM information_schema.columns WHERE table_schema=ANY(current_schemas(false))
      AND table_name='whatsapp_messages' AND column_name='message_timestamp' LIMIT 1`);
    const ts=col&&String(col.data_type).includes("timestamp")?dispatchAt:Math.floor(dispatchAt.getTime()/1000);
    // UPDATE preview only when this insert actually created the event.
    const db=await getPool().getConnection();
    try{
      await db.query("BEGIN");
      const [owned]=await db.query<any[]>(ownedSql,[...args(s),id]);
      if(!owned[0])throw new NativeInboxError("conversation_not_found",404);
      const c=owned[0];
      const [meta]=await db.query<any>(`INSERT INTO whatsapp_messages(id,conversation_id,instance_id,remote_jid,from_me,message_type,body,status,message_timestamp,created_at)
        SELECT ?,c.id,c.instance_id,c.remote_jid,TRUE,'text',?,'sent',?,? FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id
        WHERE ${scopeSql} AND c.id=? AND c.instance_id=? AND c.remote_jid=? ON CONFLICT(id) DO NOTHING`,
        [remoteId,text,ts,dispatchAt,...args(s),id,c.instance_id,c.remote_jid]);
      if(meta.affectedRows>0)await db.query(`UPDATE whatsapp_conversations c SET last_message_text=?,last_message_at=?,last_message_from_me=TRUE,updated_at=NOW()
        WHERE c.id=? AND (c.last_message_at IS NULL OR c.last_message_at<=?) AND EXISTS(SELECT 1 FROM whatsapp_instances i WHERE i.id=c.instance_id AND ${scopeSql})`,
        [text,dispatchAt,id,dispatchAt,...args(s)]);
      await db.query("COMMIT");
    }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
  }
  // A missing local receipt may be withdrawn atomically. A still-running
  // dispatch cannot be cancelled; uncertain dispatch needs explicit review.
  async close(s:InboxScope,id:string,op:string,review:boolean){
    await this.owned(s,id);await schema();
    if(!validOp(op))throw new NativeInboxError("invalid_reply");
    const db=await getPool().getConnection();
    try {
      await db.query("BEGIN");
      await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId+":"+s.brandId,id]);
      const [owned]=await db.query<any[]>(ownedSql,[...args(s),id]);
      if(!owned[0])throw new NativeInboxError("conversation_not_found",404);
      const [rows]=await db.query<any[]>(`SELECT ${projection} FROM native_inbox_replies WHERE ${receiptSql} AND operation_id=?`,[...args(s),id,op]);
      if(!rows[0])await db.query(`INSERT INTO native_inbox_replies(user_id,brand_id,conversation_id,operation_id,fingerprint,state) VALUES(?,?,?,?,'','cancelled')`,[...args(s),id,op]);
      else if(rows[0].state==="uncertain"&&review)await db.query(`UPDATE native_inbox_replies SET state='reviewed',updated_at=NOW() WHERE ${receiptSql} AND operation_id=? AND state='uncertain'`,[...args(s),id,op]);
      await db.query("COMMIT");
    }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
    return this.receipt(s,id,op);
  }
  async patch(s:InboxScope,id:string,body:any){
    await this.owned(s,id);
    const set:string[]=[],params:any[]=[];
    if(body.status!==undefined){
      if(!["open","closed"].includes(body.status))throw new NativeInboxError("invalid_status");
      set.push("status=?");params.push(body.status);
    }
    if(body.notes!==undefined){
      if(typeof body.notes!=="string"||body.notes.length>2000)throw new NativeInboxError("invalid_notes");
      set.push("notes=?");params.push(body.notes);
    }
    if(body.stage!==undefined){
      if(!["new","interested","negotiating","closing","won","lost"].includes(body.stage))throw new NativeInboxError("invalid_stage");
      set.push("pipeline_stage=?");params.push(body.stage);
    }
    if(body.tags!==undefined){
      if(!Array.isArray(body.tags)||body.tags.length>12||body.tags.some((t:unknown)=>typeof t!=="string"||!t.trim()||t.trim().length>30))throw new NativeInboxError("invalid_tags");
      set.push("tags=?");params.push(JSON.stringify([...new Set(body.tags.map((t:string)=>t.trim()))]));
    }
    if(body.markRead===true)set.push("unread_count=0");
    if(!set.length)throw new NativeInboxError("invalid_update");
    const n=await update(`UPDATE whatsapp_conversations c SET ${set.join(",")},updated_at=NOW()
      WHERE c.id=? AND EXISTS(SELECT 1 FROM whatsapp_instances i WHERE i.id=c.instance_id AND ${scopeSql})`,[...params,id,...args(s)]);
    if(!n)throw new NativeInboxError("conversation_not_found",404);
  }
  async inbound(s:InboxScope,id:string){
    return !!await queryOne<any>(`SELECT m.id FROM whatsapp_messages m JOIN whatsapp_conversations c ON c.id=m.conversation_id
      JOIN whatsapp_instances i ON i.id=c.instance_id WHERE ${scopeSql} AND c.id=?
      AND m.instance_id=c.instance_id AND m.remote_jid=c.remote_jid AND m.from_me=FALSE LIMIT 1`,[...args(s),id]);
  }
}
export type ReplyDeps = {
  claim:NativeInboxStore["claim"]; finish:NativeInboxStore["finish"];
  authorize:()=>Promise<{instanceId:string;jid:string}>;
  send:(target:{instanceId:string;jid:string},text:string)=>Promise<string|null>;
  recordConfirmed?:(scope:InboxScope,id:string,remoteId:string,text:string,dispatchAt:Date)=>Promise<void>;
};
export async function performNativeReply(s:InboxScope,id:string,input:ReturnType<typeof parseReply>,deps:ReplyDeps){
  const {owned,receipt}=await deps.claim(s,id,input);
  if(!owned)return receipt;
  let target:{instanceId:string;jid:string};
  try{target=await deps.authorize();}
  catch(e){return deps.finish(s,id,input.operationId,"blocked",null,e instanceof NativeInboxError?e.code:"eligibility_unavailable");}
  const dispatchAt=new Date();
  let remoteId:string|null=null;
  try{remoteId=await deps.send(target,input.text);}catch{/* no proof of non-delivery */}
  const result=await deps.finish(s,id,input.operationId,remoteId?"confirmed":"uncertain",remoteId,remoteId?null:"ack_unconfirmed");
  if(remoteId&&deps.recordConfirmed){try{await deps.recordConfirmed(s,id,remoteId,input.text,dispatchAt);}catch{/* Confirmed receipt remains; provider event can synchronize separately. */}}
  return result;
}
