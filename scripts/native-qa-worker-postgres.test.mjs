import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(f,mods={}){const exports={};vm.runInNewContext(ts.transpileModule(readFileSync(new URL('../src/services/'+f+'.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText,{exports,Date,Buffer,process,Intl,require:p=>Object.hasOwn(mods,p)?mods[p]:require(p)});return exports;}
if(process.env.NATIVE_QA_LOCAL_PG==='1'){
 // Hard-coded local, disposable PostgreSQL only; never DATABASE_URL or production credentials.
 const {Pool}=require('pg'),pool=new Pool({host:'127.0.0.1',port:55445,database:'postgres',user:'qa',password:readFileSync('/tmp/lc-r45-pg/pw','utf8').trim(),max:12,connectionTimeoutMillis:3000});
 const schema='lc_r45_'+crypto.randomBytes(6).toString('hex');
 const setup=await pool.connect();
 await setup.query("DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF; IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; END $$");
 await setup.query('CREATE SCHEMA '+schema);await setup.query('SET search_path TO '+schema);
 await setup.query("CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active')");
 for(const f of ['native-campaign-planning','native-campaign-strategy','native-campaign-audience','native-campaign-sandbox','native-campaign-sandbox-status','native-campaign-sandbox-gates','native-automation-drafts','native-shared-quota','native-qa-worker'])await setup.query(readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
 await setup.query("INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true),('owner','b',true);INSERT INTO native_automation_draft_pilot_brands VALUES('owner','a',true);INSERT INTO native_qa_quota_pilot VALUES('owner','a',1,true),('owner','b',10,true);INSERT INTO native_qa_worker_pilot VALUES('owner','a',true),('owner','b',true)");
 const pgVersion=(await setup.query('SELECT version()')).rows[0].version;assert.match(pgVersion,/PostgreSQL 16/);setup.release();
 let hook=null,backendIds=new Set();
 const db={getPool:()=>({getConnection:async()=>{
  const c=await pool.connect();await c.query('SET search_path TO '+schema);backendIds.add((await c.query('SELECT pg_backend_pid() AS id')).rows[0].id);
  let touched='';
  return {query:async(sql,args=[])=>{
   let n=0;const r=await c.query(sql.replace(/\?/g,()=>'$'+(++n)),args);
   if(sql.startsWith("UPDATE native_qa_worker_jobs SET state='claimed'"))touched='claim';
   if(sql.startsWith('INSERT INTO native_campaign_sandbox_commands')&&args[5]==='process')touched='reserve';
   if(sql.startsWith('INSERT INTO native_campaign_sandbox_provider_events'))touched='accept';
   if(sql==='COMMIT'&&hook?.stage===touched){const h=hook;hook=null;await h.run();}
   return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.rowCount}];
  },release:()=>c.release()};
 }})};
 const err=load('nativeOrderOperations',{'../config/database':db,'./productVolumePricing':{}}),base={'../config/database':db,'./nativeOrderOperations':err},quota=load('nativeSharedQuota',base),planning=load('nativeCampaignPlanning',base),status=load('nativeCampaignSandboxStatus'),sandbox=load('nativeCampaignSandbox',{...base,'./nativeSharedQuota':quota,'./nativeCampaignPlanning':planning,'./nativeCampaignSandboxStatus':status}),worker=load('nativeQaWorker',{...base,'./nativeSharedQuota':quota,'./nativeCampaignSandbox':sandbox}),drafts=load('nativeAutomationDrafts',{...base,'./automationMatchLogic':load('automationMatchLogic')});
 const planner=new planning.NativeCampaignPlanning(),queue=new sandbox.NativeCampaignSandbox(),q=new quota.NativeSharedQuota(),w1=new worker.NativeQaWorker(),w2=new worker.NativeQaWorker(),ds=new drafts.NativeAutomationDrafts(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 for(const f of ['NATIVE_CAMPAIGN_PLANNING_ENABLED','NATIVE_CAMPAIGN_SANDBOX_ENABLED','NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED','NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED','NATIVE_AUTOMATION_DRAFTS_ENABLED','NATIVE_SHARED_QUOTA_ENABLED','NATIVE_QA_WORKER_ENABLED'])process.env[f]='true';
 let n=0;const id=()=> (++n).toString(16).padStart(32,'0');
 const sql=async(text,args=[])=>{const c=await pool.connect();try{await c.query('SET search_path TO '+schema);return (await c.query(text,args)).rows;}finally{c.release();}};
 const strategy={segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:2,daily_cap:2};
 const blocks=[{id:'a'.repeat(32),channel:'whatsapp',actionType:'text',content:'QA',config:{options:[]}},{id:'b'.repeat(32),channel:'whatsapp',actionType:'text',content:'QA 2',config:{options:[]}}];
 const apply=async(s,r,action,scenario=null,actor=null)=>(await queue.command(s,{run_id:r.id,operation_id:id(),revision:r.revision,action,scenario,actor})).run;
 const create=async(s)=>{const p=id();await planner.save(s,{id:p,operation_id:id(),version:0,title:'Campanha QA',goal:'QA',audience_note:'Fictício',archived:false,confirm:true,blocks,strategy});let r=(await queue.create(s,{plan_id:p,version:1,synthetic:true,confirm:true,integrated:true})).run;if(!r.gates.channel)r=await apply(s,r,'authorize_channel');r=await apply(s,r,'approve_review');if(r.gates.decisions[0].decision==='pending')r=await apply(s,r,'grant_consent',null,1);if(r.gates.decisions[1].decision==='pending')r=await apply(s,r,'grant_consent',null,2);return apply(s,r,'start');};
 const add=async(s,r,w=w1)=>{const op=id(),body={operation_id:op,run_id:r.id,revision:r.revision,confirm:true};await w.enqueue(s,body);return {op,body};};
 const read=(s,w=w1)=>w.report(s,{});
 const pulse=(s,w=w1,limit=1)=>w.pulse(s,{limit,confirm:true});
 const job=async(s,op)=>(await read(s)).jobs.find(x=>x.id===op);
 const expire=(op)=>sql("UPDATE native_qa_worker_jobs SET lease_until=clock_timestamp()-interval '1 second' WHERE id=$1 AND state='claimed'",[op]);
 const budget=async(s)=>(await q.report(s,{})).budget;
 test('two independent sessions race for last slot; one accepted, one quota-blocked',async()=>{
  let r1=await create(a),r2=await create(a);r1=(await queue.detail(a,{run_id:r1.id})).run;
  const j1=await add(a,r1),j2=await add(a,r2,w2);
  const tmp=await Promise.all([pool.connect(),pool.connect()]);const ids=await Promise.all(tmp.map(c=>c.query('SELECT pg_backend_pid() AS id')));assert.notEqual(ids[0].rows[0].id,ids[1].rows[0].id);tmp.forEach(c=>c.release());
  await Promise.all([pulse(a,w1),pulse(a,w2)]);
  const states=[(await job(a,j1.op)).state,(await job(a,j2.op)).state].sort();assert.deepEqual(states,['blocked','completed']);
  assert.equal((await budget(a)).consumed,1);assert.equal((await budget(a)).available,0);
  const e=await sql("SELECT count(*)::int n FROM native_campaign_sandbox_provider_events WHERE brand_id='a'");assert.equal(e[0].n,1);assert.ok(backendIds.size>=2);
  assert.equal((await read(b)).jobs.length,0);
 });
 test('claim commit lost before command; restart reclaims same id, no duplicate, exact enqueue replay',async()=>{
  const r=await create(b),j=await add(b,r);
  hook={stage:'claim',run:async()=>{throw Error('process stopped after claim commit');}};
  await assert.rejects(pulse(b,w1),/process stopped/);assert.equal((await job(b,j.op)).state,'claimed');
  await expire(j.op);await pulse(b,w2);
  assert.equal((await job(b,j.op)).state,'completed');assert.equal((await job(b,j.op)).claims,2);
  await w1.enqueue(b,j.body);assert.equal((await job(b,j.op)).claims,2);
  const x=await sql("SELECT count(*)::int n FROM native_campaign_sandbox_commands WHERE brand_id='b' AND operation_id=$1",[j.op]);assert.equal(x[0].n,1);
 });
 test('acceptance commit lost; recovery reconciles original receipt without another attempt',async()=>{
  const r=await create(b),j=await add(b,r);
  hook={stage:'accept',run:async()=>{throw Error('process stopped after provider commit');}};
  await pulse(b,w1);const out=await job(b,j.op);assert.equal(out.state,'completed');assert.equal(out.reason,'receipt_confirmed');
  const q2=await queue.detail(b,{run_id:r.id});assert.equal(q2.run.events.length,1);assert.equal(q2.run.tasks[0].attempts,1);assert.equal(q2.run.tasks[0].state,'confirmed');
  await pulse(b,w2);assert.equal((await job(b,j.op)).claims,1);
 });
 test('reserve commit lost before known provider result: hold remains uncertain, no replay or release',async()=>{
  const r=await create(b),j=await add(b,r);
  hook={stage:'reserve',run:async()=>{throw Error('process stopped after reservation commit');}};
  await pulse(b,w1);assert.equal((await job(b,j.op)).state,'uncertain');
  const before=await budget(b);assert.equal(before.held,1);
  await pulse(b,w2);assert.equal((await job(b,j.op)).state,'uncertain');assert.equal((await budget(b)).held,1);
  const detail=await queue.detail(b,{run_id:r.id});assert.equal(detail.run.events.length,0);assert.equal(detail.run.tasks[0].attempts,1);
 });
 test('cancel before command prevents old worker; cancel after reservation fences fake provider',async()=>{
  let r=await create(b),j=await add(b,r);
  hook={stage:'claim',run:async()=>{await w2.cancel(b,{operation_id:j.op,confirm:true});}};
  await pulse(b,w1);assert.equal((await job(b,j.op)).state,'cancelled');assert.equal((await queue.detail(b,{run_id:r.id})).run.events.length,0);
  r=await create(b);j=await add(b,r);
  hook={stage:'reserve',run:async()=>{await w2.cancel(b,{operation_id:j.op,confirm:true});}};
  await pulse(b,w1);assert.equal((await job(b,j.op)).state,'uncertain');assert.equal((await queue.detail(b,{run_id:r.id})).run.events.length,0);
  await assert.rejects(w2.cancel(a,{operation_id:j.op,confirm:true}),e=>e.code==='qa_worker_not_found');
 });
 test('campaign/manual automation race uses same real quota lock and cannot exceed available',async()=>{
  const draft=id();const definition={title:'Retorno QA',description:'Fictício',trigger:{kind:'event',platform:'whatsapp',event:'dm_recebida',keywords:[],keyword_mode:'any'},conditions:{consent_required:true,exclude_opt_out:true,review_required:true,lead_status:'any',required_tag:''},pipeline:[{id:'d'.repeat(32),type:'enviar_dm_wa',content:'QA',subject:'',delay_seconds:0,target:'event_actor'}],limits:{per_actor:1,cooldown_seconds:3600,per_hour:10,per_day:50,window_seconds:86400,hours:null},priority:25,archived:false};
  await ds.save(a,{id:draft,operation_id:id(),version:0,definition,confirm:true});
  // Increase artificial QA cap by 1 for this independent trial, never a live allowance.
  await sql("UPDATE native_qa_quota_pilot SET capacity=2 WHERE brand_id='a'");
  const r=await create(a),j=await add(a,r);
  const manual={operation_id:id(),draft_id:draft,version:1,action:'reserve',confirm:true};
  const outcomes=await Promise.allSettled([pulse(a,w1),q.command(a,manual)]);assert.equal(outcomes[0].status,'fulfilled');
  const current=await budget(a);assert.equal(current.available,0);assert.equal(current.campaign+current.automation,2);
  if(outcomes[1].status==='fulfilled')assert.equal((await job(a,j.op)).reason,'quota_exhausted');else {assert.equal(outcomes[1].reason.code,'qa_quota_exhausted');assert.equal((await job(a,j.op)).state,'completed');}
 });
 test('flag disabled blocks pulses, exact owner/brand and history, no alternative dispatch',async()=>{
  process.env.NATIVE_QA_WORKER_ENABLED='false';await assert.rejects(pulse(b,w1),e=>e.code==='qa_worker_disabled');
  assert.equal((await read(b)).enabled,false);assert.equal((await read(b)).dispatch_enabled,false);
  await assert.rejects(w1.report({userId:'other',brandId:'a'},{}),e=>e.code==='brand_scope_required');
  console.log('REAL_POSTGRES_16',pgVersion,'independent_backend_pids',backendIds.size);
 });
 test.after(async()=>{await sql('DROP SCHEMA '+schema+' CASCADE');await pool.end();});
}else test('isolated real PostgreSQL worker suite requires NATIVE_QA_LOCAL_PG=1',{skip:true},()=>{});
