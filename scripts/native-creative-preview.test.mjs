import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import {PGlite} from '@electric-sql/pglite';import {mkdtemp,mkdir,writeFile,rm} from 'node:fs/promises';import os from 'node:os';import path from 'node:path';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,JSON,URL,fetch,AbortSignal,__dirname:"/tmp",require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const a={userId:'owner-a',brandId:'a'},b={userId:'owner-b',brandId:'b'};
async function fixture(t){const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec("CREATE ROLE anon; CREATE ROLE authenticated; CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,status text,name text,primary_color text,secondary_color text); INSERT INTO brand_units VALUES('a','owner-a','active','Aurora','#153d30','#f0c780'),('b','owner-b','active','Brisa',null,null);CREATE TABLE products(id text PRIMARY KEY,user_id text,brand_id text,active boolean,name text,description text,price numeric,promo_price numeric,updated_at timestamptz DEFAULT now()); INSERT INTO products VALUES('p1','owner-a','a',true,'Kit ritual','Coleção',129.90,99.90,now()),('p2','owner-a','a',true,'Vela','',89,null,now()),('hidden','owner-a','a',false,'Privado','',100,null,now()),('foreign','owner-b','b',true,'Outro','',599,null,now());CREATE TABLE creative_account_credits(account_id text,credits_remaining int); INSERT INTO creative_account_credits VALUES('qa',1);CREATE TABLE ai_algorithms(function_key text,provider text,model text,is_enabled boolean,coming_soon boolean);INSERT INTO ai_algorithms VALUES('image.product.studio','atlas','google/gemini-3.1-flash-image',true,false);");
 await pg.exec(readFileSync(new URL('../docs/migrations/native-creative-preview.sql',import.meta.url),'utf8'));await pg.exec("INSERT INTO native_creative_preview_brands VALUES('owner-a','a',true),('owner-b','b',true)");
 const db={query:async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return[r.rows,{affectedRows:r.affectedRows}]},release(){}};const pool=()=>({getConnection:async()=>db});
 const root=await mkdtemp(path.join(os.tmpdir(),'lc-ref-qa-'));t.after(()=>rm(root,{recursive:true,force:true}));await mkdir(path.join(root,'images'));
 const galleryMod=load('../src/services/nativeGallery.ts',{'../config/database':{getPool:pool},'./nativeOrderOperations':{OrderOperationError:class extends Error{constructor(code,status){super(code);this.status=status;}}}});
 const gallery=new galleryMod.NativeGallery(pool,root);
 const mod=load('../src/services/nativeCreativePreview.ts',{'../config/database':{getPool:pool},'./nativeGallery':{NativeGallery:class{constructor(){return gallery}}}});process.env.NATIVE_CREATIVE_PREVIEW_ENABLED='true';t.after(()=>delete process.env.NATIVE_CREATIVE_PREVIEW_ENABLED);return{pg,pool,mod,root,gallery,service:new mod.NativeCreativePreview(pool)};
}
const req=(p,over={})=>({operation_id:'a'.repeat(32),id:null,revision:0,product_id:p.product.id,product_revision:p.product.revision,brief:p.brief,...over});
test('owner and brand scoped active products, exact section preview, no invented promo or charge',async t=>{const{service,pg}=await fixture(t);const l=await service.list(a);assert.equal(l.products.length,2);assert.equal(l.algorithm.provider,'atlas');assert.equal(l.charged_credits,0);const p=await service.preview(a,{product_id:'p1',section:'promo'});assert.equal(p.product.promo_cents,9990);assert.equal(p.product.price_cents,12990);assert.equal(p.brief.show_price,true);await assert.rejects(service.preview(a,{product_id:'foreign',section:'promo'}),/product_unavailable/);await assert.rejects(service.preview(a,{product_id:'hidden',section:'promo'}),/product_unavailable/);await assert.rejects(service.preview(a,{product_id:'',section:'promo'}),/invalid_brief/);assert.equal((await pg.query('SELECT credits_remaining FROM creative_account_credits')).rows[0].credits_remaining,1);});
test('immutable receipt, private revision, stale product change rejected, cross-brand no access',async t=>{const{service,pg,pool,mod}=await fixture(t);const p=await service.preview(a,{product_id:'p1',section:'featured'});const save=req(p),v=await service.save(a,save),again=await new mod.NativeCreativePreview(pool).save(a,save);assert.deepEqual(JSON.parse(JSON.stringify(v)),JSON.parse(JSON.stringify(again)));assert.equal(v.draft.revision,1);assert.equal(v.draft.charged_credits,0);await assert.rejects(service.save(a,{...save,brief:{...p.brief,headline:'Diferente'}}),/operation_conflict/);assert.equal((await service.list(b)).drafts.length,0);await assert.rejects(service.save(b,{...save,operation_id:'b'.repeat(32)}),/product_unavailable/);
 await pg.exec("UPDATE products SET price=149,updated_at=now() WHERE id='p1'");await assert.rejects(service.save(a,req(p,{operation_id:'b'.repeat(32),id:v.draft.id,revision:1})),/product_changed/);
 const newer=await service.preview(a,{product_id:'p1',section:'featured'});const next=await service.save(a,req(newer,{operation_id:'c'.repeat(32),id:v.draft.id,revision:1}));assert.equal(next.draft.revision,2);await assert.rejects(service.save(a,req(newer,{operation_id:'d'.repeat(32),id:v.draft.id,revision:1})),/revision_conflict/);assert.equal((await pg.query('SELECT count(*)::int n FROM native_creative_preview_receipts')).rows[0].n,2);});
