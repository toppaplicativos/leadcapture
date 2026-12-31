import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require('typescript');
function moduleAt(path,resolve){const exports={};const code=ts.transpileModule(readFileSync(new URL(path,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;vm.runInNewContext(code,{exports,URL,require:resolve});return exports;}
function load(db){const offer=moduleAt('../src/services/offerCatalog.ts',p=>p==='../config/database'?db:p==='../utils/logger'?{logger:{warn(){}}}:require(p));return moduleAt('../src/services/nativeStorefront.ts',p=>p==='../config/database'?db:p==='./offerCatalog'?offer:require(p));}
const {publicImage,validSlug}=load({});
test('public route identifiers and public image allowlist',()=>{
 for(const x of ['../../private','A','a?slug=b','%2f','a/b','-a','a-',''])assert.equal(validSlug(x),false);
 assert.equal(validSlug('aurora-studio'),true);
 assert.equal(publicImage('/uploads/product-images/qa.webp'),'/uploads/product-images/qa.webp');
 assert.equal(publicImage('https://images.example.invalid/catalog/a.jpg'),'https://images.example.invalid/catalog/a.jpg');
 for(const s of ['https://a.invalid/private/photo.jpg','https://a.invalid/file?token=secret','/uploads/private/x.png','/uploads/%2e%2e/x.png','http://x.invalid/x.jpg','https://user:pass@x.invalid/x.jpg','https://127.0.0.1/x.jpg','data:image/png;base64,123'])assert.equal(publicImage(s),null);
});
test('legacy public media aliases, explicit clearing and bounded safe projection',()=>{
 const {product,publicStore}=load({});
 const gallery=product({images_json:'["/uploads/base.webp",{"url":"/uploads/object.png"}]',metadata_json:{galleryImages:["/uploads/base.webp","/uploads/legacy.jpg","/uploads/private/draft.png"],media:{gallery:["/uploads/nested.png"]}}});
 assert.deepEqual(Array.from(gallery.images),["/uploads/base.webp","/uploads/object.png","/uploads/legacy.jpg","/uploads/nested.png"]);
 assert.deepEqual(Array.from(product({images_json:"/uploads/a.png,/uploads/b.png",metadata_json:{gallery_images:[],galleryImages:["/uploads/stale.png"]}}).images),["/uploads/a.png","/uploads/b.png"]);
 const legacy={brand_json:{cover_image_url:"/uploads/cover.jpg"},theme_json:{logo:"/uploads/logo.png",hero_image:"/uploads/hero.jpg"}};
 assert.equal(publicStore(legacy).logo,"/uploads/logo.png");assert.equal(publicStore(legacy).cover,"/uploads/cover.jpg");
 assert.equal(publicStore({...legacy,brand_json:{...legacy.brand_json,logo_url:null,cover_image:null},logo_url:"/uploads/stale.png"}).logo,null);
 assert.equal(publicStore({...legacy,brand_json:{...legacy.brand_json,cover_image:null}}).cover,null);
 assert.equal(publicStore({...legacy,brand_json:{...legacy.brand_json,logo_url:"/uploads/private/x.png"}}).logo,null);
 assert.equal(publicStore({...legacy,brand_json:{},theme_json:{hero_image:"/uploads/hero.jpg"}}).cover,"/uploads/hero.jpg");
});
if(process.env.RADAR_PGLITE_MODULE){
const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
const calls=[];
const query=async(sql,args=[])=>{calls.push(sql);let i=0;assert.match(sql,/^SELECT\b/i);return (await pg.query(sql.replace(/\?/g,()=>'$'+(++i)),args)).rows;};
const {NativeStorefront}=load({query}),svc=new NativeStorefront();
await pg.exec(`
CREATE TABLE brand_units(id text primary key,user_id text,name text,logo_url text,cover_image text,slogan text,primary_color text,status text);
CREATE TABLE storefront_stores(id text primary key,slug text,name text,brand_json jsonb,theme_json jsonb,owner_user_id text,brand_id text,status text);
CREATE TABLE storefront_slug_aliases(slug text primary key,store_id text);
CREATE TABLE storefront_products(id text primary key,store_id text,slug text,name text,description text,category text,price numeric,compare_at_price numeric,currency text,images_json jsonb,variants_json jsonb,metadata_json jsonb,is_active boolean,position int);
CREATE TABLE products(id text primary key,user_id text,brand_id text,type text,cta_type text,stock_quantity int,stock_status text,stock_threshold_low int,metadata_json jsonb,price numeric,promo_price numeric,active boolean);
CREATE TABLE categories(id text primary key,user_id text,brand_id text,name text);
CREATE TABLE collections(id text primary key,user_id text,brand_id text,slug text,name text,description text,type text,product_ids jsonb,filter_rules jsonb,image_url text,position int,is_active boolean);
CREATE TABLE product_variants(id text primary key,product_id text,is_active boolean);
CREATE TABLE inventory(id text primary key,user_id text,brand_id text,product_id text,stock_current int,stock_reserved int,stock_available int,stock_min int);
CREATE TABLE commerce_products(id text primary key,user_id text,brand_id text,estoque int);
CREATE TABLE commerce_orders(id text primary key,user_id text,brand_id text);
CREATE TABLE stock_reservations(id text primary key,user_id text,brand_id text,product_id text,order_id text,quantity int,status text);
INSERT INTO brand_units VALUES ('a','owner','Aurora','/uploads/logo.png',null,'Cuidados','#315443','active'),('b','owner','Outro',null,null,null,null,'active'),('c','other','Terceiro',null,null,null,null,'active'),('d','owner','Arquivada',null,null,null,null,'archived');
INSERT INTO storefront_stores VALUES ('sa','aurora','Aurora','{"description":"Cuidados","secret":"do not expose","address":"private"}','{}','owner','a','active'),('sb','outra','Outra','{}','{}','owner','b','active'),('sc','terceira','Terceira','{}','{}','other','c','active'),('sd','draft','Draft','{}','{}','owner','a','draft'),('se','archived','Archived','{}','{}','owner','d','active'),('sf','foreign-owner','Invalid','{}','{}','other','a','active');
INSERT INTO storefront_slug_aliases VALUES ('aurora-antiga','sa');
INSERT INTO categories VALUES ('care','owner','a','Cuidados'),('foreign-cat','owner','b','PRIVATE CATEGORY');
INSERT INTO products VALUES
('kit','owner','a','physical','buy',8,'in_stock',3,'{}',100,80,true),
('sold','owner','a','physical','buy',0,'out_of_stock',3,'{}',90,null,true),
('mismatch','owner','a','physical','buy',5,'in_stock',3,'{}',40,null,true),
('variant','owner','a','physical','buy',3,'in_stock',3,'{}',30,null,true),
('pending','owner','a','physical','buy',null,'unlimited',3,'{}',20,null,true),
('draft','owner','a','physical','buy',null,'unlimited',3,'{"is_draft":true}',1,null,false),
('foreign','owner','b','physical','buy',2,'in_stock',2,'{}',1,null,true),
('wrongowner','other','a','physical','buy',2,'in_stock',2,'{}',1,null,true),
('future','owner','a','physical','buy',3,'in_stock',3,'{"availability_mode":"coming_soon"}',70,null,true);
INSERT INTO collections VALUES ('c1','owner','a','essenciais','Essenciais','Coleção','manual','["kit","foreign","draft"]','{}',null,1,true),('c2','owner','a','ate-50','Até 50','Coleção','auto','[]','{"price_max":50}',null,2,true),('c3','owner','b','secreta','COLEÇÃO PRIVADA','','manual','["kit"]','{}',null,3,true);
INSERT INTO product_variants VALUES ('v','variant',true);
INSERT INTO inventory VALUES ('i1','owner','a','kit',10,2,8,3),('i2','owner','a','sold',0,0,0,3),('i3','owner','a','mismatch',6,0,6,3),('i4','owner','a','variant',3,0,3,3),('i5','owner','a','future',3,0,3,3);
INSERT INTO commerce_products VALUES ('kit','owner','a',8),('sold','owner','a',0);
INSERT INTO commerce_orders VALUES ('o','owner','a');
INSERT INTO stock_reservations VALUES ('r','owner','a','kit','o',2,'active');
INSERT INTO storefront_products VALUES
('lkit','sa','kit','Kit QA','Descrição','care',80,100,'BRL','["/uploads/product-images/kit.jpg","/uploads/private/draft.png"]','[]','{"source_product_id":"kit","source_brand_id":"a","secret":"private","stock_quantity":8,"stock_status":"in_stock"}',true,1),
('lsold','sa','sold','Esgotado','',null,90,null,'BRL','[]','[]','{"source_product_id":"sold"}',true,2),
('lmismatch','sa','mismatch','Divergente','','foreign-cat',40,null,'BRL','[]','[]','{"source_product_id":"mismatch"}',true,3),
('lvariant','sa','variant','Variante','',null,30,null,'BRL','[]','[]','{"source_product_id":"variant"}',true,4),
('lpending','sa','pending','Sem estoque verificável','',null,20,null,'BRL','[]','[]','{"source_product_id":"pending"}',true,5),
('lfuture','sa','future','Em breve','',null,70,null,'BRL','[]','[]','{"source_product_id":"future"}',true,6),
('ldraft','sa','draft','Draft privado','',null,1,null,'BRL','[]','[]','{"source_product_id":"draft"}',true,7),
('lforeign','sa','foreign','Produto externo privado','',null,1,null,'BRL','[]','[]','{"source_product_id":"foreign"}',true,8),
('lwrong','sa','wrong','Owner externo','',null,1,null,'BRL','[]','[]','{"source_product_id":"wrongowner"}',true,9),
('linactive','sa','inactive','Desativado','',null,1,null,'BRL','[]','[]','{}',false,10),
('lbad','sa','bad','Projeção órfã','',null,1,null,'BRL','[]','[]','{"source":"products_catalog"}',true,11),
('lmanual','sa','manual','Oferta direta','',null,20,null,'BRL','[]','[]','{}',true,12),
('lb','sb','b','Outra loja pública','',null,1,null,'BRL','[]','[]','{"source_product_id":"foreign"}',true,1);
`);
const get=async()=>await svc.catalog('aurora');
const by=(catalog,id)=>catalog.products.find(x=>x.id===id);
test('catalog active exact store/brand/owner, alias; no secret or draft leakage',async()=>{
 const data=await get();assert.equal(data.store.id,'sa');assert.equal(data.store.name,'Aurora');
 assert.equal((await svc.catalog('aurora-antiga')).store.id,'sa');
 assert.equal((await svc.catalog('outra')).products[0].id,'lb');
 for(const x of ['draft','archived','foreign-owner','absent','../x'])assert.equal(await svc.catalog(x),null);
 for(const x of ['ldraft','lforeign','lwrong','linactive','lbad','lb'])assert.equal(by(data,x),undefined);
 assert.equal(by(data,'lmismatch').category,'Produtos');
 const json=JSON.stringify(data);for(const x of ['owner_user_id','brand_id','stock_current','stock_reserved','source_product_id','private','PRIVATE CATEGORY','secret'])assert.ok(!json.includes(x),x);
 assert.equal(by(data,'lkit').images.length,1);assert.equal(data.collections_state,'available');assert.equal(data.collections.length,2);assert.deepEqual(Array.from(data.collections[0].product_ids),['lkit']);assert.ok(data.collections[1].product_ids.includes('lmismatch'));assert.ok(!data.collections[1].product_ids.includes('lkit'));
});
test('only reconciled simple exact price admits selection, no untracked promise',async()=>{
 const data=await get();assert.equal(by(data,'lkit').cart_eligible,true);assert.equal(by(data,'lkit').purchase_limit,8);assert.equal(by(data,'lkit').price_cents,8000);assert.equal(by(data,'lkit').compare_cents,10000);
 assert.equal(by(data,'lsold').availability,'unavailable');assert.equal(by(data,'lfuture').availability,'coming_soon');
 for(const x of ['lmismatch','lvariant','lpending','lmanual','lfuture','lsold'])assert.equal(by(data,x).cart_eligible,false);
});
test('fresh reads detect changed price, inventory/reservations, and no background sync',async()=>{
 await pg.exec("UPDATE products SET promo_price=75 WHERE id='kit'");assert.equal(by(await get(),'lkit').cart_eligible,false);
 await pg.exec("UPDATE products SET promo_price=80 WHERE id='kit'; UPDATE inventory SET stock_available=7 WHERE id='i1'");assert.equal(by(await get(),'lkit').cart_eligible,false);
 await pg.exec("UPDATE inventory SET stock_available=8 WHERE id='i1'; INSERT INTO stock_reservations VALUES ('foreignres','owner','b','kit','o',1,'active')");assert.equal(by(await get(),'lkit').cart_eligible,false);
 await pg.exec("DELETE FROM stock_reservations WHERE id='foreignres'; UPDATE storefront_products SET metadata_json=metadata_json||'{\"volume_pricing\":{\"enabled\":true}}' WHERE id='lkit'");assert.equal(by(await get(),'lkit').cart_eligible,false);
 await pg.exec("UPDATE storefront_products SET metadata_json=metadata_json-'volume_pricing' WHERE id='lkit'");
 assert.equal(by(await get(),'lkit').cart_eligible,true);assert.ok(calls.every(s=>/^SELECT/i.test(s)));
});
test('native SEO/PWA identity shares active scope and public fields, alias canonicalization and product visibility',async()=>{
 const page=await svc.identity('aurora-antiga','kit');
 assert.equal(page.store.slug,'aurora');assert.equal(page.store.id,'sa');assert.equal(page.product.id,'lkit');
 assert.ok(!JSON.stringify(page).includes('do not expose'));assert.ok(!JSON.stringify(page).includes('private'));
 assert.equal((await svc.identity('aurora')).product,null);
 for(const product of ['draft','foreign','wrong','inactive','bad','b','absent'])assert.equal(await svc.identity('aurora',product),null);
 for(const slug of ['draft','archived','foreign-owner','absent'])assert.equal(await svc.identity(slug),null);
 await pg.exec(`ALTER TABLE storefront_stores ADD COLUMN settings_json jsonb;
  UPDATE storefront_stores SET settings_json='{"marketing":{"pwa_install":{"enabled":false,"title":"Seu app","subtitle":"Sua loja"}}}' WHERE id='sa'`);
 const disabled=await svc.identity('aurora');
 assert.equal(disabled.store.pwa_enabled,false);assert.equal(disabled.store.pwa_title,'Seu app');
 assert.equal((await get()).store.pwa_enabled,false);
});
test('duplicate or conflicting source mapping and deactivated source fail closed',async()=>{
 await pg.exec("INSERT INTO storefront_products SELECT 'dup',store_id,'kit-duplicate',name,description,category,price,compare_at_price,currency,images_json,variants_json,metadata_json,is_active,position+1 FROM storefront_products WHERE id='lkit'");
 assert.equal(by(await get(),'lkit'),undefined);assert.equal(by(await get(),'dup'),undefined);
 await pg.exec("DELETE FROM storefront_products WHERE id='dup'; UPDATE products SET active=false WHERE id='kit'");
 assert.equal(by(await get(),'lkit'),undefined);
 await pg.exec("UPDATE products SET active=true WHERE id='kit'; UPDATE storefront_stores SET status='archived' WHERE id='sa'");
 assert.equal(await get(),null);
});
test.after(()=>pg.close());
}
