import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import {seedAudience} from './fixtures/native-campaign-audience.mjs';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:p==="./nativeSharedQuota"?load("../src/services/nativeSharedQuota.ts",modules):require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const base=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativeCampaignPlanning.ts',{'../config/database':db,'./nativeOrderOperations':base});
 const status=load('../src/services/nativeCampaignSandboxStatus.ts');
 const sandbox=load('../src/services/nativeCampaignSandbox.ts',{'./nativeCampaignSandboxStatus':status,'../config/database':db,'./nativeOrderOperations':base,'./nativeCampaignPlanning':mod});
 const consentLab=load('../src/services/nativeCampaignConsentLab.ts',{'../config/database':db,'./nativeOrderOperations':base,'./nativeCampaignPlanning':mod});
 const svc=new mod.NativeCampaignPlanning(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 CREATE TABLE campaign_history(id text primary key,user_id text,brand_id text,name text,status text,campaign_mode text,use_ai boolean,scheduled_at timestamptz,created_at timestamptz default now(),updated_at timestamptz default now(),target_count integer,sent_count integer,delivered_count integer,read_count integer,replied_count integer,failed_count integer,interested_count integer,neutral_count integer,negative_count integer,opted_out_count integer,settings jsonb,message_template text);
 CREATE TABLE campaign_leads(id text primary key,phone text);
 INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active'),('d','owner','suspended');
 INSERT INTO campaign_history(id,user_id,brand_id,name,status,campaign_mode,use_ai,target_count,sent_count,delivered_count,read_count,replied_count,settings,message_template) VALUES
 ('ha','owner','a','Campanha de Natal','completed','relationship',true,30,28,24,null,5,'{"composer":{"actionBlocks":[{"channel":"whatsapp","actionType":"text","content":"Olá, {{nome}}!","useAi":false,"config":{"private":"SECRET_CONFIG"}},{"channel":"unknown","actionType":"text","content":"SECRET_UNKNOWN"}]},"destination":{"jid":"SECRET_JID"}}','Mensagem normal'),
 ('hb','owner','b','SECRET_BRAND','paused','relationship',false,10,2,1,0,0,'{}','SECRET'),
 ('hc','other','a','SECRET_OWNER','running','relationship',false,10,2,1,0,0,'{}','SECRET'),
 ('hn','owner',null,'SECRET_NULL','running','relationship',false,10,2,1,0,0,'{}','SECRET');
 INSERT INTO campaign_leads VALUES('secret','SECRET_PHONE');
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-campaign-planning.sql',import.meta.url),'utf8'));
 await pg.exec(readFileSync(new URL('../docs/migrations/native-campaign-strategy.sql',import.meta.url),'utf8'));
 const pid='1'.repeat(32),op='2'.repeat(32),body={id:pid,operation_id:op,version:0,title:'Coleção QA',goal:'Apresentar coleção',audience_note:'Consentimento a confirmar',archived:false,confirm:true,blocks:[{id:'3'.repeat(32),channel:'whatsapp',actionType:'buttons',content:'Olá, {{nome}}!',config:{options:['Ver novidades','Agora não']}},{id:'4'.repeat(32),channel:'instagram',actionType:'story',content:'Imagem planejada',config:{options:[]}}]};
 test('canonical history exact scope, stored/unknown counters and safe detail projection',async()=>{
  const r=await svc.list(a,{});assert.equal(r.history.length,1);assert.equal(r.history[0].id,'ha');assert.equal(r.history[0].counters.read_count,null);assert.equal(r.history[0].counters.replied_count,5);assert.equal(r.dispatch_enabled,false);assert.equal(r.mutation_enabled,false);
  const d=await svc.detail(a,{id:'ha'});assert.equal(d.campaign.blocks.length,1);assert.equal(d.campaign.omitted,1);assert.ok(!JSON.stringify(d).includes('SECRET'));
  for(const id of ['hb','hc','hn'])await assert.rejects(svc.detail(a,{id}),e=>e.code==='campaign_not_found');
  await assert.rejects(svc.list({userId:'other',brandId:'a'},{}),e=>e.code==='brand_scope_required');
  await assert.rejects(svc.list({userId:'owner',brandId:'d'},{}),e=>e.code==='brand_scope_required');
 });
 test('pilot, strict inert block contract, idempotency and cross-brand isolation',async()=>{
  await assert.rejects(svc.save(a,body),e=>e.code==='pilot_disabled');
  process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED='true';
  await pg.exec("INSERT INTO native_campaign_plan_pilot_brands VALUES ('owner','a',true)");
  await assert.rejects(svc.save(b,body),e=>e.code==='pilot_disabled');
  await assert.rejects(svc.save(a,{...body,confirm:false}),e=>e.code==='confirmation_required');
  await assert.rejects(svc.save(a,{...body,status:'running'}),e=>e.code==='invalid_input');
  await assert.rejects(svc.save(a,{...body,blocks:[{...body.blocks[0],useAi:true}]}),e=>e.code==='invalid_input');
  await assert.rejects(svc.save(a,{...body,blocks:[{...body.blocks[0],channel:'email'}]}),e=>e.code==='invalid_blocks');
  await assert.rejects(svc.save(a,{...body,blocks:[{...body.blocks[0],config:{options:['A','A']}}]}),e=>e.code==='invalid_options');
  const r=await svc.save(a,body),same=await svc.save(a,body);
  assert.deepEqual(JSON.parse(JSON.stringify(r)),JSON.parse(JSON.stringify(same)));assert.equal(r.receipt.version,1);
  const receipt=await svc.receipt(a,{operation_id:op});assert.equal(receipt.receipt.id,pid);assert.equal((await svc.receipt(b,{operation_id:op})).receipt,null);
  await assert.rejects(svc.save(a,{...body,title:'Different'}),e=>e.code==='idempotency_conflict');
  await assert.rejects(svc.save(a,{...body,operation_id:'5'.repeat(32)}),e=>e.code==='revision_conflict');
  const list=await svc.list(a,{});assert.equal(list.plans.length,1);assert.equal(list.plans[0].block_count,2);assert.ok(!('blocks' in list.plans[0]));assert.equal((await svc.list(b,{})).plans.length,0);
  const plan=await svc.planDetail(a,{id:pid});assert.equal(plan.plan.blocks[0].useAi,false);assert.equal(plan.plan.dispatch_enabled,false);
  await assert.rejects(svc.planDetail(b,{id:pid}),e=>e.code==='plan_not_found');
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM campaign_history")).rows[0].n,4);
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM campaign_leads")).rows[0].n,1);
 });
 test('optimistic updates, archive and restore do not affect engine or old receipts',async()=>{
  const update={...body,version:1,operation_id:'5'.repeat(32),title:'Nova revisão',blocks:[...body.blocks].reverse()};
  const r=await svc.save(a,update);assert.equal(r.receipt.version,2);
  const p=await svc.planDetail(a,{id:pid});assert.equal(p.plan.title,'Nova revisão');assert.equal(p.plan.blocks[0].channel,'instagram');
  const ar=await svc.save(a,{...update,version:2,operation_id:'6'.repeat(32),archived:true});assert.equal(ar.receipt.version,3);assert.equal((await svc.planDetail(a,{id:pid})).plan.archived,true);
  await svc.save(a,{...update,version:3,operation_id:'7'.repeat(32),archived:false});assert.equal((await svc.planDetail(a,{id:pid})).plan.archived,false);
  assert.equal((await svc.receipt(a,{operation_id:op})).receipt.version,1);
  assert.equal((await pg.query("SELECT status FROM campaign_history WHERE id='ha'")).rows[0].status,'completed');
 });
 test('strategy persists exactly, rejects invalid planning and cannot activate dispatch',async()=>{
  const strategy={segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:240,daily_cap:80};
  const update={...body,version:4,operation_id:'8'.repeat(32),strategy};
  for(const invalid of [{...strategy,segment:'all_contacts'},{...strategy,date:'2027-02-30'},{...strategy,time:'25:00'},{...strategy,daily_cap:241},{...strategy,timezone:'invalid'},{...strategy,send_now:true}]){
   await assert.rejects(svc.save(a,{...update,strategy:invalid}),e=>['invalid_input','invalid_strategy'].includes(e.code));
  }
  const r=await svc.save(a,update);assert.equal(r.receipt.version,5);
  const p=await svc.planDetail(a,{id:pid});assert.deepEqual(JSON.parse(JSON.stringify(p.plan.strategy)),strategy);assert.equal(p.plan.dispatch_enabled,false);
  assert.deepEqual(JSON.parse(JSON.stringify(await svc.save(a,update))),JSON.parse(JSON.stringify(r)));
  await assert.rejects(svc.save(a,{...update,strategy:{...strategy,daily_cap:81}}),e=>e.code==='idempotency_conflict');
  // Older clients that omit planning metadata must not silently erase it.
  await svc.save(a,{...body,version:5,operation_id:'9'.repeat(32)});
  assert.deepEqual(JSON.parse(JSON.stringify((await svc.planDetail(a,{id:pid})).plan.strategy)),strategy);
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM campaign_history")).rows[0].n,4);
 });
 test('audience preview is inert, exact revision and brand scoped; legacy rows never confer marketing proof',async()=>{
  const strategy={segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:3,daily_cap:2};
  await svc.save(a,{...body,version:6,operation_id:'a'.repeat(32),strategy});
  const query={id:pid,version:7};
  assert.equal((await svc.audienceOptions(a,query)).state,'pilot_disabled');
  process.env.NATIVE_CAMPAIGN_AUDIENCE_ENABLED='true';
  assert.equal((await svc.audienceOptions(a,query)).state,'sources_unavailable');
  await pg.exec(readFileSync(new URL('../docs/migrations/native-campaign-audience.sql',import.meta.url),'utf8'));
  const {num}=await seedAudience(pg);
  const o=await svc.audienceOptions(a,query);
  assert.equal(o.state,'ready');assert.equal(o.dispatch_enabled,false);
  assert.deepEqual(JSON.parse(JSON.stringify(o.instances.map(x=>[x.id,x.available]))),[['fixture-wa',true],['offline',false]]);
  assert.equal(o.channels.find(c=>c.channel==='instagram').available,false);
  assert.ok(!JSON.stringify(o).includes(num(0)));
  for(const instance_id of ['foreign-brand-wa','foreign-owner-wa','affiliate-wa'])await assert.rejects(svc.audiencePreview(a,{...query,instance_id}),e=>e.code==='instance_not_found');
  await assert.rejects(svc.audiencePreview(a,{...query,instance_id:'offline'}),e=>e.code==='instance_unavailable');
  await assert.rejects(svc.audiencePreview(a,{...query,version:6,instance_id:'fixture-wa'}),e=>e.code==='revision_conflict');
  await assert.rejects(svc.audiencePreview(b,{...query,instance_id:'fixture-wa'}),e=>e.code==='plan_not_found');
  const report=await svc.audiencePreview(a,{...query,instance_id:'fixture-wa'});
  assert.equal(report.dispatch_enabled,false);
  assert.deepEqual(JSON.parse(JSON.stringify(report.counts)),{records:13,invalid_phone:1,unique_phones:11,duplicates:1,eligible:4,opted_out:2,self:1,blocked:1,revoked:1,no_proof:2});
  assert.equal(report.planned,3);assert.equal(report.above_cap,1);assert.equal(report.minimum_days,2);
  assert.ok(!JSON.stringify(report).includes('55110000'));assert.ok(!JSON.stringify(report).includes('example.invalid'));
  await pg.query("INSERT INTO wa_message_consents VALUES($1,'owner','a','marketing',now())",[num(3)]);
  const legacyWithdrawn=await svc.audiencePreview(a,{...query,instance_id:'fixture-wa'});
  assert.equal(legacyWithdrawn.counts.eligible,3);assert.equal(legacyWithdrawn.counts.revoked,2);
  await pg.query("DELETE FROM wa_message_consents WHERE phone_normalized=$1 AND revoked_at IS NOT NULL",[num(3)]);
  // Withdrawal after preview is observed on a fresh snapshot; never an approval.
  await pg.query("INSERT INTO lgpd_optouts VALUES($1,NULL)",[num(2)]);
  const again=await svc.audiencePreview(a,{...query,instance_id:'fixture-wa'});
  assert.equal(again.counts.eligible,3);assert.equal(again.counts.opted_out,3);
  await pg.exec("ALTER TABLE lgpd_optouts RENAME TO lgpd_optouts_missing");
  await assert.rejects(svc.audiencePreview(a,{...query,instance_id:'fixture-wa'}),e=>e.code==='audience_sources_unavailable');
  await pg.exec("ALTER TABLE lgpd_optouts_missing RENAME TO lgpd_optouts");
  // Other segments share the strict proof test, never infer membership consent.
  let version=7;
  for(const segment of ['opted_in_leads','opted_in_subscribers']){
   await svc.save(a,{...body,version,operation_id:(version===7?'b':'c').repeat(32),strategy:{...strategy,segment}});
   version++;
   const r=await svc.audiencePreview(a,{id:pid,version,instance_id:'fixture-wa'});
   assert.equal(r.counts.records,2);assert.equal(r.counts.eligible,1);assert.equal(r.counts.no_proof,1);
  }
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM campaign_history")).rows[0].n,4);
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM campaign_leads")).rows[0].n,1);
  // Never serve an incomplete census when the source exceeds the bounded scan.
  await pg.exec("INSERT INTO subscriber_club_members SELECT 'overflow-'||n,'a','active',NULL,NULL,NULL FROM generate_series(1,20001) n");
  await assert.rejects(svc.audiencePreview(a,{id:pid,version:9,instance_id:'fixture-wa'}),e=>e.code==='audience_scan_limit');
  await pg.exec("DELETE FROM subscriber_club_members WHERE id LIKE 'overflow-%'");
  // The stored sender is bound to the proof; reconnected number with the same id cannot reuse it.
  await pg.query("UPDATE whatsapp_instances SET phone=$1 WHERE id='fixture-wa'",[num(98)]);
  const changed=await svc.audiencePreview(a,{id:pid,version:9,instance_id:'fixture-wa'});
  assert.equal(changed.counts.eligible,0);
  await pg.query("UPDATE whatsapp_instances SET phone=$1 WHERE id='fixture-wa'",[num(0)]);
 });
 test('HTTP owner/brand, module and plan gates and absence of dispatch route',async()=>{
  const express=require('express');const routes=load('../src/routes/nativeCampaignPlanning.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async(_u,b)=>({brand:{active:true},maintenance_mode:false,modules:{campaigns:true},features:{campaigns:b!=='b'}})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeCampaignPlanning':mod,'../services/nativeCampaignSandbox':sandbox,'../services/nativeCampaignConsentLab':consentLab,'../services/nativeOrderOperations':base});
  const app=express();app.use(express.json());app.use('/api/campaigns-native',routes.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,headers,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/campaigns-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{assert.equal((await post('/list',{},{})).status,401);assert.equal((await post('/list',{Authorization:'Bearer fixture'},{})).status,403);assert.equal((await post('/list',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);assert.equal((await post('/list',{...auth,'x-brand-id':'b'},{})).status,403);
   const r=await post('/list',auth,{});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).dispatch_enabled,false);assert.equal((await post('/dispatch',auth,{})).status,404);
   const preview={id:pid,version:9,instance_id:'fixture-wa'};
   assert.equal((await post('/audience-preview',{},preview)).status,401);
   assert.equal((await post('/audience-preview',{...auth,'x-fixture-affiliate':'yes'},preview)).status,403);
   assert.equal((await post('/audience-preview',{...auth,'x-brand-id':'b'},preview)).status,403);
   assert.equal((await post('/audience-preview',auth,{...preview,send:true})).status,400);
   const report=await post('/audience-preview',auth,preview);
   assert.equal(report.status,200);assert.equal(report.headers.get('cache-control'),'no-store');
   assert.equal((await report.json()).counts.eligible,1);
   assert.equal((await post('/audience-approve',auth,preview)).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test('row-level policies cannot silently hide opt-outs from review',async()=>{
  await pg.exec("CREATE ROLE limited_preview; GRANT SELECT ON brand_units,native_campaign_plans,native_campaign_plan_pilot_brands,whatsapp_instances,native_campaign_marketing_proofs,lgpd_optouts,wa_send_blocks,wa_message_consents,subscriber_club_members TO limited_preview; ALTER TABLE native_campaign_plans DISABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_plan_pilot_brands DISABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_marketing_proofs DISABLE ROW LEVEL SECURITY; ALTER TABLE lgpd_optouts ENABLE ROW LEVEL SECURITY; SET ROLE limited_preview");
  try{
   await assert.rejects(svc.audiencePreview(a,{id:pid,version:9,instance_id:'fixture-wa'}),e=>e.code==='42501'&&String(e.message).includes('lgpd_optouts'));
  }finally{await pg.exec("RESET ROLE; ALTER TABLE lgpd_optouts DISABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_plans ENABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_plan_pilot_brands ENABLE ROW LEVEL SECURITY; ALTER TABLE native_campaign_marketing_proofs ENABLE ROW LEVEL SECURITY");}
 });
 test.after(()=>{delete process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED;delete process.env.NATIVE_CAMPAIGN_AUDIENCE_ENABLED;return pg.close();});
}
