import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const pricing=load('../src/services/productVolumePricing.ts');
const basic=load('../src/services/nativeOrderOperations.ts',{'../config/database':{},'./productVolumePricing':pricing});
const sale={customer_name:'Cliente QA',customer_phone:null,customer_email:'qa@example.invalid',payment_method:'pix',channel:'Balcão',items:[{product_id:'p1',quantity:2}]};
const op=i=>i.toString(16).padStart(32,'0'),scope={userId:'owner',brandId:'a'};
test('strict allowlist, duplicate/cart and spoofed price/scope rejected',()=>{assert.equal(basic.parseSale(sale).items.length,1);for(const x of [{...sale,brand_id:'b'},{...sale,items:[{product_id:'p1',quantity:2,price:1}]},{...sale,items:[...sale.items,...sale.items]},{...sale,items:[{product_id:'p1',quantity:0}]},{...sale,customer_name:''}])assert.throws(()=>basic.parseSale(x));});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null};
 const {NativeOrderOperations}=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':pricing});const store=new NativeOrderOperations();
 await pg.exec(`
 CREATE TABLE clients(id text primary key,user_id text,brand_id text,name text,phone text,email text,is_active boolean);
 INSERT INTO clients VALUES ('ca','owner','a','QA','+55 85 90000-0000','qa@example.invalid',true),('cb','owner','b','PRIVATE','5585900000000',null,true),('cc','owner','a','Suffix','5586900000000',null,true);
 CREATE TABLE products(id text primary key,user_id text,brand_id text,name text,price numeric,promo_price numeric,unit text,type text,metadata_json jsonb,stock_quantity int,stock_threshold_low int,stock_status text,active boolean,updated_at timestamp);
 CREATE TABLE commerce_products(id text primary key,user_id text,brand_id text,nome text,tipo text,estoque int,preco numeric,preco_promocional numeric,ativo boolean,updated_at timestamp);
 CREATE TABLE product_variants(id text primary key,product_id text,is_active boolean);
 CREATE TABLE inventory(id text primary key,user_id text,brand_id text,product_id text,stock_current int,stock_reserved int,stock_available int,stock_min int,updated_at timestamp);
 CREATE TABLE commerce_orders(id text primary key,user_id text,brand_id text,valor_total numeric,subtotal numeric,desconto numeric,forma_pagamento text,status_pedido text,origem text,customer_name text,customer_phone text,customer_email text,checkout_token text unique,checkout_expires_at timestamp,payment_link text,data_criacao timestamp,data_pagamento timestamp,updated_at timestamp);
 CREATE TABLE commerce_order_items(id bigserial primary key,order_id text,product_id text,nome text,quantidade int,valor_unitario numeric,valor_total numeric,metadata_json jsonb);
 CREATE TABLE commerce_order_events(id bigserial primary key,order_id text,event_type text);
 CREATE TABLE order_management_meta(order_id text primary key,user_id text,brand_id text,store_id text,origin text,channel text,created_by text,business_status text,payment_status text,delivery_status text,updated_at timestamp);
 CREATE TABLE order_management_timeline(id bigserial primary key,order_id text,user_id text,brand_id text,status text,event_key text,actor_type text,updated_by text,payload_json jsonb,timestamp timestamp default now());
 CREATE TABLE order_dispatch_status(order_id text primary key,user_id text,brand_id text,logistic_status text,updated_at timestamp);
 CREATE TABLE stock_reservations(id text primary key,product_id text,user_id text,brand_id text,order_id text,quantity int,status text,updated_at timestamp);
 CREATE TABLE stock_movements(id bigserial primary key,product_id text,delta int,reason text,balance_after int,order_id text,user_id text,meta_json jsonb);
 CREATE TABLE inventory_movements(id text primary key,product_id text,user_id text,brand_id text,type text,quantity int,stock_before int,stock_after int,source text,reference_id text,reason text,created_by text);
 INSERT INTO products VALUES ('p1','owner','a','Kit QA',100,80,'unidade','physical','{}',10,2,'in_stock',true,now()),('p2','owner','a','Item não rastreado QA',20,null,'unidade','physical_product','{}',null,5,'unlimited',true,now()),('foreign','owner','b','PRIVATE',1,null,'unidade','physical','{}',20,2,'in_stock',true,now()),('variant','owner','a','Variante',10,null,'unidade','physical','{}',null,5,'unlimited',true,now()),('unbound','owner',null,'UNASSIGNED',1,null,'unidade','physical','{}',null,5,'unlimited',true,now());
 INSERT INTO product_variants VALUES ('v1','variant',true);
 INSERT INTO inventory VALUES ('i1','owner','a','p1',10,0,10,2,now()),('if','owner','b','foreign',20,0,20,2,now());
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-order-operations.sql',import.meta.url),'utf8'));
 let created;
 const quote=()=>store.quote(scope,sale);
 const create=async(i)=>{const q=await quote();return store.create(scope,{operation_id:op(i),quote_revision:q.quote_revision,sale,confirm:true});};
 const stock=async()=>(await pg.query("SELECT stock_current,stock_reserved,stock_available FROM inventory WHERE id='i1'")).rows[0];
 const transition=(oid,i,revision,action,more={})=>store.transition(scope,oid,{operation_id:op(i),revision,action,confirm:true,...more});
 test('disabled by default and missing brand cannot write; scoped product query excludes foreign and variant',async()=>{
  assert.equal(await store.capability(scope),false);await assert.rejects(quote(),e=>e.code==='pilot_disabled');
  await pg.exec("INSERT INTO native_order_pilot_brands VALUES ('owner','a',true)");
  assert.equal(await store.capability(scope),true);
  const rows=await store.catalog(scope,'');assert.deepEqual(Array.from(rows.map(x=>x.id)).sort(),['p1','p2']);const customers=await store.customers(scope,'+55 (85) 90000-0000');assert.equal(customers.length,1);assert.equal(customers[0].id,'ca');await assert.rejects(store.customers(scope,'900000000'));
  for(const pid of ['foreign','unbound','variant'])await assert.rejects(store.quote(scope,{...sale,items:[{product_id:pid,quantity:1}]}));
 });
 test('quote rechecked; changed price and oversell leave zero orders or moves',async()=>{
  const q=await quote();await pg.exec("UPDATE products SET promo_price=75 WHERE id='p1'");
  await assert.rejects(store.create(scope,{operation_id:op(2),quote_revision:q.quote_revision,sale,confirm:true}),e=>e.code==='quote_changed');
  await pg.exec("UPDATE products SET promo_price=80 WHERE id='p1'; INSERT INTO commerce_products VALUES ('p1','owner','a','Kit QA','fisico',10,100,80,true,now())");
  await assert.rejects(store.quote(scope,{...sale,items:[{product_id:'p1',quantity:11}]}),e=>e.code==='insufficient_stock');
  assert.equal((await pg.query('SELECT count(*) FROM commerce_orders')).rows[0].count,0);
 });
 test('atomic create reserves scoped stock; replay returns identical result; legacy write guarded',async()=>{
  const q=await quote();assert.equal(q.total_cents,16000);
  const request={operation_id:op(3),quote_revision:q.quote_revision,sale,confirm:true};created=await store.create(scope,request);
  assert.equal(created.revision,1);assert.equal((await store.create(scope,request)).order_id,created.order_id);assert.equal((await store.receipt(scope,op(3))).order_id,created.order_id);
  assert.deepEqual(await stock(),{stock_current:10,stock_reserved:2,stock_available:8});assert.equal((await pg.query("SELECT stock_quantity FROM products WHERE id='p1'")).rows[0].stock_quantity,8);assert.equal((await pg.query("SELECT estoque FROM commerce_products WHERE id='p1'")).rows[0].estoque,8);
  assert.equal((await pg.query("SELECT count(*) FROM stock_movements")).rows[0].count,1);
  await assert.rejects(pg.query("UPDATE order_management_meta SET business_status='pago' WHERE order_id=$1",[created.order_id]));
  await assert.rejects(pg.query("UPDATE commerce_orders SET status_pedido='pago' WHERE id=$1",[created.order_id]));
  await assert.rejects(store.create(scope,{...request,sale:{...sale,customer_name:'Different'}}),e=>e.code==='operation_conflict');
 });
 test('manual paid confirmation amount/revision exact; stock deducted once; ordered delivery lifecycle and receipts',async()=>{
  const oid=created.order_id;
  await assert.rejects(transition(oid,4,1,'dispatch'),e=>e.code==='invalid_transition');
  await assert.rejects(transition(oid,4,1,'record_payment',{payment_reference:'QA reference',amount_cents:100}),e=>e.code==='amount_mismatch');
  const paid=await transition(oid,4,1,'record_payment',{payment_reference:'QA reference',amount_cents:16000});
  assert.equal(paid.stage,'paid_manual');assert.deepEqual(await stock(),{stock_current:8,stock_reserved:0,stock_available:8});
  assert.equal((await transition(oid,4,1,'record_payment',{payment_reference:'QA reference',amount_cents:16000})).revision,2);
  await assert.rejects(transition(oid,5,1,'prepare'),e=>e.code==='revision_conflict');
  for(const [i,rev,a] of [[5,2,'prepare'],[6,3,'ready'],[7,4,'dispatch'],[8,5,'deliver']])await transition(oid,i,rev,a);
  assert.equal((await store.state(scope,oid)).stage,'delivered');assert.equal((await pg.query("SELECT status_pedido,payment_link FROM commerce_orders WHERE id=$1",[oid])).rows[0].status_pedido,'pago');
  assert.equal((await pg.query("SELECT logistic_status FROM order_dispatch_status WHERE order_id=$1",[oid])).rows[0].logistic_status,'entregue');
  assert.equal((await store.notices(scope)).length,6);assert.equal((await pg.query("SELECT count(*) FROM inventory_movements")).rows[0].count,2);
  await assert.rejects(transition(oid,9,6,'cancel'),e=>e.code==='invalid_transition');
 });
 test('pending cancellation releases exact reservation once; unrelated brand untouched',async()=>{
  const o=await create(10);assert.deepEqual(await stock(),{stock_current:8,stock_reserved:2,stock_available:6});
  await assert.rejects(transition(o.order_id,15,1,'record_payment',{payment_reference:'qa REFERENCE',amount_cents:16000}),e=>e.code==='payment_reference_used');
  await transition(o.order_id,11,1,'cancel');await transition(o.order_id,11,1,'cancel');assert.deepEqual(await stock(),{stock_current:8,stock_reserved:0,stock_available:8});
  assert.equal((await pg.query("SELECT stock_available FROM inventory WHERE id='if'")).rows[0].stock_available,20);
  await pg.exec("INSERT INTO native_order_pilot_brands VALUES ('owner','b',true)");
  assert.equal(await store.state({userId:'owner',brandId:'b'},o.order_id),null);
  assert.equal(await store.receipt({userId:'owner',brandId:'b'},op(11)),null);
 });
 test('rollback on second line conflict: no partial order, receipt or reservation',async()=>{
  const s={...sale,items:[{product_id:'p1',quantity:1},{product_id:'p2',quantity:1}]},q=await store.quote(scope,s);
  await pg.exec("ALTER TABLE commerce_order_items ADD CONSTRAINT simulated_failure CHECK (product_id <> 'p2')");
  const before=await stock(),count=(await pg.query("SELECT count(*) FROM commerce_orders")).rows[0].count;
  await assert.rejects(store.create(scope,{operation_id:op(12),quote_revision:q.quote_revision,sale:s,confirm:true}));
  assert.deepEqual(await stock(),before);assert.equal((await pg.query("SELECT count(*) FROM commerce_orders")).rows[0].count,count);assert.equal(await store.receipt(scope,op(12)),null);
 });
 test('retiring unknown operation locks out a delayed create; committed receipt wins',async()=>{const q=await quote();const r=await store.retire(scope,op(13),true);assert.equal(r.stage,'retired');await assert.rejects(store.create(scope,{operation_id:op(13),quote_revision:q.quote_revision,sale,confirm:true}),e=>e.code==='operation_conflict');assert.equal((await store.retire(scope,op(3),true)).order_id,created.order_id);});
 test('guard must be installed before pilot operations',async()=>{await pg.exec("ALTER TABLE commerce_orders DISABLE TRIGGER native_order_guard");assert.equal(await store.capability(scope),false);await assert.rejects(quote(),e=>e.code==='pilot_disabled');});
 test.after(()=>pg.close());
}

test('HTTP route requires exact brand, owner, permission and no-store',async()=>{
 const express=require('express');let calls=0;
 const route=load('../src/routes/nativeOrderOperations.ts',{express,
 '../middleware/auth':{authMiddleware:(req,res,next)=>req.headers.authorization==='Bearer qa'?(req.user={userId:'owner'},next()):res.sendStatus(401)},
 '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='a';next()}},
 '../middleware/permissions':{requirePermission:p=>(req,res,next)=>{if(p==='orders:write'&&req.headers['x-deny'])return res.sendStatus(403);next();}},
 '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({ownerUserId:'owner',isAffiliate:req.headers['x-affiliate']==='yes'})},
 '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},
 '../services/nativeOrderOperations':{...basic,NativeOrderOperations:class{async capability(){return true;}async create(){calls++;return {order_id:'qa'};}}}
 });
 const app=express();app.use(express.json());app.use('/ops',route.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 try{const u='http://127.0.0.1:'+server.address().port+'/ops',req=(path,h={},method='GET')=>fetch(u+path,{method,headers:{authorization:'Bearer qa','content-type':'application/json',...h},...(method==='POST'?{body:'{}'}:{})});
 assert.equal((await fetch(u+'/capability')).status,401);assert.equal((await req('/create',{'x-brand-id':'b'},'POST')).status,403);assert.equal((await req('/create',{'x-brand-id':'a','x-deny':'1'},'POST')).status,403);assert.equal((await req('/create',{'x-brand-id':'a','x-affiliate':'yes'},'POST')).status,403);assert.equal(calls,0);
 const ok=await req('/capability',{'x-brand-id':'a'});assert.equal(ok.headers.get('cache-control'),'no-store');assert.equal((await ok.json()).brand_id,'a');assert.equal((await req('/create',{'x-brand-id':'a'},'POST')).status,200);assert.equal(calls,1);
 }finally{await new Promise(r=>server.close(r));}
});
