import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createFrontDoor} from '../serverless/cloudflare-recovery-worker.mjs';
const origin='https://preview.invalid';
const api='https://pkgqdewqaonkzhzprpgq.supabase.co';
function fixture({enabled=false,upstream}={}){
 const calls=[],assets=[];
 const env={LC_RECOVERY_ENABLED:String(enabled),LC_EDGE_ORIGIN:api,LC_PUBLIC_KEY:'sb_publishable_SYNTHETIC_ONLY',LC_FRONTDOOR_ORIGINS:origin,ASSETS:{fetch:async req=>{
 assets.push(req);
 return new Response(req.url.endsWith('/index.html')?'SYNTHETIC Flutter shell':'asset',{headers:{'content-type':'text/html','cache-control':'public, max-age=86400','set-cookie':'irrelevant=sensitive'}});
 }}};
 const handle=createFrontDoor({fetchImpl:async(url,init)=>{calls.push({url:String(url),init});return upstream??new Response('{"success":true}',{headers:{'content-type':'application/json'}});}});
 return {env,calls,assets,handle:(path,init={},host=origin)=>handle(new Request(host+path,init),env)};
}
test('disabled gateway never queries Supabase and never falls back to HTML',async()=>{
 const {handle,calls,assets}=fixture();
 for(const p of ['/api','/api/public/plans','/api/customers?page=1&limit=50']){const r=await handle(p);assert.equal(r.status,503);assert.equal((await r.json()).error,'recovery_not_enabled');assert.equal(r.headers.get('cache-control'),'no-store');}
 assert.equal(assets.length,0);assert.equal(calls.length,0);
});
test('root and all approved internal paths serve same shell without credentials or queries',async()=>{
 const {handle,assets}=fixture();
 for(const p of ['/','/login','/leads','/campanhas','/privacidade/solicitacoes?from=private']){
 const r=await handle(p,{headers:{cookie:'not-forwarded',authorization:'Bearer synthetic'}});
 assert.equal(r.status,200);assert.equal(await r.text(),'SYNTHETIC Flutter shell');assert.equal(r.headers.get('cache-control'),'no-store');assert.match(r.headers.get('x-robots-tag'),/noindex/);assert.equal(r.headers.get('set-cookie'),null);}
 assert.ok(assets.every(r=>r.url===origin+'/index.html'&&!r.headers.has('cookie')&&!r.headers.has('authorization')));
});
test('storefront and old media fail explicitly while brand PWA remains unrecovered',async()=>{
 const {handle,assets,calls}=fixture();
 for(const p of ['/vitrine/loja','/vitrine/loja/produto/tattoo','/catalogo/a'])assert.equal((await handle(p)).status,503);
 for(const p of ['/uploads/images/test.jpg','/functions/v1/recovery','/rest/v1/users','/auth/v1','/serverless/recovery-gateway.mjs','/health'])assert.equal((await handle(p)).status,404);
 assert.equal(assets.length,0);assert.equal(calls.length,0);
});
test('shell is not a fallback for missing/unapproved assets, traversal or non-GET',async()=>{
 const {handle,assets}=fixture();
 for(const p of ['/missing.js','/foo','/.env','/api%2Fcustomers'])assert.ok([400,404].includes((await handle(p)).status));
 assert.equal((await handle('/login',{method:'POST',body:'x'})).status,405);
 assert.equal(assets.length,0);
});
test('service worker, manifest and boot scripts are not cached at the edge',async()=>{
 const {handle,assets}=fixture();
 for(const p of ['/lc-shell-worker.js?v=aaa','/manifest.json','/flutter_bootstrap.js','/main.dart.js'])assert.equal((await handle(p)).headers.get('cache-control'),'no-store');
 assert.equal(assets[0].url,origin+'/lc-shell-worker.js');
});
test('enabled only on exact allowlisted host and exact Supabase project',async()=>{
 const {handle,calls,env}=fixture({enabled:true});
 assert.equal((await handle('/api/public/plans',{},'https://untrusted.invalid')).status,503);
 env.LC_EDGE_ORIGIN='https://abcdefghijklmnopqrst.supabase.co';
 assert.equal((await handle('/api/public/plans')).status,503);assert.equal(calls.length,0);
 env.LC_EDGE_ORIGIN=api;
 const r=await handle('/api/public/plans');assert.equal(r.status,200);assert.equal(calls[0].url,api+'/functions/v1/leadcapture-recovery/api/public/plans');
});
test('brand header and auth preserved; private search body never becomes upstream URL',async()=>{
 const {handle,calls,assets}=fixture({enabled:true});
 const body=JSON.stringify({page:'1',limit:'50',search:'synthetic-privacy-qa@example.invalid',tags:'qa-only'});
 const r=await handle('/api/customers/search',{method:'POST',headers:{authorization:'Bearer fake.session.signature','x-brand-id':'brand-a',cookie:'private','content-type':'application/json'},body});
 assert.equal(r.status,200);const call=calls[0];assert.equal(call.url,api+'/functions/v1/leadcapture-recovery/api/customers/search');assert.equal(call.init.body,body);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal(call.init.headers.get('x-brand-id'),'brand-a');assert.equal(call.init.headers.get('cookie'),null);assert.equal(call.init.headers.get('apikey'),'sb_publishable_SYNTHETIC_ONLY');assert.equal(assets.length,0);
});
test('HEAD returns no HTML body and missing build fails closed',async()=>{
 const {handle,env}=fixture();
 const r=await handle('/login',{method:'HEAD'});assert.equal(r.status,200);assert.equal(await r.text(),'');
 env.ASSETS=undefined;assert.equal((await handle('/login')).status,503);
});
