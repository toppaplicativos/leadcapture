import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(f,mods={}){const exports={};vm.runInNewContext(ts.transpileModule(readFileSync(new URL('../src/services/'+f+'.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText,{exports,Date,Buffer,process,Intl,require:p=>Object.hasOwn(mods,p)?mods[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 let clock=new Date('2027-01-01T02:59:59Z'),afterReserve=null,afterProvider=null,hook=null,loseCommit=false;
 const now=()=>new Date(clock);
 const query=async(sql,args=[])=>{
  let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);
  if(sql.startsWith('INSERT INTO native_campaign_sandbox_commands')&&args[5]==='process'&&afterReserve){hook=afterReserve;afterReserve=null;}
  if(sql.startsWith('INSERT INTO native_campaign_sandbox_provider_events')&&afterProvider){hook=afterProvider;afterProvider=null;}
  if(sql==='COMMIT'&&hook){const h=hook;hook=null;await h();}
  if(sql==='COMMIT'&&loseCommit){loseCommit=false;throw Error('lost commit response');}
  return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];
 };
 const db={getPool:()=>({getConnection:async()=>({query,release:()=>{}})})},err=load('nativeOrderOperations',{'../config/database':db,'./productVolumePricing':{}}),base={'../config/database':db,'./nativeOrderOperations':err},quota=load('nativeSharedQuota',base),planning=load('nativeCampaignPlanning',base),status=load('nativeCampaignSandboxStatus'),sandbox=load('nativeCampaignSandbox',{...base,'./nativeSharedQuota':quota,'./nativeCampaignPlanning':planning,'./nativeCampaignSandboxStatus':status}),drafts=load('nativeAutomationDrafts',{...base,'./automationMatchLogic':load('automationMatchLogic')});
 const plan=new planning.NativeCampaignPlanning(),svc=new sandbox.NativeCampaignSandbox(db.getPool,now),qs=new quota.NativeSharedQuota(db.getPool,now),ds=new drafts.NativeAutomationDrafts(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 await pg.exec("CREATE ROLE anon;CREATE ROLE authenticated;CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active')");
 for(const f of ['native-campaign-planning','native-campaign-strategy','native-campaign-audience','native-campaign-sandbox','native-campaign-sandbox-status','native-campaign-sandbox-gates','native-automation-drafts','native-shared-quota'])await pg.exec(readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true),('owner','b',true); INSERT INTO native_automation_draft_pilot_brands VALUES('owner','a',true),('owner','b',true);INSERT INTO native_qa_quota_pilot VALUES('owner','a',3,true),('owner','b',3,true)");
 for(const f of ['NATIVE_CAMPAIGN_PLANNING_ENABLED','NATIVE_CAMPAIGN_SANDBOX_ENABLED','NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED','NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED','NATIVE_AUTOMATION_DRAFTS_ENABLED','NATIVE_SHARED_QUOTA_ENABLED'])process.env[f]='true';
 let counter=0;const id=()=> (++counter).toString(16).padStart(32,'0');
 const strategy={segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:2,daily_cap:2};
 const blocks=[{id:'a'.repeat(32),channel:'whatsapp',actionType:'text',content:'QA',config:{options:[]}},{id:'b'.repeat(32),channel:'whatsapp',actionType:'text',content:'QA 2',config:{options:[]}}];
 const definition={title:'Retorno QA',description:'Fictício',trigger:{kind:'event',platform:'whatsapp',event:'dm_recebida',keywords:[],keyword_mode:'any'},conditions:{consent_required:true,exclude_opt_out:true,review_required:true,lead_status:'any',required_tag:''},pipeline:[{id:'d'.repeat(32),type:'enviar_dm_wa',content:'QA',subject:'',delay_seconds:0,target:'event_actor'}],limits:{per_actor:1,cooldown_seconds:3600,per_hour:10,per_day:50,window_seconds:86400,hours:null},priority:25,archived:false};
 const makeDraft=async(s)=>{const draft=id();await ds.save(s,{id:draft,operation_id:id(),version:0,definition,confirm:true});return draft;};
 const apply=async(s,r,action,scenario=null,actor=null)=>(await svc.command(s,{run_id:r.id,operation_id:id(),revision:r.revision,action,scenario,actor})).run;
 const read=async(s,r)=>(await svc.detail(s,{run_id:r.id})).run;
 const create=async(s)=>{const p=id();await plan.save(s,{id:p,operation_id:id(),version:0,title:'Campanha QA',goal:'QA',audience_note:'Fictício',archived:false,confirm:true,blocks,strategy});let r=(await svc.create(s,{plan_id:p,version:1,synthetic:true,confirm:true,integrated:true})).run;if(!r.gates.channel)r=await apply(s,r,'authorize_channel');r=await apply(s,r,'approve_review');if(r.gates.decisions[0].decision==='pending')r=await apply(s,r,'grant_consent',null,1);if(r.gates.decisions[1].decision==='pending')r=await apply(s,r,'grant_consent',null,2);return apply(s,r,'start');};
 const body=(draft,op=id(),action='reserve',version=1)=>({draft_id:draft,operation_id:op,action,version,confirm:true});
 const report=async(s=a)=>(await qs.report(s,{})).budget;
 const cmd=(s,x,action)=>qs.command(s,{...x,action});
 const count=(period,state)=>pg.query("SELECT count(*)::int n FROM native_qa_quota_reservations WHERE brand_id='a' AND period=$1 AND state=$2",[period,state]).then(r=>r.rows[0].n);
 let c1,c2,draft,hold;
 test('one artificial account budget, last slot contention across two queues and an exact saved draft',async()=>{
  assert.equal(quota.quotaPeriod(clock),'2026-12');draft=await makeDraft(a);c1=await create(a);c2=await create(a);
  c1=await read(a,c1);c1=await apply(a,c1,'process','normal');
  hold=body(draft);await qs.command(a,hold);
  c2=await read(a,c2);
  afterReserve=async()=>{await assert.rejects(qs.command(a,body(draft)),e=>e.code==='qa_quota_exhausted');};
  c2=await apply(a,c2,'process','lost_ack');
  const r=await report();assert.equal(r.capacity,3);assert.equal(r.available,0);assert.equal(r.campaign,2);assert.equal(r.automation,1);assert.equal(r.consumed,2);assert.equal(r.held,1);
  assert.equal(c2.tasks[0].state,'uncertain');
  await assert.rejects(apply(a,c1,'process','normal'),e=>e.code==='qa_quota_exhausted');
  assert.equal((await read(a,c1)).tasks[1].attempts,0);
  assert.equal((await report(b)).available,3);
 });
 test('month boundary releases only proven unused holds, late receipt reconciles old month once',async()=>{
  clock=new Date('2027-01-01T03:00:00Z');assert.equal(quota.quotaPeriod(clock),'2027-01');
  assert.equal((await report()).available,3);assert.equal((await report()).prior_pending,1);
  const x=await cmd(a,hold,'accept');assert.equal(x.reservations.find(r=>r.operation_id===hold.operation_id).state,'released');
  c2=await apply(a,c2,'reconcile');assert.equal(c2.tasks[0].state,'confirmed');assert.equal(await count('2026-12','consumed'),2);
  assert.equal(await count('2026-12','released'),1);assert.equal((await report()).available,3);
  await assert.rejects(cmd(a,hold,'accept'),e=>e.code==='quota_pending_confirmation');
 });
 test('campaign lease crossing midnight before boundary is released, no provider receipt, requires fresh reservation',async()=>{
  clock=new Date('2027-01-31T02:59:59Z');let r=await create(b);
  clock=new Date('2027-02-01T02:59:59Z');
  afterReserve=async()=>{clock=new Date('2027-02-01T03:00:00Z');};
  r=await apply(b,r,'process','normal');assert.equal(r.tasks[0].attempts,0);assert.equal(r.events.length,0);assert.equal(r.state,'paused');assert.equal(r.gate_last_block,'budget_period_changed');assert.equal((await report(b)).available,3);
  r=await apply(b,r,'start');r=await apply(b,r,'process','normal');assert.equal(r.events.length,1);assert.equal((await report(b)).consumed,1);
 });
 test('callback-only prior period uncertainty is not released, matching callback consumes old bucket without a second debit',async()=>{
  clock=new Date('2027-02-01T02:59:59Z');let r=await create(a);
  r=await apply(a,r,'process','callback_only');assert.equal(r.tasks[0].state,'uncertain');assert.equal((await report()).uncertain,1);
  clock=new Date('2027-02-01T03:00:00Z');assert.equal((await report()).prior_pending,1);
  const cb={run_id:r.id,operation_id:id(),revision:r.revision,seq:1,attempt:1,status:'read',scenario:'valid'};
  let v=await svc.statusCommand(a,cb);assert.equal(v.counts.accepted,1);v=await svc.statusCommand(a,cb);assert.equal(v.counts.accepted,1);
  assert.equal(await count('2027-01','consumed'),1);assert.equal((await report()).available,3);
 });
 test('durable manual reserve and accept exact replay, conflict, withdrawal/revision gates and ambiguity',async()=>{
  const x=body(draft);loseCommit=true;await assert.rejects(qs.command(a,x),/lost commit response/);
  await qs.command(a,x);assert.equal((await report()).held,1);await assert.rejects(qs.command(a,{...x,version:2}),e=>e.code==='idempotency_conflict');
  const r=await cmd(a,x,'accept');const receipt=r.reservations.find(y=>y.operation_id===x.operation_id).receipt;
  assert.ok(receipt);assert.equal((await cmd(a,x,'accept')).reservations.find(y=>y.operation_id===x.operation_id).receipt,receipt);
  const y=body(draft);await qs.command(a,y);await cmd(a,y,'uncertain');await assert.rejects(cmd(a,y,'release'),e=>e.code==='quota_pending_confirmation');await assert.rejects(cmd(a,y,'accept'),e=>e.code==='quota_pending_confirmation');
  const z=body(draft);await qs.command(a,z);
  await ds.save(a,{id:draft,operation_id:id(),version:1,definition:{...definition,title:'Nova revisão QA'},confirm:true});
  assert.equal((await cmd(a,z,'accept')).reservations.find(y=>y.operation_id===z.operation_id).state,'released');
  await assert.rejects(qs.command(a,body(draft)),e=>e.code==='qa_quota_review_required');
  assert.equal((await report()).available,1);
 });
 test('disabled flag cannot bypass previously enrolled brand; isolated negative acceptance restores capacity',async()=>{
  let r=await create(a);process.env.NATIVE_SHARED_QUOTA_ENABLED='false';
  await assert.rejects(apply(a,r,'process','normal'),e=>e.code==='qa_quota_unavailable');assert.equal((await read(a,r)).events.length,0);
  process.env.NATIVE_SHARED_QUOTA_ENABLED='true';r=await apply(a,r,'process','not_accepted');assert.equal(r.tasks[0].state,'failed');assert.equal((await report()).available,1);
  await assert.rejects(qs.command(b,body(draft)),e=>e.code==='qa_quota_review_required');
  assert.equal((await report(b)).consumed,1);
  assert.equal((await qs.report(a,{})).dispatch_enabled,false);
 });
 test('shared withdrawal before the manual fake boundary releases reservation and blocks another one',async()=>{
  const x=body(draft,id(),'reserve',2);await qs.command(a,x);
  let r=await create(a);r=await apply(a,r,'withdraw',null,1);
  const result=await cmd(a,x,'accept'),entry=result.reservations.find(y=>y.operation_id===x.operation_id);
  assert.equal(entry.state,'released');assert.equal(entry.release_reason,'authorization_changed');assert.equal(entry.receipt,null);
  await assert.rejects(qs.command(a,body(draft,id(),'reserve',2)),e=>e.code==='qa_quota_review_required');
  assert.equal((await report()).available,1);
 });
 test.after(()=>pg.close());
}else test('PGlite required for shared quota integration',{skip:true},()=>{});
