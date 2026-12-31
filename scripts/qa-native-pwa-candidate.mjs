// Standalone local Chromium verification. This cannot prove installation or
// behavior on a physical Android/iPhone, nor certify the production domain.
import assert from 'node:assert/strict';
if(process.env.LEADCAPTURE_QA_COMMERCE!=='1')throw Error('Explicit local QA required');
const {default:puppeteer}=await import(process.env.LC_QA_PUPPETEER_MODULE||'puppeteer-core');
const chromium=process.env.LC_QA_CHROMIUM_MODULE?(await import(process.env.LC_QA_CHROMIUM_MODULE)).default:null;
const executablePath=chromium?await chromium.executablePath():process.env.LC_QA_CHROMIUM_EXECUTABLE;
if(!executablePath)throw Error('Local Chromium required');
const web='http://127.0.0.1:8796',api='http://127.0.0.1:8797';
const browser=await puppeteer.launch({executablePath,headless:chromium?'shell':true,args:chromium?[...chromium.args,'--enable-unsafe-swiftshader']:[]});
try{
 const p=await browser.newPage();await p.setViewport({width:390,height:844});
 await p.setRequestInterception(true);
 p.on('request',r=>{const u=r.url();if(u.startsWith(web+'/')||u.startsWith(api+'/')||u.startsWith('data:')||u.startsWith('blob:'))return r.continue();return r.abort()});
 await p.goto(web+'/login',{waitUntil:'domcontentloaded',timeout:30000});
 await p.waitForFunction(()=>document.querySelector('flt-glass-pane')&&!document.querySelector('#lc-entry-preview'),{timeout:30000});
 await p.evaluate(()=>navigator.serviceWorker.ready);
 await p.waitForFunction(()=>!!navigator.serviceWorker.controller,{timeout:30000});
 await p.waitForFunction(async()=>{const keys=await caches.keys();for(const k of keys){const c=await caches.open(k);if((await c.keys()).some(r=>r.url.includes('canvaskit.wasm')))return true}return false},{timeout:30000});
 const cdp=await p.createCDPSession(),manifest=await cdp.send('Page.getAppManifest'),errors=await cdp.send('Page.getInstallabilityErrors');
 assert.equal(JSON.parse(manifest.data).name,'LeadCapture');assert.equal(errors.installabilityErrors.length,0);
 const cached=await p.evaluate(async()=>{const list=[];for(const k of await caches.keys())for(const r of await (await caches.open(k)).keys())list.push(new URL(r.url).pathname);return list});
 assert.ok(cached.length>10);assert.ok(!cached.some(u=>u.startsWith('/api/')||u.includes('/checkout/')||u.startsWith('/uploads/')));
 await p.setOfflineMode(true);
 await p.goto(web+'/login',{waitUntil:'domcontentloaded',timeout:30000});
 await p.waitForFunction(()=>document.querySelector('flt-glass-pane')&&!document.querySelector('#lc-entry-preview'),{timeout:30000});
 await p.evaluate(()=>document.querySelector('flt-semantics-placeholder')?.click());
 await p.waitForFunction(()=>[...document.querySelectorAll('flt-semantics')].some(e=>(e.textContent||'').includes('Entrar')||(e.getAttribute('aria-label')||'').includes('Entrar')),{timeout:20000});
 console.log(JSON.stringify({installability:'chromium_ok',manifest:'LeadCapture',cached:cached.length,apiCacheEntries:0,offlineLoginShell:true,physicalInstallation:false}));
}finally{await browser.close()}
