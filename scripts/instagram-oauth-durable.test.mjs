import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={},extra={}){
 const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,URL,URLSearchParams,AbortSignal,TextDecoder,fetch,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p),...extra});return exports;
}
const version=load('../src/services/metaGraphVersion.ts'),intent=load('../src/services/instagramOAuthIntent.ts'),exchange=load('../src/services/instagramOAuthExchange.ts',{'./metaGraphVersion':version,'./instagramOAuthIntent':intent});
const s={userId:'owner-a',brandId:'brand-a',appId:'123456789',redirectUri:'https://qa.example.invalid/api/meta/oauth/callback'};
const p={accountId:'17840123456789012',username:'qa_profile',name:'QA',picture:'',followers:2,follows:1,media:0,biography:'',website:'',accessToken:'fixture-token',expiresIn:5184000};
async function fixture(t){
 const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE users(id text primary key,is_active boolean);
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 INSERT INTO users VALUES('owner-a',true),('owner-b',true);
 INSERT INTO brand_units VALUES('brand-a','owner-a','active'),('brand-b','owner-b','active'),('brand-c','owner-a','active');
 CREATE TABLE instagram_connections(id text primary key,brand_id text unique,user_id text,access_token text,account_id text,app_id text,app_secret text,ig_user_id text,username text,name text,profile_picture_url text,followers_count int,follows_count int,media_count int,biography text,website text,token_expires_at timestamp,is_active boolean,updated_at timestamp);
 `);await pg.exec(readFileSync(new URL('../docs/migrations/instagram-oauth-durable.sql',import.meta.url),'utf8'));await pg.exec(readFileSync(new URL('../docs/migrations/instagram-oauth-launch.sql',import.meta.url),'utf8'));
 const db={query:async(sql,args=[])=>{let k=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++k)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}, {affectedRows:r.affectedRows}];},release(){}};
 const pool={getConnection:async()=>({...db})},store=new intent.InstagramOAuthIntentStore(pool),scoped=()=>pg.exec("INSERT INTO instagram_oauth_pilot_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true),('owner-a','brand-c',true)");
 const q=async(sql,args=[])=> (await pg.query(sql,args)).rows;
 return {pg,pool,store,scoped,q};
}
test('shared supported Graph versions; retiring v21 never selected; OAuth exchange endpoints remain unversioned',()=>{
 assert.equal(version.metaGraphVersion(''),'v23.0');for(const v of ['v23.0','v24.0','v25.0','v26.0'])assert.equal(version.metaGraphVersion(v),v);
 for(const v of ['v21.0','https://evil.invalid','v99.0','v23.0/me'])assert.throws(()=>version.metaGraphVersion(v),/unsupported/);
 for(const f of ['../src/routes/metaOAuth.ts','../src/routes/instagram.ts','../src/services/instagram.ts','../src/routes/facebook.ts','../src/services/facebook.ts','../src/services/metaAppCredentials.ts'])assert.ok(!readFileSync(new URL(f,import.meta.url),'utf8').includes('graph.instagram.com/v21.0')&&!readFileSync(new URL(f,import.meta.url),'utf8').includes('graph.facebook.com/v21.0'));
});
test('pilot defaults off; owner, brand and callback config validated; no raw state or browser nonce saved',async t=>{
 const {store,scoped,q}=await fixture(t);
 await assert.rejects(store.issue(s),/oauth_scope_unavailable/);await scoped();
 await assert.rejects(store.issue({...s,brandId:'brand-b'}),/oauth_scope_unavailable/);
 await assert.rejects(store.issue({...s,redirectUri:'http://qa.example.invalid/api/meta/oauth/callback'}),/oauth_config_invalid/);
 const issued=await store.issue(s);assert.match(issued.state,/^[0-9a-f]{64}$/);assert.match(issued.browser,/^[0-9a-f]{64}$/);
 const raw=JSON.stringify(await q('SELECT * FROM instagram_oauth_intents'));assert.ok(!raw.includes(issued.state)&&!raw.includes(issued.browser));
});
test('independent instance consumes once, exact browser/app/redirect required; profile and connection atomically saved',async t=>{
 const {store,pool,scoped,q}=await fixture(t);await scoped();const a=await store.issue(s),other=new intent.InstagramOAuthIntentStore(pool);
 for(const attempt of [[a.state,'0'.repeat(64),s.appId,s.redirectUri],[a.state,a.browser,'999999',s.redirectUri],[a.state,a.browser,s.appId,'https://other.invalid/api/meta/oauth/callback']])await assert.rejects(other.claim(...attempt),/oauth_session_invalid/);
 const claim=await other.claim(a.state,a.browser,s.appId,s.redirectUri);await assert.rejects(store.claim(a.state,a.browser,s.appId,s.redirectUri),/oauth_session_invalid/);
 await other.complete(claim,p,'fixture-secret');
 assert.deepEqual(await q('SELECT brand_id,user_id,account_id,username,followers_count,is_active FROM instagram_connections'),[{brand_id:s.brandId,user_id:s.userId,account_id:p.accountId,username:p.username,followers_count:2,is_active:true}]);
 assert.deepEqual(await q('SELECT status FROM instagram_oauth_intents'),[{status:'completed'}]);await assert.rejects(other.complete(claim,p,'fixture-secret'),/oauth_session_invalid/);
});
test('expired, superseded, revoked owner or pilot, and failed completion never overwrite a connection',async t=>{
 const {store,scoped,q,pg}=await fixture(t);await scoped();
 const a=await store.issue(s),old=await store.claim(a.state,a.browser,s.appId,s.redirectUri);
 const b=await store.issue(s);await assert.rejects(store.complete(old,p,'fixture-secret'),/oauth_session_invalid/);
 await pg.exec("UPDATE instagram_oauth_intents SET expires_at=now()-interval '1 second' WHERE status='pending'");
 await assert.rejects(store.claim(b.state,b.browser,s.appId,s.redirectUri),/oauth_session_invalid/);
 const c=await store.issue(s),claim=await store.claim(c.state,c.browser,s.appId,s.redirectUri);await pg.exec("UPDATE brand_units SET status='archived' WHERE id='brand-a'");
 await assert.rejects(store.complete(claim,p,'fixture-secret'),/oauth_scope_unavailable/);await store.fail(claim);
 assert.equal((await q('SELECT count(*)::int AS n FROM instagram_connections'))[0].n,0);
});
test('cross-brand account collision and same-brand replacement refused; reconnection same account updates only scoped record',async t=>{
 const {store,scoped,q}=await fixture(t);await scoped();
 async function connect(scope,profile){const a=await store.issue(scope);const c=await store.claim(a.state,a.browser,scope.appId,scope.redirectUri);return store.complete(c,profile,'fixture-secret');}
 await connect(s,p);await assert.rejects(connect({...s,userId:'owner-b',brandId:'brand-b'},p),/oauth_account_conflict/);
 await assert.rejects(connect(s,{...p,accountId:'17840123456789013'}),/oauth_account_conflict/);
 await connect(s,{...p,accessToken:'new-fixture-token',followers:10});
 assert.deepEqual(await q('SELECT brand_id,account_id,followers_count,access_token FROM instagram_connections'),[{brand_id:s.brandId,account_id:p.accountId,followers_count:10,access_token:'new-fixture-token'}]);
});
function provider(mode='ok'){
 const calls=[];
 const mock=async(url,init={})=>{
  calls.push({url:String(url),init});
  if(calls.length===1)return new Response('{"access_token":"short-fixture","user_id":17840123456789012}',{status:200});
  if(calls.length===2)return new Response(JSON.stringify(mode==='short-only'?{error:{message:'private token error'}}:{access_token:'long-fixture',expires_in:5184000}),{status:200});
  return new Response(JSON.stringify(mode==='profile-error'?{error:{message:'private profile error'}}:{user_id:mode==='wrong-id'?'17840123456789013':p.accountId,username:p.username,followers_count:2}),{status:200});
 };
 return {calls,mock};
}
test('only verified matching provider profile and actual long-lived token accepted; no redirect following',async()=>{
 for(const mode of ['short-only','profile-error','wrong-id']){const {mock}=provider(mode);await assert.rejects(exchange.exchangeInstagramOAuth({...s,appSecret:'fixture-secret',code:'fixture-code'},mock),/oauth_/);}
 const {mock,calls}=provider();const result=await exchange.exchangeInstagramOAuth({...s,appSecret:'fixture-secret',code:'fixture-code'},mock);
 assert.equal(result.accountId,p.accountId);assert.equal(result.accessToken,'long-fixture');assert.equal(calls.length,3);
 assert.equal(calls[0].url,'https://api.instagram.com/oauth/access_token');assert.ok(calls[1].url.startsWith('https://graph.instagram.com/access_token?'));assert.ok(calls[2].url.startsWith('https://graph.instagram.com/v23.0/me?'));assert.ok(calls.every(c=>c.init.redirect==='error'));assert.equal(calls[2].init.headers.Authorization,'Bearer long-fixture');
});
test('actual Express callback behind two independently initialized route instances; cookie mismatch and replay never call Meta',async t=>{
 const {pool,scoped,q}=await fixture(t);await scoped();const express=require('express');
 const cfg={meta_app_id:s.appId,meta_app_secret:'fixture-secret'};
 process.env.LEADCAPTURE_INSTAGRAM_OAUTH_ENABLED='true';process.env.META_OAUTH_REDIRECT_URI=s.redirectUri;
 t.after(()=>{delete process.env.LEADCAPTURE_INSTAGRAM_OAUTH_ENABLED;delete process.env.META_OAUTH_REDIRECT_URI;});
 const {calls,mock}=provider();
 function app(){
  const auth=(req,res,next)=>{if(req.headers.authorization!=='Bearer owner-fixture')return res.sendStatus(401);req.user={userId:s.userId};next();};
  const route=load('../src/routes/metaOAuth.ts',{'../utils/logger':{logger:{warn(){}}},'../middleware/auth':{authMiddleware:auth},'../middleware/brandContext':{attachBrandContext:(req,res,next)=>{req.brandId=req.headers['x-brand-id'];next();}},'../services/settings':{settingsService:{getSetting:async k=>cfg[k]}},'../config/database':{getPool:()=>pool},'../services/instagramOAuthIntent':intent,'../services/instagramOAuthExchange':{exchangeInstagramOAuth:i=>exchange.exchangeInstagramOAuth(i,mock)}});
  const app=express();app.use('/api/meta/oauth',route.default);return app;
 }
 const servers=await Promise.all([app(),app()].map(a=>new Promise(resolve=>{const srv=a.listen(0,'127.0.0.1',()=>resolve(srv));})));
 t.after(()=>Promise.all(servers.map(srv=>new Promise(r=>srv.close(r)))));
 const [start,cb]=servers.map(x=>'http://127.0.0.1:'+x.address().port+'/api/meta/oauth');
 const r=await fetch(start+'/start',{headers:{authorization:'Bearer owner-fixture','x-brand-id':s.brandId}});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');
 const rawCookie=r.headers.get('set-cookie');for(const value of ['HttpOnly','Secure','SameSite=Lax','Path=/'])assert.ok(rawCookie.includes(value));
 const cookie=rawCookie.split(';')[0],url=new URL((await r.json()).url),state=url.searchParams.get('state');
 const path=cb+'/callback?state='+state+'&code=fixture-code';
 let res=await fetch(path,{redirect:'manual'});assert.equal(res.status,302);assert.ok(res.headers.get('location').includes('oauth_error'));assert.equal(calls.length,0);
 res=await fetch(path,{headers:{cookie},redirect:'manual'});assert.equal(res.status,302);assert.ok(res.headers.get('location').includes('oauth_success=true'));assert.equal(calls.length,3);
 res=await fetch(path,{headers:{cookie},redirect:'manual'});assert.ok(res.headers.get('location').includes('oauth_error'));assert.equal(calls.length,3);
 assert.deepEqual(await q('SELECT brand_id,account_id,username FROM instagram_connections'),[{brand_id:s.brandId,account_id:p.accountId,username:p.username}]);
 const location=res.headers.get('location');assert.ok(!location.includes('fixture-code')&&!location.includes('fixture-token')&&!location.includes(state));
});

test('database failure after writing connection rolls back token and profile as one unit; claimed state cannot be reused',async t=>{
 const {store,scoped,q,pg}=await fixture(t);await scoped();const a=await store.issue(s),c=await store.claim(a.state,a.browser,s.appId,s.redirectUri);
 await pg.exec("ALTER TABLE instagram_oauth_intents ADD CHECK (status<>'completed')");
 await assert.rejects(store.complete(c,p,'fixture-secret'));
 assert.equal((await q('SELECT count(*)::int AS n FROM instagram_connections'))[0].n,0);
 assert.deepEqual(await q('SELECT status FROM instagram_oauth_intents'),[{status:'claimed'}]);
 await assert.rejects(store.claim(a.state,a.browser,s.appId,s.redirectUri),/oauth_session_invalid/);
 await store.fail(c);assert.deepEqual(await q('SELECT status FROM instagram_oauth_intents'),[{status:'failed'}]);
});

test('browser ticket stored hashed, bound to owner/app/callback, one-use across instances',async t=>{
 const {store,pool,scoped,q,pg}=await fixture(t);await scoped();
 const ticket=await store.issueLaunch(s),second=new intent.InstagramOAuthIntentStore(pool);assert.match(ticket,/^[a-f0-9]{64}$/);
 const raw=JSON.stringify(await q('SELECT * FROM instagram_oauth_browser_launches'));assert.ok(!raw.includes(ticket));
 await assert.rejects(second.consumeLaunch(ticket,'999999',s.redirectUri),/oauth_session_invalid/);
 const first=await second.consumeLaunch(ticket,s.appId,s.redirectUri);assert.match(first.state,/^[a-f0-9]{64}$/);await assert.rejects(store.consumeLaunch(ticket,s.appId,s.redirectUri),/oauth_session_invalid/);
 const claimed=await store.claim(first.state,first.browser,s.appId,s.redirectUri);assert.equal(claimed.userId,s.userId);assert.equal(claimed.brandId,s.brandId);
 const old=await store.issueLaunch(s),newer=await store.issueLaunch(s);await assert.rejects(store.consumeLaunch(old,s.appId,s.redirectUri),/oauth_session_invalid/);
 await pg.exec("UPDATE instagram_oauth_browser_launches SET expires_at=now()-interval '1 second' WHERE status='pending'");await assert.rejects(store.consumeLaunch(newer,s.appId,s.redirectUri),/oauth_session_invalid/);
});
test('actual native browser launch route with fragment, CSP, secure browser cookie and one-use callback',async t=>{
 const {pool,scoped,q}=await fixture(t);await scoped();const express=require('express'),cfg={meta_app_id:s.appId,meta_app_secret:'fixture-secret'};
 process.env.LEADCAPTURE_INSTAGRAM_OAUTH_ENABLED='true';process.env.META_OAUTH_REDIRECT_URI=s.redirectUri;t.after(()=>{delete process.env.LEADCAPTURE_INSTAGRAM_OAUTH_ENABLED;delete process.env.META_OAUTH_REDIRECT_URI;});
 const {calls,mock}=provider(),route=load('../src/routes/metaOAuth.ts',{'../utils/logger':{logger:{warn(){}}},'../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer owner-fixture')return res.sendStatus(401);req.user={userId:s.userId};next();}},'../middleware/brandContext':{attachBrandContext:(req,res,next)=>{req.brandId=req.headers['x-brand-id'];next();}},'../services/settings':{settingsService:{getSetting:async k=>cfg[k]}},'../config/database':{getPool:()=>pool},'../services/instagramOAuthIntent':intent,'../services/instagramOAuthExchange':{exchangeInstagramOAuth:i=>exchange.exchangeInstagramOAuth(i,mock)}});
 const app=express();app.use(express.json());app.use('/api/meta/oauth',route.default);const srv=app.listen(0,'127.0.0.1');await new Promise(r=>srv.on('listening',r));t.after(()=>srv.close());const url='http://127.0.0.1:'+srv.address().port+'/api/meta/oauth';
 const prep=await fetch(url+'/launch/prepare',{method:'POST',headers:{authorization:'Bearer owner-fixture','x-brand-id':s.brandId}});assert.equal(prep.status,200);const j=await prep.json(),launch=new URL(j.launch_url);assert.equal(launch.origin,new URL(s.redirectUri).origin);assert.equal(launch.search,'');assert.ok(!j.launch_url.includes('owner-fixture'));
 const page=await fetch(url+'/launch');assert.equal(page.status,200);assert.ok(page.headers.get('content-security-policy').includes('frame-ancestors'));assert.ok((await page.text()).includes('history.replaceState'));
 const ticket=launch.hash.slice(1),consume=await fetch(url+'/launch/consume',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ticket})});assert.equal(consume.status,200);
 const c=consume.headers.get('set-cookie');assert.ok(c.includes('HttpOnly')&&c.includes('Secure'));const state=new URL((await consume.json()).url).searchParams.get('state');
 const dup=await fetch(url+'/launch/consume',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({ticket})});assert.equal(dup.status,403);
 const callback=await fetch(url+'/callback?state='+state+'&code=fixture-code',{headers:{cookie:c.split(';')[0]},redirect:'manual'});assert.ok(callback.headers.get('location').includes('oauth_success=true'));assert.equal(calls.length,3);assert.equal((await q('SELECT count(*)::int n FROM instagram_connections'))[0].n,1);
});
