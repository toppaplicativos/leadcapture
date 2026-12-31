import {randomUUID} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
import {NativeQaWorker} from "./nativeQaWorker";
import {quotaConfig,quotaLock,qaSupervisorRow,qaSupervisorAllows,type QaSupervisorFence} from "./nativeSharedQuota";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
type Scope={userId:string;brandId:string};
const where="user_id=? AND brand_id=?",key=(s:Scope)=>[s.userId,s.brandId];
const fail=(code:string,status=409):never=>{throw new OrderOperationError(code,status);};
const flags=["NATIVE_QA_SUPERVISOR_ENABLED","NATIVE_QA_WORKER_ENABLED","NATIVE_CAMPAIGN_SANDBOX_ENABLED","NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED","NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED","NATIVE_CAMPAIGN_PLANNING_ENABLED"];
// Explicit, isolated QA only. Never start this loop in an application bootstrap.
export class NativeQaSupervisor{
 constructor(private pool=getPool,private worker=new NativeQaWorker(pool)){}
 private async tx<T>(s:Scope,fn:(db:Db)=>Promise<T>){
  if(!/^[A-Za-z0-9_-]{1,80}$/.test(s.userId)||!/^[A-Za-z0-9_-]{1,80}$/.test(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();
  try{
   await db.query("BEGIN");await db.query("SET LOCAL statement_timeout='5s'");await db.query("SET LOCAL row_security=off");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active' FOR SHARE",[s.brandId,s.userId]);if(b.length!==1)fail("brand_scope_required",403);
   await quotaLock(db,s);
   const result=await fn(db);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async enabled(db:Db,s:Scope,row:any){
  if(!row||row.enabled!==true||!flags.every(x=>process.env[x]==="true"))return false;
  const [w]=await db.query<any[]>("SELECT enabled FROM native_qa_worker_pilot WHERE "+where,key(s));
  return w[0]?.enabled===true&&(await quotaConfig(db,s)).enabled;
 }
 async control(s:Scope,raw:any){
  if(!raw||Object.keys(raw).sort().join(",")!=="action,confirm,operation_id,revision"||!["start","pause","resume","stop"].includes(raw.action)||typeof raw.operation_id!=="string"||!/^[a-f0-9]{32}$/.test(raw.operation_id)||!Number.isSafeInteger(raw.revision)||raw.revision<1||raw.confirm!==true)fail("invalid_supervisor_input",400);
  await this.tx(s,async db=>{
   const row=await qaSupervisorRow(db,s);if(!row)fail("qa_supervisor_disabled",403);
   const [old]=await db.query<any[]>("SELECT action,expected_revision FROM native_qa_supervisor_commands WHERE "+where+" AND operation_id=?",[...key(s),raw.operation_id]);
   if(old.length){if(old[0].action!==raw.action||Number(old[0].expected_revision)!==raw.revision)fail("idempotency_conflict");return;}
   if(Number(row.revision)!==raw.revision)fail("revision_conflict");
   const expected:Record<string,string[]>={start:["stopped"],resume:["paused"],pause:["running"],stop:["running","paused"]};
   if(!expected[raw.action].includes(row.desired))fail("qa_supervisor_precondition");
   const desired=raw.action==="pause"?"paused":raw.action==="stop"?"stopped":"running";
   if(desired==="running"&&!await this.enabled(db,s,row))fail("qa_supervisor_disabled",403);
   const [n]=await db.query<any[]>("SELECT count(*)::int AS n FROM native_qa_supervisor_commands WHERE "+where,key(s));if(Number(n[0].n)>=1000&&desired==="running")fail("qa_supervisor_limit");
   // Pause/stop revoke the epoch immediately under the same brand lock as reservation/provider.
   await db.query("UPDATE native_qa_supervisors SET desired=?,revision=revision+1,epoch=epoch+1,leader_token=NULL,leader_until=NULL,updated_at=now() WHERE "+where,[desired,...key(s)]);
   await db.query("INSERT INTO native_qa_supervisor_commands(user_id,brand_id,operation_id,action,expected_revision) VALUES(?,?,?,?,?)",[...key(s),raw.operation_id,raw.action,raw.revision]);
  });
  return this.worker.report(s,{});
 }
 async acquire(s:Scope):Promise<QaSupervisorFence|null>{
  return this.tx(s,async db=>{
   const r=await qaSupervisorRow(db,s);if(!r||r.desired!=="running"||r.leader_fresh===true||!await this.enabled(db,s,r))return null;
   const token=randomUUID(),epoch=Number(r.epoch)+1;
   await db.query("UPDATE native_qa_supervisors SET epoch=?,leader_token=?,leader_until=clock_timestamp()+interval '15 seconds',heartbeat_at=clock_timestamp() WHERE "+where,[epoch,token,...key(s)]);
   return {epoch,token};
  });
 }
 async heartbeat(s:Scope,fence:QaSupervisorFence,result?:'checked'|'retrying'){
  return this.tx(s,async db=>{
   const r=await qaSupervisorRow(db,s);if(!await this.enabled(db,s,r)||!await qaSupervisorAllows(db,s,fence))return false;
   await db.query("UPDATE native_qa_supervisors SET leader_until=clock_timestamp()+interval '15 seconds',heartbeat_at=clock_timestamp()"+(result?",last_pulse_at=clock_timestamp(),last_result=?,pulses=pulses+1":"")+" WHERE "+where,[...(result?[result]:[]),...key(s)]);
   return true;
  });
 }
 async release(s:Scope,fence:QaSupervisorFence){
  await this.tx(s,async db=>{
   await db.query("UPDATE native_qa_supervisors SET leader_token=NULL,leader_until=NULL WHERE "+where+" AND epoch=? AND leader_token=?",[...key(s),fence.epoch,fence.token]);
  });
 }
 async loop(s:Scope,signal:AbortSignal,intervalMs=1000){
  if(!Number.isInteger(intervalMs)||intervalMs<500||intervalMs>30000)fail("invalid_supervisor_interval",400);
  let fence:QaSupervisorFence|null=null,delay=intervalMs;
  try{
   while(!signal.aborted){
    try{
     if(!fence)fence=await this.acquire(s);
     if(fence){
      if(!await this.heartbeat(s,fence)){fence=null;}
      else if(!signal.aborted){
       let outcome:'checked'|'retrying'='checked';
       try{await this.worker.supervisedPulse(s,fence);}catch{outcome='retrying';}
       if(!await this.heartbeat(s,fence,outcome))fence=null;
       delay=outcome==='retrying'?Math.min(10000,Math.max(intervalMs,delay*2)):intervalMs;
      }
     }else delay=intervalMs;
    }catch{fence=null;delay=Math.min(10000,Math.max(intervalMs,delay*2));}
    if(!signal.aborted)await new Promise<void>(resolve=>{
     const finished=()=>{clearTimeout(timer);signal.removeEventListener("abort",finished);resolve();};
     const timer=setTimeout(finished,delay);signal.addEventListener("abort",finished,{once:true});
    });
   }
  }finally{if(fence)await this.release(s,fence).catch(()=>{});}
 }
}
