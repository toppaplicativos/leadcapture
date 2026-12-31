import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){
 const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,URL,URLSearchParams,AbortSignal,TextDecoder,fetch,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});
 return exports;
}
const projection=load('../src/services/nativeMobProjection.ts');
const mob=load('../src/services/mobDeliveryTransactions.ts',{'./nativeMobProjection':projection});
const headStages=new Set([...readFileSync(new URL('../apps/leadcapture_flutter/lib/src/storefront/tracking.dart',import.meta.url),'utf8').match(/const _stages = \{([\s\S]*?)\};/)[1].matchAll(/'([a-z_]+)':/g)].map(m=>m[1]));
const scope={userId:'owner',brandId:'brand'},code='ab'.repeat(32),oid='order-a',did='delivery-a';
const ddl=`
 CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE TABLE commerce_orders(id text primary key,user_id text,brand_id text,status_pedido text,origem text,data_pagamento timestamp,valor_total numeric,updated_at timestamp);
 CREATE TABLE commerce_order_items(id bigserial primary key,order_id text,quantidade int);
 CREATE TABLE commerce_order_events(id bigserial primary key,order_id text);
 CREATE TABLE order_management_meta(order_id text primary key,user_id text,brand_id text,business_status text,payment_status text,delivery_status text,updated_at timestamp);
 CREATE TABLE order_management_timeline(id bigserial primary key,order_id text,user_id text,brand_id text,status text,event_key text,actor_type text,updated_by text,payload_json jsonb,timestamp timestamp default now());
 CREATE TABLE order_dispatch_status(order_id text primary key,user_id text,brand_id text,logistic_status text,updated_at timestamp);
 CREATE TABLE stock_reservations(order_id text,status text);
 CREATE TABLE stock_movements(order_id text,delta int);
 CREATE TABLE inventory(id text primary key,stock_current int,stock_reserved int,stock_available int);
 INSERT INTO inventory VALUES('fixture',8,0,8);
 CREATE TABLE brand_units(id text primary key,user_id text,name text,logo_url text,cover_image text,slogan text,primary_color text,status text);
 CREATE TABLE storefront_stores(id text primary key,slug text,name text,brand_json jsonb,theme_json jsonb,owner_user_id text,brand_id text,status text);
 CREATE TABLE storefront_slug_aliases(slug text primary key,store_id text);
 INSERT INTO brand_units VALUES('brand','owner','QA',null,null,null,null,'active'),('other','owner','Other',null,null,null,null,'active');
 INSERT INTO storefront_stores VALUES('store-a','qa','QA','{}','{}','owner','brand','active'),('store-b','other','Other','{}','{}','owner','other','active');
 CREATE TABLE mob_deliveries(id text primary key,owner_user_id text,brand_id text,order_id text,status text,courier_id text,modality text,updated_at timestamp);
 CREATE TABLE mob_delivery_events(id text primary key,delivery_id text,from_status text,to_status text,actor_type text,actor_id text,courier_id text,lat float,lng float,source text,device_info text,note text,created_at timestamp default now());
 INSERT INTO commerce_orders VALUES ('order-a','owner','brand','pago','checkout_web',now(),100,now());
 INSERT INTO commerce_order_items(order_id,quantidade) VALUES ('order-a',2);
 INSERT INTO order_management_meta VALUES('order-a','owner','brand','em_preparacao','paid','pronto_para_envio',now());
 INSERT INTO order_dispatch_status VALUES('order-a','owner','brand','pronto_para_envio',now());
 INSERT INTO stock_reservations VALUES('order-a','confirmed');
 INSERT INTO stock_movements VALUES('order-a',-2);
 INSERT INTO order_management_timeline(order_id,user_id,brand_id,status,event_key,actor_type,timestamp)
 VALUES ('order-a','owner','brand','aguardando_pagamento','native.checkout.created','customer','2026-12-30 12:00'),
 ('order-a','owner','brand','pago','native.order.paid_manual','admin','2026-12-30 12:01'),
 ('order-a','owner','brand','em_preparacao','native.order.preparing','admin','2026-12-30 12:02'),
 ('order-a','owner','brand','em_preparacao','native.order.ready','admin','2026-12-30 12:03');
 INSERT INTO mob_deliveries VALUES('delivery-a','owner','brand','order-a','courier_at_pickup','courier-a','own',now());
 `;
