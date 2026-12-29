import test from 'node:test';import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:p==="./nativeSharedQuota"?load("../src/services/nativeSharedQuota.ts",modules):require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 let afterReserve=null,reservation=false,crashAfterAccept=false,acceptance=false;
 const runQuery=async(sql,args=[])=>{
  let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);
  if(sql.startsWith('INSERT INTO native_campaign_sandbox_commands')&&args[5]==='process'&&afterReserve)reservation=true;
  if(sql.startsWith('INSERT INTO native_campaign_sandbox_provider_events')&&crashAfterAccept)acceptance=true;
  if(sql==='COMMIT'&&reservation&&afterReserve){reservation=false;const cb=afterReserve;afterReserve=null;await cb();}
  if(sql==='COMMIT'&&acceptance&&crashAfterAccept){acceptance=false;crashAfterAccept=false;throw Error('simulated process crash after fake acceptance committed');}
  return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];
 };
 const db={getPool:()=>({getConnection:async()=>({query:runQuery,release:()=>{}})})};
 const err=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const planning=load('../src/services/nativeCampaignPlanning.ts',{'../config/database':db,'./nativeOrderOperations':err});
 const status=load('../src/services/nativeCampaignSandboxStatus.ts');
 const mod=load('../src/services/nativeCampaignSandbox.ts',{'./nativeCampaignSandboxStatus':status,'../config/database':db,'./nativeOrderOperations':err,'./nativeCampaignPlanning':planning});
 const consentLab=load('../src/services/nativeCampaignConsentLab.ts',{'../config/database':db,'./nativeOrderOperations':err,'./nativeCampaignPlanning':planning});
 const svc=new mod.NativeCampaignSandbox(),a={userId:'owner',brandId:'a'},other={userId:'owner',brandId:'b'};
 const pid='1'.repeat(32),p2='2'.repeat(32),p3='3'.repeat(32),p4='4'.repeat(32),p5='5'.repeat(32),p6='6'.repeat(32),p7='7'.repeat(32),p8='8'.repeat(32);
 await pg.exec("CREATE ROLE anon;CREATE ROLE authenticated;CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','another','active');CREATE TABLE campaign_history(id text primary key);INSERT INTO campaign_history VALUES('legacy');CREATE TABLE campaign_leads(id text primary key);INSERT INTO campaign_leads VALUES('legacy-recipient');");
 for(const path of ['native-campaign-planning.sql','native-campaign-strategy.sql'])await pg.exec(readFileSync(new URL('../docs/migrations/'+path,import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true),('owner','b',true)");
 process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED='true';
 const planner=new planning.NativeCampaignPlanning();
 const blocks=[{id:'a'.repeat(32),channel:'whatsapp',actionType:'text',content:'QA text',config:{options:[]}},{id:'b'.repeat(32),channel:'instagram',actionType:'story',content:'QA story',config:{options:[]}},{id:'c'.repeat(32),channel:'whatsapp',actionType:'buttons',content:'QA buttons',config:{options:['Sim']}}];
 const strategy={segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:3,daily_cap:2};
 let op=0;const opId=()=>String(++op).padStart(32,'0');
 const save=(id,version=0,bs=blocks)=>planner.save(a,{id,version,operation_id:opId(),title:'QA collection',goal:'QA lab',audience_note:'Synthetic only',archived:false,confirm:true,blocks:bs,strategy});
 for(const id of [pid,p2,p3,p4,p5,p6,p7,p8])await save(id,0,id===p5?[blocks[1]]:blocks);
 const create=(id,version=1)=>svc.create(a,{plan_id:id,version,synthetic:true,confirm:true});
 const read=async(id)=> (await svc.detail(a,{run_id:id})).run;
 const command=(r,action,scenario=null,actor=null,operation_id=opId())=>({run_id:r.id,operation_id,revision:r.revision,action,scenario,actor});
 const apply=async(r,action,scenario=null,actor=null)=> (await svc.command(a,command(r,action,scenario,actor))).run;
 const states=r=>Array.from(r.tasks,t=>t.state);
 test('missing schema and flag fail closed; only isolated current saved revision approved; no inputs with real recipients',async()=>{
  assert.equal((await svc.list(a,{plan_id:pid,version:1})).available,false);
  await assert.rejects(create(pid),e=>e.code==='sandbox_disabled');
  await pg.exec(readFileSync(new URL('../docs/migrations/native-campaign-sandbox.sql',import.meta.url),'utf8'));
  assert.equal((await svc.list(a,{plan_id:pid,version:1})).enabled,false);
  await assert.rejects(create(pid),e=>e.code==='sandbox_disabled');
  process.env.NATIVE_CAMPAIGN_SANDBOX_ENABLED='true';
  await assert.rejects(svc.create(a,{plan_id:pid,version:1,synthetic:true,confirm:false}),e=>e.code==='sandbox_confirmation_required');
  await assert.rejects(svc.create(a,{plan_id:pid,version:1,synthetic:true,confirm:true,phone:'real'}),e=>e.code==='invalid_sandbox_input');
  await assert.rejects(create(pid,2),e=>e.code==='revision_conflict');
  await assert.rejects(create(p5),e=>e.code==='sandbox_channel_unavailable');
  const r=await create(pid);assert.equal(r.dispatch_enabled,false);assert.equal(r.synthetic,true);assert.equal(r.run.state,'paused');assert.equal(r.run.account,'sandbox-whatsapp');
  assert.equal(r.run.actor_count,2);assert.equal(r.run.block_count,2);assert.equal(r.run.omitted_count,1);
  assert.deepEqual(Array.from(r.run.tasks,t=>[t.actor,t.block_order]),[[1,1],[1,3],[2,1],[2,3]]);
  assert.equal((await create(pid)).run.id,r.run.id);
  await assert.rejects(svc.detail(other,{run_id:r.run.id}),e=>e.code==='sandbox_not_found');
  await assert.rejects(svc.list(other,{plan_id:pid,version:1}),e=>e.code==='plan_not_found');
  assert.ok(!JSON.stringify(r).includes('QA text'));assert.ok(!JSON.stringify(r).includes('lease_token'));
 });
 test('pause, durable acceptance with lost ACK, exact command replay and ordered continuation after receipt',async()=>{
  let r=(await create(pid)).run;await assert.rejects(apply(r,'process','normal'),e=>e.code==='sandbox_pending_confirmation');
  r=await apply(r,'start');const c=command(r,'process','lost_ack');r=(await svc.command(a,c)).run;
  assert.deepEqual(states(r),['uncertain','queued','queued','queued']);assert.equal(r.events.length,1);assert.equal(r.events[0].outcome,'accepted');
  const replay=(await svc.command(a,c)).run;assert.equal(replay.revision,r.revision);assert.equal(replay.events.length,1);
  await assert.rejects(svc.command(a,{...c,scenario:'normal'}),e=>e.code==='idempotency_conflict');
  await assert.rejects(apply(r,'process','normal'),e=>e.code==='sandbox_pending_confirmation');
  r=await apply(r,'pause');r=await apply(r,'reconcile');assert.deepEqual(states(r),['confirmed','queued','queued','queued']);assert.equal(r.state,'paused');
  await assert.rejects(apply(r,'process','normal'),e=>e.code==='sandbox_pending_confirmation');
  r=await apply(r,'start');r=await apply(r,'process','normal');assert.deepEqual(states(r),['confirmed','confirmed','queued','queued']);
  r=await apply(r,'withdraw',null,2);assert.equal(r.state,'completed');assert.deepEqual(states(r),['confirmed','confirmed','blocked','blocked']);assert.equal(r.events.length,2);
  assert.equal((await pg.query("SELECT count(*)::int AS n FROM native_campaign_sandbox_provider_events WHERE run_id=$1 AND outcome='accepted'",[r.id])).rows[0].n,2);
 });
 test('proven nonacceptance is retryable once explicitly; no blind advance and stop remains terminal',async()=>{
  let r=(await create(p2)).run;r=await apply(r,'start');r=await apply(r,'process','not_accepted');
  assert.deepEqual(states(r),['failed','queued','queued','queued']);assert.equal(r.events[0].outcome,'not_accepted');
  await assert.rejects(apply(r,'process','normal'),e=>e.code==='sandbox_pending_confirmation');
  r=await apply(r,'retry');assert.equal(r.tasks[0].state,'queued');assert.equal(r.events.length,1);
  r=await apply(r,'process','normal');assert.equal(r.tasks[0].attempts,2);assert.equal(r.tasks[0].state,'confirmed');assert.equal(r.events.filter(x=>x.outcome==='accepted').length,1);
  r=await apply(r,'stop');assert.equal(r.state,'stopped');assert.deepEqual(states(r),['confirmed','cancelled','cancelled','cancelled']);
  await assert.rejects(apply(r,'start'),e=>e.code==='sandbox_state_conflict');
 });
 test('interrupt after lease; expired absence is uncertain, stop cannot erase it',async()=>{
  let r=(await create(p3)).run;r=await apply(r,'start');r=await apply(r,'process','interrupted');
  assert.equal(r.tasks[0].state,'leased');assert.equal(r.events.length,0);
  await assert.rejects(apply(r,'reconcile'),e=>e.code==='sandbox_lease_active');
  await pg.query("UPDATE native_campaign_sandbox_tasks SET lease_until=now()-interval '1 second' WHERE run_id=$1 AND seq=1",[r.id]);
  r=await read(r.id);r=await apply(r,'reconcile');assert.equal(r.tasks[0].state,'uncertain');
  await assert.rejects(apply(r,'retry'),e=>e.code==='sandbox_state_conflict');
  await assert.rejects(apply(r,'process','normal'),e=>e.code==='sandbox_pending_confirmation');
  r=await apply(r,'stop');assert.deepEqual(states(r),['uncertain','cancelled','cancelled','cancelled']);assert.equal(r.events.length,0);
 });
 test('pause and withdrawal between lease and fake acceptance suppress provider; stale source blocks resume',async()=>{
  let r=(await create(p4)).run;r=await apply(r,'start');
  const id=r.id;
  afterReserve=async()=>{const now=await read(id);await apply(now,'pause');};
  r=await apply(r,'process','normal');assert.equal(r.state,'paused');assert.equal(r.tasks[0].state,'queued');assert.equal(r.tasks[0].attempts,0);assert.equal(r.events.length,0);
  r=await apply(r,'start');
  afterReserve=async()=>{const now=await read(id);await apply(now,'withdraw',null,1);};
  r=await apply(r,'process','normal');assert.deepEqual(states(r),['blocked','blocked','queued','queued']);assert.equal(r.events.length,0);
  r=await apply(r,'pause');await save(p4,1);r=await read(id);assert.equal(r.source_current,false);
  await assert.rejects(apply(r,'start'),e=>e.code==='revision_conflict');
  r=await apply(r,'stop');assert.equal(r.state,'stopped');assert.equal(r.events.length,0);
  const list=await svc.list(a,{plan_id:p4,version:2});assert.equal(list.runs[0].plan_version,1);
  let stopped=(await create(p7)).run;stopped=await apply(stopped,'start');const stopId=stopped.id;
  afterReserve=async()=>{await apply(await read(stopId),'stop');};
  stopped=await apply(stopped,'process','normal');assert.equal(stopped.state,'stopped');assert.ok(stopped.tasks.every(x=>x.state==='cancelled'));assert.equal(stopped.events.length,0);
  let stale=(await create(p8)).run;stale=await apply(stale,'start');
  afterReserve=async()=>{await save(p8,1);};
  stale=await apply(stale,'process','normal');assert.equal(stale.state,'paused');assert.equal(stale.source_current,false);assert.equal(stale.tasks[0].state,'queued');assert.equal(stale.events.length,0);

 });
 test('crash after fake provider commit before ACK survives re-opening and exact command replay',async()=>{
  let r=(await create(p6)).run;r=await apply(r,'start');
  const c=command(r,'process','normal');crashAfterAccept=true;
  await assert.rejects(svc.command(a,c),/simulated process crash/);
  r=await read(r.id);assert.equal(r.tasks[0].state,'leased');assert.equal(r.events.length,1);assert.equal(r.events[0].outcome,'accepted');
  const same=(await svc.command(a,c)).run;assert.equal(same.events.length,1);assert.equal(same.tasks[0].state,'leased');
  await assert.rejects(apply(r,'process','normal'),e=>e.code==='sandbox_pending_confirmation');
  r=await apply(r,'reconcile');assert.equal(r.tasks[0].state,'confirmed');assert.equal(r.events.length,1);
  r=await apply(r,'process','normal');assert.equal(r.tasks[1].state,'confirmed');assert.equal(r.events.length,2);
 });
 test('HTTP gates, no real provider route, no changes to legacy campaign or recipients',async()=>{
  const express=require('express');const route=load('../src/routes/nativeCampaignPlanning.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async(_u,b)=>({brand:{active:true},maintenance_mode:false,modules:{campaigns:true},features:{campaigns:b!=='b'}})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeCampaignPlanning':planning,'../services/nativeCampaignSandbox':mod,'../services/nativeCampaignConsentLab':consentLab,'../services/nativeOrderOperations':err});
  const app=express();app.use(express.json());app.use('/api/campaigns-native',route.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,h,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/campaigns-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...h},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'},body={plan_id:pid,version:1};
  try{
   assert.equal((await post('/sandbox-list',{},body)).status,401);
   assert.equal((await post('/sandbox-list',{...auth,'x-fixture-affiliate':'yes'},body)).status,403);
   assert.equal((await post('/sandbox-list',{...auth,'x-brand-id':'b'},body)).status,403);
   const l=await post('/sandbox-list',auth,body);assert.equal(l.status,200);assert.equal(l.headers.get('cache-control'),'no-store');assert.equal((await l.json()).dispatch_enabled,false);
   assert.equal((await post('/dispatch',auth,{})).status,404);assert.equal((await post('/sandbox-send-real',auth,{})).status,404);
  }finally{await new Promise(r=>server.close(r));}
  assert.equal((await pg.query("SELECT count(*)::int AS n FROM campaign_history")).rows[0].n,1);
  assert.equal((await pg.query("SELECT count(*)::int AS n FROM campaign_leads")).rows[0].n,1);
 });
 test('a row-level policy cannot silently hide an acceptance receipt',async()=>{
  const r=(await create(pid)).run;
  await pg.exec("CREATE ROLE limited_sandbox; GRANT SELECT ON brand_units,native_campaign_plans,native_campaign_plan_pilot_brands,native_campaign_sandbox_runs,native_campaign_sandbox_actors,native_campaign_sandbox_tasks,native_campaign_sandbox_provider_events,native_campaign_sandbox_commands TO limited_sandbox; ALTER TABLE native_campaign_plans DISABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_plan_pilot_brands DISABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_sandbox_runs DISABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_sandbox_actors DISABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_sandbox_tasks DISABLE ROW LEVEL SECURITY; SET ROLE limited_sandbox");
  try{await assert.rejects(svc.detail(a,{run_id:r.id}),e=>e.code==='42501'&&String(e.message).includes('native_campaign_sandbox_provider_events'));}
  finally{await pg.exec("RESET ROLE; ALTER TABLE native_campaign_plans ENABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_plan_pilot_brands ENABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_sandbox_runs ENABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_sandbox_actors ENABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_sandbox_tasks ENABLE ROW LEVEL SECURITY");}
 });
 test.after(()=>{delete process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED;delete process.env.NATIVE_CAMPAIGN_SANDBOX_ENABLED;return pg.close();});
}
