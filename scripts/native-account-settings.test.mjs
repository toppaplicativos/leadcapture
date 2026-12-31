import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript'),bcrypt=require('bcryptjs');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const errors=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativeAccountSettings.ts',{'../config/database':db,'./nativeOrderOperations':errors});
 const svc=new mod.NativeAccountSettings(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'},other={userId:'other',brandId:'c'};
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text,name text,slug text,is_default boolean);
 INSERT INTO brand_units VALUES('a','owner','active','Aurora QA','aurora',true),('b','owner','active','Linha QA','linha',false),('c','other','active','OTHER','other',true),('d','owner','suspended','Pausa','pausa',false);
 CREATE TABLE users(id text primary key,name text,email text,phone text,role text,account_kind text,is_active boolean,is_super_admin boolean,password_hash text,updated_at timestamptz default now());
 CREATE TABLE user_brand_context(user_id text primary key,active_brand_id text);
 INSERT INTO user_brand_context VALUES('owner','a'),('other','c');
 `);
 // Random fixture credentials are not real account data.
 const old='QA-'+crypto.randomBytes(12).toString('hex'),next='QA-'+crypto.randomBytes(12).toString('hex'),hash=await bcrypt.hash(old,12);
 await pg.query("INSERT INTO users(id,name,email,phone,role,account_kind,is_active,is_super_admin,password_hash) VALUES ('owner','Pessoa QA','owner@example.invalid',null,'org','org',true,false,$1),('other','Outra QA','other@example.invalid',null,'org','org',true,false,$1),('admin','Admin QA','admin@example.invalid',null,'admin','org',true,true,$1)",[hash]);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-account-settings.sql',import.meta.url),'utf8'));
 test('account and brands scoped, no password hash, immutable email and role, opt-in guarded revision',async()=>{
  const initial=await svc.read(a,{});assert.equal(initial.scope,'account_org');assert.equal(initial.profile.email,'owner@example.invalid');assert.equal(initial.brands.length,3);assert.equal(initial.active_brand_id,'a');assert.equal(initial.mutation_enabled,false);assert.ok(!JSON.stringify(initial).includes(hash));assert.equal(initial.legacy_sessions_revoked,false);
  const edit={scope:'account_org',revision:initial.profile.revision,confirm:true,name:'Pessoa QA revisada',phone:'+55 85 99999 0000'};
  await assert.rejects(svc.read({userId:'other',brandId:'a'},{}),e=>e.code==='brand_scope_required');await assert.rejects(svc.read({userId:'owner',brandId:'d'},{}),e=>e.code==='brand_scope_required');
  await assert.rejects(svc.save(a,edit),e=>e.code==='pilot_disabled');
  process.env.NATIVE_ACCOUNT_SETTINGS_ENABLED='true';await pg.exec("INSERT INTO native_account_settings_pilot_users VALUES('owner',true)");
  await assert.rejects(svc.save(a,{...edit,email:'bad@example.invalid'}),e=>e.code==='invalid_input');
  await assert.rejects(svc.save(a,{...edit,role:'admin'}),e=>e.code==='invalid_input');
  await assert.rejects(svc.save(other,{...edit}),e=>e.code==='pilot_disabled');
  const saved=await svc.save(a,edit);assert.equal(saved.profile.name,edit.name);assert.notEqual(saved.profile.revision,initial.profile.revision);assert.equal((await svc.read(b,{})).profile.name,edit.name);
  await assert.rejects(svc.save(a,edit),e=>e.code==='revision_conflict');assert.equal((await svc.read(other,{})).profile.name,'Outra QA');
 });
 test('retirement is atomic with write lock; receipt recovery survives disabled pilot, wrong passwords do not change hash',async()=>{
  const revision=(await svc.read(a,{})).profile.revision,body={scope:'account_org',revision,confirm:true,operation_id:'1'.repeat(32),current_password:old,new_password:next};
  assert.equal((await svc.receipt(a,{operation_id:body.operation_id,retire:false})).outcome,'unconfirmed');
  delete process.env.NATIVE_ACCOUNT_SETTINGS_ENABLED;
  assert.equal((await svc.receipt(a,{operation_id:body.operation_id,retire:true})).outcome,'retired');
  process.env.NATIVE_ACCOUNT_SETTINGS_ENABLED='true';
  assert.equal((await svc.password(a,body)).outcome,'retired');assert.equal((await pg.query("SELECT password_hash FROM users WHERE id='owner'")).rows[0].password_hash,hash);
  assert.equal((await svc.password(a,{...body,operation_id:'2'.repeat(32),current_password:'wrong-fixture-value'})).outcome,'current_password_invalid');
  assert.equal((await pg.query("SELECT attempts FROM native_account_password_rate WHERE user_id='owner'")).rows[0].attempts,1);
  assert.equal((await svc.receipt(other,{operation_id:body.operation_id,retire:false})).outcome,'unconfirmed');
 });
 test('successful password change uses bcrypt, durable idempotent receipt and does not claim legacy revocation',async()=>{
  const revision=(await svc.read(a,{})).profile.revision,body={scope:'account_org',revision,confirm:true,operation_id:'3'.repeat(32),current_password:old,new_password:next};
  const result=await svc.password(a,body);assert.equal(result.outcome,'committed');assert.equal(result.legacy_sessions_revoked,false);
  const stored=(await pg.query("SELECT password_hash FROM users WHERE id='owner'")).rows[0].password_hash;assert.ok(await bcrypt.compare(next,stored));assert.ok(!(await bcrypt.compare(old,stored)));
  assert.equal((await svc.password(a,body)).outcome,'committed');assert.equal((await svc.receipt(b,{operation_id:body.operation_id,retire:true})).outcome,'committed');
  const records=(await pg.query('SELECT * FROM native_account_password_receipts')).rows;assert.ok(!JSON.stringify(records).includes(old));assert.ok(!JSON.stringify(records).includes(next));assert.ok(!JSON.stringify(records).includes(stored));
  const nowRev=(await svc.read(a,{})).profile.revision;
  for(const n of ['4','5'])assert.equal((await svc.password(a,{...body,revision:nowRev,operation_id:n.repeat(32),current_password:old,new_password:old+'new'})).outcome,'current_password_invalid');
  assert.equal((await svc.password(a,{...body,revision:nowRev,operation_id:'6'.repeat(32),current_password:next,new_password:old})).outcome,'rate_limited');
  assert.equal((await pg.query("SELECT password_hash FROM users WHERE id='owner'")).rows[0].password_hash,stored);
 });
 test('HTTP exact scope, owner role, maintenance and no-store',async()=>{
  const express=require('express');const routes=load('../src/routes/nativeAccountSettings.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async(_u,b)=>({brand:{active:true},maintenance_mode:b==='b'})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeAccountSettings':mod,'../services/nativeOrderOperations':errors});
  const app=express();app.use(express.json());app.use('/api/account-settings-native',routes.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,headers,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/account-settings-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{assert.equal((await post('/read',{},{})).status,401);assert.equal((await post('/read',{Authorization:'Bearer fixture'},{})).status,403);assert.equal((await post('/read',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);assert.equal((await post('/read',{...auth,'x-brand-id':'b'},{})).status,403);
   const r=await post('/read',auth,{});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).email_editable,false);assert.equal((await post('/email',auth,{})).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_ACCOUNT_SETTINGS_ENABLED;return pg.close();});
}