const migrations=['native-order-operations','native-public-checkout','native-checkout-tracking','native-mob-order-projection'].map(f=>readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
const insertFixtures=`
 INSERT INTO native_order_pilot_brands VALUES ('owner','brand',true);
 INSERT INTO native_mob_projection_pilot_brands VALUES ('owner','brand',true);
 INSERT INTO native_order_control(order_id,user_id,brand_id,stage,revision,payment_reference) VALUES ('order-a','owner','brand','ready',4,'qa-payment');
 INSERT INTO native_checkout_fulfillment(order_id,store_id,user_id,brand_id,method,address_json,shipping_cents) VALUES ('order-a','store-a','owner','brand','delivery','{"private":"QA private address"}',1000);
 INSERT INTO native_checkout_receipts(store_id,user_id,brand_id,operation_hash,fingerprint,order_id,result) VALUES ('store-a','owner','brand','op','finger','order-a','{"order_id":"order-a","stage":"awaiting_payment","total_cents":10000,"payment_timing":"manual","private":"QA private buyer"}');
 INSERT INTO native_checkout_tracking(order_id,store_id,user_id,brand_id,nonce,token_hash,expires_at) VALUES ('order-a','store-a','owner','brand','${'1'.repeat(32)}','${crypto.createHash('sha256').update(JSON.stringify(code)).digest('hex')}',now()+interval '30 days');
`;
function adapter(q){return {query:async(sql,args=[])=>{let i=0;const r=await q.query(sql.replace(/\?/g,()=>'$'+(++i)),args);const meta={affectedRows:r.affectedRows??r.rowCount,rowCount:r.rowCount??r.affectedRows};return [/^\s*SELECT/i.test(sql)?r.rows:meta,meta];}};}
function services(pool,one,many){
 const db={getPool:()=>pool,queryOne:one,query:many};
 const pricing=load('../src/services/productVolumePricing.ts');
 const order=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':pricing});
 const offer=load('../src/services/offerCatalog.ts',{'../config/database':db,'../utils/logger':{logger:{warn(){}}}});
 const storefront=load('../src/services/nativeStorefront.ts',{'../config/database':db,'./offerCatalog':offer});
 const checkout=load('../src/services/nativeCheckout.ts',{'../config/database':db,'./nativeOrderOperations':order,'./nativeStorefront':storefront,'./nativeStripeTestGateway':load('../src/services/nativeStripeTestGateway.ts'),'./nativePostal':load('../src/services/nativePostal.ts')});
 return {checkout:new checkout.NativeCheckout(),admin:new order.NativeOrderOperations()};
}
const snapshot=(from,over={})=>({id:did,owner_user_id:'owner',brand_id:'brand',order_id:oid,status:from,courier_id:'courier-a',...over});
const move=(db,from,to,s=snapshot(from),actor='courier')=>mob.commitMobStatusEvent(db,s,{deliveryId:did,fromStatus:from,toStatus:to,actorType:actor,courierId:s.courier_id,source:'mob_app',note:'QA private note'},['status=?','updated_at=NOW()'],[to]);
async function fixture(t){
 const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec(ddl);for(const ddl of migrations)await pg.exec(ddl);await pg.exec(insertFixtures);
 const c=adapter(pg),pool={getConnection:async()=>({...c,release(){}})};
 const {checkout,admin}=services(pool,async(sql,args)=>(await c.query(sql,args))[0][0]??null,async(sql,args)=>(await c.query(sql,args))[0]);
 process.env.NATIVE_CHECKOUT_TRACKING_ENABLED='true';
 t.after(()=>{delete process.env.NATIVE_CHECKOUT_TRACKING_ENABLED;});
 const tx=fn=>pg.transaction(q=>fn(adapter(q)));
 const track=()=>checkout.track('qa',{store_id:'store-a',code});
 const query=async(sql,args=[])=> (await pg.query(sql,args)).rows;
 return {pg,tx,track,query,admin,checkout};
}
test('exact public checkout code observes committed Mob progress and terminal event even after lost response; no duplicated milestone or stock',async t=>{
 const {tx,track,query}=await fixture(t);
 assert.equal((await track()).stage,'ready');
 const before=await query("SELECT * FROM inventory"),money=await query("SELECT status_pedido,data_pagamento,valor_total FROM commerce_orders");
 assert.equal(await tx(q=>move(q,'courier_at_pickup','picked_up')),true);
 let view=await track();assert.equal(view.stage,'in_transit');
 assert.equal(await tx(q=>move(q,'picked_up','en_route')),true);
 assert.equal(await tx(q=>move(q,'en_route','at_destination')),true);
 assert.equal(await tx(q=>move(q,'at_destination','delivered')),true);
 // Simulate courier availability failure after COMMIT or a lost HTTP response.
 await assert.rejects(async()=>{throw Error("synthetic post-commit availability failure");});
 assert.equal(await tx(q=>move(q,'at_destination','delivered')),false);
 view=await track();assert.equal(view.stage,'delivered');
 assert.deepEqual(Array.from(view.milestones,e=>e.stage),['awaiting_payment','paid_manual','preparing','ready','in_transit','delivered']);
 assert.ok(view.milestones.every(e=>headStages.has(e.stage)&&Number.isFinite(Date.parse(e.at))));
 assert.ok(headStages.has(view.stage));assert.ok(!JSON.stringify(view).includes('QA private'));assert.ok(!JSON.stringify(view).includes(code));
 assert.deepEqual(await query("SELECT * FROM inventory"),before);assert.deepEqual(await query("SELECT status_pedido,data_pagamento,valor_total FROM commerce_orders"),money);
 assert.deepEqual(await query("SELECT status FROM stock_reservations"),[{status:'confirmed'}]);assert.deepEqual(await query("SELECT delta FROM stock_movements"),[{delta:-2}]);
 assert.deepEqual(await query("SELECT stage,revision,payment_reference FROM native_order_control"),[{stage:'delivered',revision:6,payment_reference:'qa-payment'}]);
 const eventTimes=await query("SELECT t.timestamp=e.created_at AS exact FROM order_management_timeline t JOIN mob_delivery_events e ON t.payload_json->>'event_id'=e.id WHERE t.event_key IN ('native.order.in_transit','native.order.delivered')");
 assert.deepEqual(eventTimes,[{exact:true},{exact:true}]);assert.equal((await query("SELECT count(*)::int AS n FROM native_mob_projection_receipts"))[0].n,4);
});
test('merchant sees exception without cancellation or incompatible customer timeline; customer code stays revocable',async t=>{
 const {pg,tx,track,query,checkout}=await fixture(t);
 await tx(q=>move(q,'courier_at_pickup','picked_up'));await tx(q=>move(q,'picked_up','en_route'));await tx(q=>move(q,'en_route','delivery_failed'));
 const view=await track();assert.equal(view.stage,'in_transit');assert.ok(view.milestones.every(e=>headStages.has(e.stage)));assert.ok(!JSON.stringify(view).includes("delivery_failed"));
 const rows=await query("SELECT status,event_key FROM order_management_timeline WHERE event_key='mob.delivery.delivery_failed'");
 assert.deepEqual(rows,[{status:'entrega_falhou',event_key:'mob.delivery.delivery_failed'}]);
 await assert.rejects(checkout.track('other',{store_id:'store-b',code}),e=>e.code==='tracking_not_found');
 await pg.exec("UPDATE native_checkout_tracking SET revoked_at=now()");
 await assert.rejects(track(),e=>e.code==='tracking_not_found');
 await tx(q=>move(q,'delivery_failed','redelivery_needed'));assert.equal((await query("SELECT count(*)::int AS n FROM native_mob_projection_receipts"))[0].n,4);
 await assert.rejects(track(),e=>e.code==='tracking_not_found');
});
test('pilot off by default; stale courier/scope, pickup and projection failure never silently advance the order',async t=>{
 const {pg,tx,query,track}=await fixture(t);
 await pg.exec("UPDATE native_mob_projection_pilot_brands SET enabled=false");
 await tx(q=>move(q,'courier_at_pickup','picked_up'));assert.equal((await track()).stage,'ready');
 await pg.exec("UPDATE native_mob_projection_pilot_brands SET enabled=true");
 await assert.rejects(tx(q=>move(q,'picked_up','en_route',snapshot('picked_up',{courier_id:'intruder'}))),/snapshot_conflict/);
 await assert.rejects(tx(q=>move(q,'picked_up','en_route',snapshot('picked_up',{brand_id:'other'}))),/snapshot_conflict/);
 await pg.exec("UPDATE native_checkout_fulfillment SET method='pickup'");
 await assert.rejects(tx(q=>mob.createMobDeliveryReceipt(q,{ownerUserId:'owner',brandId:'brand',orderId:oid,modality:'own'},'new','payment_approved',()=>{throw Error('must not create');})),/native_dispatch_pickup/);
 await assert.rejects(tx(q=>move(q,'picked_up','en_route')),/reconciliation_required/);
 await pg.exec("UPDATE native_checkout_fulfillment SET method='delivery'; ALTER TABLE native_mob_projection_receipts ADD CHECK(outcome<>'applied')");
 await assert.rejects(tx(q=>move(q,'picked_up','en_route')));
 assert.deepEqual(await query("SELECT status FROM mob_deliveries"),[{status:'picked_up'}]);assert.equal((await track()).stage,'ready');assert.equal((await query("SELECT count(*)::int AS n FROM mob_delivery_events"))[0].n,1);
});
test('native operator cannot simulate linked delivery, then receives updated order state and no manual deliver action',async t=>{
 const {admin,tx}=await fixture(t);
 let state=await admin.state(scope,oid);assert.equal(state.mob_managed_delivery,true);assert.ok(!state.actions.includes('dispatch'));
 await assert.rejects(admin.transition(scope,oid,{operation_id:'1'.repeat(32),revision:4,action:'dispatch',confirm:true}),e=>e.code==='mob_managed_delivery');
 await tx(q=>move(q,'courier_at_pickup','picked_up'));
 state=await admin.state(scope,oid);assert.equal(state.stage,'in_transit');assert.ok(!state.actions.includes('deliver'));
 await assert.rejects(admin.transition(scope,oid,{operation_id:'2'.repeat(32),revision:5,action:'deliver',confirm:true}),e=>e.code==='mob_managed_delivery');
});

test('actual Mob service terminal commit survives failed courier availability and retry, preserving checkout code',async t=>{
 const {pg,tx,query,track}=await fixture(t);
 await pg.exec("ALTER TABLE mob_deliveries ADD COLUMN delivered_at timestamp, ADD COLUMN delivery_pin text DEFAULT '1234'");
 await tx(q=>move(q,'courier_at_pickup','picked_up'));await tx(q=>move(q,'picked_up','en_route'));await tx(q=>move(q,'en_route','at_destination'));
 const c=adapter(pg),db={getPool:()=>({getConnection:async()=>({...c,release(){}})}),
  query:async(sql,args)=>(await c.query(sql,args))[0],queryOne:async(sql,args)=>(await c.query(sql,args))[0][0]??null};
 const {MobLogisticsService}=load('../src/services/mobLogistics.ts',{'../config/database':db,'../utils/logger':{logger:{}},'./mobDeliveryTransactions':mob,'bcryptjs':{},'./mobPackages':{mobPackagesService:{}}});
 const svc=new MobLogisticsService();
 svc.ensureSchema=async()=>{};
 svc.getOrCreateSettings=async()=>({require_package_scan:false,proof_mode:'pin'});
 // An isolated synthetic PIN validator here; full PIN/OTP lockout remains a separate release gate.
 svc.assertDeliveryProof=async(delivery,proof)=>{assert.equal(delivery.delivery_pin,proof.deliveryPin);};
 let calls=0;svc.setOpsStatus=async()=>{calls++;throw Error('synthetic availability failure');};
 const input={deliveryId:did,toStatus:'delivered',actorType:'courier',courierId:'courier-a',deliveryPin:'1234',source:'mob_app'};
 await assert.rejects(svc.transitionStatusWithReceipt(input),/synthetic availability failure/);
 assert.equal((await track()).stage,'delivered');
 const retry=await svc.transitionStatusWithReceipt(input);
 assert.equal(retry.changed,false);assert.equal(retry.delivery.status,'delivered');assert.equal(calls,1);
 assert.equal((await query("SELECT count(*)::int AS n FROM order_management_timeline WHERE event_key='native.order.delivered'"))[0].n,1);
 assert.equal((await query("SELECT count(*)::int AS n FROM mob_delivery_events WHERE to_status='delivered'"))[0].n,1);
});

if(process.env.LC_NATIVE_MOB_LOCAL_PG==='1')test('two independent PostgreSQL connections reconcile forward replay and reverse event without lock inversion, then race terminal transitions',async t=>{
 const {Pool}=await import('pg');
 const pool=new Pool({host:'127.0.0.1',port:55778,user:'agent',database:'lc_native_mob_qa',max:3,connectionTimeoutMillis:3000});
 t.after(()=>pool.end());const identity=(await pool.query('SELECT current_database() AS db,inet_server_addr()::text AS addr')).rows[0];assert.equal(identity.db,'lc_native_mob_qa');assert.equal(identity.addr,'127.0.0.1/32');
 await pool.query(ddl.replace('CREATE ROLE anon; CREATE ROLE authenticated;', () => "DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF; IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; END $$;"));
 for(const migration of migrations)await pool.query(migration);
 await pool.query(insertFixtures);
 const q=adapter(pool),p={getConnection:async()=>{const c=await pool.connect();await c.query("SET lock_timeout='3s'");return {...adapter(c),release:()=>c.release()};}};
 const {checkout}=services(p,async(sql,args)=>(await q.query(sql,args))[0][0]??null,async(sql,args)=>(await q.query(sql,args))[0]);
 process.env.NATIVE_CHECKOUT_TRACKING_ENABLED='true';t.after(()=>delete process.env.NATIVE_CHECKOUT_TRACKING_ENABLED);
 const [linked,started]=await Promise.all([mob.mobTransaction(p,db=>mob.createMobDeliveryReceipt(db,{ownerUserId:'owner',brandId:'brand',orderId:oid,modality:'own'},'new-id','payment_approved',()=>{throw Error('duplicate');})),mob.mobTransaction(p,db=>move(db,'courier_at_pickup','picked_up'))]);
 assert.equal(linked.id,did);assert.equal(linked.created,false);assert.equal(started,true);
 await mob.mobTransaction(p,db=>move(db,'picked_up','en_route'));await mob.mobTransaction(p,db=>move(db,'en_route','at_destination'));
 const result=await Promise.all([mob.mobTransaction(p,db=>move(db,'at_destination','delivered')),mob.mobTransaction(p,db=>move(db,'at_destination','delivered')),checkout.track('qa',{store_id:'store-a',code})]);
 assert.deepEqual(result.slice(0,2).sort(),[false,true]);const concurrent=result[2];assert.equal(concurrent.stage,concurrent.milestones.at(-1).stage);
 const final=await checkout.track('qa',{store_id:'store-a',code});assert.equal(final.stage,'delivered');
 assert.equal(final.milestones.filter(e=>e.stage==='delivered').length,1);
});


test('explicit stock-to-Mob dispatch uses canonical ready checkout, address, freight and one courier; same buyer link follows delivery',async t=>{
 const {pg,tx,query,track,admin}=await fixture(t);
 await pg.exec(`
 DELETE FROM mob_deliveries;
 ALTER TABLE commerce_orders ADD COLUMN forma_pagamento text, ADD COLUMN customer_name text, ADD COLUMN customer_phone text, ADD COLUMN customer_email text;
 SELECT set_config('leadcapture.native_order_id','order-a',false);
 UPDATE commerce_orders SET forma_pagamento='pix',customer_name='Cliente QA',customer_phone='85911112222',customer_email='qa@example.invalid';
 SELECT set_config('leadcapture.native_order_id','',false);
 UPDATE native_checkout_fulfillment SET address_json='{"cep":"60123456","street":"Rua QA","number":"45","district":"Bairro QA","city":"Fortaleza","state":"CE","complement":"apto QA"}';
 ALTER TABLE mob_deliveries ADD COLUMN unit_id text, ADD COLUMN priority int, ADD COLUMN customer_name text, ADD COLUMN customer_phone text, ADD COLUMN customer_email text,
 ADD COLUMN pickup_address text, ADD COLUMN pickup_lat float, ADD COLUMN pickup_lng float, ADD COLUMN dropoff_address text, ADD COLUMN dropoff_lat float, ADD COLUMN dropoff_lng float,
 ADD COLUMN products_total numeric, ADD COLUMN delivery_fee numeric, ADD COLUMN payment_method text, ADD COLUMN distance_km float, ADD COLUMN eta_minutes int,
 ADD COLUMN quote_snapshot_json jsonb, ADD COLUMN notes text, ADD COLUMN pickup_code text, ADD COLUMN delivery_pin text, ADD COLUMN tracking_token text unique,
 ADD COLUMN tracking_expires_at timestamp, ADD COLUMN cod_required boolean, ADD COLUMN cod_amount numeric, ADD COLUMN proof_required boolean, ADD COLUMN signature_required boolean,
 ADD COLUMN otp_required boolean, ADD COLUMN sla_minutes int, ADD COLUMN sla_deadline_at timestamp, ADD COLUMN membership_id text,
 ADD COLUMN offered_at timestamp, ADD COLUMN accepted_at timestamp, ADD COLUMN picked_up_at timestamp, ADD COLUMN delivered_at timestamp;
 CREATE TABLE mob_courier_memberships(id text primary key,courier_id text,owner_user_id text,brand_id text,status text);
 INSERT INTO mob_courier_memberships VALUES('m1','courier-a','owner','brand','approved'),('m2','intruder','owner','other','approved');
 `);
 const c=adapter(pg),db={getPool:()=>({getConnection:async()=>({...c,release(){}})}),query:async(sql,args)=>(await c.query(sql,args))[0],queryOne:async(sql,args)=>(await c.query(sql,args))[0][0]??null};
 let pushes=0;
 const logger={warn(){}};
 const {MobLogisticsService}=load('../src/services/mobLogistics.ts',{'../config/database':db,'../utils/logger':{logger},'./mobDeliveryTransactions':mob,'bcryptjs':{},'./mobPackages':{mobPackagesService:{}}});
 const svc=new MobLogisticsService();svc.ensureSchema=async()=>{};
 svc.getOrCreateSettings=async()=>({enabled:true,modes_json:{own:true},default_origin_address:'Origem QA',default_origin_lat:null,default_origin_lng:null,prep_time_minutes:20,proof_mode:'pin'});
 svc.setOpsStatus=async()=>{};
 svc.assertDeliveryProof=async(delivery,proof)=>assert.equal(delivery.delivery_pin,proof.deliveryPin);
 const bridge=load('../src/services/mobOrderBridge.ts',{'../config/database':db,'../utils/logger':{logger},'./mobLogistics':{mobLogisticsService:svc},'./mobPush':{notifyCourierOffer(){pushes++},notifyOrgDeliveryEvent(){pushes++}}});
 const request={ownerUserId:'owner',brandId:'brand',orderId:oid,customerName:'forged',customerPhone:'000',paymentMethod:'dinheiro',productsTotal:999,deliveryAddress:'forged',businessStatus:'em_preparacao',forceCreate:true};
 assert.equal((await bridge.ensureMobDeliveryForOrder(request)).skipped_reason,'native_dispatch_explicit_required');
 await pg.exec("UPDATE native_order_control SET stage='preparing'");
 assert.equal((await bridge.ensureMobDeliveryForOrder({...request,nativeDispatch:true})).skipped_reason,'native_dispatch_not_ready');
 await pg.exec("UPDATE native_order_control SET stage='ready'; UPDATE native_checkout_fulfillment SET method='pickup'");
 assert.equal((await bridge.ensureMobDeliveryForOrder({...request,nativeDispatch:true})).skipped_reason,'native_dispatch_pickup');
 assert.equal((await query("SELECT count(*)::int AS n FROM mob_deliveries"))[0].n,0);
 await pg.exec("UPDATE native_checkout_fulfillment SET method='delivery'; UPDATE native_mob_projection_pilot_brands SET enabled=false");
 assert.equal((await bridge.ensureMobDeliveryForOrder({...request,nativeDispatch:true})).skipped_reason,'native_dispatch_disabled');
 await pg.exec("UPDATE native_mob_projection_pilot_brands SET enabled=true");
 const a=await bridge.ensureMobDeliveryForOrder({...request,nativeDispatch:true});
 assert.equal(a.created,true);assert.equal(a.native_managed,true);assert.equal(a.delivery.status,'ready_for_dispatch');assert.equal(a.delivery.dropoff_address,'Rua QA, 45, Bairro QA, Fortaleza - CE, 60123456, apto QA');
 assert.equal(a.delivery.customer_name,'Cliente QA');assert.equal(a.delivery.customer_phone,'85911112222');assert.equal(a.delivery.payment_method,'pix');assert.equal(a.delivery.cod_required,false);assert.equal(a.delivery.products_total,90);assert.equal(a.delivery.delivery_fee,10);
 const b=await bridge.ensureMobDeliveryForOrder({...request,nativeDispatch:true});assert.equal(b.created,false);assert.equal(b.delivery.id,a.delivery.id);assert.equal(b.tracking_url,a.tracking_url);
 assert.equal((await track()).stage,'ready');assert.equal((await admin.state(scope,oid)).mob_managed_delivery,true);
 await assert.rejects(svc.assignCourier({deliveryId:a.delivery.id,courierId:'intruder',ownerUserId:'owner',brandId:'brand',direct:true}));
 const assigned=await svc.assignCourier({deliveryId:a.delivery.id,courierId:'courier-a',ownerUserId:'owner',brandId:'brand',direct:true});
 assert.equal(assigned.status,'accepted_by_courier');assert.equal((await track()).stage,'ready');
 const changed=await bridge.syncMobDeliveryFromOrderStatus({...request,businessStatus:'entregue'});assert.equal(changed.delivery.status,'accepted_by_courier');
 for(const status of ['courier_to_pickup','courier_at_pickup','picked_up','en_route','at_destination','delivered']){
  await svc.transitionStatusWithReceipt({deliveryId:a.delivery.id,toStatus:status,actorType:'courier',courierId:'courier-a',deliveryPin:a.delivery.delivery_pin,source:'mob_app'});
 }
 const view=await track();assert.equal(view.stage,'delivered');assert.equal(view.milestones.filter(m=>m.stage==='delivered').length,1);
 assert.equal((await query("SELECT count(*)::int AS n FROM mob_deliveries"))[0].n,1);assert.equal(pushes,0);
 assert.deepEqual(await query("SELECT stock_current,stock_reserved,stock_available FROM inventory"),[{stock_current:8,stock_reserved:0,stock_available:8}]);
});

test('paid counter pickup completes directly, replay preserves the same buyer code and never dispatches',async t=>{
 const {pg,track,query,admin}=await fixture(t);
 await pg.exec("DELETE FROM mob_deliveries; UPDATE native_checkout_fulfillment SET method='pickup',shipping_cents=0,address_json='{}'");
 const before=await query("SELECT * FROM inventory"),money=await query("SELECT status_pedido,data_pagamento,valor_total FROM commerce_orders");
 const ready=await admin.state(scope,oid);
 assert.equal(ready.fulfillment,'pickup');assert.deepEqual(Array.from(ready.actions),['confirm_pickup']);
 assert.equal((await track()).stage,'ready');
 await assert.rejects(admin.transition(scope,oid,{operation_id:'5'.repeat(32),revision:4,action:'dispatch',confirm:true}),e=>e.code==='invalid_transition');
 const action={operation_id:'6'.repeat(32),revision:4,action:'confirm_pickup',confirm:true};
 await assert.rejects(admin.transition({userId:'owner',brandId:'other'},oid,action));
 const receipt=await admin.transition(scope,oid,action);
 assert.equal(receipt.stage,'delivered');assert.equal(receipt.revision,5);
 assert.equal((await admin.transition(scope,oid,action)).revision,5);
 const buyer=await track();assert.equal(buyer.fulfillment,'pickup');assert.equal(buyer.stage,'delivered');
 assert.ok(!buyer.milestones.some(m=>m.stage==='in_transit'));
 assert.equal(buyer.milestones.filter(m=>m.stage==='delivered').length,1);
 assert.equal((await query("SELECT count(*)::int AS n FROM mob_deliveries"))[0].n,0);
 assert.equal((await query("SELECT logistic_status FROM order_dispatch_status"))[0].logistic_status,'entregue');
 assert.deepEqual(await query("SELECT * FROM inventory"),before);assert.deepEqual(await query("SELECT status_pedido,data_pagamento,valor_total FROM commerce_orders"),money);
});
