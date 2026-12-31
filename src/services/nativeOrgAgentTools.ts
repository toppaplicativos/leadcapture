import {createHash,randomBytes} from "node:crypto";
import {getPool} from "../config/database";
import {orgAgentTemplates} from "./nativeOrgAgentTemplates";

export class OrgAgentToolsError extends Error {
  constructor(public status:number, public code:string){super(code);}
}
const fail=(status:number,code:string):never=>{throw new OrgAgentToolsError(status,code);};
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
type Doc=Record<string,string|number|boolean>;
const safeId=(v:unknown):v is string=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,100}$/.test(v);
const baseSections=["profile","instagram","whatsapp","knowledge","squad"];
const skillTypes=["info","calculator","lookup","flow","policy"];
const tones=["formal","casual","friendly","professional"];
const sectionValid=(s:unknown):s is string=>typeof s==="string"&&(baseSections.includes(s)||/^(skill|knowledge):[A-Za-z0-9_-]{1,100}$/.test(s));
const profileText:Record<string,number>={agent_name:120,objective:3000,business_context:12000,communication_rules:5000,training_notes:12000,first_contact_script:2000,value_proposition:3000,preferred_terms:2000,forbidden_terms:2000,objections:8000};
const channelText:Record<string,number>={training_channel:12000,persona_override:4000,tone_override:120,first_contact_override:3000,channel_rules:6000,faq_json:8000};
const skillText:Record<string,number>={name:180,description:3000,instructions:12000,trigger_keywords:2000,trigger_intents:2000,trigger_examples:5000,examples:8000};
const channelBools=["enabled","split_long_replies","include_catalog","include_kb","include_skills"];
const squadBools=["escalate_on_request","escalate_after_3","notify_high_value","pause_outside_hours"];
const hash=(s:string)=>createHash("sha256").update(s).digest("hex");
const object=(v:unknown):Record<string,unknown>=>v&&typeof v==="object"&&!Array.isArray(v)?v as Record<string,unknown>:{};
const parseObject=(v:unknown)=>{try{return object(typeof v==="string"?JSON.parse(v):v);}catch{return {};}};
const arr=(v:unknown):unknown[]=>{try{const a=typeof v==="string"?JSON.parse(v):v;return Array.isArray(a)?a:[];}catch{return [];}};
const rawText=(v:unknown,max:number)=>typeof v==="string"?v.slice(0,max):"";
const stringArray=(v:unknown,max:number)=>arr(v).filter(x=>typeof x==="string").slice(0,100).join("\n").slice(0,max);
const pairs=(v:unknown,left:string,right:string,max:number)=>arr(v).slice(0,100).map(x=>object(x)).filter(x=>typeof x[left]==="string"&&typeof x[right]==="string").map(x=>String(x[left])+" => "+String(x[right])).join("\n").slice(0,max);
const boundedInt=(v:unknown,min:number,max:number,fallback:number)=>{const n=Number(v);return Number.isSafeInteger(n)&&n>=min&&n<=max?n:fallback;};
const bool=(v:unknown,fallback:boolean)=>typeof v==="boolean"?v:fallback;
function readText(src:Record<string,unknown>, fields:Record<string,number>):Doc {
 return Object.fromEntries(Object.entries(fields).map(([k,max])=>[k,rawText(src[k],max)]));
}
const profDefault:Doc={...readText({},profileText),tone:"professional",include_emojis:true,max_length:500};
function profileView(row:unknown):Doc {
 const x=parseObject(row);
 return {...readText(x,profileText),tone:tones.includes(String(x.tone))?String(x.tone):"professional",
 include_emojis:bool(x.include_emojis,true),max_length:boundedInt(x.max_length,100,1200,500),
 preferred_terms:stringArray(x.preferred_terms,2000),forbidden_terms:stringArray(x.forbidden_terms,2000),
 objections:pairs(x.objections_json??x.objections,"signal","response",8000)};
}
function channelView(row:unknown,ch:string):Doc {
 const x=parseObject(row), cap=ch==="instagram"?1000:4096;
 return {...readText(x,channelText),enabled:bool(x.enabled,false),max_chars:boundedInt(x.max_chars,50,cap,ch==="instagram"?900:800),
 split_long_replies:bool(x.split_long_replies,true),max_bubbles:boundedInt(x.max_bubbles,1,5,3),
 sales_mode:["off","assist","full"].includes(String(x.sales_mode))?String(x.sales_mode):"assist",
 include_catalog:bool(x.include_catalog,true),include_kb:bool(x.include_kb,true),include_skills:bool(x.include_skills,true),
 faq_json:pairs(x.faq_json,"q","a",8000)};
}
function skillView(row:unknown){
 const x=parseObject(row);
 return {id:rawText(x.id,100),slug:rawText(x.slug,120),is_active:bool(x.is_active,false),
 confidence_score:boundedInt(x.confidence_score,0,100,0),source_summary:rawText(x.source_summary,150),doc:{...readText(x,skillText),
 skill_type:skillTypes.includes(String(x.skill_type))?String(x.skill_type):"info",
 trigger_keywords:stringArray(x.trigger_keywords,2000),trigger_intents:stringArray(x.trigger_intents,2000),
 trigger_examples:stringArray(x.trigger_examples,5000),examples:pairs(x.examples,"q","a",8000)}};
}
export function validateOrgAgentDraft(section:string, input:unknown):Doc{
 if(!sectionValid(section))fail(400,"invalid_section");
 const x=object(input);const out:Doc={};
 const texts:Record<string,number>=section==="profile"?profileText:section==="instagram"||section==="whatsapp"?channelText:
 section.startsWith("skill:")?skillText:(section==="knowledge"||section.startsWith("knowledge:"))?{title:180,content:12000,category:40}:{};
 const enums:Record<string,string[]>=section==="profile"?{tone:tones}:section==="instagram"||section==="whatsapp"?{sales_mode:["off","assist","full"]}:
 section.startsWith("skill:")?{skill_type:skillTypes}:(section==="knowledge"||section.startsWith("knowledge:"))?{category:["faq","produto","politica","atendimento","training"]}:{};
 const bools=section==="profile"?["include_emojis"]:section==="squad"?squadBools:section==="instagram"||section==="whatsapp"?channelBools:[];
 const ints:Record<string,[number,number]>=section==="profile"?{max_length:[100,1200]}:section==="instagram"||section==="whatsapp"?{max_chars:[50,section==="instagram"?1000:4096],max_bubbles:[1,5]}:{};
 const allowed=new Set([...Object.keys(texts),...Object.keys(enums),...bools,...Object.keys(ints)]);
 if(!Object.keys(x).length||Object.keys(x).some(k=>!allowed.has(k)))fail(400,"invalid_document");
 for(const [k,v] of Object.entries(x)){
  if(k in enums){if(typeof v!=="string"||!enums[k].includes(v))fail(400,"invalid_field");out[k]=v as string;}
  else if(k in texts){if(typeof v!=="string"||v.length>texts[k]||v.includes("\0"))fail(400,"invalid_field");out[k]=v as string;}
  else if(bools.includes(k)){if(typeof v!=="boolean")fail(400,"invalid_field");out[k]=v as boolean;}
  else {const [min,max]=ints[k];if(typeof v!=="number"||!Number.isSafeInteger(v)||v<min||v>max)fail(400,"invalid_field");out[k]=v as number;}
 }
 if(Object.keys(out).length!==allowed.size)fail(400,"incomplete_document");
 if(section==="profile"&&!String(out.agent_name).trim())fail(400,"name_required");
 if(section.startsWith("skill:")&&(!String(out.name).trim()||!String(out.instructions).trim()))fail(400,"skill_content_required");
 if((section==="knowledge"||section.startsWith("knowledge:"))&&(!String(out.title).trim()||!String(out.content).trim()))fail(400,"knowledge_content_required");
 for(const k of ["objections","faq_json","examples"]){if(k in out){const lines=String(out[k]).split("\n").map(s=>s.trim()).filter(Boolean);if(lines.some(s=>!/^.+?\s*=>\s*.+$/.test(s)))fail(400,"invalid_pairs");}}
 const sorted=Object.fromEntries(Object.keys(out).sort().map(k=>[k,out[k]]));
 if(Buffer.byteLength(JSON.stringify(sorted),"utf8")>50000)fail(400,"document_too_large");
 return sorted;
}
async function rows(db:Db,sql:string,args:any[]=[]){return (await db.query<any[]>(sql,args))[0];}
async function table(db:Db,name:string){return Boolean((await rows(db,"SELECT to_regclass(?) IS NOT NULL AS exists",[name]))[0]?.exists);}
async function scoped<T>(scope:Scope,write:boolean,fn:(db:Db)=>Promise<T>,pool=getPool):Promise<T>{
 if(!safeId(scope.userId)||!safeId(scope.brandId))fail(403,"brand_scope_required");
 if(process.env.NATIVE_ORG_AGENT_TOOLS_ENABLED!=="true")fail(403,"pilot_disabled");
 const db=await pool().getConnection();
 try{
  await db.query(write?"BEGIN":"BEGIN READ ONLY");
  const brand=(await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[scope.brandId,scope.userId]))[0];
  if(!brand)fail(403,"brand_scope_required");
  if(!await table(db,"native_org_agent_tools_brands")||!await table(db,"native_org_agent_tools_drafts"))fail(503,"pilot_unavailable");
  const enrolled=(await rows(db,"SELECT enabled FROM native_org_agent_tools_brands WHERE user_id=? AND brand_id=?",[scope.userId,scope.brandId]))[0];
  if(enrolled?.enabled!==true)fail(403,"pilot_disabled");
  const out=await fn(db);await db.query("COMMIT");return out;
 }catch(e){try{await db.query("ROLLBACK");}catch{}throw e;}finally{db.release();}
}
function draftView(r:any){return {section:r.section,revision:Number(r.revision),document:parseObject(r.document),receipt:r.receipt,updated_at:r.updated_at};}
export class NativeOrgAgentTools {
 constructor(private readonly pool=getPool){}
 async snapshot(scope:Scope){return scoped(scope,false,async db=>{
  const args=[scope.userId,scope.brandId];let profileSource="unavailable";let profile:Doc={...profDefault};
  if(await table(db,"ai_agent_profiles_brand")){
   const r=(await rows(db,"SELECT to_jsonb(p) AS data FROM ai_agent_profiles_brand p WHERE user_id=? AND brand_id=? LIMIT 1",args))[0];
   profileSource=r?"brand":"not_configured";if(r)profile=profileView(r.data);
  }
  if(profileSource!=="brand"&&await table(db,"ai_agent_profiles")){
   // No account/company fallback: only a true brand_id equals the selected organization.
   const col=(await rows(db,"SELECT 1 FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='ai_agent_profiles' AND column_name='brand_id'"))[0];
   if(col){const r=(await rows(db,"SELECT to_jsonb(p) AS data FROM ai_agent_profiles p WHERE user_id=? AND brand_id=? ORDER BY updated_at DESC LIMIT 1",args))[0];
    if(r){profileSource="legacy_brand";profile=profileView(r.data);}}
  }
  const channelSource:Record<string,string>={},channels:Record<string,Doc>={};
  const haveChannels=await table(db,"brand_channel_attendance");
  for(const ch of ["instagram","whatsapp"]){const r=haveChannels?(await rows(db,"SELECT to_jsonb(c) AS data FROM brand_channel_attendance c WHERE brand_id=? AND channel=? LIMIT 1",[scope.brandId,ch]))[0]:null;
   channelSource[ch]=r?"brand":haveChannels?"not_configured":"unavailable";channels[ch]=channelView(r?.data,ch);}
  let globalAi:boolean|null=null;
  if(await table(db,"ai_global_settings")){
   const g=(await rows(db,"SELECT to_jsonb(g) AS data FROM ai_global_settings g WHERE brand_id=? LIMIT 1",[scope.brandId]))[0];
   if(typeof object(g?.data).auto_reply_enabled==="boolean")globalAi=object(g.data).auto_reply_enabled as boolean;
  }
  const haveSkills=await table(db,"brand_skills");
  const skillRows=haveSkills?await rows(db,"SELECT to_jsonb(s) AS data FROM brand_skills s WHERE user_id=? AND brand_id=? ORDER BY sort_order ASC,created_at DESC LIMIT 101",args):[];
  const allSkills=skillRows.slice(0,100).map(x=>skillView(x.data)).filter(x=>safeId(x.id));
  const skills:typeof allSkills=[];let skillBytes=0;
  for(const sk of allSkills){const size=Buffer.byteLength(JSON.stringify(sk));if(skillBytes+size>1024*1024)break;skills.push(sk);skillBytes+=size;}
  const drafts=(await rows(db,"SELECT section,revision,document,receipt,updated_at FROM native_org_agent_tools_drafts WHERE user_id=? AND brand_id=? ORDER BY section LIMIT 151",args)).map(draftView);
  let knowledgeStatus="account_scope_unavailable";let knowledge:any[]=[];let knowledgeTruncated=false;
  if(await table(db,"knowledge_base")){
   const col=(await rows(db,"SELECT 1 FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='knowledge_base' AND column_name='brand_id'"))[0];
   if(col){
    knowledgeStatus="brand";
    const allKnowledge=(await rows(db,"SELECT to_jsonb(k) AS data FROM knowledge_base k WHERE user_id=? AND brand_id=? ORDER BY updated_at DESC LIMIT 51",args));
    const candidates=allKnowledge.slice(0,50).map(v=>{
     const r=object(v.data);return {id:rawText(r.id,100),title:rawText(r.title,180),category:rawText(r.category,40),active:bool(r.active??r.is_active,false),content:rawText(r.content,12000)};
    });
    let size=0;for(const entry of candidates){const n=Buffer.byteLength(JSON.stringify(entry));if(size+n>512*1024)break;knowledge.push(entry);size+=n;}knowledgeTruncated=allKnowledge.length>knowledge.length;
   }
  }
  const configured=["agent_name","objective","business_context","communication_rules","training_notes","preferred_terms","forbidden_terms"].filter(k=>String(profile[k]||"").trim().length>0);
  return {brand_id:scope.brandId,profile,profile_source:profileSource,channels,channel_sources:channelSource,global_ai:globalAi,
   skills,skills_available:haveSkills,skills_truncated:skillRows.length>skills.length,templates:orgAgentTemplates.map(t=>({...t,already_installed:skills.some(s=>s.source_summary==="template:"+t.id)})),
   profile_fields:{defined:configured.length,total:7},
   knowledge,knowledge_status:knowledgeStatus,knowledge_truncated:knowledgeTruncated,drafts,mode:"private_draft",execution_enabled:false};
 },this.pool);}
 async save(scope:Scope,input:unknown){
  const x=object(input);
  if(Object.keys(x).some(k=>!["section","revision","document"].includes(k))||!sectionValid(x.section)||typeof x.revision!=="number"||!Number.isSafeInteger(x.revision)||x.revision<0)fail(400,"invalid_request");
  const section=x.section as string,revision=x.revision as number,doc=validateOrgAgentDraft(section,x.document),fingerprint=hash(JSON.stringify(doc)),args=[scope.userId,scope.brandId,section];
  return scoped(scope,true,async db=>{
   const current=(await rows(db,"SELECT section,revision,document,fingerprint,receipt,updated_at FROM native_org_agent_tools_drafts WHERE user_id=? AND brand_id=? AND section=? FOR UPDATE",args))[0];
   if(current&&Number(current.revision)===revision+1&&current.fingerprint===fingerprint)return draftView(current);
   if(Number(current?.revision||0)!==revision)fail(409,"revision_conflict");
   if(!current){const n=(await rows(db,"SELECT count(*) AS n FROM native_org_agent_tools_drafts WHERE user_id=? AND brand_id=?",args.slice(0,2)))[0];if(Number(n?.n)>=150)fail(409,"limit_reached");}
   const quota=(await rows(db,"SELECT coalesce(sum(octet_length(document::text)),0) AS n FROM native_org_agent_tools_drafts WHERE user_id=? AND brand_id=? AND section<>?",args))[0];
   if(Number(quota?.n)+Buffer.byteLength(JSON.stringify(doc),"utf8")>1024*1024)fail(409,"storage_limit");
   const receipt=randomBytes(16).toString("hex");
   await db.query("INSERT INTO native_org_agent_tools_drafts(user_id,brand_id,section,revision,document,fingerprint,receipt) VALUES(?,?,?,?,?::jsonb,?,?) ON CONFLICT(user_id,brand_id,section) DO UPDATE SET revision=excluded.revision,document=excluded.document,fingerprint=excluded.fingerprint,receipt=excluded.receipt,updated_at=now()",[...args,revision+1,JSON.stringify(doc),fingerprint,receipt]);
   const saved=(await rows(db,"SELECT section,revision,document,receipt,updated_at FROM native_org_agent_tools_drafts WHERE user_id=? AND brand_id=? AND section=?",args))[0];
   return draftView(saved);
  },this.pool);
 }
}
