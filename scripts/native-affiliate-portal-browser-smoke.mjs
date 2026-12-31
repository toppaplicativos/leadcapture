// Opt-in actual Chromium; only isolated Flutter build and synthetic local data.
import test from 'node:test';import assert from 'node:assert/strict';
import {readFileSync,existsSync,mkdirSync} from 'node:fs';import path from 'node:path';import vm from 'node:vm';
import {createRequire} from 'node:module';const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const code=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}}).outputText;vm.runInNewContext(code,{exports,URL,URLSearchParams,Buffer,process,require:p=>Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const router=load('../src/routes/nativeFlutterWeb.ts',{'../services/nativeStorefront':{validSlug:s=>/^[a-z0-9-]+$/.test(s)},'../services/nativePwa':{},'../services/publicReferralQuery':{}});
test('affiliate route allowlist, independent manifest ID, exact program scope',()=>{
 for(const p of ['/central-afiliado','/central-afiliado/aurora','/central-afiliado/aurora/painel','/central-afiliado/aurora/painel/oportunidades','/central-afiliado/aurora/painel/onboarding/en1','/afiliado/QA-ref'])assert.ok(router.affiliatePath(p),p);
 for(const p of ['/central-afiliado/aurora/painel/invalid','/central-afiliado/aurora/painel/onboarding/en1/extra','/central-afiliado/aurora/other','/afiliado/a/b','/central-afiliado/%2e%2e'])assert.equal(router.affiliatePath(p),null,p);
 const a=router.affiliateManifest('aurora'),b=router.affiliateManifest('brisa');assert.notEqual(a.id,b.id);assert.equal(a.scope,'/central-afiliado/aurora/');assert.equal(a.start_url,a.scope+'painel');assert.ok(!b.scope.startsWith(a.scope));assert.equal(router.affiliateManifest(null).start_url,'/central-afiliado/');
 const global=router.affiliateManifest('~partners');assert.equal(global.scope,'/parceiros/');assert.equal(global.start_url,'/parceiros/painel');assert.notEqual(global.id,a.id);
 for(const p of ['/parceiros','/parceiros/entrar','/parceiros/painel','/parceiros/painel/mercado/program1','/parceiros/painel/onboarding/en1','/parceiros/painel/programa/aurora/painel/oportunidades'])assert.ok(router.partnersPath(p),p);
 assert.equal(router.partnersPath('/parceiros/painel/programa/aurora/painel/private'),false);
});
const root=process.env.LC_AFF_QA_WEB_ROOT,module=process.env.LC_AFF_QA_PLAYWRIGHT_MODULE;
if(!root||!module)test('browser QA requires explicit loopback build and Chromium',{skip:true},()=>{});
else test('actual Chromium affiliate PWA, sibling manifests, cold-route offline and no protected cache',async t=>{
 assert.ok(path.isAbsolute(root)&&existsSync(path.join(root,'main.dart.js')));
 assert.ok(readFileSync(path.join(root,'main.dart.js'),'utf8').includes("127.0.0.1:8797"));
 const {chromium}=await import(module),express=require('express'),app=express(),origin='http://127.0.0.1:8797',requests=[];
 app.use((q,r,n)=>{requests.push(q.path);r.setHeader('Cache-Control','no-store');n()});
 app.get('/api/affiliate-native/brand',(q,r)=>['aurora','brisa'].includes(q.query.slug)?r.json({brand:{name:q.query.slug==='aurora'?'Aurora QA':'Brisa QA',slug:q.query.slug},registration_available:true}):r.status(404).json({}));
 app.get('/api/public/plans',(_q,r)=>r.json({plans:[]}));
 app.use('/api',(_q,r)=>r.status(401).json({error:'fixture_no_live_session'}));
 app.use(router.createNativeFlutterWebRouter({root,origin,allowLocal:true,affiliateBrandReader:async slug=>['aurora','brisa'].includes(slug)}));
 const server=app.listen(8797,'127.0.0.1');await new Promise((r,j)=>{server.once('listening',r);server.once('error',j)});
 t.after(()=>new Promise(r=>server.close(r)));
 const browser=await chromium.launch({executablePath:process.env.LC_CHROMIUM||'/usr/bin/chromium',headless:true,args:['--no-sandbox','--disable-dev-shm-usage','--disable-background-networking']});t.after(()=>browser.close());
 const context=await browser.newContext({viewport:{width:1280,height:900},serviceWorkers:'allow'});
 const blocked=[];await context.route('**/*',async r=>{const u=new URL(r.request().url());if(u.origin===origin||['data:','blob:'].includes(u.protocol))return r.continue();blocked.push(u.origin);return r.abort()});
 const page=await context.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
 const loaded=async p=>{const r=await page.goto(origin+p,{waitUntil:'load',timeout:30000});assert.equal(r.status(),200,p);await page.waitForFunction(()=>!document.querySelector('#lc-entry-preview')&&!!document.querySelector('flt-glass-pane'),{},{timeout:45000});};
 await loaded('/central-afiliado/aurora/painel');
 await page.evaluate(async()=>{await navigator.serviceWorker.ready;});if(!await page.evaluate(()=>!!navigator.serviceWorker.controller))await loaded('/central-afiliado/aurora/painel');
 await page.waitForFunction(()=>!!navigator.serviceWorker.controller,{},{timeout:20000});
 assert.equal(await page.locator('meta[name="lc-pwa-affiliate"]').getAttribute('content'),'aurora');
 const a=await page.evaluate(async()=>await(await fetch('/pwa-native/affiliate/aurora/manifest.webmanifest')).json());
 const b=await page.evaluate(async()=>await(await fetch('/pwa-native/affiliate/brisa/manifest.webmanifest')).json());assert.notEqual(a.id,b.id);assert.equal(a.start_url,'/central-afiliado/aurora/painel');
 assert.equal(await page.evaluate(async()=> (await fetch('/pwa-native/affiliate/unknown/manifest.webmanifest')).status),404);
 const dir=process.env.LC_AFF_BROWSER_CAPTURES;if(dir){mkdirSync(dir,{recursive:true});await page.screenshot({path:path.join(dir,'affiliate-browser-login-desktop.png')});}
 await loaded('/parceiros');
 assert.equal(await page.locator('meta[name="lc-pwa-affiliate"]').getAttribute('content'),'~partners');
 const global=await page.evaluate(async()=>await(await fetch('/pwa-native/affiliate/~partners/manifest.webmanifest')).json());
 assert.equal(global.scope,'/parceiros/');assert.notEqual(global.id,a.id);
 if(dir)await page.screenshot({path:path.join(dir,'partners-browser-landing.png')});
 await loaded('/central-afiliado/brisa/painel');
 assert.equal(await page.locator('meta[name="lc-pwa-affiliate"]').getAttribute('content'),'brisa');
 const cached=await page.evaluate(async()=>{const keys=await caches.keys();return (await Promise.all(keys.map(async k=>(await(await caches.open(k)).keys()).map(r=>r.url)))).flat()});
 assert.ok(cached.some(u=>u.endsWith('/index.html')));assert.ok(cached.some(u=>u.endsWith('/main.dart.js')));assert.ok(!cached.some(u=>new URL(u).pathname.startsWith('/api/')||new URL(u).search||new URL(u).pathname.includes('/central-afiliado/')));
 await context.setOffline(true);await loaded('/central-afiliado/aurora/painel/oportunidades?tab=tarefas');
 if(dir)await page.screenshot({path:path.join(dir,'affiliate-browser-offline.png')});
 await loaded('/parceiros/painel/mercado');
 await context.setOffline(false);assert.equal(errors.length,0,errors.join('\n'));
 assert.ok(requests.includes('/api/affiliate-native/brand'));assert.ok(!requests.some(p=>p.endsWith('/login')||p.endsWith('/payouts')||p.endsWith('/send')));
 console.log('affiliate PWA cache',cached.length,'static resources, blocked external origins',new Set(blocked).size);
});
