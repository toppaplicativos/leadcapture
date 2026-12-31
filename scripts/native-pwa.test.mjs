import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync,mkdtempSync,writeFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import path from 'node:path';
import http from 'node:http';
import vm from 'node:vm';
import {createRequire} from 'node:module';
const require=createRequire(import.meta.url),ts=require('typescript'),sharp=require('sharp'),express=require('express');
export function load(file,modules={}){
 const exports={};
 const code=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}}).outputText;
 vm.runInNewContext(code,{exports,URL,URLSearchParams,Buffer,process,require:p=>Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;
}
const storefront=load('../src/services/nativeStorefront.ts',{'../config/database':{},'./offerCatalog':{}});
const referral=load('../src/services/publicReferralQuery.ts');
const pwa=load('../src/services/nativePwa.ts',{'./nativeStorefront':storefront,'./publicReferralQuery':referral,'./nativeStoreSettings':{NativeStoreSettings:class{async publicAsset(){throw Error('fixture only');}}}});
const route=load('../src/routes/nativeFlutterWeb.ts',{'../services/nativeStorefront':storefront,'../services/nativePwa':pwa,'../services/publicReferralQuery':referral});
const template=readFileSync(new URL('../apps/leadcapture_flutter/web/index.html',import.meta.url),'utf8').replace('$FLUTTER_BASE_HREF','/');
const aurora={id:'qa-a',slug:'aurora',name:'Aurora Studio',description:'Cuidados e produtos',logo:null,cover:'/uploads/cover.jpg',primary:'#315443',open:true,pwa_enabled:true,pwa_title:'Instale a Aurora',pwa_subtitle:'Sua loja sempre à mão'};
const brisa={...aurora,id:'qa-b',slug:'aurora-brisa',name:'Brisa Studio',primary:'#65558C',cover:null};
const product={id:'pub-1',slug:'kit',name:'Kit QA <edição>',description:'Produto & cuidado',images:['/uploads/kit.jpg']};
const disabled={...aurora,id:'qa-c',slug:'sem-app',name:'Sem app',pwa_enabled:false};
const malicious={...aurora,id:'qa-d',slug:'escape',name:'"><script>alert(1)</script>',description:'<img src=x onerror=alert(1)>',primary:'javascript:alert(1)',logo:'https://untrusted.invalid/private/x.jpg'};
const readers=async(slug,productSlug)=>{
 const store=[aurora,brisa,disabled,malicious].find(s=>s.slug===slug)||(slug==='aurora-antiga'?aurora:null);
 if(!store||productSlug&&!(store===aurora&&productSlug==='kit'))return null;
 return {store,product:productSlug?product:null};
};
test('per store manifest stable id, independent names and exact scope; disabled store no install',()=>{
 const a=pwa.manifestFor(aurora),b=pwa.manifestFor(brisa);
 assert.notEqual(a.id,b.id);assert.equal(pwa.manifestFor({...aurora,slug:'renamed'}).id,a.id);
 assert.equal(a.scope,'/vitrine/aurora/');assert.equal(a.start_url,a.scope);
 assert.ok(!b.scope.startsWith(a.scope));
 assert.equal(a.shortcuts[1].url,'/vitrine/aurora/pedido');
 assert.equal(a.theme_color,'#315443');
 assert.equal(pwa.manifestFor(disabled),null);
 assert.ok(a.icons.every(i=>i.src.startsWith('/pwa-native/store/aurora/icons/')));
});
test('SSR escapes merchant HTML, canonical product and no private tracking/manifest',()=>{
 const html=pwa.renderStoreHtml(template,'https://preview.example.invalid',{store:aurora,product},'product');
 assert.ok(html.includes('<title>Kit QA &lt;edição&gt; · Aurora Studio</title>'));
 assert.ok(html.includes('https://preview.example.invalid/vitrine/aurora/produto/kit'));
 assert.ok(html.includes('og:image'));assert.ok(html.includes('LC_PUBLIC_BODY_BEGIN'));
 assert.ok(html.includes('lc-entry-preview'));assert.ok(html.includes('/pwa-native/store/aurora/manifest.webmanifest'));
 const escaped=pwa.renderStoreHtml(template,'https://preview.example.invalid',{store:malicious,product:null},'store');
 assert.ok(!escaped.includes('<script>alert(1)</script>'));assert.ok(!escaped.includes('<img src=x onerror='));
 assert.ok(!escaped.includes('javascript:alert(1)'));
 assert.ok(escaped.includes('&lt;script&gt;'));
 const tracking=pwa.renderStoreHtml(template,'https://preview.example.invalid',{store:aurora,product:null},'tracking');
 assert.ok(tracking.includes('noindex,nofollow'));assert.ok(!tracking.includes('lc-pwa-store'));assert.ok(!tracking.includes('rel="manifest"'));assert.ok(!tracking.includes('og:image'));
});
test('icon PNG dimensions, maskable safety, no remote image fetch and local active asset only',async()=>{
 let assetReads=0;
 const reader=async()=>{assetReads++;throw Error('not supplied');};
 const result=await pwa.renderPwaIcon({...aurora,logo:'https://external.invalid/logo.png'},192,false,reader);
 assert.equal(assetReads,0);
 const meta=await sharp(result).metadata();assert.equal(meta.width,192);assert.equal(meta.height,192);assert.equal(meta.format,'png');
 const bytes=await sharp({create:{width:80,height:40,channels:4,background:'#ffff00'}}).webp().toBuffer();
 const id='11111111-2222-3333-4444-555555555555';
 const icon=await pwa.renderPwaIcon({...aurora,logo:'/api/storefront-native/public/brand-assets/'+id},512,true,async(actual)=>{assert.equal(actual,id);assetReads++;return {bytes};});
 assert.equal(assetReads,1);const m=await sharp(icon).metadata();assert.equal(m.width,512);assert.equal(m.height,512);
 const raw=await sharp(icon).removeAlpha().raw().toBuffer();
 assert.deepEqual(Array.from(raw.subarray(0,3)),[49,84,67]);
 const center=(256*512+256)*3;assert.ok(raw[center]>200&&raw[center+1]>200);
});
test('preview Express host guard, canonical public pages, private routes, manifests, icon and cache policy',async()=>{
 const root=mkdtempSync(path.join(tmpdir(),'lc-pwa-test-'));
 for(const f of ['index.html','main.dart.js','flutter_bootstrap.js','lc-shell-worker.js','lc-install.js','lc-entry.css','manifest.json'])writeFileSync(path.join(root,f),f==='index.html'?template:'fixture');
 const app=express(),server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 const origin='http://127.0.0.1:'+server.address().port;
 try{
 app.use(route.createNativeFlutterWebRouter({root,origin,allowLocal:true,storeReader:readers,assetReader:async()=>{throw Error('no active logo')}}));
 app.get('/legacy',(_req,res)=>res.send('legacy unaffected'));
  const get=(url,options={})=>fetch(origin+url,{redirect:'manual',...options});
  const canonical=await get('/vitrine/aurora-antiga?ref=QA&secret=private');assert.equal(canonical.status,302);assert.equal(canonical.headers.get('location'),'/vitrine/aurora/?ref=QA');
  // Same exact store/product through alias, reload and no-JS shell.
  const referred=await get('/vitrine/aurora-antiga/produto/kit?ref=QA_42&cupom=QA10&secret=private');
  assert.equal(referred.status,302);const location=referred.headers.get('location');assert.equal(location,'/vitrine/aurora/produto/kit?ref=QA_42&cupom=QA10');
  const reload=await get(location);assert.equal(reload.status,200);const html=await reload.text();assert.ok(html.includes('href="/vitrine/aurora/?ref=QA_42&amp;cupom=QA10">Ver vitrine'));
  assert.ok(html.includes('rel="canonical" href="'+origin+'/vitrine/aurora/produto/kit"'));assert.ok(!html.includes('secret=private'));
  const bad=await get('/vitrine/aurora-antiga/produto/kit?ref=QA&ref=OTHER&cupom=QA10');assert.equal(bad.headers.get('location'),'/vitrine/aurora/produto/kit?ref_invalid=1');
  assert.ok((await (await get(bad.headers.get('location'))).text()).includes('href="/vitrine/aurora/?ref_invalid=1"'));
  const sibling=await get('/vitrine/aurora-brisa/');assert.ok(!(await sibling.text()).includes('QA_42'));
  const trackingReferral=await get('/vitrine/aurora-antiga/pedido?ref=QA_42');assert.equal(trackingReferral.headers.get('location'),'/vitrine/aurora/pedido');
  const rootPage=await get('/vitrine/aurora/');assert.equal(rootPage.status,200);assert.equal(rootPage.headers.get('cache-control'),'no-store');assert.equal(rootPage.headers.get('x-robots-tag'),'noindex, nofollow');
  assert.ok((await rootPage.text()).includes('Aurora Studio · Loja oficial'));
  const a=await get('/pwa-native/store/aurora/manifest.webmanifest');const b=await get('/pwa-native/store/aurora-brisa/manifest.webmanifest');
  assert.equal(a.status,200);assert.match(a.headers.get('content-type'),/application\/manifest\+json/);assert.notEqual((await a.json()).id,(await b.json()).id);assert.equal(a.headers.get('cache-control'),'no-store');
  const image=await get('/pwa-native/store/aurora/icons/512-maskable.png');assert.equal(image.status,200);assert.equal((await sharp(Buffer.from(await image.arrayBuffer())).metadata()).width,512);
  assert.equal((await get('/pwa-native/store/sem-app/manifest.webmanifest')).status,404);
  assert.equal((await get('/vitrine/aurora/produto/absent')).status,404);
  const tracking=await get('/vitrine/aurora/pedido');assert.equal(tracking.headers.get('referrer-policy'),'no-referrer');assert.ok(!(await tracking.text()).includes('rel="manifest"'));
  const shell=await get('/frete');assert.equal(shell.status,200);const instagram=await get('/instagram');assert.equal(instagram.status,200);assert.equal(instagram.headers.get('cache-control'),'no-store');
  const orgPaths=Array.from(readFileSync(new URL('../frontend/src/routes/adminRoutes.tsx',import.meta.url),'utf8').matchAll(/<Route path="([^"]+)"/g),m=>m[1]);
  for(const path of orgPaths){const r=await get(path);assert.equal(r.status,200,path);assert.equal(r.headers.get('cache-control'),'no-store',path);}
  for(const [from,to] of [
    ['/loja/aurora-antiga','/vitrine/aurora/'],
    ['/catalogo/aurora-antiga/produto/kit?ref=QA&secret=private','/vitrine/aurora/produto/kit?ref=QA'],
    ['/loja/aurora-antiga/checkout?ref=QA&email=private','/vitrine/aurora/checkout?ref=QA'],
    ['/catalogo/aurora-antiga/historico?ref=QA&phone=private','/vitrine/aurora/pedido#'],
    ['/loja/aurora-antiga/cart','/vitrine/aurora/sacola'],
    ['/catalogo/aurora-antiga/clube','/vitrine/aurora/clube']
  ]){const r=await get(from);assert.equal(r.status,302,from);assert.equal(r.headers.get('location'),to);}
  for(const path of ['/vitrine/aurora/sacola','/vitrine/aurora/checkout','/vitrine/aurora/clube']){const r=await get(path);assert.equal(r.status,200,path);const html=await r.text();assert.ok(html.includes('noindex,nofollow'));assert.ok(!html.includes('rel="manifest"'));}
  assert.equal((await get('/loja/aurora/unknown')).status,404);assert.equal((await get('/catalogo/aurora/produto/absent')).status,404);

  const index=await get('/index.html');assert.ok(!(await index.text()).includes('Aurora Studio'));
  assert.equal((await get('/unknown')).status,404);
  // Different Host never intercepts existing web app.
  const legacy=await new Promise((resolve,reject)=>{const req=http.get(origin+'/legacy',{headers:{Host:'other.example.invalid'}},res=>{let s='';res.on('data',x=>s+=x);res.on('end',()=>resolve(s));});req.on('error',reject);});assert.equal(legacy,'legacy unaffected');
 }finally{await new Promise(r=>server.close(r));rmSync(root,{recursive:true,force:true});}
});


