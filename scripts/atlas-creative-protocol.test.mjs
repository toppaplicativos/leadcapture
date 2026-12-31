import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,JSON,URL,fetch,AbortSignal,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const {AtlasCreativeProtocol,atlasAccepted,atlasPrediction}=load('../src/services/providers/atlas-creative-protocol.ts');
const key='apikey-fixture-only-1234',credential={provider:'atlas',account_id:'__global__',source:'database',key};
const response=x=>new Response(JSON.stringify(x),{status:200});
test('exact same approved parameters quoted, no generation path; decimal price and canonical hash',async()=>{
 const calls=[];const api=new AtlasCreativeProtocol(credential,async(url,options)=>{calls.push([url,options]);return response({data:{price:'0.045001',estimated:false}})});
 const model='atlas-fixture-model',a=await api.quote(model,{model,prompt:'fixture',resolution:'1K'}),b=await api.quote(model,{resolution:'1K',prompt:'fixture',model});
 assert.equal(a.state,'confirmed');assert.equal(a.microusd,45001);assert.equal(a.request_hash,b.request_hash);
 assert.equal(calls.length,2);assert.ok(calls.every(([u,o])=>u==='https://api.atlascloud.ai/api/v1/model/calculate'&&o.method==='POST'&&o.redirect==='error'));
 assert.equal((await api.quote('wrong',{model,prompt:'x'})).state,'unknown');assert.equal(calls.length,2);
});
test('unknown estimated, invalid, negative and timeout quotes never imply zero cost',async()=>{
 for(const data of [{price:0,estimated:true},{price:-1},{price:'0.0000001'},{price:'USD 0.1'},{}, {price:'0.1',estimated:'false'}]){
  const api=new AtlasCreativeProtocol(credential,async()=>response({data}));
  assert.equal((await api.quote('m',{model:'m',prompt:'fixture'})).state,'unknown');
 }
 const api=new AtlasCreativeProtocol(credential,async()=>{throw Error('network')});
 assert.equal((await api.quote('m',{model:'m',prompt:'fixture'})).state,'unknown');
 for(const c of [{...credential,account_id:'tenant'},{...credential,source:'env'},{...credential,key:'bad'}])assert.throws(()=>new AtlasCreativeProtocol(c),/global_atlas/);
});
test('poll exact persisted ID; missing output or wrong ID never settles delivery',async()=>{
 const calls=[];const api=new AtlasCreativeProtocol(credential,async(u,o)=>{calls.push([u,o]);return response({data:{id:'id-123',status:'completed',outputs:['https://example.invalid/result.webp']}})});
 assert.equal(atlasAccepted({data:{id:'id-123'}}),'id-123');assert.equal(atlasAccepted({data:{id:'../escape'}}),null);
 assert.equal((await api.poll('id-123')).state,'awaiting_storage');assert.equal(calls[0][0],'https://api.atlascloud.ai/api/v1/model/prediction/id-123');assert.equal(calls[0][1].method,'GET');
 assert.equal((await api.poll('wrong')).state,'unknown');
 assert.equal((await api.poll('../escape')).state,'unknown');assert.equal(calls.length,2);
 for(const outputs of [[],['http://local/'],['https://u:p@example.invalid/x'],['https://x/a','https://x/b']])assert.equal(atlasPrediction({data:{id:'id-123',status:'completed',outputs}},'id-123').state,'unknown');
 assert.equal(atlasPrediction({data:{id:'id-123',status:'failed'}},'id-123').state,'failed');
 assert.equal(atlasPrediction({data:{id:'id-123',status:'processing'}},'id-123').state,'waiting');
});
test('strict global credential is exact, uncached and encrypted; no fallback to other account or environment',async t=>{
 const old=process.env.INTEGRATION_ENCRYPTION_KEY;process.env.INTEGRATION_ENCRYPTION_KEY='qa-fictional-encryption-key';
 t.after(()=>{if(old===undefined)delete process.env.INTEGRATION_ENCRYPTION_KEY;else process.env.INTEGRATION_ENCRYPTION_KEY=old;});
 let row=null,calls=0;
 const {IntegrationService}=load('../src/services/integrations.ts',{
  axios:{},'../config':{config:{}},'../config/database':{queryOne:async(sql,args)=>{calls++;assert.deepEqual(Array.from(args),['__global__','atlas']);assert.match(sql,/account_id = \? AND provider = \? AND is_active = TRUE/);return row;},query:()=>{throw Error('unexpected')},update:()=>{throw Error('unexpected')}},'../utils/logger':{logger:{}}});
 const service=new IntegrationService();
 const iv=Buffer.alloc(12,2),cipher=crypto.createCipheriv('aes-256-gcm',crypto.createHash('sha256').update(process.env.INTEGRATION_ENCRYPTION_KEY).digest(),iv);
 const bytes=Buffer.concat([cipher.update(key,'utf8'),cipher.final()]);const encrypted=[iv,cipher.getAuthTag(),bytes].map(x=>x.toString('base64')).join(':');
 assert.equal(await service.getStrictGlobalAtlasCredential(),null);
 row={account_id:'tenant',provider:'atlas',is_active:true,key_encrypted:encrypted};assert.equal(await service.getStrictGlobalAtlasCredential(),null);
 row={...row,account_id:'__global__'};assert.equal((await service.getStrictGlobalAtlasCredential()).key,key);
 row={...row,key_encrypted:key};assert.equal(await service.getStrictGlobalAtlasCredential(),null);
 row={...row,key_encrypted:encrypted,is_active:false};assert.equal(await service.getStrictGlobalAtlasCredential(),null);assert.equal(calls,5);
});
