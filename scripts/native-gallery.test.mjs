import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync,mkdtempSync,mkdirSync,writeFileSync,symlinkSync,rmSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import path from 'node:path';import {fileURLToPath} from 'node:url';
const require=createRequire(import.meta.url),ts=require('typescript'),sharp=require('sharp');
function load(file,modules={}){const exports={};const url=new URL(file,import.meta.url);const r=ts.transpileModule(readFileSync(url,'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,__dirname:path.dirname(fileURLToPath(url)),require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const errors=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativeGallery.ts',{'../config/database':db,'./nativeOrderOperations':errors});
 const root=mkdtempSync('/tmp/lc-gallery-fixture-');mkdirSync(path.join(root,'images'));
 const filename=crypto.randomUUID()+'.png',linked='/uploads/images/'+filename,bytes=await sharp({create:{width:800,height:500,channels:4,background:{r:40,g:120,b:70,alpha:.5}}}).png().toBuffer();
 writeFileSync(path.join(root,'images',filename),bytes);
 const linkname=crypto.randomUUID()+'.png';symlinkSync(path.join(root,'images',filename),path.join(root,'images',linkname));
 const svc=new mod.NativeGallery(db.getPool,root),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'},other={userId:'other',brandId:'c'};
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active');
 CREATE TABLE gallery_folders(brand_id text,slug text,label text,sort_order int,PRIMARY KEY(brand_id,slug));
 INSERT INTO gallery_folders VALUES('a','pub-campanha','Editorial QA',1),('b','pub-foreign','SECRET_FOLDER',1);
 CREATE TABLE media_files(id text primary key,user_id text,brand_id text,original_name text,stored_name text,category text,file_path text,url text,file_size int,folder_slug text,tags jsonb,created_at timestamptz default now(),is_active boolean);
 CREATE TABLE creative_assets(id text primary key,user_id text,status text,asset_type text,file_url text,metadata jsonb,created_at timestamptz default now());
 CREATE TABLE products(id text primary key,user_id text,brand_id text,name text,image_url text,created_at timestamptz default now());
 `);
 const insertMedia=(id,u,b,name,stored,link,folder='uploads')=>pg.query("INSERT INTO media_files(id,user_id,brand_id,original_name,stored_name,category,file_path,url,file_size,folder_slug,tags,is_active) VALUES($1,$2,$3,$4,$5,'image',$6,$6,$7,$8,'[\"ensaio\"]',true)",[id,u,b,name,stored,link,bytes.length,folder]);
 await insertMedia('ma','owner','a','Imagem QA',filename,linked);
 await insertMedia('mb','owner','b','SECRET_BRAND',crypto.randomUUID()+'.png','https://example.invalid/private');
 await insertMedia('mc','other','a','SECRET_OWNER',crypto.randomUUID()+'.png','https://example.invalid/private');
 await insertMedia('mu','owner',null,'SECRET_UNASSIGNED',crypto.randomUUID()+'.png','https://example.invalid/private');
 await insertMedia('ms','owner','a','Link inseguro',linkname,'/uploads/images/'+linkname,'unknown');
 await pg.query("INSERT INTO creative_assets(id,user_id,status,asset_type,file_url,metadata) VALUES ('ca','owner','completed','image',$1,'{\"brandId\":\"a\",\"name\":\"Criativo QA\"}'), ('cb','owner','completed','image',$1,'{\"brandId\":\"a\",\"brand_id\":\"b\",\"name\":\"SECRET_CONFLICT\"}'), ('cu','owner','completed','image',$1,'{\"name\":\"SECRET_UNASSIGNED\"}'),('cc','owner','completed','image','https://example.invalid/image.png','{\"studio\":{\"brandId\":\"a\"},\"name\":\"Criativo externo\"}')",[linked]);
 await pg.query("INSERT INTO products(id,user_id,brand_id,name,image_url) VALUES('pa','owner','a','Produto QA',$1),('pb','owner','b','SECRET_PRODUCT',$1),('po','other','a','SECRET_OTHER',$1)",[linked]);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-gallery-private.sql',import.meta.url),'utf8'));
 test('strict tenant/brand projections, explicit missing sources, no external URLs or unsafe inheritance',async()=>{
  const r=await svc.listing(a,{});assert.equal(r.matched,5);assert.equal(r.mutation_enabled,false);assert.equal(r.private_only_upload,true);
  assert.ok(!JSON.stringify(r).includes('SECRET'));assert.ok(!JSON.stringify(r).includes(linked));assert.ok(!JSON.stringify(r).includes('https://'));assert.ok(r.folders.some(f=>f.slug==='sem-pasta'&&!f.private_destination));assert.equal(r.items.find(x=>x.id==='catalog:pa').preview,true);assert.equal(r.items.find(x=>x.id==='creative:ca').preview,true);assert.equal(r.items.find(x=>x.id==='creative:cc').preview,false);
  assert.equal((await svc.listing(a,{tag:'ensaio'})).matched,2);assert.equal((await svc.listing(a,{source:'creative'})).matched,2);assert.equal((await svc.listing(a,{folder:'produtos'})).matched,1);
  await assert.rejects(svc.listing({userId:'other',brandId:'a'},{}),e=>e.code==='brand_scope_required');await assert.rejects(svc.listing(a,{userId:'other'}),e=>e.code==='invalid_input');
  const picture=await svc.preview(a,'media:ma');assert.equal((await sharp(picture).metadata()).format,'webp');assert.ok((await sharp(picture).metadata()).width<=320);
  assert.equal((await sharp(await svc.preview(a,'creative:ca',true)).metadata()).width,800);
  assert.equal((await sharp(await svc.preview(a,'catalog:pa')).metadata()).format,'webp');
  for(const x of ['media:mb','media:mc','media:mu','media:ms','creative:cb','creative:cu','creative:cc','catalog:pb','catalog:po','media:../x'])await assert.rejects(svc.preview(a,x),e=>e.code==='preview_unavailable');
  await insertMedia('duplicate','other','c','SECRET_DUPLICATE',filename,linked);
  await assert.rejects(svc.preview(a,'media:ma'),e=>e.code==='preview_unavailable');await pg.exec("DELETE FROM media_files WHERE id='duplicate'");
 });
 let assetId,revision;
 test('private upload opt-in, actual image decode and normalization, quota and idempotency',async()=>{
  const body={operation_id:'1'.repeat(32),confirm:true,name:'Arte QA',folder:'pub-campanha',tags:['editorial'],base64:bytes.toString('base64')};
  await assert.rejects(svc.upload(a,body),e=>e.code==='pilot_disabled');
  process.env.NATIVE_GALLERY_ENABLED='true';await pg.exec("INSERT INTO native_gallery_pilot_brands VALUES('owner','a',true)");
  await assert.rejects(svc.upload(b,body),e=>e.code==='pilot_disabled');await assert.rejects(svc.upload(a,{...body,folder:'pub-foreign'}),e=>e.code==='folder_unavailable');
  await assert.rejects(svc.upload(a,{...body,base64:Buffer.from('<svg>bad image</svg>').toString('base64')}),e=>e.code==='invalid_image');
  const written=await svc.upload(a,body);assert.equal(written.outcome,'committed');assert.equal(written.revision,1);assetId=written.item_id;revision=written.revision;
  assert.deepEqual(JSON.parse(JSON.stringify(await svc.upload(a,body))),JSON.parse(JSON.stringify(written)));
  await assert.rejects(svc.upload(a,{...body,name:'Changed'}),e=>e.code==='operation_conflict');assert.equal((await svc.receipt(b,{operation_id:body.operation_id,retire:false})).outcome,'unconfirmed');
  const r=await svc.listing(a,{source:'private'});assert.equal(r.matched,1);assert.equal(r.items[0].id,assetId);assert.equal(r.items[0].width,800);assert.equal(r.items[0].height,500);assert.equal(r.items[0].editable,true);
  const image=await svc.preview(a,assetId,true),data=await sharp(image).metadata();assert.equal(data.format,'webp');assert.equal(data.hasAlpha,true);assert.equal(data.exif,undefined);assert.equal(data.width,800);await assert.rejects(svc.preview(b,assetId),e=>e.code==='preview_unavailable');assert.equal((await svc.listing(b,{source:'private'})).matched,0);
  assert.equal((await pg.query("SELECT count(*)::int AS n FROM native_gallery_private_assets")).rows[0].n,1);
  await pg.query("INSERT INTO native_gallery_private_assets(user_id,brand_id,id,name,folder,tags,width,height,bytes,thumb) SELECT 'owner','a','quota-'||n,'Quota fixture','uploads','[]',1,1,$1,$1 FROM generate_series(1,99) n",[Buffer.from([1])]);
  await assert.rejects(svc.upload(a,{...body,operation_id:'9'.repeat(32)}),e=>e.code==='gallery_quota');
  await pg.exec("DELETE FROM native_gallery_private_assets WHERE id LIKE 'quota-%'");

 });
 test('organized metadata, archive/restore, stale edits, lost ACK and atomic retire',async()=>{
  const body={operation_id:'2'.repeat(32),confirm:true,id:assetId,revision,name:'Arte revisada',folder:'campanhas',tags:['revisado'],archived:true};
  const edit=await svc.edit(a,body);assert.equal(edit.revision,2);assert.equal((await svc.receipt(a,{operation_id:body.operation_id,retire:false})).revision,2);
  assert.equal((await svc.listing(a,{source:'private'})).matched,0);assert.equal((await svc.listing(a,{source:'private',archived:true})).items[0].name,'Arte revisada');
  await assert.rejects(svc.edit(a,{...body,operation_id:'3'.repeat(32),archived:false}),e=>e.code==='revision_conflict');
  const restore={...body,operation_id:'4'.repeat(32),revision:2,archived:false};
  assert.equal((await svc.receipt(a,{operation_id:restore.operation_id,retire:true})).outcome,'retired');assert.equal((await svc.edit(a,restore)).outcome,'retired');
  const saved=await svc.edit(a,{...restore,operation_id:'5'.repeat(32)});assert.equal(saved.revision,3);assert.equal((await svc.listing(a,{source:'private'})).matched,1);
  await assert.rejects(svc.edit(a,{...restore,id:'media:ma'}),e=>e.code==='invalid_edit');assert.equal((await pg.query("SELECT original_name FROM media_files WHERE id='ma'")).rows[0].original_name,'Imagem QA');
 });
 test('read-only partial state and HTTP plan gates, no-store, bytes and no public routes',async()=>{
  await pg.exec('ALTER TABLE creative_assets RENAME TO creative_assets_missing');const r=await svc.listing(a,{});assert.equal(r.source_states.creative,'unavailable');assert.equal(r.source_states.media,'available');await pg.exec('ALTER TABLE creative_assets_missing RENAME TO creative_assets');
  const express=require('express');const routes=load('../src/routes/nativeGallery.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},'../services/planEntitlements':{getEntitlements:async(_u,b)=>({brand:{active:true},maintenance_mode:false,modules:{ai_creatives:true},features:{creative_ai:b!=='b'}})},'../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeGallery':{NativeGallery:class{constructor(){return svc;}}},'../services/nativeOrderOperations':errors});
  const app=express();app.use(express.json({limit:'8mb'}));app.use('/api/gallery-native',routes.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));const origin='http://127.0.0.1:'+server.address().port+'/api/gallery-native';
  const post=(p,h,body)=>fetch(origin+p,{method:'POST',headers:{'Content-Type':'application/json',...h},body:JSON.stringify(body)}),auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{assert.equal((await post('/list',{},{})).status,401);assert.equal((await post('/list',{Authorization:'Bearer fixture'},{})).status,403);assert.equal((await post('/list',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);assert.equal((await post('/list',{...auth,'x-brand-id':'b'},{})).status,403);
   const l=await post('/list',auth,{});assert.equal(l.status,200);assert.equal(l.headers.get('cache-control'),'no-store');const p=await fetch(origin+'/preview/'+encodeURIComponent(assetId),{headers:auth});assert.equal(p.status,200);assert.equal(p.headers.get('content-type'),'image/webp');assert.equal(p.headers.get('x-content-type-options'),'nosniff');assert.equal((await fetch(origin+'/preview/'+encodeURIComponent(assetId))).status,401);assert.equal((await post('/publish',auth,{})).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_GALLERY_ENABLED;rmSync(root,{recursive:true,force:true});return pg.close();});
}
