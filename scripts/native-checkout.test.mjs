import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,URL,URLSearchParams,AbortSignal,TextDecoder,fetch,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const postalModule=load('../src/services/nativePostal.ts');
test('postal parser rejects mismatched CEP, does not assert distance or accept fake coordinates', async()=>{
 const reference={cep:"60123456",city:"Fortaleza",state:"CE",street:"Rua QA",neighborhood:"QA",location:{coordinates:{latitude:"-3",longitude:"-38"}}};
 const good=postalModule.parsePostal("brasilapi","60123456",reference);
 assert.equal(good.status,"found");assert.equal(good.reference.city,"Fortaleza");assert.ok(!JSON.stringify(good).includes("coordinates"));
 assert.equal(postalModule.parsePostal("brasilapi","60123457",reference).status,"unavailable");
 assert.equal(postalModule.parsePostal("viacep","60123456",{erro:true}).status,"not_found");
 let called=0;
 const result=await postalModule.fetchPostal("viacep","60123456",async(url,options)=>{
  called++;assert.equal(url,"https://viacep.com.br/ws/60123456/json/");assert.equal(options.redirect,"error");
  return new Response(JSON.stringify({cep:"60123-456",localidade:"Fortaleza",uf:"CE",logradouro:"",bairro:""}),{status:200});
 });
 assert.equal(called,1);assert.equal(result.status,"found");
 assert.equal(postalModule.comparePostal(result.reference,{cep:"60123456",city:"Fortaleza",state:"CE",street:"Rua QA",district:"QA"}),"partial");
 assert.equal((await postalModule.fetchPostal("viacep","60123456",async()=>new Response("{}",{status:429}))).status,"unavailable");
});
const pricing=load('../src/services/productVolumePricing.ts');
const basic=load('../src/services/nativeOrderOperations.ts',{'../config/database':{},'./productVolumePricing':pricing});

