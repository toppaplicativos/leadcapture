import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
import {evaluateLimits,keywordMatches,primarySurface,selectWinnersBySurface,sortDefinitionsForMatch,MatchableDefinition} from "./automationMatchLogic";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type AutomationScope={userId:string;brandId:string};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,80}$/.test(v);
const fields=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");};
const clip=(v:any,max:number)=>typeof v==="string"?v.replace(/[\x00-\x08\x0b-\x1f\x7f]/g," ").slice(0,max):"";
const obj=(v:any):any=>{if(typeof v==="string"){try{return JSON.parse(v);}catch{return {};}}return v||{};};
const count=(v:any)=>v!==null&&v!==undefined&&Number.isSafeInteger(Number(v))&&Number(v)>=0?Number(v):null;
const metricKeys=["runs","sucessos","falhas"];
const kinds=["enviar_dm_wa","enviar_dm_ig","comentar_ig","publicar_conteudo","enviar_email","notificar_equipe","iniciar_fluxo"];
const defsCols="id,nome,descricao,ativa,status,trigger_json,pipeline_json,limites_json,metrics_json,next_run_at,created_at,updated_at,priority";
const boundedInt=(v:any,max:number)=>{if(!Number.isSafeInteger(v)||v<0||v>max)fail("invalid_input");return v as number;};
const allowedPlatform=["instagram","whatsapp","email","leads"];
const runStatus=["running","success","error","skipped"];
const runView=(r:any)=>({id:r.id,status:runStatus.includes(r.status)?r.status:"unknown",triggered_by:["cron","manual","event"].includes(r.triggered_by)?r.triggered_by:"unknown",started_at:r.started_at,completed_at:r.completed_at,duration_ms:count(r.duration_ms)});
function triggerView(raw:any){
 const t=obj(raw);
 if(t.tipo==="evento")return {kind:"event",platform:allowedPlatform.includes(t.plataforma)?t.plataforma:"unknown",event:clip(t.evento,80),keywords:Array.isArray(t.palavrasChave)?t.palavrasChave.slice(0,50).map((x:any)=>clip(x,120)):[]};
 if(t.tipo==="agendamento")return {kind:"schedule",frequency:clip(t.frequencia,40),cron:clip(t.cron,80),timezone:clip(t.timezone,80),single_at:clip(t.dataHoraUnica,80),interval_minutes:count(t.intervaloMinutos)};
 return {kind:"unknown"};
}
function definition(r:any,detail=false){
 const metrics=obj(r.metrics_json),limits=obj(r.limites_json),pipeline=obj(r.pipeline_json);
 const p=Array.isArray(pipeline)?pipeline.slice(0,50):[];
 const base={id:r.id,title:clip(r.nome,200),description:clip(r.descricao,600),active:r.ativa===true,status:["rascunho","live","pausado","erro"].includes(r.status)?r.status:"unknown",
  trigger:triggerView(r.trigger_json),step_count:Array.isArray(pipeline)?pipeline.length:null,
  metrics:Object.fromEntries(metricKeys.map(k=>[k,count(metrics[k])])),next_run_at:r.next_run_at,last_run_at:clip(metrics.ultimaExecucao,80)||null,updated_at:r.updated_at};
 if(!detail)return base;
 return {...base,steps:p.map((x:any)=>({order:count(x?.ordem),type:kinds.includes(x?.tipo)?x.tipo:"unknown",configuration_hidden:true})),
  omitted_steps:Array.isArray(pipeline)?Math.max(pipeline.length-p.length,0):null,
  limits:{per_actor:count(limits.maxPorUsuario),cooldown_seconds:count(limits.cooldownSegundos),per_hour:count(limits.maxPorHora),per_day:count(limits.maxPorDia),window_seconds:count(limits.janelaMaxUsuarioSegundos),
   hours:limits.janelaFuncionamento?.ativo===true?{start:count(limits.janelaFuncionamento.inicioHora),end:count(limits.janelaFuncionamento.fimHora),timezone:clip(limits.janelaFuncionamento.timezone,80)}:null}};
}
function catalog(r:any){return {slug:r.slug,title:clip(r.name,140),description:clip(r.description,600),category:clip(r.category,40),frequency:clip(r.frequency||r.default_frequency,40),
 cron:clip(r.cron_expression||r.default_cron,80),state:r.state_id?{id:r.state_id,status:["active","paused","error","disabled"].includes(r.status)?r.status:"unknown",next_run_at:r.next_run_at,last_run_at:r.last_run_at,
 metrics:{runs:count(r.run_count),sucessos:count(r.success_count),falhas:count(r.error_count)}}:null};}
