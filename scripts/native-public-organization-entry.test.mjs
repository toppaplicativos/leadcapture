import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,JSON,URL,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const mig=n=>readFileSync(new URL('../docs/migrations/'+n,import.meta.url),'utf8');
function bind(q){let n=0;return q.replace(/\?/g,()=>'$'+(++n));}
async function fixture(t){const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());await pg.exec("CREATE ROLE anon; CREATE ROLE authenticated; CREATE TABLE plans(id text PRIMARY KEY,slug text,price_cents integer,billing_type text,interval text,is_active boolean); INSERT INTO plans VALUES('plan-1','pro',9900,'subscription','monthly',true);");await pg.exec(mig('native-brand-onboarding.sql'));await pg.exec(mig('native-signup-test.sql'));const pool=()=>({getConnection:async()=>({query:async(q,a=[])=>{const x=await pg.query(bind(q),a);const m={affectedRows:Number(x.affectedRows??0)};return [/^\s*SELECT/i.test(q)?x.rows:m,m]},release(){}})});process.env.NATIVE_BRAND_ONBOARDING_ENABLED='true';process.env.NATIVE_SIGNUP_TEST_ENABLED='true';process.env.NATIVE_SIGNUP_TEST_ACK='isolated-checkout';t.after(()=>{delete process.env.NATIVE_BRAND_ONBOARDING_ENABLED;delete process.env.NATIVE_SIGNUP_TEST_ENABLED;delete process.env.NATIVE_SIGNUP_TEST_ACK});return {pg,pool};}
const intake={operation_id:'1'.repeat(32),customer_name:'Fictício',customer_phone:'85912345678',customer_email:'qa@example.invalid',brand_name:'Aurora Teste',product_name:'Kit QA',sales_channels:['WhatsApp'],payment_methods:['PIX'],product_price:'12,50',contact_consent:true};
test('public brand intake validates and retains exact receipt; no duplicate on lost response, no PII in receipt',async t=>{
 const{pg,pool}=await fixture(t),{NativeBrandOnboarding}=load('../src/services/nativeBrandOnboarding.ts',{'../config/database':{getPool:pool}}),api=new NativeBrandOnboarding(pool);
 const a=await api.submit(intake),b=await new NativeBrandOnboarding(pool).submit(intake);assert.equal(a.receipt,b.receipt);assert.equal(a.status,'received');assert.equal(a.operation_id,intake.operation_id);assert.deepEqual(Object.keys(a).sort(),['operation_id','receipt','status','success']);
 const row=(await pg.query('SELECT payload,brand_slug,status FROM brand_onboarding_submissions')).rows[0];assert.equal(row.brand_slug,'aurora-teste');assert.equal(row.payload.product_price,'12.50');assert.equal(row.status,'new');
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM brand_onboarding_submissions")).rows[0].n,1);
 await assert.rejects(api.submit({...intake,product_name:'alterado'}),/operation_conflict/);
 await assert.rejects(api.submit({...intake,operation_id:'2'.repeat(32),contact_consent:false}),/invalid_onboarding/);
 await assert.rejects(api.submit({...intake,operation_id:'2'.repeat(32),customer_email:'invalid'}),/invalid_email/);
 await assert.rejects(api.submit({...intake,operation_id:'2'.repeat(32),sales_channels:['spam']}),/invalid_onboarding/);
 await assert.rejects(api.submit({...intake,url:'https://invalid'}),/invalid_onboarding/);
 assert.equal((await pg.query("SELECT has_table_privilege('anon','brand_onboarding_submissions','SELECT') AS v")).rows[0].v,false);
});
test('intake fails closed if disabled/migration missing',async t=>{
 const{pg,pool}=await fixture(t),{NativeBrandOnboarding}=load('../src/services/nativeBrandOnboarding.ts',{'../config/database':{getPool:pool}}),api=new NativeBrandOnboarding(pool);
 delete process.env.NATIVE_BRAND_ONBOARDING_ENABLED;await assert.rejects(api.submit(intake),/intake_disabled/);process.env.NATIVE_BRAND_ONBOARDING_ENABLED='true';await pg.exec('DROP TABLE native_brand_onboarding_operations');await assert.rejects(api.submit(intake),/intake_storage_unavailable/);
});
const signup={operation_id:'3'.repeat(32),name:'QA',brand_name:'Aurora QA',email:'qa@example.invalid',plan_slug:'pro',price_cents:9900,billing_type:'subscription',confirm_test:true};
test('test checkout recovers the exact provider receipt after ambiguous response, no account or real email',async t=>{
 const{pg,pool}=await fixture(t),{NativeSignupTest}=load('../src/services/nativeSignupTest.ts',{'../config/database':{getPool:pool}});
 let calls=0,paid=false,loss=true;const operations=new Map();
 const provider={async create(plan,op,email){calls++;assert.equal(plan.price_cents,9900);assert.equal(email,'qa@example.invalid');const r=operations.get(op)??{id:'cs_test_fixture123456789',url:'https://checkout.stripe.com/c/pay/fixture'};operations.set(op,r);if(loss){loss=false;throw Error('response lost')}return r;},async status(id){return {id,operation:signup.operation_id,payment_status:paid?'paid':'unpaid',livemode:false};}};
 const api=new NativeSignupTest(provider,pool);
 await assert.rejects(api.start(signup),/checkout_unconfirmed/);const recovered=await api.start(signup),repeated=await api.start(signup);
 assert.equal(recovered.checkout_url,repeated.checkout_url);assert.equal(calls,2);assert.equal(operations.size,1);
 const status=await api.status('cs_test_fixture123456789');assert.equal(status.paid,false);assert.equal(status.ready,false);paid=true;assert.equal((await api.status('cs_test_fixture123456789')).paid,true);
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM native_signup_test_intents")).rows[0].n,1);
 await assert.rejects(api.start({...signup,name:'different'}),/operation_conflict/);
 await assert.rejects(api.start({...signup,operation_id:'4'.repeat(32),email:'real@gmail.com'}),/invalid_signup/);
 await assert.rejects(api.status('cs_test_otherreceipt12345'),/session_unavailable/);
 assert.equal((await pg.query("SELECT has_table_privilege('anon','native_signup_test_intents','SELECT') AS v")).rows[0].v,false);
});
test('changed plan price and unavailable pilot fail before provider call; no auto retry after deadline',async t=>{
 const{pg,pool}=await fixture(t),{NativeSignupTest}=load('../src/services/nativeSignupTest.ts',{'../config/database':{getPool:pool}});let calls=0,clock=new Date("2026-12-31T00:00:00Z");const provider={async create(){calls++;throw Error('uncertain')},async status(){throw Error('unused')}};
 const api=new NativeSignupTest(provider,pool,()=>clock);
 await assert.rejects(api.start({...signup,price_cents:8900}),/quote_changed/);assert.equal(calls,0);
 delete process.env.NATIVE_SIGNUP_TEST_ACK;await assert.rejects(api.start(signup),/signup_test_disabled/);assert.equal(calls,0);
 process.env.NATIVE_SIGNUP_TEST_ACK='isolated-checkout';
 await assert.rejects(api.start(signup),/checkout_unconfirmed/);clock=new Date("2026-12-31T01:01:00Z");await assert.rejects(api.start(signup),/attempt_expired/);assert.equal(calls,1);
});
test('legacy public signup status no longer issues a token or treats completed unpaid checkout as paid',async t=>{
 const express=require('express');let payment='unpaid',queries=0,created=0;
 class FakeStripe{constructor(){this.checkout={sessions:{retrieve:async(id)=>({id,status:'complete',payment_status:payment,metadata:{signup_email:'qa@example.invalid',plan_id:'p'}}),create:async()=>{created++;throw Error('not expected')}}};}}
 const r=load('../src/routes/publicSignup.ts',{
  bcryptjs:{hash:async()=>{throw Error('not expected')}},
  stripe:FakeStripe,'../services/master':{masterService:{getSetting:async()=> 'sk_test_fixture'}},
  '../config/database':{query:async()=>[],queryOne:async(sql,args)=>{queries++;assert.match(sql,/checkout_session/);assert.equal(args[2],'cs_test_123456789012345');return {id:'qa'};}},
  '../utils/logger':{logger:{}},'../services/platformTools':{getPlatformTools:async()=>{throw Error('flags unavailable')}}
 }).default;
 const app=express();app.use(express.json());app.use('/api/public',r);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.on('listening',r));t.after(()=>server.close());const origin='http://127.0.0.1:'+server.address().port+'/api/public';
 const first=await fetch(origin+'/signup/session/cs_test_123456789012345');assert.equal(first.status,200);assert.deepEqual(await first.json(),{paid:false,ready:false});assert.equal(queries,0);
 payment='paid';const second=await fetch(origin+'/signup/session/cs_test_123456789012345');assert.equal(second.status,200);assert.equal(second.headers.get('cache-control'),'no-store');assert.deepEqual(await second.json(),{paid:true,ready:true});assert.equal(queries,1);
 const disabled=await fetch(origin+'/signup',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({name:'QA',email:'qa@example.invalid',password:'fake-password',plan_slug:'pro'})});assert.equal(disabled.status,503);assert.equal(created,0);
 const react=readFileSync(new URL('../frontend/src/pages/CadastroSucessoPage.tsx',import.meta.url),'utf8');assert.doesNotMatch(react,/localStorage\.setItem|d\.token/);
});

