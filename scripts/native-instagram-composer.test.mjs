import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){
 const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,JSON,URL,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;
}
const composer=load('../src/services/nativeInstagramComposer.ts',{'../config/database':{getPool(){throw Error('test pool expected')}}});
const scope={userId:'owner-a',brandId:'brand-a'},asset='a'.repeat(40),asset2='b'.repeat(40),other='c'.repeat(40);
function data(over={}){return {type:'CAROUSEL',caption:'Legenda',media:['private:'+asset2,'private:'+asset],alt_text:'Descrição acessível',location:'Fortaleza',tags:['aurora'],collaborators:['brisa'],share_to_feed:true,audio_name:'',proposed_wall:'2027-01-02T00:05',...over};}
function payload(d=data(),over={}){return {operation_id:'1'.repeat(32),id:null,revision:0,draft:d,...over};}
async function fixture(t){const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec("CREATE ROLE anon; CREATE ROLE authenticated; CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('brand-a','owner-a','active'),('brand-b','owner-b','active'),('brand-c','owner-a','active');CREATE TABLE native_gallery_private_assets(user_id text,brand_id text,id text,archived boolean);CREATE TABLE instagram_posts(id text,status text,scheduled_at timestamptz);CREATE TABLE instagram_caption_templates(id text primary key,brand_id text not null,label text,body text,created_at timestamptz default now());");
 await pg.query("INSERT INTO native_gallery_private_assets VALUES('owner-a','brand-a',$1,false),('owner-a','brand-a',$2,false),('owner-b','brand-b',$3,false)",[asset,asset2,other]);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-instagram-composer.sql',import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_instagram_composer_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true),('owner-a','brand-c',true)");
 const db={query:async(sql,args=[])=>{let k=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++k)),args);return [r.rows,{affectedRows:r.affectedRows}]},release(){}};const pool=()=>({getConnection:async()=>db});
 return {pg,store:new composer.NativeInstagramComposer(pool),pool};
}
test('wall clock explicit Fortaleza, rejects impossible date',()=>{assert.equal(composer.proposedUtc('2027-01-02T00:05'),'2027-01-02T03:05:00.000Z');assert.throws(()=>composer.proposedUtc('2027-02-30T00:00'),/invalid_proposal_date/);assert.throws(()=>composer.proposedUtc('2027-01-02T24:00'),/invalid_proposal_date/);});
test('save private ordered carousel, retry lost response, reopen independent service, revise, no legacy post',async t=>{const {pg,store,pool}=await fixture(t);process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED);
 const p=payload(),first=await store.save(scope,p),otherStore=new composer.NativeInstagramComposer(pool),second=await otherStore.save(scope,p);
 assert.deepEqual(JSON.parse(JSON.stringify(first)),JSON.parse(JSON.stringify(second)));assert.deepEqual(Array.from(second.draft.media),p.draft.media);assert.equal(second.draft.proposed_utc,'2027-01-02T03:05:00.000Z');
 const list=await otherStore.list(scope);assert.equal(list.length,1);assert.equal(list[0].id,first.draft.id);await assert.rejects(otherStore.save(scope,payload(data({caption:'Different'}))),/operation_conflict/);
 const revised=await otherStore.save(scope,payload(data({media:['private:'+asset,'private:'+asset2]}),{operation_id:'2'.repeat(32),id:first.draft.id,revision:1}));
 assert.equal(revised.draft.revision,2);await assert.rejects(otherStore.save(scope,payload(data(),{operation_id:'3'.repeat(32),id:first.draft.id,revision:1})),/revision_conflict/);
 assert.equal((await pg.query("SELECT count(*)::int n FROM instagram_posts")).rows[0].n,0);
 assert.equal((await pg.query("SELECT count(*)::int n FROM native_instagram_draft_receipts")).rows[0].n,2);
});
test('disabled, cross-brand asset, forbidden status, cross-brand draft and archived image',async t=>{const {pg,store}=await fixture(t);delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED;await assert.rejects(store.save(scope,payload()),/composer_disabled/);
 process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED);
 await assert.rejects(store.save(scope,payload(data({media:['private:'+other]}))),/media_unavailable/);
 await assert.rejects(store.save(scope,payload(data({status:'scheduled'}))),/invalid_input/);
 const first=await store.save(scope,payload());await assert.rejects(store.save({...scope,brandId:'brand-c'},payload(data({media:[]}),{id:first.draft.id,revision:1,operation_id:'3'.repeat(32)})),/draft_unavailable/);
 await pg.query("UPDATE native_gallery_private_assets SET archived=true WHERE id=$1",[asset]);await assert.rejects(store.save(scope,payload(data(),{operation_id:'4'.repeat(32)})),/media_unavailable/);
 assert.equal((await store.list({userId:'owner-b',brandId:'brand-b'})).length,0);
});
test('actual Express routes require exact owner and brand, module gate and no-store',async t=>{
 const {pool}=await fixture(t);process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED);
 const express=require('express');
 const router=load('../src/routes/nativeInstagramStudio.ts',{
  '../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer qa')return res.sendStatus(401);req.user={id:'owner-a'};next();}},
  '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='brand-a';next();}},
  '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:req.headers['x-actor']||'owner-a',ownerUserId:'owner-a',isAffiliate:false})},
  '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{instagram:true}})},
  '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeInstagramStudio':{NativeInstagramStudio:class{}},'../services/nativeInstagramPerformance':{NativeInstagramPerformance:class{}},
  '../services/nativeInstagramComposer':{...composer,NativeInstagramComposer:class extends composer.NativeInstagramComposer{constructor(){super(pool);}}}
 }).default;
 const app=express();app.use(express.json());app.use('/api/instagram-studio-native',router);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.on('listening',r));t.after(()=>server.close());
 const url='http://127.0.0.1:'+server.address().port+'/api/instagram-studio-native/drafts';
 const headers={Authorization:'Bearer qa','X-Brand-Id':'brand-a','Content-Type':'application/json'};
 assert.equal((await fetch(url)).status,401);assert.equal((await fetch(url,{headers:{...headers,'X-Brand-Id':'brand-b'}})).status,403);
 assert.equal((await fetch(url,{headers:{...headers,'X-Actor':'intruder'}})).status,403);
 const saved=await fetch(url+'/save',{method:'POST',headers,body:JSON.stringify(payload())});assert.equal(saved.status,200);assert.equal(saved.headers.get('cache-control'),'no-store');
 const result=await saved.json();assert.equal(result.brand_id,'brand-a');const list=await (await fetch(url,{headers})).json();assert.equal(list.drafts[0].id,result.draft.id);
});

