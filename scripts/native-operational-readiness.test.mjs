import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){
 const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
 vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>Object.hasOwn(modules,p)?modules[p]:p==="./nativeSharedQuota"?load("../src/services/nativeSharedQuota.ts",modules):require(p)});return exports;
}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const log=[];
 const query=async(sql,args=[])=>{
  log.push({sql,args});let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);
  return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];
 };
 const db={getPool:()=>({getConnection:async()=>({query,release:()=>{}})})};
 const err=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativeOperationalReadiness.ts',{'../config/database':db,'./nativeOrderOperations':err});
 const svc=new mod.NativeOperationalReadiness(undefined,()=>new Date('2026-12-29T20:56:00Z'));
 const a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'},other={userId:'other',brandId:'c'};
 const all={campaigns:true,automations:true,monthlyLimit:200};
 const check=(report,id)=>report.checks.find(c=>c.id===id);
 await pg.exec("CREATE ROLE anon;CREATE ROLE authenticated;CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active'),('closed','owner','inactive');");
 const flags=['NATIVE_CAMPAIGN_PLANNING_ENABLED','NATIVE_CAMPAIGN_AUDIENCE_ENABLED','NATIVE_CAMPAIGN_SANDBOX_ENABLED','NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED','NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED','NATIVE_AUTOMATION_DRAFTS_ENABLED'];
 test('missing structure is unknown, never ready; rejects foreign/inactive scope and request input',async()=>{
  const report=await svc.report(a,all,{});
  assert.equal(report.pilot_ready,false);assert.equal(report.dispatch_enabled,false);assert.equal(report.shared_usage_verified,false);
  assert.equal(report.checks.length,16);
  assert.equal(check(report,'campaign_planning').state,'unknown');assert.equal(check(report,'queue_receipts').count,null);
  assert.equal(check(report,'legacy_automations').state,'unknown');
  assert.equal(check(report,'trusted_consent').state,'blocked');
  await assert.rejects(svc.report({userId:'other',brandId:'a'},all,{}),e=>e.code==='brand_scope_required');
  await assert.rejects(svc.report({userId:'owner',brandId:'closed'},all,{}),e=>e.code==='brand_scope_required');
  await assert.rejects(svc.report(a,all,{brand_id:'b'}),e=>e.code==='invalid_input');
 });
 test('source presence and scoped configuration distinguish flags, enrollment, exact local counts and pilot gaps',async()=>{
  for(const f of ['native-campaign-planning','native-campaign-strategy','native-campaign-audience','native-campaign-sandbox','native-campaign-sandbox-status','native-campaign-sandbox-gates','native-automation-drafts'])await pg.exec(readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
  await pg.exec(`CREATE TABLE lgpd_optouts(phone_normalized text,email_normalized text);
   CREATE TABLE wa_send_blocks(user_id text,brand_id text,phone_normalized text,scope text,active boolean,expires_at timestamptz);
   CREATE TABLE wa_message_consents(user_id text,brand_id text,phone_normalized text,purpose text,revoked_at timestamptz);
   CREATE TABLE whatsapp_instances(created_by text,brand_id text,owner_type text,status text,phone text);
   INSERT INTO whatsapp_instances VALUES('owner','a','admin','connected','+55 85 91234-5678'),('owner','a','admin','connected','invalid'),
   ('owner','b','admin','connected','5511987654321'),('other','a','admin','connected','5511912345678'),('owner','a','affiliate','connected','5511987654321');
   CREATE TABLE campaign_history(user_id text,brand_id text,status text);
   INSERT INTO campaign_history VALUES('owner','a','completed'),('owner','a','scheduled'),('owner','b','running'),('other','a','running');
   CREATE TABLE automation_definitions(user_id text,brand_id text,ativa boolean,status text);
   CREATE TABLE brand_automations(user_id text,brand_id text,status text);
   INSERT INTO automation_definitions SELECT 'owner','a',true,'live' FROM generate_series(1,201);
   INSERT INTO automation_definitions VALUES('other','a',true,'live'),('owner','b',true,'live');
   INSERT INTO brand_automations VALUES('owner','a','active'),('owner','b','active'),('owner','a','paused');
   INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true),('owner','b',false);
   INSERT INTO native_automation_draft_pilot_brands VALUES('owner','a',true);
   INSERT INTO native_campaign_plans(user_id,brand_id,id,title,goal,audience_note,blocks,strategy) VALUES('owner','a','p1','Private QA','goal','secret note','[]','{}'),('owner','b','p2','Foreign title','goal','secret','[]','{}'),('other','c','p3','Other tenant','goal','secret','[]','{}');
   INSERT INTO native_automation_draft_revisions(user_id,brand_id,id,version,definition) VALUES('owner','a','draft',1,'{"content":"never expose"}'),('owner','a','draft',2,'{"content":"private"}'),('owner','b','foreign',1,'{}');
   INSERT INTO native_campaign_sandbox_runs(user_id,brand_id,id,plan_id,plan_version,plan_fingerprint,title,account,actor_count,block_count,omitted_count,state,integrated) VALUES
   ('owner','a','r1','p1',1,'fp','secret','sandbox-whatsapp',1,2,0,'running',true),
   ('owner','b','r2','p2',1,'fp','foreign','sandbox-whatsapp',1,2,0,'running',true),
   ('owner','a','old','p1',2,'fp','legacy','sandbox-whatsapp',1,1,0,'running',false);
   INSERT INTO native_campaign_sandbox_actors(user_id,brand_id,run_id,actor) VALUES('owner','a','r1',1),('owner','b','r2',1),('owner','a','old',1);
   INSERT INTO native_campaign_sandbox_tasks(user_id,brand_id,run_id,seq,actor,block_id,block_type,block_order,state,attempts) VALUES
   ('owner','a','r1',1,1,'x','text',1,'confirmed',1),('owner','a','r1',2,1,'y','text',2,'uncertain',1),
   ('owner','b','r2',1,1,'x','text',1,'uncertain',1),('owner','a','old',1,1,'x','text',1,'uncertain',1);
   INSERT INTO native_campaign_sandbox_provider_events(user_id,brand_id,run_id,seq,attempt,outcome,fake_receipt) VALUES('owner','a','r1',1,1,'accepted','fake-secret'),('owner','b','r2',1,1,'accepted','fake-other'),('owner','a','old',1,1,'accepted','fake-legacy');`);
  let r=await svc.report(a,all,{});assert.equal(check(r,'campaign_planning').reason,'flag_disabled');
  for(const f of flags)process.env[f]='true';
  log.length=0;r=await svc.report(a,all,{});
  assert.equal(check(r,'campaign_planning').reason,'enabled');assert.equal(check(r,'campaign_planning').count,1);
  assert.equal(check(r,'audience_sources').reason,'enabled');assert.equal(check(r,'sender_record').count,1);
  assert.equal(check(r,'queue_configuration').count,1);assert.equal(check(r,'queue_receipts').count,1);
  assert.equal(check(r,'queue_reconciliation').reason,'unresolved_attempts');assert.equal(check(r,'queue_reconciliation').count,1);
  assert.equal(check(r,'automation_editor').count,1);assert.equal(check(r,'automation_replay').state,'unknown');
  assert.equal(check(r,'legacy_campaigns').count,1);assert.equal(check(r,'legacy_automations').count,200);assert.equal(check(r,'legacy_automations').more,true);
  assert.equal(r.monthly_plan_limit,200);assert.equal(r.pilot_ready,false);assert.equal(check(r,'shared_budget').state,'blocked');
  const json=JSON.stringify(r);for(const forbidden of ['Private QA','secret note','never expose','fake-secret','91234','foreign title','Foreign title','r1','p1'])assert.ok(!json.includes(forbidden),forbidden);
  assert.ok(log[0].sql.includes('READ ONLY'));assert.ok(log.every(x=>/^(BEGIN|SET LOCAL|SELECT|COMMIT)/.test(x.sql)));
  assert.ok(!log.some(x=>/SELECT.*FROM (native_campaign_marketing_proofs|lgpd_optouts|wa_send_blocks|wa_message_consents)/.test(x.sql)));
  const second=await svc.report(b,all,{});assert.equal(check(second,'campaign_planning').reason,'not_enrolled');assert.equal(check(second,'automation_editor').reason,'not_enrolled');
  const only=await svc.report(other,all,{});assert.equal(check(only,'legacy_campaigns').count,0);assert.equal(check(only,'queue_receipts').count,0);assert.equal(check(only,'queue_reconciliation').state,'unknown');
 });
 test('missing required column and access-scoped modules do not produce optimistic status',async()=>{
  await pg.exec('ALTER TABLE wa_message_consents DROP COLUMN revoked_at');
  const r=await svc.report(a,all,{});assert.equal(check(r,'audience_sources').state,'unknown');
  log.length=0;
  const only=await svc.report(a,{campaigns:false,automations:true,monthlyLimit:200},{});
  assert.equal(only.monthly_plan_limit,null);assert.equal(only.checks.length,9);assert.ok(only.checks.every(x=>x.area!=='campaigns'));
  assert.ok(!log.some(x=>x.sql.includes('native_campaign_')||x.sql.includes('whatsapp_instances')));
  assert.ok(!log.some(x=>x.args.includes('native_campaign_plans')));
  const c=await svc.report(a,{campaigns:true,automations:false,monthlyLimit:-1},{});
  assert.equal(c.monthly_plan_limit,-1);assert.equal(c.checks.length,13);assert.ok(c.checks.every(x=>x.area!=='automations'));
 });
 test('zero pending QA only when an actual fictional receipt exists; no legacy active scoped rows does not unlock pilot',async()=>{
  await pg.exec("UPDATE native_campaign_sandbox_tasks SET state='confirmed' WHERE user_id='owner' AND brand_id='a' AND run_id='r1' AND seq=2;UPDATE campaign_history SET status='completed' WHERE brand_id='a' AND user_id='owner';");
  const r=await svc.report(a,all,{});
  assert.equal(check(r,'queue_reconciliation').reason,'no_pending_qa');assert.equal(check(r,'queue_reconciliation').count,0);
  assert.equal(check(r,'legacy_campaigns').reason,'no_active_rows');assert.equal(r.pilot_ready,false);
 });
 test('HTTP authentication, entitlements, no-store, isolated quota projection and no dispatch endpoint',async()=>{
  const express=require('express');
  const route=load('../src/routes/nativeOperationalReadiness.ts',{express,'../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner'};next();}},
    '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
    '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-affiliate']==='yes'})},
    '../services/planEntitlements':{getEntitlements:async(_u,brand)=>({brand:{active:true},maintenance_mode:false,modules:{campaigns:brand==='a',automations:true},features:{campaigns:true,automations:brand!=='b'},limits:{disparos_per_month:200}})},
    '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeOperationalReadiness':mod,'../services/nativeSharedQuota':load('../src/services/nativeSharedQuota.ts',{'../config/database':db,'./nativeOrderOperations':err}),'../services/nativeQaWorker':load('../src/services/nativeQaWorker.ts',{'../config/database':db,'./nativeOrderOperations':err,'./nativeCampaignSandbox':{NativeCampaignSandbox:class{}},'./nativeSharedQuota':load('../src/services/nativeSharedQuota.ts',{'../config/database':db,'./nativeOrderOperations':err})}),'../services/nativeQaSupervisor':load('../src/services/nativeQaSupervisor.ts',{'../config/database':db,'./nativeOrderOperations':err,'./nativeQaWorker':{NativeQaWorker:class{}},'./nativeSharedQuota':load('../src/services/nativeSharedQuota.ts',{'../config/database':db,'./nativeOrderOperations':err})}),'../services/nativeOrderOperations':err});
  const app=express();app.use(express.json());app.use('/api/operations-native',route.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const url='http://127.0.0.1:'+server.address().port+'/api/operations-native';
  const post=(path,h,body={})=>fetch(url+path,{method:'POST',headers:{'Content-Type':'application/json',...h},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{
   assert.equal((await post('/readiness',{})).status,401);
   assert.equal((await post('/readiness',{...auth,'x-affiliate':'yes'})).status,403);
   assert.equal((await post('/readiness',{...auth,'x-brand-id':'b'})).status,403);
   assert.equal((await post('/readiness',auth,{send:true})).status,400);
   const res=await post('/readiness',auth);assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'no-store');const out=await res.json();assert.equal(out.brand_id,'a');assert.equal(out.pilot_ready,false);
   assert.equal((await post('/quota',{})).status,401);
   assert.equal((await post('/quota',{...auth,'x-affiliate':'yes'})).status,403);
   assert.equal((await post('/quota',{...auth,'x-brand-id':'b'})).status,403);
   assert.equal((await post('/quota-automation',{...auth,'x-brand-id':'b'})).status,403);
   assert.equal((await post('/quota',auth,{send:true})).status,400);
   const shared=await post('/quota',auth);assert.equal(shared.status,200);assert.equal(shared.headers.get('cache-control'),'no-store');
   const budget=await shared.json();assert.equal(budget.budget,null);assert.equal(budget.dispatch_enabled,false);
   assert.equal((await post('/quota-automation',auth,{send:true})).status,400);
   assert.equal((await post('/worker',{})).status,401);
   assert.equal((await post('/worker-enqueue',{...auth,'x-affiliate':'yes'})).status,403);
   assert.equal((await post('/worker-pulse',{...auth,'x-brand-id':'b'})).status,403);
   const work=await post('/worker',auth);assert.equal(work.status,200);assert.equal((await work.json()).available,false);
   assert.equal((await post('/worker-pulse',auth,{limit:10,confirm:true})).status,400);
   assert.equal((await post('/worker-supervisor-control',{...auth,'x-affiliate':'yes'})).status,403);
   assert.equal((await post('/worker-supervisor-control',auth,{action:'start',confirm:true})).status,400);
   assert.equal((await post('/dispatch',auth)).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{for(const f of flags)delete process.env[f];return pg.close();});
}
