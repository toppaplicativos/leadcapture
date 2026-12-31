import test from 'node:test';
import assert from 'node:assert/strict';
import {PGlite} from '@electric-sql/pglite';
import {createRequire} from 'node:module';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require('typescript');
const exports={};
const source=readFileSync(new URL('../src/services/mobDeliveryTransactions.ts',import.meta.url),'utf8');
const compiled=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert.equal(compiled.diagnostics.filter(x=>x.category===ts.DiagnosticCategory.Error).length,0);
const projection={};
const pCode=ts.transpileModule(readFileSync(new URL('../src/services/nativeMobProjection.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert.equal(pCode.diagnostics.filter(x=>x.category===ts.DiagnosticCategory.Error).length,0);
vm.runInNewContext(pCode.outputText,{exports:projection,require});
vm.runInNewContext(compiled.outputText,{exports,require:id=>id==='./nativeMobProjection'?projection:require(id)});
const {createMobDeliveryReceipt,commitMobStatusEvent,mobTransaction}=exports;
const scope={ownerUserId:'owner',brandId:'brand',orderId:'order'};
const ddl=`
CREATE TABLE commerce_orders(id text primary key,user_id text,brand_id text,status_pedido text,data_pagamento timestamp);
CREATE TABLE order_management_meta(order_id text primary key,user_id text,brand_id text,business_status text,payment_status text);
CREATE TABLE mob_deliveries(id text primary key,owner_user_id text,brand_id text,order_id text,status text,courier_id text,modality text);
CREATE TABLE mob_delivery_events(id text primary key,delivery_id text,from_status text,to_status text,actor_type text,actor_id text,courier_id text,lat float,lng float,source text,device_info text,note text);
INSERT INTO commerce_orders VALUES('order','owner','brand','pago',now()),('other','owner','other-brand','pago',now());
INSERT INTO order_management_meta VALUES('order','owner','brand','pago','paid');
`;
const adapter=q=>({query:async(sql,args=[])=>{let i=0;const r=await q.query(sql.replace(/\?/g,()=>'$'+(++i)),args);return [r.rows,{affectedRows:r.affectedRows??r.rowCount,rowCount:r.rowCount}];}});
const create=(db,id='d1',s=scope,status='payment_approved')=>createMobDeliveryReceipt(db,s,id,status,tx=>tx.query(
 'INSERT INTO mob_deliveries(id,owner_user_id,brand_id,order_id,status) VALUES(?,?,?,?,?)',[id,s.ownerUserId,s.brandId,s.orderId,status]));
const snap={id:'d1',owner_user_id:'owner',brand_id:'brand',status:'payment_approved',courier_id:null};
const transition=(db,s=snap,to='ready_for_dispatch')=>commitMobStatusEvent(db,s,{deliveryId:s.id,fromStatus:s.status,toStatus:to,actorType:'system'},['status=?'],[to]);
async function fixture(t){const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());await pg.exec(ddl);
 return {pg,tx:fn=>pg.transaction(q=>fn(adapter(q))),count:async table=>Number((await pg.query('SELECT count(*) AS n FROM '+table)).rows[0].n)};}
test('retry returns same receipt and exactly one creation event',async t=>{
 const {tx,count}=await fixture(t);
 const a=await tx(q=>create(q)),b=await tx(q=>create(q,'d2'));assert.equal(a.created,true);assert.equal(b.created,false);assert.equal(b.id,a.id);assert.equal(await count('mob_deliveries'),1);assert.equal(await count('mob_delivery_events'),1);
});
test('cross-brand and wrong owner, pending payment and terminal order fail before creation',async t=>{
 const {pg,tx,count}=await fixture(t);
 await assert.rejects(tx(q=>create(q,'d1',{...scope,brandId:'other-brand'})),/not_found/);
 await assert.rejects(tx(q=>create(q,'d1',{...scope,ownerUserId:'other'})),/not_found/);
 await pg.exec("UPDATE order_management_meta SET payment_status='pending'");
 await assert.rejects(tx(q=>create(q)),/payment_not_confirmed/);
 await pg.exec("UPDATE commerce_orders SET status_pedido='cancelado' WHERE id='order'");
 await assert.rejects(tx(q=>create(q,'d1',scope,'payment_pending')),/terminal/);
 assert.equal(await count('mob_deliveries'),0);
});
test('duplicate or wrongly scoped historic link fails closed without cleanup',async t=>{
 const {pg,tx,count}=await fixture(t);await tx(q=>create(q));
 await pg.exec("INSERT INTO mob_deliveries VALUES('d2','owner','other','order','payment_approved',NULL,NULL)");
 await assert.rejects(tx(q=>create(q,'d3')),/reconciliation_required/);assert.equal(await count('mob_deliveries'),2);
});
test('creation rolls back if event fails and next attempt recovers',async t=>{
 const {pg,tx,count}=await fixture(t);
 await pg.exec("ALTER TABLE mob_delivery_events ADD CHECK (source IS DISTINCT FROM 'create_delivery')");
 await assert.rejects(tx(q=>create(q)));assert.equal(await count('mob_deliveries'),0);
 await pg.exec("ALTER TABLE mob_delivery_events DROP CONSTRAINT mob_delivery_events_source_check");
 assert.equal((await tx(q=>create(q))).created,true);assert.equal(await count('mob_delivery_events'),1);
});
test('status/event atomic; duplicate transition returns false; stale status or courier fails closed',async t=>{
 const {pg,tx,count}=await fixture(t);await tx(q=>create(q));assert.equal(await tx(q=>transition(q)),true);
 assert.equal(await tx(q=>transition(q)),false);assert.equal(await count('mob_delivery_events'),2);
 await assert.rejects(tx(q=>transition(q,snap,'preparing')),/snapshot_conflict/);
 await pg.exec("UPDATE mob_deliveries SET courier_id='courier'");
 await assert.rejects(tx(q=>transition(q,{...snap,status:'ready_for_dispatch'},'awaiting_courier')),/snapshot_conflict/);
 assert.equal(await count('mob_delivery_events'),2);
});
test('event constraint rollback leaves original status and no duplicate timeline',async t=>{
 const {pg,tx,count}=await fixture(t);await tx(q=>create(q));
 await pg.exec("ALTER TABLE mob_delivery_events ADD CHECK (to_status <> 'ready_for_dispatch')");
 await assert.rejects(tx(q=>transition(q)));assert.equal(await count('mob_delivery_events'),1);
 assert.equal((await pg.query("SELECT status FROM mob_deliveries WHERE id='d1'")).rows[0].status,'payment_approved');
});
if(process.env.LC_MOB_LOCAL_PG==='1')test('real PostgreSQL serializes receipt and status on independent connections',async t=>{
 const {Pool}=await import('pg');const pool=new Pool({host:'127.0.0.1',port:55778,user:'agent',database:'lc_mob_qa',max:2,connectionTimeoutMillis:3000});
 t.after(()=>pool.end());const identity=(await pool.query('SELECT current_database() AS db,inet_server_addr()::text AS addr')).rows[0];assert.equal(identity.db,'lc_mob_qa');assert.equal(identity.addr,'127.0.0.1/32');
 await pool.query(ddl);
 const p={getConnection:async()=>{const q=await pool.connect();return {...adapter(q),release:()=>q.release()};}};
 const [a,b]=await Promise.all([mobTransaction(p,q=>create(q)),mobTransaction(p,q=>create(q,'d2'))]);
 assert.equal(a.id,b.id);assert.deepEqual([a.created,b.created].sort(),[false,true]);
 const snapshot={...snap,id:a.id};
 const statuses=await Promise.all([mobTransaction(p,q=>transition(q,snapshot)),mobTransaction(p,q=>transition(q,snapshot))]);
 assert.deepEqual(statuses.sort(),[false,true]);assert.equal(Number((await pool.query("SELECT count(*) n FROM mob_delivery_events")).rows[0].n),2);
});

test('actual Mob service creates and replays one tracking token, transitions through scoped assignment, and rejects pickup couriers',async t=>{
 const {pg,count}=await fixture(t);
 await pg.exec(`
 ALTER TABLE mob_deliveries ADD COLUMN unit_id text, ADD COLUMN priority int, ADD COLUMN customer_name text, ADD COLUMN customer_phone text, ADD COLUMN customer_email text,
 ADD COLUMN pickup_address text, ADD COLUMN pickup_lat float, ADD COLUMN pickup_lng float, ADD COLUMN dropoff_address text, ADD COLUMN dropoff_lat float, ADD COLUMN dropoff_lng float,
 ADD COLUMN products_total numeric, ADD COLUMN delivery_fee numeric, ADD COLUMN payment_method text, ADD COLUMN distance_km float, ADD COLUMN eta_minutes int,
 ADD COLUMN quote_snapshot_json jsonb, ADD COLUMN notes text, ADD COLUMN pickup_code text, ADD COLUMN delivery_pin text, ADD COLUMN tracking_token text unique,
 ADD COLUMN tracking_expires_at timestamp, ADD COLUMN cod_required boolean, ADD COLUMN cod_amount numeric, ADD COLUMN proof_required boolean, ADD COLUMN signature_required boolean,
 ADD COLUMN otp_required boolean, ADD COLUMN sla_minutes int, ADD COLUMN sla_deadline_at timestamp, ADD COLUMN membership_id text,
 ADD COLUMN offered_at timestamp, ADD COLUMN accepted_at timestamp, ADD COLUMN updated_at timestamp;
 CREATE TABLE mob_courier_memberships(id text primary key,courier_id text,owner_user_id text,brand_id text,status text);
 INSERT INTO mob_courier_memberships VALUES('m1','courier','owner','brand','approved'),('m2','intruder','owner','other-brand','approved');
 `);
 let ops=0;
 const c=adapter(pg);
 const db={getPool:()=>({getConnection:async()=>({...c,release(){}})}),query:async(sql,args)=> (await c.query(sql,args))[0],
  queryOne:async(sql,args)=>(await c.query(sql,args))[0][0]};
 const mobCode=ts.transpileModule(readFileSync(new URL('../src/services/mobLogistics.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.equal(mobCode.diagnostics.filter(x=>x.category===ts.DiagnosticCategory.Error).length,0);
 const mod={};vm.runInNewContext(mobCode.outputText,{exports:mod,require:id=>({
 "../config/database":db,"../utils/logger":{},"./mobDeliveryTransactions":exports,bcryptjs:{}
 }[id]??require(id)),Date,process});
 const svc=new mod.MobLogisticsService();
 svc.ensureSchema=async()=>{};
 svc.getOrCreateSettings=async()=>({default_origin_lat:null,default_origin_lng:null,prep_time_minutes:20,proof_mode:'pin'});
 svc.setOpsStatus=async()=>{ops++;};
 const a=await svc.createDeliveryWithReceipt({...scope,status:'payment_approved'});
 const b=await svc.createDeliveryWithReceipt({...scope,status:'payment_approved'});
 assert.equal(a.created,true);assert.equal(b.created,false);assert.equal(a.delivery.tracking_token,b.delivery.tracking_token);assert.equal(await count('mob_deliveries'),1);
 const step=await svc.transitionStatusWithReceipt({deliveryId:a.delivery.id,actorType:'system',toStatus:'ready_for_dispatch'});
 assert.equal(step.changed,true);assert.equal((await svc.transitionStatusWithReceipt({deliveryId:a.delivery.id,actorType:'system',toStatus:'ready_for_dispatch'})).changed,false);
 await assert.rejects(svc.assignCourier({deliveryId:a.delivery.id,courierId:'intruder',ownerUserId:'owner',brandId:'brand',direct:true}),/não vinculado/);
 const assigned=await svc.assignCourier({deliveryId:a.delivery.id,courierId:'courier',ownerUserId:'owner',brandId:'brand',direct:true});assert.equal(assigned.courier_id,'courier');
 assert.equal((await svc.assignCourier({deliveryId:a.delivery.id,courierId:'courier',ownerUserId:'owner',brandId:'brand',direct:true})).id,assigned.id);
 await assert.rejects(svc.transitionStatusWithReceipt({deliveryId:a.delivery.id,actorType:'courier',courierId:'intruder',toStatus:'courier_to_pickup'}),/snapshot_conflict/);
 assert.equal((await svc.transitionStatusWithReceipt({deliveryId:a.delivery.id,actorType:'courier',courierId:'courier',toStatus:'courier_to_pickup'})).changed,true);
 assert.equal(await count('mob_delivery_events'),4);
 const pickup=await svc.createDelivery({ownerUserId:'owner',brandId:'brand',modality:'pickup',status:'ready_for_dispatch'});
 await assert.rejects(svc.assignCourier({deliveryId:pickup.id,courierId:'courier',ownerUserId:'owner',brandId:'brand',direct:true}),/Retirada local/);
 await assert.rejects(svc.courierAccept('courier',pickup.id),/Retirada local/);
 assert.equal((await svc.dispatchOffers(pickup.id)).mode,'pickup');assert.equal(ops,0);
});
