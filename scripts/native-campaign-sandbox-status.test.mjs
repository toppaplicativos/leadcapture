import test from 'node:test';import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:p==="./nativeSharedQuota"?load("../src/services/nativeSharedQuota.ts",modules):require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 let dropCommit=false;
 const query=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);if(sql==='COMMIT'&&dropCommit){dropCommit=false;throw Error('lost callback acknowledgement');}return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query,release:()=>{}})})};
 const err=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const plannerMod=load('../src/services/nativeCampaignPlanning.ts',{'../config/database':db,'./nativeOrderOperations':err});
 const status=load('../src/services/nativeCampaignSandboxStatus.ts');
 const mod=load('../src/services/nativeCampaignSandbox.ts',{'../config/database':db,'./nativeOrderOperations':err,'./nativeCampaignPlanning':plannerMod,'./nativeCampaignSandboxStatus':status});
 const consent=load('../src/services/nativeCampaignConsentLab.ts',{'../config/database':db,'./nativeOrderOperations':err,'./nativeCampaignPlanning':plannerMod});
 const svc=new mod.NativeCampaignSandbox(),planner=new plannerMod.NativeCampaignPlanning(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 const ids=Array.from({length:8},(_,i)=>String(i+1).repeat(32)),[p1,p2,p3,p4,p5,p6,p7,p8]=ids;
 let n=0;const op=()=>String(++n).padStart(32,'0');
 await pg.exec("CREATE ROLE anon;CREATE ROLE authenticated;CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active');CREATE TABLE campaign_history(id text primary key);INSERT INTO campaign_history VALUES('legacy');");
 for(const f of ['native-campaign-planning.sql','native-campaign-strategy.sql','native-campaign-audience.sql','native-campaign-sandbox.sql','native-campaign-consent-lab.sql'])await pg.exec(readFileSync(new URL('../docs/migrations/'+f,import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true),('owner','b',true)");
 process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED='true';process.env.NATIVE_CAMPAIGN_SANDBOX_ENABLED='true';
 const blocks=[{id:'a'.repeat(32),channel:'whatsapp',actionType:'text',content:'QA',config:{options:[]}},{id:'b'.repeat(32),channel:'whatsapp',actionType:'text',content:'QA 2',config:{options:[]}}];
 const strategy={segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:2,daily_cap:2};
 const save=(id,version=0,archived=false)=>planner.save(a,{id,version,operation_id:op(),title:'QA',goal:'QA status',audience_note:'Fictício',archived,confirm:true,blocks,strategy});
 for(const id of ids)await save(id);
 const create=async(p= p1)=>(await svc.create(a,{plan_id:p,version:1,synthetic:true,confirm:true})).run;
 const command=(r,action,scenario=null,actor=null)=>({run_id:r.id,operation_id:op(),revision:r.revision,action,scenario,actor});
 const apply=async(r,action,scenario=null,actor=null)=>(await svc.command(a,command(r,action,scenario,actor))).run;
 const read=async(r)=>(await svc.detail(a,{run_id:r.id})).run;
 const view=r=>svc.statusDetail(a,{run_id:r.id});
 const callback=(r,status,scenario='valid',seq=1,attempt=1,operation_id=op())=>({run_id:r.id??r.run_id,operation_id,revision:r.revision,seq,attempt,status,scenario});
 const inject=(r,status,scenario='valid',seq=1,attempt=1)=>svc.statusCommand(a,callback(r,status,scenario,seq,attempt));
 const start=async(p,scenario='callback_only')=>apply(await apply(await create(p),'start'),'process',scenario);
 const original=async()=>({proofs:(await pg.query("SELECT count(*)::int AS n FROM native_campaign_marketing_proofs")).rows[0].n,consentLabs:(await pg.query("SELECT count(*)::int AS n FROM native_campaign_consent_lab_runs")).rows[0].n,legacy:(await pg.query("SELECT count(*)::int AS n FROM campaign_history")).rows[0].n});
 test('status migration and flag disabled by default; ordinary R38 queue remains compatible',async()=>{
  let r=await create(p1);assert.equal(r.status_enabled,false);assert.equal((await view(r)).available,false);
  r=await apply(r,'start');await assert.rejects(apply(r,'process','callback_only'),e=>e.code==='sandbox_status_disabled');
  await pg.exec(readFileSync(new URL('../docs/migrations/native-campaign-sandbox-status.sql',import.meta.url),'utf8'));
  assert.equal((await view(r)).enabled,false);await assert.rejects(inject(r,'read'),e=>e.code==='sandbox_status_disabled');
  process.env.NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED='true';
  r=await apply(r,'process','normal');assert.equal(r.tasks[0].state,'confirmed');const v=await view(r);assert.equal(v.attempts[0].status,'accepted');assert.equal(v.counts.accepted,1);assert.equal(v.counts.delivered,0);
 });
 test('missing POST response and silence stay uncertain; only exact callback reconciles, no extra attempt',async()=>{
  let r=await start(p2);assert.equal(r.tasks[0].state,'uncertain');assert.equal(r.events.length,0);assert.equal(r.status_enabled,true);
  let v=await view(r);assert.equal(v.attempts[0].status,'uncertain');assert.equal(v.counts.accepted,0);assert.ok(!JSON.stringify(v).includes('qa_key'));
  v=await inject(v,'read','silence');assert.equal(v.events.at(-1).outcome,'no_event');assert.equal(v.counts.uncertain,1);
  for(const [scenario,outcome] of [['wrong_sender','scope_mismatch'],['wrong_account','scope_mismatch'],['wrong_actor','actor_mismatch'],['wrong_message','message_mismatch'],['wrong_correlation','correlation_mismatch'],['bad_signature','signature_invalid']]){
   v=await inject(v,'read',scenario);assert.equal(v.events.at(-1).outcome,outcome);assert.equal(v.counts.uncertain,1);
  }
  r=await read(r);await assert.rejects(apply(r,'process','normal'),e=>e.code==='sandbox_pending_confirmation');
  assert.equal(r.events.length,0);assert.equal(r.tasks[0].attempts,1);
  v=await inject(v,'read');assert.equal(v.counts.accepted,1);assert.equal(v.counts.delivered,1);assert.equal(v.counts.read,1);assert.equal(v.attempts[0].delivered_at,null);assert.equal(v.attempts[0].delivery_implied,true);
  r=await read(r);assert.equal(r.tasks[0].state,'confirmed');assert.equal(r.events.length,1);assert.equal(r.tasks[0].attempts,1);assert.equal(r.tasks[1].state,'queued');
 });
 test('read-only event implies delivery; duplicate read and older sent cannot downgrade or double count',async()=>{
  let r=await start(p3),v=await inject(r,'read');const exact=v.attempts[0].read_at;
  v=await inject(v,'read');assert.equal(v.events.at(-1).outcome,'duplicate_event');assert.equal(v.counts.duplicates,1);assert.equal(v.counts.read,1);
  v=await inject(v,'sent');assert.equal(v.attempts[0].status,'read');assert.equal(v.attempts[0].read_at,exact);assert.equal(v.counts.sent,1);assert.equal(v.attempts[0].delivered_at,null);
  v=await inject(v,'delivered');assert.equal(v.attempts[0].status,'read');assert.equal(v.attempts[0].delivery_implied,false);assert.ok(Date.parse(v.attempts[0].delivered_at)<Date.parse(exact));assert.equal(v.counts.delivered,1);
 });
 test('failed delivery is not proof of nonacceptance and contradictory statuses quarantine aggregate',async()=>{
  let r=await start(p4),v=await inject(r,'failed');assert.equal(v.attempts[0].status,'failed');assert.equal(v.counts.accepted,1);assert.equal(v.counts.failed,1);
  r=await read(r);assert.equal(r.tasks[0].state,'confirmed');await assert.rejects(apply(r,'retry'),e=>e.code==='sandbox_state_conflict');
  v=await inject(v,'read');assert.equal(v.attempts[0].status,'conflict');assert.equal(v.counts.conflict,1);assert.equal(v.counts.delivered,0);assert.equal(v.counts.read,0);assert.equal(v.counts.failed,0);
  assert.equal((await read(r)).tasks[0].attempts,1);
 });
 test('callback after withdrawal and source archive is historical; no consent or queue bypass',async()=>{
  let r=await start(p5);r=await apply(r,'withdraw',null,1);assert.equal(r.actors[0].consent,false);assert.equal(r.tasks[1].state,'blocked');
  await save(p5,1,true);let v=await inject(r,'read');assert.equal(v.source_current,false);assert.equal(v.attempts[0].consent,false);assert.equal(v.counts.read,1);
  r=await read(r);assert.equal(r.actors[0].consent,false);assert.equal(r.tasks[1].state,'blocked');assert.equal(r.tasks[2].state,'queued');
  await assert.rejects(apply(r,'process','normal'),e=>e.code==='revision_conflict');
  assert.deepEqual(await original(),{proofs:0,consentLabs:0,legacy:1});
 });
 test('stopped queue permits historical matching status and never restarts; exact command replay survives lost acknowledgement',async()=>{
  let r=await start(p6);r=await apply(r,'stop');const cmd=callback(r,'read');dropCommit=true;
  await assert.rejects(svc.statusCommand(a,cmd),/lost callback acknowledgement/);
  let v=await view(r);assert.equal(v.queue_state,'stopped');assert.equal(v.counts.read,1);assert.equal(v.events.length,1);
  let exact=await svc.statusCommand(a,cmd);assert.equal(exact.revision,v.revision);assert.equal(exact.events.length,1);
  await assert.rejects(svc.statusCommand(a,{...cmd,status:'sent'}),e=>e.code==='idempotency_conflict');
  await assert.rejects(svc.statusCommand(a,{...cmd,operation_id:op()}),e=>e.code==='revision_conflict');
  r=await read(r);assert.equal(r.tasks[0].state,'confirmed');assert.ok(r.tasks.slice(1).every(t=>t.state==='cancelled'));await assert.rejects(apply(r,'start'),e=>e.code==='sandbox_state_conflict');
 });
 test('unattempted, negative receipt, foreign brand or wrong attempt cannot inject status',async()=>{
  let r=await start(p7,'not_accepted');await assert.rejects(inject(r,'read'),e=>e.code==='sandbox_status_attempt_required');
  r=await apply(r,'retry');r=await apply(r,'process','callback_only');
  await assert.rejects(inject(r,'read','valid',1,1),e=>e.code==='sandbox_status_attempt_required');
  await assert.rejects(inject(r,'read','valid',2,1),e=>e.code==='sandbox_status_attempt_required');
  await assert.rejects(svc.statusDetail(b,{run_id:r.id}),e=>e.code==='sandbox_not_found');
  await assert.rejects(svc.statusCommand(b,callback(r,'read','valid',1,2)),e=>e.code==='sandbox_not_found');
  const v=await inject(r,'read','valid',1,2);assert.equal(v.counts.read,1);assert.equal((await read(r)).tasks[0].attempts,2);
 });
 test('HTTP authorization and strict payload, no actual webhook or dispatch route',async()=>{
  const express=require('express'),route=load('../src/routes/nativeCampaignPlanning.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async(_u,brand)=>({brand:{active:true},maintenance_mode:false,modules:{campaigns:true},features:{campaigns:brand!=='b'}})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeCampaignPlanning':plannerMod,'../services/nativeCampaignSandbox':mod,'../services/nativeCampaignConsentLab':consent,'../services/nativeOrderOperations':err});
  const app=express();app.use(express.json());app.use('/api/campaigns-native',route.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,h,x)=>fetch('http://127.0.0.1:'+server.address().port+'/api/campaigns-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...h},body:JSON.stringify(x)});
  const auth={authorization:'Bearer fixture','x-brand-id':'a'},r=await start(p8);
  try{assert.equal((await post('/sandbox-status',{}, {run_id:r.id})).status,401);assert.equal((await post('/sandbox-status',{...auth,'x-fixture-affiliate':'yes'},{run_id:r.id})).status,403);assert.equal((await post('/sandbox-status',{...auth,'x-brand-id':'b'},{run_id:r.id})).status,403);
   assert.equal((await post('/sandbox-status-command',auth,{...callback(r,'read'),phone:'real'})).status,400);
   const resp=await post('/sandbox-status-command',auth,callback(r,'read'));assert.equal(resp.status,200);assert.equal(resp.headers.get('cache-control'),'no-store');assert.equal((await resp.json()).dispatch_enabled,false);
   assert.equal((await post('/webhook',auth,{})).status,404);assert.equal((await post('/dispatch',auth,{})).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{for(const k of ['NATIVE_CAMPAIGN_PLANNING_ENABLED','NATIVE_CAMPAIGN_SANDBOX_ENABLED','NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED'])delete process.env[k];return pg.close();});
}
