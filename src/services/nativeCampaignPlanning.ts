import {createHash} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type CampaignScope={userId:string;brandId:string};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const uuid=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const fields=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");};
const text=(v:any,max:number,min=0)=>{
 if(typeof v!=="string"||v.trim().length<min||v.length>max||/[\x00-\x08\x0b-\x1f\x7f]/.test(v))fail("invalid_text");
 return v.trim();
};
const clip=(v:any,n:number)=>typeof v==="string"?v.slice(0,n):"";
const obj=(v:any):any=>{if(typeof v==="string"){try{return JSON.parse(v);}catch{return {};}}return v||{};};
export const channelTypes={
 whatsapp:["text","image","video","buttons","list","poll"],
 instagram:["direct","image","video","post","story","reel"],
 email:["text","image","button","divider"],
 push:["text","image","deeplink"]
} as const;
const countFields=["target_count","sent_count","delivered_count","read_count","replied_count","failed_count","interested_count","neutral_count","negative_count","opted_out_count"] as const;
const statusList=["draft","scheduled","running","paused","completed","cancelled"];
const historyColumns="id,name,status,campaign_mode,use_ai,scheduled_at,created_at,updated_at,"+countFields.join(",");
const draftColumns="id,version,title,goal,audience_note,blocks,archived,updated_at,strategy";
const segments=["opted_in_customers","opted_in_leads","opted_in_subscribers"];
const zones=["America/Fortaleza","America/Sao_Paulo","America/Manaus","America/Rio_Branco"];
export function parseStrategy(v:any){
 fields(v,["segment","date","time","timezone","audience_cap","daily_cap"]);
 if(!segments.includes(v.segment)||!zones.includes(v.timezone)||
 typeof v.date!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(v.date)||
 !Number.isFinite(Date.parse(v.date))||new Date(v.date).toISOString().slice(0,10)!==v.date||
 v.date<"2020-01-01"||v.date>"2100-12-31"||
 typeof v.time!=="string"||!/^([01]\d|2[0-3]):[0-5]\d$/.test(v.time)||
 !Number.isSafeInteger(v.audience_cap)||v.audience_cap<1||v.audience_cap>10000||
 !Number.isSafeInteger(v.daily_cap)||v.daily_cap<1||v.daily_cap>v.audience_cap)fail("invalid_strategy");
 return {segment:v.segment,date:v.date,time:v.time,timezone:v.timezone,audience_cap:v.audience_cap,daily_cap:v.daily_cap};
}
function counters(r:any){return Object.fromEntries(countFields.map(k=>[k,r[k]!==null&&r[k]!==undefined&&Number.isSafeInteger(Number(r[k]))&&Number(r[k])>=0?Number(r[k]):null]));}
function history(r:any){return {id:r.id,title:clip(r.name,200),status:statusList.includes(r.status)?r.status:"unknown",mode:clip(r.campaign_mode,40),uses_ai:r.use_ai===true||Number(r.use_ai)===1,scheduled_at:r.scheduled_at,created_at:r.created_at,updated_at:r.updated_at,counters:counters(r)};}
function allowed(channel:any,kind:any){return typeof channel==="string"&&Object.prototype.hasOwnProperty.call(channelTypes,channel)&&(channelTypes as Record<string,readonly string[]>)[channel].includes(kind);}
export function parseBlocks(v:any){
 if(!Array.isArray(v)||v.length<1||v.length>20)fail("invalid_blocks");
 const seen=new Set<string>();
 return v.map((b:any)=>{
  fields(b,["id","channel","actionType","content","config"]);
  if(!uuid(b.id)||seen.has(b.id)||!allowed(b.channel,b.actionType))fail("invalid_blocks");
  seen.add(b.id);fields(b.config,["options"]);
  const content=text(b.content,1600,b.actionType==="divider"?0:1);
  const needsOptions=["buttons","list","poll","button"].includes(b.actionType);
  const raw=b.config.options??[];
  if(!Array.isArray(raw)||raw.length>10||(!needsOptions&&raw.length))fail("invalid_options");
  const options=raw.map((x:any)=>text(x,80,1));
  const limit=b.actionType==="buttons"?3:b.actionType==="button"?1:10;
  const minimum=b.actionType==="poll"?2:needsOptions?1:0;
  if(options.length>limit||options.length<minimum||new Set(options).size!==options.length)fail("invalid_options");
  return {id:b.id,channel:b.channel,actionType:b.actionType,content,useAi:false,aiInstruction:"",config:{options}};
 });
}
function historicBlocks(r:any){
 const list=obj(r.settings)?.composer?.actionBlocks;
 if(!Array.isArray(list))return {blocks:[],omitted:0};
 const blocks=list.slice(0,20).filter(b=>b&&allowed(b.channel,b.actionType)).map(b=>({channel:b.channel,actionType:b.actionType,content:clip(b.content,1600),uses_ai:b.useAi===true,configuration_available:false}));
 return {blocks,omitted:list.length-blocks.length};
}
function plan(r:any){return {id:r.id,version:Number(r.version),title:r.title,goal:r.goal,audience_note:r.audience_note,blocks:obj(r.blocks),archived:r.archived===true,updated_at:r.updated_at,strategy:r.strategy==null?null:parseStrategy(obj(r.strategy)),dispatch_enabled:false};}
export class NativeCampaignPlanning{
 constructor(private pool=getPool){}
 private async tx<T>(fn:(db:Db)=>Promise<T>,write=false){
  const db=await this.pool().getConnection();
  try{await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");const out=await fn(db);await db.query("COMMIT");return out;}
  catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async context(db:Db,s:CampaignScope,write=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);
  if(b.length!==1)fail("brand_scope_required",403);
  const [rows]=await db.query<any[]>("SELECT to_regclass('campaign_history') AS history,to_regclass('native_campaign_plans') AS plans,to_regclass('native_campaign_plan_receipts') AS receipts,to_regclass('native_campaign_plan_pilot_brands') AS pilot");
  const t=rows[0];let enabled=false;
  if(t.plans&&t.receipts&&t.pilot&&process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED==="true"){
   const [v]=await db.query<any[]>("SELECT enabled FROM native_campaign_plan_pilot_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),[s.userId,s.brandId]);
   enabled=v.length===1&&v[0].enabled===true;
  }
  if(write&&!enabled)fail("pilot_disabled",403);
  return {history:!!t.history,plans:!!t.plans,receipts:!!t.receipts,enabled};
 }
 async list(s:CampaignScope,raw:any){
  fields(raw,["history_offset","plan_offset"]);
  const offset=(v:any)=>{if(!Number.isInteger(v)||v<0||v>10000)fail("invalid_offset");return v as number;};
  const ho=offset(raw.history_offset??0),po=offset(raw.plan_offset??0);
  return this.tx(async db=>{
   const ctx=await this.context(db,s);
   const [h]=ctx.history?await db.query<any[]>(`SELECT ${historyColumns} FROM campaign_history WHERE user_id=? AND brand_id=? ORDER BY created_at DESC,id LIMIT 51 OFFSET ?`,[s.userId,s.brandId,ho]):[[]];
   const [p]=ctx.plans?await db.query<any[]>(`SELECT id,version,title,archived,updated_at,jsonb_array_length(blocks) AS block_count FROM native_campaign_plans WHERE user_id=? AND brand_id=? ORDER BY archived ASC,updated_at DESC,id LIMIT 51 OFFSET ?`,[s.userId,s.brandId,po]):[[]];
   return {history_available:ctx.history,plans_available:ctx.plans,mutation_enabled:ctx.enabled,dispatch_enabled:false,
    history:h.slice(0,50).map(history),plans:p.slice(0,50).map(r=>({id:r.id,version:Number(r.version),title:r.title,archived:r.archived===true,updated_at:r.updated_at,block_count:Number(r.block_count)})),history_more:h.length>50,plans_more:p.length>50};
  });
 }
 async detail(s:CampaignScope,raw:any){
  fields(raw,["id"]);if(!id(raw.id))fail("invalid_id");
  return this.tx(async db=>{
   const ctx=await this.context(db,s);if(!ctx.history)fail("history_unavailable",503);
   const [h]=await db.query<any[]>(`SELECT ${historyColumns},settings,message_template FROM campaign_history WHERE user_id=? AND brand_id=? AND id=?`,[s.userId,s.brandId,raw.id]);
   if(h.length!==1)fail("campaign_not_found",404);
   return {campaign:{...history(h[0]),...historicBlocks(h[0]),message_template:clip(h[0].message_template,1600)}};
  });
 }
 async planDetail(s:CampaignScope,raw:any){
  fields(raw,["id"]);if(!uuid(raw.id))fail("invalid_id");
  return this.tx(async db=>{
   const ctx=await this.context(db,s);if(!ctx.plans)fail("plans_unavailable",503);
   const [rows]=await db.query<any[]>(`SELECT ${draftColumns} FROM native_campaign_plans WHERE user_id=? AND brand_id=? AND id=?`,[s.userId,s.brandId,raw.id]);
   if(rows.length!==1)fail("plan_not_found",404);return {plan:plan(rows[0])};
  });
 }
 async save(s:CampaignScope,raw:any){
  fields(raw,["id","operation_id","version","title","goal","audience_note","blocks","archived","confirm","strategy"]);
  if(!uuid(raw.id)||!uuid(raw.operation_id)||!Number.isSafeInteger(raw.version)||raw.version<0||raw.version>1000000||typeof raw.archived!=="boolean"||raw.confirm!==true)fail("confirmation_required");
  const input={id:raw.id,version:raw.version,title:text(raw.title,120,1),goal:text(raw.goal,800,1),audience_note:text(raw.audience_note,800),blocks:parseBlocks(raw.blocks),archived:raw.archived};
  const strategy=raw.strategy===undefined?undefined:parseStrategy(raw.strategy);
  const fingerprint=createHash("sha256").update(JSON.stringify(strategy===undefined?input:{...input,strategy})).digest("hex");
  return this.tx(async db=>{
   await this.context(db,s,true);
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native_campaign_planning"]);
   const [receipts]=await db.query<any[]>("SELECT fingerprint,plan_id,version FROM native_campaign_plan_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,raw.operation_id]);
   if(receipts.length){
    if(receipts[0].fingerprint!==fingerprint)fail("idempotency_conflict",409);
    return {receipt:{operation_id:raw.operation_id,id:receipts[0].plan_id,version:Number(receipts[0].version)}};
   }
   const [current]=await db.query<any[]>("SELECT version FROM native_campaign_plans WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[s.userId,s.brandId,input.id]);
   if(input.version===0&&current.length||input.version!==0&&Number(current[0]?.version)!==input.version)fail("revision_conflict",409);
   if(input.version===0){
    if(input.archived)fail("invalid_input");
    const [totals]=await db.query<any[]>("SELECT COUNT(*)::int AS count FROM native_campaign_plans WHERE user_id=? AND brand_id=?",[s.userId,s.brandId]);
    if(Number(totals[0]?.count)>=200)fail("plan_limit",409);
    await db.query("INSERT INTO native_campaign_plans(user_id,brand_id,id,title,goal,audience_note,blocks,strategy) VALUES(?,?,?,?,?,?,?::jsonb,?::jsonb)",[s.userId,s.brandId,input.id,input.title,input.goal,input.audience_note,JSON.stringify(input.blocks),strategy===undefined?null:JSON.stringify(strategy)]);
   }else await db.query("UPDATE native_campaign_plans SET title=?,goal=?,audience_note=?,blocks=?::jsonb,archived=?,strategy=COALESCE(?::jsonb,strategy),version=version+1,updated_at=NOW() WHERE user_id=? AND brand_id=? AND id=? AND version=?",[input.title,input.goal,input.audience_note,JSON.stringify(input.blocks),input.archived,strategy===undefined?null:JSON.stringify(strategy),s.userId,s.brandId,input.id,input.version]);
   const version=input.version+1;
   await db.query("INSERT INTO native_campaign_plan_receipts(user_id,brand_id,operation_id,fingerprint,plan_id,version) VALUES(?,?,?,?,?,?)",[s.userId,s.brandId,raw.operation_id,fingerprint,input.id,version]);
   return {receipt:{operation_id:raw.operation_id,id:input.id,version}};
  },true);
 }
 // Read-only after explicit pilot registration. Do not use the legacy
 // requireConsentForMarketing default or hasActiveConsent (NULL brand fallback).
 private async audiencePlan(db:Db,s:CampaignScope,raw:any){
  if(!uuid(raw.id)||!Number.isSafeInteger(raw.version)||raw.version<1)fail("invalid_audience_revision");
  const ctx=await this.context(db,s);
  if(!ctx.plans)fail("plans_unavailable",503);
  const [rows]=await db.query<any[]>(`SELECT ${draftColumns} FROM native_campaign_plans WHERE user_id=? AND brand_id=? AND id=?`,[s.userId,s.brandId,raw.id]);
  if(rows.length!==1)fail("plan_not_found",404);
  const p=plan(rows[0]);
  if(p.version!==raw.version)fail("revision_conflict",409);
  if(p.archived||!p.strategy)fail("audience_plan_required",409);
  const blocks=p.blocks;
  if(!Array.isArray(blocks)||!blocks.length||blocks.length>20||blocks.some((b:any)=>!allowed(b.channel,b.actionType)))fail("invalid_blocks");
  const channels=[...new Set<string>(blocks.map((b:any)=>b.channel))].map(channel=>({channel,available:channel==="whatsapp",reason:channel==="whatsapp"?null:"channel_evidence_unavailable"}));
  return {p,channels,enabled:ctx.enabled&&process.env.NATIVE_CAMPAIGN_AUDIENCE_ENABLED==="true"};
 }
 async audienceOptions(s:CampaignScope,raw:any){
  fields(raw,["id","version"]);
  return this.tx(async db=>{
   const a=await this.audiencePlan(db,s,raw);
   const empty={id:raw.id,version:raw.version,dispatch_enabled:false,channels:a.channels,instances:[]};
   if(!a.enabled)return {...empty,state:"pilot_disabled"};
   if(!a.channels.some(x=>x.available))return {...empty,state:"unsupported_channels"};
   const [t]=await db.query<any[]>("SELECT to_regclass('whatsapp_instances') AS instances,to_regclass('native_campaign_marketing_proofs') AS proofs,to_regclass('lgpd_optouts') AS optouts,to_regclass('wa_send_blocks') AS blocks,to_regclass('wa_message_consents') AS consents");
   if(Object.values(t[0]).some(v=>!v))return {...empty,state:"sources_unavailable"};
   const [instances]=await db.query<any[]>("SELECT id,name,status,phone FROM whatsapp_instances WHERE created_by=? AND brand_id=? AND owner_type='admin' ORDER BY name,id LIMIT 101",[s.userId,s.brandId]);
   if(instances.length>100)return {...empty,state:"instance_limit"};
   return {...empty,state:"ready",instances:instances.filter(x=>id(x.id)).map(x=>({id:x.id,name:clip(x.name,80),available:x.status==="connected"&&/^55[1-9][0-9]{9,10}$/.test(String(x.phone||"").replace(/[^0-9]/g,""))&&/^\+?[0-9 ().-]+$/.test(String(x.phone||"")),status:x.status==="connected"?"connected":"disconnected"}))};
  });
 }
 async audiencePreview(s:CampaignScope,raw:any){
  fields(raw,["id","version","instance_id"]);
  if(!id(raw.instance_id))fail("invalid_instance");
  return this.tx(async db=>{
   await db.query("SET LOCAL statement_timeout = '5s'");
   // A role unable to see all suppression rows must error, not silently omit them.
   await db.query("SET LOCAL row_security = off");
   const a=await this.audiencePlan(db,s,raw);
   if(!a.enabled)fail("pilot_disabled",403);
   if(!a.channels.some(x=>x.available))fail("channel_evidence_unavailable",409);
   const [t]=await db.query<any[]>("SELECT to_regclass('whatsapp_instances') AS instances,to_regclass('native_campaign_marketing_proofs') AS proofs,to_regclass('lgpd_optouts') AS optouts,to_regclass('wa_send_blocks') AS blocks,to_regclass('wa_message_consents') AS consents");
   if(Object.values(t[0]).some(v=>!v))fail("audience_sources_unavailable",503);
   const [instances]=await db.query<any[]>("SELECT id,name,status,phone FROM whatsapp_instances WHERE created_by=? AND brand_id=? AND owner_type='admin' AND id=?",[s.userId,s.brandId,raw.instance_id]);
   const instance=instances[0];
   if(instances.length!==1)fail("instance_not_found",404);
   const sender=String(instance.phone||"").replace(/[^0-9]/g,"");
   if(instance.status!=="connected"||!/^\+?[0-9 ().-]+$/.test(String(instance.phone||""))||!/^55[1-9][0-9]{9,10}$/.test(sender))fail("instance_unavailable",409);
   const strategy=a.p.strategy!;
   let source="",params:string[]=[];
   if(strategy.segment==="opted_in_customers"){
    source="SELECT phone,email FROM clients WHERE user_id=? AND brand_id=? AND is_active=TRUE AND status NOT IN ('lost','inactive')";
    params=[s.userId,s.brandId];
   }else if(strategy.segment==="opted_in_leads"){
    const [cols]=await db.query<any[]>("SELECT column_name FROM information_schema.columns WHERE table_schema=current_schema() AND table_name='customers'");
    const names=new Set(cols.map(x=>x.column_name));
    const owner=names.has("owner_user_id")?"owner_user_id":names.has("user_id")?"user_id":null;
    if(!owner||!["brand_id","phone","email","status"].every(k=>names.has(k)))fail("audience_sources_unavailable",503);
    source=`SELECT phone,email FROM customers WHERE ${owner}=? AND brand_id=? AND status IN ('new','assigned','contact_attempted','phone_only','contacted','replied','negotiating','converted')`;
    params=[s.userId,s.brandId];
   }else{
    // Club membership is brand-owned; join already verified owner, never
    // infer a marketing subscription from paid membership or membership status.
    source="SELECT m.phone,m.email FROM subscriber_club_members m JOIN brand_units u ON u.id=m.brand_id WHERE u.user_id=? AND m.brand_id=? AND m.status='active' AND m.cancelled_at IS NULL";
    params=[s.userId,s.brandId];
   }
   const [size]=await db.query<any[]>(`SELECT count(*)::int AS n FROM (${source} LIMIT 20001) bounded`,params);
   if(!size[0]||size[0].n>20000)fail("audience_scan_limit",409);
   // Bounded exact aggregation: no partial results or exposed recipient IDs.
   // Only fully specified Brazilian international numbers qualify. Opt-outs
   // additionally check local and 0055 aliases conservatively, never merge them
   // into an eligible destination. Any duplicate's email suppression wins.
   const [rows]=await db.query<any[]>(`SELECT * FROM (
    WITH candidates AS MATERIALIZED (${source} LIMIT 20001),
    normalized AS (
     SELECT CASE WHEN phone ~ '^[+]{0,1}[0-9 ().-]+$' AND regexp_replace(phone,'[^0-9]','','g') ~ '^55[1-9][0-9]{9,10}$'
       THEN regexp_replace(phone,'[^0-9]','','g') ELSE NULL END AS phone,
       regexp_replace(coalesce(phone,''),'[^0-9]','','g') AS raw_digits,
       lower(trim(coalesce(email,''))) AS email FROM candidates
    ), email_suppression AS (
     SELECT DISTINCT CASE WHEN raw_digits ~ '^55[1-9][0-9]{9,10}$' THEN raw_digits
       WHEN raw_digits ~ '^[1-9][0-9]{9,10}$' THEN '55'||raw_digits
       WHEN raw_digits ~ '^0055[1-9][0-9]{9,10}$' THEN substring(raw_digits from 3) END AS phone
     FROM normalized n WHERE n.email<>'' AND EXISTS(SELECT 1 FROM lgpd_optouts o WHERE o.email_normalized=n.email)
    ), grouped AS (
     SELECT n.phone,count(*)::int AS copies FROM normalized n WHERE n.phone IS NOT NULL GROUP BY n.phone
    ), classified AS (
     SELECT g.copies,CASE
      WHEN g.phone IN (SELECT phone FROM email_suppression) OR EXISTS(SELECT 1 FROM lgpd_optouts o WHERE o.phone_normalized IN (g.phone,substring(g.phone from 3),'00'||g.phone)) THEN 'opted_out'
      WHEN g.phone=? THEN 'self'
      WHEN EXISTS(SELECT 1 FROM wa_send_blocks b WHERE b.phone_normalized IN (g.phone,substring(g.phone from 3),'00'||g.phone) AND b.active IS NOT FALSE
       AND (b.expires_at IS NULL OR b.expires_at>now()) AND
       (b.scope='global' OR (b.scope='user' AND b.user_id=?) OR (b.scope='brand' AND b.brand_id=?) OR b.scope IS NULL OR b.scope NOT IN ('global','user','brand'))) THEN 'blocked'
      WHEN EXISTS(SELECT 1 FROM wa_message_consents c WHERE c.phone_normalized IN (g.phone,substring(g.phone from 3),'00'||g.phone)
       AND c.purpose='marketing' AND c.revoked_at IS NOT NULL AND (c.user_id IS NULL OR c.user_id=?) AND (c.brand_id IS NULL OR c.brand_id=?)) THEN 'revoked'
      WHEN EXISTS(SELECT 1 FROM native_campaign_marketing_proofs p WHERE p.user_id=? AND p.brand_id=? AND p.instance_id=? AND p.sender_phone=? AND p.phone=g.phone AND p.channel='whatsapp' AND p.purpose='marketing' AND p.revoked_at IS NOT NULL) THEN 'revoked'
      WHEN EXISTS(SELECT 1 FROM native_campaign_marketing_proofs p WHERE p.user_id=? AND p.brand_id=? AND p.instance_id=? AND p.sender_phone=? AND p.phone=g.phone
       AND p.channel='whatsapp' AND p.purpose='marketing' AND p.source='subject_double_opt_in'
       AND p.revoked_at IS NULL AND p.granted_at<=p.verified_at AND p.verified_at<=now() AND length(trim(p.proof_ref))>=16 AND length(trim(p.notice_version))>0) THEN 'eligible'
      ELSE 'no_proof' END AS outcome FROM grouped g
    )
    SELECT (SELECT count(*)::int FROM candidates) AS records,
     (SELECT count(*)::int FROM normalized WHERE phone IS NULL) AS invalid_phone,
     count(*)::int AS unique_phones,coalesce(sum(copies-1),0)::int AS duplicates,
     count(*) FILTER(WHERE outcome='eligible')::int AS eligible,
     count(*) FILTER(WHERE outcome='opted_out')::int AS opted_out,
     count(*) FILTER(WHERE outcome='self')::int AS self,
     count(*) FILTER(WHERE outcome='blocked')::int AS blocked,
     count(*) FILTER(WHERE outcome='revoked')::int AS revoked,
     count(*) FILTER(WHERE outcome='no_proof')::int AS no_proof FROM classified
   ) result`,[...params,sender,s.userId,s.brandId,s.userId,s.brandId,s.userId,s.brandId,raw.instance_id,sender,s.userId,s.brandId,raw.instance_id,sender]);
   const counts=rows[0];
   if(!counts||counts.records>20000)fail("audience_scan_limit",409);
   const planned=Math.min(counts.eligible,strategy.audience_cap);
   return {id:a.p.id,version:a.p.version,instance_id:instance.id,segment:strategy.segment,channel:"whatsapp",counts,
    planned,above_cap:counts.eligible-planned,daily_cap:strategy.daily_cap,audience_cap:strategy.audience_cap,
    minimum_days:Math.ceil(planned/strategy.daily_cap),checked_at:new Date().toISOString(),dispatch_enabled:false};
  });
 }
 async receipt(s:CampaignScope,raw:any){
  fields(raw,["operation_id"]);if(!uuid(raw.operation_id))fail("invalid_input");
  return this.tx(async db=>{
   const ctx=await this.context(db,s);if(!ctx.receipts)fail("plans_unavailable",503);
   const [rows]=await db.query<any[]>("SELECT plan_id,version FROM native_campaign_plan_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,raw.operation_id]);
   return {receipt:rows.length?{operation_id:raw.operation_id,id:rows[0].plan_id,version:Number(rows[0].version)}:null};
  });
 }
}
