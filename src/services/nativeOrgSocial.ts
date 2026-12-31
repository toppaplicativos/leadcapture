import {createHash,randomUUID} from "crypto";
import {getPool} from "../config/database";

type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type SocialArea="facebook"|"emails";
type Kind="facebook_post"|"facebook_automation"|"facebook_reply"|"email_template";
export class OrgSocialError extends Error {
 constructor(readonly code:string,readonly status=400){super(code);}
}
const fail=(code:string,status=400):never=>{throw new OrgSocialError(code,status);};
const args=(s:Scope)=>[s.userId,s.brandId];
const parse=(v:any)=>typeof v==="string"?JSON.parse(v):v;
const digest=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const op=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const uuid=(v:any)=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const slug=(v:any)=>typeof v==="string"&&/^[a-z0-9][a-z0-9_-]{0,99}$/.test(v);
const clip=(v:any,max:number)=>typeof v==="string"?v.slice(0,max):"";
const count=(v:any)=>{if(v===null||v===undefined||v==="")return null;const n=Number(v);return Number.isSafeInteger(n)&&n>=0?n:null;};
const date=(v:any)=>v!=null&&Number.isFinite(new Date(v).getTime())?new Date(v).toISOString():null;
async function rows(db:Db,sql:string,a:any[]=[]){const [r]=await db.query<any[]>(sql,a);return r;}
function fields(v:any,keys:string[]){if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");}
function text(v:any,max:number){if(typeof v!=="string"||v.length>max||/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(v))fail("invalid_input");return v as string;}
function nonempty(v:any,max:number){const t=text(v,max).trim();if(!t)fail("invalid_input");return t;}
function exactKind(area:SocialArea,kind:any):Kind{
 if(area==="facebook"&&["facebook_post","facebook_automation","facebook_reply"].includes(kind))return kind;
 if(area==="emails"&&kind==="email_template")return kind;
 return fail("invalid_kind");
}
export function proposedUtc(wall:any){
 if(wall===null)return null;
 if(typeof wall!=="string"||!/^20\d\d-\d\d-\d\dT\d\d:\d\d$/.test(wall))fail("invalid_proposal_date");
 const iso=new Date(wall+":00-03:00");
 if(!Number.isFinite(+iso)||new Date(+iso-3*3600000).toISOString().slice(0,16)!==wall)fail("invalid_proposal_date");
 return iso.toISOString();
}
function link(v:any){
 const value=text(v,1000).trim();if(!value)return "";
 let url:URL;try{url=new URL(value);}catch{return fail("invalid_link");}
 if(url.protocol!=="https:"||url.username||url.password||!url.hostname)fail("invalid_link");
 // Text only. Never fetched or converted into a clickable link by this service.
 return value;
}
function validate(kind:Kind,v:any){
 if(kind==="facebook_post"){
  fields(v,["title","body","link","proposed_wall"]);const wall=v.proposed_wall??null;
  return {title:nonempty(v.title,120),body:nonempty(v.body,6000),link:link(v.link),proposed_wall:wall,proposed_utc:proposedUtc(wall),zone:"America/Fortaleza"};
 }
 if(kind==="facebook_automation"||kind==="facebook_reply"){
  fields(v,["title","body","trigger"]);const trigger=nonempty(v.trigger,200);
  return {title:nonempty(v.title,120),body:nonempty(v.body,3000),trigger};
 }
 fields(v,["slug","source_revision","subject","html","body","proposed_active"]);
 if(!slug(v.slug)||typeof v.source_revision!=="string"||!(/^[a-f0-9]{64}$/.test(v.source_revision))||typeof v.proposed_active!=="boolean")fail("invalid_input");
 return {slug:v.slug as string,source_revision:v.source_revision as string,subject:nonempty(v.subject,500),html:nonempty(v.html,100000),body:text(v.body,30000),proposed_active:v.proposed_active as boolean};
}
function variables(v:any):string[]{
 let a:any;try{a=parse(v);}catch{return [];}
 if(!Array.isArray(a))return [];
 return [...new Set<string>(a.filter(x=>typeof x==="string"&&/^[\w.]{1,80}$/.test(x)))].slice(0,80);
}
function source(t:any){
 const body={subject:String(t.subject_template??""),html:String(t.html_template??""),body:String(t.text_template??""),variables:variables(t.variables),active:t.is_active===true};
 if(body.subject.length>500||body.html.length>100000||body.body.length>30000)fail("template_too_large",409);
 return {...body,source_revision:digest(body),description:clip(t.description,1000),updated_at:date(t.updated_at),slug:String(t.slug)};
}
export class NativeOrgSocial {
 constructor(private pool=getPool){}
 private async tx<T>(s:Scope,write:boolean,work:(db:Db,t:any,enabled:boolean)=>Promise<T>){
  if(!/^[A-Za-z0-9_-]{1,64}$/.test(s.userId)||!/^[A-Za-z0-9_-]{1,64}$/.test(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();
  try{
   await db.query(write?"BEGIN":"BEGIN READ ONLY");
   const owner=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);
   if(owner.length!==1)fail("brand_scope_required",403);
   const [t]=await rows(db,"SELECT to_regclass('facebook_connections') AS connections,to_regclass('facebook_posts') AS posts,to_regclass('email_templates') AS templates,to_regclass('email_logs') AS logs,to_regclass('native_org_social_brands') AS pilot,to_regclass('native_org_social_drafts') AS drafts,to_regclass('native_org_social_receipts') AS receipts");
   let enabled=false;
   if(process.env.NATIVE_ORG_SOCIAL_ENABLED==="true"&&t.pilot&&t.drafts&&t.receipts){
    const p=await rows(db,"SELECT enabled FROM native_org_social_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),args(s));
    enabled=p.length===1&&p[0].enabled===true;
   }
   if(write&&!enabled)fail("private_studio_disabled",403);
   const result=await work(db,t,enabled);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>undefined);throw e;}finally{db.release();}
 }
 private async drafts(db:Db,s:Scope,area:SocialArea,enabled:boolean){
  if(!enabled)return [];
  const condition=area==="emails"?"kind='email_template'":"kind IN ('facebook_post','facebook_automation','facebook_reply')";
  const ds=await rows(db,"SELECT id,kind,revision,payload->>'title' AS title,payload->>'subject' AS subject,payload->>'slug' AS slug,payload->>'proposed_wall' AS proposed_wall,updated_at FROM native_org_social_drafts WHERE user_id=? AND brand_id=? AND archived=false AND "+condition+" ORDER BY updated_at DESC,id LIMIT 101",args(s));
  if(ds.length>100)fail("draft_limit",409);
  return ds.map(r=>({id:r.id,kind:r.kind,revision:Number(r.revision),title:clip(r.title??r.subject,500),slug:clip(r.slug,100),proposed_wall:r.proposed_wall??null,updated_at:date(r.updated_at)}));
 }
 async facebook(s:Scope){return this.tx(s,false,async(db,t,enabled)=>{
  let connection:any={status:t.connections?"disconnected":"unavailable",name:"",category:"",followers:null,fans:null,recorded_at:null};
  if(t.connections){
   const con=await rows(db,"SELECT user_id,page_name,page_category,followers_count,fan_count,is_active,updated_at,token_expires_at,CASE WHEN page_access_token IS NOT NULL AND page_access_token<>'' THEN TRUE ELSE FALSE END AS credential_present FROM facebook_connections WHERE brand_id=?",[s.brandId]);
   if(con.length>1||con.some(r=>r.user_id!==s.userId))fail("connection_scope_conflict",409);
   if(con.length===1){const c=con[0];connection={status:c.is_active===true&&c.credential_present===true&&(c.token_expires_at==null||Date.parse(String(c.token_expires_at))>Date.now())?"registered":"review",name:clip(c.page_name,255),category:clip(c.page_category,255),followers:count(c.followers_count),fans:count(c.fan_count),recorded_at:date(c.updated_at)};}
  }
  const p=t.posts?await rows(db,"SELECT id,post_type,message,status,scheduled_at,published_at,updated_at,likes_count,comments_count,shares_count,reach,CASE WHEN media_url IS NOT NULL AND media_url<>'' THEN TRUE ELSE FALSE END AS media_present FROM facebook_posts WHERE brand_id=? ORDER BY updated_at DESC NULLS LAST,id LIMIT 100",[s.brandId]):[];
  const posts=p.map(r=>({id:clip(r.id,64),type:clip(r.post_type,30),body:clip(r.message,6000),status:clip(r.status,40),scheduled_at:date(r.scheduled_at),published_at:date(r.published_at),recorded_at:date(r.updated_at),likes:count(r.likes_count),comments:count(r.comments_count),shares:count(r.shares_count),reach:count(r.reach),media_present:r.media_present===true}));
  return {connection,posts_available:!!t.posts,posts,private_enabled:enabled,drafts:await this.drafts(db,s,"facebook",enabled),external_actions_enabled:false,metrics_scope:"local_recorded"};
 });}
 async emails(s:Scope){return this.tx(s,false,async(db,t,enabled)=>{
  const defaults=t.templates?await rows(db,"SELECT slug,description,subject_template,is_active,updated_at FROM email_templates WHERE scope='tenant' AND brand_id IS NULL ORDER BY slug LIMIT 101"):[];
  const own=t.templates?await rows(db,"SELECT slug,description,subject_template,is_active,updated_at FROM email_templates WHERE scope='tenant' AND brand_id=? ORDER BY slug LIMIT 101",[s.brandId]):[];
  if(defaults.length>100||own.length>100||new Set(defaults.map(x=>x.slug)).size!==defaults.length||new Set(own.map(x=>x.slug)).size!==own.length)fail("template_scope_conflict",409);
  const overrides=new Map(own.map(x=>[x.slug,x]));
  const templates=defaults.filter(x=>slug(x.slug)).map(d=>{const r=overrides.get(d.slug)||d;return {slug:r.slug,description:clip(r.description,1000),subject:clip(r.subject_template,500),active:r.is_active===true,overridden:overrides.has(d.slug),updated_at:date(r.updated_at)};});
  // No recipient, message body, subject, error text, or personal data from logs is returned.
  const logs=t.logs?await rows(db,"SELECT template_slug,status,count(*)::int AS total,max(created_at) AS last_at FROM email_logs WHERE scope='tenant' AND brand_id=? AND created_at>=CURRENT_TIMESTAMP-INTERVAL '30 days' GROUP BY template_slug,status ORDER BY max(created_at) DESC LIMIT 100",[s.brandId]):[];
  return {templates_available:!!t.templates,logs_available:!!t.logs,templates,logs:logs.map(r=>({slug:clip(r.template_slug,100),status:clip(r.status,40),total:count(r.total),last_at:date(r.last_at)})),private_enabled:enabled,drafts:await this.drafts(db,s,"emails",enabled),external_actions_enabled:false};
 });}
 private async templateIn(db:Db,s:Scope,name:string){
  const d=await rows(db,"SELECT slug,subject_template,html_template,text_template,variables,description,is_active,updated_at FROM email_templates WHERE scope='tenant' AND brand_id IS NULL AND slug=?",[name]);
  const o=await rows(db,"SELECT slug,subject_template,html_template,text_template,variables,description,is_active,updated_at FROM email_templates WHERE scope='tenant' AND brand_id=? AND slug=?",[s.brandId,name]);
  if(d.length!==1||o.length>1)fail("template_unavailable",404);
  return {template:{...source(o[0]||d[0]),overridden:o.length===1},default_template:source(d[0])};
 }
 async template(s:Scope,raw:any){
  fields(raw,["slug"]);if(!slug(raw.slug))fail("invalid_input");
  return this.tx(s,false,async(db,t)=>{if(!t.templates)fail("template_unavailable",404);return this.templateIn(db,s,raw.slug);});
 }
 private async receipt(db:Db,s:Scope,id:string,hash:string){
  const old=await rows(db,"SELECT payload_hash,result FROM native_org_social_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...args(s),id]);
  if(old.length){if(old[0].payload_hash!==hash)fail("operation_conflict",409);return parse(old[0].result);}
  const [n]=await rows(db,"SELECT count(*)::int AS n FROM native_org_social_receipts WHERE user_id=? AND brand_id=?",args(s));if(Number(n.n)>=500)fail("receipt_limit",409);return null;
 }
 async draft(s:Scope,area:SocialArea,raw:any){
  fields(raw,["id"]);if(!uuid(raw.id))fail("invalid_input");
  return this.tx(s,false,async(db,_t,enabled)=>{
   if(!enabled)fail("private_studio_disabled",403);
   const r=await rows(db,"SELECT id,kind,revision,payload,updated_at FROM native_org_social_drafts WHERE user_id=? AND brand_id=? AND id=? AND archived=false",[...args(s),raw.id]);
   if(r.length!==1)fail("draft_unavailable",404);exactKind(area,r[0].kind);
   return {draft:{id:r[0].id,kind:r[0].kind,revision:Number(r[0].revision),payload:parse(r[0].payload),updated_at:date(r[0].updated_at)}};
  });
 }
 async save(s:Scope,area:SocialArea,raw:any){
  fields(raw,["operation_id","id","revision","kind","payload"]);
  if(!op(raw.operation_id)||!(raw.id===null||uuid(raw.id))||!Number.isInteger(raw.revision)||raw.revision<0||(raw.id===null)!==(raw.revision===0))fail("invalid_input");
  const kind=exactKind(area,raw.kind),data=validate(kind,raw.payload),hash=digest(["save",area,kind,raw.id,raw.revision,data]);
  return this.tx(s,true,async(db,t)=>{
   const old=await this.receipt(db,s,raw.operation_id,hash);if(old)return old;
   if(kind==="email_template"){
    if(!t.templates)fail("template_unavailable",404);
    const p=data as any,from=await this.templateIn(db,s,p.slug);
    if(p.source_revision!==from.template.source_revision)fail("source_revision_conflict",409);
   }
   const id=raw.id??randomUUID(),rev=raw.revision+1;
   if(raw.id===null){
    const [n]=await rows(db,"SELECT count(*)::int AS n FROM native_org_social_drafts WHERE user_id=? AND brand_id=?",args(s));if(Number(n.n)>=100)fail("draft_limit",409);
    await db.query("INSERT INTO native_org_social_drafts(user_id,brand_id,id,kind,revision,payload) VALUES(?,?,?,?,?,?)",[...args(s),id,kind,rev,JSON.stringify(data)]);
   }else{
    const oldRows=await rows(db,"SELECT revision,kind,payload FROM native_org_social_drafts WHERE user_id=? AND brand_id=? AND id=? AND archived=false FOR UPDATE",[...args(s),id]);
    if(oldRows.length!==1||oldRows[0].kind!==kind)fail("draft_unavailable",404);
    if(Number(oldRows[0].revision)!==raw.revision)fail("revision_conflict",409);
    if(kind==="email_template"&&parse(oldRows[0].payload).slug!==(data as any).slug)fail("invalid_input");
    await db.query("UPDATE native_org_social_drafts SET revision=?,payload=?,updated_at=NOW() WHERE user_id=? AND brand_id=? AND id=?",[rev,JSON.stringify(data),...args(s),id]);
   }
   const result={operation_id:raw.operation_id,draft:{id,kind,revision:rev,payload:data,updated_at:new Date().toISOString()}};
   await db.query("INSERT INTO native_org_social_receipts(user_id,brand_id,operation_id,payload_hash,result) VALUES(?,?,?,?,?)",[...args(s),raw.operation_id,hash,JSON.stringify(result)]);
   return result;
  });
 }
 async archive(s:Scope,area:SocialArea,raw:any){
  fields(raw,["operation_id","id","revision","confirm"]);
  if(!op(raw.operation_id)||!uuid(raw.id)||!Number.isInteger(raw.revision)||raw.revision<1||raw.confirm!==true)fail("invalid_input");
  const hash=digest(["archive",area,raw.id,raw.revision]);
  return this.tx(s,true,async db=>{
   const old=await this.receipt(db,s,raw.operation_id,hash);if(old)return old;
   const r=await rows(db,"SELECT revision,kind FROM native_org_social_drafts WHERE user_id=? AND brand_id=? AND id=? AND archived=false FOR UPDATE",[...args(s),raw.id]);
   if(r.length!==1)fail("draft_unavailable",404);exactKind(area,r[0].kind);if(Number(r[0].revision)!==raw.revision)fail("revision_conflict",409);
   await db.query("UPDATE native_org_social_drafts SET archived=true,revision=revision+1,updated_at=NOW() WHERE user_id=? AND brand_id=? AND id=?",[...args(s),raw.id]);
   const result={operation_id:raw.operation_id,id:raw.id,archived:true};
   await db.query("INSERT INTO native_org_social_receipts(user_id,brand_id,operation_id,payload_hash,result) VALUES(?,?,?,?,?)",[...args(s),raw.operation_id,hash,JSON.stringify(result)]);return result;
  });
 }
}
