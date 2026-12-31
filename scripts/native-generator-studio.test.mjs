import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript'),sharp=require('sharp');
function load(path,modules={}){
 const exp={},src=readFileSync(new URL(path,import.meta.url),'utf8');
 const r=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});
 assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports:exp,Buffer,process,JSON,Date,__dirname:'/tmp',require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});
 return exp;
}
const db={'../config/database':{getPool(){throw Error('unbound');}}};
const gallery=load('../src/services/nativeGallery.ts',{...db,'./nativeOrderOperations':{OrderOperationError:class extends Error{}}});
const mod=load('../src/services/nativeGeneratorStudio.ts',{...db,'./nativeGallery':gallery});
const a={userId:'owner-a',brandId:'brand-a'},b={userId:'owner-b',brandId:'brand-b'},pic='4'.repeat(40);
const image=()=>({title:'Manual editorial',prompt:'',format:'1:1',primary:'#163b32',secondary:'#c9a870',references:[],objective:'brand',audience:'',offer:'',tone:'premium',style:'luxury',template:'premium',headline:'Marca real',subheadline:'',cta:'Conheça',rules:'',font:'inter',text_color:'#ffffff',cta_color:'#c9a870',cta_text_color:'#163b32',text_x:8,text_y:55,logo_x:8,logo_y:8,logo_size:13,logo_opacity:95,logo_variant:'original',with_text:true,overlay:true,variations:2});
const video=()=>({title:'Storyboard',prompt:'',format:'16:9',primary:'#163b32',secondary:'#c9a870',references:[],template:'BrandPromo',mode:'text-to-video',scenes:[{title:'Abertura',caption:'Aurora',seconds:4,transition:'fade'},{title:'Mensagem',caption:'',seconds:5,transition:'cut'}]});
async function fixture(t){
 process.env.NATIVE_GENERATOR_STUDIO_ENABLED='true';
 const pg=new PGlite();await pg.waitReady;
 t.after(async()=>{delete process.env.NATIVE_GENERATOR_STUDIO_ENABLED;await pg.close();});
 await pg.exec(`CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,status text,name text,primary_color text,secondary_color text);
 INSERT INTO brand_units VALUES ('brand-a','owner-a','active','Aurora','#163b32','#c9a870'),('brand-b','owner-b','active','FOREIGN',NULL,NULL),('brand-old','owner-a','suspended','Suspensa',NULL,NULL);
 CREATE TABLE ai_algorithms(function_key text,provider text,model text,is_enabled bool,coming_soon bool);
 INSERT INTO ai_algorithms VALUES('image.product.studio','atlas','atlas-fixture-model',true,false),('video.generate.atlas','atlas','atlas-video-fixture',true,false);
 CREATE TABLE integrations(account_id text,provider text,is_active bool,key_encrypted text);
 INSERT INTO integrations VALUES('__global__','atlas',true,'DUMMY_DO_NOT_EXPOSE'),('owner-a','atlas',true,'CUSTOM_NO_FALLBACK');
 CREATE TABLE products(id text,user_id text,brand_id text,name text,active boolean,image_url text,updated_at timestamptz);
 INSERT INTO products VALUES('other','owner-b','brand-b','FOREIGN catalog',true,'/uploads/images/foreign.png',now());`);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-gallery-private.sql',import.meta.url),'utf8'));
 await pg.exec(readFileSync(new URL('../docs/migrations/native-generator-studio.sql',import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_generator_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true),('owner-a','brand-old',true)");
 const bytes=await sharp({create:{width:40,height:50,channels:3,background:'#163b32'}}).webp().toBuffer();
 for(const x of [a,b])await pg.query("INSERT INTO native_gallery_private_assets(user_id,brand_id,id,name,folder,width,height,bytes,thumb)VALUES($1,$2,$3,$4,'uploads',40,50,$5,$5)",[x.userId,x.brandId,pic,x===a?'Fonte privada':'FOREIGN asset',bytes]);
 const pool=()=>({getConnection:async()=>({query:async(sql,args=[])=>{
   let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);
   const meta={rowCount:r.affectedRows??r.rows.length,affectedRows:r.affectedRows??r.rows.length};
   return [/^\s*SELECT/i.test(sql)?r.rows:meta,meta];
 },release(){}})});
 return {pg,service:new mod.NativeGeneratorStudio(pool,new gallery.NativeGallery(pool)),bytes};
}
test('strict metadata scope, flags and actual private image preview without secret exposure',async t=>{
 const {pg,service,bytes}=await fixture(t);
 const s=await service.list(a,'image');
 assert.equal(s.provider.global_configured,true);assert.equal(s.provider.algorithm,'atlas-fixture-model');assert.equal(s.provider.execution,'blocked');assert.equal(s.charged_credits,0);
 assert.equal(s.references.length,1);assert.equal(s.references[0].name,'Fonte privada');assert.ok(!JSON.stringify(s).includes('DUMMY_DO_NOT_EXPOSE'));assert.ok(!JSON.stringify(s).includes('FOREIGN'));
 const preview=await service.reference(a,{id:'private:'+pic});
 assert.equal(preview.reference.sha256,crypto.createHash('sha256').update(bytes).digest('hex'));
 assert.equal((await sharp(Buffer.from(preview.reference.base64,'base64')).metadata()).format,'webp');
 await assert.rejects(service.reference({userId:a.userId,brandId:b.brandId},{id:'private:'+pic}),/scope_required/);
 await assert.rejects(service.reference(a,{id:'catalog:other'}),/reference_unavailable/);
 await pg.exec("UPDATE integrations SET is_active=false WHERE account_id='__global__'");
 assert.equal((await service.list(a,'video')).provider.global_configured,false);
 await assert.rejects(service.list({userId:a.userId,brandId:'brand-old'},'video'),/scope_required/);
 assert.equal((await pg.query("SELECT has_table_privilege('anon','native_generator_drafts','SELECT') AS allowed")).rows[0].allowed,false);
});
test('save, replay, revision conflicts and kind isolation; no billable endpoint',async t=>{
 const {pg,service}=await fixture(t),body={operation_id:'a'.repeat(32),id:null,revision:0,plan:image()};
 const one=await service.save(a,'image',body);
 assert.equal(one.draft.revision,1);assert.equal(one.draft.state,'private_draft');assert.equal(one.draft.charged_credits,0);
 assert.deepEqual(JSON.parse(JSON.stringify(await service.save(a,'image',body))),JSON.parse(JSON.stringify(one)));
 await assert.rejects(service.save(a,'image',{...body,plan:{...image(),title:'Different'}}),/operation_conflict/);
 const next=await service.save(a,'image',{...body,id:one.draft.id,revision:1,operation_id:'b'.repeat(32),plan:{...image(),headline:'Nova edição'}});
 assert.equal(next.draft.revision,2);
 await assert.rejects(service.save(a,'image',{...body,id:one.draft.id,revision:1,operation_id:'c'.repeat(32)}),/revision_conflict/);
 assert.equal((await service.list(a,'image')).drafts[0].plan.headline,'Nova edição');
 assert.equal((await service.list(a,'video')).drafts.length,0);
 assert.equal((await service.list(b,'image')).drafts.length,0);
 const v=await service.save(a,'video',{...body,plan:video()});assert.equal(v.draft.kind,'video');assert.notEqual(v.draft.id,one.draft.id);
 assert.equal((await pg.query('SELECT count(*)::int n FROM native_generator_drafts')).rows[0].n,2);
});
test('reference digest immutable, archive and changed bytes rejected; URL, unknown fields and oversized scenes blocked',async t=>{
 const {pg,service}=await fixture(t);
 const r=await service.reference(a,{id:'private:'+pic}),p={...image(),references:[{id:r.reference.id,sha256:r.reference.sha256,role:'product'}]};
 const x=await service.save(a,'image',{operation_id:'a'.repeat(32),id:null,revision:0,plan:p});
 await pg.exec("UPDATE native_gallery_private_assets SET archived=true WHERE user_id='owner-a'");
 await assert.rejects(service.save(a,'image',{operation_id:'b'.repeat(32),id:x.draft.id,revision:1,plan:p}),/reference_unavailable/);
 await pg.exec("UPDATE native_gallery_private_assets SET archived=false WHERE user_id='owner-a'");
 const bytes=await sharp({create:{width:40,height:50,channels:3,background:'#ff0000'}}).webp().toBuffer();
 await pg.query("UPDATE native_gallery_private_assets SET bytes=$1 WHERE user_id='owner-a'",[bytes]);
 await assert.rejects(service.save(a,'image',{operation_id:'b'.repeat(32),id:x.draft.id,revision:1,plan:p}),/reference_changed/);
 await assert.rejects(service.reference(a,{id:'https://example.invalid/asset'}),/invalid_reference/);
 await assert.rejects(service.save(a,'video',{operation_id:'c'.repeat(32),id:null,revision:0,plan:{...video(),external_url:'https://example.invalid'}}),/invalid_plan/);
 await assert.rejects(service.save(a,'video',{operation_id:'d'.repeat(32),id:null,revision:0,plan:{...video(),scenes:Array.from({length:5},()=>({title:'Long',caption:'',seconds:30,transition:'cut'}))}}),/duration_limit/);
 await pg.exec("UPDATE native_generator_brands SET enabled=false WHERE user_id='owner-a'");
 await assert.rejects(service.list(a,'video'),/studio_disabled/);
});

test('actual route guards exact owner and brand, module gates, no generation or render endpoints',async t=>{
 const {service}=await fixture(t),handlers=new Map();
 let global=false,module=true,affiliate=false;
 const router={use(){},get(path,fn){handlers.set('GET '+path,fn);},post(path,fn){handlers.set('POST '+path,fn);}};
 load('../src/routes/nativeGeneratorStudio.ts',{
  express:{Router:()=>router},
  '../middleware/auth':{authMiddleware(){}},
  '../middleware/brandContext':{requireBrandContext(){}},
  '../services/instanceOwnership':{resolveInstanceAuthScope:()=>({isAffiliate:affiliate,actorUserId:'owner-a',ownerUserId:'owner-a'})},
  '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{video_studio:module,ai_creatives:module},features:{creative_ai:module}})},
  '../config/identity':{isPlatformPrincipal:()=>global},
  '../services/nativeGeneratorStudio':{...mod,NativeGeneratorStudio:class{constructor(){return service;}}}
 });
 assert.deepEqual([...handlers.keys()],['GET /:kind','POST /:kind/reference','POST /:kind/save']);
 async function dispatch(method,req={}){
  let result,status=200,header;
  const res={setHeader:(k,v)=>{header=[k,v]},status(v){status=v;return this;},json(v){result=v;return this;}};
  await handlers.get(method)({params:{kind:'video'},brandId:'brand-a',headers:{'x-brand-id':'brand-a'},user:{id:'owner-a'},...req},res);
  return {status,result,header};
 }
 let r=await dispatch('GET /:kind');assert.equal(r.status,200);assert.equal(r.result.mode,'manual');assert.equal(r.result.charged_credits,0);assert.deepEqual(r.header,['Cache-Control','no-store']);
 r=await dispatch('GET /:kind',{headers:{'x-brand-id':'brand-b'}});assert.equal(r.status,403);
 affiliate=true;r=await dispatch('GET /:kind');assert.equal(r.status,403);affiliate=false;
 global=true;r=await dispatch('GET /:kind');assert.equal(r.status,403);global=false;
 module=false;r=await dispatch('GET /:kind');assert.equal(r.status,403);module=true;
 r=await dispatch('GET /:kind',{params:{kind:'render'}});assert.equal(r.status,404);
 const plan=video();r=await dispatch('POST /:kind/save',{body:{operation_id:'a'.repeat(32),revision:0,id:null,plan}});assert.equal(r.status,200);assert.equal(r.result.draft.kind,'video');
});