test('validated formats, text, limits; disable gate; no credit mutation',async t=>{const{service,pg}=await fixture(t);const p=await service.preview(a,{product_id:'p2',section:'social-proof'});assert.equal(p.brief.subheadline,'');for(const change of [{formats:['1:1','1:1']},{variations:5},{with_without_text:1},{headline:'x'.repeat(91)},{style:'unknown'}])await assert.rejects(service.save(a,req(p,{brief:{...p.brief,...change}})),/invalid_/);await assert.rejects(service.save(a,req(p,{brief:{...p.brief,generate:true}})),/invalid_brief/);await pg.exec("UPDATE native_creative_preview_brands SET enabled=false WHERE brand_id='a'");await assert.rejects(service.list(a),/preview_disabled/);assert.equal((await pg.query('SELECT credits_remaining FROM creative_account_credits')).rows[0].credits_remaining,1);});
test('actual express route denies wrong brand and affiliates and has no paid endpoint',async t=>{const{pool,mod}=await fixture(t);const express=require('express');const route=load('../src/routes/nativeCreativePreview.ts',{'./nativeCreativeLab':express.Router(),'../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer qa')return res.sendStatus(401);req.user={id:'owner-a'};next();}},'../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='a';next();}},'../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner-a',ownerUserId:'owner-a',isAffiliate:req.headers['x-affiliate']==='yes'})},'../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{ai_creatives:true},features:{creative_ai:true}})},'../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeCreativePreview':{...mod,NativeCreativePreview:class extends mod.NativeCreativePreview{constructor(){super(pool)}}}}).default;
 const app=express();app.use(express.json());app.use('/api/ai/creatives/native',route);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.on('listening',r));t.after(()=>server.close());const url='http://127.0.0.1:'+server.address().port+'/api/ai/creatives/native',headers={Authorization:'Bearer qa','X-Brand-Id':'a','Content-Type':'application/json'};assert.equal((await fetch(url)).status,401);assert.equal((await fetch(url,{headers:{...headers,'X-Brand-Id':'b'}})).status,403);assert.equal((await fetch(url,{headers:{...headers,'X-Affiliate':'yes'}})).status,403);const r=await fetch(url,{headers});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).charged_credits,0);assert.equal((await fetch(url+'/generate',{method:'POST',headers,body:'{}'})).status,404);});

