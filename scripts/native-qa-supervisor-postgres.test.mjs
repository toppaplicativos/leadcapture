import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
import {fork} from 'node:child_process';
import {once} from 'node:events';
import {setTimeout as sleep} from 'node:timers/promises';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(f,mods={}){const exports={};vm.runInNewContext(ts.transpileModule(readFileSync(new URL('../src/services/'+f+'.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText,{exports,Date,Buffer,process,Intl,setTimeout,clearTimeout,require:p=>Object.hasOwn(mods,p)?mods[p]:require(p)});return exports;}
if(process.env.NATIVE_QA_LOCAL_PG==='1'){
 // Hard-coded local, disposable PostgreSQL only; never DATABASE_URL or production credentials.
 const {Pool}=require('pg'),pool=new Pool({host:'127.0.0.1',port:55445,database:'postgres',user:'qa',password:readFileSync('/tmp/lc-r45-pg/pw','utf8').trim(),max:12,connectionTimeoutMillis:3000});
 const schema='lc_r46_'+crypto.randomBytes(6).toString('hex');
 const setup=await pool.connect();
 await setup.query("DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF; IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; END $$");
 await setup.query('CREATE SCHEMA '+schema);await setup.query('SET search_path TO '+schema);
 await setup.query("CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active')");
 for(const f of ['native-campaign-planning','native-campaign-strategy','native-campaign-audience','native-campaign-sandbox','native-campaign-sandbox-status','native-campaign-sandbox-gates','native-automation-drafts','native-shared-quota','native-qa-worker','native-qa-supervisor'])await setup.query(readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
 await setup.query("INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true),('owner','b',true);INSERT INTO native_automation_draft_pilot_brands VALUES('owner','a',true);INSERT INTO native_qa_quota_pilot VALUES('owner','a',1,true),('owner','b',10,true);INSERT INTO native_qa_worker_pilot VALUES('owner','a',true),('owner','b',true);INSERT INTO native_qa_supervisors(user_id,brand_id,enabled) VALUES('owner','a',true),('owner','b',true);UPDATE native_qa_quota_pilot SET capacity=20");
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
 const supervisor=load('nativeQaSupervisor',{...base,'./nativeSharedQuota':quota,'./nativeQaWorker':worker}),sup=new supervisor.NativeQaSupervisor();
 const planner=new planning.NativeCampaignPlanning(),queue=new sandbox.NativeCampaignSandbox(),q=new quota.NativeSharedQuota(),w1=new worker.NativeQaWorker(),w2=new worker.NativeQaWorker(),ds=new drafts.NativeAutomationDrafts(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 for(const f of ['NATIVE_CAMPAIGN_PLANNING_ENABLED','NATIVE_CAMPAIGN_SANDBOX_ENABLED','NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED','NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED','NATIVE_AUTOMATION_DRAFTS_ENABLED','NATIVE_SHARED_QUOTA_ENABLED','NATIVE_QA_WORKER_ENABLED','NATIVE_QA_SUPERVISOR_ENABLED'])process.env[f]='true';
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

 const children=new Set();
 const inspect=async(s)=>(await read(s)).supervision;
 const control=async(s,action,body=null)=>sup.control(s,body??{action,revision:(await inspect(s)).revision,operation_id:id(),confirm:true});
 const until=async(fn,timeout=45000)=>{const start=Date.now();while(Date.now()-start<timeout){const x=await fn();if(x)return x;await sleep(200);}throw Error('condition timeout');};
 function child(s,hold=''){
  const p=fork(new URL('./native-qa-supervisor-local.mjs',import.meta.url),[],{env:{...process.env,LC_QA_SCHEMA:schema,LC_QA_USER:s.userId,LC_QA_BRAND:s.brandId,LC_QA_TEST_HOLD:hold},stdio:['ignore','ignore','inherit','ipc']});
  children.add(p);const stages=new Set();p.on('message',m=>stages.add(m.stage));p.on('exit',()=>children.delete(p));
  return {p,wait:stage=>until(()=>stages.has(stage),10000)};
 }
 async function kill(c,signal='SIGKILL'){const exited=once(c.p,'exit');c.p.kill(signal);await exited;}
 test('actual SIGKILL after claim commit, real lease expiry, restarted process uses identical operation', {timeout:60000},async()=>{
  const r=await create(a),j=await add(a,r),initial=await inspect(a);assert.equal(initial.desired,'stopped');
  const c=child(a,'claim');await c.wait('ready');await sleep(700);assert.equal((await job(a,j.op)).state,'queued');
  const body={action:'start',revision:initial.revision,operation_id:id(),confirm:true};await control(a,'start',body);await control(a,'start',body);
  await c.wait('claim');assert.equal((await job(a,j.op)).state,'claimed');const pid=c.p.pid;await kill(c);
  // No fixture clock advancement: allow both actual 15s supervisor and 30s job lease to expire.
  const restarted=child(a);await restarted.wait('ready');assert.notEqual(restarted.p.pid,pid);
  await until(async()=> (await job(a,j.op)).state==='completed',40000);
  const x=await job(a,j.op);assert.equal(x.claims,2);assert.equal((await budget(a)).consumed,1);
  assert.equal((await sql("SELECT count(*)::int n FROM native_campaign_sandbox_commands WHERE brand_id='a' AND operation_id=$1",[j.op]))[0].n,1);
  assert.equal((await inspect(a)).observed,'online');await control(a,'stop');await kill(restarted,'SIGTERM');
 });
 test('actual SIGKILL after fake acceptance COMMIT; new process reconciles original receipt', {timeout:30000},async()=>{
  const r=await create(a),j=await add(a,r);await control(a,'start');const c=child(a,'accept');await c.wait('accept');
  const consumed=(await budget(a)).consumed;assert.equal(consumed,2);await kill(c);
  // Same real DB, explicit fixture lease aging to avoid another 30s wait after the first above.
  await sql("UPDATE native_qa_supervisors SET leader_until=clock_timestamp()-interval '1 second' WHERE brand_id='a'");
  await expire(j.op);
  const restart=child(a);await restart.wait('ready');await until(async()=> (await job(a,j.op)).state==='completed');
  assert.equal((await budget(a)).consumed,consumed);assert.equal((await queue.detail(a,{run_id:r.id})).run.events.length,1);
  assert.equal((await job(a,j.op)).claims,1);await control(a,'stop');await kill(restart,'SIGTERM');
 });
 test('pause revokes live process before fake boundary, resume never retries unknown outcome, stop idle', {timeout:30000},async()=>{
  const r=await create(b),j=await add(b,r);await control(b,'start');const c=child(b,'reserve');await c.wait('reserve');
  await control(b,'pause');const p=await inspect(b);assert.equal(p.desired,'paused');assert.equal(p.observed,'paused');
  await assert.rejects(pulse(b,w1),e=>e.code==='qa_supervisor_fence');
  c.p.send({continue:true});await until(async()=> (await job(b,j.op)).state==='uncertain');
  const hold=(await budget(b)).held;assert.equal(hold,1);assert.equal((await queue.detail(b,{run_id:r.id})).run.events.length,0);
  await control(b,'resume');await until(async()=> (await inspect(b)).observed==='online');const before=(await job(b,j.op)).claims;
  await sleep(1400);assert.equal((await job(b,j.op)).claims,before);assert.equal((await budget(b)).held,1);
  await control(b,'stop');await sleep(700);assert.equal((await inspect(b)).observed,'stopped');await kill(c,'SIGTERM');
 });
 test('late exact receipt wakes a capped uncertain job after many ticks, wrong attempt does not',async()=>{
  const r=await create(b),operation=id();
  const pending=(await queue.command(b,{run_id:r.id,operation_id:operation,revision:r.revision,action:'process',scenario:'callback_only',actor:null})).run;
  await sql("INSERT INTO native_qa_worker_jobs(user_id,brand_id,id,run_id,run_revision,plan_version,title,state,claims,reason,updated_at) VALUES('owner','b',$1,$2,$3,$4,'Retorno QA','uncertain',50,'claim_limit',clock_timestamp()-interval '120 seconds')",[operation,r.id,r.revision,r.plan_version]);
  await control(b,'start');const f=await sup.acquire(b);assert.ok(f);
  for(let i=0;i<55;i++){assert.equal(await sup.heartbeat(b,f),true);await w1.supervisedPulse(b,f);}
  assert.equal((await job(b,operation)).claims,50);
  assert.equal((await sql("SELECT evidence_checks FROM native_qa_worker_jobs WHERE brand_id='b' AND id=$1",[operation]))[0].evidence_checks,0);
  const bad={run_id:r.id,operation_id:id(),revision:pending.revision,seq:1,attempt:2,status:'read',scenario:'valid'};await assert.rejects(queue.statusCommand(b,bad));
  await w1.supervisedPulse(b,f);assert.equal((await job(b,operation)).state,'uncertain');
  const cb={...bad,operation_id:id(),attempt:1};await queue.statusCommand(b,cb);await w1.supervisedPulse(b,f);
  assert.equal((await job(b,operation)).state,'completed');assert.equal((await job(b,operation)).claims,50);
  assert.equal((await sql("SELECT evidence_checks FROM native_qa_worker_jobs WHERE id=$1",[operation]))[0].evidence_checks,1);
  assert.equal((await queue.detail(b,{run_id:r.id})).run.events.length,1);
  await control(b,'stop');
 });
 test('two supervisors compete for leadership, epoch fenced, stale revision rejected, foreign scope denied',async()=>{
  await control(a,'start');const [x,y]=await Promise.all([sup.acquire(a),sup.acquire(a)]);assert.equal([x,y].filter(Boolean).length,1);
  const f=x??y;await control(a,'pause');assert.equal(await sup.heartbeat(a,f),false);await assert.rejects(w1.supervisedPulse(a,f),e=>e.code==='qa_supervisor_fence');
  const prev=(await inspect(a)).revision;await control(a,'resume');await assert.rejects(sup.control(a,{operation_id:id(),revision:prev,action:'pause',confirm:true}),e=>e.code==='revision_conflict');
  await assert.rejects(sup.control({userId:'other',brandId:'a'},{operation_id:id(),revision:1,action:'start',confirm:true}),e=>e.code==='brand_scope_required');
  await control(a,'stop');console.log('REAL_POSTGRES_16_SUPERVISOR',pgVersion,'backend_pids',backendIds.size);
 });
 test.after(async()=>{await Promise.all([...children].map(p=>kill({p}).catch(()=>{})));await sql('DROP SCHEMA '+schema+' CASCADE');await pool.end();});
}else test('isolated real PostgreSQL supervisor process suite requires NATIVE_QA_LOCAL_PG=1',{skip:true},()=>{});