test('canonical brand caption templates survive retries and cannot delete sibling records',async t=>{
 const {pg,store}=await fixture(t);process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED);
 const body={operation_id:'9'.repeat(32),label:'Minha legenda',body:'Olá {marca}'};
 const a=await store.saveTemplate(scope,body),b=await store.saveTemplate(scope,body);assert.equal(a.id,b.id);
 assert.equal((await store.templates(scope)).length,1);assert.equal((await pg.query('SELECT count(*)::int n FROM instagram_caption_templates')).rows[0].n,1);
 await assert.rejects(store.saveTemplate(scope,{...body,body:'diferente'}),/operation_conflict/);
 const other=await store.deleteTemplate({userId:'owner-b',brandId:'brand-b'},{id:a.id,label:a.label,body:a.body,confirm:true});assert.equal(other.removed,false);
 await assert.rejects(store.deleteTemplate(scope,{id:a.id,label:a.label,body:'corpo alterado',confirm:true}),/revision_conflict/);
 const removed=await store.deleteTemplate(scope,{id:a.id,label:a.label,body:a.body,confirm:true});assert.equal(removed.removed,true);assert.equal((await store.templates(scope)).length,0);await store.saveTemplate(scope,body);assert.equal((await store.templates(scope)).length,0);
});
test('performance reads exact period only, ignores other brands and drafts, preserves missing metrics',async t=>{
 const {pg,pool}=await fixture(t);
 await pg.exec(`ALTER TABLE instagram_posts ADD COLUMN brand_id text,ADD COLUMN published_at timestamp,ADD COLUMN caption text,ADD COLUMN media_type text,ADD COLUMN likes_count int,ADD COLUMN comments_count int,ADD COLUMN saved int,ADD COLUMN reach_count int,ADD COLUMN impressions int;
 CREATE TABLE instagram_metrics(brand_id text,date date,followers_count int,media_count int,impressions int,reach_count int,profile_views int,accounts_engaged int);
 INSERT INTO instagram_metrics VALUES('brand-a',(now() AT TIME ZONE 'America/Fortaleza')::date-2,100,5,400,300,null,7),('brand-a',(now() AT TIME ZONE 'America/Fortaleza')::date,110,6,500,350,10,null),('brand-a',(now() AT TIME ZONE 'America/Fortaleza')::date-10,80,4,200,100,3,2),('brand-b',current_date,999,999,999,999,999,999);
 INSERT INTO instagram_posts(id,brand_id,status,published_at,caption,media_type,likes_count,comments_count,saved,reach_count,impressions) VALUES('post-a','brand-a','published',(now() AT TIME ZONE 'UTC')-interval '1 day','A','IMAGE',20,3,2,80,100),('post-old','brand-a','published',(now() AT TIME ZONE 'UTC')-interval '10 day','B','IMAGE',90,4,0,200,250),('post-other','brand-b','published',(now() AT TIME ZONE 'UTC')-interval '1 day','Other','IMAGE',999,999,999,999,999),('draft','brand-a','draft',(now() AT TIME ZONE 'UTC')-interval '1 day','draft','IMAGE',999,999,999,999,999);`);
 const m=load('../src/services/nativeInstagramPerformance.ts',{'../config/database':{getPool:pool}}),store=new m.NativeInstagramPerformance(pool);
 const r=await store.read(scope,7);assert.equal(r.metrics.length,2);assert.equal(r.metrics[0].profile_views,null);assert.equal(r.metrics[1].accounts_engaged,null);assert.equal(r.published_count,1);assert.equal(r.ranking[0].id,'post-a');
 const longer=await store.read(scope,30);assert.equal(longer.metrics.length,3);assert.equal(longer.published_count,2);assert.equal(longer.ranking[0].id,'post-old');await assert.rejects(store.read({userId:'owner-a',brandId:'brand-b'},7),/scope_required/);
});
