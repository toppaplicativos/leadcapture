import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import {createRequire} from 'node:module';
const require=createRequire(import.meta.url),ts=require('typescript'),express=require('express'),bcrypt=require('bcryptjs'),jwt=require('jsonwebtoken');
function load(file,modules={}){const exports={};const code=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}}).outputText;vm.runInNewContext(code,{exports,URL,URLSearchParams,Buffer,process,require:p=>Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const push=load('../src/config/push-events.ts');
const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE||'@electric-sql/pglite');
const pg=new PGlite();await pg.waitReady;
const rows=async(sql,args=[])=>{let i=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++i)),args);return r.rows};
const db={rows,transaction:fn=>pg.transaction(async tx=>{const run=async(sql,args=[])=>{let i=0;return (await tx.query(sql.replace(/\?/g,()=>'$'+(++i)),args)).rows;};return fn({rows:run,exec:run})})};
const m=load('../src/services/nativeAffiliatePortal.ts',{'../config/database':{},'../config/push-events':push});
const cfg={jwtSecret:'local-only-affiliate-portal-fixture-secret',jwtExpiresIn:'1h'};
const auth=(q,r,n)=>{try{q.user=jwt.verify(String(q.headers.authorization||'').replace(/^Bearer /,''),cfg.jwtSecret);n()}catch{r.status(401).json({error:'token'});}};
const route=load('../src/routes/nativeAffiliatePortal.ts',{'../config':{config:cfg},'../services/nativeAffiliatePortal':m,'../middleware/auth':{authMiddleware:auth}});
await pg.exec(`CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text,user_id text,slug text,name text,status text);
 CREATE TABLE users(id text,email text,password_hash text,is_active bool);
 CREATE TABLE affiliate_app_credentials(id text,owner_user_id text,brand_id text,affiliate_user_id text,email text,credential_type text,is_active bool);
 CREATE TABLE affiliates(id text,owner_user_id text,brand_id text,affiliate_user_id text,credential_id text,display_name text,status text,code text,region text);
 CREATE TABLE affiliate_program_config(owner_user_id text,brand_id text,is_enabled bool,accept_new_affiliates bool);
 CREATE TABLE storefront_stores(owner_user_id text,brand_id text,slug text,status text);
 CREATE TABLE products(id text,user_id text,brand_id text,active bool);
 INSERT INTO brand_units VALUES('brand-a','owner','aurora','Aurora QA','active'),('brand-b','owner','brisa','Brisa QA','active'),('brand-z','other','foreign','Foreign','active');
 INSERT INTO affiliate_program_config VALUES('owner','brand-a',true,true),('owner','brand-b',true,true),('other','brand-z',true,false);
 INSERT INTO affiliate_app_credentials VALUES('cred-a','owner','brand-a','actor','qa@example.invalid','afiliado',true),('cred-b','owner','brand-b','actor','qa@example.invalid','afiliado',true),('cred-z','other','brand-z','other-actor','foreign@example.invalid','afiliado',true);
 INSERT INTO affiliates VALUES('a','owner','brand-a','actor','cred-a','Afiliado QA','active','QA-CODE',null),('b','owner','brand-b','actor','cred-b','Afiliado B','active','B-CODE',null),('z','other','brand-z','other-actor','cred-z','Foreign','active','Z-CODE',null);
 INSERT INTO storefront_stores VALUES('owner','brand-a','aurora-store','active'),('owner','brand-b','brisa-store','active');
 INSERT INTO products VALUES('prod-a','owner','brand-a',true),('prod-b','owner','brand-b',true),('prod-z','other','brand-a',true);
 `);
