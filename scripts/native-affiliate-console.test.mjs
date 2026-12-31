import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const errors=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativeAffiliateConsole.ts',{'../config/database':db,'./nativeOrderOperations':errors});
 const svc=new mod.NativeAffiliateConsole(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active');
 CREATE TABLE affiliates(id text primary key,owner_user_id text,brand_id text,affiliate_user_id text,display_name text,status text,region text,city text,code text,coupon_code text,total_clicks int,total_sales int,total_commission numeric(12,2),commission_mode text,commission_value numeric(12,4),commission_pct numeric(5,2),rank_position int,created_at timestamptz default now(),updated_at timestamptz default now(),phone text,pix_key text,document text);
 INSERT INTO affiliates(id,owner_user_id,brand_id,affiliate_user_id,display_name,status,region,city,code,coupon_code,total_clicks,total_sales,total_commission,commission_mode,commission_value,rank_position,phone,pix_key,document) VALUES
 ('af1','owner','a','u1','Marina QA','active','CE','Fortaleza','marina','MARINA10',120,3,27.14,'percentage',10,1,'SECRET_PHONE','SECRET_PIX','SECRET_DOC'),
 ('af2','owner','b','u2','SECRET_BRAND','active','CE','Fortaleza','foreign','OTHER',900,99,999,'percentage',20,1,'SECRET','SECRET','SECRET'),
 ('af3','other','a','u3','SECRET_OWNER','active','CE','Fortaleza','other','OTHER3',99,99,999,'percentage',20,1,'SECRET','SECRET','SECRET');
 CREATE TABLE affiliate_programs(id text primary key,owner_user_id text,brand_id text,name text,description text,status text,commission_mode text,commission_value numeric(12,4),cookie_days int,min_withdrawal numeric(12,2),payment_days int,accept_applications boolean,auto_approve_applications boolean,is_default boolean,is_marketplace_visible boolean,sort_order int,updated_at timestamptz default now(),terms_html text);
 INSERT INTO affiliate_programs(id,owner_user_id,brand_id,name,description,status,commission_mode,commission_value,cookie_days,min_withdrawal,payment_days,accept_applications,auto_approve_applications,is_default,is_marketplace_visible,sort_order,terms_html) VALUES
 ('p1','owner','a','Parceiros Aurora','Programa QA','active','percentage',10,30,50,15,true,false,true,true,1,'SECRET_TERMS'),('p2','owner','b','SECRET_PROGRAM','Outra','active','percentage',99,30,50,15,true,true,false,true,1,'SECRET');
 CREATE TABLE users(id text primary key,name text,email text);
 INSERT INTO users VALUES('u1','Marina QA','SECRET_EMAIL'),('u2','SECRET_USER','SECRET_EMAIL2'),('u4','Lucas QA','SECRET_EMAIL4');
 CREATE TABLE affiliate_app_credentials(id text primary key,owner_user_id text,brand_id text,affiliate_user_id text,is_active boolean,email text);
 INSERT INTO affiliate_app_credentials VALUES('cred1','owner','a','u1',true,'SECRET_CRED'),('cred2','owner','b','u2',true,'SECRET_CRED2'),('cred4','owner','a','u4',true,'SECRET_CRED4');
 CREATE TABLE affiliate_program_applications(id text primary key,owner_user_id text,brand_id text,program_id text,affiliate_user_id text,credential_id text,affiliate_id text,status text,application_note text,created_at timestamptz default now(),updated_at timestamptz default now());
 INSERT INTO affiliate_program_applications(id,owner_user_id,brand_id,program_id,affiliate_user_id,credential_id,affiliate_id,status,application_note) VALUES
 ('app1','owner','a','p1','u4','cred4',null,'pending','Quero conhecer o programa.'),
 ('app2','owner','a','p2','u2','cred2','af2','pending','SECRET_FOREIGN'),('app3','owner','a','p1','u2','cred2',null,'pending','Nota sem credencial neste escopo.');
 CREATE TABLE affiliate_program_enrollments(id text primary key,owner_user_id text,brand_id text,program_id text,affiliate_id text,status text,onboarding_completed_at timestamptz,resources_unlocked_at timestamptz,updated_at timestamptz default now());
 INSERT INTO affiliate_program_enrollments VALUES('en1','owner','a','p1','af1','active',now(),now(),now()),('en2','owner','a','p2','af1','active',now(),now(),now());
 CREATE TABLE affiliate_program_offers(id text primary key,program_id text,title text,offer_type text,is_active boolean,sort_order int);
 CREATE TABLE affiliate_program_steps(id text primary key,program_id text,title text,step_type text,is_required boolean,sort_order int,config_json text);
 CREATE TABLE affiliate_program_trainings(id text primary key,program_id text,title text,content_type text,is_required boolean,sort_order int,content_html text);
 INSERT INTO affiliate_program_offers VALUES('o1','p1','Kit profissional','product',true,1),('o2','p2','SECRET_OFFER','product',true,1);
 INSERT INTO affiliate_program_steps VALUES('st1','p1','Orientação inicial','orientation',true,1,'SECRET_CFG');
 INSERT INTO affiliate_program_trainings VALUES('tr1','p1','Como atender','text',true,1,'SECRET_TRAINING');
 CREATE TABLE commerce_orders(id text primary key,user_id text,brand_id text,status_pedido text,data_pagamento timestamptz,customer_name text);
 INSERT INTO commerce_orders VALUES('ord1','owner','a','pago',now(),'SECRET_CLIENT'),('ord2','owner','a','estornado',now(),'SECRET_CLIENT2'),('ord3','owner','b','pago',now(),'SECRET_CLIENT3');
 CREATE TABLE affiliate_sales(id text primary key,owner_user_id text,brand_id text,affiliate_id text,order_id text,order_total numeric(12,2),commission_amount numeric(12,2),commission_status text,order_status text,created_at timestamptz default now(),updated_at timestamptz default now(),customer_name text);
 INSERT INTO affiliate_sales(id,owner_user_id,brand_id,affiliate_id,order_id,order_total,commission_amount,commission_status,order_status,customer_name) VALUES
 ('sale1','owner','a','af1','ord1',123.45,12.34,'pending','paid','SECRET_CUSTOMER'),
 ('sale2','owner','a','af1','ord2',100.10,10.01,'approved','paid','SECRET_CUSTOMER2'),
 ('sale3','owner','a','af1','ord3',20.00,2.00,'approved','paid','SECRET_CUSTOMER3'),
 ('sale4','owner','a','af2','ord3',999,99,'approved','paid','SECRET_FOREIGN'),
 ('sale5','owner','b','af2','ord3',888,88,'pending','paid','SECRET_OTHER');
 CREATE TABLE affiliate_payouts(id text primary key,owner_user_id text,brand_id text,affiliate_id text,amount numeric(12,2),status text,paid_at timestamptz,created_at timestamptz default now(),updated_at timestamptz default now(),pix_key text);
 INSERT INTO affiliate_payouts(id,owner_user_id,brand_id,affiliate_id,amount,status,paid_at,pix_key) VALUES
 ('pay1','owner','a','af1',50.50,'requested',null,'SECRET_PIX'),('pay2','owner','a','af1',12.00,'paid',null,'SECRET_PIX2'),('pay3','owner','a','af2',999,'paid',now(),'SECRET_FOREIGN'),('pay4','owner','b','af2',999,'paid',now(),'SECRET_OTHER');
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-affiliate-review.sql',import.meta.url),'utf8'));
 test('exact brand/owner summary, excluded orphan links, integer cents and no false net',async()=>{
  const r=await svc.summary(a,{});assert.equal(r.network.total,1);assert.equal(r.programs.total,1);assert.equal(r.applications.total,2);assert.equal(r.applications.excluded,1);assert.equal(r.sales.total,3);assert.equal(r.sales.excluded,1);assert.equal(r.sales.placed_cents,24355);assert.equal(r.sales.pending_cents,1234);assert.equal(r.sales.approved_cents,1201);assert.equal(r.sales.settled_net_cents,null);assert.equal(r.payouts.requested_cents,5050);assert.equal(r.payouts.marked_paid_cents,1200);assert.equal(r.payouts.excluded,1);assert.equal(r.financial_actions_enabled,false);
  await assert.rejects(svc.summary({userId:'other',brandId:'a'},{}),e=>e.code==='brand_scope_required');
  for(const k of ['network','programs','applications','sales','payouts']){const v=await svc.list(a,{kind:k});assert.ok(!JSON.stringify(v).includes('SECRET'));assert.equal(v.source_state,'available');}
 });
 test('detail joins all scopes and explains payment mismatches without disclosing identity/bank data',async()=>{
  const n=await svc.detail(a,{kind:'network',id:'af1'});assert.equal(n.enrollments.items.length,1);assert.ok(!JSON.stringify(n).includes('SECRET'));
  const p=await svc.detail(a,{kind:'programs',id:'p1'});assert.equal(p.offers.items.length,1);assert.equal(p.steps.items.length,1);assert.equal(p.trainings.items.length,1);assert.ok(!JSON.stringify(p).includes('SECRET'));
  const app=await svc.detail(a,{kind:'applications',id:'app1'});assert.equal(app.item.title,'Lucas QA');assert.equal(app.item.identity_confirmed,true);
  const unconfirmed=await svc.detail(a,{kind:'applications',id:'app3'});assert.equal(unconfirmed.item.identity_confirmed,false);assert.ok(!JSON.stringify(unconfirmed).includes('SECRET'));
  const sale=await svc.detail(a,{kind:'sales',id:'sale1'});assert.equal(sale.item.order_evidence,'marked_paid');assert.equal(sale.item.review_required,true);
  const refund=await svc.detail(a,{kind:'sales',id:'sale2'});assert.equal(refund.item.order_evidence,'cancel_or_refund_recorded');assert.equal(refund.item.review_required,true);
  const foreign=await svc.detail(a,{kind:'sales',id:'sale3'});assert.equal(foreign.item.order_id,null);assert.equal(foreign.item.order_evidence,'unlinked');assert.ok(!JSON.stringify(foreign).includes('ord3'));
  const payout=await svc.detail(a,{kind:'payouts',id:'pay2'});assert.equal(payout.item.review_required,true);assert.ok(!JSON.stringify(payout).includes('SECRET'));
  for(const [kind,id] of [['network','af2'],['programs','p2'],['applications','app2'],['sales','sale4'],['payouts','pay3']])await assert.rejects(svc.detail(a,{kind,id}),e=>e.code==='entity_not_found');
 });
 test('review-only pilot, exact entity fingerprint and idempotent receipt; canonical states remain unchanged',async()=>{
  const d=await svc.detail(a,{kind:'sales',id:'sale2'}),body={kind:'sale',id:'sale2',revision:0,entity_revision:d.entity_revision,disposition:'needs_evidence',note:'Conferir estorno antes de decidir.',operation_id:'1'.repeat(32),confirm:true};
  await assert.rejects(svc.saveReview(a,body),e=>e.code==='pilot_disabled');
  process.env.NATIVE_AFFILIATE_REVIEW_ENABLED='true';await pg.exec("INSERT INTO native_affiliate_review_pilot_brands VALUES('owner','a',true)");
  await assert.rejects(svc.saveReview(b,body),e=>e.code==='pilot_disabled');await assert.rejects(svc.saveReview(a,{...body,disposition:'approved'}),e=>e.code==='invalid_review');await assert.rejects(svc.saveReview(a,{...body,entity_revision:'a'.repeat(64)}),e=>e.code==='entity_revision_conflict');
  const saved=await svc.saveReview(a,body);assert.equal(saved.receipt.revision,1);assert.equal((await svc.saveReview(a,body)).receipt.revision,1);
  await assert.rejects(svc.saveReview(a,{...body,note:'Different'}),e=>e.code==='idempotency_conflict');
  const note=await svc.detail(a,{kind:'sales',id:'sale2'});assert.equal(note.review.stale,false);assert.equal(note.review.disposition,'needs_evidence');assert.equal(note.item.status,undefined);assert.equal(note.item.commission_status,'approved');
  await pg.exec("UPDATE commerce_orders SET status_pedido='cancelado' WHERE id='ord2'");
  const stale=await svc.detail(a,{kind:'sales',id:'sale2'});assert.equal(stale.review.stale,true);
  await assert.rejects(svc.saveReview(a,{...body,revision:1,operation_id:'2'.repeat(32)}),e=>e.code==='entity_revision_conflict');
  const app=await svc.detail(a,{kind:'applications',id:'app1'});await svc.saveReview(a,{kind:'application',id:'app1',revision:0,entity_revision:app.entity_revision,disposition:'ready_for_review',note:'Revisão interna apenas.',operation_id:'3'.repeat(32),confirm:true});
  assert.equal((await pg.query("SELECT status FROM affiliate_program_applications WHERE id='app1'")).rows[0].status,'pending');
  assert.equal((await pg.query("SELECT commission_status FROM affiliate_sales WHERE id='sale2'")).rows[0].commission_status,'approved');assert.equal((await svc.receipt(b,{operation_id:body.operation_id})).receipt,null);
 });
 test('HTTP gates and no approval/payout endpoints',async()=>{
  const express=require('express');const routes=load('../src/routes/nativeAffiliateConsole.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async(_u,b)=>({brand:{active:true},maintenance_mode:false,modules:{affiliates:true},features:{affiliates:b!=='b'}})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeAffiliateConsole':mod,'../services/nativeOrderOperations':errors});
  const app=express();app.use(express.json());app.use('/api/affiliates-native',routes.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,headers,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/affiliates-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{assert.equal((await post('/summary',{},{})).status,401);assert.equal((await post('/summary',{Authorization:'Bearer fixture'},{})).status,403);assert.equal((await post('/summary',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);assert.equal((await post('/summary',{...auth,'x-brand-id':'b'},{})).status,403);
   const r=await post('/summary',auth,{});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).financial_actions_enabled,false);assert.equal((await post('/approve',auth,{})).status,404);assert.equal((await post('/payout',auth,{})).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_AFFILIATE_REVIEW_ENABLED;return pg.close();});
}
