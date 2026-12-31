import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript'),express=require('express');
function load(file,modules={}){
 const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports,Date,process,require:p=>modules[p]??require(p)});return exports;
}
async function fixture(t){
 const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec(`
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 INSERT INTO brand_units VALUES ('a','owner-a','active'),('b','owner-b','active'),('c','owner-a','active'),('d','owner-a','archived');
 CREATE TABLE instagram_connections(brand_id text,user_id text,username text,name text,followers_count int,media_count int,is_active boolean,token_expires_at timestamp,access_token text,app_secret text);
 INSERT INTO instagram_connections VALUES('a','owner-a','qa_aurora','Aurora',12480,86,true,now()+interval '1 day','private-token','private-secret'),('b','owner-b','private-b','Private',20,2,true,now()+interval '1 day','other-token','other-secret');
 CREATE TABLE instagram_posts(id text,brand_id text,caption text,media_type text,status text,scheduled_at timestamp,published_at timestamp,likes_count int,comments_count int,updated_at timestamp,media_url text);
 INSERT INTO instagram_posts VALUES('p1','a','QA draft','IMAGE','draft',null,null,0,0,now(),'private-url'),('p2','b','Private caption','IMAGE','draft',null,null,0,0,now(),'private-other');
 CREATE TABLE instagram_metrics(brand_id text,date date,reach_count int,impressions int);
 INSERT INTO instagram_metrics VALUES('a','2026-12-28',100,200),('a','2026-12-29',300,500),('b','2026-12-29',99,77);
 `);
 const client={query:async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [r.rows,r];},release(){}};
 const pool=()=>({getConnection:async()=>client});
 const mod=load('../src/services/nativeInstagramStudio.ts',{'../config/database':{getPool:pool}});
 return {pg,pool,mod,store:new mod.NativeInstagramStudio(pool)};
}
test('read-only Studio snapshot shows exact brand and latest metrics without credentials or media URLs',async t=>{
 const {pg,store}=await fixture(t);const before=(await pg.query('SELECT * FROM instagram_connections ORDER BY brand_id')).rows;
 const x=await store.summary({userId:'owner-a',brandId:'a'});
 assert.equal(x.connection,'registered');assert.equal(x.handle,'qa_aurora');assert.equal(x.followers,12480);assert.equal(x.reach,300);assert.equal(x.impressions,500);assert.deepEqual(Array.from(x.posts,p=>p.caption),['QA draft']);
 assert.ok(!JSON.stringify(x).includes('private-')&&!JSON.stringify(x).includes('other-token'));
 assert.deepEqual((await pg.query('SELECT * FROM instagram_connections ORDER BY brand_id')).rows,before);
});
test('foreign, archived and conflicting legacy connection fail closed; disconnected sibling gets no A data',async t=>{
 const {pg,store}=await fixture(t);
 await assert.rejects(store.summary({userId:'owner-a',brandId:'b'}),/scope/);await assert.rejects(store.summary({userId:'owner-a',brandId:'d'}),/scope/);
 const c=await store.summary({userId:'owner-a',brandId:'c'});assert.equal(c.connection,'disconnected');assert.equal(c.posts.length,0);assert.equal(c.handle,'');
 await pg.exec("UPDATE instagram_connections SET user_id='owner-b' WHERE brand_id='a'");
 await assert.rejects(store.summary({userId:'owner-a',brandId:'a'}),/scope_conflict/);
});
test('actual Express endpoint requires exact header, active entitlement and owner, never exposes raw SQL error',async t=>{
 const {mod}=await fixture(t);
 const route=load('../src/routes/nativeInstagramStudio.ts',{
 '../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer fixture')return res.sendStatus(401);req.user={userId:'owner-a'};next();}},
 '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='a';next();}},
 '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({ownerUserId:'owner-a',actorUserId:'owner-a',isAffiliate:req.headers['x-affiliate']==='yes'})},
 '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{instagram:true}})},
 '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeInstagramStudio':mod,
 '../services/nativeInstagramComposer':{NativeInstagramComposer:class{},ComposerError:class extends Error{}},
 '../services/nativeInstagramPerformance':{NativeInstagramPerformance:class{}},
 '../services/nativeInstagramInbox':{NativeInstagramInbox:class{},InboxError:class extends Error{}},
 '../services/nativeInstagramAssistant':{NativeInstagramAssistant:class{},AssistantError:class extends Error{}},
 '../services/nativeInstagramVideo':{NativeInstagramVideo:class{},VideoError:class extends Error{}},
 '../services/nativeInstagramPublishLab':{NativeInstagramPublishLab:class{},PublishLabError:class extends Error{}}});
 const app=express();app.use('/studio',route.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>new Promise(r=>server.close(r)));
 const req=(h={})=>fetch('http://127.0.0.1:'+server.address().port+'/studio/summary',{headers:{authorization:'Bearer fixture',...h}});
 assert.equal((await req()).status,403);assert.equal((await req({'x-brand-id':'b'})).status,403);assert.equal((await req({'x-brand-id':'a','x-affiliate':'yes'})).status,403);
 const ok=await req({'x-brand-id':'a'});assert.equal(ok.status,200);assert.equal(ok.headers.get('cache-control'),'no-store');assert.equal((await ok.json()).brand_id,'a');
});
