import {createHash} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
import {FlowNode,FlowConnection,normalizeHandle,validateFlowGraph,graphHasCycle,resolveNextConnections} from "./flowTypes";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type FlowPlanningScope={userId:string;brandId:string};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const uuid=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const fields=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");};
const txt=(v:any,max:number,min=0)=>{if(typeof v!=="string"||v.length>max||v.trim().length<min||/[\x00-\x08\x0b-\x1f\x7f]/.test(v))fail("invalid_text");return v.trim();};
const clip=(v:any,max:number)=>typeof v==="string"?v.slice(0,max):"";
const obj=(v:any):any=>{if(typeof v==="string"){try{return JSON.parse(v);}catch{return {};}}return v||{};};
const integer=(v:any,max:number,min=0)=>{if(!Number.isSafeInteger(v)||v<min||v>max)fail("invalid_number");return v as number;};
const numeric=(v:any,max:number)=>{if(typeof v!=="number"||!Number.isFinite(v)||v<0||v>max)fail("invalid_number");return v as number;};
const types={
 trigger:["message_received","new_lead","lead_status_change","order_created"],
 action:["send_message","product_offer","ai_message","send_image","change_status","add_tag","update_score","send_notification","webhook","handoff_agent"],
 condition:["score_check","tag_check","status_check","value_check","city_check","payment_check"],
 delay:["wait_minutes"],wait:["wait_reply"],collect:["collect_confirm","collect_text","collect_name","collect_email","collect_phone"],
 end:["completed","cancelled","handoff"]
} as const;
const isType=(t:any,sub:any)=>typeof t==="string"&&Object.prototype.hasOwnProperty.call(types,t)&&(types as Record<string,readonly string[]>)[t].includes(sub);
export const flowHandles=(n:FlowNode)=>n.type==="end"||n.subtype==="handoff_agent"?[]:n.type==="condition"||n.subtype==="collect_confirm"?["yes","no"]:["main"];
type Graph={nodes:FlowNode[];connections:FlowConnection[]};
function nodeData(type:string,sub:string,d:any){
 if(type==="condition"){
  if(sub==="score_check"){fields(d,["threshold"]);return {threshold:integer(d.threshold,100000)};}
  if(sub==="value_check"){fields(d,["value"]);return {value:numeric(d.value,100000000)};}
  const key=sub==="tag_check"?"tag":sub==="status_check"?"status":sub==="city_check"?"city":"method";fields(d,[key]);return {[key]:txt(d[key],80,1)};
 }
 if(type==="delay"){fields(d,["minutes"]);return {minutes:integer(d.minutes,43200,1)};}
 if(type==="end"||type==="trigger"){fields(d,[]);return {};}
 fields(d,["note"]);return {note:txt(d.note??"",800)};
}
function graph(raw:any):Graph{
 fields(raw,["nodes","connections"]);
 if(!Array.isArray(raw.nodes)||!Array.isArray(raw.connections)||raw.nodes.length<1||raw.nodes.length>40||raw.connections.length>80)fail("invalid_graph");
 const seen=new Set<string>();
 const nodes:FlowNode[]=raw.nodes.map((n:any)=>{
  fields(n,["id","type","subtype","label","data"]);if(!uuid(n.id)||seen.has(n.id)||!isType(n.type,n.subtype))fail("invalid_node");
  seen.add(n.id);return {id:n.id,type:n.type,subtype:n.subtype,label:txt(n.label,100,1),data:nodeData(n.type,n.subtype,n.data)};
 });
 if(nodes.filter(n=>n.type==="trigger").length!==1)fail("one_trigger_required");
 const edges=new Set<string>(),slots=new Set<string>();
 const connections:FlowConnection[]=raw.connections.map((c:any)=>{
  fields(c,["id","from","fromHandle","to"]);const n=nodes.find(n=>n.id===c.from),target=nodes.find(n=>n.id===c.to);
  if(!uuid(c.id)||edges.has(c.id)||!n||!target||target.type==="trigger"||n.id===target.id||!flowHandles(n).includes(c.fromHandle)||slots.has(c.from+":"+c.fromHandle))fail("invalid_connection");
  edges.add(c.id);slots.add(c.from+":"+c.fromHandle);return {id:c.id,from:c.from,fromHandle:c.fromHandle,to:c.to};
 });
 if(graphHasCycle(nodes,connections))fail("graph_cycle",409);
 return {nodes,connections};
}
function diagnostics(g:Graph){
 const c=validateFlowGraph(g.nodes,g.connections),errors=[...c.errors];
 const start=g.nodes.find(n=>n.type==="trigger")!;
 const reached=new Set<string>(),walk=(n:string)=>{if(reached.has(n))return;reached.add(n);for(const c of g.connections.filter(c=>c.from===n))walk(c.to);};
 walk(start.id);
 for(const n of g.nodes){
  if(!reached.has(n.id))errors.push("Bloco desconectado: "+n.label);
  for(const h of flowHandles(n))if(!g.connections.some(c=>c.from===n.id&&c.fromHandle===h))errors.push("Falta saída "+h+" em "+n.label);
 }
 return {valid:errors.length===0,errors:errors.slice(0,100)};
}
function scenario(raw:any){
 fields(raw,["score","order_value","tags","status","city","payment_method","resume_waits","confirmation"]);
 if(!Array.isArray(raw.tags)||raw.tags.length>20||typeof raw.resume_waits!=="boolean"||!["yes","no"].includes(raw.confirmation))fail("invalid_scenario");
 return {score:integer(raw.score,100000),order_value:numeric(raw.order_value,100000000),tags:raw.tags.map((x:any)=>txt(x,80,1).toLowerCase()),status:txt(raw.status,80).toLowerCase(),city:txt(raw.city,80).toLowerCase(),payment_method:txt(raw.payment_method,80),resume_waits:raw.resume_waits,confirmation:raw.confirmation};
}
function simulate(g:Graph,raw:any){
 const s=scenario(raw),check=diagnostics(g);
 if(!check.valid)return {valid:false,errors:check.errors,trace:[],outcome:"invalid_graph",execution_enabled:false,actions_executed:0};
 let n=g.nodes.find(n=>n.type==="trigger")!,outcome="incomplete";const trace:any[]=[];
 for(let i=0;i<g.nodes.length;i++){
  let handle:string|null="main",effect="route";
  if(n.type==="condition"){
   const d=n.data;let yes=false;
   switch(n.subtype){
    case "score_check":yes=s.score>=d.threshold;break;
    case "value_check":yes=s.order_value>=d.value;break;
    case "tag_check":yes=!!d.tag&&s.tags.some((x:string)=>x.includes(d.tag.toLowerCase()));break;
    case "status_check":yes=!!s.status&&s.status===d.status.toLowerCase();break;
    case "city_check":yes=!!s.city&&s.city===d.city.toLowerCase();break;
    case "payment_check":yes=s.payment_method===d.method;break;
   }
   handle=yes?"yes":"no";effect="static_condition";
  }else if(n.type==="wait"||n.type==="collect"){
   if(!s.resume_waits){handle=null;effect="would_wait";outcome="waiting_user";}
   else{handle=n.subtype==="collect_confirm"?s.confirmation:"main";effect="synthetic_resume";}
  }else if(n.type==="action"){
   effect="action_not_executed";
   if(n.subtype==="handoff_agent"){handle=null;effect="would_handoff";outcome="waiting_human";}
  }else if(n.type==="delay"){effect="delay_not_elapsed";}
  else if(n.type==="end"){handle=null;effect="end";outcome="ended";}
  trace.push({node_id:n.id,label:n.label,type:n.type,subtype:n.subtype,handle,effect});
  if(handle===null)break;
  const next=resolveNextConnections(g.connections,n.id,handle);
  if(next.length!==1){outcome="incomplete";break;}
  n=g.nodes.find(x=>x.id===next[0].to)!;
 }
 return {valid:true,errors:[],trace,outcome,execution_enabled:false,actions_executed:0};
}
const summaryCols="id,name,status,description,published_version,updated_at,CASE WHEN jsonb_typeof(nodes_json)='array' THEN jsonb_array_length(nodes_json) ELSE NULL END AS node_count";
function summary(r:any){return {id:r.id,title:clip(r.name,255),description:clip(r.description,600),status:["draft","active","paused"].includes(r.status)?r.status:"unknown",published_version:Number(r.published_version??0),node_count:r.node_count==null?null:Number(r.node_count),updated_at:r.updated_at};}
function historicGraph(r:any){
 const nodes=obj(r.nodes_json),edges=obj(r.connections_json);
 const ns=Array.isArray(nodes)?nodes.slice(0,80):[],es=Array.isArray(edges)?edges.slice(0,160):[];
 const safeNodes=ns.filter(n=>n&&id(n.id)).map(n=>({id:n.id,type:clip(n.type,40),subtype:clip(n.subtype,80),label:clip(n.label,100),configuration_hidden:true}));
 const safeEdges=es.filter(c=>c&&id(c.id)&&safeNodes.some(n=>n.id===c.from)&&safeNodes.some(n=>n.id===c.to)).map(c=>({id:c.id,from:c.from,fromHandle:clip(normalizeHandle(c.fromHandle),64),to:c.to}));
 return {nodes:safeNodes,connections:safeEdges,omitted_nodes:Array.isArray(nodes)?nodes.length-safeNodes.length:null,omitted_connections:Array.isArray(edges)?edges.length-safeEdges.length:null};
}
function plan(r:any){return {id:r.id,title:r.title,description:r.description,version:Number(r.version),archived:r.archived===true,graph:{nodes:obj(r.nodes),connections:obj(r.edges)},updated_at:r.updated_at,execution_enabled:false};}
export class NativeFlowPlanning{
 constructor(private pool=getPool){}
 private async tx<T>(s:FlowPlanningScope,fn:(db:Db,ctx:any)=>Promise<T>,write=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);if(b.length!==1)fail("brand_scope_required",403);
   const [rows]=await db.query<any[]>("SELECT to_regclass('flow_automations') AS history,to_regclass('flow_automation_executions') AS executions,to_regclass('native_flow_plans') AS plans,to_regclass('native_flow_plan_receipts') AS receipts,to_regclass('native_flow_plan_pilot_brands') AS pilot");
   const t=rows[0];let enabled=false;
   if(t.plans&&t.receipts&&t.pilot&&process.env.NATIVE_FLOW_PLANNING_ENABLED==="true"){
    const [p]=await db.query<any[]>("SELECT enabled FROM native_flow_plan_pilot_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),[s.userId,s.brandId]);enabled=p.length===1&&p[0].enabled===true;
   }
   if(write&&!enabled)fail("pilot_disabled",403);
   const out=await fn(db,{...t,enabled});await db.query("COMMIT");return out;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async list(s:FlowPlanningScope,raw:any){
  fields(raw,["history_offset","plan_offset"]);const h=integer(raw.history_offset??0,10000),p=integer(raw.plan_offset??0,10000);
  return this.tx(s,async(db,t)=>{
   const [history]=t.history?await db.query<any[]>(`SELECT ${summaryCols} FROM flow_automations WHERE user_id=? AND brand_id=? ORDER BY updated_at DESC,id LIMIT 51 OFFSET ?`,[s.userId,s.brandId,h]):[[]];
   const [plans]=t.plans?await db.query<any[]>("SELECT id,title,version,archived,jsonb_array_length(nodes) AS node_count,updated_at FROM native_flow_plans WHERE user_id=? AND brand_id=? ORDER BY archived ASC,updated_at DESC,id LIMIT 51 OFFSET ?",[s.userId,s.brandId,p]):[[]];
   return {history_available:!!t.history,plans_available:!!t.plans,mutation_enabled:t.enabled,execution_enabled:false,history:history.slice(0,50).map(summary),plans:plans.slice(0,50),history_more:history.length>50,plans_more:plans.length>50};
  });
 }
 async detail(s:FlowPlanningScope,raw:any){
  fields(raw,["id"]);if(!id(raw.id))fail("invalid_id");
  return this.tx(s,async(db,t)=>{
   if(!t.history)fail("history_unavailable",503);
   const [rows]=await db.query<any[]>(`SELECT ${summaryCols},nodes_json,connections_json FROM flow_automations WHERE id=? AND user_id=? AND brand_id=?`,[raw.id,s.userId,s.brandId]);if(rows.length!==1)fail("flow_not_found",404);
   const [runs]=t.executions?await db.query<any[]>(`SELECT e.id,e.status,e.trigger_subtype,e.published_version,e.started_at,e.finished_at
    FROM flow_automation_executions e WHERE e.flow_id=? AND e.user_id=? AND e.brand_id=? ORDER BY e.started_at DESC,e.id LIMIT 51`,[raw.id,s.userId,s.brandId]):[[]];
   return {flow:{...summary(rows[0]),...historicGraph(rows[0])},runs_available:!!t.executions,runs:runs.slice(0,50).map(r=>({id:r.id,status:clip(r.status,40),trigger_subtype:clip(r.trigger_subtype,80),published_version:r.published_version,started_at:r.started_at,finished_at:r.finished_at})),runs_more:runs.length>50};
  });
 }
 async plan(s:FlowPlanningScope,raw:any){
  fields(raw,["id"]);if(!uuid(raw.id))fail("invalid_id");
  return this.tx(s,async(db,t)=>{
   if(!t.plans)fail("plans_unavailable",503);const [rows]=await db.query<any[]>("SELECT id,title,description,version,archived,nodes,edges,updated_at FROM native_flow_plans WHERE id=? AND user_id=? AND brand_id=?",[raw.id,s.userId,s.brandId]);if(rows.length!==1)fail("plan_not_found",404);return {plan:plan(rows[0])};
  });
 }
 async validate(s:FlowPlanningScope,raw:any){
  fields(raw,["graph"]);const g=graph(raw.graph);
  return this.tx(s,async()=>({...diagnostics(g),execution_enabled:false}));
 }
 async simulate(s:FlowPlanningScope,raw:any){
  fields(raw,["graph","scenario","synthetic"]);if(raw.synthetic!==true)fail("synthetic_required");const g=graph(raw.graph);
  return this.tx(s,async()=>simulate(g,raw.scenario));
 }
 async save(s:FlowPlanningScope,raw:any){
  fields(raw,["id","operation_id","version","title","description","archived","graph","confirm"]);
  if(!uuid(raw.id)||!uuid(raw.operation_id)||raw.confirm!==true||typeof raw.archived!=="boolean")fail("confirmation_required");
  const g=graph(raw.graph),input={id:raw.id,version:integer(raw.version,1000000),title:txt(raw.title,120,1),description:txt(raw.description,800),archived:raw.archived,graph:g};
  const fingerprint=createHash("sha256").update(JSON.stringify(input)).digest("hex");
  return this.tx(s,async(db)=>{
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native_flow_planning"]);
   const [old]=await db.query<any[]>("SELECT fingerprint,plan_id,version FROM native_flow_plan_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,raw.operation_id]);
   if(old.length){if(old[0].fingerprint!==fingerprint)fail("idempotency_conflict",409);return {receipt:{operation_id:raw.operation_id,id:old[0].plan_id,version:Number(old[0].version)}};}
   const [cur]=await db.query<any[]>("SELECT version FROM native_flow_plans WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[s.userId,s.brandId,input.id]);
   if(input.version===0&&cur.length||input.version!==0&&Number(cur[0]?.version)!==input.version)fail("revision_conflict",409);
   if(input.version===0){
    if(input.archived)fail("invalid_input");const [c]=await db.query<any[]>("SELECT COUNT(*)::int AS count FROM native_flow_plans WHERE user_id=? AND brand_id=?",[s.userId,s.brandId]);if(Number(c[0]?.count)>=100)fail("plan_limit",409);
    await db.query("INSERT INTO native_flow_plans(user_id,brand_id,id,title,description,nodes,edges) VALUES(?,?,?,?,?,?::jsonb,?::jsonb)",[s.userId,s.brandId,input.id,input.title,input.description,JSON.stringify(g.nodes),JSON.stringify(g.connections)]);
   }else await db.query("UPDATE native_flow_plans SET title=?,description=?,nodes=?::jsonb,edges=?::jsonb,archived=?,version=version+1,updated_at=NOW() WHERE user_id=? AND brand_id=? AND id=? AND version=?",[input.title,input.description,JSON.stringify(g.nodes),JSON.stringify(g.connections),input.archived,s.userId,s.brandId,input.id,input.version]);
   const version=input.version+1;await db.query("INSERT INTO native_flow_plan_receipts(user_id,brand_id,operation_id,fingerprint,plan_id,version) VALUES(?,?,?,?,?,?)",[s.userId,s.brandId,raw.operation_id,fingerprint,input.id,version]);return {receipt:{operation_id:raw.operation_id,id:input.id,version}};
  },true);
 }
 async receipt(s:FlowPlanningScope,raw:any){
  fields(raw,["operation_id"]);if(!uuid(raw.operation_id))fail("invalid_input");
  return this.tx(s,async(db,t)=>{if(!t.receipts)fail("plans_unavailable",503);const [r]=await db.query<any[]>("SELECT plan_id,version FROM native_flow_plan_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[s.userId,s.brandId,raw.operation_id]);return {receipt:r.length?{operation_id:raw.operation_id,id:r[0].plan_id,version:Number(r[0].version)}:null};});
 }
}
