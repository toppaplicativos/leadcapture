import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import {createRequire} from 'node:module';
const require=createRequire(import.meta.url),ts=require('typescript');
const src=readFileSync(new URL('../src/services/nativeConnectionStop.ts',import.meta.url),'utf8');
const manager=readFileSync(new URL('../src/core/instanceManager.ts',import.meta.url),'utf8');
test('manager fences all restore paths and refuses to report unconfirmed logout',()=>{
 assert.match(manager,/status IN \('connected', 'connecting', 'qr_ready'\) AND NOT \$\{nativeStopPredicate\}/);
 assert.match(manager,/WHERE id = \? AND NOT \$\{nativeStopPredicate\}.*,[\s\S]{0,60}\[dirId\]/);
 for(const fn of ['connectInstance','connectWithPairingCode','ensureStableConnection']){
  const i=manager.indexOf('async '+fn+'(');
  assert.ok(i>=0);
  assert.match(manager.slice(i,i+430),/isNativeConnectionStopped/);
 }
 const stop=manager.slice(manager.indexOf('async disconnectNativeConnection'),manager.indexOf('async disconnectInstance'));
 assert.ok(stop.indexOf('setNativeConnectionStopped(id, owner, brand, true)')<stop.indexOf('socket.logout()'));
 assert.match(stop,/remoteLogoutConfirmed = await Promise\.race/);
 assert.match(stop,/\.catch\(\(\) => false\)/);
 assert.match(stop,/cleanupSocket\(id\)/);
 assert.doesNotMatch(stop,/rmSync|deleteInstance/);
});
test('actual manager method with synthetic socket: stops locally before logout, no false provider success',async()=>{
 const method=manager.slice(manager.indexOf('  async disconnectNativeConnection'),manager.indexOf('  async disconnectInstance'));
 const out=ts.transpileModule("export "+ "class Harness {"+method+"}",{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
 const events=[],exports={};
 vm.runInNewContext(out.outputText,{exports,Set,Map,Promise,setTimeout,clearTimeout,setNativeConnectionStopped:async(id,owner,brand,value)=>{assert.deepEqual([id,owner,brand,value],['id','owner','brand',true]);events.push('persist-stop');}});
 const H=exports.Harness;
 const make=(logout,match=true)=>{
  const h=new H();Object.assign(h,{sockets:new Map([['id',{logout}]]),instances:new Map([['id',{status:'connected',qrCode:'fixture'}]]),nativeLogoutPending:new Set(),nativeStopped:new Set(),intentionalDisconnects:new Set(),retryCount:new Map(),preconditionCloseCount:new Map(),nativeConnectionScopeMatches:()=>match,rejectPendingAcksForInstance:()=>events.push('reject-ack'),clearPairingSessionGuard:()=>events.push('clear-pair'),cleanupSocket:async()=>{events.push('cleanup');h.sockets.delete('id');}});return h;
 };
 const h=make(async()=>{events.push('logout');assert.ok(h.nativeStopped.has('id'));assert.equal(h.instances.get('id').status,'disconnected');throw Error('provider unavailable');});
 const stopped=await h.disconnectNativeConnection('id','owner','brand');
 assert.equal(stopped.localStopped,true);assert.equal(stopped.remoteLogoutConfirmed,false);
 assert.ok(events.indexOf('persist-stop')<events.indexOf('logout'));assert.ok(events.includes('cleanup'));assert.equal(h.sockets.size,0);
 events.length=0;
 const denied=make(async()=>{throw Error('should never run')},false);
 await assert.rejects(denied.disconnectNativeConnection('id','owner','brand'),/scope_changed/);assert.equal(events.length,0);
 const ok=make(async()=>{events.push('logout-accepted');});const accepted=await ok.disconnectNativeConnection('id','owner','brand');
 assert.equal(accepted.remoteLogoutConfirmed,true);
});
test('unavailable database never authorizes restore or dispatch',async()=>{
 const out=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
 const exports={};vm.runInNewContext(out.outputText,{exports,require:()=>({queryOne:async()=>{throw Error('offline');}})});
 assert.equal(await exports.isNativeConnectionStopped('id'),true);
});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;return pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);};
 const db={query:async(s,a)=>(await run(s,a)).rows,queryOne:async(s,a)=>(await run(s,a)).rows[0]||null,update:async(s,a)=>(await run(s,a)).affectedRows};
 function load(){const out=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});const exports={};vm.runInNewContext(out.outputText,{exports,require:()=>db});return exports;}
 await pg.exec("CREATE TABLE whatsapp_instances(id TEXT PRIMARY KEY, created_by TEXT, brand_id TEXT, owner_type TEXT, status TEXT, updated_at TIMESTAMP DEFAULT NOW()); INSERT INTO whatsapp_instances VALUES ('a','owner','brand','admin','connected',NOW()),('b','owner','other','admin','connected',NOW()),('aff','owner','brand','affiliate','connected',NOW()),('legacy','owner',NULL,'admin','connected',NOW())");
 test('PostgreSQL durable stop is owner/brand exact and survives manager recreation',async()=>{
  const a=load();assert.equal(await a.isNativeConnectionStopped('a'),false);assert.equal(await a.isNativeConnectionStopped('missing'),true);
  for(const id of ['b','aff','legacy','missing'])await assert.rejects(a.setNativeConnectionStopped(id,'owner','brand',true),/scope_changed/);
  await a.setNativeConnectionStopped('a','owner','brand',true);
  const restored=load();assert.equal(await restored.isNativeConnectionStopped('a'),true);
  assert.equal((await db.queryOne("SELECT status FROM whatsapp_instances WHERE id='a'")).status,'disconnected');
  assert.deepEqual((await db.query(`SELECT id FROM whatsapp_instances WHERE NOT ${restored.nativeStopPredicate} ORDER BY id`)).map(x=>x.id),['aff','b','legacy']);
  await assert.rejects(restored.setNativeConnectionStopped('a','other','brand',false),/scope_changed/);
  assert.equal(await restored.isNativeConnectionStopped('a'),true);
  await restored.setNativeConnectionStopped('a','owner','brand',false);
  assert.equal(await restored.isNativeConnectionStopped('a'),false);
 });
 test.after(()=>pg.close());
}else test('PostgreSQL stop integration',{skip:'Set RADAR_PGLITE_MODULE'},()=>{});
