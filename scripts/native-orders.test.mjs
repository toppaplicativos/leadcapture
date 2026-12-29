import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const result=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(result.outputText,{exports,Date,Intl,require:p=>Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const dash=load('../src/services/nativeDashboard.ts',{'../config/database':{queryOne:async()=>null}});
const native=load('../src/services/nativeOrders.ts',{'../config/database':{queryOne:async()=>null},'./nativeDashboard':dash});
const {NativeOrdersStore,parseOrderFilters}=native,scope={userId:'owner',brandId:'a'},now=new Date('2026-12-28T20:00:00Z'),f=parseOrderFilters({days:'7'});
test('validates bounded filters and literal inputs',()=>{assert.equal(f.days,7);assert.throws(()=>parseOrderFilters({page:'0'}));assert.throws(()=>parseOrderFilters({status:'injection'}));assert.throws(()=>parseOrderFilters({days:['7']}));assert.throws(()=>parseOrderFilters({search:'a'.repeat(101)}));assert.throws(()=>parseOrderFilters({zone:'incorrect'}));});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const queries=[];
 const one=async(sql,args=[])=>{assert.ok(/^\s*(WITH|SELECT)/.test(sql));queries.push(sql);let n=0;return (await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args)).rows[0]??null;};
 const store=new NativeOrdersStore(one);
 await pg.exec(`
 CREATE TABLE commerce_orders(id text primary key,user_id text,brand_id text,customer_name text,customer_phone text,customer_email text,created_at timestamp,status_pedido text,forma_pagamento text,origem text,valor_total numeric,subtotal numeric,desconto numeric,data_pagamento timestamp);
 CREATE TABLE order_management_meta(order_id text primary key,user_id text,brand_id text,business_status text,payment_status text,delivery_status text,channel text);
 CREATE TABLE commerce_order_items(id int,order_id text,nome text,quantidade int,valor_unitario numeric,valor_total numeric);
 CREATE TABLE order_management_timeline(order_id text,user_id text,brand_id text,status text,event_key text,actor_type text,timestamp timestamp);
 CREATE TABLE commerce_order_events(order_id text,event_type text,created_at timestamp);
 CREATE TABLE payment_transactions(account_id text,order_id text,status text,currency text);
 CREATE TABLE whatsapp_instances(id text,created_by text,brand_id text,owner_type text,name text,phone text);
 CREATE TABLE whatsapp_conversations(id text,instance_id text,remote_jid text,contact_phone text,is_group boolean,last_message_at timestamp);
 INSERT INTO whatsapp_instances VALUES ('ia','owner','a','admin','QA','5585111111111'),('ib','owner','b','admin','PRIVATE','5585111111111'),('self','owner','a','admin','SELF','5585999999999'),('affiliate','owner','a','affiliate','PRIVATE','5585111111111');
 INSERT INTO whatsapp_conversations VALUES ('valid','ia','5585999999999@s.whatsapp.net','5585999999999',false,'2026-12-28'),('foreign','ib','5585999999999@s.whatsapp.net','5585999999999',false,'2026-12-28'),('self','self','5585999999999@s.whatsapp.net','5585999999999',false,'2026-12-28'),('affiliate','affiliate','5585999999999@s.whatsapp.net','5585999999999',false,'2026-12-28'),('wrong','ia','5585999999999@s.whatsapp.net','5585111111111',false,'2026-12-28'),('lid','ia','5585999999999@lid','5585999999999',false,'2026-12-28');
 INSERT INTO commerce_orders VALUES
 ('paid','owner','a','Ana','5585999999999','ana@example.invalid','2026-12-28 10:00','pago','pix','checkout_web',100,110,10,'2026-12-28'),
 ('pending','owner','a','Bia',NULL,NULL,'2026-12-28 11:00','aguardando_pagamento','boleto','whatsapp',90,90,0,NULL),
 ('ambiguous','owner','a','Cris',NULL,NULL,'2026-12-28 12:00','criado','pix','checkout_web',150,150,0,NULL),
 ('refund','owner','a','Dani',NULL,NULL,'2026-12-28 13:00','estornado','cartao','checkout_web',60,60,0,'2026-12-28'),
 ('foreign','owner','b','PRIVATE',NULL,NULL,'2026-12-28 13:00','pago','pix','checkout_web',999,999,0,NULL),
 ('unassigned','owner',NULL,'PRIVATE',NULL,NULL,'2026-12-28','pago','pix','checkout_web',999,999,0,NULL),
 ('other-owner','other','a','PRIVATE',NULL,NULL,'2026-12-28','pago','pix','checkout_web',999,999,0,NULL),
 ('prior','owner','a','Old',NULL,NULL,'2026-12-22 02:59','criado','pix','checkout_web',900,900,0,NULL);
 INSERT INTO order_management_meta VALUES ('paid','owner','a','em_preparacao','paid','preparando','Site'),('pending','owner','b','entregue','paid','entregue','PRIVATE'),('ambiguous','owner','a','em_preparacao','paid','preparando','Site'),('refund','owner','a','entregue','paid','entregue','Site');
 INSERT INTO commerce_order_items VALUES (1,'paid','Kit',2,50,100),(2,'foreign','PRIVATE',1,999,999);
 INSERT INTO commerce_order_events VALUES ('paid','created','2026-12-28');
 INSERT INTO order_management_timeline VALUES ('paid','owner','a','em_preparacao','order.status_changed','admin','2026-12-28 12:00'),('paid','owner','b','PRIVATE','PRIVATE','admin','2026-12-28 12:00');
 INSERT INTO payment_transactions VALUES ('owner::a','paid','paid','BRL'),('owner::b','paid','paid','BRL'),('owner','paid','paid','BRL');
 `);
 test('list has scoped totals, date cohort, separated payment states, no cross-tenant metadata',async()=>{const r=await store.list(scope,f,now);assert.equal(r.total,4);assert.equal(r.period_count,4);assert.equal(Number(r.placed_cents),40000);assert.equal(r.pending_count,1);assert.equal(r.review_count,1);assert.equal(r.confirmed_net_cents,null);assert.ok(!JSON.stringify(r).includes('PRIVATE'));assert.equal(r.orders.find(o=>o.id==='refund').business_status,'estornado');assert.equal(r.orders.find(o=>o.id==='ambiguous').payment_state,'review');});
 test('search/filter exact payment and period totals stable; literal wildcard',async()=>{const r=await store.list(scope,{...f,search:'ana',payment:'pix',status:'em_preparacao'},now);assert.equal(r.total,1);assert.equal(r.orders[0].id,'paid');assert.equal(r.period_count,4);assert.equal((await store.list(scope,{...f,search:'%'},now)).total,0);assert.equal((await store.list(scope,{...f,paymentState:'review'},now)).orders[0].id,'ambiguous');assert.equal((await store.list(scope,{...f,search:'#PAID'},now)).orders[0].id,'paid');});
 test('detail refuses foreign and unassigned rows; item and events scoped; payment account exact',async()=>{for(const id of ['foreign','unassigned','other-owner'])assert.equal(await store.detail(scope,id),null);const d=await store.detail(scope,'paid');assert.equal(d.order.id,'paid');assert.equal(d.items.length,1);assert.equal(d.timeline.length,2);assert.equal(d.payment_records.records,1);assert.equal(d.confirmed_net_cents,null);assert.ok(!JSON.stringify(d).includes('PRIVATE'));});
 test('only exact direct conversation in brand, no group/LID/self/affiliate',async()=>{const d=await store.detail(scope,'paid',true);assert.equal(d.conversations_state,'available');assert.equal(d.conversations.length,1);assert.equal(d.conversations[0].id,'valid');assert.equal(d.conversation_phone,'5585999999999');assert.equal((await store.detail(scope,'paid',false)).conversations_state,'disabled');assert.equal((await store.detail(scope,'pending',true)).conversations_state,'no_verified_number');});
 test('missing ledger explicitly unavailable rather than zero',async()=>{await pg.exec('DROP TABLE payment_transactions');const d=await store.detail(scope,'paid');assert.equal(d.payment_records_state,'unavailable');assert.equal(d.payment_records,null);});
 test('pagination bounded and order deterministic',async()=>{await pg.exec("INSERT INTO commerce_orders SELECT 'id'||i,'owner','a','Test',NULL,NULL,'2026-12-28','criado','pix','checkout_web',1,1,0,NULL FROM generate_series(1,30) i");const one=await store.list(scope,f,now),two=await store.list(scope,{...f,page:2},now);assert.equal(one.orders.length,25);assert.equal(two.orders.length,9);assert.equal(new Set([...one.orders,...two.orders].map(x=>x.id)).size,34);});
 test.after(()=>pg.close());
}
test('route authenticates, verifies exact brand and permission, denies write and foreign detail',async()=>{
 const express=require('express'),route=load('../src/routes/nativeOrders.ts',{express,
 '../middleware/auth':{authMiddleware:(req,res,next)=>req.headers.authorization==='Bearer test'?(req.user={userId:'owner'},next()):res.sendStatus(401)},
 '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='a';next()}},
 '../middleware/permissions':{requirePermission:p=>(req,res,next)=>{assert.equal(p,'orders:read');req.headers['x-deny']?res.sendStatus(403):next()}},
 '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({ownerUserId:'owner',isAffiliate:req.headers['x-affiliate']==='yes'})},
 '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},
 '../services/nativeOrders':{...native,NativeOrdersStore:class{list(s){return {brand_id:s.brandId,orders:[]};}detail(){return null;}}}
 });
 const app=express();app.use('/api/orders-native',route.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 try{const url='http://127.0.0.1:'+server.address().port+'/api/orders-native',req=(suffix='',headers={},method='GET')=>fetch(url+suffix,{method,headers:{authorization:'Bearer test',...headers}});assert.equal((await fetch(url)).status,401);assert.equal((await req()).status,403);assert.equal((await req('',{'x-brand-id':'b'})).status,403);assert.equal((await req('',{'x-brand-id':'a','x-affiliate':'yes'})).status,403);assert.equal((await req('',{'x-brand-id':'a','x-deny':'1'})).status,403);assert.equal((await req('?page=-1',{'x-brand-id':'a'})).status,400);const r=await req('',{'x-brand-id':'a'});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await req('/foreign',{'x-brand-id':'a'})).status,404);assert.equal((await req('/foreign',{'x-brand-id':'a'},'PATCH')).status,404);
 }finally{await new Promise(r=>server.close(r));}
});
