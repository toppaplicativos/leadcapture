import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const scope={userId:'owner',brandId:'a'},op=i=>(i).toString(16).padStart(32,'0');
const payload={name:'Novo kit QA',description:'Descrição QA',category_id:'cat-a',price_cents:12345,promo_cents:11200,unit:'unidade'};
const presentation=load('../src/services/nativeCatalogPresentation.ts',{'./productVolumePricing':load('../src/services/productVolumePricing.ts')});
const basic=load('../src/services/nativeCatalog.ts',{'../config/database':{},'./nativeCatalogPresentation':presentation});
test('strict product filters',()=>{assert.equal(basic.catalogFilters({page:'2',type:'physical_product'}).page,2);for(const q of [{page:'0'},{type:'bad'},{q:['a']},{category:'../x'},{status:'published'}])assert.throws(()=>basic.catalogFilters(q));});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*(SELECT|WITH)/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null};
 const {NativeCatalog,catalogFilters}=load('../src/services/nativeCatalog.ts',{'../config/database':db,'./nativeCatalogPresentation':presentation});const store=new NativeCatalog();
 await pg.exec(`
 CREATE TABLE categories(id text PRIMARY KEY,user_id text,brand_id text,name text);
 CREATE TABLE products(id text PRIMARY KEY,user_id text,brand_id text,name text,description text,subtitle text,features jsonb DEFAULT '[]',category text,price numeric(12,2),promo_price numeric(12,2),unit text,type text,cta_type text,metadata_json jsonb DEFAULT '{}',configurator_json jsonb DEFAULT '{}',bundle_items_json jsonb DEFAULT '[]',service_config_json jsonb DEFAULT '{}',currency_prices_json jsonb DEFAULT '{}',seo_json jsonb DEFAULT '{}',media_json jsonb DEFAULT '{}',stock_quantity int,stock_threshold_low int DEFAULT 5,stock_status text,active boolean,image_url text,created_at timestamp,updated_at timestamp);
 CREATE TABLE product_variants(id text PRIMARY KEY,product_id text,name text,sku text,attributes_json jsonb,price numeric,promo_price numeric,stock_quantity int,is_active boolean,position int);
 CREATE TABLE price_tables(id text PRIMARY KEY,user_id text,brand_id text,name text,active boolean);
 CREATE TABLE price_table_items(product_id text,price_table_id text,custom_price numeric,custom_promo_price numeric);
 CREATE TABLE commerce_products(id text PRIMARY KEY);
 CREATE TABLE inventory(product_id text,user_id text,brand_id text,stock_current int,stock_reserved int,stock_available int,stock_min int);
 CREATE TABLE storefront_stores(id text PRIMARY KEY,owner_user_id text,brand_id text,name text,status text);
 CREATE TABLE storefront_products(id text PRIMARY KEY,metadata_json jsonb,store_id text,is_active boolean,price numeric,currency text);
 CREATE TABLE product_relations(product_id text,related_product_id text);
 INSERT INTO categories VALUES ('cat-a','owner','a','Cuidados'),('cat-b','owner','b','PRIVATE');
 INSERT INTO products(id,user_id,brand_id,name,category,price,promo_price,unit,type,metadata_json,stock_quantity,stock_status,active,updated_at)
 VALUES ('live','owner','a','Kit QA','cat-a',125,115,'unidade','physical','{}',3,'low_stock',true,now()),('draft','owner','a','Rascunho QA','cat-a',20,null,'unidade','physical_product','{"is_draft":true,"keep":"original"}',null,'unlimited',false,now()),('complex','owner','a','Curso QA','cat-a',99,null,'unidade','course','{}',null,'unlimited',true,now()),('foreign','owner','b','FOREIGN','cat-b',5,null,'unidade','physical','{}',5,'in_stock',true,now()),('orphan','owner',null,'NO BRAND','cat-a',9,null,'unidade','physical','{}',null,'unlimited',true,now());
 INSERT INTO product_variants VALUES ('var','live','Grande','SKU1','{"size":"G"}',130,null,2,true,1);
 INSERT INTO price_tables VALUES ('t1','owner','a','Atacado',true),('t2','owner','b','PRIVATE',true);
 INSERT INTO price_table_items VALUES ('live','t1',100,null),('live','t2',1,null);
 INSERT INTO inventory VALUES ('live','owner','a',5,2,3,5);
 INSERT INTO storefront_stores VALUES ('store-a','owner','a','Loja QA','active'),('store-b','owner','b','SECRET','active');
 INSERT INTO storefront_products VALUES ('listing-a','{"source_product_id":"live"}','store-a',true,115,'BRL'),('listing-b','{"source_product_id":"live"}','store-b',true,1,'BRL');
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-catalog-drafts.sql',import.meta.url),'utf8'));
 const list=(q={})=>store.list(scope,catalogFilters(q));
 test('real scoped SQL list and categories, filters and detail, no write on read',async()=>{
  const d=await list();assert.equal(d.catalog_count,3);assert.equal(d.active_count,2);assert.equal(d.draft_count,1);assert.equal(d.attention_count,1);assert.equal(d.categories.length,1);assert.equal(d.mutation_enabled,false);
  assert.equal((await list({type:'physical_product'})).total,2);assert.equal((await list({q:'Cuidados',status:'draft'})).total,1);
  assert.equal(await store.detail(scope,'foreign'),null);assert.equal(await store.detail(scope,'orphan'),null);
  const p=await store.detail(scope,'live');assert.equal(p.variants.length,1);assert.equal(p.price_tables.length,1);assert.equal(p.editable,false);assert.equal(p.inventory_state,'consistent');assert.equal(p.store_links.length,1);assert.equal(p.store_links[0].store_name,'Loja QA');
 });
 let created;
 const save=(i,more={})=>store.save(scope,{operation_id:op(i),product_id:null,revision:null,draft:payload,confirm:true,...more});
 test('pilot off, no mutation; input validation before transaction',async()=>{
  await assert.rejects(save(1),e=>e.code==='pilot_disabled');assert.equal(await store.receipt(scope,op(1)),null);
  await assert.rejects(save(2,{draft:{...payload,active:true}}));await assert.rejects(save(2,{draft:{...payload,promo_cents:15000}}));
  await pg.exec("INSERT INTO native_catalog_pilot_brands VALUES ('owner','a',true)");
  await assert.rejects(save(2,{draft:{...payload,category_id:'cat-b'}}),e=>e.code==='category_unavailable');
 });
 test('create inactive canonical product, idempotent exact receipt and no inventory/commerce/public row',async()=>{
  created=await save(3);assert.equal(created.state,'saved');assert.equal((await save(3)).product_id,created.product_id);
  const row=(await pg.query('SELECT active,stock_quantity,price,promo_price,metadata_json FROM products WHERE id=$1',[created.product_id])).rows[0];
  assert.equal(row.active,false);assert.equal(row.stock_quantity,null);assert.equal(Number(row.price),123.45);assert.equal(Number(row.promo_price),112);assert.equal(row.metadata_json.is_draft,true);
  assert.equal((await pg.query('SELECT count(*) FROM commerce_products')).rows[0].count,0);assert.equal((await pg.query('SELECT count(*) FROM inventory')).rows[0].count,1);assert.equal((await pg.query('SELECT count(*) FROM storefront_products')).rows[0].count,2);
  await assert.rejects(save(3,{draft:{...payload,name:'Other'}}),e=>e.code==='operation_conflict');
  assert.equal(await store.receipt({userId:'owner',brandId:'b'},op(3)),null);
 });
 test('revision exact update existing draft with metadata preserved, stale rejected',async()=>{
  const d=await store.detail(scope,'draft');assert.equal(d.editable,true);
  const r=await save(4,{product_id:'draft',revision:d.revision,draft:{...payload,name:'Editado QA'}});
  assert.equal(r.product_id,'draft');const p=await store.detail(scope,'draft');assert.equal(p.product.name,'Editado QA');assert.equal(p.product.active,false);
  assert.equal((await pg.query("SELECT metadata_json->>'keep' AS keep FROM products WHERE id='draft'")).rows[0].keep,'original');
  await assert.rejects(save(5,{product_id:'draft',revision:d.revision}),e=>e.code==='revision_conflict');
 });
 test('active, foreign, linked or stocked products cannot be edited by native draft channel',async()=>{
  const d=await store.detail(scope,'live');await assert.rejects(save(6,{product_id:'live',revision:d.revision}),e=>e.code==='specialized_product');
  await assert.rejects(save(6,{product_id:'foreign',revision:'f'.repeat(64)}),e=>e.code==='product_not_found');
  await pg.exec("INSERT INTO storefront_products(id,metadata_json) VALUES ('s1','{\"source_product_id\":\"draft\"}')");
  const p=await store.detail(scope,'draft');assert.equal(p.editable,false);await assert.rejects(save(6,{product_id:'draft',revision:p.revision}),e=>e.code==='specialized_product');
 });
 test('retire creates tombstone; committed receipt wins',async()=>{assert.equal((await store.retire(scope,op(7),true)).state,'retired');await assert.rejects(save(7),e=>e.code==='operation_conflict');assert.equal((await store.retire(scope,op(3),true)).product_id,created.product_id);});
 test('rich draft stores real canonical presentation, validated private photo, price ladder, no publish',async()=>{
  const png=await require('sharp')({create:{width:80,height:80,channels:3,background:'#aabbcc'}}).png().toBuffer();
  const draft={...payload,presentation:{type:'physical_product',cta_type:'buy',subtitle:'Kit para profissionais',features:['Benefício 1','Benefício 2'],seo:{meta_title:'Kit QA',meta_description:'Descrição SEO QA'},volume:{minimum:5,price_cents:9900},images:[{base64:png.toString('base64')}]}};
  const r=await save(20,{draft});assert.equal((await save(20,{draft})).product_id,r.product_id);
  const d=await store.detail(scope,r.product_id);assert.equal(d.product.subtitle,'Kit para profissionais');assert.deepEqual(Array.from(d.product.features),['Benefício 1','Benefício 2']);assert.equal(d.presentation.seo.meta_title,'Kit QA');assert.equal(d.presentation.native_volume.minimum,5);assert.equal(d.private_gallery.length,1);assert.equal(d.product.active,false);
  const format=await require('sharp')(Buffer.from(d.private_gallery[0].base64,'base64')).metadata();assert.equal(format.format,'webp');
  assert.equal(await store.detail({userId:'owner',brandId:'b'},r.product_id),null);
  const imageId=d.private_gallery[0].id;
  await save(21,{product_id:r.product_id,revision:d.revision,draft:{...draft,presentation:{...draft.presentation,images:[{existing_id:imageId}]}}});
  const d2=await store.detail(scope,r.product_id);assert.equal(d2.private_gallery[0].base64,d.private_gallery[0].base64);
  await assert.rejects(save(22,{draft:{...draft,presentation:{...draft.presentation,images:[{existing_id:imageId}]}}}),e=>e.code==='media_unavailable');
  await assert.rejects(save(23,{draft:{...draft,presentation:{...draft.presentation,images:[{base64:Buffer.from('not an image').toString('base64')}]}}}),e=>e.code==='invalid_media');
  assert.equal(await store.receipt(scope,op(23)),null);
 });
 test('specialized offer drafts keep type/CTA, refuse type change, invalid price and volume',async()=>{
  const rich={type:'appointment',cta_type:'schedule',subtitle:'Consulta',features:[],seo:{meta_title:'',meta_description:''},images:[]};
  const d=await save(24,{draft:{...payload,presentation:rich}});const p=await store.detail(scope,d.product_id);assert.equal(p.product.type,'appointment');assert.equal(p.product.cta_type,'schedule');assert.equal(p.editable,true);assert.equal(p.product.active,false);
  await assert.rejects(save(25,{draft:{...payload,presentation:{...rich,cta_type:'buy'}}}),e=>e.code==='invalid_presentation');
  await assert.rejects(save(26,{product_id:d.product_id,revision:p.revision,draft:{...payload,presentation:{...rich,type:'physical_product',cta_type:'buy'}}}),e=>e.code==='specialized_product');
  await assert.rejects(save(27,{draft:{...payload,presentation:{...rich,type:'physical_product',cta_type:'buy',volume:{minimum:5,price_cents:12000}}}}),e=>e.code==='invalid_presentation');
 });
 test.after(()=>pg.close());
}
test('HTTP exact brand, permission and no-store',async()=>{
 const express=require('express');let writes=0;
 const auth=(req,res,next)=>{req.user={userId:'owner',role:req.headers.role};next();};
 const brand=(req,res,next)=>{req.brandId='a';next();};
 const perm=p=>(req,res,next)=>p==='products:write'&&req.headers.write!=='yes'?res.sendStatus(403):next();
 class Store{async list(){return {products:[]}}async save(){writes++;return {state:'saved'}}}
 const {default:router}=load('../src/routes/nativeCatalog.ts',{'../middleware/auth':{authMiddleware:auth},'../middleware/brandContext':{requireBrandContext:brand},'../middleware/permissions':{requirePermission:perm},'../services/instanceOwnership':{resolveInstanceAuthScope:req=>({ownerUserId:'owner',isAffiliate:req.user.role==='affiliate'})},'../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},'../services/nativeCatalog':{NativeCatalog:Store,CatalogError:basic.CatalogError,catalogFilters:basic.catalogFilters}});
 const app=express();app.use(express.json());app.use(router);const server=await new Promise(r=>{const x=app.listen(0,'127.0.0.1',()=>r(x));});try{const url='http://127.0.0.1:'+server.address().port;
 for(const h of [{},{'x-brand-id':'b'},{'x-brand-id':'a',role:'affiliate'}])assert.equal((await fetch(url,{headers:h})).status,403);
 const ok=await fetch(url,{headers:{'x-brand-id':'a'}});assert.equal(ok.status,200);assert.equal(ok.headers.get('cache-control'),'no-store');
 assert.equal((await fetch(url+'/drafts',{method:'POST',headers:{'x-brand-id':'a'}})).status,403);
 assert.equal((await fetch(url+'/drafts',{method:'POST',headers:{'x-brand-id':'a',write:'yes'}})).status,200);assert.equal(writes,1);
 }finally{server.close();}
});
