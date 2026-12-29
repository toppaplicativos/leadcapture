import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const out=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});assert.equal(out.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);const exports={};vm.runInNewContext(out.outputText,{exports,Date,Intl,require:p=>Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const {NativeDashboardStore,reportPeriod}=load('../src/services/nativeDashboard.ts',{'../config/database':{queryOne:async()=>null}});
const now=new Date('2026-12-28T20:00:00Z'),period=reportPeriod(7,'America/Sao_Paulo',now),scope={userId:'owner',brandId:'a'},allowed={radar:true,crm:true,whatsapp:true,commerce:true,campaigns:true,affiliates:true};
test('explicit reporting calendar and half-open bounds; invalid periods rejected',()=>{
 assert.equal(period.start,'2026-12-22');assert.equal(period.end,'2026-12-28');assert.equal(period.start_utc,'2026-12-22T03:00:00.000Z');assert.equal(period.end_exclusive_utc,'2026-12-29T03:00:00.000Z');
 assert.equal(reportPeriod(30,'UTC',now).end_exclusive_utc,'2026-12-29T00:00:00.000Z');
 assert.throws(()=>reportPeriod(100,'UTC',now));assert.throws(()=>reportPeriod(7,'untrusted',now));
});
test('disabled module never queries, failed source unavailable rather than zero',async()=>{
 let calls=[];const store=new NativeDashboardStore(async(sql)=>{calls.push(sql);if(sql.includes('customers'))throw Error('missing');return {count:0};});
 const r=await store.snapshot(scope,period,{...allowed,whatsapp:false,commerce:false,campaigns:false,affiliates:false});
 assert.equal(r.modules.whatsapp.state,'disabled');assert.equal(r.modules.orders.state,'disabled');assert.equal(r.modules.leads.state,'unavailable');assert.equal(r.modules.clients.state,'available');assert.equal(calls.length,2);assert.equal(r.conversion,null);
});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const one=async(sql,args=[])=>{let n=0;return (await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args)).rows[0]??null;};
 const store=new NativeDashboardStore(one);
 await pg.exec(`
 CREATE TABLE customers(id text,owner_user_id text,brand_id text,created_at timestamp,status text);
 CREATE TABLE clients(id text,user_id text,brand_id text,created_at timestamp,is_active boolean,status text);
 CREATE TABLE whatsapp_instances(id text,created_by text,brand_id text,owner_type text);
 CREATE TABLE whatsapp_conversations(id text,instance_id text,remote_jid text,is_group boolean,unread_count int);
 CREATE TABLE whatsapp_messages(id text,conversation_id text,instance_id text,remote_jid text,from_me boolean,message_timestamp timestamp,created_at timestamp);
 CREATE TABLE commerce_orders(id text,user_id text,brand_id text,valor_total numeric,status_pedido text,origem text,created_at timestamp,data_pagamento timestamp);
 CREATE TABLE order_management_meta(order_id text,user_id text,brand_id text,payment_status text,business_status text,channel text);
 CREATE TABLE campaign_history(user_id text,brand_id text,created_at timestamp,status text);
 CREATE TABLE inventory(user_id text,brand_id text,stock_current int,stock_available int,stock_min int);
 CREATE TABLE products(user_id text,brand_id text,active boolean);
 CREATE TABLE affiliates(owner_user_id text,brand_id text,status text);
 INSERT INTO commerce_orders VALUES
 ('paid','owner','a',100,'pago','checkout_web','2026-12-28 03:00','2026-12-28 04:00'),
 ('pending','owner','a',200,'aguardando_pagamento','whatsapp','2026-12-28 10:00',NULL),
 ('cancel','owner','a',150,'cancelado','checkout_web','2026-12-28 11:00',NULL),
 ('refund','owner','a',70,'estornado','checkout_web','2026-12-28 12:00','2026-12-28 12:00'),
 ('prior','owner','a',40,'criado','whatsapp','2026-12-22 02:59',NULL),
 ('future','owner','a',50,'criado','whatsapp','2026-12-29 03:00',NULL),
 ('b','owner','b',900,'pago','checkout_web','2026-12-28 10:00','2026-12-28 10:30'),
 ('null','owner',NULL,800,'pago','checkout_web','2026-12-28 10:00','2026-12-28 10:30'),
 ('other','other','a',700,'pago','checkout_web','2026-12-28 10:00','2026-12-28 10:30');
 INSERT INTO order_management_meta VALUES('paid','owner','a','paid','entregue','Site'),('pending','owner','b','paid','entregue','EXCLUDED');
 INSERT INTO customers VALUES('l1','owner','a','2026-12-28','convertido'),('l2','owner','a','2026-12-28','replied'),('l3','owner','b','2026-12-28','converted'),('l4','other','a','2026-12-28','new');
 INSERT INTO clients VALUES('c1','owner','a','2026-12-28',true,'converted'),('c2','owner','b','2026-12-28',true,'converted');
 INSERT INTO whatsapp_instances VALUES('ia','owner','a','admin'),('ib','owner','b','admin'),('if','owner','a','affiliate');
 INSERT INTO whatsapp_conversations VALUES('ca','ia','123@s.whatsapp.net',false,2),('cb','ib','123@s.whatsapp.net',false,1),('cf','if','123@s.whatsapp.net',false,1),('group','ia','123@g.us',true,1);
 INSERT INTO whatsapp_messages VALUES('a','ca','ia','123@s.whatsapp.net',false,'2026-12-28','2026-12-28'),('r','ca','ia','123@s.whatsapp.net',true,'2026-12-28','2026-12-28'),('wrong','ca','ib','123@s.whatsapp.net',false,'2026-12-28','2026-12-28'),('wrongjid','ca','ia','999@s.whatsapp.net',false,'2026-12-28','2026-12-28'),('b','cb','ib','123@s.whatsapp.net',false,'2026-12-28','2026-12-28'),('f','cf','if','123@s.whatsapp.net',false,'2026-12-28','2026-12-28');
 INSERT INTO campaign_history VALUES('owner','a','2026-12-28','running'),('owner','b','2026-12-28','running');
 INSERT INTO inventory VALUES('owner','a',3,0,2),('owner','b',500,500,2);INSERT INTO products VALUES('owner','a',true),('owner','b',true);
 INSERT INTO affiliates VALUES('owner','a','active'),('owner','b','active');
 `);
 test('real SQL: exact scope, placed R$520 vs marked paid R$100, period breakdown agreement, no fabricated funnel',async()=>{
  const m=(await store.snapshot(scope,period,allowed)).modules;
  for(const [k,v] of Object.entries(m))assert.equal(v.state,'available',k);
  const o=m.orders.data;assert.equal(Number(o.placed_cents),52000);assert.equal(Number(o.marked_paid_cents),10000);assert.equal(o.orders,4);assert.equal(o.delivered,1);assert.equal(o.statuses.reduce((s,x)=>s+x.count,0),4);assert.equal(o.channels.reduce((s,x)=>s+x.count,0),4);assert.equal(o.daily.reduce((s,x)=>s+x.orders,0),4);assert.equal(o.daily[0].date,'2026-12-28');assert.ok(!JSON.stringify(o).includes('EXCLUDED'));
  assert.equal(m.leads.data.captured,2);assert.equal(m.leads.data.converted,1);assert.equal(m.clients.data.active_now,1);assert.equal(m.whatsapp.data.inbound_messages,1);assert.equal(m.whatsapp.data.recorded_outbound,1);assert.equal(m.whatsapp.data.unread_now,1);
  assert.equal(m.stock.data.empty,1);assert.equal(m.campaigns.data.active_now,1);assert.equal(m.affiliates.data.total,1);
  const b=(await store.snapshot({...scope,brandId:'b'},period,allowed)).modules;assert.equal(Number(b.orders.data.placed_cents),90000);
  const z=(await store.snapshot({...scope,brandId:'z'},period,allowed)).modules;assert.equal(Number(z.orders.data.placed_cents),0);assert.equal(z.orders.data.orders,0);
 });
 test('partial refund and fulfillment metadata never become provider-confirmed net revenue',async()=>{
  await pg.exec("CREATE TABLE payment_transactions(order_id text,status text,amount numeric,raw_response jsonb); INSERT INTO payment_transactions VALUES ('paid','paid',100,'{\"status_detail\":\"partially_refunded\",\"amount_refunded\":25}'); INSERT INTO commerce_orders VALUES ('prep','owner','a',120,'criado','checkout_web','2026-12-28',NULL); INSERT INTO order_management_meta VALUES ('prep','owner','a','paid','em_preparacao','Site')");
  const r=await store.snapshot(scope,period,allowed);assert.equal(Number(r.modules.orders.data.placed_cents),64000);assert.equal(r.modules.orders.data.marked_paid_cents,null);assert.equal(r.modules.orders.data.uncertain_payments,1);assert.equal(r.confirmed_net_cents,null);
  await pg.exec("DELETE FROM commerce_orders WHERE id='prep'; DELETE FROM order_management_meta WHERE order_id='prep'");
  const p=await store.snapshot(scope,period,allowed);assert.equal(Number(p.modules.orders.data.marked_paid_cents),10000);assert.equal(p.confirmed_net_cents,null);
 });
 test('real SQL: ambiguous payment unavailable instead of zero; count decrease replaces actual snapshot',async()=>{
  await pg.exec("UPDATE commerce_orders SET data_pagamento=NULL WHERE id='paid'; DELETE FROM customers WHERE id='l2'");
  const r=await store.snapshot(scope,period,allowed);assert.equal(r.modules.orders.data.marked_paid_cents,null);assert.equal(r.modules.orders.data.uncertain_payments,1);assert.equal(r.modules.leads.data.captured,1);assert.equal(r.conversion,null);
 });
 test('HTTP guard only accepts exact scope and valid reporting range',async()=>{
  const express=require('express'),route=load('../src/routes/nativeDashboard.ts',{
   express,'../middleware/auth':{authMiddleware:(req,res,next)=>req.headers.authorization==='Bearer fixture'?(req.user={userId:'owner'},next()):res.status(401).json({error:'unauthorized'})},
   '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,features:{crm:true},modules:{prospect_radar:true,whatsapp:true,catalog:true,campaigns:true,affiliates:true}})},
   '../services/nativeDashboard':{reportPeriod,NativeDashboardStore:class{snapshot(s,p,a){return store.snapshot(s,p,a)}}},
  });
  const app=express();app.use('/api/dashboard-native',route.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  try{const u='http://127.0.0.1:'+server.address().port+'/api/dashboard-native',req=(suffix,h)=>fetch(u+suffix,{headers:{authorization:'Bearer fixture',...h}});assert.equal((await req('',{})).status,403);assert.equal((await req('',{'x-brand-id':'b'})).status,403);assert.equal((await req('',{'x-brand-id':'a','x-fixture-affiliate':'yes'})).status,403);assert.equal((await req('?days=99',{'x-brand-id':'a'})).status,400);const ok=await req('?days=7&zone=UTC',{'x-brand-id':'a'});assert.equal(ok.status,200);assert.equal(ok.headers.get('cache-control'),'no-store');assert.equal((await ok.json()).brand_id,'a');}finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>pg.close());
}
