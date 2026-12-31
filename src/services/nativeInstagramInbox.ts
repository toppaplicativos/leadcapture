import {createHash} from "crypto";
import {getPool} from "../config/database";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class InboxError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
function fail(code:string,status=400):never{throw new InboxError(code,status);}
const digest=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const args=(s:Scope)=>[s.userId,s.brandId];
const valid=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,100}$/.test(v);
const opaque=(v:any)=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const iso=(v:any)=>v&&Number.isFinite(new Date(v).getTime())?new Date(v).toISOString():null;
async function rows(db:Db,sql:string,a:any[]=[]){const [r]=await db.query<any[]>(sql,a);return r;}
export class NativeInstagramInbox{
 constructor(private pool=getPool){}
 private async tx<T>(s:Scope,write:boolean,fn:(db:Db,connection:string)=>Promise<T>){
  if(process.env.NATIVE_INSTAGRAM_INBOX_ENABLED!=="true")fail("inbox_disabled",403);
  if(!valid(s.userId)||!valid(s.brandId))fail("scope_required",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const user=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(user.length!==1)fail("scope_required",403);
   const [t]=await rows(db,"SELECT to_regclass('native_instagram_inbox_brands') AS enrollment,to_regclass('native_instagram_reply_drafts') AS drafts,to_regclass('native_instagram_reply_receipts') AS receipts,to_regclass('instagram_connections') AS connections,to_regclass('instagram_messages') AS messages");
   if(!t.enrollment||!t.drafts||!t.receipts||!t.connections||!t.messages)fail("inbox_disabled",403);
   const [pilot]=await rows(db,"SELECT enabled FROM native_instagram_inbox_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),args(s));if(pilot?.enabled!==true)fail("inbox_disabled",403);
   const cs=await rows(db,"SELECT id,user_id,is_active,ig_user_id,account_id FROM instagram_connections WHERE brand_id=?"+(write?" FOR SHARE":""),[s.brandId]);
   if(cs.length!==1||cs[0].user_id!==s.userId||cs[0].is_active!==true||!valid(cs[0].id)||(!cs[0].ig_user_id&&!cs[0].account_id))fail("connection_review",409);
   const result=await fn(db,cs[0].id);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async recorded(db:Db,s:Scope,c:string){
  // Only the exact currently recorded connection. Never combine on sender_id alone.
  const m=await rows(db,"SELECT id,sender_id,direction,message_text,created_at FROM instagram_messages WHERE brand_id=? AND connection_id=? AND direction IN ('incoming','outgoing') ORDER BY created_at DESC,id LIMIT 501",[s.brandId,c]);
  const groups=new Map<string,{sender:string;messages:any[]}>();
  for(const row of m.slice(0,500)){
   if(typeof row.sender_id!=="string"||!row.sender_id||row.sender_id.length>255||!valid(row.id)||!iso(row.created_at))continue;
   const id=digest(["ig-inbox",...args(s),c,row.sender_id]);
   const entry:{sender:string;messages:any[]}=groups.get(id)??{sender:row.sender_id,messages:[]};
   entry.messages.push({id:row.id,direction:row.direction,text:typeof row.message_text==="string"?row.message_text.slice(0,4000):"",date:iso(row.created_at)});
   groups.set(id,entry);
  }
  return {groups,limited:m.length>500};
 }
 async list(s:Scope){return this.tx(s,false,async(db,c)=>{
  const {groups,limited}=await this.recorded(db,s,c);
  const ds=await rows(db,"SELECT sender_id,revision,body FROM native_instagram_reply_drafts WHERE user_id=? AND brand_id=? AND connection_id=? LIMIT 501",[...args(s),c]);
  const drafts=new Map(ds.map(d=>[d.sender_id,d]));
  return {source:"recorded",limited:limited||groups.size>50,threads:[...groups].slice(0,50).map(([id,g])=>{
   const d=drafts.get(g.sender);
   return {id,label:"Contato "+g.sender.slice(-4),last:g.messages[0].text,date:g.messages[0].date,count:g.messages.length,has_draft:!!d};
  })};
 });}
 async thread(s:Scope,id:string){if(!opaque(id))fail("thread_unavailable",404);return this.tx(s,false,async(db,c)=>{
  const {groups}=await this.recorded(db,s,c),g=groups.get(id);if(!g)fail("thread_unavailable",404);
  const [d]=await rows(db,"SELECT revision,body FROM native_instagram_reply_drafts WHERE user_id=? AND brand_id=? AND connection_id=? AND sender_id=?",[...args(s),c,g.sender]);
  return {id,label:"Contato "+g.sender.slice(-4),messages:g.messages.slice(0,50).reverse(),limited:g.messages.length>50,reply:{revision:d?Number(d.revision):0,body:d?d.body:""}};
 });}
 async save(s:Scope,raw:any){
  if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!["thread_id","operation_id","revision","body"].includes(k))||!opaque(raw.thread_id)||typeof raw.operation_id!=="string"||!/^[a-f0-9]{32}$/.test(raw.operation_id)||!Number.isInteger(raw.revision)||raw.revision<0||typeof raw.body!=="string"||[...raw.body].length>2000||/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(raw.body))fail("invalid_reply");
  const hash=digest([raw.thread_id,raw.revision,raw.body]);
  return this.tx(s,true,async(db,c)=>{
   const {groups}=await this.recorded(db,s,c),g=groups.get(raw.thread_id);if(!g)fail("thread_unavailable",404);
   const [receipt]=await rows(db,"SELECT payload_hash,result FROM native_instagram_reply_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...args(s),raw.operation_id]);if(receipt){if(receipt.payload_hash!==hash)fail("operation_conflict",409);return typeof receipt.result==="string"?JSON.parse(receipt.result):receipt.result;}
   const [old]=await rows(db,"SELECT revision FROM native_instagram_reply_drafts WHERE user_id=? AND brand_id=? AND connection_id=? AND sender_id=? FOR UPDATE",[...args(s),c,g.sender]);if((old?Number(old.revision):0)!==raw.revision)fail("revision_conflict",409);
   const revision=raw.revision+1;
   if(old)await db.query("UPDATE native_instagram_reply_drafts SET revision=?,body=?,updated_at=NOW() WHERE user_id=? AND brand_id=? AND connection_id=? AND sender_id=?",[revision,raw.body,...args(s),c,g.sender]);
   else await db.query("INSERT INTO native_instagram_reply_drafts(user_id,brand_id,connection_id,sender_id,revision,body) VALUES(?,?,?,?,?,?)",[...args(s),c,g.sender,revision,raw.body]);
   const result={thread_id:raw.thread_id,operation_id:raw.operation_id,reply:{revision,body:raw.body}};
   await db.query("INSERT INTO native_instagram_reply_receipts(user_id,brand_id,operation_id,payload_hash,result) VALUES(?,?,?,?,?)",[...args(s),raw.operation_id,hash,JSON.stringify(result)]);
   return result;
  });
 }
}
