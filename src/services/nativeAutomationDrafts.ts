import {createHash} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
import {normalizeText} from "./automationMatchLogic";
import type {AutomationScope} from "./nativeAutomationConsole";

type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const uid=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,80}$/.test(v);
const uuid=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const fields=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k))||keys.some(k=>!Object.prototype.hasOwnProperty.call(v,k)))fail("invalid_draft_fields");};
const text=(v:any,max:number,min=0)=>{if(typeof v!=="string"||v.trim().length<min||v.length>max||/[\x00-\x08\x0b-\x1f\x7f]/.test(v))fail("invalid_draft_text");return v.trim() as string;};
const int=(v:any,min:number,max:number)=>{if(!Number.isSafeInteger(v)||v<min||v>max)fail("invalid_draft_number");return v as number;};
const choice=<T extends string>(v:any,allowed:readonly T[])=>{if(typeof v!=="string"||!allowed.includes(v as T))fail("invalid_draft_choice");return v as T;};
const obj=(v:any):any=>typeof v==="string"?JSON.parse(v):v;
export const draftEvents={
 instagram:["novo_seguidor","dm_keyword","comentario_keyword","mencao_story","resposta_padrao_dm"],
 whatsapp:["dm_recebida","dm_keyword","lead_recebido"],
 leads:["lead_criado","lead_status_alterado","pedido_criado"],
 email:["formulario_contato"],
} as const;
export const draftActions={
 instagram:["enviar_dm_ig","comentar_ig","publicar_conteudo"],
 whatsapp:["enviar_dm_wa","iniciar_fluxo","notificar_equipe"],
 leads:["notificar_equipe","enviar_dm_wa","iniciar_fluxo"],
 email:["enviar_email"],
} as const;
const actions=Array.from(new Set(Object.values(draftActions).flat()));
const zones=["America/Fortaleza","America/Sao_Paulo","America/Manaus","America/Rio_Branco"];
const frequencies=["diario","semanal","mensal","uma_vez","intervalo"];
const statuses=["any","new","assigned","contact_attempted","phone_only","contacted","replied","negotiating","converted","lost","inactive"];
const time=(v:any)=>{if(typeof v!=="string"||!/^([01]\d|2[0-3]):[0-5]\d$/.test(v))fail("invalid_draft_time");return v as string;};
const date=(v:any)=>{if(typeof v!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(v)||v<"2020-01-01"||v>"2100-12-31"||!Number.isFinite(Date.parse(v))||new Date(v).toISOString().slice(0,10)!==v)fail("invalid_draft_date");return v as string;};
function uniqueInts(v:any,min:number,max:number){
 if(!Array.isArray(v)||v.length>max-min+1)fail("invalid_draft_days");
 const list:number[]=v.map((x:any)=>int(x,min,max));if(new Set(list).size!==list.length)fail("invalid_draft_days");return list.sort((a,b)=>a-b);
}
function trigger(v:any){
 if(v?.kind==="event"){
  fields(v,["kind","platform","event","keywords","keyword_mode"]);
  const platform=choice(v.platform,Object.keys(draftEvents) as (keyof typeof draftEvents)[]);
  const event=choice(v.event,draftEvents[platform]);
  if(!Array.isArray(v.keywords)||v.keywords.length>20)fail("invalid_draft_keywords");
  const keywords:string[]=v.keywords.map((x:any)=>text(x,80,1));
  const normalized=keywords.map(normalizeText);
  if(normalized.some(k=>!k)||new Set(normalized).size!==keywords.length||(["comentario_keyword","dm_keyword"].includes(event)&&!keywords.length))fail("invalid_draft_keywords");
  return {kind:"event" as const,platform,event,keywords,keyword_mode:choice(v.keyword_mode,["any","all"])};
 }
 fields(v,["kind","frequency","timezone","time","weekdays","monthdays","date","interval_minutes"]);
 if(v.kind!=="schedule")fail("invalid_draft_trigger");
 const frequency=choice(v.frequency,frequencies),timezone=choice(v.timezone,zones),wd=uniqueInts(v.weekdays,0,6),md=uniqueInts(v.monthdays,1,31);
 if((frequency==="semanal")!==!!wd.length||(frequency==="mensal")!==!!md.length)fail("invalid_draft_days");
 if(frequency==="intervalo"){
  if(v.time!==null||v.date!==null)fail("invalid_draft_schedule");
  return {kind:"schedule" as const,frequency,timezone,time:null,weekdays:wd,monthdays:md,date:null,interval_minutes:int(v.interval_minutes,1,43200)};
 }
 if(v.interval_minutes!==null||((frequency==="uma_vez")!==(v.date!==null)))fail("invalid_draft_schedule");
 return {kind:"schedule" as const,frequency,timezone,time:time(v.time),weekdays:wd,monthdays:md,date:v.date===null?null:date(v.date),interval_minutes:null};
}
// Shared native predicate: callers must validate persisted definitions with
// parseAutomationDraft before considering execution. Never use the host clock.
export function draftHourAllowed(at:Date,hours:{start:number;end:number;timezone:string}|null):boolean{
 if(!Number.isFinite(at.getTime()))return false;
 if(!hours)return true;
 const {start,end,timezone}=hours;
 if(!Number.isInteger(start)||!Number.isInteger(end)||start<0||start>23||end<0||end>24||start===end||!zones.includes(timezone))return false;
 const hour=Number(new Intl.DateTimeFormat("en-US",{timeZone:timezone,hour:"2-digit",hourCycle:"h23"}).format(at));
 return start<end?hour>=start&&hour<end:hour>=start||hour<end;
}
export function draftKeywordAllowed(message:string,event:string,keywords:readonly string[],mode:"all"|"any"):boolean{
 const normalized=keywords.map(normalizeText);
 if(normalized.some(k=>!k)||new Set(normalized).size!==normalized.length)return false;
 if(!normalized.length)return !["comentario_keyword","dm_keyword"].includes(event);
 const msg=normalizeText(message);
 const matches=normalized.map(k=>msg.includes(k));
 return mode==="all"?matches.every(Boolean):mode==="any"&&matches.some(Boolean);
}
export function parseAutomationDraft(v:any){
 fields(v,["title","description","trigger","conditions","pipeline","limits","priority","archived"]);
 const tr=trigger(v.trigger);
 const c=v.conditions;fields(c,["consent_required","exclude_opt_out","review_required","lead_status","required_tag"]);
 if(c.consent_required!==true||c.exclude_opt_out!==true||c.review_required!==true)fail("mandatory_draft_guards");
 const conditions={consent_required:true,exclude_opt_out:true,review_required:true,lead_status:choice(c.lead_status,statuses),required_tag:text(c.required_tag,60)};
 const l=v.limits;fields(l,["per_actor","cooldown_seconds","per_hour","per_day","window_seconds","hours"]);
 const per_hour=int(l.per_hour,1,1000),per_day=int(l.per_day,1,10000),per_actor=int(l.per_actor,1,1000);
 if(per_hour>per_day||per_actor>per_day)fail("invalid_draft_limits");
 let hours=null;
 if(l.hours!==null){
  fields(l.hours,["start","end","timezone"]);
  const start=int(l.hours.start,0,23),end=int(l.hours.end,0,24);
  if(start===end)fail("invalid_draft_hours");
  hours={start,end,timezone:choice(l.hours.timezone,zones)};
 }
 const limits={per_actor,cooldown_seconds:int(l.cooldown_seconds,0,2592000),per_hour,per_day,window_seconds:int(l.window_seconds,60,2592000),hours};
 if(!Array.isArray(v.pipeline)||v.pipeline.length<1||v.pipeline.length>12)fail("invalid_draft_pipeline");
 const seen=new Set<string>();const permitted=tr.kind==="event"?draftActions[tr.platform]:actions;
 const pipeline=v.pipeline.map((step:any)=>{
  fields(step,["id","type","content","subject","delay_seconds","target"]);
  if(!uuid(step.id)||seen.has(step.id))fail("invalid_draft_pipeline");seen.add(step.id);
  const type=choice(step.type,permitted);
  const target=choice(step.target,["event_actor","reviewed_audience","team","content_review","flow_review"]);
  const expected=type==="notificar_equipe"?"team":type==="publicar_conteudo"?"content_review":type==="iniciar_fluxo"?"flow_review":tr.kind==="event"?"event_actor":"reviewed_audience";
  if(target!==expected||(type!=="enviar_email"&&step.subject!==""))fail("invalid_draft_target");
  return {id:step.id,type,content:text(step.content,1600,1),subject:text(step.subject,140,type==="enviar_email"?1:0),delay_seconds:int(step.delay_seconds,0,86400),target};
 });
 if(typeof v.archived!=="boolean")fail("invalid_draft_archive");
 return {title:text(v.title,120,1),description:text(v.description,800),trigger:tr,conditions,pipeline,limits,priority:int(v.priority,1,1000),archived:v.archived};
}
// Deterministic, bounded replay of a single immutable revision. No adapter,
// scheduler, contact lookup, provider, or database write is reachable here.
const labCases=["single","repeat","burst","duplicate","no_consent","withdraw","wrong_event"] as const;
type LabRow={at:string;actor:string;event:string;kind:"trigger"|"step"|"withdrawal";outcome:string;step?:number;action?:string;target?:string};
const iso=(n:number)=>new Date(n).toISOString();
const labStart=(v:any)=>{
 if(typeof v!=="string"||!/^20[2-9]\d-\d{2}-\d{2}T\d{2}:\d{2}:00\.000Z$/.test(v)||!Number.isFinite(Date.parse(v))||iso(Date.parse(v))!==v)fail("invalid_lab_clock");
 return Date.parse(v);
};
export function parseLabInput(raw:any){
 fields(raw,["id","version","synthetic","start_at","hours","scenario","message","lead_status","tag"]);
 if(raw.synthetic!==true||!uuid(raw.id))fail("synthetic_required");
 return {id:raw.id as string,version:int(raw.version,1,100),start:labStart(raw.start_at),hours:int(raw.hours,1,48),scenario:choice(raw.scenario,labCases),message:text(raw.message,400),status:choice(raw.lead_status,statuses.filter(x=>x!=="any")),tag:text(raw.tag,60)};
}
type LabInput=ReturnType<typeof parseLabInput>;
type LabDefinition=ReturnType<typeof parseAutomationDraft>;
function occurrences(tr:Extract<LabDefinition["trigger"],{kind:"schedule"}>,start:number,end:number){
 const times:number[]=[];let truncated=false;
 const add=(n:number)=>{if(times.length>=24){truncated=true;return false;}times.push(n);return true;};
 if(tr.frequency==="intervalo"){
  const period=tr.interval_minutes!*60000;
  // The laboratory clock is the explicit anchor. No assumed real last_run_at.
  for(let t=start+period;t<=end;t+=period)if(!add(t))break;
 }else{
  const f=new Intl.DateTimeFormat("en-CA",{timeZone:tr.timezone,year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",hourCycle:"h23"});
  for(let t=start;t<=end;t+=60000){
   const p=Object.fromEntries(f.formatToParts(new Date(t)).map(x=>[x.type,x.value]));
   const day=p.year+"-"+p.month+"-"+p.day;
   if(p.hour+":"+p.minute!==tr.time)continue;
   if(tr.frequency==="uma_vez"&&day!==tr.date)continue;
   if(tr.frequency==="semanal"&&!tr.weekdays.includes(new Date(day+"T00:00:00Z").getUTCDay()))continue;
   if(tr.frequency==="mensal"&&!tr.monthdays.includes(Number(p.day)))continue;
   if(!add(t))break;
  }
 }
 return {times,truncated};
}
export function replayAutomationLab(definition:unknown,raw:LabInput){
 const d=parseAutomationDraft(definition),start=raw.start,end=start+raw.hours*3600000;
 if(d.trigger.kind==="schedule"&&["repeat","wrong_event"].includes(raw.scenario))fail("invalid_lab_scenario");
 const zone=d.limits.hours?.timezone??(d.trigger.kind==="schedule"?d.trigger.timezone:"America/Fortaleza");
 const dayfmt=new Intl.DateTimeFormat("en-CA",{timeZone:zone,year:"numeric",month:"2-digit",day:"2-digit"});
 const day=(t:number)=>dayfmt.format(new Date(t));
 const rows:LabRow[]=[],seen=new Set<string>(),starts:{actor:string;at:number}[]=[],withdrawn=new Set<string>();
 type Event={kind:"trigger"|"step"|"withdrawal";at:number;actor:string;event:string;step?:number;platform?:string;eventType?:string;serial:number};
 const pending:Event[]=[];let serial=0;
 const push=(e:Omit<Event,"serial">)=>pending.push({...e,serial:serial++});
 const addTrigger=(at:number,actor:string,event:string)=>push({kind:"trigger",at,actor,event,
  ...(d.trigger.kind==="event"?{platform:d.trigger.platform,eventType:raw.scenario==="wrong_event"?"qa-other-event":d.trigger.event}:{platform:"schedule",eventType:"clock_tick"})});
 let truncated=false,occurrenceCount=0;
 if(d.trigger.kind==="schedule"){
  const occ=occurrences(d.trigger,start,end);truncated=occ.truncated;occurrenceCount=occ.times.length;
  occ.times.forEach((t,i)=>addTrigger(t,raw.scenario==="burst"?"QA-"+(i+1):"QA-1","evento-"+(i+1)));
  if(raw.scenario==="duplicate"&&occ.times.length)addTrigger(occ.times[0],"QA-1","evento-1");
 }else{
  const count=raw.scenario==="burst"?12:raw.scenario==="repeat"?4:raw.scenario==="duplicate"?2:1;
  for(let i=0;i<count;i++){
   const n=raw.scenario==="repeat"?i*60000:raw.scenario==="burst"?i*1000:0;
   addTrigger(start+n,raw.scenario==="burst"?"QA-"+(i+1):"QA-1","evento-"+(raw.scenario==="duplicate"?1:i+1));
  }
 }
 if(raw.scenario==="withdraw"&&pending.length){
  // Withdrawal occurs after the first trigger, before delayed actions at the
  // same instant. A zero-delay first step may already have reached QA review.
  push({kind:"withdrawal",at:pending[0].at+1000,actor:"QA-1",event:"revogacao"});
 }
 const row=(e:Event,outcome:string):LabRow=>({at:iso(e.at),actor:e.actor,event:e.event,kind:e.kind,outcome,...(e.step===undefined?{}:{step:e.step+1,action:d.pipeline[e.step].type,target:d.pipeline[e.step].target})});
 const counts={triggers:0,admitted:0,excluded:0,review:0,blocked:0,pending:0,duplicates:0};
 while(pending.length){
  pending.sort((a,b)=>a.at-b.at||(a.kind==="withdrawal"?-1:b.kind==="withdrawal"?1:0)||a.serial-b.serial);
  const e=pending.shift()!;
  if(e.kind==="withdrawal"){if(e.at<=end){withdrawn.add(e.actor);rows.push(row(e,"withdrawn"));}continue;}
  const allowedAt=draftHourAllowed(new Date(e.at),d.limits.hours);
  if(e.kind==="trigger"){
   if(e.at>end)continue;
   counts.triggers++;
   let outcome="admitted";
   if(seen.has(e.event))outcome="duplicate_event";
   else {
    seen.add(e.event);
    const past=starts.filter(x=>x.actor===e.actor),last=past.at(-1);
    if(d.archived)outcome="archived";
    else if(d.trigger.kind==="event"&&(e.platform!==d.trigger.platform||e.eventType!==d.trigger.event))outcome="event_mismatch";
    else if(d.trigger.kind==="event"&&!draftKeywordAllowed(raw.message,d.trigger.event,d.trigger.keywords,d.trigger.keyword_mode as "any"|"all"))outcome="keyword_mismatch";
    else if(d.conditions.lead_status!=="any"&&d.conditions.lead_status!==raw.status)outcome="status_mismatch";
    else if(d.conditions.required_tag&&(!normalizeText(d.conditions.required_tag)||normalizeText(d.conditions.required_tag)!==normalizeText(raw.tag)))outcome="tag_mismatch";
    else if(withdrawn.has(e.actor))outcome="opted_out";
    else if(raw.scenario==="no_consent")outcome="consent_missing";
    else if(!allowedAt)outcome="outside_hours";
    else if(past.filter(x=>x.at>e.at-d.limits.window_seconds*1000).length>=d.limits.per_actor)outcome="actor_limit";
    else if(last&&e.at-last.at<d.limits.cooldown_seconds*1000)outcome="cooldown";
    else if(starts.filter(x=>x.at>e.at-3600000).length>=d.limits.per_hour)outcome="hourly_limit";
    else if(starts.filter(x=>day(x.at)===day(e.at)).length>=d.limits.per_day)outcome="daily_limit";
   }
   rows.push(row(e,outcome));
   if(outcome!=="admitted"){counts.excluded++;if(outcome==="duplicate_event")counts.duplicates++;continue;}
   counts.admitted++;starts.push({actor:e.actor,at:e.at});
   push({kind:"step",at:e.at+d.pipeline[0].delay_seconds*1000,actor:e.actor,event:e.event,step:0});
   continue;
  }
  const step=e.step!;
  const outcome=e.at>end?"pending_clock":withdrawn.has(e.actor)?"opted_out":!allowedAt?"outside_hours":"review_required";
  const remaining=outcome==="review_required"?1:d.pipeline.length-step;
  if(outcome==="review_required"){
   counts.review++;rows.push(row(e,outcome));
   if(step+1<d.pipeline.length)push({kind:"step",actor:e.actor,event:e.event,at:e.at+d.pipeline[step+1].delay_seconds*1000,step:step+1});
  }else{
   if(outcome==="pending_clock")counts.pending+=remaining;else counts.blocked+=remaining;
   let at=e.at;
   for(let i=step;i<d.pipeline.length;i++){
    if(i>step)at+=d.pipeline[i].delay_seconds*1000;
    rows.push(row({...e,step:i,at},i===step?outcome:outcome==="pending_clock"?"pending_clock":"prior_step_blocked"));
   }
  }
 }
 // Render in chronological order, stable for simultaneous events. Rows beyond
 // the horizon are explicitly projected, never presented as executed actions.
 rows.sort((a,b)=>Date.parse(a.at)-Date.parse(b.at));
 return {mode:"synthetic_sequence_lab",execution_enabled:false,id:raw.id,version:raw.version,scenario:raw.scenario,start_at:iso(start),end_at:iso(end),timezone:zone,occurrence_count:occurrenceCount,truncated,counts,rows};
}
const summary=(r:any)=>{const d=parseAutomationDraft(obj(r.definition));return {id:r.id,version:Number(r.version),title:d.title,trigger_kind:d.trigger.kind,step_count:d.pipeline.length,archived:d.archived,saved_at:r.saved_at};};
const detail=(r:any)=>({...summary(r),definition:parseAutomationDraft(obj(r.definition)),execution_enabled:false});
const receipt=(r:any,op:string)=>({operation_id:op,id:r.draft_id,version:Number(r.version)});
export class NativeAutomationDrafts{
 constructor(private pool=getPool){}
 private async tx<T>(s:AutomationScope,fn:(db:Db,ctx:{available:boolean;enabled:boolean})=>Promise<T>,write=false){
  if(!uid(s.userId)||!uid(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();
  try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);if(b.length!==1)fail("brand_scope_required",403);
   const [tables]=await db.query<any[]>("SELECT to_regclass('native_automation_draft_revisions') AS revisions,to_regclass('native_automation_draft_receipts') AS receipts,to_regclass('native_automation_draft_pilot_brands') AS pilot");
   const t=tables[0],available=!!t.revisions&&!!t.receipts&&!!t.pilot;
   let enabled=false;
   if(available&&process.env.NATIVE_AUTOMATION_DRAFTS_ENABLED==="true"){
    const [p]=await db.query<any[]>("SELECT enabled FROM native_automation_draft_pilot_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),[s.userId,s.brandId]);enabled=p.length===1&&p[0].enabled===true;
   }
   if(write&&!enabled)fail("pilot_disabled",403);
   const result=await fn(db,{available,enabled});await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async list(s:AutomationScope,raw:any){
  fields(raw,["offset"]);const offset=int(raw.offset,0,200);
  return this.tx(s,async(db,ctx)=>{
   const [rows]=ctx.available?await db.query<any[]>(`SELECT id,version,definition,saved_at FROM
    (SELECT DISTINCT ON (id) id,version,definition,saved_at FROM native_automation_draft_revisions WHERE user_id=? AND brand_id=? ORDER BY id,version DESC) latest
    ORDER BY saved_at DESC,id LIMIT 31 OFFSET ?`,[s.userId,s.brandId,offset]):[[]];
   return {available:ctx.available,mutation_enabled:ctx.enabled,execution_enabled:false,drafts:rows.slice(0,30).map(summary),more:rows.length>30};
  });
 }
 async detail(s:AutomationScope,raw:any){
  fields(raw,["id","version"]);if(!uuid(raw.id))fail("invalid_draft_id");const version=raw.version===null?null:int(raw.version,1,100);
  return this.tx(s,async(db,ctx)=>{
   if(!ctx.available)fail("drafts_unavailable",503);
   const [rows]=await db.query<any[]>(`SELECT id,version,definition,saved_at FROM native_automation_draft_revisions WHERE user_id=? AND brand_id=? AND id=? ORDER BY version DESC LIMIT 100`,[s.userId,s.brandId,raw.id]);
   const r=version===null?rows[0]:rows.find(x=>Number(x.version)===version);if(!r)fail("draft_not_found",404);
   return {draft:detail(r),latest_version:Number(rows[0].version),revisions:rows.map(summary),execution_enabled:false};
  });
 }
 async save(s:AutomationScope,raw:any){
  fields(raw,["id","operation_id","version","definition","confirm"]);
  if(!uuid(raw.id)||!uuid(raw.operation_id)||raw.confirm!==true)fail("confirmation_required");
  const version=int(raw.version,0,99),definition=parseAutomationDraft(raw.definition);
  const fingerprint=createHash("sha256").update(JSON.stringify({id:raw.id,version,definition})).digest("hex");
  return this.tx(s,async(db)=>{
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native_automation_drafts"]);
   const [old]=await db.query<any[]>("SELECT draft_id,version,fingerprint FROM native_automation_draft_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,raw.operation_id]);
   if(old.length){
    if(old[0].fingerprint!==fingerprint)fail("idempotency_conflict",409);
    return {receipt:receipt(old[0],raw.operation_id),execution_enabled:false};
   }
   const [head]=await db.query<any[]>("SELECT version FROM native_automation_draft_revisions WHERE user_id=? AND brand_id=? AND id=? ORDER BY version DESC LIMIT 1",[s.userId,s.brandId,raw.id]);
   if(Number(head[0]?.version??0)!==version)fail("revision_conflict",409);
   if(version===0){
    if(definition.archived)fail("invalid_draft_archive");
    const [totals]=await db.query<any[]>("SELECT COUNT(DISTINCT id)::int AS n FROM native_automation_draft_revisions WHERE user_id=? AND brand_id=?",[s.userId,s.brandId]);
    if(Number(totals[0].n)>=200)fail("draft_limit",409);
   }
   const next=version+1;
   await db.query("INSERT INTO native_automation_draft_revisions(user_id,brand_id,id,version,definition) VALUES(?,?,?,?,?::jsonb)",[s.userId,s.brandId,raw.id,next,JSON.stringify(definition)]);
   await db.query("INSERT INTO native_automation_draft_receipts(user_id,brand_id,operation_id,draft_id,version,fingerprint) VALUES(?,?,?,?,?,?)",[s.userId,s.brandId,raw.operation_id,raw.id,next,fingerprint]);
   return {receipt:{operation_id:raw.operation_id,id:raw.id,version:next},execution_enabled:false};
  },true);
 }
 async laboratory(s:AutomationScope,raw:any){
  const input=parseLabInput(raw);
  return this.tx(s,async(db,ctx)=>{
   if(!ctx.available||!ctx.enabled)fail("pilot_disabled",403);
   await db.query("SET LOCAL statement_timeout='5s'");
   await db.query("SET LOCAL row_security=off");
   const [rows]=await db.query<any[]>("SELECT definition FROM native_automation_draft_revisions WHERE user_id=? AND brand_id=? AND id=? AND version=?",[s.userId,s.brandId,input.id,input.version]);
   if(rows.length!==1)fail("draft_not_found",404);
   return replayAutomationLab(obj(rows[0].definition),input);
  });
 }
 async simulate(s:AutomationScope,raw:any){
  fields(raw,["definition","synthetic","message","lead_status","tag"]);
  if(raw.synthetic!==true)fail("synthetic_required");
  const d=parseAutomationDraft(raw.definition),message=text(raw.message,400),status=choice(raw.lead_status,statuses.filter(x=>x!=="any")),tag=text(raw.tag,60);
  return this.tx(s,async(_db,ctx)=>{
   if(!ctx.available)fail("drafts_unavailable",503);
   const at=new Date(),hourMatch=draftHourAllowed(at,d.limits.hours);
   const keywordMatch=d.trigger.kind==="event"&&draftKeywordAllowed(message,d.trigger.event,d.trigger.keywords,d.trigger.keyword_mode);
   const evaluate=(consent:boolean,optOut:boolean,saturated:boolean)=>{
    if(d.archived)return "archived";
    if(d.trigger.kind==="schedule")return "schedule_not_evaluated";
    if(!keywordMatch)return "keyword_mismatch";
    if(d.conditions.lead_status!=="any"&&d.conditions.lead_status!==status)return "status_mismatch";
    if(d.conditions.required_tag&&normalizeText(d.conditions.required_tag)!==normalizeText(tag))return "tag_mismatch";
    if(optOut)return "opted_out";
    if(!consent)return "consent_missing";
    if(!hourMatch)return "outside_hours";
    if(saturated)return "daily_limit";
    return "review_required";
   };
   return {mode:"synthetic_draft_review",execution_enabled:false,scenario_at:at.toISOString(),results:[
    {key:"first_contact",outcome:evaluate(true,false,false)},
    {key:"missing_consent",outcome:evaluate(false,false,false)},
    {key:"withdrawn",outcome:evaluate(true,true,false)},
    {key:"saturation",outcome:evaluate(true,false,true)}
   ]};
  });
 }
 async receipt(s:AutomationScope,raw:any){
  fields(raw,["operation_id"]);if(!uuid(raw.operation_id))fail("invalid_draft_id");
  return this.tx(s,async(db,ctx)=>{
   if(!ctx.available)fail("drafts_unavailable",503);
   const [rs]=await db.query<any[]>("SELECT draft_id,version FROM native_automation_draft_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,raw.operation_id]);
   return {receipt:rs.length?receipt(rs[0],raw.operation_id):null,execution_enabled:false};
  });
 }
}