await pg.exec(`
 ALTER TABLE affiliates ADD COLUMN coupon_code text; UPDATE affiliates SET coupon_code='QA10' WHERE id='a';
 ALTER TABLE products ADD COLUMN metadata_json jsonb DEFAULT '{}'::jsonb;
 ALTER TABLE storefront_stores ADD COLUMN id text;
 UPDATE storefront_stores SET id=slug;
 CREATE TABLE storefront_products(id text,store_id text,is_active boolean,metadata_json jsonb);
 INSERT INTO storefront_products VALUES('listing-a','aurora-store',true,'{"source_product_id":"prod-a"}'),('listing-b','brisa-store',true,'{"source_product_id":"prod-b"}');
 CREATE TABLE affiliate_programs(id text,owner_user_id text,brand_id text,status text,is_marketplace_visible bool,accept_applications bool);
 CREATE TABLE affiliate_program_offers(product_id text,program_id text,is_active bool);
 CREATE TABLE affiliate_program_enrollments(id text,program_id text,owner_user_id text,brand_id text,affiliate_id text,affiliate_user_id text,status text,resources_unlocked_at timestamptz);
 CREATE TABLE affiliate_program_steps(id text,program_id text);
 CREATE TABLE affiliate_program_trainings(id text,program_id text);
 CREATE TABLE affiliate_materials(id text,owner_user_id text,brand_id text,is_active bool,is_published bool,region text,program_id text);
 CREATE TABLE affiliate_learning_modules(id text,owner_user_id text,brand_id text,is_published bool,region text,program_id text);
 CREATE TABLE affiliate_challenges(id text,owner_user_id text,brand_id text,status text);
 CREATE TABLE affiliate_leads(id text,owner_user_id text,brand_id text,affiliate_id text);
 CREATE TABLE prospect_assignments(id text,owner_user_id text,brand_id text,affiliate_id text,affiliate_user_id text,prospect_id text,conversion_status text);
 CREATE TABLE affiliate_attendance_tasks(id text,owner_user_id text,brand_id text,affiliate_id text,ref_type text,ref_id text);
 CREATE TABLE lead_distribution_queue(id text,owner_user_id text,brand_id text,queue_status text,program_id text,prospect_phone text,prospect_id text);
 CREATE TABLE lead_distribution_rules(owner_user_id text,brand_id text,program_id text,open_pool_enabled bool);
 CREATE TABLE affiliate_pool_skips(queue_id text,owner_user_id text,brand_id text,affiliate_id text);
 CREATE TABLE affiliate_prospect_suppressions(owner_user_id text,brand_id text,is_active bool,prospect_id text,phone_digits text);
 INSERT INTO affiliate_programs VALUES('program-a','owner','brand-a','active',true,true),('program-b','owner','brand-b','active',true,true),('program-on','owner','brand-a','active',true,true);
 INSERT INTO affiliate_program_offers VALUES('prod-a','program-a',true);
 INSERT INTO affiliate_program_enrollments VALUES('enroll-a','program-a','owner','brand-a','a','actor','active',now()),('enroll-on','program-on','owner','brand-a','a','actor','onboarding',null),('enroll-b','program-b','owner','brand-b','b','actor','onboarding',null);
 INSERT INTO affiliate_program_steps VALUES('step-a','program-on'),('step-b','program-b');
 INSERT INTO affiliate_program_trainings VALUES('training-a','program-on');
 INSERT INTO affiliate_materials VALUES('mat-a','owner','brand-a',true,true,null,'program-a'),('mat-b','owner','brand-b',true,true,null,'program-b'),('mat-draft','owner','brand-a',true,false,null,null);
 INSERT INTO affiliate_learning_modules VALUES('mod-a','owner','brand-a',true,null,'program-on'),('mod-b','owner','brand-b',true,null,'program-b');
 INSERT INTO affiliate_challenges VALUES('challenge-a','owner','brand-a','active'),('challenge-b','owner','brand-b','active');
 INSERT INTO affiliate_leads VALUES('lead-a','owner','brand-a','a'),('lead-b','owner','brand-b','b');
 INSERT INTO prospect_assignments VALUES('assign-a','owner','brand-a','a','actor','pc','open'),('assign-b','owner','brand-b','b','actor','pd','open');
 INSERT INTO affiliate_attendance_tasks VALUES('task-a','owner','brand-a','a','affiliate_lead','lead-a'),('task-orphan','owner','brand-a','a','affiliate_lead','lead-b'),('task-b','owner','brand-b','b','affiliate_lead','lead-b');
 INSERT INTO lead_distribution_queue VALUES('queue-a','owner','brand-a','pending',null,'00000000000','pqa'),('queue-suppressed','owner','brand-a','pending',null,'11111111111','pqs'),('queue-b','owner','brand-b','pending',null,'22222222222','pqb');
 INSERT INTO lead_distribution_rules VALUES('owner','brand-a',null,true),('owner','brand-b',null,true);
 INSERT INTO affiliate_prospect_suppressions VALUES('owner','brand-a',true,'pqs','11111111111');
 `);
