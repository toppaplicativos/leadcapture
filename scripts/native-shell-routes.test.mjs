import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import vm from 'node:vm';
test('PWA shell permits every migrated route and never caches API or credential traffic',async()=>{
 const callbacks={};const fetched=[],cached=[];
 const cache={match:async url=>{cached.push(url);return new Response('local shell');},put:async()=>{throw Error('unexpected cache write')}};
 const self={location:{href:'https://qa.example.invalid/lc-shell-worker.js?v=fixture'},registration:{scope:'https://qa.example.invalid/'},addEventListener:(n,cb)=>callbacks[n]=cb};
 vm.runInNewContext(readFileSync(new URL('../apps/leadcapture_flutter/web/lc-shell-worker.js',import.meta.url),'utf8'),{self,URL,Response,caches:{open:async()=>cache},fetch:async r=>{fetched.push(r.url);throw Error('offline')}});
 for(const route of ['login','radar-login','busca','campanhas','automacoes','fluxos','afiliados','configuracoes','galeria','privacidade','privacidade/solicitacoes','notificacoes','produtos','vitrine/aurora']){
  let promise;callbacks.fetch({request:{url:'https://qa.example.invalid/'+route,method:'GET',mode:'navigate',headers:new Headers()},respondWith:x=>promise=x});
  assert.ok(promise,route);assert.equal(await (await promise).text(),'local shell');
 }
 for(const request of [
  {url:'https://qa.example.invalid/api/gallery-native/preview/private:fixture',method:'GET',mode:'cors',headers:new Headers({Authorization:'Bearer fixture'})},
  {url:'https://qa.example.invalid/api/affiliates-native',method:'GET',mode:'navigate',headers:new Headers()},
  {url:'https://qa.example.invalid/functions/v1/radar-pilot/radar-login',method:'POST',mode:'cors',headers:new Headers()},
  {url:'https://qa.example.invalid/busca',method:'GET',mode:'navigate',headers:new Headers({Authorization:'Bearer fixture'})},
  {url:'https://other.example.invalid/radar-login',method:'GET',mode:'navigate',headers:new Headers()},
  {url:'https://qa.example.invalid/radar-login?token=fixture',method:'GET',mode:'navigate',headers:new Headers()}
 ]){let intercepted=false;callbacks.fetch({request,respondWith:()=>intercepted=true});assert.equal(intercepted,false);}
 assert.ok(cached.every(x=>x==='https://qa.example.invalid/index.html'));assert.equal(fetched.length,14);
});
