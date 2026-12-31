import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,URL,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0]};
 const offer=load('../src/services/offerCatalog.ts',{'../config/database':db,'../utils/logger':{logger:{warn(){}}}});
 const storefront=load('../src/services/nativeStorefront.ts',{'../config/database':db,'./offerCatalog':offer});
 const presentation=load('../src/services/nativeCatalogPresentation.ts',{'./productVolumePricing':load('../src/services/productVolumePricing.ts')});
 const native=load('../src/services/nativeStoreSettings.ts',{'../config/database':db,'./nativeStorefront':storefront,'./nativeCatalogPresentation':presentation}),svc=new native.NativeStoreSettings();
 await pg.exec(`
 CREATE TABLE brand_units(id text primary key,user_id text,name text,slogan text,logo_url text,cover_image text,primary_color text,secondary_color text,whatsapp_phone text,status text,updated_at timestamp DEFAULT NOW());
 CREATE TABLE storefront_stores(id text primary key,slug text,name text,status text,brand_id text,owner_user_id text,brand_json jsonb,theme_json jsonb,settings_json jsonb,updated_at timestamp DEFAULT NOW());
 CREATE TABLE payment_settings(id text PRIMARY KEY,account_id text UNIQUE,default_currency text,auto_approve_orders boolean,allow_pix boolean,allow_card boolean,allow_boleto boolean,allow_wallet boolean,updated_at timestamp DEFAULT NOW(),created_at timestamp DEFAULT NOW());
 CREATE TABLE payment_methods_config(account_id text,method_type text,enabled boolean,max_installments integer,min_installment_value numeric,interest_type text,interest_percentage numeric,fee_fixed numeric,fee_percentage numeric,updated_at timestamp DEFAULT NOW());
 CREATE TABLE payment_gateways(account_id text,gateway_name text,environment text,active boolean,gateway_priority integer,secret_key_encrypted text,webhook_secret text);
 CREATE TABLE payment_pix_settings(account_id text,provider text,enabled boolean,is_production boolean,pix_key_encrypted text);
 INSERT INTO brand_units(id,user_id,name,slogan,logo_url,cover_image,primary_color,secondary_color,whatsapp_phone,status) VALUES
 ('a','o','Aurora','Slogan','https://assets.example/old.png',null,'#315443','#BDE3CF','85900000000','active'),
 ('b','o','Outra','Outro',null,null,null,null,null,'active'),('c','intruder','Privado',null,null,null,null,null,null,'active');
 INSERT INTO storefront_stores(id,slug,name,status,brand_id,owner_user_id,brand_json,theme_json,settings_json) VALUES
 ('sa','aurora','Aurora','active','a','o','{"id":"a","slogan":"Slogan","description":"Loja","private":"not-returned"}','{"other":true}','{"checkout":{"collect_email":true,"other":12},"marketing":{"announcement_bar":{"enabled":true,"text":"Antigo","link_url":"https://example.invalid/keep"},"whatsapp":{"secret":"untouched"}},"logistics":{"tiers":[1,2]},"design":{"other":"kept"}}'),
 ('sa2','aurora-two','Aurora 2','draft','a','o','{}','{}','{}'),
 ('sb','outra','Outra','active','b','o','{}','{}','{}'),
 ('sc','privado','Privado','active','a','intruder','{}','{}','{}');
 INSERT INTO payment_settings(id,account_id,default_currency,auto_approve_orders,allow_pix,allow_card,allow_boleto,allow_wallet) VALUES ('pa','o::a','BRL',true,true,true,false,false),('pb','o::b','BRL',false,false,true,true,true),('legacy','o','USD',false,false,false,false,false);
 INSERT INTO payment_methods_config(account_id,method_type,enabled,max_installments,min_installment_value,interest_type,interest_percentage,fee_fixed,fee_percentage) VALUES ('o::a','card',true,6,10,'customer',2,1,3),('o::b','card',false,1,5,'none',0,0,0);
 INSERT INTO payment_gateways VALUES ('o::a','stripe','sandbox',true,1,'SUPER_SECRET','WEBHOOK_SECRET'),('o::b','other','production',true,1,'OTHER_SECRET','OTHER_WEBHOOK');
 INSERT INTO payment_pix_settings VALUES ('o::a','manual',true,false,'PIX_SECRET');
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-store-settings.sql',import.meta.url),'utf8'));
 const scope={userId:'o',brandId:'a'},other={userId:'o',brandId:'b'};
 const detail=()=>svc.detail(scope,'sa');
 const save=(section,r,patch,operation='a'.repeat(32))=>svc.saveStore(scope,'sa',section,{operation_id:operation,revision:r[section+'_revision'],patch,confirm:true});
 test('exact brand store scope and safe projection, read-only by default',async()=>{
  delete process.env.NATIVE_STORE_SETTINGS_ENABLED;
  const list=await svc.list(scope);assert.deepEqual(Array.from(list.stores,x=>x.id),['sa','sa2']);assert.equal(list.mutation_enabled,false);
  const d=await detail();assert.equal(d.identity.brand_name,'Aurora');assert.ok(!JSON.stringify(d).includes('not-returned'));assert.ok(!JSON.stringify(d).includes('untouched'));
  await assert.rejects(svc.detail(other,'sa'),e=>e.code==='store_not_found');await assert.rejects(svc.detail({userId:'intruder',brandId:'a'},'sc'),e=>e.code==='store_not_found');
  await assert.rejects(save('identity',d,{slogan:'No'}),e=>e.code==='pilot_disabled');
 });
 test('brand identity and selected store mirrors atomic, no unrelated changes',async()=>{
  process.env.NATIVE_STORE_SETTINGS_ENABLED='true';await pg.exec("INSERT INTO native_store_settings_pilot_brands VALUES ('o','a',true)");
  const d=await detail();
  const r=await save('identity',d,{brand_name:'Aurora Nova',store_name:'Aurora Studio',slogan:'Nova frase',primary_color:'#125544',description:'Descrição nova',logo_url:'https://assets.example/new.png'});
  assert.equal(r.identity.brand_name,'Aurora Nova');assert.equal(r.identity.store_name,'Aurora Studio');assert.equal(r.identity.primary_color,'#125544');
  const a=(await pg.query("SELECT name,slogan,logo_url FROM brand_units WHERE id='a'")).rows[0];assert.equal(a.name,'Aurora Nova');assert.equal(a.slogan,'Nova frase');
  const raw=(await pg.query("SELECT brand_json,theme_json,settings_json FROM storefront_stores WHERE id='sa'")).rows[0];assert.equal(raw.brand_json.private,'not-returned');assert.equal(raw.theme_json.other,true);assert.equal(raw.settings_json.marketing.whatsapp.secret,'untouched');
  assert.equal((await pg.query("SELECT name FROM storefront_stores WHERE id='sa2'")).rows[0].name,'Aurora 2');
  assert.equal((await save('identity',d,{brand_name:'Aurora Nova',store_name:'Aurora Studio',slogan:'Nova frase',primary_color:'#125544',description:'Descrição nova',logo_url:'https://assets.example/new.png'})).replayed,true);
  await assert.rejects(save('identity',d,{brand_name:'changed'}),e=>e.code==='operation_conflict');
  await assert.rejects(save('identity',d,{store_name:'stale'},'1'.repeat(32)),e=>e.code==='revision_conflict');
  await assert.rejects(save('identity',r,{logo_url:'https://x.invalid/private/token.png'},'2'.repeat(32)),e=>e.code==='invalid_image');
 });
 test('vitrine settings merge only editable, preserve logistics, other brand and private data',async()=>{
  const d=await detail(),r=await save('preferences',d,{open:false,collect_email:false,announcement_enabled:true,announcement_text:'Semana da loja',pwa_title:'Aurora App',category_shape:'square'},'b'.repeat(32));
  assert.equal(r.preferences.open,false);assert.equal(r.preferences.announcement_text,'Semana da loja');
  const raw=(await pg.query("SELECT brand_json,settings_json FROM storefront_stores WHERE id='sa'")).rows[0];assert.equal(raw.brand_json.status,'fechado');assert.equal(raw.settings_json.checkout.other,12);assert.equal(raw.settings_json.marketing.announcement_bar.link_url,'https://example.invalid/keep');assert.deepEqual(raw.settings_json.logistics.tiers,[1,2]);assert.equal(raw.settings_json.design.other,'kept');
  await assert.rejects(save('preferences',r,{status:'active'},'3'.repeat(32)),e=>e.code==='invalid_input');
 });
 test('payment preferences scoped, no credentials / auto approval / rates changed',async()=>{
  const d=await svc.payments(scope);assert.equal(d.methods.find(m=>m.type==='card').max_installments,6);assert.equal(d.gateways[0].name,'stripe');
  const serialized=JSON.stringify(d);for(const secret of ['SUPER_SECRET','WEBHOOK_SECRET','PIX_SECRET','OTHER_SECRET'])assert.ok(!serialized.includes(secret));
  const r=await svc.savePayments(scope,{operation_id:'c'.repeat(32),revision:d.revision,patch:{allow_pix:false,allow_boleto:true},confirm:true});assert.equal(r.methods.find(m=>m.type==='pix').allowed,false);assert.equal(r.methods.find(m=>m.type==='boleto').allowed,true);
  assert.equal((await pg.query("SELECT allow_pix FROM payment_settings WHERE account_id='o::b'")).rows[0].allow_pix,false);
  assert.equal((await pg.query("SELECT auto_approve_orders FROM payment_settings WHERE account_id='o::a'")).rows[0].auto_approve_orders,true);
  assert.equal((await pg.query("SELECT max_installments FROM payment_methods_config WHERE account_id='o::a'")).rows[0].max_installments,6);
  assert.equal((await svc.savePayments(scope,{operation_id:'c'.repeat(32),revision:d.revision,patch:{allow_pix:false,allow_boleto:true},confirm:true})).replayed,true);
  await assert.rejects(svc.savePayments(scope,{operation_id:'e'.repeat(32),revision:r.revision,patch:{auto_approve_orders:true},confirm:true}),e=>e.code==='invalid_input');
  await assert.rejects(svc.savePayments(other,{operation_id:'f'.repeat(32),revision:r.revision,patch:{allow_pix:true},confirm:true}),e=>e.code==='pilot_disabled');
 });
 test('atomic rollback protects brand when store update fails',async()=>{
  const d=await detail();await pg.exec("ALTER TABLE storefront_stores ADD CONSTRAINT no_bad CHECK(name <> 'Bad')");
  await assert.rejects(save('identity',d,{brand_name:'Must roll back',store_name:'Bad'},'d'.repeat(32)));
  assert.equal((await detail()).identity.brand_name,'Aurora Nova');
 });
 test('image uploads normalized, owner scope and active public reference only',async()=>{
   const sharp=require('sharp');const png=await sharp({create:{width:30,height:20,channels:3,background:'#315443'}}).png().toBuffer();
   const d=await detail(),r=await save('identity',d,{logo_upload:png.toString('base64')},'4'.repeat(32));
   const id=r.identity.logo_url.split('/').at(-1);
   assert.ok(r.identity.logo_url.startsWith('/api/storefront-native/public/brand-assets/'));
   const image=await svc.asset(scope,id);assert.equal(image.mime,'image/webp');assert.equal((await sharp(Buffer.from(image.bytes)).metadata()).format,'webp');
   assert.equal((await svc.publicAsset(id)).mime,'image/webp');
   await assert.rejects(svc.asset(other,id),e=>e.code==='asset_not_found');
   await assert.rejects(save('identity',r,{cover_upload:Buffer.from('invalid image').toString('base64')},'5'.repeat(32)),e=>e.code==='invalid_image');
   await pg.exec("UPDATE storefront_stores SET status='draft' WHERE id='sa'");
   await assert.rejects(svc.publicAsset(id),e=>e.code==='asset_not_found');
   await pg.exec("UPDATE storefront_stores SET status='active' WHERE id='sa'");
 });
 test('HTTP permission and exact scope, rejects affiliates, no-store',async()=>{
  const express=require('express');
  const router=load('../src/routes/nativeStoreSettings.ts',{'../middleware/brandContext':{requireBrandContext:(q,r,n)=>{q.brandId=q.headers['x-test-brand']||q.headers['x-brand-id'];n();}},'../middleware/auth':{authMiddleware:(q,r,n)=>{if(!q.headers.authorization)return r.sendStatus(401);q.userId='o';n();}},'../middleware/permissions':{requirePermission:p=>(q,r,n)=>q.headers['x-deny']===p?r.sendStatus(403):n()},'../services/instanceOwnership':{resolveInstanceAuthScope:q=>({ownerUserId:'o',isAffiliate:q.headers['x-affiliate']==='1'})},'../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},'../services/nativeStoreSettings':native,'../services/storefrontCache':{invalidateCatalogCacheByBrand:async()=>{},invalidateCatalogCacheBySlug:()=>{}}});
  const app=express();app.use(express.json());app.use('/settings',router.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  try{
   const base='http://127.0.0.1:'+server.address().port+'/settings';
   const get=(path,extra={})=>fetch(base+path,{headers:{authorization:'Bearer qa','x-brand-id':'a',...extra}});
   assert.equal((await fetch(base+'/stores')).status,401);
   assert.equal((await get('/stores',{'x-test-brand':'b'})).status,403);
   assert.equal((await get('/stores',{'x-affiliate':'1'})).status,403);
   assert.equal((await get('/payments',{'x-deny':'payments:read'})).status,403);
   const ok=await get('/stores');assert.equal(ok.status,200);assert.equal(ok.headers.get('cache-control'),'no-store');
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_STORE_SETTINGS_ENABLED;return pg.close();});
}
