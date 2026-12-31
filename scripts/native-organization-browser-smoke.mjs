// Opt-in actual Chromium QA. No production URL, real data, login or payment.
// LC_ORG_QA_WEB_ROOT must be the explicitly local QA Flutter build.
import test from 'node:test';import assert from 'node:assert/strict';
import {readFileSync,existsSync,mkdirSync} from 'node:fs';import path from 'node:path';
import {createRequire} from 'node:module';const require=createRequire(import.meta.url);
const root=process.env.LC_ORG_QA_WEB_ROOT,playwright=process.env.LC_ORG_QA_PLAYWRIGHT_MODULE;
if(!root||!playwright)test('local browser QA requires explicit local build and Chromium module',{skip:true},()=>{});
else test('actual Chromium installable organization shell, offline deep link and private cache policy',async t=>{
 assert.ok(path.isAbsolute(root)&&existsSync(path.join(root,'main.dart.js')));assert.ok(readFileSync(path.join(root,'main.dart.js'),'utf8').includes("127.0.0.1:8797"),"local QA build required");
 const {chromium}=await import(playwright),express=require('express'),app=express(),origin='http://127.0.0.1:8797',requests=[];
 app.use((req,res,next)=>{assert.ok(req.headers.host==='127.0.0.1:8797');requests.push(req.path);res.setHeader('Cache-Control','no-store');res.setHeader('Referrer-Policy','no-referrer');next();});
 app.get('/api/public/plans',(_q,r)=>r.json({plans:[{slug:'pro',name:'Pro QA',tagline:'Fixture',price_cents:9900,interval:'monthly',billing_type:'subscription',features:['Atendimento','Vitrine'],is_active:true,limits:{}}]}));
 app.get('/api/public/platform-status',(_q,r)=>r.json({status:{maintenance_mode:false,signup_enabled:true,public_signup:true}}));
 app.get('/api/public/native-signup/availability',(_q,r)=>r.json({mode:'test',enabled:false}));
 app.get('/api/public/native-brand-onboarding/availability',(_q,r)=>r.json({enabled:false}));
 app.use('/api',(_q,r)=>r.status(401).json({error:'qa_no_real_session'}));
 app.use(express.static(root,{index:false,redirect:false,dotfiles:'deny'}));
 const shell=new Set(JSON.parse(readFileSync(new URL('../src/routes/nativeFlutterWeb.ts',import.meta.url),'utf8').match(/const shellRoutes=new Set\((\[[^\n]+\])\);/)[1]));
 app.get('*',(q,r)=>shell.has(q.path)?r.sendFile(path.join(root,'index.html')):r.status(404).end());
 const server=app.listen(8797,'127.0.0.1');await new Promise((resolve,reject)=>{server.once('listening',resolve);server.once('error',reject);});
 t.after(()=>new Promise(resolve=>server.close(resolve)));
 const browser=await chromium.launch({executablePath:process.env.LC_CHROMIUM||'/usr/bin/chromium',headless:true,args:['--no-sandbox','--disable-dev-shm-usage','--disable-background-networking']});t.after(()=>browser.close());
 const context=await browser.newContext({viewport:{width:1280,height:900},serviceWorkers:'allow'});
 const blocked=[];await context.route('**/*',async route=>{const u=new URL(route.request().url());if(u.origin===origin||u.protocol==='data:'||u.protocol==='blob:')return route.continue();blocked.push(u.origin);return route.abort();});
 const page=await context.newPage();const errors=[];page.on('pageerror',e=>errors.push(e.message));
 const loaded=async p=>{const response=await page.goto(origin+p,{waitUntil:'load',timeout:30000});assert.equal(response.status(),200,p);await page.waitForFunction(()=>!document.querySelector('#lc-entry-preview')&&!!document.querySelector('flt-glass-pane'),{},{timeout:45000});};
 await loaded('/inicio');
 await page.evaluate(async()=>{await navigator.serviceWorker.ready;});
 if(!await page.evaluate(()=>!!navigator.serviceWorker.controller))await loaded('/inicio');
 await page.waitForFunction(()=>!!navigator.serviceWorker.controller,{},{timeout:20000});
 const manifest=await page.evaluate(async()=>await(await fetch('/manifest.json')).json());assert.equal(manifest.display,'standalone');assert.ok(manifest.icons.length>=2);
 await loaded('/brand-onboarding');
 const dir=process.env.LC_ORG_BROWSER_CAPTURES;if(dir){mkdirSync(dir,{recursive:true});await page.screenshot({path:path.join(dir,'actual-browser-onboarding.png')});}
 await loaded('/cadastro?plano=pro');await page.waitForTimeout(500);
 if(dir)await page.screenshot({path:path.join(dir,'actual-browser-signup.png')});
 await loaded('/agente');await page.waitForTimeout(500);
 assert.ok(page.url().startsWith(origin));assert.ok(page.url().includes('/login')||page.url().includes('/agente'));
 const cached=await page.evaluate(async()=>{const keys=await caches.keys();return (await Promise.all(keys.map(async k=>(await(await caches.open(k)).keys()).map(r=>r.url)))).flat();});
 assert.ok(cached.some(u=>u.endsWith('/index.html')));assert.ok(cached.some(u=>u.endsWith('/main.dart.js')));assert.ok(!cached.some(u=>new URL(u).pathname.startsWith('/api/')||new URL(u).search));
 // Browser itself is offline: a newly added internal route receives only generic shell,
 // never an authenticated API result. No route claims a live session.
 await context.setOffline(true);await loaded('/video-studio');assert.ok(page.url().startsWith(origin));
 if(dir)await page.screenshot({path:path.join(dir,'actual-browser-offline-new-route.png')});
 await context.setOffline(false);
 assert.equal(errors.length,0,errors.join('\n'));assert.ok(requests.includes('/api/public/plans'));assert.ok(!requests.some(r=>/checkout\/start|signup\/start|publish|\/send$/.test(r)));
 console.log('actual Chromium shell caches',cached.length,'same-origin resources; blocked external origins',new Set(blocked).size);
});
