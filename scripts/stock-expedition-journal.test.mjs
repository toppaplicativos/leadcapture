import test from 'node:test';
import assert from 'node:assert/strict';
import {PGlite} from '@electric-sql/pglite';
import {createRequire} from 'node:module';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){
 const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 const exports={};vm.runInNewContext(r.outputText,{exports,Date,Map,Set,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;
}
const journal=load('../src/services/stockExpeditionJournal.ts');
const {registerScopedExpedition}=journal;
const scope={userId:'owner-a',brandId:'brand-a',orderId:'order-a',actorId:'manager-a'};
async function fixture(t){
 const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec(`
 CREATE TABLE commerce_orders(id text PRIMARY KEY,user_id text,brand_id text,status_pedido text,data_pagamento timestamp);
 CREATE TABLE order_management_meta(order_id text PRIMARY KEY,user_id text,brand_id text,business_status text,payment_status text);
 CREATE TABLE commerce_order_items(id text PRIMARY KEY,order_id text,product_id text,quantidade int);
 CREATE TABLE products(id text PRIMARY KEY,user_id text,brand_id text);
 CREATE TABLE inventory(id text PRIMARY KEY,product_id text,user_id text,brand_id text,stock_current int,stock_reserved int,stock_available int);
 CREATE TABLE inventory_movements(id text PRIMARY KEY,product_id text,user_id text,brand_id text,type text,quantity int,stock_before int,stock_after int,source text,reference_id text,reason text,created_by text,created_at timestamp DEFAULT now());
 INSERT INTO commerce_orders VALUES ('order-a','owner-a','brand-a','pago',now()),('order-b','owner-a','brand-b','pago',now()),('order-c','owner-b','brand-c','pago',now());
 INSERT INTO order_management_meta VALUES ('order-a','owner-a','brand-a','em_preparacao','paid'),('order-b','owner-a','brand-b','pago','paid'),('order-c','owner-b','brand-c','pago','paid');
 INSERT INTO products VALUES ('p1','owner-a','brand-a'),('p2','owner-a','brand-a'),('foreign','owner-b','brand-c');
 INSERT INTO inventory VALUES ('i1','p1','owner-a','brand-a',7,2,5),('i2','p2','owner-a','brand-a',0,0,0),('i3','foreign','owner-b','brand-c',20,0,20);
 INSERT INTO commerce_order_items VALUES ('1','order-a','p1',2),('2','order-a','p1',3),('3','order-a','p2',1),('4','order-c','foreign',1);
 `);
 const tx=(s=scope)=>pg.transaction(async q=>registerScopedExpedition({query:async(sql,args=[])=>{let n=0;const r=await q.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [r.rows,r];}},s));
 const n=async()=>Number((await pg.query('SELECT count(*) AS n FROM inventory_movements')).rows[0].n);
 return {pg,tx,n};
}
test('lost response retry reuses exact journal; inventory quantity and reservations unchanged',async t=>{
 const {pg,tx,n}=await fixture(t);
 const first=await tx();assert.equal(first.replayed,false);assert.deepEqual(Array.from(first.movements,x=>x.quantity),[5,1]);assert.equal(await n(),2);
 const retry=await tx();assert.equal(retry.replayed,true);assert.deepEqual(retry.movements,first.movements);assert.equal(await n(),2);
 assert.deepEqual((await pg.query('SELECT stock_current,stock_reserved,stock_available FROM inventory ORDER BY id')).rows,[{stock_current:7,stock_reserved:2,stock_available:5},{stock_current:0,stock_reserved:0,stock_available:0},{stock_current:20,stock_reserved:0,stock_available:20}]);
 const rows=(await pg.query('SELECT stock_before,stock_after FROM inventory_movements ORDER BY product_id')).rows;assert.deepEqual(rows,[{stock_before:7,stock_after:7},{stock_before:0,stock_after:0}]);
});
test('foreign order, brand, product and malformed scope rejected; no inventory side effect',async t=>{
 const {pg,tx,n}=await fixture(t);
 for(const s of [{...scope,orderId:'order-b'},{...scope,orderId:'order-c'},{...scope,brandId:'brand-b'},{...scope,brandId:''}])await assert.rejects(tx(s));
 await pg.exec("INSERT INTO commerce_order_items VALUES ('bad','order-a','foreign',1)");
 await assert.rejects(tx(),/product_scope_conflict/);assert.equal(await n(),0);
 assert.equal(Number((await pg.query('SELECT count(*) AS n FROM inventory')).rows[0].n),3);
});
test('pending, canceled, mismatched meta and native order cannot write legacy journal',async t=>{
 const {pg,tx,n}=await fixture(t);
 await pg.exec("UPDATE order_management_meta SET payment_status='pending' WHERE order_id='order-a'");
 await assert.rejects(tx(),/payment_not_confirmed/);
 await pg.exec("UPDATE order_management_meta SET payment_status='paid', brand_id='brand-b' WHERE order_id='order-a'");
 await assert.rejects(tx(),/scope_conflict/);
 await pg.exec("UPDATE order_management_meta SET brand_id='brand-a' WHERE order_id='order-a'; UPDATE commerce_orders SET status_pedido='cancelado' WHERE id='order-a'");
 await assert.rejects(tx(),/payment_not_confirmed/);
 await pg.exec("UPDATE commerce_orders SET status_pedido='pago' WHERE id='order-a'; CREATE TABLE native_order_control(order_id text);INSERT INTO native_order_control VALUES('order-a')");
 await assert.rejects(tx(),/native_order_requires_native_dispatch/);assert.equal(await n(),0);
});
test('partial or conflicting history refused, not silently deduped or completed',async t=>{
 const {pg,tx,n}=await fixture(t);
 await pg.exec("INSERT INTO inventory_movements VALUES('old','p1','owner-a','brand-a','expedicao',5,7,7,'pedido','order-a','old',null,now())");
 await assert.rejects(tx(),/journal_conflict/);assert.equal(await n(),1);
 await pg.exec("DELETE FROM inventory_movements; INSERT INTO inventory_movements VALUES('foreign','p1','owner-b','brand-c','expedicao',5,7,7,'pedido','order-a','old',null,now())");
 await assert.rejects(tx(),/scope_conflict/);assert.equal(await n(),1);
});
test('missing inventory rejected; transaction rolls back if second movement fails',async t=>{
 const {pg,tx,n}=await fixture(t);
 await pg.exec("DELETE FROM inventory WHERE id='i2'");
 await assert.rejects(tx(),/reconciliation_required/);assert.equal(await n(),0);
 await pg.exec("INSERT INTO inventory VALUES('i2','p2','owner-a','brand-a',0,0,0); ALTER TABLE inventory_movements ADD CONSTRAINT simulate_write_failure CHECK(product_id<>'p2')");
 await assert.rejects(tx());assert.equal(await n(),0);
});

test('legacy InventoryService uses one transaction and never triggers its schema initializer',async t=>{
 const {pg,n}=await fixture(t);let released=0;const trace=[];
 const client={query:async(sql,args=[])=>{trace.push(sql);let p=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++p)),args);return [r.rows,r];},release:()=>{released++;}};
 const db={getPool:()=>({getConnection:async()=>client}),query:()=>{throw Error('legacy DDL/global query called');},queryOne:()=>{throw Error('legacy query called');},update:()=>{throw Error('legacy update called');}};
 const {InventoryService}=load('../src/services/inventory.ts',{'../config/database':db,'./stockExpeditionJournal':journal,'./nativeOrderGuard':{isNativeManagedOrder:()=>false},uuid:{v4:crypto.randomUUID}});
 const svc=new InventoryService();const out=await svc.registerExpedition(scope.userId,scope.brandId,scope.orderId,scope.actorId);
 assert.equal(out.movements.length,2);assert.equal(await n(),2);assert.equal(trace[0],'BEGIN');assert.equal(trace.at(-1),'COMMIT');assert.equal(released,1);
 await assert.rejects(svc.registerExpedition('owner-a','brand-b','order-a'));assert.equal(trace.at(-1),'ROLLBACK');assert.equal(released,2);
});

