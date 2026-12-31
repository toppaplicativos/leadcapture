import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import vm from 'node:vm';
test('PWA shell permits every migrated route and never caches API or credential traffic',async()=>{
 const callbacks={};const fetched=[],cached=[];
 const cache={match:async url=>{cached.push(url);return new Response('local shell');},put:async()=>{throw Error('unexpected cache write')}};
 const self={location:{href:'https://qa.example.invalid/lc-shell-worker.js?v=fixture'},registration:{scope:'https://qa.example.invalid/'},addEventListener:(n,cb)=>callbacks[n]=cb};
 vm.runInNewContext(readFileSync(new URL('../apps/leadcapture_flutter/web/lc-shell-worker.js',import.meta.url),'utf8'),{self,URL,Response,caches:{open:async()=>cache},fetch:async r=>{fetched.push(r.url);throw Error('offline')}});
 const legacy=Array.from(readFileSync(new URL('../frontend/src/routes/adminRoutes.tsx',import.meta.url),'utf8').matchAll(/<Route path="([^"]+)"/g),m=>m[1]);
 const extra=['/','/inicio','/lp','/login','/planos','/cadastro','/cadastro/sucesso','/brand-onboarding','/radar-login','/estoque/acessos','/loja/experiencia','/afiliados/gestao','/configuracoes/organizacao','/privacidade','/privacidade/solicitacoes','/privacy','/privacy/policy'];
 const publicStore=['/vitrine/aurora','/loja/aurora','/catalogo/aurora/produto/kit','/loja/aurora/checkout','/catalogo/aurora/historico','/vitrine/aurora/sacola','/vitrine/aurora/clube'];
 const routes=[...new Set([...legacy,...extra,...publicStore])];
 const registry=readFileSync(new URL('../apps/leadcapture_flutter/lib/src/workspace/organization_routes.dart',import.meta.url),'utf8');
 const server=readFileSync(new URL('../src/routes/nativeFlutterWeb.ts',import.meta.url),'utf8');
 for(const path of legacy){assert.ok(registry.includes("'"+path+"'"),'Flutter route '+path);assert.ok(server.includes('"'+path+'"'),'preview route '+path);}
 for(const path of routes){const route=path.slice(1);
  let promise;callbacks.fetch({request:{url:'https://qa.example.invalid/'+route,method:'GET',mode:'navigate',headers:new Headers()},respondWith:x=>promise=x});
  assert.ok(promise,route);assert.equal(await (await promise).text(),'local shell');
 }
 for(const request of [
  {url:'https://qa.example.invalid/api/gallery-native/preview/private:fixture',method:'GET',mode:'cors',headers:new Headers({Authorization:'Bearer fixture'})},
  {url:'https://qa.example.invalid/api/affiliates-native',method:'GET',mode:'navigate',headers:new Headers()},
  {url:'https://qa.example.invalid/functions/v1/radar-pilot/radar-login',method:'POST',mode:'cors',headers:new Headers()},
  {url:'https://qa.example.invalid/busca',method:'GET',mode:'navigate',headers:new Headers({Authorization:'Bearer fixture'})},
  {url:'https://other.example.invalid/radar-login',method:'GET',mode:'navigate',headers:new Headers()},
  {url:'https://qa.example.invalid/radar-login?token=fixture',method:'GET',mode:'navigate',headers:new Headers()},
  {url:'https://qa.example.invalid/cadastro/sucesso?session=cs_test_fixture',method:'GET',mode:'navigate',headers:new Headers()},
  {url:'https://qa.example.invalid/catalogo/aurora/checkout?email=private',method:'GET',mode:'navigate',headers:new Headers()}
 ]){let intercepted=false;callbacks.fetch({request,respondWith:()=>intercepted=true});assert.equal(intercepted,false);}
 assert.ok(cached.every(x=>x==='https://qa.example.invalid/index.html'));assert.equal(fetched.length,routes.length);
});

test('Flutter bootstrap pins renderer assets to the same-origin compiled bundle',()=>{
 const bootstrap=readFileSync(new URL('../apps/leadcapture_flutter/web/flutter_bootstrap.js',import.meta.url),'utf8');
 assert.match(bootstrap,/canvasKitBaseUrl:\s*new URL\("canvaskit\/", document\.baseURI\)\.href/);
});
