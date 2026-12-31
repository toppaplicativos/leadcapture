import {createHash,randomUUID,randomBytes} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
import {parseBlocks,parseStrategy} from "./nativeCampaignPlanning";
import {fakeQaStatus,projectQaStatus,qaStatuses,qaStatusScenarios} from "./nativeCampaignSandboxStatus";
import {qaSupervisorAllows,type QaSupervisorFence,quotaConfig,quotaOperation,quotaCampaignAttempt,quotaPeriod,reserveQuota,settleQuota} from "./nativeSharedQuota";
import type {CampaignScope} from "./nativeCampaignPlanning";

type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const hash=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const uid=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const uuid=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const keys=(v:any,k:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).length!==k.length||k.some(x=>!Object.prototype.hasOwnProperty.call(v,x)))fail("invalid_sandbox_input");};
const obj=(v:any)=>typeof v==="string"?JSON.parse(v):v;
const scope="user_id=? AND brand_id=?";
const runScope=scope+" AND run_id=?";
const runKey=(s:CampaignScope,id:string)=>[s.userId,s.brandId,id];
const actions=["start","pause","stop","process","reconcile","retry","withdraw","grant_consent","authorize_channel","revoke_channel","approve_review"] as const;
const scenarios=["normal","lost_ack","not_accepted","interrupted","callback_only"] as const;
type Command={run_id:string;operation_id:string;revision:number;action:typeof actions[number];scenario:typeof scenarios[number]|null;actor:number|null};
export type SandboxWorkerFence={id:string;leaseToken:string;supervisor?:QaSupervisorFence};
type Lease={seq:number;attempt:number;token:string;scenario:typeof scenarios[number];channelRevision?:number;quotaOperation?:string;quotaMonth?:string};
const runCols="id,plan_id,plan_version,plan_fingerprint,title,account,actor_count,block_count,omitted_count,state,revision,created_at,updated_at,coalesce((to_jsonb(native_campaign_sandbox_runs)->>'integrated')::boolean,false) AS integrated,to_jsonb(native_campaign_sandbox_runs)->>'gate_last_block' AS gate_last_block,coalesce((to_jsonb(native_campaign_sandbox_runs)->>'quota_required')::boolean,false) AS quota_required";

