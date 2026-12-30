import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript'),express=require('express');
async function fixture(t){
 const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec(`
 CREATE TABLE affiliates(id text primary key,owner_user_id text,brand_id text,code text,coupon_code text,status text,display_name text,phone text);
 CREATE TABLE brand_units(id text primary key,user_id text,slug text,status text,whatsapp_phone text);
 CREATE TABLE storefront_stores(id text primary key,brand_id text,owner_user_id text,slug text,status text);
 CREATE TABLE storefront_domains(store_id text,domain text,is_primary boolean,verification_status text);
 INSERT INTO brand_units VALUES('a','oa','aurora','active',null),('b','ob','brisa','active',null),('c','oc','orphan','active',null),('d','od','disabled','archived',null);
 INSERT INTO storefront_stores VALUES('sa','a','oa','aurora','active'),('sb','b','ob','brisa','active'),('foreign','c','ob','wrong','active'),('sd','d','od','disabled','active');
 INSERT INTO affiliates VALUES('aa','oa','a','QA_42','QA10','active','QA',null),('ab','ob','b','BRISA','B10','active','Brisa',null),('ac','oc','c','ORPHAN','C10','active','Orphan',null),('ad','od','d','DISABLED','D10','active','Disabled',null),('off','ob','b','OFF','B10','inactive','Off',null);
 `);
 const query=async(sql,args=[])=>{let i=0;return (await pg.query(sql.replace(/\?/g,()=>'$'+(++i)),args)).rows;};
 let sync=0,clicks=[];
 class AffiliatesService{async ensureSchema(){}async syncAffiliateCoupon(){sync++;}async getOrCreateProgramConfig(){return {is_enabled:true,cookie_days:30};}async trackClick(x){clicks.push(x);}async resolvePublicWhatsAppContact(){return {phone:null};}}
 const domains={ensureSchema:async()=>{},isAllowedHost:async()=>true,listActiveByBrand:async()=>[]};
 const imports={'../services/affiliates':{AffiliatesService},'../config/database':{query,queryOne:async(sql,args)=>(await query(sql,args))[0]??null},'../services/affiliateTrackingDomains':{affiliateTrackingDomainsService:domains,normalizeTrackingHost:()=>''}};
 const mod={};const r=ts.transpileModule(readFileSync(new URL('../src/routes/publicAffiliate.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports:mod,URL,URLSearchParams,require:p=>p==='crypto'?crypto:imports[p]??require(p)});
 const app=express();app.use(express.json());app.use('/affiliate',mod.default);
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>new Promise(r=>server.close(r)));
 const base='http://127.0.0.1:'+server.address().port+'/affiliate/';
 const post=async(code)=>fetch(base+code,{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'});
 return {pg,post,get:code=>fetch(base+code+'/whatsapp'),sync:()=>sync,clicks};
}
test('code resolver forwards canonical exact store and referral; sibling has independent code; no fake fallback for orphan/disabled',async t=>{
 const {post,clicks,sync}=await fixture(t);
 const a=await post('qa_42');assert.equal(a.status,200);const x=await a.json();assert.equal(x.redirect_url,'/catalogo/aurora?ref=QA_42&cupom=QA10');assert.equal(x.store_slug,'aurora');
 const b=await post('BRISA');assert.equal(b.status,200);assert.equal((await b.json()).redirect_url,'/catalogo/brisa?ref=BRISA&cupom=B10');
 for(const code of ['ORPHAN','DISABLED','OFF','WRONG'])assert.equal((await post(code)).status,404);
 assert.equal(sync(),2);assert.deepEqual(clicks.map(c=>[c.ownerUserId,c.brandId,c.affiliateId]),[['oa','a','aa'],['ob','b','ab']]);
});
test('ambiguous active code or multiple eligible storefronts fail before click/coupon; contact cannot choose another brand',async t=>{
 const {pg,post,get,clicks,sync}=await fixture(t);
 await pg.exec("UPDATE affiliates SET code='QA_42' WHERE id='ab'");
 assert.equal((await post('QA_42')).status,409);assert.equal((await get('QA_42')).status,409);
 await pg.exec("UPDATE affiliates SET code='BRISA' WHERE id='ab'; UPDATE affiliates SET code='QA_42' WHERE id='ac'");
 assert.equal((await post('QA_42')).status,409); // orphan still makes a code-only link ambiguous
 await pg.exec("UPDATE affiliates SET code='ORPHAN' WHERE id='ac'; UPDATE affiliates SET code='QA_42' WHERE id='off'");
 assert.equal((await post('QA_42')).status,409); // a disabled old code must not point to a different affiliate
 await pg.exec("UPDATE affiliates SET code='OFF' WHERE id='off'; INSERT INTO storefront_stores VALUES('sa2','a','oa','aurora2','active')");
 assert.equal((await post('QA_42')).status,409);assert.equal(sync(),0);assert.equal(clicks.length,0);
});
test('verified primary hostname sends same code and coupon; malformed domain cannot redirect outside exact catalog',async t=>{
 const {pg,post}=await fixture(t);
 await pg.exec("INSERT INTO storefront_domains VALUES('sa','aurora.example.invalid',true,'verified')");
 let r=await post('QA_42');assert.equal((await r.json()).redirect_url,'https://aurora.example.invalid/?ref=QA_42&cupom=QA10');
 await pg.exec("UPDATE storefront_domains SET domain='evil.invalid/path?other=1'");
 r=await post('QA_42');assert.equal((await r.json()).redirect_url,'/catalogo/aurora?ref=QA_42&cupom=QA10');
});
