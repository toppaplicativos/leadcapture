import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){
 const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
 vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:p==="./nativeSharedQuota"?load("../src/services/nativeSharedQuota.ts",modules):require(p)});return exports;
}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 let afterReserve=null,afterAccept=null,reserved=false,accepted=false;
 const query=async(sql,args=[])=>{
  let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);
  if(sql.startsWith('INSERT INTO native_campaign_sandbox_commands')&&args[5]==='process'&&afterReserve)reserved=true;
  if(sql.startsWith('INSERT INTO native_campaign_sandbox_provider_events')&&afterAccept)accepted=true;
  if(sql==='COMMIT'&&reserved){reserved=false;const cb=afterReserve;afterReserve=null;await cb();}
  if(sql==='COMMIT'&&accepted){accepted=false;const cb=afterAccept;afterAccept=null;await cb();}
  return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];
 };
 const db={getPool:()=>({getConnection:async()=>({query,release:()=>{}})})},err=load('../src/services/nativeOrderOperations.ts',{'./productVolumePricing':{},'../config/database':db}),
 planning=load('../src/services/nativeCampaignPlanning.ts',{'../config/database':db,'./nativeOrderOperations':err}),
 status=load('../src/services/nativeCampaignSandboxStatus.ts'),
 mod=load('../src/services/nativeCampaignSandbox.ts',{'./nativeCampaignSandboxStatus':status,'../config/database':db,'./nativeOrderOperations':err,'./nativeCampaignPlanning':planning});
 const planner=new planning.NativeCampaignPlanning(),svc=new mod.NativeCampaignSandbox(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'},foreign={userId:'other',brandId:'c'};
 const install=async f=>pg.exec(readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
 await pg.exec("CREATE ROLE anon;CREATE ROLE authenticated;CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active');");
 for(const f of ['native-campaign-planning','native-campaign-strategy','native-campaign-audience','native-campaign-sandbox','native-campaign-sandbox-status'])await install(f);
 await pg.exec("INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true),('owner','b',true),('other','c',true)");
 process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED=process.env.NATIVE_CAMPAIGN_SANDBOX_ENABLED=process.env.NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED='true';
 let num=0;const id=()=> (++num).toString(16).padStart(32,'0');
 const blocks=[{id:'a'.repeat(32),channel:'whatsapp',actionType:'text',content:'QA text',config:{options:[]}},{id:'b'.repeat(32),channel:'whatsapp',actionType:'buttons',content:'QA buttons',config:{options:['Sim']}}];
 const strategy={segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:2,daily_cap:2};
 const save=(s,p,version=0,archived=false)=>planner.save(s,{id:p,version,operation_id:id(),title:'QA integrated',goal:'QA',audience_note:'Fake cohort only',archived,confirm:true,blocks,strategy});
 const read=async(s,r)=>(await svc.detail(s,{run_id:r.id})).run;
 const create=async(s,p,version=1,integrated=true)=>(await svc.create(s,{plan_id:p,version,synthetic:true,confirm:true,...(integrated?{integrated:true}:{})})).run;
 const apply=async(s,r,action,actor=null,scenario=null)=>(await svc.command(s,{run_id:r.id,operation_id:id(),revision:r.revision,action,actor,scenario})).run;
 const newRun=async(s)=>{const p=id();await save(s,p);return create(s,p);};
 const expectNoAttempt=async(s,r,reason)=>{
  assert.equal(r.tasks[0].attempts,0);assert.equal(r.events.length,0);assert.equal(r.gate_last_block,reason);
  assert.equal((await svc.statusDetail(s,{run_id:r.id})).attempts.length,0);
 };
 let first,second,legacy;
 test('opt-in, schema/flag gates, legacy isolation, and three independent controls',async()=>{
  const p=id();await save(a,p);
  await assert.rejects(create(a,p),e=>e.code==='sandbox_gate_unavailable');
  await install('native-campaign-sandbox-gates');
  await assert.rejects(create(a,p),e=>e.code==='sandbox_gate_unavailable');
  process.env.NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED='true';
  first=await create(a,p);assert.equal(first.integrated,true);assert.equal(first.gates.channel,false);assert.equal(first.gates.review,false);assert.deepEqual(Array.from(first.gates.decisions,x=>x.decision),['pending','pending']);
  assert.ok(first.actors.every(x=>!x.consent));assert.equal(first.events.length,0);
  await assert.rejects(create(a,p,1,false),e=>e.code==='revision_conflict');
  await assert.rejects(apply(a,first,'start'),e=>e.code==='sandbox_gate_channel');
  first=await apply(a,first,'authorize_channel');
  await assert.rejects(apply(a,first,'start'),e=>e.code==='sandbox_gate_review');
  first=await apply(a,first,'approve_review');assert.ok(first.gates.review);
  await assert.rejects(apply(a,first,'start'),e=>e.code==='sandbox_gate_consent');
  first=await apply(a,first,'grant_consent',1);assert.ok(first.gates.review);assert.equal(first.gates.decisions[0].decision,'granted');
  first=await apply(a,first,'grant_consent',2);
  const lp=id();await save(a,lp);legacy=await create(a,lp,1,false);assert.equal(legacy.integrated,false);assert.equal(legacy.gates,null);
  await assert.rejects(apply(a,legacy,'authorize_channel'),e=>e.code==='sandbox_gate_unavailable');
  first=await apply(a,first,'start');
  first=await apply(a,first,'process',null,'normal');assert.equal(first.events.length,1);assert.equal(first.tasks[0].attempts,1);assert.equal(first.tasks[0].state,'confirmed');
  first=await apply(a,first,'pause');
 });
 test('shared channel revision change in reservation gap blocks provider; new review required',async()=>{
  second=await newRun(a);assert.equal(second.gates.channel,true);assert.equal(second.gates.review,false);assert.ok(second.actors.every(x=>x.consent));
  second=await apply(a,second,'approve_review');second=await apply(a,second,'start');
  afterReserve=async()=>{first=await apply(a,await read(a,first),'revoke_channel');};
  second=await apply(a,second,'process',null,'normal');
  await expectNoAttempt(a,second,'channel_blocked');assert.equal(second.state,'paused');assert.equal(second.tasks[0].state,'queued');
  second=await apply(a,second,'authorize_channel');assert.equal(second.gates.review,false);await assert.rejects(apply(a,second,'start'),e=>e.code==='sandbox_gate_review');
  second=await apply(a,second,'approve_review');assert.ok(second.gates.review);
  assert.equal((await pg.query("SELECT count(*)::int n FROM native_campaign_sandbox_gate_reviews WHERE run_id=$1",[second.id])).rows[0].n,2);
 });
 test('new authorization and approval cannot silently adopt an earlier reserved attempt',async()=>{
  let r=await newRun(a);r=await apply(a,r,'approve_review');r=await apply(a,r,'start');
  afterReserve=async()=>{
   let current=await read(a,r);
   current=await apply(a,current,'revoke_channel');
   current=await apply(a,current,'authorize_channel');
   current=await apply(a,current,'approve_review');
   // An operator may explicitly resume, but the old leased step is still bound to the old authorization.
   current=await apply(a,current,'start');
  };
  r=await apply(a,r,'process',null,'normal');await expectNoAttempt(a,r,'authorization_changed');
  assert.equal(r.state,'paused');assert.equal(r.gates.review,true);assert.equal(r.tasks[0].state,'queued');
 });
 test('exact plan revision changes between reservation and provider, old review fails but subject permission stays',async()=>{
  let r=await newRun(a);r=await apply(a,r,'approve_review');r=await apply(a,r,'start');
  afterReserve=async()=>save(a,r.plan_id,1);
  r=await apply(a,r,'process',null,'normal');await expectNoAttempt(a,r,'source_changed');assert.equal(r.source_current,false);assert.equal(r.gates.review,false);
  const newer=await create(a,r.plan_id,2);assert.equal(newer.gates.review,false);assert.ok(newer.actors.every(x=>x.consent));
 });
 test('shared suppression after lease, including stopped and archived campaign, blocks both and new revisions',async()=>{
  let r=await newRun(a);r=await apply(a,r,'approve_review');r=await apply(a,r,'start');
  first=await read(a,first);first=await apply(a,first,'stop');await save(a,first.plan_id,1,true);
  afterReserve=async()=>{first=await apply(a,await read(a,first),'withdraw',1);};
  r=await apply(a,r,'process',null,'normal');await expectNoAttempt(a,r,'consent_withdrawn');
  assert.equal(r.tasks[0].state,'blocked');assert.equal(r.tasks[1].state,'blocked');
  assert.equal(first.events.length,1);assert.equal(first.state,'stopped');assert.equal(first.gates.decisions[0].decision,'withdrawn');
  second=await read(a,second);assert.equal(second.tasks[0].state,'blocked');assert.equal(second.tasks[1].state,'blocked');
  const fresh=await newRun(a);assert.equal(fresh.tasks[0].state,'blocked');assert.equal(fresh.gates.decisions[0].decision,'withdrawn');await assert.rejects(apply(a,fresh,'grant_consent',1),e=>e.code==='sandbox_gate_state');
  legacy=await read(a,legacy);assert.ok(legacy.actors.every(x=>x.consent));assert.equal(legacy.gates,null);
 });
 test('acceptance first, then withdrawal and lost ACK: historical receipt only; other tenants unaffected',async()=>{
  let r=await newRun(b),peer=await newRun(b);
  assert.equal(r.gates.decisions[0].decision,'pending');
  r=await apply(b,r,'authorize_channel');r=await apply(b,r,'approve_review');r=await apply(b,r,'grant_consent',1);r=await apply(b,r,'start');
  afterAccept=async()=>{peer=await apply(b,await read(b,peer),'withdraw',1);throw Error('lost ACK');};
  await assert.rejects(apply(b,r,'process',null,'normal'),/lost ACK/);
  r=await read(b,r);assert.equal(r.events.length,1);assert.equal(r.tasks[0].state,'leased');assert.equal(r.tasks[1].state,'blocked');
  assert.equal(r.gates.decisions[0].decision,'withdrawn');
  r=await apply(b,r,'reconcile');assert.equal(r.tasks[0].state,'confirmed');assert.equal(r.events.length,1);
  await assert.rejects(apply(b,r,'process',null,'normal'),e=>e.code==='sandbox_gate_consent');
  await assert.rejects(svc.detail(foreign,{run_id:r.id}),e=>e.code==='sandbox_not_found');
  const f=await newRun(foreign);assert.equal(f.gates.channel,false);assert.ok(f.gates.decisions.every(x=>x.decision==='pending'));
  assert.equal((await pg.query('SELECT count(*)::int n FROM native_campaign_marketing_proofs')).rows[0].n,0);
 });
 test('disabled flag cannot degrade integrated run to legacy processing',async()=>{
  let r=await newRun(a);r=await apply(a,r,'approve_review');r=await apply(a,r,'start');
  process.env.NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED='false';
  try{
   r=await read(a,r);assert.equal(r.integrated,true);assert.equal(r.gates.active,false);assert.equal(r.gates.reason,'gate_unavailable');
   await assert.rejects(apply(a,r,'process',null,'normal'),e=>e.code==='sandbox_gate_unavailable');
   assert.equal((await read(a,r)).events.length,0);
  }finally{process.env.NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED='true';}
 });
 test.after(()=>{for(const k of ['PLANNING','SANDBOX','SANDBOX_STATUS','SANDBOX_GATES'])delete process.env['NATIVE_CAMPAIGN_'+k+'_ENABLED'];return pg.close();});
}
