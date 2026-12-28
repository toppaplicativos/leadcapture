import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url);
let ts;try{ts=require('typescript');}catch{ts=require('../frontend/node_modules/typescript');}
function load(file,modules){
 const source=readFileSync(new URL(file,import.meta.url),'utf8');
 const out=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.deepEqual(out.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error),[]);
 const exports={};vm.runInNewContext(out.outputText,{exports,require:p=>{if(p==='crypto')return crypto;if(p in modules)return modules[p];throw Error('Unexpected module '+p);}});
 return exports;
}
const opSource='../src/services/radarOperations.ts',captureSource='../src/services/radarCaptureV2.ts';
const dummy=load(opSource,{'../config/database':{}});
const capture=load(captureSource,{'./radarOperations':dummy});
const genId=n=>n.toString(16).padStart(32,'0');
const leads=(n,start=0)=>Array.from({length:n},(_,i)=>({id:'qa-'+(start+i),name:'Empresa fictícia '+(start+i),location:{latitude:-3.734,longitude:-38.512}}));
const body=(id=1,n=1,other={})=>({operationId:genId(id),mode:'crm_only',validateWhatsApp:false,query:'Café',location:'Aldeota',radius:2000,leads:leads(n),...other});
test('operation parser rejects missing IDs, invalid run policies, invalid coords and duplicates',()=>{
 for(const malformed of [{operationId:'bad'},{operationId:'F'.repeat(32)},{auto:false},{auto:{runId:genId(5),limit:999}},{leads:[{name:'bad'}]},{leads:[...leads(1),...leads(1)]},{executeAutomation:true},{distribute:true}])
  assert.throws(()=>capture.parseRadarCapture(body(1,1,malformed)),e=>e.status===400);
 const input=capture.parseRadarCapture(body(1,2,{auto:{runId:genId(4),limit:10}}));
 assert.equal(input.claim.placeIds.length,2);assert.equal(input.claim.auto.limit,10);
});
test('canonical operation hash stable across key ordering; policy differs when validation changes',()=>{
 assert.equal(dummy.canonicalRadarHash({b:2,a:3}),dummy.canonicalRadarHash({a:3,b:2}));
 const a=capture.parseRadarCapture(body(1,1,{auto:{runId:genId(4),limit:10}}));
 const b=capture.parseRadarCapture(body(1,1,{auto:{runId:genId(4),limit:10},validateWhatsApp:true}));
 assert.notEqual(a.claim.fingerprint,b.claim.fingerprint);assert.notEqual(a.claim.runSignature,b.claim.runSignature);
});
test('API route protects operation scope, no outbound or unscoped validation fallback',()=>{
 const src=readFileSync(new URL('../src/index.ts',import.meta.url),'utf8');
 const route=src.slice(src.indexOf('// Operation-backed Flutter Radar.'),src.indexOf('// Place/location autocomplete'));
 assert.match(route,/resolveRadarBrand\(req,res,userId,true\)/);
 assert.match(route,/created_by = \? AND brand_id = \? AND status = 'connected'/);
 assert.match(route,/strictBrand:true/);assert.match(route,/crmOnly:true/);
 assert.doesNotMatch(route,/resolvePrimaryOutboundAutomationState|triggerLeadCreatedForRule|enqueueProspect|setActiveBrand/);
});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);
 const pg=new PGlite();await pg.waitReady;
 // The application database adapter is PostgreSQL. Test real SQL against a
 // disposable in-memory PG engine; serialize connections as PGlite has one.
 let tail=Promise.resolve();
 const run=async(sql,args=[])=>{
   let n=0;const statement=sql.replace(/\?/g,()=>'$'+(++n));
   const result=await pg.query(statement,args);
   return [result.rows,{affectedRows:result.affectedRows}];
 };
 const db={getPool:()=>({getConnection:async()=>{
   const prev=tail;let release;tail=new Promise(r=>release=r);await prev;
   return {query:run,release};
 }}),query:async(s,a)=>(await run(s,a))[0],
 queryOne:async(s,a)=>(await run(s,a))[0][0]||null,
 update:async(s,a)=>(await run(s,a))[1].affectedRows};
 const ops=load(opSource,{'../config/database':db});
 const service=load(captureSource,{'./radarOperations':ops});
 const store=new ops.RadarOperationsStore();
 const makeScope=(u,b)=>({userId:u,brandId:b});
 let writes=0,validations=0;
 const deps=(override={})=>({
   get:(s,id)=>store.get(s,id),
   claim:(s,c)=>store.claim(s,c),
   finish:(s,o,r,v)=>store.finish(s,o,r,v),
   authorize:async()=>{},
   persist:async(_s,places)=>{writes++;return {createdLeadIds:places.map(p=>'crm-'+p.id),createdPlaceIds:places.map(p=>p.id),existingPlaceIds:[]};},
   validate:async(_s,ids)=>{validations++;return ids.length;},...override
 });
 const perform=(s,b,d=deps())=>service.performRadarCapture(s,service.parseRadarCapture(b),d);
 test('real PG: commit then lose reply, reread and replay are repeat-safe, scopes isolated',async()=>{
   const a=makeScope('qa-owner','a'),b=makeScope('qa-owner','b');
   const request=body(11,2,{validateWhatsApp:true});
   const old=writes,v=validations;
   const op=await perform(a,request);
   assert.equal(op.status,'completed');assert.equal(op.receipt.created,2);assert.equal(op.receipt.validation_queued,2);
   const recovered=await new ops.RadarOperationsStore().get(a,request.operationId);
   assert.equal(recovered.receipt.created,2);
   const replay=await perform(a,request);
   assert.deepEqual(JSON.stringify(replay.receipt),JSON.stringify(recovered.receipt));
   assert.equal(writes,old+1);assert.equal(validations,v+1);
   await assert.rejects(perform(a,{...request,leads:leads(3)}),e=>e.code==='radar_operation_payload_mismatch');
   assert.equal(await store.get(b,request.operationId),null);
   assert.equal((await perform(b,request)).status,'completed');assert.equal(writes,old+2);
   const visible=ops.publicRadarOperation(op);assert.ok(!('claim_token'in visible));assert.ok(!('fingerprint'in visible));
 });
 test('real PG: reservation blocks concurrent new work; duplicate running returns only status; cannot clear running',async()=>{
   const scope=makeScope('qa-owner','running'),input=service.parseRadarCapture(body(21,2));
   const claim=await store.claim(scope,input.claim);assert.equal(claim.owned,true);
   assert.equal((await store.claim(scope,input.claim)).owned,false);
   await assert.rejects(store.claim(scope,service.parseRadarCapture(body(22)).claim),e=>e.code==='radar_operation_unresolved');
   assert.equal((await store.close(scope,input.claim.operationId,true)).status,'running');
   assert.equal((await store.unresolved(scope)).operation_id,input.claim.operationId);
 });
 test('real PG: missing operation tombstone blocks a delayed request',async()=>{
   const scope=makeScope('qa-owner','cancelled'),request=body(31);
   const old=writes;const tomb=await store.close(scope,request.operationId,false);assert.equal(tomb.status,'cancelled');
   const replay=await perform(scope,request);assert.equal(replay.status,'cancelled');assert.equal(writes,old);
 });
 test('real PG: partial failure remains in review until operator acknowledges; no blind resend',async()=>{
   const scope=makeScope('qa-owner','review'),old=writes;
   const op=await perform(scope,body(41,2),deps({persist:async()=>{writes++;throw Error('partial');}}));
   assert.equal(op.status,'review');assert.equal(op.receipt.results.filter(r=>r.status==='unconfirmed').length,2);
   await assert.rejects(perform(scope,body(42)),e=>e.code==='radar_operation_unresolved');
   assert.equal((await store.close(scope,op.operation_id,false)).status,'review');
   assert.equal((await store.close(scope,op.operation_id,true)).status,'acknowledged');
   assert.equal((await perform(scope,body(41,2))).status,'acknowledged');assert.equal(writes,old+1);
 });
 test('real PG: session budget includes requested rows, rejects policy changes; no extra queue/write',async()=>{
   const scope=makeScope('qa-owner','auto'),policy={runId:genId(100),limit:10};
   const old=writes;
   await perform(scope,body(51,8,{auto:policy}));
   await assert.rejects(perform(scope,body(52,1,{auto:{...policy,limit:25}})),e=>e.code==='radar_run_policy_changed');
   await assert.rejects(perform(scope,body(53,3,{auto:policy})),e=>e.code==='radar_run_limit');
   await perform(scope,body(54,2,{auto:policy,leads:leads(2,8)}));
   await assert.rejects(perform(scope,body(55,1,{auto:policy})),e=>e.code==='radar_run_limit');
   assert.equal(writes,old+2);
 });
 test('real PG: prepared drafts include only confirmed new places, retained across reload, no delivery',async()=>{
   const scope=makeScope('qa-owner','drafts'),before=writes,v=validations;
   const request=body(61,2,{draftTemplate:'Olá, {empresa}! Vamos conversar sobre {segmento}?'});
   const custom=deps({persist:async(_s,places)=>{writes++;return {createdLeadIds:['crm-1'],createdPlaceIds:[places[0].id],existingPlaceIds:[places[1].id]};}});
   const op=await perform(scope,request,custom);
   assert.equal(op.status,'completed');
   assert.equal(op.receipt.drafts.length,1);
   assert.equal(op.receipt.drafts[0].text,'Olá, Empresa fictícia 0! Vamos conversar sobre Café?');
   assert.equal(op.receipt.automation.queued_jobs,0);assert.equal(op.receipt.distribution_queued,0);
   const recent=await new ops.RadarOperationsStore().recent(scope);assert.equal(recent[0].receipt.drafts.length,1);
   await assert.rejects(perform(scope,{...request,draftTemplate:'Outro modelo'}),e=>e.code==='radar_operation_payload_mismatch');
   assert.equal(writes,before+1);assert.equal(validations,v);
 });
 test('real PG: ledger RLS enabled and unique active-scope index enforce safety',async()=>{
   const row=(await pg.query("SELECT relrowsecurity FROM pg_class WHERE relname='radar_capture_operations'")).rows[0];
   assert.equal(row.relrowsecurity,true);
   const idx=(await pg.query("SELECT indexdef FROM pg_indexes WHERE indexname='radar_one_unresolved'")).rows[0];
   assert.match(idx.indexdef,/UNIQUE INDEX/);assert.match(idx.indexdef,/WHERE/);
   await pg.close();
 });
}else test('isolated PostgreSQL integration', {skip:'Set RADAR_PGLITE_MODULE to a local PGlite module for disposable SQL integration'},()=>{});
