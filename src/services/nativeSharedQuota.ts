import {createHash} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
type Scope={userId:string;brandId:string};
const where="user_id=? AND brand_id=?";
const key=(s:Scope)=>[s.userId,s.brandId];
const err=(code:string,status=409):never=>{throw new OrderOperationError(code,status);};
const hash=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const uid=(x:any)=>typeof x==="string"&&/^[a-f0-9]{32}$/.test(x);
export function quotaPeriod(at:Date){
 const parts=Object.fromEntries(new Intl.DateTimeFormat("en-CA",{timeZone:"America/Fortaleza",year:"numeric",month:"2-digit"}).formatToParts(at).map(p=>[p.type,p.value]));
 return parts.year+"-"+parts.month;
}
export async function quotaLock(db:Db,s:Scope){await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":sandbox"]);}
export async function quotaConfig(db:Db,s:Scope){
 const [t]=await db.query<any[]>("SELECT to_regclass('native_qa_quota_pilot') AS pilot,to_regclass('native_qa_quota_reservations') AS ledger,EXISTS(SELECT 1 FROM information_schema.columns WHERE table_name='native_campaign_sandbox_runs' AND column_name='quota_required' AND table_schema=current_schema()) AS marker");
 const available=!!t[0]?.pilot&&!!t[0]?.ledger&&t[0]?.marker===true;
 const flag=process.env.NATIVE_SHARED_QUOTA_ENABLED==="true";
 const [p]=available?await db.query<any[]>("SELECT capacity,enabled FROM native_qa_quota_pilot WHERE "+where,key(s)):[[]];
 return {available,flag,enrolled:p.length===1,enabled:available&&flag&&p[0]?.enabled===true,capacity:p[0]?.capacity===undefined?null:Number(p[0].capacity)};
}
type Reservation={operation_id:string;source:"campaign"|"automation";source_id:string;source_version:number;seq:number;attempt:number;actor:number;channel_revision:number;fingerprint:string};
export async function quotaCounts(db:Db,s:Scope,period:string){
 const [r]=await db.query<any[]>("SELECT state,source,count(*)::int AS n FROM native_qa_quota_reservations WHERE "+where+" AND period=? GROUP BY state,source",[...key(s),period]);
 const counts={held:0,uncertain:0,consumed:0,released:0,campaign:0,automation:0};
 for(const x of r){if(!["held","uncertain","consumed","released"].includes(x.state)||!["campaign","automation"].includes(x.source))err("quota_inconsistent",503);
  const n=Number(x.n);if(!Number.isSafeInteger(n)||n<0)err("quota_inconsistent",503);
  counts[x.state as "held"|"uncertain"|"consumed"|"released"]+=n;
  if(x.state!=="released")counts[x.source as "campaign"|"automation"]+=n;
 }
 return counts;
}
export async function reserveQuota(db:Db,s:Scope,res:Reservation,at:Date){
 const cfg=await quotaConfig(db,s);if(!cfg.enabled||cfg.capacity===null)err("qa_quota_unavailable",403);
 const period=quotaPeriod(at),c=await quotaCounts(db,s,period);
 if(c.held+c.uncertain+c.consumed+c.released>=5000)err("qa_quota_history_limit");
 if(c.held+c.uncertain+c.consumed>=cfg.capacity!)err("qa_quota_exhausted");
 await db.query("INSERT INTO native_qa_quota_reservations(user_id,brand_id,operation_id,period,source,source_id,source_version,seq,attempt,actor,channel_revision,fingerprint,state,created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,'held',?)",[...key(s),res.operation_id,period,res.source,res.source_id,res.source_version,res.seq,res.attempt,res.actor,res.channel_revision,res.fingerprint,at.toISOString()]);
 return period;
}
export async function quotaOperation(db:Db,s:Scope,op:string){
 const [rs]=await db.query<any[]>("SELECT * FROM native_qa_quota_reservations WHERE "+where+" AND operation_id=?",[...key(s),op]);return rs[0];
}
export async function quotaCampaignAttempt(db:Db,s:Scope,id:string,version:number,seq:number,attempt:number){
 const [rs]=await db.query<any[]>("SELECT * FROM native_qa_quota_reservations WHERE "+where+" AND source='campaign' AND source_id=? AND source_version=? AND seq=? AND attempt=? AND state<>'released'",[...key(s),id,version,seq,attempt]);
 if(rs.length>1)err("quota_inconsistent",503);return rs[0];
}
export async function settleQuota(db:Db,s:Scope,row:any,state:"consumed"|"released"|"uncertain",at:Date,receipt:string|null=null,releaseReason:string="manual_nonattempt"){
 if(!row)err("quota_inconsistent",503);
 if(row.state===state){if(row.receipt!==receipt)err("quota_inconsistent",503);return;}
 if(!["held","uncertain"].includes(row.state)||state==="released"&&row.state!=="held"||state==="consumed"&&!receipt)err("quota_inconsistent",409);
 await db.query("UPDATE native_qa_quota_reservations SET state=?,settled_at=?,receipt=?,release_reason=? WHERE "+where+" AND operation_id=? AND state=?",[state,state==="uncertain"?null:at.toISOString(),receipt,state==="released"?releaseReason:null,...key(s),row.operation_id,row.state]);
}
export async function quotaOverview(db:Db,s:Scope,at:Date){
 const cfg=await quotaConfig(db,s);
 if(!cfg.available||!cfg.enrolled)return null;
 const period=quotaPeriod(at),counts=await quotaCounts(db,s,period);
 const [old]=await db.query<any[]>("SELECT count(*)::int AS n FROM native_qa_quota_reservations WHERE "+where+" AND period<>? AND state IN ('held','uncertain')",[...key(s),period]);
 return {synthetic:true,enabled:cfg.enabled,period,timezone:"America/Fortaleza",capacity:cfg.capacity,available:Math.max(0,cfg.capacity!-counts.held-counts.uncertain-counts.consumed),...counts,prior_pending:Number(old[0].n)};
}
// Manual synthetic reservation against the exact saved automation revision.
// No scheduler, message contents, provider, or real contact lookup.
export class NativeSharedQuota {
 constructor(private pool=getPool,private now=()=>new Date()){}
 private async tx<T>(s:Scope,write:boolean,fn:(db:Db)=>Promise<T>){
  const db=await this.pool().getConnection();
  try{await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");await db.query("SET LOCAL statement_timeout='5s'");await db.query("SET LOCAL row_security=off");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);if(b.length!==1)err("brand_scope_required",403);
   if(write){await quotaLock(db,s);await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native_automation_drafts"]);}
   const x=await fn(db);await db.query("COMMIT");return x;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async draftsEnabled(db:Db,s:Scope){
  if(process.env.NATIVE_AUTOMATION_DRAFTS_ENABLED!=="true")return false;
  const [t]=await db.query<any[]>("SELECT to_regclass('native_automation_draft_revisions') AS revisions,to_regclass('native_automation_draft_pilot_brands') AS pilot,to_regclass('native_campaign_sandbox_gate_channels') AS channels,to_regclass('native_campaign_sandbox_gate_subjects') AS subjects");
  if(!Object.values(t[0]).every(Boolean))return false;
  const [p]=await db.query<any[]>("SELECT enabled FROM native_automation_draft_pilot_brands WHERE "+where,key(s));return p[0]?.enabled===true;
 }
 private async draft(db:Db,s:Scope,id:string){
  const [r]=await db.query<any[]>("SELECT id,version,definition FROM native_automation_draft_revisions WHERE "+where+" AND id=? ORDER BY version DESC LIMIT 1",[...key(s),id]);return r[0];
 }
 private take(d:any){
  if(!d)return null;const v=typeof d.definition==="string"?JSON.parse(d.definition):d.definition;
  const seq=Array.isArray(v.pipeline)?v.pipeline.findIndex((p:any)=>p.type==="enviar_dm_wa")+1:0;
  if(v.archived!==false||v.conditions?.consent_required!==true||v.conditions?.exclude_opt_out!==true||v.conditions?.review_required!==true||!seq)return null;
  return {id:d.id,version:Number(d.version),title:typeof v.title==="string"?v.title.slice(0,120):"Regra QA",seq,fingerprint:hash([d.id,d.version,v])};
 }
 private async gate(db:Db,s:Scope){
  if(process.env.NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED!=="true")return null;
  const [r]=await db.query<any[]>("SELECT c.revision FROM native_campaign_sandbox_gate_channels c JOIN native_campaign_sandbox_gate_subjects t ON t.user_id=c.user_id AND t.brand_id=c.brand_id AND t.account=c.account WHERE c.user_id=? AND c.brand_id=? AND c.account='sandbox-whatsapp' AND c.enabled=true AND t.purpose='qa-marketing' AND t.actor=1 AND t.decision='granted'",key(s));return r[0]?.revision??null;
 }
 private async view(db:Db,s:Scope){
  const budget=await quotaOverview(db,s,this.now());
  if(!budget)return {synthetic:true,dispatch_enabled:false,budget:null,drafts:[],reservations:[],automation_enabled:false};
  const enabled=await this.draftsEnabled(db,s),g=enabled?await this.gate(db,s):null;
  const [rows]=enabled?await db.query<any[]>("SELECT id,version,definition FROM (SELECT DISTINCT ON(id) id,version,definition,saved_at FROM native_automation_draft_revisions WHERE "+where+" ORDER BY id,version DESC) latest ORDER BY saved_at DESC LIMIT 100",key(s)):[[]];
  const [rr]=await db.query<any[]>("SELECT operation_id,period,source_id,source_version,seq,state,created_at,settled_at,receipt,release_reason FROM native_qa_quota_reservations WHERE "+where+" AND source='automation' ORDER BY created_at DESC,operation_id DESC LIMIT 40",key(s));
  return {synthetic:true,dispatch_enabled:false,budget,drafts:rows.map(x=>this.take(x)).filter(Boolean).map(({fingerprint,...d}:any)=>d),reservations:rr,automation_enabled:budget.enabled&&enabled&&g!==null};
 }
 async report(s:Scope,raw:any){if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).length)err("invalid_input",400);return this.tx(s,false,db=>this.view(db,s));}
 async command(s:Scope,raw:any){
  if(!raw||Object.keys(raw).sort().join(",")!=="action,confirm,draft_id,operation_id,version"||raw.confirm!==true||!uid(raw.operation_id)||!uid(raw.draft_id)||!Number.isSafeInteger(raw.version)||raw.version<1||!["reserve","accept","release","uncertain"].includes(raw.action))err("invalid_input",400);
  return this.tx(s,true,async db=>{
   const cfg=await quotaConfig(db,s);if(!cfg.available||!cfg.enrolled)err("qa_quota_unavailable",403);
   const row=await quotaOperation(db,s,raw.operation_id),at=this.now();
   if(row&&(row.source!=="automation"||row.source_id!==raw.draft_id||Number(row.source_version)!==raw.version))err("idempotency_conflict");
   if(raw.action==="reserve"){
    if(row)return this.view(db,s);
    if(!cfg.enabled||!await this.draftsEnabled(db,s))err("qa_quota_unavailable",403);
    const d=this.take(await this.draft(db,s,raw.draft_id)),g=await this.gate(db,s);
    if(!d||d.version!==raw.version||g===null)err("qa_quota_review_required");
    await reserveQuota(db,s,{operation_id:raw.operation_id,source:"automation",source_id:d!.id,source_version:d!.version,seq:d!.seq,attempt:1,actor:1,channel_revision:Number(g),fingerprint:d!.fingerprint},at);
   }else{
    if(!row)err("quota_reservation_not_found",404);
    if(raw.action==="release"){if(row.state==="held")await settleQuota(db,s,row,"released",at);else if(row.state!=="released")err("quota_pending_confirmation");}
    else if(raw.action==="uncertain"){if(row.state==="held")await settleQuota(db,s,row,"uncertain",at);else if(row.state!=="uncertain")err("quota_pending_confirmation");}
    else if(row.state==="consumed"){} // exact replay: original immutable receipt
    else if(row.state!=="held")err("quota_pending_confirmation");
    else {
     const enabled=cfg.enabled&&await this.draftsEnabled(db,s),d=enabled?this.take(await this.draft(db,s,row.source_id)):null,g=enabled?await this.gate(db,s):null;
     if(!d||d.version!==Number(row.source_version)||d.fingerprint!==row.fingerprint||Number(g)!==Number(row.channel_revision)||quotaPeriod(at)!==row.period)await settleQuota(db,s,row,"released",at,null,quotaPeriod(at)!==row.period?"period_changed":"authorization_changed");
     else await settleQuota(db,s,row,"consumed",at,"qa-"+hash([s.userId,s.brandId,row.operation_id,row.period]).slice(0,24));
    }
   }
   return this.view(db,s);
  });
 }
}

// Internal QA-only supervisor fence. No token is part of an HTTP response.
export type QaSupervisorFence={epoch:number;token:string};
export async function qaSupervisorRow(db:Db,s:Scope){
 const [t]=await db.query<any[]>("SELECT to_regclass('native_qa_supervisors') AS supervisors,to_regclass('native_qa_supervisor_commands') AS commands");
 if(!t[0]?.supervisors||!t[0]?.commands)return null;
 const [rows]=await db.query<any[]>("SELECT *,coalesce(leader_until>clock_timestamp(),false) AS leader_fresh FROM native_qa_supervisors WHERE "+where,key(s));
 return rows[0]??null;
}
export async function qaSupervisorAllows(db:Db,s:Scope,fence?:QaSupervisorFence){
 const row=await qaSupervisorRow(db,s);
 if(!fence)return !row||row.desired==="stopped";
 return !!row&&row.enabled===true&&process.env.NATIVE_QA_SUPERVISOR_ENABLED==="true"&&row.desired==="running"&&row.leader_fresh===true&&Number(row.epoch)===fence.epoch&&row.leader_token===fence.token;
}
export async function qaSupervisorView(db:Db,s:Scope,workerEnabled:boolean){
 const row=await qaSupervisorRow(db,s);if(!row)return null;
 const enabled=workerEnabled&&row.enabled===true&&process.env.NATIVE_QA_SUPERVISOR_ENABLED==="true";
 return {enabled,desired:row.desired,observed:row.desired==="stopped"?"stopped":row.desired==="paused"?"paused":!enabled?"disabled":row.leader_fresh===true?"online":"waiting",revision:Number(row.revision),epoch:Number(row.epoch),heartbeat_at:row.heartbeat_at,last_pulse_at:row.last_pulse_at,pulses:Number(row.pulses),last_result:row.last_result};
}
