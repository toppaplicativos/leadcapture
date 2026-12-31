import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(path,modules={}){
 const source=readFileSync(new URL(path,import.meta.url),'utf8');
 const out=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});
 assert.deepEqual(out.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error),[]);
 const exports={};
 vm.runInNewContext(out.outputText,{exports,Date,require:p=>p==='crypto'?crypto:modules[p]});
 return exports;
}
const path='../src/services/nativeConnections.ts',scope={userId:'owner',brandId:'a'},operation=n=>n.toString(16).padStart(32,'0');
const standalone=load(path,{'../config/database':{}});
test('creation contract and country code validation, deterministic exact scope',()=>{
 const input=standalone.parseConnectionCreate({name:'  Atendimento   QA ',operationId:operation(1)});
 assert.equal(input.name,'Atendimento QA');assert.equal(input.operationId,operation(1));
 assert.throws(()=>standalone.parseConnectionCreate({name:'x',operationId:'bad'}));
 assert.equal(standalone.parsePairingPhone('+55 85 99999-0000'),'5585999990000');
 for(const invalid of ['85999990000','+999','+01 9999999999','+55 (85) abc'])assert.throws(()=>standalone.parsePairingPhone(invalid));
 const id=standalone.deterministicConnectionId(scope,input.operationId);
 assert.equal(id.length,36);assert.equal(id,standalone.deterministicConnectionId(scope,input.operationId));
 assert.notEqual(id,standalone.deterministicConnectionId({...scope,brandId:'b'},input.operationId));
});
test('runtime status and QR require owner-checked live instance; never leak QR in list',()=>{
 const row={id:'i',name:'QA',status:'connected',phone:'5585000000000'};
 const manager={getInstance:()=>undefined,nativeConnectionScopeMatches:()=>false,getRuntimeStatus:()=>{throw Error('must not inspect unknown runtime');}};
 assert.equal(standalone.presentConnection(row,manager,'owner','a').status,'disconnected');
 assert.equal(standalone.presentConnection(row,manager,'owner','a').phone,null);
 const live={getInstance:()=>({}),nativeConnectionScopeMatches:()=>true,getRuntimeStatus:()=>'connecting',getInstanceQR:()=> 'data:image/png;base64,AAAA'};
 const p=standalone.presentConnection(row,live,'owner','a');
 assert.equal(p.status,'qr_ready');assert.equal(p.hasQr,true);assert.ok(!('qr'in p));
 assert.equal(standalone.presentConnection(row,{...live,nativeConnectionScopeMatches:()=>false},'owner','a').hasQr,false);
 assert.throws(()=>standalone.assertConnectionAction(row,{...live,nativeConnectionScopeMatches:()=>false},'owner','a','connect'),e=>e.code==='connection_scope_mismatch');
 assert.equal(standalone.safeQr('https://example.com/qr'),null);
 assert.equal(standalone.safeQr('data:image/svg+xml;base64,AAAA'),null);
 assert.equal(standalone.presentConnection({...row,manually_stopped:true},live,'owner','a').status,'disconnected');
});
test('pairing never resets prior connected sections or current linking flow',()=>{
 const row={id:'i',name:'QA',status:'disconnected'};
 const manager={getInstance:()=>undefined,nativeConnectionScopeMatches:()=>false};
 assert.doesNotThrow(()=>standalone.assertConnectionAction(row,manager,'owner','a','pairing'));
 assert.throws(()=>standalone.assertConnectionAction({...row,last_connected_at:'2026-01-01'},manager,'owner','a','pairing'),e=>e.code==='pairing_unavailable');
 assert.throws(()=>standalone.assertConnectionAction(row,{getInstance:()=>({}),nativeConnectionScopeMatches:()=>true,getRuntimeStatus:()=>'pairing'},'owner','a','pairing'));
 assert.throws(()=>standalone.assertConnectionAction(row,manager,'owner','a','disconnect'));
});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 let tail=Promise.resolve();
 // Model production compatibility wrapper: ONLY SELECT yields rows.
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);const meta={affectedRows:r.affectedRows};return [/^\s*SELECT/i.test(sql)?r.rows:meta,meta];};
 const db={getPool:()=>({getConnection:async()=>{const prev=tail;let release;tail=new Promise(r=>release=r);await prev;return{query:run,release};}}),
  query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null,update:async(s,a)=>(await run(s,a))[1].affectedRows};
 await pg.exec(`
 CREATE TABLE whatsapp_instances(id TEXT PRIMARY KEY,created_by TEXT,brand_id TEXT,owner_type TEXT,owner_actor_id TEXT,name TEXT,status TEXT,phone TEXT,created_at TIMESTAMPTZ DEFAULT NOW(),updated_at TIMESTAMPTZ DEFAULT NOW(),last_connected_at TIMESTAMPTZ,native_manually_stopped BOOLEAN NOT NULL DEFAULT FALSE);
 INSERT INTO whatsapp_instances(id,created_by,brand_id,owner_type,name,status)VALUES
 ('a','owner','a','admin','A','disconnected'),('b','owner','b','admin','B','disconnected'),('legacy','owner',NULL,'admin','Legacy','disconnected'),('other','other','a','admin','Other','connected'),('affiliate','owner','a','affiliate','Afiliado','connected');
 `);
 const service=load(path,{'../config/database':db}),store=new service.NativeConnectionsStore();
 test('real PG list and lifecycle scope exclude other brands, owner, null and affiliates',async()=>{
  assert.deepEqual((await store.list(scope)).map(x=>x.id),['a']);
  for(const id of ['b','legacy','other','affiliate']) {
   await assert.rejects(store.owned(scope,id),e=>e.status===404);
   await assert.rejects(store.action(scope,id,()=>{throw Error('provider must not run');}),e=>e.status===404);
  }
 });
 test('real PG create committed once by operation ID; plan limit and duplicate name reject',async()=>{
  let checks=0;
  const input=service.parseConnectionCreate({name:'Comercial',operationId:operation(2)});
  const row=await store.create(scope,input,async()=>{checks++;});
  assert.equal(row.status,'disconnected');assert.equal(row.name,'Comercial');
  assert.equal((await store.create(scope,input,async()=>{checks++;})).id,row.id);
  assert.equal(checks,1);
  await assert.rejects(store.create(scope,{...input,name:'Alterado'},async()=>{}),e=>e.code==='creation_conflict');
  await assert.rejects(store.create(scope,{...input,operationId:operation(3)},async()=>{}),e=>e.code==='name_exists');
  await assert.rejects(store.create(scope,{name:'Sem plano',operationId:operation(4)},async()=>{throw Error('plan limit');}));
  assert.equal((await store.list(scope)).length,2);
 });
 test('real PG durable action reservation blocks overlapping provider calls, releases on failure',async()=>{
  let entered,release;
  const started=new Promise(r=>entered=r),finish=new Promise(r=>release=r);
  const first=store.action(scope,'a',async()=>{entered();await finish;return 'accepted';});
  await started;
  await assert.rejects(store.action(scope,'a',()=>{throw Error('must not run');}),e=>e.code==='connection_busy');
  release();assert.equal(await first,'accepted');
  await assert.rejects(store.action(scope,'a',async()=>{throw Error('provider lost');}),/provider lost/);
  assert.equal(await store.action(scope,'a',async()=>42),42);
  assert.equal((await pg.query("SELECT relrowsecurity FROM pg_class WHERE relname='native_connection_action_locks'")).rows[0].relrowsecurity,true);
 });
 test('real Express route fixture: explicit scope, confirmation, QR reuse and manual stop result',async()=>{
  const express=require('express'),app=express();app.use(express.json());
  let enabled=true,aff=false,connects=0,prepares=0,pairings=0,stops=0;
  const states=new Map(),qr='data:image/png;base64,AAAA';
  const manager={
   getInstance:(id,owner)=>owner==='owner'&&states.has(id)?{}:undefined,
   nativeConnectionScopeMatches:(_id,owner,brand)=>owner==='owner'&&brand==='a',
   getRuntimeStatus:id=>states.get(id)||'disconnected',
   getInstanceQR:id=>states.get(id)==='connecting'?qr:undefined,
   prepareNativeConnection:async(id,owner,brand)=>{assert.equal(owner,'owner');assert.equal(brand,'a');prepares++;await pg.query("UPDATE whatsapp_instances SET native_manually_stopped=FALSE WHERE id=$1",[id]);},
   connectInstance:async id=>{connects++;states.set(id,'connecting');return qr;},
   normalizePairingPhoneNumber:p=>p,
   connectWithPairingCode:async(id,phone)=>{assert.equal(phone,'5585999990000');pairings++;states.set(id,'pairing');return {code:'QA00TEST',phone};},
   disconnectNativeConnection:async(id,owner,brand)=>{assert.equal(owner,'owner');assert.equal(brand,'a');stops++;states.delete(id);await pg.query("UPDATE whatsapp_instances SET native_manually_stopped=TRUE,status='disconnected' WHERE id=$1",[id]);return{localStopped:true,remoteLogoutConfirmed:false};},
  };
  const router=load('../src/routes/nativeConnections.ts',{
   express,'../middleware/auth':{authMiddleware:(req,res,next)=>req.headers.authorization==='Bearer fixture'?next():res.status(401).json({error:'unauthorized'})},
   '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../middleware/planGuard':{requireModuleAndPlan:m=>(req,res,next)=>enabled&&m==='whatsapp'?next():res.status(403).json({error:'plan'})},
   '../services/planEntitlements':{assertInstanceLimit:async()=>{}},
   '../services/platformTools':{getPlatformTools:async()=>({maintenance_mode:false,modules:{whatsapp:true}})},
   '../services/instanceOwnership':{resolveInstanceAuthScope:()=>({ownerUserId:'owner',isAffiliate:aff})},
   '../services/nativeConnections':service,'../utils/logger':{logger:{warn:()=>{}}}
  });
  app.set('instanceManager',manager);app.use('/api/whatsapp-native',router.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const root='http://127.0.0.1:'+server.address().port+'/api/whatsapp-native';
  async function call(path,{brand='a',token='fixture',body,method=body?'POST':'GET'}={}){
   const r=await fetch(root+path,{method,headers:{Authorization:'Bearer '+token,...(brand?{'x-brand-id':brand}:{}),'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
   return {status:r.status,data:await r.json(),cache:r.headers.get('cache-control')};
  }
  try {
   assert.equal((await call('/',{token:'wrong'})).status,401);assert.equal((await call('/',{brand:''})).status,403);
   aff=true;assert.equal((await call('/')).status,403);aff=false;enabled=false;assert.equal((await call('/')).status,403);enabled=true;
   assert.equal((await call('/b/qr')).status,404);assert.equal((await call('/b/connect',{body:{confirm:true}})).status,404);
   assert.equal((await call('/a/connect',{body:{confirm:false}})).status,400);assert.equal(connects,0);
   const created=await call('/',{body:{name:'Novo QA',operationId:operation(5)}});
   assert.equal(created.data.instance.status,'disconnected');assert.equal(connects,0);
   const id=created.data.instance.id;
   const link=await call('/'+id+'/connect',{body:{confirm:true}});
   assert.equal(link.data.instance.status,'qr_ready');assert.equal(link.data.qr,qr);assert.equal(link.cache,'no-store');
   assert.equal((await call('/'+id+'/connect',{body:{confirm:true}})).data.qr,qr);assert.equal(connects,1);assert.equal(prepares,1);
   assert.equal((await call('/'+id+'/pairing-code',{body:{confirm:true,phoneNumber:'+55 85 99999-0000'}})).status,409);
   assert.equal(pairings,0);
   const list=await call('/');assert.ok(!JSON.stringify(list.data).includes(qr));
   const code=await call('/a/pairing-code',{body:{confirm:true,phoneNumber:'+55 85 99999-0000'}});assert.equal(code.data.code,'QA00TEST');
   assert.equal(pairings,1);
   assert.equal((await call('/a/pairing-code',{body:{confirm:true,phoneNumber:'+55 85 99999-0000'}})).status,409);
   states.set(id,'connected');
   const stop=await call('/'+id+'/disconnect',{body:{confirm:true}});
   assert.equal(stop.data.instance.status,'disconnected');assert.equal(stop.data.instance.localStopped,true);assert.equal(stop.data.instance.remoteLogoutConfirmed,false);assert.equal(stops,1);
   assert.equal((await call('/'+id+'/disconnect',{body:{confirm:true}})).status,409);assert.equal(stops,1);
   const stoppedPairing=await call('/a/disconnect',{body:{confirm:true}});assert.equal(stoppedPairing.data.instance.localStopped,true);assert.equal(stops,2);
  } finally { await new Promise(r=>server.close(r)); }
 });
 test.after(()=>pg.close());
}else test('PostgreSQL fixture integration',{skip:'Set RADAR_PGLITE_MODULE'},()=>{});