// Opt-in, fresh local scratch database only. Refuses a remote connection.
if(process.env.LC_EXPEDITION_LOCAL_PG==="1")test('PostgreSQL two concurrent connections serialize the same expedition',async t=>{
 const {Pool}=await import('pg');
 const pool=new Pool({host:'127.0.0.1',port:55778,user:'agent',database:'lc_expedition_qa',max:2,connectionTimeoutMillis:3000});
 t.after(()=>pool.end());
 const identity=(await pool.query('SELECT current_database() AS db,inet_server_addr()::text AS addr')).rows[0];assert.equal(identity.db,'lc_expedition_qa');assert.equal(identity.addr,'127.0.0.1/32');
 await pool.query(`
 CREATE TABLE commerce_orders(id text primary key,user_id text,brand_id text,status_pedido text,data_pagamento timestamp);
 CREATE TABLE order_management_meta(order_id text primary key,user_id text,brand_id text,business_status text,payment_status text);
 CREATE TABLE commerce_order_items(id text primary key,order_id text,product_id text,quantidade int);
 CREATE TABLE products(id text primary key,user_id text,brand_id text);
 CREATE TABLE inventory(id text primary key,product_id text,user_id text,brand_id text,stock_current int);
 CREATE TABLE inventory_movements(id text primary key,product_id text,user_id text,brand_id text,type text,quantity int,stock_before int,stock_after int,source text,reference_id text,reason text,created_by text,created_at timestamp default now());
 INSERT INTO commerce_orders VALUES('order-a','owner-a','brand-a','pago',now());
 INSERT INTO order_management_meta VALUES('order-a','owner-a','brand-a','em_preparacao','paid');
 INSERT INTO products VALUES('p1','owner-a','brand-a');
 INSERT INTO inventory VALUES('i1','p1','owner-a','brand-a',3);
 INSERT INTO commerce_order_items VALUES('1','order-a','p1',1);
 `);
 const run=async()=>{
  const q=await pool.connect();try{await q.query('BEGIN');const x=await registerScopedExpedition({query:async(sql,args=[])=>{let n=0;const r=await q.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [r.rows,r];}},scope);await q.query('COMMIT');return x;}catch(e){await q.query('ROLLBACK');throw e;}finally{q.release();}
 };
 const [a,b]=await Promise.all([run(),run()]);
 assert.deepEqual([a.replayed,b.replayed].sort(),[false,true]);assert.equal(a.movements[0].id,b.movements[0].id);
 assert.equal(Number((await pool.query('SELECT count(*) n FROM inventory_movements')).rows[0].n),1);
 assert.equal((await pool.query('SELECT stock_current FROM inventory')).rows[0].stock_current,3);
});

test('client-safe messages preserve semantic status without exposing raw DB error',()=>{
 const known=journal.expeditionJournalFailure(new Error('expedition_payment_not_confirmed'));assert.equal(known.status,409);
 const unknown=journal.expeditionJournalFailure(new Error('SQL secret string'));assert.equal(unknown.status,500);assert.equal(unknown.error.includes('secret'),false);
});
