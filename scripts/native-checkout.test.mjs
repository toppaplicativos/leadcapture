import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,URL,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const pricing=load('../src/services/productVolumePricing.ts');
const basic=load('../src/services/nativeOrderOperations.ts',{'../config/database':{},'./productVolumePricing':pricing});

if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null};
 const order=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':pricing});
 const offer=load('../src/services/offerCatalog.ts',{'../config/database':db,'../utils/logger':{logger:{warn(){}}}});
 const storefront=load('../src/services/nativeStorefront.ts',{'../config/database':db,'./offerCatalog':offer});
 const {NativeCheckout,parseCheckout}=load('../src/services/nativeCheckout.ts',{'../config/database':db,'./nativeOrderOperations':order,'./nativeStorefront':storefront});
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
 for(const f of ['native-order-operations','native-inventory-operations','native-public-checkout','native-checkout-holds'])await pg.exec(readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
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
test.after(()=>{delete process.env.NATIVE_PUBLIC_CHECKOUT_ENABLED;delete process.env.NATIVE_PUBLIC_CHECKOUT_KEY;return pg.close();});
}
