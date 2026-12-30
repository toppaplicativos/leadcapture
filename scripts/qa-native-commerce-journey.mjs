// Local-only synthetic commerce journey. Never connects to a real database,
// gateway, postal provider or WhatsApp. Run from the repository with
// LEADCAPTURE_QA_COMMERCE=1 and RADAR_PGLITE_MODULE set to local PGlite.
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
import assert from 'node:assert/strict';
if(process.env.LEADCAPTURE_QA_COMMERCE!=='1'||!process.env.RADAR_PGLITE_MODULE)throw Error('Explicit isolated QA mode and local PGlite module required');
const require=createRequire(import.meta.url),ts=require('typescript'),express=require('express');
let externalCalls=0;const blockedFetch=async()=>{externalCalls++;throw Error('External network prohibited in QA')};
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,URL,URLSearchParams,AbortSignal,TextDecoder,fetch:blockedFetch,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [r.fields?.length?r.rows:{affectedRows:r.affectedRows}];};
let mutex=Promise.resolve();
async function connection(){const prior=mutex;let unlock;mutex=new Promise(r=>unlock=r);await prior;return {query:run,release:unlock};}
async function scopedRun(s,a){const c=await connection();try{return await c.query(s,a)}finally{c.release()}}
const db={getPool:()=>({getConnection:connection}),query:async(s,a)=>(await scopedRun(s,a))[0],queryOne:async(s,a)=>(await scopedRun(s,a))[0][0]||null};
const pricing=load('../src/services/productVolumePricing.ts');
const order=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':pricing});
const offer=load('../src/services/offerCatalog.ts',{'../config/database':db,'../utils/logger':{logger:{warn(){}}}});
const storefront=load('../src/services/nativeStorefront.ts',{'../config/database':db,'./offerCatalog':offer});
const stripe=load('../src/services/nativeStripeTestGateway.ts');
const postalModule=load('../src/services/nativePostal.ts');
const {NativeCheckout}=load('../src/services/nativeCheckout.ts',{'../config/database':db,'./nativeOrderOperations':order,'./nativeStorefront':storefront,'./nativeStripeTestGateway':stripe,'./nativePostal':postalModule});
const admin=new order.NativeOrderOperations();
let postalCalls=0,gatewayCalls=0;
const qaGateway=new Proxy({}, {get(){return async()=>{gatewayCalls++;throw Error('No gateway calls allowed in manual QA');};}});
const svc=new NativeCheckout(qaGateway,async(provider,cep)=>{postalCalls++;assert.equal(provider,'viacep');return cep==='60123456'?{status:'found',reference:{cep,city:'Fortaleza',state:'CE',street:'Rua QA',district:'QA'}}:{status:'not_found',reference:null};});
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

