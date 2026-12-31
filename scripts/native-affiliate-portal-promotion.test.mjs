import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require('typescript');
const QRCode=require(process.env.LC_QRCODE_MODULE||'qrcode');
function load(file,modules={}){const exports={};const {outputText,diagnostics}=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});assert.equal(diagnostics.length,0);vm.runInNewContext(outputText,{exports,Date,URL,URLSearchParams,process,require:p=>Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE||'@electric-sql/pglite');const pg=new PGlite();await pg.waitReady;
const run=async(sql,args=[])=>{let n=0;return(await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args)).rows;};
const s={ownerUserId:'own',brandId:'brand',affiliateUserId:'usr',credentialId:'cred'};
const listing=load('../src/services/nativeStorefront.ts',{'../config/database':{query:run},'./offerCatalog':{offerCatalogService:{}}});
const {createAffiliatePortalPromotionRouter}=load('../src/routes/nativeAffiliatePortalPromotion.ts',{'../config/database':{query:run},'../services/nativeStorefront':listing,qrcode:QRCode});
await pg.exec(`
CREATE TABLE affiliates(id text,owner_user_id text,brand_id text,affiliate_user_id text,credential_id text,status text,code text,coupon_code text,region text);
CREATE TABLE affiliate_programs(id text,owner_user_id text,brand_id text,status text,name text);
CREATE TABLE affiliate_program_enrollments(program_id text,owner_user_id text,brand_id text,affiliate_user_id text,affiliate_id text,status text,resources_unlocked_at timestamp,suspended_at timestamp,enrollment_code text,coupon_code text);
CREATE TABLE brand_units(id text,user_id text,status text);
CREATE TABLE storefront_stores(id text,owner_user_id text,brand_id text,status text,slug text,name text);
CREATE TABLE storefront_domains(store_id text,is_primary bool,verification_status text,domain text);
CREATE TABLE affiliate_materials(id text,owner_user_id text,brand_id text,is_active bool,is_published bool,program_id text,region text,title text,type text,media_url text,copy_text text,category text,channel text,product_id text,sort_order int,created_at timestamp default now());
CREATE TABLE affiliate_clicks(owner_user_id text,brand_id text,affiliate_id text,created_at timestamp default now(),program_id text,link_type text,ip_hash text);
CREATE TABLE affiliate_sales(owner_user_id text,brand_id text,affiliate_id text,created_at timestamp default now(),program_id text,customer_name text);
INSERT INTO affiliates VALUES('a','own','brand','usr','cred','active','QA','CUPOM','CE'),('b','own','brand','usr2','cred2','active','B','B','CE');
INSERT INTO affiliate_programs VALUES('p1','own','brand','active','Liberado'),('p2','own','brand','active','Outro');
INSERT INTO affiliate_program_enrollments VALUES('p1','own','brand','usr','a','active',now(),NULL,'P1','C1'),('p2','own','brand','usr2','b','active',now(),NULL,'P2','C2');
INSERT INTO brand_units VALUES('brand','own','active');
INSERT INTO storefront_stores VALUES('store','own','brand','active','aurora','Aurora'),('foreign','other','brand','active','foreign','SECRET');
INSERT INTO storefront_domains VALUES('store',true,'verified','loja.example'),('foreign',true,'verified','foreign.example');
INSERT INTO affiliate_materials(id,owner_user_id,brand_id,is_active,is_published,program_id,region,title,type,media_url,copy_text,category,channel,sort_order) VALUES
 ('m1','own','brand',true,true,NULL,NULL,'General','image','https://loja.example/public.png','Cotação oficial','promo','geral',1),
 ('m2','own','brand',true,true,'p1','CE','Programa','image','https://loja.example/private.png','Publicado','promo','instagram',2),
 ('m3','own','brand',true,false,NULL,NULL,'SECRET DRAFT','image','https://loja.example/draft.png',null,'promo','geral',3),
 ('m4','own','brand',true,true,'p2',NULL,'SECRET OTHER PROGRAM','image',null,null,'promo','geral',4),
 ('m5','own','brand',true,true,NULL,'SP','SECRET REGION','image',null,null,'promo','geral',5),
 ('m6','other','brand',true,true,NULL,NULL,'SECRET OTHER OWNER','image',null,null,'promo','geral',6);
INSERT INTO affiliate_clicks(owner_user_id,brand_id,affiliate_id,program_id,link_type,ip_hash) VALUES('own','brand','a','p1','catalog','SECRET_IP'),('own','brand','a',NULL,'product','SECRET_IP'),('own','brand','b','p2','product','SECRET_IP'),('other','brand','a',NULL,'catalog','SECRET_IP');
INSERT INTO affiliate_sales(owner_user_id,brand_id,affiliate_id,program_id,customer_name) VALUES('own','brand','a','p1','SECRET_CUSTOMER'),('own','brand','b','p2','SECRET_CUSTOMER');
`);
const express=require('express');const app=express();app.use('/promotion',createAffiliatePortalPromotionRouter(async(req,res)=>req.headers.authorization==='Bearer qa'?s:null,run,'https://platform.example'));
const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));const base='http://127.0.0.1:'+server.address().port+'/promotion';
const get=(path,auth=true)=>fetch(base+path,{headers:auth?{authorization:'Bearer qa'}:{}});
test('verified context and program scope; never trusts request host',async()=>{assert.equal((await get('/context',false)).status,403);let r=await get('/context');assert.equal(r.status,200);let x=await r.json();assert.equal(x.links.catalog_url,'https://loja.example/?ref=QA&cupom=CUPOM');assert.equal(x.links.short_url,'https://platform.example/afiliado/QA');assert.equal(x.short_link_shareable,false);assert.equal((await get('/qr?kind=short')).status,404);assert.deepEqual(x.programs,[{id:'p1',name:'Liberado'}]);assert.equal((await get('/context?program_id=p2')).status,403);x=await(await get('/context?program_id=p1')).json();assert.equal(x.code,'P1');assert.equal(x.links.short_url,null);assert.equal(x.links_status,'preview_only');assert.equal((await get('/qr?kind=catalog&program_id=p1')).status,404);});
test('published-only regional materials, exact enrollment and no raw/private assets',async()=>{let x=await(await get('/materials')).json();assert.deepEqual(x.materials.map(m=>m.id),['m1']);x=await(await get('/materials?program_id=p1')).json();assert.deepEqual(x.materials.map(m=>m.id),['m1','m2']);assert.equal(x.materials[1].image_url,null);assert.ok(!JSON.stringify(x).includes('SECRET'));assert.equal((await get('/materials?program_id=p2')).status,403);});
test('attribution counts exclude other owner/affiliate; no customer/IP; unknown rate and outage not zero',async()=>{let x=await(await get('/analytics?days=7')).json();assert.equal(x.clicks_period,2);assert.equal(x.attributed_sales,1);assert.equal(x.conversion_rate,.5);assert.ok(!JSON.stringify(x).includes('SECRET'));x=await(await get('/analytics?days=7&program_id=p1')).json();assert.equal(x.clicks_period,1);assert.equal(x.attributed_sales,1);assert.equal((await get('/analytics?days=8')).status,400);await pg.exec('ALTER TABLE affiliate_clicks RENAME TO unavailable_clicks');assert.equal((await get('/analytics')).status,503);await pg.exec('ALTER TABLE unavailable_clicks RENAME TO affiliate_clicks');});
test('QR is a generated matrix for the exact verified link; untrusted program rejected; no mutation route',async()=>{const x=await(await get('/qr?kind=catalog')).json();assert.equal(x.url,'https://loja.example/?ref=QA&cupom=CUPOM');const m=QRCode.create(x.url,{errorCorrectionLevel:'M'}).modules;assert.deepEqual(x.matrix,Array.from({length:m.size},(_,y)=>Array.from({length:m.size},(_,z)=>m.get(y,z)?1:0).join('')));assert.equal((await get('/qr?kind=catalog&program_id=p2')).status,403);assert.equal((await get('/qr?kind=unknown')).status,404);assert.equal((await fetch(base+'/materials',{method:'POST',headers:{authorization:'Bearer qa'}})).status,404);});
test.after(async()=>{await new Promise(r=>server.close(r));await pg.close();});