async function seedMedia(t,pg,root){
 await pg.exec(readFileSync(new URL('../docs/migrations/native-gallery-private.sql',import.meta.url),'utf8'));
 await pg.exec("ALTER TABLE products ADD COLUMN image_url text; CREATE TABLE media_files(id text PRIMARY KEY,user_id text,brand_id text,stored_name text,category text,file_path text,url text,is_active boolean); INSERT INTO native_gallery_pilot_brands VALUES('owner-a','a',true),('owner-b','b',true);");
 const sharp=require('sharp'),original=await sharp({create:{width:320,height:420,channels:3,background:'#cfb483'}}).webp().toBuffer(),thumb=await sharp(original).resize({width:120}).webp().toBuffer(),other=await sharp({create:{width:320,height:420,channels:3,background:'#143c30'}}).webp().toBuffer();
 const file='10000000-0000-4000-8000-000000000001.webp',link='/uploads/images/'+file;
 await writeFile(path.join(root,'images',file),original);
 await pg.query("UPDATE products SET image_url=$1 WHERE id='p1'",[link]);
 await pg.query("INSERT INTO media_files VALUES('m','owner-a','a',$1,'image',$2,$2,true)",[file,link]);
 await pg.exec("UPDATE products SET image_url='https://external.invalid/no-fetch' WHERE id='p2'");
 for(const [u,b,id,archived] of [['owner-a','a','a'.repeat(40),false],['owner-a','a','b'.repeat(40),true],['owner-b','b','c'.repeat(40),false]])await pg.query("INSERT INTO native_gallery_private_assets(user_id,brand_id,id,name,folder,width,height,bytes,thumb,archived) VALUES($1,$2,$3,'QA reference','uploads',320,420,$4,$5,$6)",[u,b,id,original,thumb,archived]);
 return {original,other,thumb,file,link};
}
const select=(p,reference_id)=>({product_id:p.product.id,product_revision:p.product.revision,reference_id});
test('catalog cover + private gallery exact bytes; no foreign, archived, wrong product or external path',async t=>{
 const {service,pg,root}=await fixture(t);const m=await seedMedia(t,pg,root);
 const p=await service.preview(a,{product_id:'p1',section:'featured'}),q=await service.preview(a,{product_id:'p2',section:'featured'});
 const list=await service.references(a,{product_id:'p1',product_revision:p.product.revision});
 assert.deepEqual(Array.from(list.items,x=>x.id),['catalog:p1','private:'+'a'.repeat(40)]);
 const c=await service.reference(a,select(p,'catalog:p1')),v=await service.reference(a,select(p,'private:'+'a'.repeat(40)));
 assert.equal(v.reference.sha256,crypto.createHash('sha256').update(m.original).digest('hex'));
 assert.equal(Buffer.from(c.reference.base64,'base64').subarray(8,12).toString(),'WEBP');
 for(const id of ['catalog:p2','private:'+'b'.repeat(40),'private:'+'c'.repeat(40),'https://evil.invalid/x'])await assert.rejects(service.reference(a,select(p,id)),/reference_unavailable/);
 await assert.rejects(service.reference(a,select(q,'catalog:p2')),/reference_unavailable/);
 await assert.rejects(service.reference(b,select(p,'catalog:p1')),/product_unavailable/);
 // Duplicate ownership path must fail closed, without reading raw file locations.
 await pg.query("INSERT INTO media_files VALUES('dup','owner-b','b',$1,'image',$2,$2,true)",[m.file,m.link]);
 await assert.rejects(service.reference(a,select(p,'catalog:p1')),/reference_unavailable/);
 assert.equal((await pg.query('SELECT credits_remaining FROM creative_account_credits')).rows[0].credits_remaining,1);
});
test('save exact references + durable replay + changed, archived or missing source blocked; no copy of bytes',async t=>{
 const {service,pg,root,pool,mod}=await fixture(t);const m=await seedMedia(t,pg,root);
 const p=await service.preview(a,{product_id:'p1',section:'featured'});
 const c=(await service.reference(a,select(p,'catalog:p1'))).reference,v=(await service.reference(a,select(p,'private:'+'a'.repeat(40)))).reference;
 const pointers=[{id:c.id,sha256:c.sha256},{id:v.id,sha256:v.sha256}];
 const raw=req(p,{brief:{...p.brief,references:pointers}});
 const d=await service.save(a,raw);
 assert.deepEqual(JSON.parse(JSON.stringify(d.draft.brief.references)),pointers);
 const restored=await new mod.NativeCreativePreview(pool).list(a);assert.equal(restored.drafts[0].brief.references[0].sha256,c.sha256);
 assert.equal(restored.drafts[0].brief.references[0].base64,undefined);
 await pg.query("UPDATE native_gallery_private_assets SET bytes=$1 WHERE id=$2",[m.other,'a'.repeat(40)]);
 const update={...raw,operation_id:'b'.repeat(32),id:d.draft.id,revision:1};
 await assert.rejects(service.save(a,update),/reference_changed/);
 const again=await service.save(a,raw);assert.equal(again.draft.id,d.draft.id); // exact accepted operation only
 await pg.query("UPDATE native_gallery_private_assets SET archived=true WHERE id=$1",['a'.repeat(40)]);
 await assert.rejects(service.save(a,update),/reference_unavailable/);
 const onlyCover={...update,brief:{...p.brief,references:[pointers[0]]}};
 await rm(path.join(root,'images',m.file));
 await assert.rejects(service.save(a,onlyCover),/reference_unavailable/);
 const remove={...update,brief:{...p.brief,references:[]}};const removed=await service.save(a,remove);assert.equal(removed.draft.revision,2);
 assert.equal((await pg.query('SELECT credits_remaining FROM creative_account_credits')).rows[0].credits_remaining,1);
});