await pg.exec(`
CREATE TABLE collections(id text primary key,user_id text,brand_id text,slug text,name text,description text,type text,product_ids jsonb,filter_rules jsonb,image_url text,position int,is_active boolean);
UPDATE brand_units SET name='Aurora Studio · QA',slogan='Cuidados e acessórios',primary_color='#315443' WHERE id='a';
UPDATE storefront_stores SET name='Aurora Studio · QA',brand_json='{"status":"aberto","description":"Loja fictícia de homologação"}' WHERE id='sa';
UPDATE storefront_products SET name='Kit profissional QA',description='Produto fictício para homologar o checkout e o acompanhamento.',images_json='["/uploads/product-images/qa-kit.jpg"]' WHERE id='l1';
UPDATE coupons SET usage_limit_total=10 WHERE id='c1';
INSERT INTO native_order_pilot_brands VALUES ('owner','a',true);
INSERT INTO native_inventory_pilot_products VALUES ('p1','owner','a',true);
INSERT INTO native_checkout_pilot_stores(store_id,user_id,brand_id,enabled,pickup_address,payment_methods,delivery_prefixes,delivery_cents,pending_limit) VALUES ('sa','owner','a',true,'Rua QA 10','["pix","cartao"]','["60123"]',1200,10);
INSERT INTO native_checkout_hold_pilot_stores VALUES ('sa','owner','a',true,15);
INSERT INTO native_checkout_tracking_pilot_stores VALUES ('sa','owner','a',true,90);
INSERT INTO native_checkout_postal_pilot_stores VALUES ('sa','owner','a',true,'viacep','manual_review',20);
`);
for(const flag of ['NATIVE_PUBLIC_CHECKOUT_ENABLED','NATIVE_CHECKOUT_HOLDS_ENABLED','NATIVE_CHECKOUT_TRACKING_ENABLED','NATIVE_CHECKOUT_POSTAL_ENABLED'])process.env[flag]='true';
process.env.NATIVE_PUBLIC_CHECKOUT_KEY=crypto.randomBytes(32).toString('hex');process.env.NATIVE_CHECKOUT_TRACKING_KEY=crypto.randomBytes(32).toString('hex');
for(const flag of ['NATIVE_CHECKOUT_GATEWAY_TEST_ENABLED','NATIVE_CHECKOUT_GATEWAY_TEST_WORKER_ENABLED','NATIVE_CHECKOUT_HOLD_WORKER_ENABLED'])process.env[flag]='false';
delete process.env.NATIVE_CHECKOUT_TEST_DB_ACK;
delete process.env.NATIVE_STRIPE_TEST_WEBHOOK_SECRET;
const router=load('../src/routes/nativeStorefront.ts',{'../services/nativeStorefront':storefront,'../services/nativeOrderOperations':order,'../services/nativeCheckout':{NativeCheckout:class{constructor(){return svc;}}},'../middleware/rateLimit':{rateLimit:()=> (_req,_res,next)=>next()}});
const app=express();let armed=false,dropped=0,lastCode=null,lastOrder=null;
app.use((req,res,next)=>{if(req.headers.origin==='http://127.0.0.1:8796'){res.setHeader('Access-Control-Allow-Origin',req.headers.origin);res.setHeader('Access-Control-Allow-Headers','Content-Type,Accept,Cache-Control,Authorization,X-Brand-Id');res.setHeader('Access-Control-Allow-Methods','GET,POST,OPTIONS,PUT,PATCH,DELETE');}if(req.method==='OPTIONS')return res.status(204).end();res.setHeader('Cache-Control','no-store');next();});
app.use(express.json({limit:'1mb'}));
app.post('/qa/arm',(req,res)=>{armed=true;res.json({armed:true});});
app.get('/qa/state',async(req,res)=>{const [stock]=(await pg.query("SELECT stock_current,stock_reserved,stock_available FROM inventory WHERE id='i1'")).rows;const [counts]=(await pg.query("SELECT (SELECT COUNT(*)::int FROM commerce_orders) AS orders,(SELECT COUNT(*)::int FROM native_checkout_receipts WHERE order_id IS NOT NULL) AS receipts,(SELECT used_count FROM coupons WHERE id='c1') AS uses")).rows;const stages=(await pg.query("SELECT stage,count(*)::int AS n FROM native_order_control GROUP BY stage ORDER BY stage")).rows;res.json({stock,counts,stages,dropped,postalCalls,gatewayCalls,externalCalls});});
app.post('/qa/advance',async(req,res)=>{
 try{if(!lastOrder||!lastCode)throw Error('No actual receipt');const [row]=(await pg.query("SELECT valor_total FROM commerce_orders WHERE id=$1",[lastOrder])).rows;const total=Math.round(Number(row.valor_total)*100);
  const scope={userId:'owner',brandId:'a'},op=(action)=>crypto.createHash('sha256').update(lastOrder+action).digest('hex').slice(0,32);
  await admin.transition(scope,lastOrder,{operation_id:op('record_payment'),revision:1,action:'record_payment',confirm:true,payment_reference:'QA E2E '+lastOrder,amount_cents:total});
  for(const [action,revision] of [['prepare',2],['ready',3],['dispatch',4],['deliver',5]])await admin.transition(scope,lastOrder,{operation_id:op(action),revision,action,confirm:true});
  const tracked=await svc.track('aurora',{store_id:'sa',code:lastCode});assert.equal(tracked.stage,'delivered');assert.equal(tracked.item_count,1);
  await assert.rejects(svc.track('outra',{store_id:'sb',code:lastCode}),e=>e.code==='tracking_not_found');
  assert.ok(!JSON.stringify(tracked).includes('qa@example.invalid'));
  res.json({success:true,stage:tracked.stage,milestones:tracked.milestones.map(x=>x.stage),crossStoreDenied:true});
 }catch(e){console.error('QA advance failed',e.code||e.message);res.status(500).json({error:'fixture_advance_failed'});}
});
app.get('/uploads/product-images/qa-kit.jpg',(req,res)=>res.type('jpg').send(readFileSync(new URL('../apps/leadcapture_flutter/assets/commerce-desk.jpg',import.meta.url))));
app.use('/api/storefront-native/public',(req,res,next)=>{
 const send=res.json.bind(res);
 res.json=(data)=>{
  if(req.path.endsWith('/checkout/submit')&&data?.success===true&&data?.order_id){
   lastOrder=data.order_id;lastCode=data.tracking_code;
   if(armed){armed=false;dropped++;}
  }
  if(req.path.endsWith('/checkout/recover')&&data?.success===true&&data?.order_id){lastOrder=data.order_id;lastCode=data.tracking_code;}
  return send(data);
 };
 next();
},router.default);
if(process.env.LEADCAPTURE_QA_INTEGRATED==='1'){const {mountIntegratedQa}=await import('./qa-native-integrated.mjs');await mountIntegratedQa({app,pg,db,load,order});}
app.use((req,res)=>res.status(404).json({error:'fixture_route_not_found'}));
const qaPort=process.env.LEADCAPTURE_QA_BASELINE==='1'?8782:8797;
const server=app.listen(qaPort,'127.0.0.1',()=>console.log('Isolated commerce QA API ready on 127.0.0.1:'+qaPort));
process.on('SIGTERM',()=>server.close(async()=>{await pg.close();process.exit(0);}));