if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null};
 const order=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':pricing});
 const offer=load('../src/services/offerCatalog.ts',{'../config/database':db,'../utils/logger':{logger:{warn(){}}}});
 const storefront=load('../src/services/nativeStorefront.ts',{'../config/database':db,'./offerCatalog':offer});
 const stripe=load('../src/services/nativeStripeTestGateway.ts');
 const {NativeCheckout,parseCheckout}=load('../src/services/nativeCheckout.ts',{'../config/database':db,'./nativeOrderOperations':order,'./nativeStorefront':storefront,'./nativeStripeTestGateway':stripe,'./nativePostal':postalModule});
 const svc=new NativeCheckout(),admin=new order.NativeOrderOperations();
 await pg.exec(`
 CREATE TABLE clients(id text primary key,user_id text,brand_id text,name text,phone text,email text,is_active boolean);
 INSERT INTO clients VALUES ('ca','owner','a','QA','+55 85 90000-0000','qa@example.invalid',true),('cb','owner','b','PRIVATE','5585900000000',null,true),('cc','owner','a','Suffix','5586900000000',null,true);
 CREATE TABLE products(cta_type text DEFAULT 'buy',id text primary key,user_id text,brand_id text,name text,price numeric,promo_price numeric,unit text,type text,metadata_json jsonb,stock_quantity int,stock_threshold_low int,stock_status text,active boolean,updated_at timestamp);
 CREATE TABLE commerce_products(id text primary key,user_id text,brand_id text,nome text,tipo text,estoque int,preco numeric,preco_promocional numeric,ativo boolean,updated_at timestamp);
 CREATE TABLE product_variants(id text primary key,product_id text,is_active boolean);
 CREATE TABLE inventory(id text primary key,user_id text,brand_id text,product_id text,stock_current int,stock_reserved int,stock_available int,stock_min int,updated_at timestamp);
 CREATE TABLE commerce_orders(id text primary key,user_id text,brand_id text,valor_total numeric,subtotal numeric,desconto numeric,forma_pagamento text,status_pedido text,origem text,customer_name text,customer_phone text,customer_email text,cupom_codigo text,checkout_token text unique,checkout_expires_at timestamp,payment_link text,data_criacao timestamp,data_pagamento timestamp,updated_at timestamp);
 CREATE TABLE commerce_order_items(id bigserial primary key,order_id text,product_id text,nome text,quantidade int,valor_unitario numeric,valor_total numeric,metadata_json jsonb);
 CREATE TABLE commerce_order_events(id bigserial primary key,order_id text,event_type text);
 CREATE TABLE order_management_meta(order_id text primary key,user_id text,brand_id text,store_id text,origin text,channel text,created_by text,notes text,business_status text,payment_status text,delivery_status text,updated_at timestamp);
 CREATE TABLE order_management_timeline(id bigserial primary key,order_id text,user_id text,brand_id text,status text,event_key text,actor_type text,updated_by text,payload_json jsonb,timestamp timestamp default now());
 CREATE TABLE order_dispatch_status(order_id text primary key,user_id text,brand_id text,logistic_status text,updated_at timestamp);
 CREATE TABLE stock_reservations(id text primary key,product_id text,user_id text,brand_id text,order_id text,quantity int,status text,updated_at timestamp);
 CREATE TABLE stock_movements(id bigserial primary key,product_id text,delta int,reason text,balance_after int,order_id text,user_id text,meta_json jsonb);
 CREATE TABLE inventory_movements(id text primary key,product_id text,user_id text,brand_id text,type text,quantity int,stock_before int,stock_after int,source text,reference_id text,reason text,created_by text);
 INSERT INTO products(id,user_id,brand_id,name,price,promo_price,unit,type,metadata_json,stock_quantity,stock_threshold_low,stock_status,active,updated_at) VALUES ('p1','owner','a','Kit QA',100,80,'unidade','physical','{}',10,2,'in_stock',true,now()),('p2','owner','a','Item não rastreado QA',20,null,'unidade','physical_product','{}',null,5,'unlimited',true,now()),('foreign','owner','b','PRIVATE',1,null,'unidade','physical','{}',20,2,'in_stock',true,now()),('variant','owner','a','Variante',10,null,'unidade','physical','{}',null,5,'unlimited',true,now()),('unbound','owner',null,'UNASSIGNED',1,null,'unidade','physical','{}',null,5,'unlimited',true,now());
 INSERT INTO product_variants VALUES ('v1','variant',true);
 INSERT INTO inventory VALUES ('i1','owner','a','p1',10,0,10,2,now()),('if','owner','b','foreign',20,0,20,2,now());
 `);

 await pg.exec(`
 CREATE TABLE brand_units(id text primary key,user_id text,name text,logo_url text,cover_image text,slogan text,primary_color text,status text);
 CREATE TABLE storefront_stores(id text primary key,slug text,name text,brand_json jsonb,theme_json jsonb,owner_user_id text,brand_id text,status text);
 CREATE TABLE storefront_slug_aliases(slug text primary key,store_id text);
 CREATE TABLE storefront_products(id text primary key,store_id text,slug text,name text,description text,category text,price numeric,compare_at_price numeric,currency text,images_json jsonb,variants_json jsonb,metadata_json jsonb,is_active boolean,position int);
 CREATE TABLE categories(id text primary key,user_id text,brand_id text,name text);
 CREATE TABLE coupons(id text primary key,brand_id text,code text,discount_type text,discount_value numeric,min_subtotal numeric,max_discount_cap numeric,applies_to text,starts_at timestamp,expires_at timestamp,usage_limit_total int,usage_limit_per_customer int,used_count int,active boolean,updated_at timestamp);
 CREATE TABLE coupon_redemptions(coupon_id text,order_id text unique,customer_id text,subtotal numeric,discount_applied numeric);
 CREATE TABLE affiliates(id text primary key,brand_id text,coupon_code text,status text);
 INSERT INTO brand_units VALUES ('a','owner','Aurora',null,null,null,null,'active'),('b','owner','Outra',null,null,null,null,'active');
 INSERT INTO storefront_stores VALUES ('sa','aurora','Aurora','{}','{}','owner','a','active'),('sb','outra','Outra','{}','{}','owner','b','active');
 INSERT INTO storefront_products VALUES ('l1','sa','kit','Kit QA','Kit',null,80,100,'BRL','[]','[]','{"source_product_id":"p1"}',true,1),('lf','sb','foreign','Outro','Outro',null,1,null,'BRL','[]','[]','{"source_product_id":"foreign"}',true,1);
 INSERT INTO coupons VALUES ('c1','a','QA10','percentage',10,10,null,'all',null,null,2,null,0,true,now()),('cb','b','QA10','fixed',99,null,null,'all',null,null,null,null,0,true,now());
 `);
 await pg.exec("CREATE ROLE anon; CREATE ROLE authenticated");
 for(const f of ['native-order-operations','native-inventory-operations','native-public-checkout','native-checkout-holds','native-checkout-stripe-test','native-checkout-tracking','native-checkout-postal'])await pg.exec(readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
 const raw=()=>({store_id:'sa',customer:{name:'Cliente QA',phone:'85900000000',email:'qa@example.invalid'},items:[{listing_id:'l1',quantity:2,price_cents:8000}],fulfillment:{method:'delivery',cep:'60123-456',street:'Rua QA',number:'10',district:'QA',city:'Fortaleza',state:'CE',complement:''},coupon:'QA10',payment:'pix',consent:true});
 const quote=async(input=raw())=>svc.publicQuote('aurora',input);
 const submit=async(q,input=raw())=>svc.submit('aurora',{operation:q.operation,quote_revision:q.quote_revision,checkout:input,confirm:true});
 const stock=async()=>(await pg.query("SELECT stock_current,stock_reserved,stock_available FROM inventory WHERE id='i1'")).rows[0];
 const counts=async()=>(await pg.query("SELECT (SELECT COUNT(*) FROM commerce_orders) AS orders,(SELECT COUNT(*) FROM native_checkout_receipts WHERE order_id IS NOT NULL) AS receipts,(SELECT used_count FROM coupons WHERE id='c1') AS uses")).rows[0];
 const scope={userId:'owner',brandId:'a'};
 let created,q1;
 test('disabled by default, independent flag, store scope and product stock pilot',async()=>{
   process.env.NATIVE_PUBLIC_CHECKOUT_KEY='ab'.repeat(32);
   delete process.env.NATIVE_PUBLIC_CHECKOUT_ENABLED;
   await assert.rejects(svc.options('aurora','sa'),e=>e.code==='checkout_disabled');
   process.env.NATIVE_PUBLIC_CHECKOUT_ENABLED='true';
   await assert.rejects(quote(),e=>e.code==='pilot_disabled');
   await pg.exec(`INSERT INTO native_order_pilot_brands VALUES ('owner','a',true); INSERT INTO native_checkout_pilot_stores(store_id,user_id,brand_id,enabled,pickup_address,payment_methods,delivery_prefixes,delivery_cents,pending_limit) VALUES ('sa','owner','a',true,'Rua QA 10','["pix","cartao"]','["60123"]',1200,1)`);
   await assert.rejects(quote(),e=>e.code==='cart_changed');
   await pg.exec("INSERT INTO native_inventory_pilot_products VALUES ('p1','owner','a',true)");
   assert.equal((await svc.options('aurora','sa')).delivery,true);
   await assert.rejects(svc.options('aurora','sb'),e=>e.code==='store_not_found');
   for(const input of [{...raw(),store_id:'sb'},{...raw(),items:[{listing_id:'lf',quantity:1,price_cents:100}]},{...raw(),user_id:'other'},{...raw(),consent:false},{...raw(),customer:{...raw().customer,name:'a'}},{...raw(),items:[{listing_id:'l1',quantity:2,price_cents:1}]}])await assert.rejects(quote(input));
   assert.deepEqual(await counts(),{orders:0,receipts:0,uses:0});
 });
 test('delivery CEP policy, coupon scope and limits, non-mutating quote and strict result',async()=>{
   const q=await quote();assert.equal(q.total_cents,15600);assert.equal(q.subtotal_cents,16000);assert.equal(q.discount_cents,1600);assert.equal(q.shipping_cents,1200);
   assert.ok(!JSON.stringify(q).includes('qa@example.invalid'));assert.deepEqual(await counts(),{orders:0,receipts:0,uses:0});
   await assert.rejects(quote({...raw(),fulfillment:{...raw().fulfillment,cep:'99999-999'}}),e=>e.code==='delivery_unavailable');
   await pg.exec("UPDATE coupons SET usage_limit_per_customer=1 WHERE id='c1'");await assert.rejects(quote(),e=>e.code==='coupon_unavailable');
   await pg.exec("UPDATE coupons SET usage_limit_per_customer=NULL WHERE id='c1'; INSERT INTO affiliates VALUES ('f','a','QA10','active')");
   await assert.rejects(quote(),e=>e.code==='coupon_unavailable');await pg.exec("DELETE FROM affiliates");
 });
 test('changed quote, forged operation, and rollback on late order failure',async()=>{
   const q=await quote();await pg.exec("UPDATE native_checkout_pilot_stores SET delivery_cents=1300 WHERE store_id='sa'");
   await assert.rejects(submit(q),e=>e.code==='quote_changed');await pg.exec("UPDATE native_checkout_pilot_stores SET delivery_cents=1200 WHERE store_id='sa'");
   await assert.rejects(svc.submit('aurora',{operation:'a'.repeat(64),quote_revision:q.quote_revision,checkout:raw(),confirm:true}),e=>e.code==='invalid_operation');
   const before=await stock();await pg.exec("ALTER TABLE native_checkout_fulfillment ADD CONSTRAINT simulated_fail CHECK (method <> 'delivery')");
   await assert.rejects(submit(q));await pg.exec("ALTER TABLE native_checkout_fulfillment DROP CONSTRAINT simulated_fail");
   assert.deepEqual(await stock(),before);assert.deepEqual(await counts(),{orders:0,receipts:0,uses:0});
 });
 test('atomic order/reservation/coupon; replay, lost ACK and bounded unpaid order capacity',async()=>{
   q1=await quote();created=await submit(q1);assert.equal(created.stage,'awaiting_payment');assert.equal(created.total_cents,15600);
   assert.equal((await submit(q1)).order_id,created.order_id);assert.equal((await svc.recover('aurora',{store_id:'sa',operation:q1.operation,retire:false})).order_id,created.order_id);
   assert.deepEqual(await stock(),{stock_current:10,stock_reserved:2,stock_available:8});assert.deepEqual(await counts(),{orders:1,receipts:1,uses:1});
   const row=(await pg.query("SELECT status_pedido,origem,payment_link,data_pagamento,valor_total FROM commerce_orders")).rows[0];assert.equal(row.status_pedido,'aguardando_pagamento');assert.equal(row.origem,'checkout_web');assert.equal(row.payment_link,null);assert.equal(row.data_pagamento,null);assert.equal(Number(row.valor_total),156);
   await assert.rejects(submit(await quote()),e=>e.code==='checkout_busy');
   await assert.rejects(svc.recover('outra',{store_id:'sb',operation:q1.operation,retire:false}),e=>e.code==='invalid_operation');
   await assert.rejects(submit(q1,{...raw(),customer:{...raw().customer,name:'Changed'}}),e=>e.code==='operation_conflict');
 });
 test('manual admin payment deducts exactly once; retired unknown never creates an order',async()=>{
   const paid=await admin.transition(scope,created.order_id,{operation_id:'a'.repeat(32),revision:1,action:'record_payment',confirm:true,payment_reference:'QA manual',amount_cents:15600});
   assert.equal(paid.stage,'paid_manual');assert.equal((await svc.recover('aurora',{store_id:'sa',operation:q1.operation,retire:false})).stage,'paid_manual');assert.deepEqual(await stock(),{stock_current:8,stock_reserved:0,stock_available:8});
   const q=await quote();assert.equal((await svc.recover('aurora',{store_id:'sa',operation:q.operation,retire:false})).stage,'unknown');
   assert.equal((await svc.recover('aurora',{store_id:'sa',operation:q.operation,retire:true})).stage,'retired');await assert.rejects(submit(q),e=>e.code==='operation_conflict');
   assert.deepEqual(await counts(),{orders:1,receipts:1,uses:1});
 });
 test('pickup no freight; coupon cap reached and cancellation restores inventory',async()=>{
   const input={...raw(),fulfillment:{method:'pickup'}},q=await quote(input);assert.equal(q.shipping_cents,0);const o=await submit(q,input);
   await assert.rejects(quote(),e=>e.code==='coupon_unavailable');
   await admin.transition(scope,o.order_id,{operation_id:'b'.repeat(32),revision:1,action:'cancel',confirm:true});
   assert.deepEqual(await stock(),{stock_current:8,stock_reserved:0,stock_available:8});assert.deepEqual(await counts(),{orders:2,receipts:2,uses:2});
 });
 test('club and canonical advanced pricing do not silently fall back to simple checkout',async()=>{
   await pg.exec("CREATE TABLE subscriber_club_config(brand_id text primary key,enabled boolean); INSERT INTO subscriber_club_config VALUES ('a',true)");
   await assert.rejects(svc.options('aurora','sa'),e=>e.code==='checkout_disabled');
   await pg.exec(`UPDATE subscriber_club_config SET enabled=false; ALTER TABLE products ADD COLUMN configurator_json jsonb; UPDATE native_inventory_pilot_products SET enabled=false WHERE product_id='p1'; UPDATE products SET configurator_json='{"enabled":true}' WHERE id='p1'; UPDATE native_inventory_pilot_products SET enabled=true WHERE product_id='p1'`);
   await assert.rejects(quote({...raw(),coupon:''}),e=>e.code==='cart_changed');
   await pg.exec("UPDATE native_inventory_pilot_products SET enabled=false WHERE product_id='p1'; UPDATE products SET configurator_json=NULL WHERE id='p1'; UPDATE native_inventory_pilot_products SET enabled=true WHERE product_id='p1'");
 });
 test('optional timed hold publishes deadline; expired manual payment denied; release stock and coupon once',async()=>{
   process.env.NATIVE_CHECKOUT_HOLDS_ENABLED='true';
   await pg.exec("UPDATE coupons SET usage_limit_total=10 WHERE id='c1'; INSERT INTO native_checkout_hold_pilot_stores VALUES ('sa','owner','a',true,15)");
   assert.equal((await svc.options('aurora','sa')).reservation_minutes,15);
   const input=raw(),q=await quote(input),o=await submit(q,input);
   assert.equal(q.reservation_minutes,15);assert.equal(o.reservation_state,'held');
   assert.ok(Date.parse(o.reservation_expires_at)>Date.now());
   assert.deepEqual(await stock(),{stock_current:8,stock_reserved:2,stock_available:6});
   const uses=(await counts()).uses;
   await pg.query("UPDATE native_checkout_holds SET expires_at=now()-interval '1 minute' WHERE order_id=$1",[o.order_id]);
   const stage=await admin.state(scope,o.order_id);assert.equal(stage.reservation_due,true);assert.ok(!stage.actions.includes('record_payment'));assert.ok(stage.actions.includes('cancel'));
   await assert.rejects(admin.transition(scope,o.order_id,{operation_id:'c'.repeat(32),revision:1,action:'record_payment',confirm:true,payment_reference:'late QA',amount_cents:o.total_cents}),e=>e.code==='reservation_expired');
   const expired=await svc.recover('aurora',{store_id:'sa',operation:q.operation,retire:false});
   assert.equal(expired.stage,'cancelled');assert.equal(expired.reservation_state,'released');assert.equal(expired.reservation_release_reason,'expired');
   assert.deepEqual(await stock(),{stock_current:8,stock_reserved:0,stock_available:8});assert.equal((await counts()).uses,uses-1);
   assert.equal((await submit(q,input)).stage,'cancelled');assert.equal((await counts()).uses,uses-1);
   assert.equal((await pg.query("SELECT count(*)::int n FROM coupon_redemptions WHERE order_id=$1",[o.order_id])).rows[0].n,1);
   assert.equal((await pg.query("SELECT count(*)::int n FROM order_management_timeline WHERE order_id=$1 AND event_key='native.checkout.expired'",[o.order_id])).rows[0].n,1);
 });
 test('worker expiration is gated and can release an unattended hold exactly once, no real charge',async()=>{
   const input={...raw(),coupon:''},q=await quote(input),o=await submit(q,input);
   await pg.query("UPDATE native_checkout_holds SET expires_at=now()-interval '1 minute' WHERE order_id=$1",[o.order_id]);
   await assert.rejects(svc.expireDue(),e=>e.code==='hold_worker_disabled');
   process.env.NATIVE_CHECKOUT_HOLD_WORKER_ENABLED='true';
   assert.deepEqual({...await svc.expireDue(3)},{checked:1,released:1,review:0});
   assert.deepEqual({...await svc.expireDue(3)},{checked:0,released:0,review:0});
   assert.deepEqual(await stock(),{stock_current:8,stock_reserved:0,stock_available:8});
   assert.equal((await svc.recover('aurora',{store_id:'sa',operation:q.operation,retire:false})).reservation_release_reason,'expired');
 });
 test('paid-before-deadline settles hold; no expiry or coupon release on paid order',async()=>{
   const q=await quote(raw()),o=await submit(q,raw());
   const uses=(await counts()).uses;
   const paid=await admin.transition(scope,o.order_id,{operation_id:'d'.repeat(32),revision:1,action:'record_payment',confirm:true,payment_reference:'QA on time',amount_cents:o.total_cents});
   assert.equal(paid.stage,'paid_manual');
   await pg.query("UPDATE native_checkout_holds SET expires_at=now()-interval '1 minute' WHERE order_id=$1",[o.order_id]);
   assert.deepEqual({...await svc.expireDue()},{checked:0,released:0,review:0});
   assert.equal((await svc.recover('aurora',{store_id:'sa',operation:q.operation,retire:false})).reservation_state,'settled');
   assert.equal((await counts()).uses,uses);
   assert.deepEqual(await stock(),{stock_current:6,stock_reserved:0,stock_available:6});
 });
 test('reconciliation issue retains stock and coupon atomically; storefront options stay usable',async()=>{
   const q=await quote(raw()),o=await submit(q,raw()),before=await stock(),uses=(await counts()).uses;
   await pg.query("UPDATE native_checkout_holds SET expires_at=now()-interval '1 minute' WHERE order_id=$1",[o.order_id]);
   await pg.exec("UPDATE coupons SET used_count=0 WHERE id='c1'");
   assert.deepEqual({...await svc.expireDue()}, {checked:1,released:0,review:1});
   assert.deepEqual(await stock(),before);
   assert.equal((await admin.state(scope,o.order_id)).stage,'awaiting_payment');
   assert.equal((await svc.options('aurora','sa')).reservation_minutes,15);
   assert.deepEqual(await stock(),before);
   await pg.query("UPDATE coupons SET used_count=$1 WHERE id='c1'",[uses]);
   assert.deepEqual({...await svc.expireDue()},{checked:1,released:1,review:0});
   assert.deepEqual(await stock(),{stock_current:6,stock_reserved:0,stock_available:6});
 });
 const sessions=new Map();
 let providerCreates=0,providerReads=0,loseStart=false;
 const fakeGateway={
  configuredAccount:()=>process.env.NATIVE_CHECKOUT_GATEWAY_TEST_ENABLED==='true'?'acct_QA123':null,
  returnOrigin:()=> 'https://qa.example.test',
  create:async i=>{
   providerCreates++;
   let session=sessions.get(i.id);
   if(!session){
    const sid='cs_test_'+i.id.replace(/-/g,'');
    session={id:sid,object:'checkout.session',livemode:false,mode:'payment',currency:'brl',
     amount_total:i.amount_cents,expires_at:Math.floor(new Date(i.expires_at).getTime()/1000),
     client_reference_id:i.id,success_url:i.return_url,cancel_url:i.return_url,metadata:stripe.gatewayMetadata(i),payment_method_types:['card'],
     status:'open',payment_status:'unpaid',payment_intent:null,url:'https://checkout.stripe.com/c/pay/'+sid};
    sessions.set(i.id,session);
   }
   if(loseStart){loseStart=false;throw new Error('fixture interrupted ACK');}
   return session;
  },
  retrieve:async(i,sid)=>{providerReads++;const s=sessions.get(i.id);if(!s||s.id!==sid)throw Error('not found');return s;},
  expire:async(i,sid)=>{const s=sessions.get(i.id);assert.equal(s.id,sid);if(s.status==='open'){s.status='expired';s.url=null;}}
 };
 const gatewaySvc=new NativeCheckout(fakeGateway);
 const gatewayInput=()=>({...raw(),coupon:'',payment:'cartao_online_teste'});
 const gatewayQuote=()=>gatewaySvc.publicQuote('aurora',gatewayInput());
 const gatewaySubmit=q=>gatewaySvc.submit('aurora',{operation:q.operation,quote_revision:q.quote_revision,checkout:gatewayInput(),confirm:true});
 const gatewayRaw=q=>({store_id:'sa',operation:q.operation});
 const getIntent=async orderId=>(await pg.query("SELECT * FROM native_gateway_test_intents WHERE order_id=$1",[orderId])).rows[0];
 // Ephemeral fixture credentials are generated at runtime; never real provider secrets.
 const webhookSecret=['whsec',crypto.randomBytes(16).toString('hex')].join('_');
 const webhook=(i,eventId='evt_Test123456',bad=false)=>{
  const raw=Buffer.from(JSON.stringify({id:eventId,object:'event',livemode:false,type:'checkout.session.completed',data:{object:{object:'checkout.session',id:sessions.get(i.id).id,metadata:{leadcapture_intent:i.id}}}}));
  const t=Math.floor(Date.now()/1000),sig=crypto.createHmac('sha256',webhookSecret).update(t+'.').update(raw).digest('hex');
  return gatewaySvc.gatewayWebhook(raw,'t='+t+',v1='+(bad?'0'.repeat(64):sig));
 };
 test('gateway test opt-in, immutable intent and no provider call during quote/submit',async()=>{
  delete process.env.NATIVE_CHECKOUT_GATEWAY_TEST_ENABLED;
  await assert.rejects(gatewayQuote(),e=>e.code==='payment_unavailable');
  process.env.NATIVE_CHECKOUT_GATEWAY_TEST_ENABLED='true';process.env.NATIVE_CHECKOUT_TEST_DB_ACK='isolated-test-database';
  assert.ok(!(await gatewaySvc.options('aurora','sa')).payments.includes('cartao_online_teste'));
  await pg.exec("INSERT INTO native_gateway_test_stores VALUES ('sa','owner','a',true,'acct_QA123')");
  const opts=await gatewaySvc.options('aurora','sa');assert.equal(opts.gateway_test_available,true);assert.ok(opts.payments.includes('cartao_online_teste'));
  const q=await gatewayQuote();assert.equal(q.payment_timing,'gateway_test');assert.equal(q.reservation_minutes,45);
  const o=await gatewaySubmit(q);assert.equal(o.gateway_state,'reserved');assert.equal(providerCreates,0);
  const i=await getIntent(o.order_id);assert.equal(i.amount_cents,o.total_cents);assert.equal(i.currency,'brl');
  const state=await admin.state(scope,o.order_id);assert.equal(state.gateway_test,true);assert.ok(!state.actions.includes('record_payment')&&!state.actions.includes('cancel'));
  await assert.rejects(admin.transition(scope,o.order_id,{operation_id:'e'.repeat(32),revision:1,action:'record_payment',confirm:true,payment_reference:'unsafe manual',amount_cents:o.total_cents}),e=>e.code==='gateway_managed_payment');
  const opened=await gatewaySvc.gatewayStart('aurora',gatewayRaw(q));assert.equal(opened.gateway_state,'open');assert.ok(opened.gateway_url.startsWith('https://checkout.stripe.com/c/pay/cs_test_'));assert.equal(providerCreates,1);
  assert.equal((await gatewaySvc.gatewayStart('aurora',gatewayRaw(q))).gateway_url,opened.gateway_url);assert.equal(providerCreates,1);
  await assert.rejects(gatewaySvc.gatewayStatus('outra',{store_id:'sb',operation:q.operation}),e=>e.code==='invalid_operation');
  // Invalid or ambiguous snapshots cannot deduct stock; signed test webhook
  // retrieves provider state instead of trusting the event or browser redirect.
  const s=sessions.get(i.id),before=await stock();s.amount_total++;
  assert.equal((await gatewaySvc.gatewayStatus('aurora',gatewayRaw(q))).gateway_state,'review');assert.deepEqual(await stock(),before);
  s.amount_total=i.amount_cents;s.status='complete';s.payment_status='paid';s.url=null;
  s.payment_intent={id:'pi_QATestPayment123',object:'payment_intent',livemode:false,status:'succeeded',currency:'brl',amount:i.amount_cents,amount_received:i.amount_cents,metadata:stripe.gatewayMetadata(i)};
  process.env.NATIVE_STRIPE_TEST_WEBHOOK_SECRET=webhookSecret;
  await assert.rejects(webhook(i,'evt_BadSign123',true),e=>e.code==='gateway_webhook_invalid');
  assert.deepEqual(await stock(),before);
  assert.equal((await webhook(i)).received,true);
  const paid=await gatewaySvc.gatewayStatus('aurora',gatewayRaw(q));assert.equal(paid.stage,'paid_gateway_test');assert.equal(paid.gateway_state,'paid_test');assert.equal(paid.reservation_state,'settled');assert.equal(paid.gateway_url,undefined);
  const after=await stock();assert.equal(after.stock_current,before.stock_current-2);assert.equal(after.stock_reserved,0);
  assert.equal((await webhook(i)).received,true);assert.deepEqual(await stock(),after);
 });
 test('gateway expiration verified before releasing stock; lost start ACK retains hold',async()=>{
  const q=await gatewayQuote(),o=await gatewaySubmit(q),i=await getIntent(o.order_id);
  loseStart=true;const before=providerCreates;
  await assert.rejects(gatewaySvc.gatewayStart('aurora',gatewayRaw(q)),e=>e.code==='gateway_start_unconfirmed');
  assert.equal(providerCreates,before+1);
  assert.equal((await gatewaySvc.gatewayStart('aurora',gatewayRaw(q))).gateway_state,'review');
  assert.equal(providerCreates,before+1);
  await pg.query("UPDATE native_gateway_test_intents SET last_attempt_at=now()-interval '25 seconds' WHERE id=$1",[i.id]);
  const retried=await gatewaySvc.gatewayStart('aurora',gatewayRaw(q));assert.equal(retried.gateway_state,'open');assert.equal(providerCreates,before+2);
  assert.equal(sessions.size,2);
  await pg.query("UPDATE native_checkout_holds SET expires_at=now()-interval '1 minute' WHERE order_id=$1",[o.order_id]);
  // Keep provider and intent matching expiry; simulate terminal provider status.
  const exp=Math.floor(Date.now()/1000)-60;await pg.query("UPDATE native_gateway_test_intents SET expires_at=to_timestamp($1) WHERE id=$2",[exp,i.id]);
  sessions.get(i.id).expires_at=exp;
  assert.deepEqual({...await gatewaySvc.expireDue()},{checked:0,released:0,review:0});
  const reserved=await stock();assert.equal(reserved.stock_reserved,2);
  const released=await gatewaySvc.gatewayStatus('aurora',gatewayRaw(q));assert.equal(released.stage,'cancelled');assert.equal(released.gateway_state,'expired');
  assert.equal((await stock()).stock_reserved,0);assert.equal((await stock()).stock_current,reserved.stock_current);
  assert.equal((await gatewaySvc.gatewayStatus('aurora',gatewayRaw(q))).stage,'cancelled');
 });
 test('unused test reservation expires without provider; unknown start keeps hold until signed payment recovery',async()=>{
  const q=await gatewayQuote(),o=await gatewaySubmit(q),i=await getIntent(o.order_id),calls=providerCreates;
  process.env.NATIVE_CHECKOUT_GATEWAY_TEST_WORKER_ENABLED='true';
  const exp=Math.floor(Date.now()/1000)-60;
  await pg.query("UPDATE native_checkout_holds SET expires_at=to_timestamp($1) WHERE order_id=$2",[exp,o.order_id]);
  await pg.query("UPDATE native_gateway_test_intents SET expires_at=to_timestamp($1) WHERE id=$2",[exp,i.id]);
  const swept=await gatewaySvc.gatewaySweep(3);assert.equal(swept.expired,1);assert.equal(providerCreates,calls);
  assert.equal((await gatewaySvc.recover('aurora',{...gatewayRaw(q),retire:false})).stage,'cancelled');
  const q2=await gatewayQuote(),o2=await gatewaySubmit(q2),i2=await getIntent(o2.order_id);
  loseStart=true;await assert.rejects(gatewaySvc.gatewayStart('aurora',gatewayRaw(q2)),e=>e.code==='gateway_start_unconfirmed');
  await pg.query("UPDATE native_checkout_holds SET expires_at=to_timestamp($1) WHERE order_id=$2",[exp,o2.order_id]);
  await pg.query("UPDATE native_gateway_test_intents SET expires_at=to_timestamp($1),last_checked_at=NULL WHERE id=$2",[exp,i2.id]);
  const before=await stock(),reviews=await gatewaySvc.gatewaySweep();
  assert.equal(reviews.review,1);assert.equal((await getIntent(o2.order_id)).state,'review');assert.deepEqual(await stock(),before);
  const s=sessions.get(i2.id);s.expires_at=exp;s.status='complete';s.payment_status='paid';s.url=null;
  s.payment_intent={id:'pi_QATestPayment456',object:'payment_intent',livemode:false,status:'succeeded',currency:'brl',amount:i2.amount_cents,amount_received:i2.amount_cents,metadata:stripe.gatewayMetadata(i2)};
  await webhook(i2,'evt_Recovery456');
  const verified=await gatewaySvc.gatewayStatus('aurora',gatewayRaw(q2));
  assert.equal(verified.stage,'paid_gateway_test');assert.equal(verified.gateway_state,'paid_test');assert.equal((await stock()).stock_current,before.stock_current-2);
 });
 test('dedicated raw webhook route rejects tamper and accepts signed test event without second deduction',async()=>{
  const express=require('express');
  const routes=load('../src/routes/nativeGatewayTestWebhook.ts',{'../services/nativeCheckout':{NativeCheckout:class{constructor(){return gatewaySvc;}}},'../services/nativeOrderOperations':order});
  const app=express();app.use('/webhook',routes.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  try{
   const i=(await pg.query("SELECT * FROM native_gateway_test_intents WHERE state='paid_test' ORDER BY created_at LIMIT 1")).rows[0];
   const raw=JSON.stringify({id:'evt_RawFixture123',object:'event',livemode:false,type:'checkout.session.completed',data:{object:{object:'checkout.session',id:i.provider_session_id,metadata:{leadcapture_intent:i.id}}}});
   const t=Math.floor(Date.now()/1000),sig=crypto.createHmac('sha256',webhookSecret).update(t+'.').update(raw).digest('hex');
   const post=body=>fetch('http://127.0.0.1:'+server.address().port+'/webhook',{method:'POST',headers:{'content-type':'application/json','stripe-signature':'t='+t+',v1='+sig},body});
   const before=await stock();assert.equal((await post(raw+' ')).status,400);
   const r=await post(raw);assert.equal(r.status,200);assert.equal((await r.json()).received,true);
   assert.equal((await post(raw)).status,200);assert.deepEqual(await stock(),before);
  }finally{await new Promise(r=>server.close(r));}
 });
 test('provider snapshot rejects live mode, foreign metadata, forged URL and nonterminal payment',async()=>{
  const i={id:'intent-qa',order_id:'order-qa',store_id:'sa',amount_cents:10000,expires_at:new Date(Date.now()+45*60000),return_url:'https://qa.example.test/vitrine/aurora'};
  const sid='cs_test_fixtureABCDEF12345',meta=stripe.gatewayMetadata(i);
  const base={id:sid,object:'checkout.session',livemode:false,mode:'payment',currency:'brl',amount_total:i.amount_cents,expires_at:Math.floor(i.expires_at.getTime()/1000),
    client_reference_id:i.id,success_url:i.return_url,cancel_url:i.return_url,metadata:meta,payment_method_types:['card'],status:'open',payment_status:'unpaid',payment_intent:null,url:'https://checkout.stripe.com/c/pay/'+sid};
  assert.equal(stripe.verifiedGatewayState(i,base).state,'open');
  for(const bad of [{...base,livemode:true},{...base,currency:'usd'},{...base,metadata:{...meta,leadcapture_store:'foreign'}},{...base,url:'https://evil.example/c/pay/'+sid},
    {...base,status:'complete',payment_status:'paid'}, {...base,status:'expired',payment_status:'unpaid',payment_intent:{status:'processing'}}]){
   assert.throws(()=>stripe.verifiedGatewayState(i,bad));
  }
  const paid={...base,status:'complete',payment_status:'paid',payment_intent:{object:'payment_intent',id:'pi_QA123456',livemode:false,status:'succeeded',currency:'brl',amount:10000,amount_received:9999,metadata:meta}};
  assert.throws(()=>stripe.verifiedGatewayState(i,paid));
  paid.payment_intent.amount_received=10000;
  assert.equal(stripe.verifiedGatewayState(i,paid).state,'paid_test');
 });
 test('test-only adapter uses fixed Stripe API, verifies account, sends stable idempotency and never calls live key',async()=>{
  const calls=[];
  process.env.NATIVE_STRIPE_TEST_KEY=['sk','live',crypto.randomBytes(16).toString('hex')].join('_');process.env.NATIVE_STRIPE_TEST_ACCOUNT='acct_QA123';
  process.env.NATIVE_GATEWAY_TEST_RETURN_ORIGIN='https://qa.example.test';
  const adapter=new stripe.StripeTestGateway(async(url,init)=>{calls.push({url,init});return new Response(JSON.stringify(url.endsWith('/account')?{object:'account',id:'acct_QA123'}:{object:'checkout.session'}),{status:200});});
  const i={id:'intent-qa',order_id:'order-qa',store_id:'sa',provider_account:'acct_QA123',amount_cents:10000,expires_at:new Date(Date.now()+45*60000),return_url:'https://qa.example.test/vitrine/aurora'};
  await assert.rejects(adapter.create(i));assert.equal(calls.length,0);
  process.env.NATIVE_STRIPE_TEST_KEY=['sk','test',crypto.randomBytes(16).toString('hex')].join('_');
  await adapter.create(i);
  assert.equal(calls[0].url,'https://api.stripe.com/v1/account');assert.equal(calls[1].url,'https://api.stripe.com/v1/checkout/sessions');
  assert.equal(calls[1].init.headers['Idempotency-Key'],'lc-test-session-intent-qa');assert.equal(calls[1].init.redirect,'error');
  const body=calls[1].init.body;assert.equal(body.get('line_items[0][price_data][unit_amount]'),'10000');
  assert.equal(body.get('payment_intent_data[metadata][leadcapture_intent]'),'intent-qa');
  delete process.env.NATIVE_STRIPE_TEST_KEY;delete process.env.NATIVE_STRIPE_TEST_ACCOUNT;delete process.env.NATIVE_GATEWAY_TEST_RETURN_ORIGIN;
 });
 test('HTTP public routes no auth, no-store, strict store and operation scope',async()=>{
   const express=require('express');
   const router=load('../src/routes/nativeStorefront.ts',{'./../services/nativeStorefront':storefront,'../services/nativeStorefront':storefront,'../services/nativeOrderOperations':order,'../services/nativeCheckout':{NativeCheckout},'../middleware/rateLimit':{rateLimit:()=> (_req,_res,next)=>next()}});
   const app=express();app.use(express.json());app.use('/api/storefront-native/public',router.default);
   const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
   const post=(slug,action,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/storefront-native/public/stores/'+slug+'/checkout/'+action,{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify(body)});
   try{
    const r=await post('aurora','options',{store_id:'sa'});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).store_id,'sa');
    assert.equal((await post('outra','options',{store_id:'sa'})).status,404);
    const r2=await post('aurora','recover',{store_id:'sa',operation:q1.operation,retire:false});assert.equal(r2.status,200);const recovered=await r2.json();assert.equal(recovered.stage,'paid_manual');assert.ok(!JSON.stringify(recovered).includes('qa@example.invalid'));
    assert.equal((await post('aurora','submit',{operation:'a'.repeat(64),quote_revision:'b'.repeat(64),checkout:raw(),confirm:true})).status,400);
   }finally{await new Promise(r=>server.close(r));}
 });
 test('merchant preferences enforced by the native checkout, no cross-brand or owner fallback', async()=>{
   await pg.exec(`ALTER TABLE storefront_stores ADD COLUMN settings_json jsonb;
    UPDATE storefront_stores SET settings_json='{"checkout":{"collect_email":true}}',brand_json='{"status":"aberto"}' WHERE id='sa';
    CREATE TABLE payment_settings(account_id text,default_currency text,allow_pix boolean,allow_card boolean);
    INSERT INTO payment_settings VALUES ('owner::a','BRL',false,true),('owner::b','BRL',true,false),('owner','BRL',true,true);
    CREATE TABLE payment_methods_config(account_id text,method_type text,enabled boolean,fee_fixed numeric,fee_percentage numeric,interest_percentage numeric);
    INSERT INTO payment_methods_config VALUES ('owner::a','card',true,0,0,0);`);
   const o=await svc.options('aurora','sa');assert.deepEqual(Array.from(o.payments),['cartao']);assert.equal(o.collect_email,true);
   await assert.rejects(quote({...raw(),coupon:'',payment:'pix'}),e=>e.code==='payment_unavailable');
   await assert.rejects(quote({...raw(),coupon:'',payment:'cartao',customer:{...raw().customer,email:''}}),e=>e.code==='email_required');
   const q=await quote({...raw(),coupon:'',payment:'cartao'});assert.equal(q.payment_timing,'manual');
   await pg.exec("UPDATE payment_methods_config SET fee_fixed=3 WHERE account_id='owner::a'");await assert.rejects(svc.options('aurora','sa'),e=>e.code==='payment_unavailable');
   await pg.exec(`UPDATE payment_methods_config SET fee_fixed=0 WHERE account_id='owner::a'; UPDATE storefront_stores SET brand_json='{"status":"fechado"}' WHERE id='sa'`);await assert.rejects(svc.options('aurora','sa'),e=>e.code==='store_closed');
 });
 test('public tracking uses opaque scoped expiring code, safe timeline and no PII/token leakage',async()=>{
  process.env.NATIVE_CHECKOUT_TRACKING_ENABLED='true';
  process.env.NATIVE_CHECKOUT_TRACKING_KEY=crypto.randomBytes(32).toString('hex');
  await pg.exec(`UPDATE storefront_stores SET brand_json='{"status":"aberto"}' WHERE id='sa';
    INSERT INTO native_checkout_tracking_pilot_stores VALUES ('sa','owner','a',true,90)`);
  const old=await svc.recover('aurora',{store_id:'sa',operation:q1.operation,retire:false});
  assert.equal(old.tracking_code,undefined); // no invasive retroactive token issuance
  const input={...raw(),coupon:'',payment:'cartao',items:[{listing_id:'l1',quantity:1,price_cents:8000}]};
  const q=await quote(input),o=await submit(q,input),code=o.tracking_code;
  assert.match(code,/^[a-f0-9]{64}$/);assert.ok(Date.parse(o.tracking_expires_at)>Date.now());
  const stored=(await pg.query("SELECT r.result,t.token_hash FROM native_checkout_receipts r JOIN native_checkout_tracking t ON t.order_id=r.order_id WHERE r.order_id=$1",[o.order_id])).rows[0];
  assert.notEqual(stored.token_hash,code);assert.ok(!JSON.stringify(stored.result).includes(code));
  const recovered=await svc.recover('aurora',{store_id:'sa',operation:q.operation,retire:false});assert.equal(recovered.tracking_code,code);
  await assert.rejects(svc.track('aurora',{store_id:'sa',code:'0'.repeat(64)}),e=>e.code==='tracking_not_found');
  await assert.rejects(svc.track('outra',{store_id:'sb',code}),e=>e.code==='tracking_not_found');
  let tracked=await svc.track('aurora',{store_id:'sa',code});
  assert.equal(tracked.stage,'awaiting_payment');assert.equal(tracked.fulfillment,'delivery');assert.equal(tracked.item_count,1);
  const safe=JSON.stringify(tracked);
  for(const privateValue of [code,'qa@example.invalid','85900000000','Cliente QA','Rua QA','checkout_token','payment_link','token_hash','payload_json'])assert.ok(!safe.includes(privateValue),privateValue);
  assert.deepEqual(Array.from(tracked.milestones,x=>x.stage),['awaiting_payment']);
  await admin.transition(scope,o.order_id,{operation_id:'1'.repeat(32),revision:1,action:'record_payment',confirm:true,payment_reference:'QA tracking paid',amount_cents:o.total_cents});
  for(const [action,rev,op] of [['prepare',2,'2'],['ready',3,'3'],['dispatch',4,'4'],['deliver',5,'5']]) {
   await admin.transition(scope,o.order_id,{operation_id:op.repeat(32),revision:rev,action,confirm:true});
  }
  tracked=await svc.track('aurora',{store_id:'sa',code});assert.equal(tracked.stage,'delivered');
  assert.deepEqual(Array.from(tracked.milestones,x=>x.stage),['awaiting_payment','paid_manual','preparing','ready','in_transit','delivered']);
  // Store can be temporarily closed without revoking issued tracking codes.
  await pg.exec(`UPDATE storefront_stores SET brand_json='{"status":"fechado"}' WHERE id='sa'`);
  assert.equal((await svc.track('aurora',{store_id:'sa',code})).stage,'delivered');
  const express=require('express');
  const router=load('../src/routes/nativeStorefront.ts',{'../services/nativeStorefront':storefront,'../services/nativeOrderOperations':order,'../services/nativeCheckout':{NativeCheckout},'../middleware/rateLimit':{rateLimit:()=> (_req,_res,next)=>next()}});
  const app=express();app.use(express.json());app.use('/api/storefront-native/public',router.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));
  try{const r=await fetch('http://127.0.0.1:'+server.address().port+'/api/storefront-native/public/stores/aurora/checkout/track',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({store_id:'sa',code})});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).stage,'delivered');}
  finally{await new Promise(resolve=>server.close(resolve));}
  await pg.query("UPDATE native_checkout_tracking SET revoked_at=now() WHERE order_id=$1",[o.order_id]);
  await assert.rejects(svc.track('aurora',{store_id:'sa',code}),e=>e.code==='tracking_not_found');
  await pg.query("UPDATE native_checkout_tracking SET revoked_at=NULL,expires_at=now()-interval '1 day' WHERE order_id=$1",[o.order_id]);
  await assert.rejects(svc.track('aurora',{store_id:'sa',code}),e=>e.code==='tracking_not_found');
 });
