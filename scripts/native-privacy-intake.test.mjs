import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript'),bcrypt=require('bcryptjs');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020,esModuleInterop:true}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const errors=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativePrivacyIntake.ts',{'../config/database':db,'./nativeOrderOperations':errors}),svc=new mod.NativePrivacyIntake();
 const password='fixture-'+crypto.randomBytes(10).toString('hex'),hash=await bcrypt.hash(password,12);
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE users(id text primary key,account_kind text,role text,is_active boolean,is_super_admin boolean,password_hash text,email text);
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 INSERT INTO brand_units VALUES('b','other','active');
 CREATE TABLE leads(id text primary key,user_id text,payload text);INSERT INTO leads VALUES('l1','owner','FIXTURE_RECORD');
 `);
 await pg.query("INSERT INTO users VALUES('owner','org','org',true,false,$1,'owner@example.invalid'),('other','org','org',true,false,$1,'other@example.invalid'),('staff','staff','manager',true,false,$1,'staff@example.invalid'),('master','platform','admin',true,true,$1,'master@example.invalid')",[hash]);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-privacy-intake.sql',import.meta.url),'utf8'));
 const body=(operation,pass=password)=>({operation_id:operation.repeat(32),request_type:'delete_account',confirm:true,password:pass,phrase:'SOLICITAR EXCLUSAO'});
 let request;
 test('account privacy independent of plan/brand, strict principal, default off and reauthentication',async()=>{
  const p=await svc.read('owner',{});assert.equal(p.scope,'account_org');assert.equal(p.intake_enabled,false);assert.equal(p.request_not_deletion,true);assert.equal(p.automatic_deletion,false);
  await assert.rejects(svc.read('staff',{}),e=>e.code==='account_required');await assert.rejects(svc.read('master',{}),e=>e.code==='account_required');await assert.rejects(svc.create('owner',body('1')),e=>e.code==='pilot_disabled');
  process.env.NATIVE_PRIVACY_INTAKE_ENABLED='true';await pg.exec("INSERT INTO native_privacy_pilot_users VALUES('owner',true)");
  await assert.rejects(svc.create('other',body('1')),e=>e.code==='pilot_disabled');await assert.rejects(svc.create('owner',{...body('1'),phrase:'wrong'}),e=>e.code==='invalid_request');
  assert.equal((await svc.create('owner',body('1','wrong-fixture'))).outcome,'password_invalid');assert.equal((await pg.query("SELECT attempts FROM native_privacy_rate WHERE user_id='owner'")).rows[0].attempts,1);
  const created=await svc.create('owner',body('1'));assert.equal(created.outcome,'recorded');assert.equal(created.request.status,'pending');assert.equal(created.request.deletion_completed,false);request=created.request;
  const duplicate=await svc.create('owner',body('1'));assert.equal(duplicate.request.id,request.id);
  const second=await svc.create('owner',body('2'));assert.equal(second.outcome,'already_open');assert.equal(second.request.id,request.id);assert.equal((await svc.receipt('owner',{operation_id:'2'.repeat(32),retire:false})).outcome,'retired');
  assert.ok(!JSON.stringify(await svc.read('owner',{})).includes(password));assert.equal((await svc.read('other',{})).requests.length,0);
  const data=(await pg.query("SELECT * FROM leads")).rows;assert.equal(data[0].payload,'FIXTURE_RECORD');assert.equal((await pg.query("SELECT is_active FROM users WHERE id='owner'")).rows[0].is_active,true);
 });
 test('queue exact platform authority, acknowledgment never reports deletion, withdrawal explicit',async()=>{
  await assert.rejects(svc.queue('owner',{}),e=>e.code==='platform_required');
  const q=await svc.queue('master',{});assert.equal(q.items.length,1);assert.equal(q.items[0].subject_user_id,'owner');assert.equal(q.items[0].operation_id,undefined);assert.equal(q.automatic_deletion,false);assert.ok(!JSON.stringify(q).includes(hash));
  const ack=await svc.acknowledge('master',{id:request.id,revision:request.revision,confirm:true});assert.equal(ack.request.status,'acknowledged');assert.equal(ack.request.deletion_completed,false);assert.equal(ack.automatic_deletion,false);
  await assert.rejects(svc.withdraw('other',{id:request.id,revision:ack.request.revision,confirm:true,password}),e=>e.code==='request_unavailable');
  await assert.rejects(svc.withdraw('owner',{id:request.id,revision:request.revision,confirm:true,password}),e=>e.code==='revision_conflict');
  delete process.env.NATIVE_PRIVACY_INTAKE_ENABLED;
  const withdrawn=await svc.withdraw('owner',{id:request.id,revision:ack.request.revision,confirm:true,password});assert.equal(withdrawn.request.status,'withdrawn');assert.equal((await svc.queue('master',{})).items.length,0);assert.equal((await svc.read('owner',{})).requests[0].status,'withdrawn');assert.equal((await pg.query("SELECT count(*)::int AS n FROM users")).rows[0].n,4);
 });
 test('receipt and retire even when pilot disabled, no late request and rate cooldown',async()=>{
  const operation='3'.repeat(32);assert.equal((await svc.receipt('owner',{operation_id:operation,retire:false})).outcome,'unconfirmed');
  assert.equal((await svc.receipt('owner',{operation_id:operation,retire:true})).outcome,'retired');
  process.env.NATIVE_PRIVACY_INTAKE_ENABLED='true';assert.equal((await svc.create('owner',body('3'))).outcome,'retired');
  assert.equal((await svc.create('owner',body('4','wrong-fixture'))).outcome,'password_invalid');
  assert.equal((await svc.create('owner',body('5'))).outcome,'rate_limited');assert.equal((await svc.read('owner',{})).requests.length,1);
 });
 test('HTTP auth, exact subject authority, no delete endpoint, no-store',async()=>{
  const express=require('express');const routes=load('../src/routes/nativePrivacyIntake.ts',{express,'../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.userId=req.headers['x-fixture-admin']==='yes'?'master':'owner';req.user={role:req.userId==='master'?'admin':'org',account_kind:req.userId==='master'?'platform':'org',credential_type:req.headers['x-fixture-staff']==='yes'?'estoque':undefined};next();}},'../config/identity':{isPlatformPrincipal:u=>u.account_kind==='platform'},'../services/nativePrivacyIntake':mod,'../services/nativeOrderOperations':errors});
  const app=express();app.use(express.json());app.use('/api/privacy-requests-native',routes.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));const origin='http://127.0.0.1:'+server.address().port+'/api/privacy-requests-native';
  const post=(p,h,body)=>fetch(origin+p,{method:'POST',headers:{'Content-Type':'application/json',...h},body:JSON.stringify(body)}),auth={Authorization:'Bearer fixture'};
  try{assert.equal((await post('/read',{},{})).status,401);assert.equal((await post('/read',{...auth,'x-fixture-staff':'yes'},{})).status,403);assert.equal((await post('/read',auth,{user_id:'other'})).status,400);
   const r=await post('/read',auth,{});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).subject_user_id,'owner');assert.equal((await post('/admin/queue',auth,{})).status,403);assert.equal((await post('/admin/queue',{...auth,'x-fixture-admin':'yes'},{})).status,200);assert.equal((await post('/delete',auth,{})).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_PRIVACY_INTAKE_ENABLED;return pg.close();});
}
