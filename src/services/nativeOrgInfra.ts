import {createHash} from "crypto";
import {Resolver} from "dns/promises";
import {isIPv4} from "net";
import {getPool} from "../config/database";
import {AI_MODELS,AICategory,AIModelDef} from "../config/ai-models";
import {MODALITY_DEFAULT_KEYS} from "../config/ai-algorithms";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type InfraScope={userId:string;brandId:string};
export class InfraError extends Error{constructor(public code:string,public status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new InfraError(code,status);};
const categories=["text","image","video","audio"] as const;
const names=["atlas","openai","gemini","grok","veo","kling"];
const ids=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const bool=(v:any)=>v===true||v===1||v==="1";
const scopeArgs=(s:InfraScope)=>{if(!ids(s.userId)||!ids(s.brandId))fail("invalid_scope");return [s.userId,s.brandId];};
const isObject=(v:any)=>v&&typeof v==="object"&&!Array.isArray(v);
const json=(v:any)=>{if(typeof v==="string"){try{v=JSON.parse(v);}catch{return null;}}return isObject(v)?v:null;};
function only(v:any,keys:string[]){if(!isObject(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");}
export function validDomain(v:any):string{
 if(typeof v!=="string")fail("invalid_domain");
 const d=v.trim().toLowerCase();if(d.length>253||!d.includes(".")||!/^([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(d))fail("invalid_domain");
 // Private/test names and addresses cannot be prepared as production domains.
 if(/\.(localhost|local|test|invalid|example|onion|internal)$/.test(d)||d.endsWith(".arpa"))fail("invalid_domain");
 return d;
}
const fingerprint=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
export type InfraDns={txt:(host:string)=>Promise<string[][]>;a:(host:string)=>Promise<string[]>;cname:(host:string)=>Promise<string[]>};
const defaultDns=():InfraDns=>{
 const r=new Resolver({timeout:2500,tries:1});return {txt:h=>r.resolveTxt(h),a:h=>r.resolve4(h),cname:h=>r.resolveCname(h)};
};
function configuredTarget():{type:"A"|"CNAME";value:string}|null{
 const type=process.env.NATIVE_ORG_DOMAIN_TARGET_TYPE,value=(process.env.NATIVE_ORG_DOMAIN_TARGET_VALUE||"").trim().toLowerCase();
 if(type==="A"&&isIPv4(value)){
  const [a,b,c]=value.split(".").map(Number);
  if(a===0||a===10||a===127||a>=224||(a===169&&b===254)||(a===172&&b>=16&&b<=31)||(a===192&&b===168)||(a===100&&b>=64&&b<=127)||(a===192&&b===0&&c===2)||(a===198&&b===51&&c===100)||(a===203&&b===0&&c===113)||(a===198&&(b===18||b===19))||value==="187.127.5.179")return null;
  return {type,value};
 }
 if(type==="CNAME"){try{return {type,value:validDomain(value)};}catch{return null;}}
 return null;
}
const proofSecret=()=>{const s=process.env.JWT_SECRET||"";return s.length>=24&&s!=="lead-system-secret-key-2026"?s:null;};
function guideFor(store:string,domain:string){
 const secret=proofSecret(),target=configuredTarget();
 return {verification:secret?{type:"TXT",host:"_leadcapture-verify."+domain,value:"leadcapture-verification="+createHash("sha256").update(secret+":"+store+":"+domain).digest("hex").slice(0,24)}:null,
  connection:target&&target.value!==domain?{type:target.type,host:domain,value:target.value}:null,target_state:target&&target.value!==domain?"declared":"not_confirmed"};
}
async function checkDns<T>(fn:()=>Promise<T>,predicate:(v:T)=>boolean):Promise<string>{
 try{return predicate(await fn())?"matched":"not_matched";}catch(e){const code=String((e as any)?.code||"");return ["ENOTFOUND","ENODATA","ENONAME"].includes(code)?"not_matched":"unavailable";}
}
const catalog=()=>Object.fromEntries(categories.map(c=>[c,Object.fromEntries(Object.entries(AI_MODELS[c]).filter(([p])=>names.includes(p)).map(([p,ms])=>[p,ms.map((m:AIModelDef)=>({id:m.id,label:m.label,tier:m.tier,references:m.supports_references===true}))]))]));
type DomainDraft={kind:"domain";store_id:string;domain:string;mode:"connect"|"buy"};
type ProviderDraft={kind:"provider";category:AICategory;provider:string;model:string};
type Draft=DomainDraft|ProviderDraft;
function draftBody(v:any):Draft{
 if(v?.kind==="domain"){
  only(v,["kind","store_id","domain","mode"]);
  if(!ids(v.store_id)||!["connect","buy"].includes(v.mode))fail("invalid_input");
  return {kind:"domain",store_id:v.store_id,domain:validDomain(v.domain),mode:v.mode};
 }
 if(v?.kind==="provider"){
  only(v,["kind","category","provider","model"]);
  if(!categories.includes(v.category)||!names.includes(v.provider)||!AI_MODELS[v.category as AICategory]?.[v.provider]?.some(m=>m.id===v.model))fail("invalid_model");
  return {kind:"provider",category:v.category,provider:v.provider,model:v.model};
 }
 return fail("invalid_input");
}
export class NativeOrgInfra{
 constructor(private pool=getPool,private dns:InfraDns=defaultDns()){}
 private async tx<T>(fn:(db:Db)=>Promise<T>):Promise<T>{
  const db=await this.pool().getConnection();try{await db.query("BEGIN");const result=await fn(db);await db.query("COMMIT");return result;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async brand(db:Db,s:InfraScope,lock=false){
  const [rows]=await db.query<any[]>("SELECT id,name FROM brand_units WHERE user_id=? AND id=? AND status='active'"+(lock?" FOR UPDATE":""),scopeArgs(s));
  if(rows.length!==1)fail("brand_not_found",404);return rows[0];
 }
 private async table(db:Db,name:string){const [rows]=await db.query<any[]>("SELECT to_regclass(?) AS present",[name]);return Boolean(rows[0]?.present);}
 private async gate(db:Db,s:InfraScope,lock=false){
  if(process.env.NATIVE_ORG_INFRA_DRAFTS_ENABLED!=="true"||!await this.table(db,"native_org_infra_pilot_brands")||!await this.table(db,"native_org_infra_drafts"))return false;
  const [rows]=await db.query<any[]>("SELECT enabled FROM native_org_infra_pilot_brands WHERE user_id=? AND brand_id=?"+(lock?" FOR SHARE":""),scopeArgs(s));
  return rows.length===1&&rows[0].enabled===true;
 }
 private async stores(db:Db,s:InfraScope){
  const [rows]=await db.query<any[]>("SELECT id,name,slug,status FROM storefront_stores WHERE owner_user_id=? AND brand_id=? AND status IN ('active','draft') ORDER BY name,id LIMIT 100",scopeArgs(s));return rows;
 }
 private async assertStore(db:Db,s:InfraScope,id:string){
  if(!ids(id))fail("invalid_store");
  const [rows]=await db.query<any[]>("SELECT id FROM storefront_stores WHERE owner_user_id=? AND brand_id=? AND id=? AND status IN ('active','draft') FOR SHARE",[...scopeArgs(s),id]);
  if(rows.length!==1)fail("store_not_found",404);
 }
 private async drafts(db:Db,s:InfraScope,kind:Draft["kind"]){
  if(!await this.table(db,"native_org_infra_drafts"))return [];
  const [rows]=await db.query<any[]>("SELECT id,kind,payload,status,created_at,updated_at FROM native_org_infra_drafts WHERE user_id=? AND brand_id=? AND kind=? ORDER BY updated_at DESC,id LIMIT 80",[...scopeArgs(s),kind]);
  return rows.map(r=>({id:r.id,kind:r.kind,payload:json(r.payload),status:r.status,created_at:r.created_at,updated_at:r.updated_at}));
 }
 async domains(s:InfraScope){
  return this.tx(async db=>{
   const brand=await this.brand(db,s),stores=await this.stores(db,s);
   const [domains]=await db.query<any[]>(`SELECT d.store_id,d.domain,d.is_primary,d.verification_status,d.updated_at
    FROM storefront_domains d JOIN storefront_stores s ON s.id=d.store_id
    WHERE s.owner_user_id=? AND s.brand_id=? AND s.status IN ('active','draft')
    ORDER BY d.store_id,d.is_primary DESC,d.domain LIMIT 300`,scopeArgs(s));
   return {brand_name:brand.name,stores,domains:domains.map(d=>({store_id:d.store_id,domain:d.domain,primary:bool(d.is_primary),recorded_status:d.verification_status,updated_at:d.updated_at})),
    drafts:await this.drafts(db,s,"domain"),drafts_enabled:await this.gate(db,s),dns_live_checked:false,registrar:{provider:"cloudflare",credential_declared:Boolean(process.env.CLOUDFLARE_ACCOUNT_ID&&process.env.CLOUDFLARE_REGISTRAR_API_TOKEN),live_checked:false,purchase_allowed:false},
    // Legacy VPS's hardcoded IP is not a safe target. No forwarding host supplied by untrusted client headers.
    target_state:configuredTarget()?"declared":"not_confirmed",diagnostic_enabled:process.env.NATIVE_ORG_DOMAIN_DIAGNOSTIC_ENABLED==="true"&&await this.gate(db,s),native_activation_allowed:false};
  });
 }
 private async diagnosticScope(s:InfraScope,store:string,domain:string){
  return this.tx(async db=>{
   await this.brand(db,s,true);if(process.env.NATIVE_ORG_DOMAIN_DIAGNOSTIC_ENABLED!=="true"||!await this.gate(db,s,true))fail("diagnostic_disabled",403);
   await this.assertStore(db,s,store);
   const [rows]=await db.query<any[]>("SELECT d.domain FROM storefront_domains d JOIN storefront_stores s ON s.id=d.store_id WHERE s.owner_user_id=? AND s.brand_id=? AND d.store_id=? AND d.domain=?",[...scopeArgs(s),store,domain]);
   if(rows.length!==1)fail("domain_not_found",404);
  });
 }
 async diagnoseDomain(s:InfraScope,body:any){
  only(body,["store_id","domain"]);if(!ids(body.store_id))fail("invalid_store");const store=body.store_id,domain=validDomain(body.domain);
  await this.diagnosticScope(s,store,domain);
  const guide=guideFor(store,domain);
  const [txt,connection]=await Promise.all([
   guide.verification?checkDns(()=>this.dns.txt(guide.verification!.host),pieces=>pieces.some(v=>v.join("")===guide.verification!.value)):Promise.resolve("not_configured"),
   guide.connection?guide.connection.type==="A"?checkDns(()=>this.dns.a(domain),list=>list.includes(guide.connection!.value)):checkDns(()=>this.dns.cname(domain),list=>list.some(v=>v.toLowerCase().replace(/\.$/,"")===guide.connection!.value)):Promise.resolve("not_configured"),
  ]);
  // Recheck authorization after the read; never mutate legacy verification status or invoke provisioning.
  await this.diagnosticScope(s,store,domain);
  return {store_id:store,domain,guide,...{checks:{txt,connection}},https:"not_checked",observed_at:new Date().toISOString(),mutation_performed:false};
 }
 async providers(s:InfraScope){
  return this.tx(async db=>{
   const brand=await this.brand(db,s);
   let policy:"global"|"legacy"|"unconfirmed"="unconfirmed";
   if(await this.table(db,"master_settings")){
    const [settings]=await db.query<any[]>("SELECT value FROM master_settings WHERE key=? LIMIT 1",["platform_tools"]);
    const tool=json(settings[0]?.value);
    if(tool&&typeof tool.algorithms_v1_enabled==="boolean")policy=tool.algorithms_v1_enabled?"global":"legacy";
    else if(tool||!settings.length)policy="global"; // documented default if exact stored flag absent
   }
   const [algorithms]=await this.table(db,"ai_algorithms")?await db.query<any[]>(`SELECT function_key,modality,provider,model,is_enabled,coming_soon,updated_at FROM ai_algorithms
    WHERE function_key IN (?,?,?,?) ORDER BY function_key`,categories.map(c=>MODALITY_DEFAULT_KEYS[c])):[[]];
   // The DB evaluates presence. No plaintext, encrypted material, config_json or admin logs are selected.
   const [global]=await this.table(db,"integrations")?await db.query<any[]>(`SELECT provider,is_active,
    CASE WHEN key_encrypted IS NOT NULL AND key_encrypted<>'' THEN TRUE ELSE FALSE END AS credential_declared
    FROM integrations WHERE account_id=? AND provider=? ORDER BY updated_at DESC LIMIT 1`,["__global__","atlas"]):[[]];
   const [local]=await this.table(db,"integrations")?await db.query<any[]>(`SELECT provider,is_active,
    CASE WHEN key_encrypted IS NOT NULL AND key_encrypted<>'' THEN TRUE ELSE FALSE END AS credential_declared
    FROM integrations WHERE account_id=? AND provider IN (?,?,?,?,?) ORDER BY provider`,[s.userId+"::"+s.brandId,...names.filter(n=>n!=="atlas")]):[[]];
   const describe=(p:string,r:any,source:string)=>({provider:p,source,recorded:r!=null,active:r!=null&&bool(r.is_active),credential_declared:r!=null&&bool(r.credential_declared),live_checked:false});
   return {brand_name:brand.name,policy,models:catalog(),algorithms:algorithms.map(r=>({category:categories.find(c=>MODALITY_DEFAULT_KEYS[c]===r.function_key),function_key:r.function_key,provider:r.provider,model:r.model,enabled:bool(r.is_enabled),coming_soon:bool(r.coming_soon),updated_at:r.updated_at})),
    providers:[describe("atlas",global[0],"global"),...names.filter(p=>p!=="atlas").map(p=>describe(p,local.find(r=>r.provider===p),"exact_brand"))],
    drafts:await this.drafts(db,s,"provider"),drafts_enabled:await this.gate(db,s),execution_allowed:false};
  });
 }
 async saveDraft(s:InfraScope,body:any){
  only(body,["draft","confirm","operation_id"]);
  if(body.confirm!==true||typeof body.operation_id!=="string"||!/^[a-f0-9]{32}$/.test(body.operation_id))fail("confirmation_required");
  const d=draftBody(body.draft),id=fingerprint([...scopeArgs(s),body.operation_id]).slice(0,40),hash=fingerprint(d);
  return this.tx(async db=>{
   await this.brand(db,s,true);if(!await this.gate(db,s,true))fail("pilot_disabled",403);
   if(d.kind==="domain")await this.assertStore(db,s,d.store_id);
   const [old]=await db.query<any[]>("SELECT id,fingerprint,kind,status FROM native_org_infra_drafts WHERE user_id=? AND brand_id=? AND id=?",[...scopeArgs(s),id]);
   if(old.length){if(old[0].fingerprint!==hash||old[0].kind!==d.kind)fail("operation_conflict",409);return {id,status:old[0].status};}
   const [count]=await db.query<any[]>("SELECT count(*)::int AS total FROM native_org_infra_drafts WHERE user_id=? AND brand_id=?",scopeArgs(s));
   if(Number(count[0]?.total??0)>=80)fail("draft_limit",409);
   if(d.kind==="domain"){
    const [exists]=await db.query<any[]>("SELECT d.domain FROM storefront_domains d JOIN storefront_stores s ON s.id=d.store_id WHERE s.owner_user_id=? AND s.brand_id=? AND d.store_id=? AND d.domain=?",[...scopeArgs(s),d.store_id,d.domain]);
    if(exists.length)fail("domain_already_linked",409);
   }
   await db.query("INSERT INTO native_org_infra_drafts(user_id,brand_id,id,kind,fingerprint,payload,status) VALUES(?,?,?,?,?,?,'draft')",[...scopeArgs(s),id,d.kind,hash,JSON.stringify(d)]);
   return {id,status:"draft"};
  });
 }
 async cancelDraft(s:InfraScope,id:string,body:any){
  only(body,["confirm"]);if(body.confirm!==true||typeof id!=="string"||!/^[a-f0-9]{40}$/.test(id))fail("confirmation_required");
  return this.tx(async db=>{
   await this.brand(db,s,true);if(!await this.gate(db,s,true))fail("pilot_disabled",403);
   const [rows]=await db.query<any[]>("SELECT id,status FROM native_org_infra_drafts WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[...scopeArgs(s),id]);
   if(rows.length!==1)fail("draft_not_found",404);
   if(rows[0].status!=="cancelled")await db.query("UPDATE native_org_infra_drafts SET status='cancelled',updated_at=now() WHERE user_id=? AND brand_id=? AND id=?",[...scopeArgs(s),id]);
   return {id,status:"cancelled"};
  });
 }
}
