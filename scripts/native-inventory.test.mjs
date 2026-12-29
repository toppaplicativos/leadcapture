import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const pricing=load('../src/services/productVolumePricing.ts');
const basicOrders=load('../src/services/nativeOrderOperations.ts',{'../config/database':{},'./productVolumePricing':pricing});
const basic=load('../src/services/nativeInventory.ts',{'../config/database':{},'./nativeOrderOperations':basicOrders});
const scope={userId:'owner',brandId:'a'},op=i=>i.toString(16).padStart(32,'0');
const sale={customer_name:'Cliente QA',customer_phone:null,customer_email:null,payment_method:'pix',channel:'Balcão',items:[{product_id:'p1',quantity:2}]};
test('strict filters and movement input',()=>{assert.equal(basic.parseMovement({action:'entry',quantity:4,reason:'Reposição'}).quantity,4);for(const v of [{action:'entry',quantity:0,reason:'a'},{action:'exit',quantity:1.5,reason:'a'},{action:'count',quantity:2,reason:''},{action:'entry',quantity:2,reason:'a',brand_id:'b'}])assert.throws(()=>basic.parseMovement(v));assert.throws(()=>basic.inventoryFilters({status:'bad'}));});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*(SELECT|WITH)/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null};
 const ordersModule=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':pricing});
 const {NativeInventory,inventoryFilters}=load('../src/services/nativeInventory.ts',{'../config/database':db,'./nativeOrderOperations':ordersModule});
 const store=new NativeInventory(),orders=new ordersModule.NativeOrderOperations();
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
 CREATE TABLE stock_reservations(id text primary key,product_id text,user_id text,brand_id text,order_id text,quantity int,status text,updated_at timestamp,created_at timestamp DEFAULT now());
 CREATE TABLE stock_movements(id bigserial primary key,product_id text,delta int,reason text,balance_after int,order_id text,user_id text,meta_json jsonb);
 CREATE TABLE inventory_movements(id text primary key,product_id text,user_id text,brand_id text,type text,quantity int,stock_before int,stock_after int,source text,reference_id text,reason text,created_by text,created_at timestamp DEFAULT now());
 INSERT INTO products VALUES ('p1','owner','a','Kit QA',100,80,'unidade','physical','{}',10,2,'in_stock',true,now()),('p2','owner','a','Item não rastreado QA',20,null,'unidade','physical_product','{}',null,5,'unlimited',true,now()),('foreign','owner','b','PRIVATE',1,null,'unidade','physical','{}',20,2,'in_stock',true,now()),('variant','owner','a','Variante',10,null,'unidade','physical','{}',null,5,'unlimited',true,now()),('unbound','owner',null,'UNASSIGNED',1,null,'unidade','physical','{}',null,5,'unlimited',true,now());
 INSERT INTO product_variants VALUES ('v1','variant',true);
 INSERT INTO inventory VALUES ('i1','owner','a','p1',10,0,10,2,now()),('if','owner','b','foreign',20,0,20,2,now());
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-order-operations.sql',import.meta.url),'utf8'));
 await pg.exec(readFileSync(new URL('../docs/migrations/native-inventory-operations.sql',import.meta.url),'utf8'));
 await pg.exec(`INSERT INTO commerce_products VALUES ('p1','owner','a','Kit QA','fisico',10,100,80,true,now()),('legacy','owner','a','Produto legado','fisico',6,20,null,true,now());
 INSERT INTO inventory VALUES ('l1','owner','a','legacy',6,0,6,2,now());
 INSERT INTO products VALUES ('mismatch','owner','a','Divergência QA',30,null,'unidade','physical','{}',4,2,'in_stock',true,now());
 INSERT INTO inventory VALUES ('im','owner','a','mismatch',7,0,7,2,now());
 INSERT INTO native_order_pilot_brands VALUES ('owner','a',true);`);
 const list=(f={})=>store.list(scope,inventoryFilters(f));
 const m={action:'entry',quantity:5,reason:'Reposição QA'};
 const stock=async()=>(await pg.query("SELECT stock_current,stock_reserved,stock_available FROM inventory WHERE id='i1'")).rows[0];
 const quote=(move=m)=>store.quote(scope,'p1',move);
 const apply=async(i,move=m,q=null)=>store.move(scope,'p1',{operation_id:op(i),revision:(q??await quote(move)).revision,movement:move,confirm:true});
 test('isolated list reconciles only exact records, orphan and legacy separate, no cross-brand',async()=>{
  const l=await list();assert.equal(l.total_products,5);assert.equal(l.reconciled,1);assert.equal(Number(l.current),10);assert.equal(l.review,3);assert.equal(l.untracked,1);assert.equal(l.items.find(x=>x.id==='mismatch').status,'review');assert.equal(l.items.find(x=>x.id==='legacy').status,'legacy');assert.equal(l.items.find(x=>x.id==='variant').status,'specialized');
  assert.equal((await list({q:'QA',status:'review'})).total,1);assert.ok(!(await orders.catalog(scope,'')).some(x=>x.id==='mismatch'));assert.equal(await store.detail(scope,'foreign'),null);assert.equal((await store.detail(scope,'p1')).editable,false);
 });
 test('disabled by default; enroll only exact product, fence legacy projection and reservation writes',async()=>{
  await assert.rejects(quote(),e=>e.code==='pilot_disabled');
  await pg.exec("INSERT INTO native_inventory_pilot_products VALUES ('p1','owner','a',true)");
  assert.equal((await store.detail(scope,'p1')).editable,true);
  for(const sql of ["UPDATE products SET stock_quantity=99 WHERE id='p1'","UPDATE inventory SET stock_available=99 WHERE id='i1'","UPDATE commerce_products SET estoque=99 WHERE id='p1'","DELETE FROM inventory WHERE id='i1'","INSERT INTO inventory_movements(id,product_id,user_id,brand_id,type,quantity) VALUES('fake','p1','owner','a','entrada',10)"])await assert.rejects(pg.exec(sql));
  // A role without any access to the RLS pilot registry must still hit the trigger fence.
  await pg.exec("CREATE ROLE qa_legacy; GRANT SELECT,UPDATE ON inventory TO qa_legacy; SET ROLE qa_legacy");
  try{await assert.rejects(pg.exec("UPDATE inventory SET stock_available=999 WHERE id='i1'"),/native stock writer required/);}finally{await pg.exec("RESET ROLE");}
 });
 test('manual entry atomic, ledger idempotent, mirror and availability sync; no scope mismatch',async()=>{
  const q=await quote(),r=await apply(1,m,q);assert.deepEqual(await stock(),{stock_current:15,stock_reserved:0,stock_available:15});
  assert.equal((await pg.query("SELECT stock_quantity FROM products WHERE id='p1'")).rows[0].stock_quantity,15);
  assert.equal((await pg.query("SELECT estoque FROM commerce_products WHERE id='p1'")).rows[0].estoque,15);
  assert.equal((await apply(1,m,q)).movement_id,r.movement_id);assert.equal((await store.history(scope,'p1',1)).total,1);
  assert.equal(await store.receipt({userId:'owner',brandId:'b'},op(1)),null);
  await assert.rejects(apply(1,{...m,quantity:6},q),e=>e.code==='operation_conflict');
 });
 let oid;
 test('native PDV reserve succeeds under stock fence, exact reservation protected; stale quote and exit blocked',async()=>{
  const old=await quote(),q=await orders.quote(scope,sale);const r=await orders.create(scope,{operation_id:op(19),quote_revision:q.quote_revision,sale,confirm:true});oid=r.order_id;
  assert.deepEqual(await stock(),{stock_current:15,stock_reserved:2,stock_available:13});
  await assert.rejects(apply(2,m,old),e=>e.code==='revision_conflict');await assert.rejects(quote({action:"count",quantity:1,reason:"Contagem"}),e=>e.code==='reserved_or_unchanged');
  await assert.rejects(quote({action:"exit",quantity:14,reason:"Saída"}),e=>e.code==='reserved_or_unchanged');
  const d=await store.detail(scope,'p1');assert.equal(d.reservations.length,1);assert.equal(Number(d.product.reserved_sum),2);
  const out={action:'exit',quantity:3,reason:'Avaria QA'};await apply(3,out);assert.deepEqual(await stock(),{stock_current:12,stock_reserved:2,stock_available:10});
 });
 test('native payment deducts once and queue advances without another stock deduction',async()=>{
  const r=await orders.transition(scope,oid,{operation_id:op(20),revision:1,action:'record_payment',confirm:true,amount_cents:16000,payment_reference:'REC QA'});
  assert.equal(r.stage,'paid_manual');assert.deepEqual(await stock(),{stock_current:10,stock_reserved:0,stock_available:10});
  let queue=await store.expeditions(scope,1);assert.equal(queue.preparing,1);assert.equal(queue.operations_enabled,true);
  for(const [i,rev,a] of [[21,2,'prepare'],[22,3,'ready'],[23,4,'dispatch'],[24,5,'deliver']])await orders.transition(scope,oid,{operation_id:op(i),revision:rev,action:a,confirm:true});
  queue=await store.expeditions(scope,1);assert.equal(queue.delivered,1);assert.equal(queue.items[0].order_id,oid);assert.deepEqual(await stock(),{stock_current:10,stock_reserved:0,stock_available:10});
 });
 test('count with reason and retirement; no stock changes when stale/retired; guard missing fails closed',async()=>{
  const move={action:'count',quantity:8,reason:'Contagem QA'},q=await quote(move);
  await store.retire(scope,op(4),true);await assert.rejects(apply(4,move,q),e=>e.code==='operation_conflict');
  await apply(5,move,q);assert.deepEqual(await stock(),{stock_current:8,stock_reserved:0,stock_available:8});
  const r=await store.retire(scope,op(5),true);assert.equal(r.state,'confirmed');
  await pg.exec("ALTER TABLE inventory DISABLE TRIGGER native_stock_guard");
  await assert.rejects(quote(),e=>e.code==='pilot_disabled');await assert.rejects(orders.quote(scope,sale),e=>e.code==='stock_reconciliation_required');
 });
 test.after(()=>pg.close());
}
test('HTTP inventory permission, explicit organization, no-store and write gate',async()=>{
 const express=require('express');let mutations=0;
 const router=load('../src/routes/nativeInventory.ts',{express,'../middleware/auth':{authMiddleware:(req,res,next)=>req.headers.authorization==='Bearer qa'?(req.user={userId:'owner'},next()):res.sendStatus(401)},'../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='a';next()}},'../middleware/permissions':{requirePermission:p=>(req,res,next)=>p==='inventory:write'&&req.headers['x-deny']?res.sendStatus(403):next()},'../services/instanceOwnership':{resolveInstanceAuthScope:req=>({ownerUserId:'owner',isAffiliate:req.headers['x-affiliate']==='yes'})},'../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},'../services/nativeInventory':{...basic,NativeInventory:class{async list(){return {items:[]}}async move(){mutations++;return {state:'confirmed'}}}}}).default;
 const app=express();app.use(express.json());app.use(router);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));try{
 const u='http://127.0.0.1:'+server.address().port,req=(path,h={},method='GET')=>fetch(u+path,{method,headers:{authorization:'Bearer qa','content-type':'application/json',...h},...(method==='POST'?{body:'{}'}:{})});
 assert.equal((await req('/',{'x-brand-id':'b'})).status,403);assert.equal((await req('/',{'x-brand-id':'a','x-affiliate':'yes'})).status,403);const r=await req('/',{'x-brand-id':'a'});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await req('/products/p1/move',{'x-brand-id':'a','x-deny':'yes'},'POST')).status,403);assert.equal(mutations,0);assert.equal((await req('/products/p1/move',{'x-brand-id':'a'},'POST')).status,200);assert.equal(mutations,1);
 }finally{await new Promise(r=>server.close(r));}
});
