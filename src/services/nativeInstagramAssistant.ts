import {createHash} from "crypto";
import {getPool} from "../config/database";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class AssistantError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new AssistantError(code,status);};
export const instagramSlugs=["weekly-performance-report","profile-health-23h","auto-reply-comments-4h","mention-monitor-3h","ig-webhook-dm-reply","ig-webhook-comment-keyword","ig-webhook-mention-thanks"];
const digest=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const args=(s:Scope)=>[s.userId,s.brandId];
const str=(v:any,max:number)=>{if(typeof v!=="string"||[...v].length>max||/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(v))fail("invalid_settings");return v as string;};
function fields(v:any,keys:string[]){if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_settings");}
function validate(v:any){
 fields(v,["persona","tone","guidelines","max_chars","faq","rules","automations"]);
 if(!Number.isInteger(v.max_chars)||v.max_chars<50||v.max_chars>1000||!Array.isArray(v.faq)||v.faq.length>20||!Array.isArray(v.rules)||v.rules.length>20||!Array.isArray(v.automations)||v.automations.length>7)fail("invalid_settings");
 const faq=v.faq.map((q:any)=>{fields(q,["q","a"]);const question=str(q.q,300).trim(),answer=str(q.a,1000).trim();if(!question||!answer)fail("invalid_settings");return {q:question,a:answer};});
 const automations=v.automations.map((a:any)=>{fields(a,["slug","planned","keyword","response","limit"]);if(!instagramSlugs.includes(a.slug)||typeof a.planned!=="boolean"||!Number.isInteger(a.limit)||a.limit<1||a.limit>100)fail("invalid_settings");return {slug:a.slug,planned:a.planned,keyword:str(a.keyword,120),response:str(a.response,1000),limit:a.limit};});
 if(new Set(automations.map((a:any)=>a.slug)).size!==automations.length)fail("invalid_settings");
 return {persona:str(v.persona,2000),tone:str(v.tone,120),guidelines:str(v.guidelines,3000),max_chars:v.max_chars,faq,rules:v.rules.map((x:any)=>str(x,300)),automations};
}
const clean=(x:any,max:number)=>typeof x==="string"?x.slice(0,max):"";
function arr(x:any){try{const a=typeof x==="string"?JSON.parse(x):x;return Array.isArray(a)?a:[];}catch{return [];}}
function norm(x:string){return x.trim().toLocaleLowerCase("pt-BR").normalize("NFD").replace(/[\u0300-\u036f]/g,"").replace(/[?!.,;]+$/,"");}
export function simulateAssistant(proposal:any,raw:any){
 const p=validate(proposal);fields(raw,["kind","text","consent","within_window","remaining"]);
 if(!["faq","dm","comment","mention"].includes(raw.kind)||typeof raw.consent!=="boolean"||typeof raw.within_window!=="boolean"||!Number.isInteger(raw.remaining)||raw.remaining<0||raw.remaining>100)fail("invalid_simulation");
 const message=str(raw.text,1000),result={mode:"synthetic",external_actions:0,outcome:"manual_review",reason:"no_approved_match",response:null as string|null};
 if(raw.kind==="faq"){
  const matches=p.faq.filter((x:any)=>norm(x.q)===norm(message));
  if(matches.length===1){result.outcome="preview";result.reason="approved_faq_exact";result.response=[...matches[0].a].slice(0,p.max_chars).join("");}
  return result;
 }
 // These are QA guards, never a real consent or provider-window assertion.
 if(!raw.consent){result.reason="consent_missing";return result;}
 if(!raw.within_window){result.reason="window_closed";return result;}
 if(raw.remaining===0){result.reason="quota_exhausted";return result;}
 const slug=raw.kind==="dm"?"ig-webhook-dm-reply":raw.kind==="comment"?"ig-webhook-comment-keyword":"ig-webhook-mention-thanks";
 const a=p.automations.find((x:any)=>x.slug===slug&&x.planned);
 if(!a){result.reason="rule_not_planned";return result;}
 if(a.keyword&&!norm(message).split(/\s+/).includes(norm(a.keyword))){result.reason="keyword_no_match";return result;}
 if(!a.response.trim()){result.reason="response_missing";return result;}
 result.outcome="preview";result.reason="matched_proposal";result.response=[...a.response].slice(0,p.max_chars).join("");return result;
}
async function rows(db:Db,sql:string,a:any[]=[]){const[r]=await db.query<any[]>(sql,a);return r;}
export class NativeInstagramAssistant{
 constructor(private pool=getPool){}
 private async tx<T>(s:Scope,write:boolean,fn:(db:Db)=>Promise<T>){
  if(process.env.NATIVE_INSTAGRAM_ASSISTANT_ENABLED!=="true")fail("assistant_disabled",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const owner=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(owner.length!==1)fail("scope_required",403);
   const [t]=await rows(db,"SELECT to_regclass('native_instagram_assistant_brands') AS brands,to_regclass('native_instagram_assistant_proposals') AS proposals,to_regclass('native_instagram_assistant_receipts') AS receipts");
   if(!t.brands||!t.proposals||!t.receipts)fail("assistant_disabled",403);
   const [pilot]=await rows(db,"SELECT enabled FROM native_instagram_assistant_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),args(s));if(pilot?.enabled!==true)fail("assistant_disabled",403);
   const r=await fn(db);await db.query("COMMIT");return r;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async read(s:Scope){return this.tx(s,false,async db=>{
  const [t]=await rows(db,"SELECT to_regclass('instagram_ai_settings') AS ai,to_regclass('brand_automations') AS automations");
  const states:any[]=[];if(t.automations){
   const r=await rows(db,"SELECT catalog_slug,status,frequency,run_count,success_count FROM brand_automations WHERE user_id=? AND brand_id=? AND catalog_slug IN (?,?,?,?,?,?,?)",[...args(s),...instagramSlugs]);
   if(new Set(r.map(x=>x.catalog_slug)).size!==r.length)fail("automation_conflict",409);
   for(const row of r)states.push({slug:row.catalog_slug,status:clean(row.status,30),frequency:clean(row.frequency,30),runs:Number(row.run_count)||0,successes:Number(row.success_count)||0});
  }
  const a=t.ai?await rows(db,"SELECT persona,tone,guidelines,max_chars,faq_json,rules_json,auto_reply_dm,auto_reply_comments,notify_whatsapp FROM instagram_ai_settings WHERE brand_id=?",[s.brandId]):[];
  if(a.length>1)fail("assistant_conflict",409);
  const old=a[0]??{};
  const original={persona:clean(old.persona,2000),tone:clean(old.tone,120),guidelines:clean(old.guidelines,3000),max_chars:Math.max(50,Math.min(Number(old.max_chars)||500,1000)),faq:arr(old.faq_json).filter(q=>q&&typeof q.q==="string"&&typeof q.a==="string"&&q.q.trim()&&q.a.trim()).slice(0,20).map(q=>({q:clean(q.q,300),a:clean(q.a,1000)})),rules:arr(old.rules_json).filter(x=>typeof x==="string").slice(0,20).map(x=>clean(x,300)),automations:instagramSlugs.map(slug=>({slug,planned:false,keyword:"",response:"",limit:10}))};
  const [p]=await rows(db,"SELECT revision,proposal FROM native_instagram_assistant_proposals WHERE user_id=? AND brand_id=?",args(s));
  return {revision:p?Number(p.revision):0,proposal:p?(typeof p.proposal==="string"?JSON.parse(p.proposal):p.proposal):original,legacy:{settings_recorded:!!a.length,dm:!!old.auto_reply_dm,comments:!!old.auto_reply_comments,notify_whatsapp:!!old.notify_whatsapp,states},live_enabled:false};
 });}
 async save(s:Scope,raw:any){
  fields(raw,["operation_id","revision","proposal"]);if(typeof raw.operation_id!=="string"||!/^[a-f0-9]{32}$/.test(raw.operation_id)||!Number.isInteger(raw.revision)||raw.revision<0)fail("invalid_settings");
  const p=validate(raw.proposal),hash=digest([raw.revision,p]);
  return this.tx(s,true,async db=>{
   const [r]=await rows(db,"SELECT payload_hash,result FROM native_instagram_assistant_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...args(s),raw.operation_id]);if(r){if(r.payload_hash!==hash)fail("operation_conflict",409);return typeof r.result==="string"?JSON.parse(r.result):r.result;}
   const [old]=await rows(db,"SELECT revision FROM native_instagram_assistant_proposals WHERE user_id=? AND brand_id=? FOR UPDATE",args(s));if((old?Number(old.revision):0)!==raw.revision)fail("revision_conflict",409);
   const revision=raw.revision+1;
   if(old)await db.query("UPDATE native_instagram_assistant_proposals SET revision=?,proposal=?,updated_at=NOW() WHERE user_id=? AND brand_id=?",[revision,JSON.stringify(p),...args(s)]);
   else await db.query("INSERT INTO native_instagram_assistant_proposals(user_id,brand_id,revision,proposal) VALUES(?,?,?,?)",[...args(s),revision,JSON.stringify(p)]);
   const result={operation_id:raw.operation_id,revision,proposal:p,live_enabled:false};
   await db.query("INSERT INTO native_instagram_assistant_receipts(user_id,brand_id,operation_id,payload_hash,result) VALUES(?,?,?,?,?)",[...args(s),raw.operation_id,hash,JSON.stringify(result)]);
   return result;
  });
 }
 async simulate(s:Scope,raw:any){fields(raw,["proposal","event"]);return this.tx(s,false,async()=>simulateAssistant(raw.proposal,raw.event));}
}
