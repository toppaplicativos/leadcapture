import test from 'node:test';import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:p==="./nativeSharedQuota"?load("../src/services/nativeSharedQuota.ts",modules):require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 let lostCommit=false;
 const query=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);if(sql==='COMMIT'&&lostCommit){lostCommit=false;throw Error('lost commit confirmation');}return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query,release:()=>{}})})};
 const err=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const plannerMod=load('../src/services/nativeCampaignPlanning.ts',{'../config/database':db,'./nativeOrderOperations':err});
 const labMod=load('../src/services/nativeCampaignConsentLab.ts',{'../config/database':db,'./nativeOrderOperations':err,'./nativeCampaignPlanning':plannerMod});
 const status=load('../src/services/nativeCampaignSandboxStatus.ts');
 const sandboxMod=load('../src/services/nativeCampaignSandbox.ts',{'./nativeCampaignSandboxStatus':status,'../config/database':db,'./nativeOrderOperations':err,'./nativeCampaignPlanning':plannerMod});
 const planner=new plannerMod.NativeCampaignPlanning(),svc=new labMod.NativeCampaignConsentLab(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 const pid='1'.repeat(32),otherPlan='2'.repeat(32),noWA='3'.repeat(32);
 let n=100;const op=()=>String(++n).padStart(32,'0');
 await pg.exec("CREATE ROLE anon;CREATE ROLE authenticated;CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active');CREATE TABLE campaign_history(id text primary key);INSERT INTO campaign_history VALUES('legacy');");
 for(const f of ['native-campaign-planning.sql','native-campaign-strategy.sql','native-campaign-audience.sql'])await pg.exec(readFileSync(new URL('../docs/migrations/'+f,import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true),('owner','b',true),('other','c',true)");
 process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED='true';
 const blocks=[{id:'a'.repeat(32),channel:'whatsapp',actionType:'text',content:'Fictício',config:{options:[]}}];
 const strategy={segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:3,daily_cap:2};
 const save=(id,version=0,bs=blocks)=>planner.save(a,{id,version,operation_id:op(),title:'QA',goal:'QA lab',audience_note:'Fictício',archived:false,confirm:true,blocks:bs,strategy});
 await save(pid);await save(otherPlan);await save(noWA,0,[{...blocks[0],channel:'instagram',actionType:'story'}]);
 const body=(plan_id=pid,id=op())=>({id,plan_id,version:1,synthetic:true,confirm:true});
 const create=async(plan=pid)=> (await svc.create(a,body(plan))).run;
 const cmd=(r,action,scenario=null,operation_id=op())=>({run_id:r.id,operation_id,revision:r.revision,action,scenario});
 const apply=async(r,action,scenario=null)=>(await svc.command(a,cmd(r,action,scenario))).run;
 const read=async(r)=>(await svc.detail(a,{run_id:r.id})).run;
 const init=async()=>{let r=await create();r=await apply(r,'authorize');return apply(r,'first_accept');};
 test('migration/pilot disabled by default, scope and exact saved WhatsApp revision, no real inputs',async()=>{
  assert.equal((await svc.list(a,{plan_id:pid,version:1})).available,false);
  await assert.rejects(svc.create(a,body()),e=>e.code==='consent_lab_disabled');
  await pg.exec(readFileSync(new URL('../docs/migrations/native-campaign-consent-lab.sql',import.meta.url),'utf8'));
  assert.equal((await svc.list(a,{plan_id:pid,version:1})).enabled,false);
  process.env.NATIVE_CAMPAIGN_CONSENT_LAB_ENABLED='true';
  for(const patch of [{synthetic:false},{confirm:false},{phone:'real'},{token:'real'},{version:2},{plan_id:noWA}])await assert.rejects(svc.create(a,{...body(),...patch}),e=>e.status===400||e.status===409);
  const request=body(),r=(await svc.create(a,request)).run;
  assert.equal(r.channel,'unverified');assert.equal(r.consent,'absent');assert.equal(r.would_eligible,false);
  assert.equal((await svc.create(a,request)).run.id,r.id);
  await assert.rejects(svc.create(a,{...request,plan_id:otherPlan}),e=>e.code==='idempotency_conflict');
  await assert.rejects(svc.detail(b,{run_id:r.id}),e=>e.code==='consent_lab_not_found');
  assert.equal((await svc.list(b,{plan_id:pid,version:1})).runs.length,0);
  assert.ok(!JSON.stringify(r).includes('qa_key'));assert.ok(!JSON.stringify(r).includes('token'));
 });
 test('no eligibility before verified channel and two subject accepts; wrong signed sender/identity/notice/token and corrupted signature reject',async()=>{
  let r=await create();r=await apply(r,'first_accept');assert.equal(r.consent,'absent');r=await apply(r,'confirm','valid');assert.equal(r.events.at(-1).outcome,'channel_unverified');
  r=await apply(r,'authorize');assert.equal(r.would_eligible,false);
  r=await apply(r,'first_accept');assert.equal(r.consent,'pending');assert.equal(r.challenge_expires_at,600);
  for(const [scenario,outcome] of [['wrong_account','channel_mismatch'],['wrong_actor','actor_mismatch'],['wrong_notice','notice_mismatch'],['wrong_token','challenge_mismatch'],['bad_signature','signature_invalid']]){
   r=await apply(r,'confirm',scenario);assert.equal(r.events.at(-1).outcome,outcome);assert.equal(r.would_eligible,false);assert.equal(r.proof_ref,null);
  }
  r=await apply(r,'confirm','valid');assert.equal(r.would_eligible,true);assert.equal(r.consent,'verified');assert.equal(r.proof_alias,'QA.BSUID-1');
  const ref=r.proof_ref;r=await apply(r,'replay');assert.equal(r.events.at(-1).outcome,'duplicate_event');assert.equal(r.proof_ref,ref);assert.equal(r.events.filter(e=>e.outcome==='proof_verified').length,1);
  assert.equal((await pg.query("SELECT count(*)::int AS n FROM native_campaign_marketing_proofs")).rows[0].n,0);
 });
 test('a valid QA signature cannot broaden business, brand, account, sender, purpose or actor scope',()=>{
  const key='45'.repeat(32),expected={kind:'subject_second_accept',event:'event',owner:'owner',brand:'a',run:'qa-run',plan:pid,version:1,portfolio:'QA-NEGOCIO',account:'QA-CONTA',sender:'QA-REMETENTE',actor:'QA-1',alias:'QA.BSUID-1',notice:'qa-marketing-v1',purpose:'marketing',token:'qa-token'};
  const sign=e=>crypto.createHmac('sha256',Buffer.from(key,'hex')).update(JSON.stringify(e)).digest('hex');
  assert.equal(labMod.verifyConsentLabEnvelope(key,expected,sign(expected),expected),'matched');
  for(const patch of [{owner:'other'},{brand:'b'},{portfolio:'OTHER'},{account:'OTHER'},{sender:'OTHER'},{run:'other'},{plan:otherPlan},{version:2}]){
   const e={...expected,...patch};assert.equal(labMod.verifyConsentLabEnvelope(key,e,sign(e),expected),'channel_mismatch');
  }
  for(const [patch,outcome] of [[{actor:'QA-2'},'actor_mismatch'],[{alias:'QA.BSUID-2'},'actor_mismatch'],[{purpose:'utility'},'notice_mismatch'],[{event:'other'},'event_mismatch'],[{token:'other'},'challenge_mismatch']]){
   const e={...expected,...patch};assert.equal(labMod.verifyConsentLabEnvelope(key,e,sign(e),expected),outcome);
  }
 });
 test('lost HTTP acknowledgement after commit, idempotency, exact revision and persisted readback',async()=>{
  let r=await init();const command=cmd(r,'confirm','valid');lostCommit=true;
  await assert.rejects(svc.command(a,command),/lost commit confirmation/);
  r=await read(r);assert.equal(r.would_eligible,true);assert.equal(r.events.filter(e=>e.outcome==='proof_verified').length,1);
  const exact=(await svc.command(a,command)).run;assert.equal(exact.revision,r.revision);
  await assert.rejects(svc.command(a,{...command,scenario:'wrong_actor'}),e=>e.code==='idempotency_conflict');
  await assert.rejects(svc.command(a,{...command,operation_id:op()}),e=>e.code==='revision_conflict');
 });
 test('expiration is on the virtual clock and reissued challenge requires fresh acceptance',async()=>{
  let r=await init();r=await apply(r,'advance');assert.equal(r.consent,'expired');assert.equal(r.clock,601);
  r=await apply(r,'confirm','valid');assert.equal(r.events.at(-1).outcome,'challenge_expired');assert.equal(r.would_eligible,false);
  r=await apply(r,'first_accept');assert.equal(r.challenge_expires_at,1201);
  r=await apply(r,'confirm','valid');assert.equal(r.would_eligible,true);
 });
 test('withdrawal and verified alias rotation preserve suppression, replay cannot reinstate consent',async()=>{
  let r=await init();r=await apply(r,'confirm','valid');r=await apply(r,'withdraw');assert.equal(r.suppressed,true);assert.equal(r.would_eligible,false);
  r=await apply(r,'replay');assert.equal(r.events.at(-1).outcome,'duplicate_event');assert.equal(r.consent,'withdrawn');
  r=await apply(r,'rotate_alias');assert.equal(r.alias,'QA.BSUID-2');assert.equal(r.suppressed,true);assert.equal(r.events.at(-1).outcome,'suppression_preserved');
  r=await apply(r,'first_accept');assert.equal(r.consent,'withdrawn');r=await apply(r,'confirm','valid');assert.equal(r.events.at(-1).outcome,'suppressed');assert.equal(r.would_eligible,false);
 });
 test('unsuppressed new identity needs fresh proof; channel revocation blocks even valid consent',async()=>{
  let r=await init();r=await apply(r,'confirm','valid');r=await apply(r,'rotate_alias');assert.equal(r.consent,'identity_changed');assert.equal(r.proof_ref,null);assert.equal(r.would_eligible,false);
  r=await apply(r,'first_accept');r=await apply(r,'confirm','valid');assert.equal(r.proof_alias,'QA.BSUID-2');assert.equal(r.would_eligible,true);
  r=await apply(r,'revoke_channel');assert.equal(r.channel,'revoked');assert.equal(r.would_eligible,false);r=await apply(r,'authorize');assert.equal(r.channel,'revoked');
 });
 test('plan revision invalidates decision and no stale writes; receipt omission fails closed',async()=>{
  let r=await create(otherPlan);r=await apply(r,'authorize');r=await apply(r,'first_accept');r=await apply(r,'confirm','valid');
  await save(otherPlan,1);const old=await read(r);assert.equal(old.source_current,false);assert.equal(old.would_eligible,false);
  await assert.rejects(apply(old,'replay'),e=>e.code==='revision_conflict');
  await pg.query("DELETE FROM native_campaign_consent_lab_events WHERE run_id=$1 AND outcome='proof_verified'",[r.id]);
  await assert.rejects(read(r),e=>e.code==='consent_lab_evidence_inconsistent');
 });
 test('exact HTTP owner/brand/entitlement, no live proof grant or dispatch; untouched registry',async()=>{
  const express=require('express'),route=load('../src/routes/nativeCampaignPlanning.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async(_u,b)=>({brand:{active:true},maintenance_mode:false,modules:{campaigns:true},features:{campaigns:b!=='b'}})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeCampaignPlanning':plannerMod,'../services/nativeCampaignSandbox':sandboxMod,'../services/nativeCampaignConsentLab':labMod,'../services/nativeOrderOperations':err});
  const app=express();app.use(express.json());app.use('/api/campaigns-native',route.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,h,x)=>fetch('http://127.0.0.1:'+server.address().port+'/api/campaigns-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...h},body:JSON.stringify(x)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{
   assert.equal((await post('/consent-lab-create',{},body())).status,401);assert.equal((await post('/consent-lab-create',{...auth,'x-fixture-affiliate':'yes'},body())).status,403);
   assert.equal((await post('/consent-lab-create',{...auth,'x-brand-id':'b'},body())).status,403);
   const r=await post('/consent-lab-create',auth,body());assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).dispatch_enabled,false);
   assert.equal((await post('/grant-consent',auth,{})).status,404);assert.equal((await post('/dispatch',auth,{})).status,404);
  }finally{await new Promise(r=>server.close(r));}
  assert.equal((await pg.query("SELECT count(*)::int AS n FROM native_campaign_marketing_proofs")).rows[0].n,0);
  assert.equal((await pg.query("SELECT count(*)::int AS n FROM campaign_history")).rows[0].n,1);
 });
 test.after(()=>{delete process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED;delete process.env.NATIVE_CAMPAIGN_CONSENT_LAB_ENABLED;return pg.close();});
}