// The only provider is a persisted fake acceptance row. This module contains no
// adapter, socket, recipient lookup, URL, phone, scheduling loop or dispatch hook.
export class NativeCampaignSandbox{
 constructor(private pool=getPool,private now=()=>new Date()){}
 private async tx<T>(s:CampaignScope,write:boolean,fn:(db:Db,enabled:boolean,available:boolean)=>Promise<T>){
  if(!uid(s.userId)||!uid(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();
  try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   await db.query("SET LOCAL statement_timeout = '5s'");
   // Never allow a role to silently hide a lease or fake acceptance receipt.
   await db.query("SET LOCAL row_security = off");
   const [brand]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);
   if(brand.length!==1)fail("brand_scope_required",403);
   const [t]=await db.query<any[]>("SELECT to_regclass('native_campaign_plans') AS plans,to_regclass('native_campaign_plan_pilot_brands') AS pilot,to_regclass('native_campaign_sandbox_runs') AS runs,to_regclass('native_campaign_sandbox_actors') AS actors,to_regclass('native_campaign_sandbox_tasks') AS tasks,to_regclass('native_campaign_sandbox_provider_events') AS provider,to_regclass('native_campaign_sandbox_commands') AS commands");
   const available=Object.values(t[0]).every(Boolean);let enabled=false;
   if(available&&process.env.NATIVE_CAMPAIGN_SANDBOX_ENABLED==="true"&&process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED==="true"){
    const [p]=await db.query<any[]>("SELECT enabled FROM native_campaign_plan_pilot_brands WHERE "+scope+(write?" FOR SHARE":""),[s.userId,s.brandId]);enabled=p.length===1&&p[0].enabled===true;
   }
   if(write&&!enabled)fail("sandbox_disabled",403);
   const result=await fn(db,enabled,available);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async gateAvailable(db:Db){
  const [t]=await db.query<any[]>("SELECT to_regclass('native_campaign_sandbox_gate_channels') AS channels,to_regclass('native_campaign_sandbox_gate_subjects') AS subjects,to_regclass('native_campaign_sandbox_gate_reviews') AS reviews,EXISTS(SELECT 1 FROM information_schema.columns WHERE table_name='native_campaign_sandbox_runs' AND column_name='integrated' AND table_schema=current_schema()) AS marker");
  return !!t[0]?.channels&&!!t[0]?.subjects&&!!t[0]?.reviews&&t[0]?.marker===true;
 }
 private async gateEnabled(db:Db){return process.env.NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED==="true"&&await this.gateAvailable(db);}
 private async gateLock(db:Db,s:CampaignScope){
  // Every mutation of the shared QA cohort uses the same brand-level transaction lock,
  // before any run/plan rows. Never read a grant from the real campaign registry.
  await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":sandbox"]);
 }
 private audienceFingerprint(r:any){
  return hash([r.plan_fingerprint,r.account,"qa-marketing",Array.from({length:Number(r.actor_count)},(_,i)=>i+1)]);
 }
 private async gates(db:Db,s:CampaignScope,r:any){
  if(!r.integrated)return null;
  const active=await this.gateEnabled(db);
  if(!active)return {active:false,channel:false,review:false,decisions:[] as any[],reason:"gate_unavailable"};
  const [ch]=await db.query<any[]>("SELECT enabled,revision FROM native_campaign_sandbox_gate_channels WHERE "+scope+" AND account='sandbox-whatsapp'",[s.userId,s.brandId]);
  const [decisions]=await db.query<any[]>("SELECT actor,decision,updated_at FROM native_campaign_sandbox_gate_subjects WHERE "+scope+" AND account='sandbox-whatsapp' AND purpose='qa-marketing' AND actor<=? ORDER BY actor",[s.userId,s.brandId,r.actor_count]);
  const [reviews]=await db.query<any[]>("SELECT plan_fingerprint,audience_fingerprint,channel_revision,approved_at FROM native_campaign_sandbox_gate_reviews WHERE "+runScope+" ORDER BY channel_revision DESC LIMIT 1",runKey(s,r.id));
  if(ch.length!==1||decisions.length!==Number(r.actor_count))return {active:false,channel:false,review:false,decisions:[] as any[],reason:"gate_unavailable"};
  const source=await this.current(db,s,r);
  const channel=ch[0].enabled===true;
  const review=source&&channel&&reviews.length===1&&reviews[0].plan_fingerprint===r.plan_fingerprint&&reviews[0].audience_fingerprint===this.audienceFingerprint(r)&&Number(reviews[0].channel_revision)===Number(ch[0].revision);
  return {active:true,channel,review,decisions,channel_revision:Number(ch[0].revision),approved_at:review?reviews[0].approved_at:null,reason:!source?"source_changed":!channel?"channel_blocked":!review?"review_required":null};
 }
 private async gateAction(db:Db,s:CampaignScope,r:any,c:Command){
  const g=await this.gates(db,s,r);
  if(!g?.active)fail("sandbox_gate_unavailable",409);
  if(c.action==="authorize_channel"||c.action==="revoke_channel"){
   const on=c.action==="authorize_channel";
   if(on===g!.channel)fail("sandbox_gate_state",409);
   await db.query("UPDATE native_campaign_sandbox_gate_channels SET enabled=?,revision=revision+1 WHERE "+scope+" AND account='sandbox-whatsapp'",[on,s.userId,s.brandId]);
   // Revocation pauses all other running integrated queues. Historical receipts remain untouched.
   await db.query("UPDATE native_campaign_sandbox_runs SET revision=revision+1,updated_at=now(),state=CASE WHEN state='running' THEN 'paused' ELSE state END WHERE "+scope+" AND integrated=true AND id<>?",runKey(s,r.id));
   return !on&&r.state==="running"?"paused":undefined;
  }
  if(c.action==="approve_review"){
   if(!g!.channel||g!.review||!await this.current(db,s,r,true)||["completed","stopped"].includes(r.state))fail("sandbox_gate_state",409);
   await db.query("INSERT INTO native_campaign_sandbox_gate_reviews(user_id,brand_id,run_id,plan_fingerprint,audience_fingerprint,channel_revision) VALUES(?,?,?,?,?,?)",[...runKey(s,r.id),r.plan_fingerprint,this.audienceFingerprint(r),g!.channel_revision]);
   return undefined;
  }
  const actor=g!.decisions.find(x=>x.actor===c.actor);
  if(!actor||c.action==="grant_consent"&&actor.decision!=="pending"||c.action==="withdraw"&&actor.decision==="withdrawn")fail("sandbox_gate_state",409);
  const grant=c.action==="grant_consent";
  await db.query("UPDATE native_campaign_sandbox_gate_subjects SET decision=?,updated_at=now() WHERE "+scope+" AND account='sandbox-whatsapp' AND purpose='qa-marketing' AND actor=?",[grant?"granted":"withdrawn",s.userId,s.brandId,c.actor]);
  await db.query("UPDATE native_campaign_sandbox_actors SET consent=?,withdrawn_at=CASE WHEN ? THEN NULL ELSE coalesce(withdrawn_at,now()) END WHERE "+scope+" AND actor=? AND run_id IN (SELECT id FROM native_campaign_sandbox_runs WHERE "+scope+" AND integrated=true)",[grant,grant,s.userId,s.brandId,c.actor,s.userId,s.brandId]);
  if(!grant)await db.query("UPDATE native_campaign_sandbox_tasks SET state='blocked' WHERE "+scope+" AND actor=? AND state IN ('queued','failed') AND run_id IN (SELECT id FROM native_campaign_sandbox_runs WHERE "+scope+" AND integrated=true)",[s.userId,s.brandId,c.actor,s.userId,s.brandId]);
  await db.query("UPDATE native_campaign_sandbox_runs r SET revision=revision+1,updated_at=now(),state=CASE WHEN r.state<>'stopped' AND NOT EXISTS(SELECT 1 FROM native_campaign_sandbox_tasks t WHERE t.user_id=r.user_id AND t.brand_id=r.brand_id AND t.run_id=r.id AND t.state NOT IN ('confirmed','blocked','cancelled')) THEN 'completed' ELSE r.state END WHERE "+scope+" AND integrated=true AND id<>?",runKey(s,r.id));
  return undefined;
 }
 private async statusAvailable(db:Db){
  const [t]=await db.query<any[]>("SELECT to_regclass('native_campaign_sandbox_status_attempts') AS attempts,to_regclass('native_campaign_sandbox_status_events') AS events");
  return !!t[0]?.attempts&&!!t[0]?.events;
 }
 private async statusEnabled(db:Db,enabled=true){
  return enabled&&process.env.NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED==="true"&&await this.statusAvailable(db);
 }
 private async statusAttempts(db:Db,s:CampaignScope,id:string){
  const [rs]=await db.query<any[]>("SELECT seq,attempt,actor,qa_key,correlation,message_id,created_at FROM native_campaign_sandbox_status_attempts WHERE "+runScope+" ORDER BY seq,attempt",runKey(s,id));
  return rs;
 }
 private async statusEvents(db:Db,s:CampaignScope,id:string){
  const [rs]=await db.query<any[]>("SELECT seq,attempt,run_revision,event_id,status,scenario,outcome,occurred_at,received_at FROM native_campaign_sandbox_status_events WHERE "+runScope+" ORDER BY run_revision",runKey(s,id));
  return rs;
 }
 private async statusView(db:Db,s:CampaignScope,r:any,enabled:boolean){
  const available=await this.statusAvailable(db),active=available&&await this.statusEnabled(db,enabled);
  const ts=await this.tasks(db,s,r.id),es=await this.events(db,s,r.id);
  const attempts=available?await this.statusAttempts(db,s,r.id):[],events=available?await this.statusEvents(db,s,r.id):[];
  const [actors]=await db.query<any[]>("SELECT actor,consent FROM native_campaign_sandbox_actors WHERE "+runScope+" ORDER BY actor",runKey(s,r.id));
  const rows=attempts.map(a=>{
   const t=ts.find(x=>x.seq===a.seq);
   if(!t||t.actor!==a.actor||a.attempt>t.attempts)fail("sandbox_status_inconsistent",503);
   const accepted=es.some(e=>e.seq===a.seq&&e.attempt===a.attempt&&e.outcome==="accepted");
   const prior=events.filter(e=>e.seq===a.seq&&e.attempt===a.attempt);
   if(prior.some(e=>e.outcome==="matched")&&!accepted)fail("sandbox_status_inconsistent",503);
   const {qa_key,...safe}=a;
   return {...safe,accepted,task_state:t.state,consent:actors.find(x=>x.actor===a.actor)?.consent===true,...projectQaStatus(accepted,prior)};
  });
  const counts={attempts:rows.length,accepted:rows.filter(x=>x.accepted).length,uncertain:rows.filter(x=>x.status==="uncertain").length,sent:rows.filter(x=>!!x.sent_at&&!x.conflict).length,delivered:rows.filter(x=>x.delivered).length,read:rows.filter(x=>x.read).length,failed:rows.filter(x=>x.failed).length,conflict:rows.filter(x=>x.conflict).length,quarantined:events.filter(x=>!["matched","duplicate_event","no_event"].includes(x.outcome)).length,duplicates:events.filter(x=>x.outcome==="duplicate_event").length};
  return {synthetic:true,dispatch_enabled:false,available,enabled:active,run_id:r.id,plan_id:r.plan_id,plan_version:Number(r.plan_version),revision:Number(r.revision),queue_state:r.state,source_current:await this.current(db,s,r),counts,attempts:rows,events};
 }
 async statusDetail(s:CampaignScope,raw:any){
  keys(raw,["run_id"]);if(!uuid(raw.run_id))fail("invalid_sandbox_input");
  return this.tx(s,false,async(db,enabled,available)=>{if(!available)fail("sandbox_unavailable",503);return this.statusView(db,s,await this.run(db,s,raw.run_id),enabled);});
 }
 async statusCommand(s:CampaignScope,raw:any){
  keys(raw,["run_id","operation_id","revision","seq","attempt","status","scenario"]);
  if(!uuid(raw.run_id)||!uuid(raw.operation_id)||!Number.isSafeInteger(raw.revision)||raw.revision<1||!Number.isInteger(raw.seq)||raw.seq<1||raw.seq>60||!Number.isInteger(raw.attempt)||raw.attempt<1||raw.attempt>3||!qaStatuses.includes(raw.status)||!qaStatusScenarios.includes(raw.scenario))fail("invalid_sandbox_input");
  const fingerprint=hash([raw.run_id,raw.revision,raw.seq,raw.attempt,raw.status,raw.scenario]);
  return this.tx(s,true,async(db,enabled)=>{
   if(!await this.statusEnabled(db,enabled))fail("sandbox_status_disabled",403);
   await this.gateLock(db,s);
   const r=await this.run(db,s,raw.run_id,true);
   const [old]=await db.query<any[]>("SELECT fingerprint FROM native_campaign_sandbox_status_events WHERE "+runScope+" AND operation_id=?",[...runKey(s,r.id),raw.operation_id]);
   if(old.length){if(old[0].fingerprint!==fingerprint)fail("idempotency_conflict",409);return this.statusView(db,s,r,enabled);}
   if(Number(r.revision)!==raw.revision)fail("revision_conflict",409);
   const [n]=await db.query<any[]>("SELECT count(*)::int AS n FROM native_campaign_sandbox_status_events WHERE "+runScope,runKey(s,r.id));
   if(Number(n[0].n)>=300)fail("sandbox_limit",409);
   const [attempt]= (await this.statusAttempts(db,s,r.id)).filter(x=>x.seq===raw.seq&&x.attempt===raw.attempt);
   if(!attempt)fail("sandbox_status_attempt_required",409);
   const ts=await this.tasks(db,s,r.id),task=ts.find(x=>x.seq===attempt.seq);
   if(!task||task.actor!==attempt.actor||task.attempts!==attempt.attempt)fail("sandbox_status_inconsistent",503);
   const fake=fakeQaStatus({owner:s.userId,brand:s.brandId,run:r.id,seq:attempt.seq,attempt:attempt.attempt,actor:attempt.actor,correlation:attempt.correlation,message_id:attempt.message_id,created_at:attempt.created_at,key:attempt.qa_key},raw.status,raw.scenario);
   let outcome=fake.outcome;
   if(outcome==="matched"){
    const [dupe]=await db.query<any[]>("SELECT seq,attempt FROM native_campaign_sandbox_status_events WHERE "+runScope+" AND event_id=? AND outcome='matched'",[...runKey(s,r.id),fake.event_id]);
    if(dupe.length)outcome="duplicate_event";
    else{
     const es=await this.events(db,s,r.id),existing=es.find(e=>e.seq===attempt.seq&&e.attempt===attempt.attempt);
     if(existing?.outcome==="not_accepted"||es.some(e=>e.seq===attempt.seq&&e.attempt!==attempt.attempt&&e.outcome==="accepted"))fail("sandbox_status_inconsistent",503);
     // A matching provider status proves this fictitious attempt was processed,
     // not that it succeeded. Never create another attempt or change consent.
     if(!existing){
      if(!["leased","uncertain"].includes(task.state))fail("sandbox_status_inconsistent",503);
      await db.query("INSERT INTO native_campaign_sandbox_provider_events(user_id,brand_id,run_id,seq,attempt,outcome,fake_receipt) VALUES(?,?,?,?,?,'accepted',?)",[...runKey(s,r.id),attempt.seq,attempt.attempt,"fake-"+hash([r.id,attempt.seq,attempt.attempt,"callback"]).slice(0,20)]);
     }
     if(r.quota_required){
      const q=await quotaCampaignAttempt(db,s,r.id,Number(r.plan_version),attempt.seq,attempt.attempt);
      if(!q&&!existing)fail("qa_quota_unavailable",503);
      if(q&&q.state!=="consumed")await settleQuota(db,s,q,"consumed",this.now(),existing?.fake_receipt??"fake-"+hash([r.id,attempt.seq,attempt.attempt,"callback"]).slice(0,20));
     }
     if(["leased","uncertain"].includes(task.state))await this.change(db,s,r.id,task.seq,"confirmed");
    }
   }
   await db.query("INSERT INTO native_campaign_sandbox_status_events(user_id,brand_id,run_id,seq,attempt,run_revision,operation_id,fingerprint,event_id,status,scenario,outcome,occurred_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",[...runKey(s,r.id),attempt.seq,attempt.attempt,Number(r.revision)+1,raw.operation_id,fingerprint,fake.event_id,raw.status,raw.scenario,outcome,fake.occurred_at]);
   await this.touch(db,s,r);
   return this.statusView(db,s,await this.run(db,s,r.id),enabled);
  });
 }
 private async plan(db:Db,s:CampaignScope,id:string,lock=false){
  const [r]=await db.query<any[]>("SELECT id,version,title,goal,audience_note,blocks,strategy,archived FROM native_campaign_plans WHERE "+scope+" AND id=?"+(lock?" FOR SHARE":""),runKey(s,id));
  return r[0];
 }
 private snapshot(p:any){
  if(!p||p.archived||!p.strategy)fail("sandbox_plan_required",409);
  const raw=obj(p.blocks);
  if(!Array.isArray(raw)||raw.some((b:any)=>b?.useAi!==false||b?.aiInstruction!==""))fail("invalid_blocks");
  const blocks=parseBlocks(raw.map(({useAi,aiInstruction,...b}:any)=>b));
  const strategy=parseStrategy(obj(p.strategy));
  const steps=blocks.map((b:any,i:number)=>({id:b.id,type:b.actionType,order:i+1,channel:b.channel})).filter((b:any)=>b.channel==="whatsapp");
  return {fingerprint:hash({id:p.id,version:p.version,title:p.title,goal:p.goal,audience:p.audience_note,blocks,strategy}),steps,actors:Math.min(3,strategy.audience_cap,strategy.daily_cap),omitted:blocks.length-steps.length};
 }
 private async current(db:Db,s:CampaignScope,r:any,lock=false){
  const p=await this.plan(db,s,r.plan_id,lock);
  if(!p||Number(p.version)!==Number(r.plan_version)||p.archived)return false;
  try{return this.snapshot(p).fingerprint===r.plan_fingerprint;}catch{return false;}
 }
 private async run(db:Db,s:CampaignScope,id:string,lock=false){
  const [r]=await db.query<any[]>("SELECT "+runCols+" FROM native_campaign_sandbox_runs WHERE "+scope+" AND id=?"+(lock?" FOR UPDATE":""),runKey(s,id));
  if(r.length!==1)fail("sandbox_not_found",404);return r[0];
 }
 private async tasks(db:Db,s:CampaignScope,id:string){
  const [rows]=await db.query<any[]>("SELECT seq,actor,block_order,block_type,state,attempts,lease_token,lease_until,coalesce(lease_until<=now(),false) AS lease_expired FROM native_campaign_sandbox_tasks WHERE "+runScope+" ORDER BY seq",runKey(s,id));
  return rows;
 }
 private async events(db:Db,s:CampaignScope,id:string){
  const [r]=await db.query<any[]>("SELECT seq,attempt,outcome,fake_receipt,created_at FROM native_campaign_sandbox_provider_events WHERE "+runScope+" ORDER BY seq,attempt",runKey(s,id));return r;
 }
 private async view(db:Db,s:CampaignScope,r:any,enabled:boolean){
  const ts=await this.tasks(db,s,r.id),es=await this.events(db,s,r.id);
  const [actors]=await db.query<any[]>("SELECT actor,consent,withdrawn_at FROM native_campaign_sandbox_actors WHERE "+runScope+" ORDER BY actor",runKey(s,r.id));
  const {plan_fingerprint,...safe}=r;
  return {run:{...safe,source_current:await this.current(db,s,r),mutation_enabled:enabled,status_enabled:await this.statusEnabled(db,enabled),gates:await this.gates(db,s,r),actors,
   tasks:ts.map(({lease_token,...t})=>t),events:es},synthetic:true,dispatch_enabled:false};
 }
 async list(s:CampaignScope,raw:any){
  keys(raw,["plan_id","version"]);if(!uuid(raw.plan_id)||!Number.isSafeInteger(raw.version)||raw.version<1)fail("invalid_sandbox_input");
  return this.tx(s,false,async(db,enabled,available)=>{
   if(!available)return {available:false,enabled:false,synthetic:true,dispatch_enabled:false,runs:[]};
   const p=await this.plan(db,s,raw.plan_id);if(!p)fail("plan_not_found",404);
   if(Number(p.version)!==raw.version)fail("revision_conflict",409);
   const [rows]=await db.query<any[]>("SELECT id,plan_id,plan_version,title,state,revision,updated_at FROM native_campaign_sandbox_runs WHERE "+scope+" AND plan_id=? ORDER BY plan_version DESC LIMIT 20",runKey(s,raw.plan_id));
   return {available:true,enabled,integrated_available:enabled&&await this.gateEnabled(db),synthetic:true,dispatch_enabled:false,runs:rows};
  });
 }
 async detail(s:CampaignScope,raw:any){
  keys(raw,["run_id"]);if(!uuid(raw.run_id))fail("invalid_sandbox_input");
  return this.tx(s,false,async(db,enabled,available)=>{if(!available)fail("sandbox_unavailable",503);return this.view(db,s,await this.run(db,s,raw.run_id),enabled);});
 }
 async create(s:CampaignScope,raw:any){
  keys(raw,["plan_id","version","synthetic","confirm",...(Object.prototype.hasOwnProperty.call(raw??{},"integrated")?["integrated"]:[])]);
  if(raw.integrated!==undefined&&raw.integrated!==true)fail("invalid_sandbox_input");
  if(!uuid(raw.plan_id)||!Number.isSafeInteger(raw.version)||raw.version<1||raw.synthetic!==true||raw.confirm!==true)fail("sandbox_confirmation_required");
  return this.tx(s,true,async(db,enabled)=>{
   await this.gateLock(db,s);
   if(raw.integrated===true&&!await this.gateEnabled(db))fail("sandbox_gate_unavailable",409);
   const p=await this.plan(db,s,raw.plan_id,true);if(!p)fail("plan_not_found",404);if(Number(p.version)!==raw.version)fail("revision_conflict",409);
   const snap=this.snapshot(p);if(!snap.steps.length)fail("sandbox_channel_unavailable",409);
   const id=hash([s.userId,s.brandId,p.id,p.version,"sandbox-whatsapp"]).slice(0,32);
   const [existing]=await db.query<any[]>("SELECT "+runCols+" FROM native_campaign_sandbox_runs WHERE "+scope+" AND id=?",runKey(s,id));
   if(existing.length){if(existing[0].plan_fingerprint!==snap.fingerprint||existing[0].integrated!==(raw.integrated===true))fail("revision_conflict",409);return this.view(db,s,existing[0],enabled);}
   const [totals]=await db.query<any[]>("SELECT count(*)::int AS n FROM native_campaign_sandbox_runs WHERE "+scope,[s.userId,s.brandId]);
   if(Number(totals[0].n)>=100)fail("sandbox_limit",409);
   await db.query("INSERT INTO native_campaign_sandbox_runs(user_id,brand_id,id,plan_id,plan_version,plan_fingerprint,title,account,actor_count,block_count,omitted_count,state) VALUES(?,?,?,?,?,?,?,'sandbox-whatsapp',?,?,?,'paused')",[...runKey(s,id),p.id,p.version,snap.fingerprint,p.title,snap.actors,snap.steps.length,snap.omitted]);
   if(raw.integrated===true){
    await db.query("UPDATE native_campaign_sandbox_runs SET integrated=true WHERE "+scope+" AND id=?",runKey(s,id));
    await db.query("INSERT INTO native_campaign_sandbox_gate_channels(user_id,brand_id,account) VALUES(?,?,'sandbox-whatsapp') ON CONFLICT DO NOTHING",[s.userId,s.brandId]);
    for(let i=1;i<=snap.actors;i++)await db.query("INSERT INTO native_campaign_sandbox_gate_subjects(user_id,brand_id,account,purpose,actor) VALUES(?,?,'sandbox-whatsapp','qa-marketing',?) ON CONFLICT DO NOTHING",[s.userId,s.brandId,i]);
   }
   let seq=0;
   for(let actor=1;actor<=snap.actors;actor++){
    let decision="granted";
    if(raw.integrated===true){
     const [d]=await db.query<any[]>("SELECT decision FROM native_campaign_sandbox_gate_subjects WHERE "+scope+" AND account='sandbox-whatsapp' AND purpose='qa-marketing' AND actor=?",[s.userId,s.brandId,actor]);
     decision=d[0]?.decision??"pending";
    }
    await db.query("INSERT INTO native_campaign_sandbox_actors(user_id,brand_id,run_id,actor,consent,withdrawn_at) VALUES(?,?,?,?,?,CASE WHEN ? THEN now() ELSE NULL END)",[...runKey(s,id),actor,decision==="granted",decision==="withdrawn"]);
    for(const b of snap.steps)await db.query("INSERT INTO native_campaign_sandbox_tasks(user_id,brand_id,run_id,seq,actor,block_id,block_type,block_order,state) VALUES(?,?,?,?,?,?,?,?,?)",[...runKey(s,id),++seq,actor,b.id,b.type,b.order,decision==="withdrawn"?"blocked":"queued"]);
   }
   if(raw.integrated===true){
    const ts=await this.tasks(db,s,id);
    if(ts.every(t=>t.state==="blocked"))await db.query("UPDATE native_campaign_sandbox_runs SET state='completed' WHERE "+scope+" AND id=?",runKey(s,id));
   }
   return this.view(db,s,await this.run(db,s,id),enabled);
  });
 }
 private async change(db:Db,s:CampaignScope,id:string,seq:number,state:string,release=true){
  await db.query("UPDATE native_campaign_sandbox_tasks SET state=?"+(release?",lease_token=NULL,lease_until=NULL":"")+" WHERE "+runScope+" AND seq=?",[state,...runKey(s,id),seq]);
 }
 private async terminalOutcome(db:Db,s:CampaignScope,r:any,t:any,event:any){
  if(event.outcome==="accepted")return "confirmed";
  if(r.state==="stopped")return "cancelled";
  const [a]=await db.query<any[]>("SELECT consent FROM native_campaign_sandbox_actors WHERE "+runScope+" AND actor=?",[...runKey(s,r.id),t.actor]);
  return a[0]?.consent===true?"failed":"blocked";
 }
 private async touch(db:Db,s:CampaignScope,r:any,requested?:string){
  const ts=await this.tasks(db,s,r.id);
  let state=requested??r.state;
  if(state!=="stopped"&&ts.every(t=>["confirmed","blocked","cancelled"].includes(t.state)))state="completed";
  await db.query("UPDATE native_campaign_sandbox_runs SET revision=revision+1,state=?,updated_at=now() WHERE "+scope+" AND id=?",[state,...runKey(s,r.id)]);
 }
 private parse(raw:any):Command{
  keys(raw,["run_id","operation_id","revision","action","scenario","actor"]);
  if(!uuid(raw.run_id)||!uuid(raw.operation_id)||!Number.isSafeInteger(raw.revision)||raw.revision<1||!actions.includes(raw.action)||
   (raw.action==="process"?!scenarios.includes(raw.scenario):raw.scenario!==null)||
   (["withdraw","grant_consent"].includes(raw.action)?(!Number.isInteger(raw.actor)||raw.actor<1||raw.actor>3):raw.actor!==null))fail("invalid_sandbox_input");
  return raw;
 }
 private async workerAllowed(db:Db,s:CampaignScope,c:Command,fence:SandboxWorkerFence){
  if(!uuid(fence.id)||!fence.leaseToken||c.operation_id!==fence.id||c.action!=="process"||c.scenario!=="normal"||process.env.NATIVE_QA_WORKER_ENABLED!=="true")return false;
  const [rows]=await db.query<any[]>("SELECT j.id FROM native_qa_worker_jobs j JOIN native_qa_worker_pilot p ON p.user_id=j.user_id AND p.brand_id=j.brand_id WHERE j.user_id=? AND j.brand_id=? AND j.id=? AND j.run_id=? AND j.run_revision=? AND j.state='claimed' AND j.lease_token=? AND j.lease_until>clock_timestamp() AND p.enabled=true",[s.userId,s.brandId,fence.id,c.run_id,c.revision,fence.leaseToken]);
  return rows.length===1&&await qaSupervisorAllows(db,s,fence.supervisor);
 }
 async command(s:CampaignScope,raw:any,fence?:SandboxWorkerFence){
  const c=this.parse(raw);const fingerprint=hash([c.run_id,c.revision,c.action,c.scenario,c.actor]);
  const reserve=await this.tx<Lease|null>(s,true,async db=>{
   await this.gateLock(db,s);
   if(fence&&!await this.workerAllowed(db,s,c,fence))fail("qa_worker_fence",409);
   if(!fence&&c.action==="process"){
    const [exists]=await db.query<any[]>("SELECT to_regclass('native_qa_worker_jobs') AS jobs");
    if(exists[0]?.jobs){
     const [job]=await db.query<any[]>("SELECT id FROM native_qa_worker_jobs WHERE "+scope+" AND id=?",[s.userId,s.brandId,c.operation_id]);
     if(job.length)fail("qa_worker_fence",409);
    }
   }
   const r=await this.run(db,s,c.run_id,true);
   const [prior]=await db.query<any[]>("SELECT fingerprint FROM native_campaign_sandbox_commands WHERE "+runScope+" AND operation_id=?",[...runKey(s,r.id),c.operation_id]);
   if(prior.length){if(prior[0].fingerprint!==fingerprint)fail("idempotency_conflict",409);return null;}
   if(Number(r.revision)!==c.revision)fail("revision_conflict",409);
   if(["start","process","retry","authorize_channel","approve_review","grant_consent"].includes(c.action)){
    const [n]=await db.query<any[]>("SELECT count(*)::int AS n FROM native_campaign_sandbox_commands WHERE "+runScope,runKey(s,r.id));
    if(Number(n[0]?.n)>=1000)fail("sandbox_limit",409);
   }
   const ts=await this.tasks(db,s,r.id),pending=ts.find(t=>["leased","uncertain","failed"].includes(t.state)),next=ts.find(t=>t.state==="queued");
   let lease:Lease|null=null,state:string|undefined;
   if(["start","process","retry"].includes(c.action)&&!await this.current(db,s,r,true))fail("revision_conflict",409);
   const gate=await this.gates(db,s,r);
   if(r.integrated&&["start","process","retry"].includes(c.action)){
    if(!gate?.active||gate.reason)fail(gate?.reason==="channel_blocked"?"sandbox_gate_channel":gate?.reason==="review_required"?"sandbox_gate_review":"sandbox_gate_unavailable",409);
    const actor=c.action==="retry"?pending?.actor:next?.actor;
    if(actor&&gate!.decisions.find(x=>x.actor===actor)?.decision!=="granted")fail("sandbox_gate_consent",409);
   }
   if(["grant_consent","authorize_channel","revoke_channel","approve_review"].includes(c.action)||r.integrated&&c.action==="withdraw"){
    if(!r.integrated)fail("sandbox_gate_unavailable",409);
    state=await this.gateAction(db,s,r,c);
   }else if(c.action==="start"){
    if(r.state!=="paused")fail("sandbox_state_conflict",409);
    state="running";
   }else if(c.action==="pause"){
    if(r.state!=="running")fail("sandbox_state_conflict",409);state="paused";
   }else if(c.action==="stop"){
    if(["completed","stopped"].includes(r.state))fail("sandbox_state_conflict",409);
    await db.query("UPDATE native_campaign_sandbox_tasks SET state='cancelled' WHERE "+runScope+" AND state IN ('queued','failed')",runKey(s,r.id));state="stopped";
   }else if(c.action==="withdraw"){
    if(["completed","stopped"].includes(r.state)||Number(c.actor)>Number(r.actor_count))fail("sandbox_state_conflict",409);
    await db.query("UPDATE native_campaign_sandbox_actors SET consent=false,withdrawn_at=coalesce(withdrawn_at,now()) WHERE "+runScope+" AND actor=?",[...runKey(s,r.id),c.actor]);
    await db.query("UPDATE native_campaign_sandbox_tasks SET state='blocked' WHERE "+runScope+" AND actor=? AND state IN ('queued','failed')",[...runKey(s,r.id),c.actor]);
   }else if(c.action==="process"){
    if(r.state!=="running"||pending||!next||Number(next.attempts)>=3)fail("sandbox_pending_confirmation",409);
    if(c.scenario==="callback_only"&&!await this.statusEnabled(db))fail("sandbox_status_disabled",403);
    const [a]=await db.query<any[]>("SELECT consent FROM native_campaign_sandbox_actors WHERE "+runScope+" AND actor=?",[...runKey(s,r.id),next.actor]);
    if(a.length!==1||a[0].consent!==true){await this.change(db,s,r.id,next.seq,"blocked");}
    else{
     lease={seq:next.seq,attempt:Number(next.attempts)+1,token:randomUUID(),scenario:c.scenario!,channelRevision:gate?.channel_revision};
     if(r.integrated){
      const cfg=await quotaConfig(db,s);
      if(fence||cfg.flag||cfg.enrolled||r.quota_required){
       lease.quotaOperation=c.operation_id;
       lease.quotaMonth=await reserveQuota(db,s,{operation_id:c.operation_id,source:"campaign",source_id:r.id,source_version:Number(r.plan_version),seq:next.seq,attempt:lease.attempt,actor:next.actor,channel_revision:gate!.channel_revision!,fingerprint:r.plan_fingerprint},this.now());
       await db.query("UPDATE native_campaign_sandbox_runs SET quota_required=true WHERE "+scope+" AND id=?",runKey(s,r.id));
      }
     }
     await db.query("UPDATE native_campaign_sandbox_tasks SET state='leased',attempts=attempts+1,lease_token=?,lease_until=now()+interval '30 seconds' WHERE "+runScope+" AND seq=?",[lease.token,...runKey(s,r.id),next.seq]);
    }
   }else if(c.action==="reconcile"){
    if(!pending||!["leased","uncertain"].includes(pending.state))fail("sandbox_state_conflict",409);
    const es=await this.events(db,s,r.id),ev=es.find(e=>e.seq===pending.seq&&e.attempt===pending.attempts);
    if(ev){await this.change(db,s,r.id,pending.seq,await this.terminalOutcome(db,s,r,pending,ev));}
    else if(pending.lease_expired||pending.state==="uncertain"){
     if(r.quota_required){
      const q=await quotaCampaignAttempt(db,s,r.id,Number(r.plan_version),pending.seq,pending.attempts);
      if(!q)fail("qa_quota_unavailable",503);
      if(q.state==="held")await settleQuota(db,s,q,"uncertain",this.now());
     }
     await this.change(db,s,r.id,pending.seq,"uncertain");}
    else fail("sandbox_lease_active",409);
   }else if(c.action==="retry"){
    if(!["running","paused"].includes(r.state)||pending?.state!=="failed"||Number(pending.attempts)>=3)fail("sandbox_state_conflict",409);
    const es=await this.events(db,s,r.id);
    if(es.some(e=>e.seq===pending.seq&&e.outcome==="accepted")||!es.some(e=>e.seq===pending.seq&&e.attempt===pending.attempts&&e.outcome==="not_accepted"))fail("sandbox_pending_confirmation",409);
    const [a]=await db.query<any[]>("SELECT consent FROM native_campaign_sandbox_actors WHERE "+runScope+" AND actor=?",[...runKey(s,r.id),pending.actor]);
    await this.change(db,s,r.id,pending.seq,a[0]?.consent===true?"queued":"blocked");
   }
   await db.query("INSERT INTO native_campaign_sandbox_commands(user_id,brand_id,run_id,operation_id,fingerprint,action,affected_seq) VALUES(?,?,?,?,?,?,?)",[...runKey(s,r.id),c.operation_id,fingerprint,c.action,lease?.seq??pending?.seq??null]);
   await this.touch(db,s,r,state);
   return lease;
  });
  if(reserve&&reserve.scenario!=="interrupted"){
   // Separate, durably committed fake provider acceptance. The ACK step is
   // intentionally another transaction; a crash cannot create a second acceptance.
   const accepted=await this.tx(s,true,async db=>{
    await this.gateLock(db,s);
    if(fence&&!await this.workerAllowed(db,s,c,fence))return false;
    const r=await this.run(db,s,c.run_id,true),ts=await this.tasks(db,s,r.id),t=ts.find(x=>x.seq===reserve.seq);
    if(!t||t.state!=="leased"||t.lease_token!==reserve.token||t.attempts!==reserve.attempt)return false;
    const [a]=await db.query<any[]>("SELECT consent FROM native_campaign_sandbox_actors WHERE "+runScope+" AND actor=?",[...runKey(s,r.id),t.actor]);
    const q=reserve.quotaOperation?await quotaOperation(db,s,reserve.quotaOperation):null;
    if(reserve.quotaOperation&&(!q||q.state!=="held"))fail("qa_quota_unavailable",503);
    if(t.lease_expired){if(q)await settleQuota(db,s,q,"uncertain",this.now());await this.change(db,s,r.id,t.seq,"uncertain");await this.touch(db,s,r);return false;}
    const gate=await this.gates(db,s,r);
    const gateBlock=r.integrated?(!gate?.active?"gate_unavailable":gate.reason??(gate.decisions.find(x=>x.actor===t.actor)?.decision!=="granted"?"consent_withdrawn":gate.channel_revision!==reserve.channelRevision?"authorization_changed":null)):null;
    const boundaryAt=this.now();
    const budgetBlocked=q?(!(await quotaConfig(db,s)).enabled?"budget_unavailable":quotaPeriod(boundaryAt)!==q.period?"budget_period_changed":null):null;
    const denied=!!gateBlock||!!budgetBlocked;
    if(r.state!=="running"||!await this.current(db,s,r,true)||a[0]?.consent!==true||denied){
     // Provably no provider event was attempted in this transaction. Release
     // and restore the attempt budget only for that proven non-attempt.
     if(q)await settleQuota(db,s,q,"released",boundaryAt,null,budgetBlocked==="budget_period_changed"?"period_changed":"authorization_changed");
     const next=r.state==="stopped"?"cancelled":a[0]?.consent!==true?"blocked":"queued";
     await this.change(db,s,r.id,t.seq,next);
     await db.query("UPDATE native_campaign_sandbox_tasks SET attempts=attempts-1 WHERE "+runScope+" AND seq=?",[...runKey(s,r.id),t.seq]);
     if(r.integrated&&budgetBlocked)await db.query("UPDATE native_campaign_sandbox_runs SET gate_last_block=? WHERE "+scope+" AND id=?",[budgetBlocked,...runKey(s,r.id)]);
     if(r.integrated&&gateBlock)await db.query("UPDATE native_campaign_sandbox_runs SET gate_last_block=? WHERE "+scope+" AND id=?",[gateBlock,...runKey(s,r.id)]);
     await this.touch(db,s,r,r.state==="running"&&next==="queued"?"paused":undefined);return false;
    }
    if(r.integrated)await db.query("UPDATE native_campaign_sandbox_runs SET gate_last_block=NULL WHERE "+scope+" AND id=?",runKey(s,r.id));
    const outcome=reserve.scenario==="not_accepted"?"not_accepted":"accepted";
    if(outcome==="accepted"&&await this.statusEnabled(db)){
     const scopeKey=[s.userId,s.brandId,r.id,t.seq,reserve.attempt];
     await db.query("INSERT INTO native_campaign_sandbox_status_attempts(user_id,brand_id,run_id,seq,attempt,actor,qa_key,correlation,message_id) VALUES(?,?,?,?,?,?,?,?,?)",[...runKey(s,r.id),t.seq,reserve.attempt,t.actor,randomBytes(32).toString("hex"),"qa-"+hash([...scopeKey,"correlation"]).slice(0,32),"qa-msg-"+hash([...scopeKey,"message"]).slice(0,32)]);
    }
    if(reserve.scenario==="callback_only"){if(q)await settleQuota(db,s,q,"uncertain",boundaryAt);return true;}
    await db.query("INSERT INTO native_campaign_sandbox_provider_events(user_id,brand_id,run_id,seq,attempt,outcome,fake_receipt) VALUES(?,?,?,?,?,?,?)",[...runKey(s,r.id),t.seq,reserve.attempt,outcome,"fake-"+hash([r.id,t.seq,reserve.attempt,outcome]).slice(0,20)]);
    if(q)await settleQuota(db,s,q,outcome==="accepted"?"consumed":"released",boundaryAt,outcome==="accepted"?"fake-"+hash([r.id,t.seq,reserve.attempt,outcome]).slice(0,20):null,"provider_nonacceptance");
    return true;
   });
   if(accepted)await this.tx(s,true,async db=>{
    const r=await this.run(db,s,c.run_id,true),ts=await this.tasks(db,s,r.id),t=ts.find(x=>x.seq===reserve.seq);
    if(!t||t.state!=="leased"||t.lease_token!==reserve.token)return;
    const es=await this.events(db,s,r.id),ev=es.find(e=>e.seq===t.seq&&e.attempt===reserve.attempt);
    if(!ev||["lost_ack","callback_only"].includes(reserve.scenario)){await this.change(db,s,r.id,t.seq,"uncertain");}
    else await this.change(db,s,r.id,t.seq,await this.terminalOutcome(db,s,r,t,ev));
    await this.touch(db,s,r);
   });
  }
  return this.detail(s,{run_id:c.run_id});
 }
}