test('postal lookup scoped and bounded; authoritative match versus manual review; no payment before merchant confirmation', async()=>{
  process.env.NATIVE_CHECKOUT_POSTAL_ENABLED="true";
  process.env.NATIVE_CHECKOUT_HOLDS_ENABLED="true";
  let network=0;
  const reference={cep:"60123456",city:"Fortaleza",state:"CE",street:"Rua QA",district:"QA"};
  const postal=new NativeCheckout(undefined,async(provider,cep)=>{
   network++;assert.equal(provider,"viacep");
   return cep==="60123456"?{status:"found",reference}:cep==="60123457"?{status:"not_found",reference:null}:{status:"unavailable",reference:null};
  });
  const lookup=(cep,store_id="sa",slug="aurora")=>postal.postal(slug,{store_id,cep});
  await pg.exec(`UPDATE storefront_stores SET brand_json='{"status":"aberto"}' WHERE id='sa';
   UPDATE native_checkout_hold_pilot_stores SET enabled=true WHERE store_id='sa';
   UPDATE native_checkout_pilot_stores SET pending_limit=10 WHERE store_id='sa';
   INSERT INTO native_checkout_postal_pilot_stores VALUES ('sa','owner','a',true,'viacep','manual_review',2)`);
  assert.equal((await postal.options("aurora","sa")).cep_policy,"manual_review");
  await assert.rejects(lookup("60123456","sa","outra"),e=>e.code==="store_not_found");
  await assert.rejects(lookup("99999999"),e=>e.code==="delivery_unavailable");
  assert.equal(network,0);
  assert.equal((await lookup("60123-456")).status,"found");
  assert.equal((await lookup("60123456")).status,"found");assert.equal(network,1);
  assert.equal((await lookup("60123457")).status,"not_found");
  assert.equal((await lookup("60123457")).status,"not_found");assert.equal(network,2);
  assert.equal((await lookup("60123458")).status,"unavailable");assert.equal(network,2);
  const input={...raw(),coupon:"",payment:"cartao",items:[{listing_id:"l1",quantity:1,price_cents:8000}]};
  assert.equal((await postal.publicQuote("aurora",input)).address_status,"cep_matched");
  await assert.rejects(postal.publicQuote("aurora",{...input,fulfillment:{...input.fulfillment,city:"Caucaia"}}),e=>e.code==="cep_address_mismatch");
  const manual={...input,fulfillment:{...input.fulfillment,cep:"60123458"}};
  await assert.rejects(postal.publicQuote("aurora",{...manual,payment:"cartao_online_teste"}),e=>e.code==="cep_review_required");
  const q2=await postal.publicQuote("aurora",manual),o2=await postal.submit("aurora",{operation:q2.operation,quote_revision:q2.quote_revision,checkout:manual,confirm:true});
  await pg.query("UPDATE native_checkout_holds SET expires_at=now()-interval '1 minute' WHERE order_id=$1",[o2.order_id]);
  await assert.rejects(admin.transition(scope,o2.order_id,{revision:1,action:"confirm_address",confirm:true,operation_id:crypto.randomBytes(16).toString("hex")}),e=>e.code==="address_review_required");
  const expired=await postal.recover("aurora",{store_id:"sa",operation:q2.operation,retire:false});assert.equal(expired.stage,"cancelled");
  const q=await postal.publicQuote("aurora",manual);assert.equal(q.address_status,"manual_review");
  const o=await postal.submit("aurora",{operation:q.operation,quote_revision:q.quote_revision,checkout:manual,confirm:true});
  assert.equal(o.address_status,"manual_review");assert.equal(o.reservation_state,"held");
  const state=await admin.state(scope,o.order_id);assert.equal(state.address_status,"manual_review");assert.equal(state.delivery_address.cep,"60123458");assert.ok(state.actions.includes("confirm_address"));assert.ok(!state.actions.includes("record_payment"));
  const before=await stock();
  const pay={operation_id:crypto.randomBytes(16).toString("hex"),revision:1,action:"record_payment",confirm:true,payment_reference:"CEP QA",amount_cents:o.total_cents};
  await assert.rejects(admin.transition(scope,o.order_id,pay),e=>e.code==="address_review_required");
  const confirmation={operation_id:crypto.randomBytes(16).toString("hex"),revision:1,action:"confirm_address",confirm:true};
  await assert.rejects(admin.transition({userId:"owner",brandId:"b"},o.order_id,confirmation));
  const confirmed=await admin.transition(scope,o.order_id,confirmation);
  assert.equal(confirmed.revision,2);assert.equal(confirmed.stage,"awaiting_payment");assert.equal(confirmed.address_status,"merchant_confirmed");
  assert.equal((await admin.transition(scope,o.order_id,confirmation)).revision,2);
  assert.deepEqual(await stock(),before);
  assert.equal((await postal.recover("aurora",{store_id:"sa",operation:q.operation,retire:false})).address_status,"merchant_confirmed");
  const publicView=await postal.track("aurora",{store_id:"sa",code:o.tracking_code});assert.equal(publicView.address_status,"merchant_confirmed");assert.ok(!JSON.stringify(publicView).includes("Rua QA"));
  assert.ok((await admin.state(scope,o.order_id)).actions.includes("record_payment"));
  const paid=await admin.transition(scope,o.order_id,{...pay,revision:2});assert.equal(paid.stage,"paid_manual");
  assert.equal((await stock()).stock_current,before.stock_current-1);
  await pg.exec("UPDATE native_checkout_postal_pilot_stores SET policy='verified_only'");
  await assert.rejects(postal.publicQuote("aurora",manual),e=>e.code==="cep_review_required");
  delete process.env.NATIVE_CHECKOUT_POSTAL_ENABLED;
 });
test.after(()=>{delete process.env.NATIVE_CHECKOUT_TRACKING_ENABLED;delete process.env.NATIVE_CHECKOUT_TRACKING_KEY;delete process.env.NATIVE_PUBLIC_CHECKOUT_ENABLED;delete process.env.NATIVE_PUBLIC_CHECKOUT_KEY;return pg.close();});
}
