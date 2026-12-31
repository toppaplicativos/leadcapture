import {test} from 'node:test';
import assert from 'node:assert/strict';
import {createRecoveryGateway} from '../serverless/recovery-gateway.mjs';
const api='https://app.invalid';
const edge='https://abcdefghijklmnopqrst.supabase.co';
const allowed='https://pwa.invalid';
const fakeKey='sb_publishable_SYNTHETIC_TEST_ONLY';
const token='Bearer fake.session.signature';
function fixture(upstream){
 const calls=[];
 const handle=createRecoveryGateway({enabled:true,edgeOrigin:edge,publishableKey:fakeKey,allowedOrigins:[allowed],
 fetchImpl:async(url,init)=>{calls.push({url:String(url),init});return upstream?upstream(url,init):new Response('{"success":true}',{headers:{'content-type':'application/json','set-cookie':'private=should-not-forward'}});}});
 return {handle,calls};
}
function req(path,{headers,method='GET',body}={}){return new Request(api+path,{method,body,headers});}
test('disabled by default, no networking',async()=>{
 let calls=0;let h=createRecoveryGateway({fetchImpl:()=>calls++});
 assert.equal((await h(req('/api/public/plans'))).status,503);assert.equal(calls,0);
});
test('rejects arbitrary origin or privileged API keys before I/O',()=>{
 for(const edgeOrigin of ['https://evil.invalid','https://abcdefghijklmnopqrst.supabase.co/path','https://abcdefghijklmnopqrst.supabase.co:8443','https://example@abcdefghijklmnopqrst.supabase.co'])
 assert.throws(()=>createRecoveryGateway({enabled:true,edgeOrigin,publishableKey:fakeKey}));
 assert.throws(()=>createRecoveryGateway({enabled:true,edgeOrigin:edge,publishableKey:'sb_secret_fake'}));
});
test('public plans preserve existing path, use only configured public key',async()=>{
 const {handle,calls}=fixture();const r=await handle(req('/api/public/plans'));
 assert.equal(r.status,200);assert.equal(calls[0].url,edge+'/functions/v1/leadcapture-recovery/api/public/plans');
 assert.equal(calls[0].init.headers.get('apikey'),fakeKey);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal(r.headers.get('set-cookie'),null);
});
test('strict origin allowlist, native without origin permitted',async()=>{
 const {handle,calls}=fixture();
 assert.equal((await handle(req('/api/public/plans',{headers:{origin:'https://evil.invalid'}}))).status,403);
 assert.equal(calls.length,0);
 const r=await handle(req('/api/public/plans',{headers:{origin:allowed}}));
 assert.equal(r.headers.get('access-control-allow-origin'),allowed);
});
test('preflight does not invoke Edge; reject unapproved verbs or headers',async()=>{
 const {handle,calls}=fixture();const extra={'origin':allowed,'access-control-request-method':'POST','access-control-request-headers':'authorization, x-brand-id, content-type'};
 assert.equal((await handle(req('/api/customers/search',{method:'OPTIONS',headers:extra}))).status,204);
 assert.equal((await handle(req('/api/customers/search',{method:'OPTIONS',headers:{...extra,'access-control-request-method':'DELETE'}}))).status,403);
 assert.equal((await handle(req('/api/customers/search',{method:'OPTIONS',headers:{...extra,'access-control-request-headers':'cookie'}}))).status,403);
 assert.equal(calls.length,0);
});
test('login bounded and forwarded with no cookies, arbitrary headers or client API key',async()=>{
 const {handle,calls}=fixture();const body=JSON.stringify({email:' owner@invalid ',password:'SYNTHETIC  '});
 const r=await handle(req('/api/auth/login',{method:'POST',body,headers:{'content-type':'application/json','cookie':'do-not-forward','apikey':'bad','x-forwarded-for':'1.2.3.4'}}));
 assert.equal(r.status,200);const {init,url}=calls[0];assert.equal(url,edge+'/functions/v1/leadcapture-recovery/api/auth/login');
 assert.equal(init.redirect,'manual');assert.equal(init.headers.get('apikey'),fakeKey);
 assert.equal(init.headers.get('cookie'),null);assert.equal(init.headers.get('x-forwarded-for'),null);
 assert.deepEqual(JSON.parse(init.body),{email:'owner@invalid',password:'SYNTHETIC  '});
});
test('reject malformed or oversized login and credentials in query',async()=>{
 const {handle,calls}=fixture();
 for(const body of ['bad',JSON.stringify({email:'a@b',password:'x'.repeat(100)}),JSON.stringify({email:'a@b',password:'x',role:'admin'}),JSON.stringify({email:'a@b',password:'x'.repeat(9000)})])
 assert.equal((await handle(req('/api/auth/login',{method:'POST',body,headers:{'content-type':'application/json'}}))).status,400);
 assert.equal((await handle(req('/api/auth/login?email=a',{method:'POST',body:'{}',headers:{'content-type':'application/json'}}))).status,404);
 assert.equal(calls.length,0);
});
test('auth required; brand header required on CRM and entitlements',async()=>{
 const {handle,calls}=fixture();
 assert.equal((await handle(req('/api/auth/me'))).status,401);
 assert.equal((await handle(req('/api/customers/search',{method:'POST',headers:{authorization:token}}))).status,403);
 assert.equal((await handle(req('/api/auth/me',{headers:{authorization:token,'x-brand-id':'brand-A'}}))).status,403);
 assert.equal(calls.length,0);
});
test('two brands forwarded per request without a shared active brand',async()=>{
 const {handle,calls}=fixture();
 for(const brand of ['brand-A','brand-B']){
 const r=await handle(req('/api/customers/search',{method:'POST',headers:{authorization:token,'x-brand-id':brand,'content-type':'application/json'},body:JSON.stringify({page:'2',limit:'50',search:'synthetic-marker-77@example.invalid',tags:'private-qa-tag'})}));
 assert.equal(r.status,200);
 }
 assert.equal(calls[0].init.headers.get('x-brand-id'),'brand-A');
 assert.equal(calls[1].init.headers.get('x-brand-id'),'brand-B');
 assert.equal(calls[0].url,edge+'/functions/v1/leadcapture-recovery/api/customers/search');
 assert.deepEqual(JSON.parse(calls[0].init.body),{page:'2',limit:'50',search:'synthetic-marker-77@example.invalid',tags:'private-qa-tag'});
});
test('private search rejects URL parameters, malformed, oversized and unexpected filters',async()=>{
 const {handle,calls}=fixture(),headers={authorization:token,'x-brand-id':'brand-A','content-type':'application/json'};
 const marker='private-qa-marker-77@example.invalid';
 for(const path of ['/api/customers?page=1&limit=50&search='+marker,'/api/customers/search?tags='+marker]){
  const rejected=await handle(req(path,{method:'POST',headers,body:'{}'}));
  assert.equal(rejected.status,404);assert.equal((await rejected.text()).includes(marker),false);
 }
 const valid={page:'1',limit:'50'};
 for(const body of ['bad','[]',JSON.stringify({page:'1'}),...[
  {page:'0'},{limit:'1000'},{owner:marker},{minRating:'9'},{hasWhatsapp:'maybe'},{tags:['private']},{search:'x'.repeat(501)},{search:'\n'+marker},{search:'x'.repeat(9000)}
 ].map(x=>JSON.stringify({...valid,...x}))]){
  const rejected=await handle(req('/api/customers/search',{method:'POST',headers,body}));
  assert.equal(rejected.status,400);assert.equal((await rejected.text()).includes(marker),false);
 }
 assert.equal((await handle(req('/api/customers/search',{method:'POST',headers:{...headers,'content-type':'text/plain'},body:'{}'}))).status,415);
 assert.equal((await handle(req('/api/customers/search',{headers}))).status,405);
 assert.equal(calls.length,0);
});
test('exclude all routes outside the read-only first-use slice',async()=>{
 const {handle,calls}=fixture();const auth={authorization:token,'x-brand-id':'brand-A'};
 for(const path of ['/api/customers/bulk-delete','/api/customers/bulk-update','/api/customers/stats','/api/whatsapp-native/send','/api/orders-native','/api/admin-agent/chat','/api/storefront-native/public/stores/shop/catalog','/api/customers/a%2fb','/api/customers/../campaigns','/api/brands/brand-A/activate'])
 assert.equal((await handle(req(path,{headers:auth}))).status,404);
 assert.equal((await handle(req('/api/customers/search',{method:'PUT',headers:auth,body:'{}'}))).status,405);
 assert.equal(calls.length,0);
});
test('exact UUID detail route only',async()=>{
 const {handle,calls}=fixture();const path='/api/customers/00000000-0000-0000-0000-000000000001';
 assert.equal((await handle(req(path,{headers:{authorization:token,'x-brand-id':'brand-A'}}))).status,200);
 assert.equal(calls[0].url,edge+'/functions/v1/leadcapture-recovery'+path);
});
test('does not follow redirects or leak upstream errors',async()=>{
 const {handle,calls}=fixture(()=>new Response(null,{status:302,headers:{location:'https://evil.invalid'}}));
 const r=await handle(req('/api/auth/me',{headers:{authorization:token}}));
 assert.equal(r.status,502);assert.equal(calls.length,1);assert.equal(r.headers.get('location'),null);
 const r2=await fixture(()=>new Response('secret database error',{status:500})).handle(req('/api/auth/me',{headers:{authorization:token}}));
 assert.equal(r2.status,503);assert.equal((await r2.json()).error,'recovery_backend_unavailable');
});
test('reject non-JSON, keep rate-limit semantics without cookies',async()=>{
 const a=await fixture(()=>new Response('<html>fake</html>',{status:200})).handle(req('/api/auth/me',{headers:{authorization:token}}));assert.equal(a.status,502);
 const b=await fixture(()=>new Response('{"error":"rate_limited"}',{status:429,headers:{'content-type':'application/json','retry-after':'30','set-cookie':'secret=1'}})).handle(req('/api/auth/me',{headers:{authorization:token}}));
 assert.equal(b.status,429);assert.equal(b.headers.get('retry-after'),'30');assert.equal(b.headers.get('set-cookie'),null);
});

test('logout accepts only the presented opaque bearer; no body, brand, query or redirect',async()=>{
 const {handle,calls}=fixture();const auth={authorization:'Bearer '+'a'.repeat(64)};
 for(const headers of [{},{authorization:token}])assert.equal((await handle(req('/api/auth/logout',{method:'POST',headers}))).status,401);
 assert.equal((await handle(req('/api/auth/logout',{method:'GET',headers:auth}))).status,405);
 assert.equal((await handle(req('/api/auth/logout?token=other',{method:'POST',headers:auth}))).status,404);
 assert.equal((await handle(req('/api/auth/logout',{method:'POST',headers:{...auth,'x-brand-id':'other'}}))).status,403);
 assert.equal((await handle(req('/api/auth/logout',{method:'POST',headers:auth,body:'{}'}))).status,400);
 assert.equal(calls.length,0);
 const r=await handle(req('/api/auth/logout',{method:'POST',headers:auth}));assert.equal(r.status,200);
 assert.equal(calls[0].init.headers.get('authorization'),auth.authorization);
 assert.equal(calls[0].init.body,undefined);
 assert.equal(calls[0].init.redirect,'manual');
 assert.equal(r.headers.get('cache-control'),'no-store');
});