function matchDef(r:any):MatchableDefinition{
 const t=obj(r.trigger_json),p=obj(r.pipeline_json),lim=obj(r.limites_json);
 if(!Array.isArray(p)||p.length>50||!p.every((x:any)=>x&&typeof x.tipo==="string")||!Array.isArray(t.palavrasChave??[])||(t.palavrasChave??[]).length>50||(t.palavrasChave??[]).some((x:any)=>typeof x!=="string"||!x.trim()||x.length>120))fail("simulation_configuration_unconfirmed",409);
 // Require valid non-negative limits rather than silently normalizing corrupt records.
 for(const key of ["maxPorUsuario","cooldownSegundos","maxPorHora","maxPorDia","janelaMaxUsuarioSegundos"])if(lim[key]!=null&&(typeof lim[key]!=="number"||!Number.isSafeInteger(lim[key])||lim[key]<0))fail("simulation_configuration_unconfirmed",409);
 if(lim.janelaFuncionamento?.ativo===true&&(!Number.isInteger(lim.janelaFuncionamento.inicioHora)||!Number.isInteger(lim.janelaFuncionamento.fimHora)||lim.janelaFuncionamento.inicioHora<0||lim.janelaFuncionamento.inicioHora>23||lim.janelaFuncionamento.fimHora<0||lim.janelaFuncionamento.fimHora>24))fail("simulation_configuration_unconfirmed",409);
 return {id:r.id,ativa:r.ativa===true,priority:Number(r.priority??100),created_at:new Date(r.created_at).toISOString(),trigger:{tipo:t.tipo,plataforma:t.plataforma,evento:t.evento,palavrasChave:t.palavrasChave??[]},
 pipeline:p.map((x:any)=>({ordem:x.ordem,tipo:x.tipo})),limites:lim};
}
export class NativeAutomationConsole{
 constructor(private pool=getPool,private now=()=>new Date()){}
 private async read<T>(s:AutomationScope,fn:(db:Db,t:any)=>Promise<T>){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();
  try{
   await db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'",[s.brandId,s.userId]);if(b.length!==1)fail("brand_scope_required",403);
   const [tables]=await db.query<any[]>("SELECT to_regclass('automation_definitions') AS defs,to_regclass('automation_definition_runs') AS def_runs,to_regclass('automation_catalog') AS catalog,to_regclass('brand_automations') AS brand_auto,to_regclass('brand_automation_runs') AS catalog_runs");
   const out=await fn(db,tables[0]);await db.query("COMMIT");return out;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async list(s:AutomationScope,raw:any){
  fields(raw,["offset"]);const offset=boundedInt(raw.offset??0,10000);
  return this.read(s,async(db,t)=>{
   const [d]=t.defs?await db.query<any[]>(`SELECT ${defsCols} FROM automation_definitions WHERE user_id=? AND brand_id=? ORDER BY updated_at DESC,id LIMIT 51 OFFSET ?`,[s.userId,s.brandId,offset]):[[]];
   // The global catalog only exposes template metadata. A configured state must
   // match both owner and brand; unmatched rows are not called "disabled".
   const [c]=t.catalog&&t.brand_auto?await db.query<any[]>(`SELECT c.slug,c.name,c.description,c.category,c.default_frequency,c.default_cron,
    a.id AS state_id,a.status,a.frequency,a.cron_expression,a.next_run_at,a.last_run_at,a.run_count,a.success_count,a.error_count
    FROM automation_catalog c LEFT JOIN brand_automations a ON a.catalog_slug=c.slug AND a.user_id=? AND a.brand_id=?
    WHERE c.is_active=TRUE ORDER BY c.sort_order,c.slug LIMIT 101`,[s.userId,s.brandId]):[[]];
   if(c.length>100)fail("catalog_limit",503);
   return {definitions_available:!!t.defs,catalog_available:!!t.catalog&&!!t.brand_auto,definitions:d.slice(0,50).map(r=>definition(r)),definitions_more:d.length>50,catalog:c.map(catalog),execution_enabled:false};
  });
 }
 async detail(s:AutomationScope,raw:any){
  fields(raw,["source","id"]);if(!["definition","catalog"].includes(raw.source)||!id(raw.id))fail("invalid_input");
  return this.read(s,async(db,t)=>{
   if(raw.source==="definition"){
    if(!t.defs)fail("definitions_unavailable",503);
    const [d]=await db.query<any[]>(`SELECT ${defsCols} FROM automation_definitions WHERE id=? AND user_id=? AND brand_id=?`,[raw.id,s.userId,s.brandId]);if(d.length!==1)fail("automation_not_found",404);
    const [runs]=t.def_runs?await db.query<any[]>(`SELECT r.id,r.status,r.triggered_by,r.started_at,r.completed_at,r.duration_ms
      FROM automation_definition_runs r JOIN automation_definitions d ON d.id=r.automation_id AND d.brand_id=r.brand_id
      WHERE d.id=? AND d.user_id=? AND d.brand_id=? ORDER BY r.started_at DESC,r.id LIMIT 51`,[raw.id,s.userId,s.brandId]):[[]];
    return {source:"definition",definition:definition(d[0],true),runs_available:!!t.def_runs,runs:runs.slice(0,50).map(runView),runs_more:runs.length>50};
   }
   if(!t.catalog||!t.brand_auto)fail("catalog_unavailable",503);
   const [c]=await db.query<any[]>(`SELECT c.slug,c.name,c.description,c.category,c.default_frequency,c.default_cron,
    a.id AS state_id,a.status,a.frequency,a.cron_expression,a.next_run_at,a.last_run_at,a.run_count,a.success_count,a.error_count
    FROM automation_catalog c LEFT JOIN brand_automations a ON a.catalog_slug=c.slug AND a.user_id=? AND a.brand_id=?
    WHERE c.is_active=TRUE AND c.slug=?`,[s.userId,s.brandId,raw.id]);
   if(c.length!==1)fail("automation_not_found",404);
   const [runs]=t.catalog_runs&&c[0].state_id?await db.query<any[]>(`SELECT r.id,r.status,r.triggered_by,r.started_at,r.completed_at,r.duration_ms
      FROM brand_automation_runs r JOIN brand_automations a ON a.id=r.brand_automation_id WHERE a.id=? AND a.user_id=? AND a.brand_id=? ORDER BY r.started_at DESC,r.id LIMIT 51`,[c[0].state_id,s.userId,s.brandId]):[[]];
   return {source:"catalog",catalog:catalog(c[0]),runs_available:!!t.catalog_runs&&!!c[0].state_id,runs:runs.slice(0,50).map(runView),runs_more:runs.length>50};
  });
 }
 async simulate(s:AutomationScope,raw:any,comparison=false){
  fields(raw,["event","message","synthetic","stats"]);
  if(raw.synthetic!==true||!id(raw.event)||typeof raw.message!=="string"||!raw.message.trim()||raw.message.length>400)fail("simulation_input_required");
  fields(raw.stats,["count_window","count_hour","count_day","seconds_since_success"]);
  const n=this.now(),stats={successCountInMaxWindow:boundedInt(raw.stats.count_window,10000),successCountLastHour:boundedInt(raw.stats.count_hour,10000),successCountLastDay:boundedInt(raw.stats.count_day,10000),
   lastSuccessAt:raw.stats.seconds_since_success===null?null:new Date(n.getTime()-boundedInt(raw.stats.seconds_since_success,366*86400)*1000)};
  if(stats.successCountLastHour>stats.successCountLastDay)fail("inconsistent_simulation_stats");
  return this.read(s,async(db,t)=>{
   if(!t.defs)fail("definitions_unavailable",503);
   const [rows]=await db.query<any[]>(`SELECT ${defsCols} FROM automation_definitions WHERE user_id=? AND brand_id=? AND trigger_json->>'tipo'='evento'
     AND trigger_json->>'plataforma'='instagram' AND trigger_json->>'evento'=? ORDER BY id LIMIT 101`,[s.userId,s.brandId,raw.event]);
   if(rows.length>100)fail("simulation_limit",409);
   const mods=rows.map(matchDef);
   const candidates=sortDefinitionsForMatch(mods.filter((x,i)=>x.ativa===true&&["live","erro"].includes(rows[i].status)));
   const evaluate=(scenarioStats:typeof stats)=>{
   const winners=selectWinnersBySurface(candidates,raw.message);
   return sortDefinitionsForMatch(mods).map(m=>{
    const r=rows.find(x=>x.id===m.id),eligible=candidates.some(x=>x.id===m.id),matched=keywordMatches(raw.message,m.trigger?.palavrasChave??[]);
    const winner=winners.some(x=>x.id===m.id);
    const limit=winner?evaluateLimits(m,scenarioStats,n):null;
    const outcome=!eligible?"inactive":!matched?"keyword_mismatch":!winner?"surface_conflict":limit&&!limit.allow?limit.reason:"would_pass_definition_gate";
    return {id:m.id,title:clip(r.nome,200),surface:primarySurface(m),keyword_match:matched,selected:winner,outcome};
   });
   };
   const base={platform:"instagram",event:raw.event,host_timezone:Intl.DateTimeFormat().resolvedOptions().timeZone,scenario_at:n.toISOString(),execution_enabled:false,actual_dispatch_unverified:true};
   if(!comparison)return {...base,mode:"synthetic_definition_gate",results:evaluate(stats)};
   // All scenarios use the exact same read-only snapshot, event, message and instant.
   const scenarios=[
    {key:"custom",stats},
    {key:"first_contact",stats:{successCountInMaxWindow:0,successCountLastHour:0,successCountLastDay:0,lastSuccessAt:null}},
    {key:"repeat_recent",stats:{successCountInMaxWindow:1,successCountLastHour:1,successCountLastDay:1,lastSuccessAt:new Date(n.getTime()-60000)}},
    {key:"saturation",stats:{successCountInMaxWindow:10000,successCountLastHour:10000,successCountLastDay:10000,lastSuccessAt:null}},
   ];
   return {...base,mode:"synthetic_definition_matrix",scenarios:scenarios.map(x=>({key:x.key,results:evaluate(x.stats)}))};
  });
 }
}
