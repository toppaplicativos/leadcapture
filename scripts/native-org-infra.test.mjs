import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import vm from 'node:vm';import crypto from 'node:crypto';import {createRequire} from 'node:module';import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');const pg=new PGlite();await pg.waitReady;
function load(file,modules={}){const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});assert.equal(r.diagnostics.length,0);vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const ai=load('../src/config/ai-models.ts');const algorithms=load('../src/config/ai-algorithms.ts',{'./ai-models':ai});
const seen=[];const db={getPool:()=>({getConnection:async()=>({query:async(sql,args=[])=>{seen.push({sql,args});let i=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++i)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];},release(){}})})};
const mod=load('../src/services/nativeOrgInfra.ts',{'../config/database':db,'../config/ai-models':ai,'../config/ai-algorithms':algorithms});
const svc=new mod.NativeOrgInfra();const scope={userId:'owner-a',brandId:'brand-a'},other={userId:'owner-a',brandId:'brand-b'};
await pg.exec(`
CREATE ROLE anon; CREATE ROLE authenticated;
CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,status text,name text);
CREATE TABLE storefront_stores(id text PRIMARY KEY,owner_user_id text,brand_id text,name text,slug text,status text);
CREATE TABLE storefront_domains(store_id text,domain text,is_primary boolean,verification_status text,updated_at timestamptz default now());
CREATE TABLE integrations(account_id text,provider text,is_active boolean,key_encrypted text,updated_at timestamptz default now());
CREATE TABLE ai_algorithms(function_key text PRIMARY KEY,modality text,provider text,model text,is_enabled boolean,coming_soon boolean,updated_at timestamptz default now());
CREATE TABLE master_settings(key text PRIMARY KEY,value jsonb);
INSERT INTO brand_units VALUES ('brand-a','owner-a','active','Aurora'),('brand-b','owner-a','active','Brisa'),('brand-x','owner-x','active','Outra'),('brand-s','owner-a','suspended','Suspensa');
INSERT INTO storefront_stores VALUES ('shop-a','owner-a','brand-a','Aurora','aurora','active'),('shop-b','owner-a','brand-b','Brisa','brisa','active'),('shop-x','owner-x','brand-a','mismatch','foreign','active'),('shop-z','owner-a','brand-a','old','old','archived');
INSERT INTO storefront_domains(store_id,domain,is_primary,verification_status) VALUES ('shop-a','aurora.example.com',true,'active'),('shop-b','foreign.example.com',false,'verified'),('shop-x','mistyped.example.com',false,'pending'),('shop-z','archive.example.com',true,'active');
INSERT INTO integrations(account_id,provider,is_active,key_encrypted) VALUES ('__global__','atlas',true,'FAKE_GLOBAL_ENCRYPTED'),('owner-a::brand-a','atlas',true,'FAKE_LOCAL_ATLAS'),('owner-a::brand-a','openai',true,'FAKE_LOCAL_OPENAI'),('owner-a::brand-b','gemini',true,'FAKE_OTHER_SECRET'),('owner-a','grok',true,'FAKE_USER_SECRET');
INSERT INTO ai_algorithms(function_key,modality,provider,model,is_enabled,coming_soon) VALUES ('text.router.default','text','atlas','google/gemini-2.5-flash-lite',true,false),('image.product.studio','image','atlas','google/gemini-3.1-flash-image',false,true),('unrelated.private','text','atlas','DO_NOT_RETURN',true,false);
INSERT INTO master_settings VALUES ('platform_tools','{"algorithms_v1_enabled":true}');
`);
await pg.exec(readFileSync(new URL('../docs/migrations/native-org-infra-drafts.sql',import.meta.url),'utf8'));
const domain={kind:'domain',store_id:'shop-a',domain:'nova.aurora.com',mode:'connect'};
const make=(draft,op)=>({confirm:true,operation_id:op.repeat(32),draft});
test('domain listing is exact owner+brand, active/draft only, no live claim or old DNS destination',async()=>{
 const res=await svc.domains(scope);
 assert.deepEqual(Array.from(res.stores,r=>r.id),['shop-a']);
 assert.deepEqual(Array.from(res.domains,r=>r.domain),['aurora.example.com']);
 assert.equal(res.domains[0].recorded_status,'active');
 assert.equal(res.dns_live_checked,false);assert.equal(res.registrar.purchase_allowed,false);assert.equal(res.native_activation_allowed,false);
 assert.ok(!JSON.stringify(res).includes('187.127.5.179'));
 await assert.rejects(svc.domains({userId:'owner-x',brandId:'brand-a'}),e=>e.code==='brand_not_found');
 await assert.rejects(svc.domains({userId:'owner-a',brandId:'brand-s'}),e=>e.code==='brand_not_found');
});
test('providers use exact global Atlas, no local/global fallback or credential material; known algorithm rows only',async()=>{
 const res=await svc.providers(scope),atlas=res.providers.find(x=>x.provider==='atlas');
 assert.equal(atlas.source,'global');assert.equal(atlas.credential_declared,true);assert.equal(atlas.live_checked,false);
 assert.equal(res.policy,'global');assert.equal(res.execution_allowed,false);assert.equal(res.algorithms.length,2);
 const openai=res.providers.find(x=>x.provider==='openai');const gemini=res.providers.find(x=>x.provider==='gemini'),grok=res.providers.find(x=>x.provider==='grok');
 assert.equal(openai.credential_declared,true);assert.equal(gemini.recorded,false);assert.equal(grok.recorded,false);
 assert.ok(!JSON.stringify(res).includes('FAKE_'));assert.ok(!JSON.stringify(res).includes('DO_NOT_RETURN'));
 assert.ok(seen.filter(x=>x.sql.includes('FROM integrations')).every(x=>!x.sql.includes('SELECT *')&&!x.sql.includes('config_json')));
 await pg.exec("DELETE FROM integrations WHERE account_id='__global__' AND provider='atlas'");
 const noGlobal=await svc.providers(scope);assert.equal(noGlobal.providers.find(x=>x.provider==='atlas').credential_declared,false);
 await pg.exec("UPDATE master_settings SET value='{\"algorithms_v1_enabled\":false}' WHERE key='platform_tools'");
 assert.equal((await svc.providers(scope)).policy,'legacy');
});
test('domain proposals safe validation, explicit brand pilot, exact store, duplicate replay, no changes to real domain rows',async()=>{
 delete process.env.NATIVE_ORG_INFRA_DRAFTS_ENABLED;
 assert.equal((await svc.domains(scope)).drafts_enabled,false);
 await assert.rejects(svc.saveDraft(scope,make(domain,'a')),e=>e.code==='pilot_disabled');
 process.env.NATIVE_ORG_INFRA_DRAFTS_ENABLED='true';
 await assert.rejects(svc.saveDraft(scope,make(domain,'a')),e=>e.code==='pilot_disabled');
 await pg.exec("INSERT INTO native_org_infra_pilot_brands VALUES ('owner-a','brand-a',true),('owner-a','brand-b',true)");
 for(const v of ['https://a.com','a.com/','','127.0.0.1','bad..com','a.local','-a.com'])assert.throws(()=>mod.validDomain(v),e=>e.code==='invalid_domain');
 await assert.rejects(svc.saveDraft(scope,make({...domain,store_id:'shop-b'},'b')),e=>e.code==='store_not_found');
 await assert.rejects(svc.saveDraft(scope,make({...domain,domain:'aurora.example.com'},'b')),e=>e.code==='domain_already_linked');
 const first=await svc.saveDraft(scope,make(domain,'a'));assert.equal(first.status,'draft');
 const replay=await svc.saveDraft(scope,make(domain,'a'));assert.equal(replay.id,first.id);
 await assert.rejects(svc.saveDraft(scope,make({...domain,domain:'changed.aurora.com'},'a')),e=>e.code==='operation_conflict');
 assert.equal((await svc.domains(scope)).drafts.length,1);
 assert.equal((await svc.domains(other)).drafts.length,0);
 await assert.rejects(svc.cancelDraft(other,first.id,{confirm:true}),e=>e.code==='draft_not_found');
 assert.equal((await svc.cancelDraft(scope,first.id,{confirm:true})).status,'cancelled');
 assert.equal((await svc.cancelDraft(scope,first.id,{confirm:true})).status,'cancelled');
 assert.equal((await pg.query('SELECT count(*)::int n FROM storefront_domains')).rows[0].n,4);
});
test('valid provider proposal is private, algorithm route unchanged; unrecognized model denied',async()=>{
 const draft={kind:'provider',category:'text',provider:'atlas',model:ai.AI_MODELS.text.atlas[0].id};
 await assert.rejects(svc.saveDraft(scope,make({...draft,model:'unknown'},'c')),e=>e.code==='invalid_model');
 const before=(await pg.query('SELECT function_key,provider,model FROM ai_algorithms ORDER BY function_key')).rows;
 const inserted=await svc.saveDraft(scope,make(draft,'c'));assert.equal(inserted.status,'draft');
 assert.equal((await svc.providers(scope)).drafts.length,1);
 assert.deepEqual((await pg.query('SELECT function_key,provider,model FROM ai_algorithms ORDER BY function_key')).rows,before);
 assert.equal((await pg.query('SELECT count(*)::int n FROM integrations')).rows[0].n,4);
});
test('DNS diagnostics exact linked domain and read-only, missing/retired target not inferred',async()=>{
 const hits=[],checks=new mod.NativeOrgInfra(db.getPool,{
   txt:async(host)=>{hits.push(['TXT',host]);return [['leadcapture-verification='+crypto.createHash('sha256').update(process.env.JWT_SECRET+':shop-a:aurora.example.com').digest('hex').slice(0,24)]];},
   a:async(host)=>{hits.push(['A',host]);return ['93.184.216.34'];},
   cname:async(host)=>{hits.push(['CNAME',host]);return ['catalog.example.com.'];},
 });
 const legacy=await pg.query("SELECT verification_status FROM storefront_domains WHERE domain='aurora.example.com'");
 await assert.rejects(checks.diagnoseDomain(scope,{store_id:'shop-a',domain:'aurora.example.com'}),e=>e.code==='diagnostic_disabled');
 process.env.NATIVE_ORG_DOMAIN_DIAGNOSTIC_ENABLED='true';
 process.env.JWT_SECRET='fixture-secret-qa-not-a-real-secret';
 process.env.NATIVE_ORG_DOMAIN_TARGET_TYPE='A';process.env.NATIVE_ORG_DOMAIN_TARGET_VALUE='187.127.5.179';
 const noTarget=await checks.diagnoseDomain(scope,{store_id:'shop-a',domain:'aurora.example.com'});
 assert.equal(noTarget.checks.txt,'matched');assert.equal(noTarget.checks.connection,'not_configured');assert.equal(hits.length,1);
 process.env.NATIVE_ORG_DOMAIN_TARGET_VALUE='93.184.216.34';
 const valid=await checks.diagnoseDomain(scope,{store_id:'shop-a',domain:'aurora.example.com'});
 assert.equal(valid.checks.txt,'matched');assert.equal(valid.checks.connection,'matched');assert.equal(valid.https,'not_checked');assert.equal(valid.mutation_performed,false);
 assert.equal(hits.length,3);
 await assert.rejects(checks.diagnoseDomain(scope,{store_id:'shop-b',domain:'foreign.example.com'}),e=>e.code==='store_not_found');
 await assert.rejects(checks.diagnoseDomain(scope,{store_id:'shop-a',domain:'unknown.example.com'}),e=>e.code==='domain_not_found');
 assert.equal(hits.length,3);
 const unchanged=await pg.query("SELECT verification_status FROM storefront_domains WHERE domain='aurora.example.com'");assert.deepEqual(unchanged.rows,legacy.rows);
 for(const k of ['NATIVE_ORG_DOMAIN_DIAGNOSTIC_ENABLED','JWT_SECRET','NATIVE_ORG_DOMAIN_TARGET_TYPE','NATIVE_ORG_DOMAIN_TARGET_VALUE'])delete process.env[k];
});
test('HTTP exact brand owner/source, no-store and no DNS/purchase/provider execution routes',async()=>{
 const express=require('express');const route=load('../src/routes/nativeOrgInfra.ts',{
  '../services/nativeOrgInfra':mod,'../middleware/auth':{authMiddleware:(_r,_s,n)=>n()},'../middleware/brandContext':{requireBrandContext:(r,_s,n)=>{r.brandId='brand-a';n()}},
  '../services/instanceOwnership':{resolveInstanceAuthScope:r=>({ownerUserId:'owner-a',actorUserId:r.headers['x-other']?'other':'owner-a',isAffiliate:r.headers['x-affiliate']==='yes'})},
  '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},'../config/identity':{isPlatformPrincipal:()=>false}
 }).default;const app=express();app.use(express.json());app.use('/api/org-infra-native',route);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 try {
  const base='http://127.0.0.1:'+server.address().port+'/api/org-infra-native',headers={'x-brand-id':'brand-a'};
  for(const hd of [{},{'x-brand-id':'brand-b'},{...headers,'x-affiliate':'yes'},{...headers,'x-other':'yes'}])assert.equal((await fetch(base+'/domains',{headers:hd})).status,403);
  const good=await fetch(base+'/domains',{headers});assert.equal(good.status,200);assert.equal(good.headers.get('cache-control'),'no-store');assert.equal((await good.json()).brand_id,'brand-a');
  for(const p of ['/register','/verify','/generate','/provider/test'])assert.equal((await fetch(base+p,{method:'POST',headers})).status,404);
 }finally{await new Promise(r=>server.close(r));}
});
test.after(async()=>{delete process.env.NATIVE_ORG_INFRA_DRAFTS_ENABLED;await pg.close();});
