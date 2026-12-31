// Isolated synthetic browser QA. Require the local runner and approved local
// Chromium tooling; never navigate to or send data to production.
import {writeFileSync,mkdirSync} from 'node:fs';
import path from 'node:path';
if(process.env.LEADCAPTURE_QA_COMMERCE!=='1')throw Error('Explicit isolated QA mode required');
const {default:puppeteer}=await import(process.env.LC_QA_PUPPETEER_MODULE||'puppeteer-core');
const chromium=process.env.LC_QA_CHROMIUM_MODULE?(await import(process.env.LC_QA_CHROMIUM_MODULE)).default:null;
const executablePath=chromium?await chromium.executablePath():process.env.LC_QA_CHROMIUM_EXECUTABLE;
if(!executablePath)throw Error('Provide a local Chromium executable or module');
const dir=path.resolve(process.env.LC_QA_OUTPUT||'qa-artifacts/commerce-journey'),api=process.env.LEADCAPTURE_QA_BASELINE==='1'?'http://127.0.0.1:8782':'http://127.0.0.1:8797',web='http://127.0.0.1:8796',wait=ms=>new Promise(r=>setTimeout(r,ms));
mkdirSync(dir,{recursive:true});
async function json(route,method='GET'){const result=await fetch(api+route,{method});if(!result.ok)throw Error('QA endpoint '+route+' '+result.status);return result.json();}
async function sem(p,label,{part=false}={}){
 const h=p.viewport().height,w=p.viewport().width;
 for(let k=0;k<22;k++){
  const r=await p.evaluate(({label,part})=>{
   const candidates=[...document.querySelectorAll('input[aria-label],textarea[aria-label],flt-semantics')].filter(e=>{const a=e.getAttribute('aria-label')||'',t=e.textContent||'';return a===label||t===label||(part&&(a.includes(label)||t.includes(label)));}).map(e=>({e,r:e.getBoundingClientRect()})).filter(x=>x.r.width>0&&x.r.height>0).sort((a,b)=>a.r.width*a.r.height-b.r.width*b.r.height);
   const x=candidates[0];return x?{x:x.r.x,y:x.r.y,w:x.r.width,h:x.r.height}:null;
  },{label,part});
  if(!r){await p.mouse.move(w*.4,h*.65);await p.mouse.wheel({deltaY:380});await wait(320);continue;}
  if(r.y<65||r.y+r.h>h-5){await p.mouse.move(Math.min(w-10,Math.max(20,r.x+r.w/2)),h*.6);await p.mouse.wheel({deltaY:r.y<h*.5?r.y-h*.35:r.y+r.h-h*.68});await wait(320);continue;}
  await p.mouse.click(r.x+r.w/2,r.y+r.h/2);await wait(400);return;
 }
 throw Error('Unable to click '+label+' '+JSON.stringify(await p.evaluate(()=>[...document.querySelectorAll('flt-semantics,input[aria-label],textarea[aria-label]')].map(e=>[(e.textContent||'').slice(0,80),e.getAttribute('aria-label')]).filter(x=>x[0]||x[1]).slice(-30))));
}
async function field(p,label,value){await sem(p,label);await p.keyboard.type(value,{delay:8});await wait(100);}
async function snapshot(p,name,{top=true}={}){if(top){await p.mouse.move(p.viewport().width*.45,p.viewport().height*.65);await p.mouse.wheel({deltaY:-4000});await wait(350);}await p.mouse.move(p.viewport().width-2,p.viewport().height-2);await wait(250);await p.screenshot({path:dir+'/'+name+'.png'});}
const integrated=process.env.LEADCAPTURE_QA_INTEGRATED==='1';
async function go(p,route){
 await p.goto(web+route,{waitUntil:'domcontentloaded',timeout:30000});
 await wait(2500);await p.evaluate(()=>document.querySelector('flt-semantics-placeholder')?.click());await wait(350);
}
async function visible(p,pattern){
 await p.waitForFunction(pattern=>[...document.querySelectorAll('flt-semantics')].some(e=>new RegExp(pattern,'i').test((e.textContent||'')+' '+(e.getAttribute('aria-label')||''))),{timeout:20000},pattern);
}
async function signin(p){
 await go(p,'/pedidos');
 await p.waitForFunction(()=>location.pathname==='/login',{timeout:20000});
 await wait(450);await p.evaluate(()=>document.querySelector('flt-semantics-placeholder')?.click());await wait(300);
 await field(p,'E-mail','qa@example.invalid');await field(p,'Senha','fixture-password');
 await sem(p,'Entrar na organização',{part:true});
 await p.waitForFunction(()=>location.pathname==='/pedidos',{timeout:20000});await wait(1200);
 await p.evaluate(()=>document.querySelector('flt-semantics-placeholder')?.click());await wait(350);
}
const runs=[];
for(const [device,w,h] of [['pc',1440,900],['tablet',820,1180],['mobile',390,844]]){
 if(process.env.DEVICE&&device!==process.env.DEVICE)continue;
 const before=await json('/qa/state');await json('/qa/arm','POST');
 const browser=await puppeteer.launch({executablePath,headless:chromium?'shell':true,args:chromium?[...chromium.args,'--enable-unsafe-swiftshader']:[]});
 try{
  const p=await browser.newPage();await p.setViewport({width:w,height:h,deviceScaleFactor:1,hasTouch:w<700});await p.emulateMediaFeatures([{name:'prefers-reduced-motion',value:'reduce'}]);await p.setRequestInterception(true);
  const apiCalls=[],unexpected=[],errors=[];p.on('pageerror',e=>errors.push(e.message));
  let faultInjected=false;
  p.on('request',async r=>{
   const url=r.url();if(url.startsWith(api+'/api/'))apiCalls.push({method:r.method(),path:new URL(url).pathname});
   // Fault injection only: forward the exact Flutter submit once to the actual
   // QA HTTP route, wait for its committed response, and drop it in transport.
   // No fabricated endpoint response is ever returned to the app.
   if(url.startsWith(api+'/api/')&&url.endsWith('/checkout/submit')&&r.method()==='POST'&&!faultInjected){
    faultInjected=true;
    try{const response=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json','Origin':web},body:r.postData()});const out=await response.json();if(response.status!==200||!out.success||!out.order_id)throw Error('QA submit failed '+response.status);console.log('FAULT',device,'committed actual HTTP response dropped');}
    catch(e){console.log('FAULT ERROR',e.message);}
    return r.abort('failed');
   }
   if(url.startsWith(api+'/')||url.startsWith(web+'/')||url.startsWith('data:')||url.startsWith('blob:'))return r.continue();unexpected.push(new URL(url).hostname);return r.abort();
  });
  p.on('response',r=>{if(r.url().startsWith(api+'/api/'))console.log('HTTP',device,r.status(),new URL(r.url()).pathname);});
  await p.goto(web+'/vitrine/aurora/produto/kit',{waitUntil:'domcontentloaded',timeout:30000});await wait(2700);await p.evaluate(()=>document.querySelector('flt-semantics-placeholder')?.click());await wait(400);await snapshot(p,device+'-catalog');
  await sem(p,'Adicionar à sacola');await sem(p,'Revisar sacola');await wait(450);
  await field(p,'Nome completo','Cliente QA');await field(p,'WhatsApp / telefone','85900000000');await field(p,'E-mail (opcional)','qa@example.invalid');
  await p.keyboard.press('Tab');await snapshot(p,device+'-customer');await sem(p,'Continuar para entrega');await sem(p,'Receber no endereço',{part:true});
  await field(p,'CEP','60123-456');await p.keyboard.press('Tab');await sem(p,'Buscar CEP');await wait(450);await field(p,'Número','100');await p.keyboard.press('Tab');await snapshot(p,device+'-delivery');
  await field(p,'Cupom (opcional)','QA10');await sem(p,'Autorizo o uso dos meus dados para este pedido.',{part:true});await sem(p,'Revisar pedido');await wait(500);await snapshot(p,device+'-quote');
  await sem(p,'Confirmar pedido • R$ 84,00');await wait(1300);await snapshot(p,device+'-lost-ack');
  const pending=await json('/qa/state');if(pending.counts.orders!==before.counts.orders+1||pending.counts.receipts!==before.counts.receipts+1||pending.stock.stock_reserved!==1||pending.stock.stock_current!==before.stock.stock_current||pending.dropped!==before.dropped+1)throw Error('Unexpected real reservation '+JSON.stringify({before,pending}));
  await sem(p,'Consultar confirmação');await wait(700);await snapshot(p,device+'-receipt');await sem(p,'Acompanhar pedido');await wait(700);await snapshot(p,device+'-tracking');
  const result=await json('/qa/advance','POST');if(result.stage!=='delivered'||!result.crossStoreDenied)throw Error('Actual merchant workflow not delivered');
  await sem(p,'Atualizar andamento');await wait(700);await snapshot(p,device+'-delivered');
  const after=await json('/qa/state'),text=await p.evaluate(()=>document.querySelector('flt-semantics')?.textContent||'');
  if(!text.toLowerCase().includes('entregue')||after.counts.orders!==before.counts.orders+1||after.counts.receipts!==before.counts.receipts+1||after.counts.uses!==before.counts.uses+1||after.stock.stock_current!==before.stock.stock_current-1||after.stock.stock_reserved!==0||after.stock.stock_available!==after.stock.stock_current||after.externalCalls||after.gatewayCalls)throw Error('Actual final state wrong '+JSON.stringify({before,after,summary:text.slice(0,150)}));
  const submits=apiCalls.filter(x=>x.method==='POST'&&x.path.endsWith('/checkout/submit')).length;if(submits!==1)throw Error('Duplicate submit '+submits);
  if(integrated){
   await signin(p);await visible(p,'Cliente QA');await snapshot(p,device+'-admin-orders');
   await go(p,'/estoque');await visible(p,'Kit QA');await snapshot(p,device+'-admin-stock');
   await go(p,'/dashboard');await visible(p,'Painel comercial|Painel de resultados|Visão geral|Dashboard|Faturamento|Pedidos');await snapshot(p,device+'-admin-dashboard');
   await go(p,'/campanhas');await visible(p,'Coleção de verão QA|Coleção de Natal QA');await snapshot(p,device+'-admin-campaigns');
   await go(p,'/automacoes');await visible(p,'Retorno de orçamento QA');await snapshot(p,device+'-admin-automations');
   // Real authenticated fixture API, same database and purchase completed by
   // the public Flutter route. No production credentials or provider use.
   const login=await fetch(api+'/api/auth/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({email:'qa@example.invalid',password:'fixture-password'})}).then(r=>r.json());
   const req=(path,brand='a',method='GET',body)=>fetch(api+path,{method,headers:{Authorization:'Bearer '+login.token,'X-Brand-Id':brand,'Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{})});
   const [orders,dashboard,inventory,foreign,readiness,automation,drafts]=await Promise.all([req('/api/orders-native').then(r=>r.json()),req('/api/dashboard-native').then(r=>r.json()),req('/api/inventory-native').then(r=>r.json()),req('/api/orders-native','b'),req('/api/operations-native/readiness','a','POST',{}).then(r=>r.json()),req('/api/automations-native/list','a','POST',{offset:0}).then(r=>r.json()),req('/api/automations-native/drafts/list','a','POST',{offset:0}).then(r=>r.json())]);
   if(orders.total!==after.counts.orders||dashboard.modules?.orders?.data?.orders!==after.counts.orders||inventory.current!==after.stock.stock_current||inventory.reserved!==0||foreign.status!==403||readiness.pilot_ready!==false||readiness.dispatch_enabled!==false||automation.execution_enabled!==false||automation.definitions?.length!==1||drafts.execution_enabled!==false||drafts.drafts?.length!==1||errors.length)throw Error('Integrated admin mismatch '+JSON.stringify({orders:orders.total,dashboard:dashboard.modules?.orders?.data,inventory:inventory.current,foreign:foreign.status,readiness:readiness.pilot_ready,errors}));
   console.log('INTEGRATED',device,'same order/stock/dashboard, foreign-brand denied, readiness and automation execution remain blocked, no browser errors');
  }
  console.log('VERIFIED',device,'actual Flutter+HTTP+PGlite journey, 1 order, lost ACK recovered, paid manual and delivered, exact stock/coupon once, zero provider calls');
  runs.push({device,before,pending,after,submits,milestones:result.milestones,crossStoreDenied:result.crossStoreDenied,apiCalls});
 }finally{await browser.close();}
}
writeFileSync(dir+'/results.json',JSON.stringify(runs,null,2));