test('signup webhook does not provision a complete but unpaid public checkout',()=>{
 const s=readFileSync(new URL('../src/routes/stripeWebhook.ts',import.meta.url),'utf8');
 assert.match(s,/case "checkout.session.async_payment_succeeded"/);
 const guard=s.indexOf('!userId && metadata.signup_email && session.payment_status !== "paid"');
 assert.ok(guard>0&&guard<s.indexOf('INSERT INTO users'));
});
test('lost public intake receipt can be reread; retire blocks an unsent delayed request and never hides committed result',async t=>{
 const{pg,pool}=await fixture(t),{NativeBrandOnboarding}=load('../src/services/nativeBrandOnboarding.ts',{'../config/database':{getPool:pool}}),api=new NativeBrandOnboarding(pool);
 const a=await api.submit(intake);
 const found=await new NativeBrandOnboarding(pool).receipt({operation_id:intake.operation_id,retire:true});
 assert.equal(found.status,'received');assert.equal(found.receipt,a.receipt);
 const op='9'.repeat(32);assert.equal((await api.receipt({operation_id:op,retire:false})).status,'unknown');
 const retired=await api.receipt({operation_id:op,retire:true});assert.equal(retired.status,'retired');assert.equal(retired.receipt,null);
 await assert.rejects(api.submit({...intake,operation_id:op}),/operation_retired/);
 assert.equal((await pg.query('SELECT count(*)::int AS n FROM brand_onboarding_submissions')).rows[0].n,1);
});
