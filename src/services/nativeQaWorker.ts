import {createHash,randomUUID} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
import {NativeCampaignSandbox} from "./nativeCampaignSandbox";
import {qaSupervisorAllows,qaSupervisorView,type QaSupervisorFence,quotaConfig,quotaLock} from "./nativeSharedQuota";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
type Scope={userId:string;brandId:string};
const where="user_id=? AND brand_id=?";
const key=(s:Scope)=>[s.userId,s.brandId];
const uid=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const fail=(code:string,status=409):never=>{throw new OrderOperationError(code,status);};
const safeCols="id,run_id,run_revision,plan_version,title,state,claims,coalesce((to_jsonb(native_qa_worker_jobs)->>'evidence_checks')::integer,0) AS evidence_checks,reason,created_at,updated_at";
function fields(v:any,ks:string[]){if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).sort().join(",")!==ks.slice().sort().join(","))fail("invalid_worker_input",400);}
const op=(job:string,kind:string)=>createHash("sha256").update(job+":"+kind).digest("hex").slice(0,32);

// Only QA jobs. No provider I/O, recipient identity, live queue, cron or
// production activation. Each pulse claims a bounded number of durable jobs.
// The campaign service checks worker fence under the same brand lock.
export class NativeQaWorker {
 constructor(private pool=getPool,private queue=new NativeCampaignSandbox(pool)){}
 private async tx<T>(s:Scope,write:boolean,fn:(db:Db)=>Promise<T>){
  if(!/^[A-Za-z0-9_-]{1,80}$/.test(s.userId)||!/^[A-Za-z0-9_-]{1,80}$/.test(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();
  try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   await db.query("SET LOCAL statement_timeout='5s'");await db.query("SET LOCAL row_security=off");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);if(b.length!==1)fail("brand_scope_required",403);
   if(write)await quotaLock(db,s);
   const result=await fn(db);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async options(db:Db,s:Scope){
  const [t]=await db.query<any[]>("SELECT to_regclass('native_qa_worker_pilot') AS pilot,to_regclass('native_qa_worker_jobs') AS jobs");
  const available=!!t[0]?.pilot&&!!t[0]?.jobs;
  const [p]=available?await db.query<any[]>("SELECT enabled FROM native_qa_worker_pilot WHERE "+where,key(s)):[[]];
  const quota=await quotaConfig(db,s);
  return {available,enabled:available&&p[0]?.enabled===true&&quota.enabled&&["NATIVE_QA_WORKER_ENABLED","NATIVE_CAMPAIGN_SANDBOX_ENABLED","NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED","NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED","NATIVE_CAMPAIGN_PLANNING_ENABLED"].every(f=>process.env[f]==="true")};
 }
 private async view(db:Db,s:Scope){
  const cfg=await this.options(db,s);
  if(!cfg.available)return {...cfg,synthetic:true,dispatch_enabled:false,runs:[],jobs:[]};
  const [runs]=await db.query<any[]>("SELECT r.id,r.title,r.plan_version,r.revision FROM native_campaign_sandbox_runs r WHERE r.user_id=? AND r.brand_id=? AND r.integrated=true AND r.state='running' AND EXISTS(SELECT 1 FROM native_campaign_sandbox_tasks t WHERE t.user_id=r.user_id AND t.brand_id=r.brand_id AND t.run_id=r.id AND t.state='queued') AND NOT EXISTS(SELECT 1 FROM native_campaign_sandbox_tasks t WHERE t.user_id=r.user_id AND t.brand_id=r.brand_id AND t.run_id=r.id AND t.state IN ('leased','uncertain','failed')) AND NOT EXISTS(SELECT 1 FROM native_qa_worker_jobs j WHERE j.user_id=r.user_id AND j.brand_id=r.brand_id AND j.run_id=r.id AND j.state IN ('queued','claimed','uncertain')) ORDER BY r.updated_at DESC LIMIT 50",key(s));
  const [jobs]=await db.query<any[]>("SELECT "+safeCols+" FROM native_qa_worker_jobs WHERE "+where+" ORDER BY created_at DESC,id DESC LIMIT 100",key(s));
  return {...cfg,synthetic:true,dispatch_enabled:false,runs,jobs,supervision:await qaSupervisorView(db,s,cfg.enabled)};
 }
 async report(s:Scope,raw:any){fields(raw,[]);return this.tx(s,false,db=>this.view(db,s));}
 async enqueue(s:Scope,raw:any){
  fields(raw,["operation_id","run_id","revision","confirm"]);
  if(!uid(raw.operation_id)||!uid(raw.run_id)||!Number.isSafeInteger(raw.revision)||raw.revision<1||raw.confirm!==true)fail("invalid_worker_input",400);
  return this.tx(s,true,async db=>{
   const cfg=await this.options(db,s);if(!cfg.enabled)fail("qa_worker_disabled",403);
   const [old]=await db.query<any[]>("SELECT run_id,run_revision FROM native_qa_worker_jobs WHERE "+where+" AND id=?",[...key(s),raw.operation_id]);
   if(old.length){if(old[0].run_id!==raw.run_id||Number(old[0].run_revision)!==raw.revision)fail("idempotency_conflict");return this.view(db,s);}
   const [r]=await db.query<any[]>("SELECT plan_version,revision,state,integrated,title FROM native_campaign_sandbox_runs WHERE "+where+" AND id=? FOR UPDATE",[...key(s),raw.run_id]);
   if(r.length!==1||r[0].integrated!==true||r[0].state!=="running"||Number(r[0].revision)!==raw.revision)fail("qa_worker_precondition");
   const [t]=await db.query<any[]>("SELECT state FROM native_campaign_sandbox_tasks WHERE "+where+" AND run_id=?",[...key(s),raw.run_id]);
   if(!t.some(x=>x.state==="queued")||t.some(x=>["leased","uncertain","failed"].includes(x.state)))fail("qa_worker_precondition");
   const [collision]=await db.query<any[]>("SELECT operation_id FROM native_campaign_sandbox_commands WHERE "+where+" AND operation_id=? UNION ALL SELECT operation_id FROM native_qa_quota_reservations WHERE "+where+" AND operation_id=?",[...key(s),raw.operation_id,...key(s),raw.operation_id]);if(collision.length)fail("idempotency_conflict");
   const [a]=await db.query<any[]>("SELECT id FROM native_qa_worker_jobs WHERE "+where+" AND run_id=? AND state IN ('queued','claimed','uncertain')",[...key(s),raw.run_id]);if(a.length)fail("qa_worker_already_queued");
   const [n]=await db.query<any[]>("SELECT count(*)::int AS n FROM native_qa_worker_jobs WHERE "+where,key(s));if(Number(n[0].n)>=1000)fail("qa_worker_limit");
   await db.query("INSERT INTO native_qa_worker_jobs(user_id,brand_id,id,run_id,run_revision,plan_version,title,state) VALUES(?,?,?,?,?,?,?,'queued')",[...key(s),raw.operation_id,raw.run_id,raw.revision,Number(r[0].plan_version),String(r[0].title).slice(0,120)]);
   return this.view(db,s);
  });
 }
 private async claim(s:Scope,exclude:string[],fence?:QaSupervisorFence){
  return this.tx(s,true,async db=>{
   if(!(await this.options(db,s)).enabled)fail("qa_worker_disabled",403);
   if(!await qaSupervisorAllows(db,s,fence))fail("qa_supervisor_fence",409);
   await db.query("UPDATE native_qa_worker_jobs SET state='uncertain',reason='claim_limit',lease_token=NULL,lease_until=NULL,updated_at=now() WHERE "+where+" AND claims>=50 AND (state='uncertain' AND reason<>'claim_limit' OR state='claimed' AND lease_until<=clock_timestamp())",key(s));
   const args=[...key(s),...exclude];
   const skip=exclude.length?" AND j.id NOT IN ("+exclude.map(()=>"?").join(",")+")":"";
   // Continuous recovery does not poll unchanged ambiguous evidence. A terminal
   // scoped quota receipt wakes the same job, even after its execution claim cap.
   // The durable command prevents any new process attempt in recovery-only claims.
   const recorded="EXISTS(SELECT 1 FROM native_campaign_sandbox_commands c WHERE c.user_id=j.user_id AND c.brand_id=j.brand_id AND c.run_id=j.run_id AND c.operation_id=j.id AND c.action='process')";
   const terminal="EXISTS(SELECT 1 FROM native_qa_quota_reservations q WHERE q.user_id=j.user_id AND q.brand_id=j.brand_id AND q.operation_id=j.id AND q.source='campaign' AND q.source_id=j.run_id AND q.source_version=j.plan_version AND q.state IN ('consumed','released'))";
   const eligible=fence?
    "((j.claims<50 AND (j.state='queued' OR (j.state='claimed' AND j.lease_until<=clock_timestamp()))) OR (j.state='uncertain' AND "+recorded+" AND "+terminal+" AND j.updated_at<=clock_timestamp()-interval '60 seconds'))":
    "j.claims<50 AND (j.state='queued' OR (j.state='claimed' AND j.lease_until<=clock_timestamp()) OR j.state='uncertain')";
   const [rs]=await db.query<any[]>("SELECT j.id,j.run_id,j.run_revision,j.plan_version,j.state,j.claims,"+recorded+" AS recorded FROM native_qa_worker_jobs j WHERE j.user_id=? AND j.brand_id=? AND ("+eligible+")"+skip+" ORDER BY CASE j.state WHEN 'queued' THEN 0 WHEN 'claimed' THEN 1 ELSE 2 END,j.created_at,j.id LIMIT 1 FOR UPDATE SKIP LOCKED",args);
   const j=rs[0];if(!j)return null;
   const token=randomUUID(),evidenceOnly=!!fence&&j.recorded===true;
   await db.query("UPDATE native_qa_worker_jobs SET state='claimed',reason='claimed',"+(evidenceOnly?"evidence_checks=least(evidence_checks+1,1000000)":"claims=claims+1")+",lease_token=?,lease_until=clock_timestamp()+interval '30 seconds',updated_at=now() WHERE "+where+" AND id=?",[token,...key(s),j.id]);
   return {...j,token};
  });
 }
 private async evidence(s:Scope,j:any){
  return this.tx(s,false,async db=>{
   const [c]=await db.query<any[]>("SELECT affected_seq FROM native_campaign_sandbox_commands WHERE "+where+" AND run_id=? AND operation_id=? AND action='process'",[...key(s),j.run_id,j.id]);
   if(!c.length)return {recorded:false,seq:null,task:null,receipt:null,run:null};
   const [r]=await db.query<any[]>("SELECT revision,state FROM native_campaign_sandbox_runs WHERE "+where+" AND id=?",[...key(s),j.run_id]);
   if(c[0].affected_seq===null)return {recorded:true,seq:null,task:null,receipt:null,run:r[0]};
   const [t]=await db.query<any[]>("SELECT state,attempts FROM native_campaign_sandbox_tasks WHERE "+where+" AND run_id=? AND seq=?",[...key(s),j.run_id,c[0].affected_seq]);
   const [e]=await db.query<any[]>("SELECT outcome FROM native_campaign_sandbox_provider_events WHERE "+where+" AND run_id=? AND seq=? AND attempt=?",[...key(s),j.run_id,c[0].affected_seq,t[0]?.attempts??0]);
   // Bind to the exact worker operation, not just a later attempt of that task.
   const [q]=await db.query<any[]>("SELECT state,seq,attempt,receipt FROM native_qa_quota_reservations WHERE "+where+" AND operation_id=? AND source='campaign' AND source_id=? AND source_version=?",[...key(s),j.id,j.run_id,j.plan_version]);
   const receipt=q[0]?.state==="consumed"&&q[0]?.receipt? "accepted":q[0]?.state==="released"?"released":null;
   return {recorded:true,seq:c[0].affected_seq,task:t[0],receipt,run:r[0],attempt:q[0]?.attempt,provider:e[0]?.outcome};
  });
 }
 private async finish(s:Scope,j:any,state:string,reason:string){
  return this.tx(s,true,async db=>{
   await db.query("UPDATE native_qa_worker_jobs SET state=?,reason=?,lease_token=NULL,lease_until=NULL,updated_at=now() WHERE "+where+" AND id=? AND state='claimed' AND lease_token=?",[state,reason,...key(s),j.id,j.token]);
  });
 }
 private async perform(s:Scope,j:any,fence?:QaSupervisorFence){
  let problem:string|null=null;
  try{
   const evidence=await this.evidence(s,j);
   if(!evidence.recorded&&j.state!=="uncertain"&&j.recorded!==true){
    // Claim crash before command commit: same immutable operation, never new ID.
    await this.queue.command(s,{run_id:j.run_id,operation_id:j.id,revision:j.run_revision,action:"process",scenario:"normal",actor:null},{id:j.id,leaseToken:j.token,supervisor:fence});
   }
  }catch(e){problem=e instanceof OrderOperationError?e.code:"interrupted";}
  let e=await this.evidence(s,j);
  if(e.receipt==="accepted"&&e.task?.attempts===e.attempt&&["leased","uncertain"].includes(e.task.state)){
   // Independent persisted receipt makes reconciliation safe, no new attempt.
   try{await this.queue.command(s,{run_id:j.run_id,operation_id:op(j.id,"reconcile:"+e.run.revision),revision:Number(e.run.revision),action:"reconcile",scenario:null,actor:null});}catch{}
   e=await this.evidence(s,j);
  }
  if(e.receipt==="accepted"&&(e.task?.state==="confirmed"||Number(e.task?.attempts)>Number(e.attempt)))return this.finish(s,j,"completed","receipt_confirmed");
  if(e.receipt==="released")return this.finish(s,j,"blocked",e.provider==="not_accepted"?"nonacceptance":"no_attempt");
  if(e.recorded&&e.seq===null)return this.finish(s,j,"blocked","no_attempt");
  if(e.recorded)return this.finish(s,j,"uncertain","uncertain");
  if(problem==="qa_quota_exhausted")return this.finish(s,j,"blocked","quota_exhausted");
  if(problem&&problem!=="interrupted"&&problem!=="qa_worker_fence")return this.finish(s,j,"blocked","precondition_changed");
  // No durable command: leave claim for expiry. Recovery must use this same id.
 }
 async pulse(s:Scope,raw:any){
  fields(raw,["limit","confirm"]);if(!Number.isInteger(raw.limit)||raw.limit<1||raw.limit>3||raw.confirm!==true)fail("invalid_worker_input",400);
  await this.batch(s,raw.limit);
  return this.report(s,{});
 }
 // Not an HTTP entry point. Only the supervisor can supply the fenced capability.
 async supervisedPulse(s:Scope,fence:QaSupervisorFence){
  await this.batch(s,1,fence);
 }
 private async batch(s:Scope,limit:number,fence?:QaSupervisorFence){
  const seen:string[]=[];
  for(let i=0;i<limit;i++){
   const j=await this.claim(s,seen,fence);if(!j)break;seen.push(j.id);await this.perform(s,j,fence);
  }
 }
 async cancel(s:Scope,raw:any){
  fields(raw,["operation_id","confirm"]);if(!uid(raw.operation_id)||raw.confirm!==true)fail("invalid_worker_input",400);
  return this.tx(s,true,async db=>{
   if(!(await this.options(db,s)).available)fail("qa_worker_disabled",403);
   const [j]=await db.query<any[]>("SELECT id,run_id,state FROM native_qa_worker_jobs WHERE "+where+" AND id=? FOR UPDATE",[...key(s),raw.operation_id]);
   if(!j.length)fail("qa_worker_not_found",404);
   if(j[0].state==="cancelled")return this.view(db,s);
   if(!["queued","claimed"].includes(j[0].state))fail("qa_worker_precondition");
   const [c]=await db.query<any[]>("SELECT 1 FROM native_campaign_sandbox_commands WHERE "+where+" AND run_id=? AND operation_id=?",[...key(s),j[0].run_id,j[0].id]);
   // If any lease/command crossed the reservation boundary, cancellation
   // invalidates the fence but preserves uncertainty and the quota hold.
   await db.query("UPDATE native_qa_worker_jobs SET state=?,reason=?,lease_token=NULL,lease_until=NULL,updated_at=now() WHERE "+where+" AND id=?",[c.length?"uncertain":"cancelled",c.length?"uncertain":"cancelled",...key(s),raw.operation_id]);
   return this.view(db,s);
  });
 }
}