const hash=await bcrypt.hash('qa-password-only',4);
await rows('INSERT INTO users VALUES(?,?,?,true),(?,?,?,true)',['actor','qa@example.invalid',hash,'other-actor','foreign@example.invalid',hash]);
await pg.exec(readFileSync(new URL('../docs/migrations/native-affiliate-portal-drafts.sql',import.meta.url),'utf8'));
await rows("INSERT INTO native_affiliate_portal_pilots VALUES('owner','brand-a',true),('owner','brand-b',true)");
const app=express();app.use(express.json());app.use('/public',route.createAffiliatePortalPublicRouter(db));app.use('/api',route.createAffiliatePortalSessionRouter(db));
const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));const origin='http://127.0.0.1:'+server.address().port;
const call=async(path,{token,brand='brand-a',data}={})=>{const res=await fetch(origin+path,{method:data?'POST':'GET',headers:{'content-type':'application/json',...(token?{authorization:'Bearer '+token,'x-brand-id':brand}:{})},body:data?JSON.stringify(data):undefined});return {status:res.status,data:await res.json(),headers:res.headers};};
const login=async slug=>call('/public/login',{data:{slug,email:'qa@example.invalid',password:'qa-password-only'}});
const a=await login('aurora'),b=await login('brisa');const token=a.data.token,tokenB=b.data.token;
const scope={ownerUserId:'owner',brandId:'brand-a',affiliateUserId:'actor',credentialId:'cred-a'};
const drafts=new m.AffiliatePortalDrafts(db);
const operation=i=>'operation-fixture-'+String(i).padStart(5,'0');
const order=(i,product='prod-a',revision)=>({kind:'commerce_order',payload:{items:[{product_id:product,quantity:2}],payment_method:'pix'},operation_id:operation(i),...(revision?{revision}:{})});
test('separate affiliate login, exact brand/credential and no password or Pix response',async()=>{
 assert.equal(a.status,200);assert.equal(a.data.credential_type,'afiliado');assert.equal(a.data.brand.slug,'aurora');assert.ok(token);
 assert.equal((await call('/public/login',{data:{slug:'aurora',email:'qa@example.invalid',password:'wrong'}})).status,401);
 assert.equal((await call('/public/brand?slug=aurora')).data.brand.name,'Aurora QA');
 assert.equal((await call('/public/brand?slug=none')).status,404);
 assert.equal((await call('/api/native-session',{token})).data.brand.id,'brand-a');
 assert.equal((await call('/api/native-session',{token,brand:'brand-b'})).status,403);
 assert.equal((await call('/api/native-session',{token:tokenB,brand:'brand-b'})).data.brand.id,'brand-b');
 const org=jwt.sign({userId:'owner',role:'admin',brand_id:'brand-a'},cfg.jwtSecret);
 assert.equal((await call('/api/native-session',{token:org})).status,403);
 const wrong=jwt.sign({userId:'actor',role:'affiliate',account_kind:'affiliate',credential_type:'afiliado',owner_user_id:'other',brand_id:'brand-a',credential_id:'cred-a'},cfg.jwtSecret);
 assert.equal((await call('/api/native-session',{token:wrong})).status,403);
 assert.equal(a.headers.get('cache-control'),'no-store, private');assert.ok(!JSON.stringify(a.data).includes(hash));
 await rows("UPDATE affiliate_app_credentials SET is_active=false WHERE id='cred-a'");
 assert.equal((await call('/api/native-session',{token})).status,403);
 await rows("UPDATE affiliate_app_credentials SET is_active=true WHERE id='cred-a'");
});
test('public referral resolves exact code without click side effects and rejects ambiguous inactive duplicate',async()=>{
 const x=await call('/public/referral?code=QA-CODE');assert.equal(x.status,200);assert.equal(x.data.store_slug,'aurora-store');assert.equal(x.data.tracking_recorded,false);assert.equal(x.data.cupom,'QA10');
 await rows("UPDATE affiliates SET code='QA-CODE',status='inactive' WHERE id='b'");assert.equal((await call('/public/referral?code=QA-CODE')).status,409);
 await rows("UPDATE affiliates SET code='B-CODE',status='active' WHERE id='b'");
 assert.equal((await call('/public/referral?code=missing')).status,404);
});
test('strict payload validation, unknown fields and secret-like raw parameters rejected',()=>{
 assert.doesNotThrow(()=>m.validateDraft('commerce_order',order(1).payload));
 for(const payload of [{...order(1).payload,customer_phone:'555'}, {...order(1).payload,items:[{product_id:'prod-a',quantity:9999}]},{...order(1).payload,items:[{product_id:'prod-a',quantity:1},{product_id:'prod-a',quantity:1}]}])assert.throws(()=>m.validateDraft('commerce_order',payload));
 assert.throws(()=>m.validateDraft('identity_preferences',{events:[{key:'whatsapp_disconnected',push:false,in_app:true,sound:true,quiet:false}],quiet_hours:{enabled:false,start_minute:0,end_minute:1}}));
 assert.throws(()=>m.validateDraft('promotion',{kit:'material',purpose:'instagram_feed',copy:'raw'}));
});
test('pilot disabled by default; exact tenant draft, optimistic revision and immutable receipt recovery',async()=>{
 delete process.env.NATIVE_AFFILIATE_PORTAL_DRAFTS_ENABLED;
 assert.equal((await call('/api/native-drafts',{token,data:order(1)})).status,403);
 process.env.NATIVE_AFFILIATE_PORTAL_DRAFTS_ENABLED='true';
 const r=await call('/api/native-drafts',{token,data:order(1)});assert.equal(r.status,200);assert.equal(r.data.draft.payload.items[0].product_id,'prod-a');
 const replay=await call('/api/native-drafts',{token,data:order(1)});assert.deepEqual(replay.data,r.data);
 const mismatch=order(1);mismatch.payload.items[0].quantity=3;assert.equal((await call('/api/native-drafts',{token,data:mismatch})).status,409);
 assert.equal((await call('/api/native-drafts',{token,data:order(2,'prod-b')})).status,404);
 assert.equal((await call('/api/native-drafts',{token,data:order(3,'prod-z')})).status,404);
 const edit=await call('/api/native-drafts',{token,data:order(4,'prod-a',r.data.draft.revision)});assert.equal(edit.status,200);assert.equal(edit.data.draft.id,r.data.draft.id);assert.notEqual(edit.data.draft.revision,r.data.draft.revision);
 assert.equal((await call('/api/native-drafts',{token,data:order(5,'prod-a',r.data.draft.revision)})).status,409);
 const receipt=await call('/api/native-drafts/receipt/'+operation(1),{token});assert.deepEqual(receipt.data,r.data);
 assert.equal((await call('/api/native-drafts/receipt/'+operation(1),{token:tokenB,brand:'brand-b'})).status,404);
 assert.equal((await call('/api/native-drafts?kind=commerce_order',{token:tokenB,brand:'brand-b'})).data.drafts.length,0);
 assert.equal((await drafts.list(scope,'commerce_order')).drafts.length,1);
 delete process.env.NATIVE_AFFILIATE_PORTAL_DRAFTS_ENABLED;
});
test('each remaining draft workflow stores only safe scoped metadata, foreign and suppressed targets rejected',async()=>{
 process.env.NATIVE_AFFILIATE_PORTAL_DRAFTS_ENABLED='true';
 const fixtures=[
  ['opportunity_review',{ref_id:'queue-a',ref_type:'pool',decision:'review'},{ref_id:'queue-suppressed'}],
  ['contact_progress',{ref_id:'lead-a',ref_type:'affiliate_lead',stage:'follow_up',consent_review:'verify'},{ref_id:'lead-b'}],
  ['attendance_task_review',{ref_id:'task-a',ref_type:'task',decision:'review'},{ref_id:'task-orphan'}],
  ['attendance_assist',{intent:'price',tone:'professional',product_id:'prod-a',task_id:'task-a'},{task_id:'task-b'}],
  ['attendance_automation',{enabled:true},null],
  ['promotion',{kit:'product',purpose:'instagram_feed',program_id:'program-a',product_id:'prod-a',material_id:'mat-a'},{material_id:'mat-draft'}],
  ['growth_application',{program_id:'program-a'},{program_id:'program-b'}],
  ['growth_learning',{module_id:'mod-a'},{module_id:'mod-b'}],
  ['growth_challenge',{challenge_id:'challenge-a',decision:'accept'},{challenge_id:'challenge-b'}],
  ['growth_onboarding',{enrollment_id:'enroll-on',item_type:'step',item_id:'step-a',reviewed:true},{item_id:'step-b'}],
  ['identity_preferences',{events:[{key:'whatsapp_disconnected',push:true,in_app:true,sound:true,quiet:false}],quiet_hours:{enabled:true,start_minute:1320,end_minute:480}},null],
 ];
 for(const [i,[kind,payload,foreign]] of fixtures.entries()){
  const r=await call('/api/native-drafts',{token,data:{kind,payload,operation_id:operation(100+i)}});
  assert.equal(r.status,200,kind+JSON.stringify(r.data));assert.deepEqual(r.data.draft.payload,payload);
  assert.equal((await call('/api/native-drafts?kind='+kind,{token})).data.drafts.length,1);
  if(foreign)assert.equal((await call('/api/native-drafts',{token,data:{kind,payload:{...payload,...foreign},operation_id:operation(200+i)}})).status,404,kind);
 }
 assert.equal(Number((await rows("SELECT COUNT(*) AS n FROM prospect_assignments"))[0].n),2);
 assert.equal((await rows("SELECT status FROM affiliate_program_enrollments WHERE id='enroll-on'"))[0].status,'onboarding');
 delete process.env.NATIVE_AFFILIATE_PORTAL_DRAFTS_ENABLED;
});
test.after(async()=>{await new Promise(r=>server.close(r));await pg.close()});
