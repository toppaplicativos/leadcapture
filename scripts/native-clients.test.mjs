import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url);
const ts=require('typescript');
function load(file,modules={}){
 const src=readFileSync(new URL(file,import.meta.url),'utf8');
 const {outputText,diagnostics}=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.equal(diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 const exports={};vm.runInNewContext(outputText,{exports,Date,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;
}
const native=load('../src/services/nativeInbox.ts',{'../config/database':{}});
const parse=load('../src/services/nativeClients.ts',{'../config/database':{},'./nativeInbox':native});
const data={name:'Cliente de teste',phone:'+55 85 00000-0001',email:'qa@example.invalid',status:'new',client_type:'VIP',tags:['retorno','prioridade'],notes:'Nota de exemplo',city:'Fortaleza',state:'CE'};
test('allowlist and input validation prevent scope injection, malformed data and unrestricted field changes',()=>{
 assert.equal(parse.parseClient(data).name,data.name);
 for(const raw of [{...data,user_id:'other'},{...data,brand_id:'b'},{...data,phone:'letters'},{...data,email:'bad'},{...data,status:'weird'},{...data,tags:['']},{...data,is_active:false},{...data,client_type:[]}])assert.throws(()=>parse.parseClient(raw));
 assert.throws(()=>parse.parseClientType({name:'VIP',color:'url(foo)'}));
});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);
 const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null};
 const {NativeClientsStore}=load('../src/services/nativeClients.ts',{'../config/database':db,'./nativeInbox':native});
 const store=new NativeClientsStore(async(p,e)=>e==='blocked@example.invalid'),scope={userId:'owner',brandId:'a'};
 await pg.exec(`
 CREATE TABLE clients(id TEXT PRIMARY KEY,user_id TEXT,brand_id TEXT,name TEXT,phone TEXT,email TEXT,address TEXT,city TEXT,state TEXT,zip_code TEXT,notes TEXT,status TEXT,client_type TEXT,tags JSONB,source TEXT,created_at TIMESTAMPTZ DEFAULT NOW(),updated_at TIMESTAMPTZ DEFAULT NOW(),is_active BOOLEAN DEFAULT TRUE);
 CREATE TABLE client_types(id TEXT PRIMARY KEY,user_id TEXT,brand_id TEXT,name TEXT,description TEXT,color TEXT,icon TEXT,updated_at TIMESTAMPTZ DEFAULT NOW());
 INSERT INTO client_types(id,user_id,brand_id,name) VALUES ('ta','owner','a','VIP'),('tb','owner','b','Private B'),('tu','owner',NULL,'Unassigned');
 INSERT INTO clients(id,user_id,brand_id,name,status,tags,client_type) VALUES ('foreign','owner','b','B secret','new','["retorno"]','Private B'),('unassigned','owner',NULL,'Null secret','new','["retorno"]',NULL),('other','other','a','Other secret','new','["retorno"]',NULL);
 CREATE TABLE whatsapp_instances(id TEXT PRIMARY KEY,created_by TEXT,brand_id TEXT,owner_type TEXT,name TEXT,status TEXT,phone TEXT);
 CREATE TABLE whatsapp_conversations(id TEXT PRIMARY KEY,instance_id TEXT,remote_jid TEXT,contact_name TEXT,contact_phone TEXT,status TEXT,is_group BOOLEAN,last_message_at TIMESTAMPTZ,unread_count INT);
 INSERT INTO whatsapp_instances VALUES ('ia','owner','a','admin','Comercial','connected','5585990000000'),('ib','owner','b','admin','Wrong brand','connected',''),('ic','other','a','admin','Wrong owner','connected',''),('iu','owner',NULL,'admin','Unassigned','connected',''),('if','owner','a','affiliate','Affiliate','connected','');
 INSERT INTO whatsapp_conversations VALUES ('ca','ia','5585000000001@s.whatsapp.net','Contato','+55 85 00000-0001','open',FALSE,NOW(),2),('cb','ib','5585000000001@s.whatsapp.net','Contato','5585000000001','open',FALSE,NOW(),0),('cc','ic','5585000000001@s.whatsapp.net','Contato','5585000000001','open',FALSE,NOW(),0),('cu','iu','5585000000001@s.whatsapp.net','Contato','5585000000001','open',FALSE,NOW(),0),('cf','if','5585000000001@s.whatsapp.net','Contato','5585000000001','open',FALSE,NOW(),0),('group','ia','5585000000001@g.us','Grupo','5585000000001','open',TRUE,NOW(),0),('wrong','ia','5585000000001@s.whatsapp.net','Mismatched','5585000000002','open',FALSE,NOW(),0);
 `);
 let client;
 test('real SQL: cadastro, scoped types, stable operation retry, duplicate and opt-out block',async()=>{
  client=await store.save(scope,null,data,null,'a'.repeat(32));
  assert.equal(client.name,data.name);assert.equal(client.source,'manual');
  const again=await store.save(scope,null,data,null,'a'.repeat(32));assert.equal(again.id,client.id);
  await assert.rejects(store.save(scope,null,{...data,name:'Different'},null,'a'.repeat(32)),e=>e.code==='operation_conflict');
  await assert.rejects(store.save(scope,null,data,null,'b'.repeat(32)),e=>e.code==='duplicate_client');
  await assert.rejects(store.save(scope,null,{...data,phone:'',email:'blocked@example.invalid'},null,'c'.repeat(32)),e=>e.code==='recipient_blocked');
  await assert.rejects(store.save(scope,null,{...data,phone:'',email:'',client_type:'Private B'},null,'d'.repeat(32)),e=>e.code==='type_not_found');
  const list=await store.list(scope,{search:'',status:'',type:'VIP',city:'Fortaleza',tag:'retorno',offset:0});assert.equal(list.clients.length,1);assert.equal(list.counts.total,1);assert.equal(list.types.length,1);
  const wild=await store.list(scope,{search:'',status:'',type:'',city:'',tag:'%',offset:0});assert.equal(wild.filtered,0);
 });
 test('real SQL: exact contact + owner + brand + admin, no groups/suffix match; scoped read and stale edit',async()=>{
  const conv=await store.conversations(scope,client.id);assert.equal(conv.length,1);assert.equal(conv[0].id,'ca');assert.equal(conv[0].instance_name,'Comercial');
  for(const id of ['other','foreign','unassigned'])await assert.rejects(store.detail(scope,id),e=>e.status===404);
  const edited=await store.save(scope,client.id,{...data,status:'converted',notes:'Atualizado'},client.revision,null);assert.equal(edited.status,'converted');
  await assert.rejects(store.save(scope,client.id,{...data,status:'lost'},client.revision,null),e=>e.code==='revision_conflict');
  await assert.rejects(store.archive({...scope,brandId:'b'},client.id,edited.revision),e=>e.status===404);
  client=edited;
 });
 test('real SQL: type creation/idempotency, exact scope, name stable, soft archive preserves row',async()=>{
  const type=await store.saveType(scope,null,{name:'Parceiro',description:'Exemplo',color:'#146b49'},'e'.repeat(32),null);
  const repeat=await store.saveType(scope,null,{name:'Parceiro',description:'Exemplo',color:'#146b49'},'e'.repeat(32),null);assert.equal(repeat.id,type.id);
  await assert.rejects(store.saveType(scope,type.id,{name:'Renomeado',description:'',color:'#146b49'},null,type.revision),e=>e.code==='type_name_locked');
  const edited=await store.saveType(scope,type.id,{name:'Parceiro',description:'Editado',color:'#2d66a4'},null,type.revision);assert.equal(edited.description,'Editado');
  await store.archive(scope,client.id,client.revision);await assert.rejects(store.detail(scope,client.id),e=>e.status===404);
  assert.equal((await pg.query('SELECT is_active FROM clients WHERE id=$1',[client.id])).rows[0].is_active,false);
 });

 test('native HTTP guard requires explicit resolved brand, auth and non-affiliate; cannot read another org',async()=>{
  const express=require('express');
  const route=load('../src/routes/nativeClients.ts',{
   express,'../middleware/auth':{authMiddleware:(req,res,next)=>req.headers.authorization==='Bearer fixture'?(req.user={userId:'owner'},next()):res.status(401).json({error:'unauthorized'})},
   '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='a';next();}},
   '../services/platformTools':{getPlatformTools:async()=>({maintenance_mode:false,modules:{whatsapp:true}})},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../middleware/planGuard':{requireModuleAndPlan:()=> (req,res,next)=>next()},
   '../services/lgpdOptout':{lgpdOptoutService:{isOptedOut:async()=>false}},
   '../services/nativeInbox':native,'../services/nativeClients':{NativeClientsStore},
  });
  const app=express();app.use(express.json());app.use('/api/clients-native',route.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const root='http://127.0.0.1:'+server.address().port+'/api/clients-native';
  try{
   const req=(path,headers)=>fetch(root+path,{headers:{authorization:'Bearer fixture',...headers}});
   assert.equal((await req('',{})).status,403);
   assert.equal((await req('',{'x-brand-id':'b'})).status,403);
   assert.equal((await req('',{'x-brand-id':'a','x-fixture-affiliate':'yes'})).status,403);
   assert.equal((await fetch(root)).status,401);
   const ok=await req('',{'x-brand-id':'a'});assert.equal(ok.status,200);assert.equal(ok.headers.get('cache-control'),'no-store');assert.equal((await ok.json()).brand_id,'a');
   assert.equal((await req('/foreign',{'x-brand-id':'a'})).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(async()=>pg.close());
}
