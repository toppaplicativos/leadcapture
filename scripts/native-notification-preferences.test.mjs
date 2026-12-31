import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const base=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativeNotificationPreferences.ts',{'../config/database':db,'./nativeOrderOperations':base});
 const svc=new mod.NativeNotificationPreferences(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 CREATE TABLE notification_event_types(event_key text primary key,name text,description text,category text,app_target text,default_priority text,default_channel text,can_push boolean,can_sound boolean,can_be_disabled_by_user boolean,is_critical boolean,sound_key text,is_active boolean,updated_at timestamptz default now());
 CREATE TABLE notification_user_preferences(id text primary key,user_id text,app_context text,event_key text,category text,push_enabled boolean,in_app_enabled boolean,sound_enabled boolean,email_enabled boolean,silent_hours_enabled boolean,updated_at timestamptz default now(),UNIQUE(user_id,app_context,event_key));
 CREATE TABLE push_subscriptions(id text primary key,user_id text,app_context text,is_active boolean,permission_status text,push_endpoint text,push_auth text);
 INSERT INTO brand_units VALUES ('a','owner','active'),('b','owner','active'),('c','other','active');
 INSERT INTO notification_event_types(event_key,name,description,category,app_target,default_priority,default_channel,can_push,can_sound,can_be_disabled_by_user,is_critical,sound_key,is_active) VALUES
 ('new_lead','Novo lead','Captação QA','leads','admin','high','in_app,push',true,true,true,false,'new_lead',true),
 ('order_created','Novo pedido','Venda QA','orders','admin','high','in_app,push',true,true,true,false,'sale',true),
 ('critical_wa','WhatsApp crítico','Segurança','whatsapp','admin','critical','in_app,push',true,true,false,true,'critical',true),
 ('in_app_only','Resumo','Só interno','reports','admin','low','in_app',false,false,true,false,null,true),
 ('affiliate_event','PRIVATE AFFILIATE','Outro app','system','affiliate','low','in_app,push',true,true,true,false,'default',true),
 ('inactive','PRIVATE INACTIVE','Inativo','system','admin','low','in_app,push',true,true,true,false,'default',false);
 INSERT INTO notification_user_preferences(id,user_id,app_context,event_key,category,push_enabled,in_app_enabled,sound_enabled,email_enabled,silent_hours_enabled) VALUES
 ('pa','owner','admin','new_lead','leads',true,true,false,true,false),
 ('pb','other','admin','new_lead','leads',false,false,false,false,true),
 ('pc','owner','affiliate','affiliate_event','system',false,false,false,false,true);
 INSERT INTO push_subscriptions VALUES ('d1','owner','admin',true,'granted','PRIVATE ENDPOINT','PRIVATE AUTH'),('d2','owner','admin',false,'revoked','PRIVATE 2','PRIVATE AUTH'),('d3','owner','affiliate',true,'granted','PRIVATE 3','PRIVATE AUTH'),('d4','other','admin',true,'granted','PRIVATE OTHER','PRIVATE AUTH');
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-notification-preferences.sql',import.meta.url),'utf8'));
 const list=(s=a)=>svc.list(s,{}),pick=(x,k)=>x.events.find(e=>e.event_key===k);
 const save=(changes,s=a)=>svc.save(s,{scope:'account_admin',confirm:true,changes});
 test('account-wide same principal across brands, active admin catalog, exact channel capabilities and private device count only',async()=>{
  const x=await list();assert.equal(x.scope,'account_admin');assert.equal(x.events.length,4);assert.equal(x.registered_admin_devices,1);assert.equal(x.native_push_enabled,false);assert.equal(x.native_device_registration,'pending_brand_isolation');
  assert.equal(pick(x,'new_lead').channels.sound_enabled.value,false);
  assert.equal(pick(x,'critical_wa').channels.push_enabled.mandatory,true);
  assert.equal(pick(x,'in_app_only').channels.push_enabled.supported,false);
  const raw=JSON.stringify(x);assert.ok(!raw.includes('PRIVATE'));assert.ok(!raw.includes('push_endpoint'));assert.ok(!raw.includes('push_auth'));
  assert.equal(pick(await list(b),'new_lead').revision,pick(x,'new_lead').revision);
  await assert.rejects(list({userId:'other',brandId:'a'}),e=>e.code==='brand_scope_required');
 });
 test('account pilot gate, explicit scope, protected mandatory/unsupported flags and atomic canonical updates',async()=>{
  let x=await list(),lead=pick(x,'new_lead'),order=pick(x,'order_created');
  await assert.rejects(save([{event_key:lead.event_key,revision:lead.revision,patch:{push_enabled:false}}]),e=>e.code==='pilot_disabled');
  process.env.NATIVE_NOTIFICATION_PREFERENCES_ENABLED='true';
  await pg.exec("INSERT INTO native_notification_preference_pilot_users VALUES ('owner',true)");
  x=await list();lead=pick(x,'new_lead');order=pick(x,'order_created');const critical=pick(x,'critical_wa'),only=pick(x,'in_app_only');
  await assert.rejects(svc.save(a,{scope:'brand',confirm:true,changes:[{event_key:lead.event_key,revision:lead.revision,patch:{push_enabled:false}}]}),e=>e.code==='confirmation_required');
  await assert.rejects(save([{event_key:critical.event_key,revision:critical.revision,patch:{push_enabled:false}}]),e=>e.code==='mandatory_event');
  await assert.rejects(save([{event_key:critical.event_key,revision:critical.revision,patch:{sound_enabled:false}}]),e=>e.code==='mandatory_event');
  await assert.rejects(save([{event_key:only.event_key,revision:only.revision,patch:{push_enabled:true}}]),e=>e.code==='unsupported_channel');
  await assert.rejects(save([{event_key:lead.event_key,revision:lead.revision,patch:{email_enabled:false}}]),e=>e.code==='invalid_input');
  await assert.rejects(save([{event_key:lead.event_key,revision:lead.revision,patch:{push_enabled:false}},{event_key:order.event_key,revision:'a'.repeat(64),patch:{sound_enabled:false}}]),e=>e.code==='revision_conflict');
  assert.equal(pick(await list(),'new_lead').channels.push_enabled.value,true);
  const result=await save([{event_key:lead.event_key,revision:lead.revision,patch:{push_enabled:false}},{event_key:order.event_key,revision:order.revision,patch:{sound_enabled:false}}]);
  assert.equal(pick(result,'new_lead').channels.push_enabled.value,false);assert.equal(pick(result,'order_created').channels.sound_enabled.value,false);
  assert.equal(pick(await list(b),'new_lead').channels.push_enabled.value,false);
  const original=(await pg.query("SELECT email_enabled,silent_hours_enabled FROM notification_user_preferences WHERE id='pa'")).rows[0];assert.equal(original.email_enabled,true);assert.equal(original.silent_hours_enabled,false);
  const other=(await pg.query("SELECT push_enabled FROM notification_user_preferences WHERE id='pb'")).rows[0];assert.equal(other.push_enabled,false);
  await assert.rejects(save([{event_key:lead.event_key,revision:lead.revision,patch:{push_enabled:true}}]),e=>e.code==='revision_conflict');
 });
 test('HTTP exact scope and no mutation of other apps; list discloses no endpoints',async()=>{
  const express=require('express');
  const routes=load('../src/routes/nativeNotificationPreferences.ts',{
   express,'../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeNotificationPreferences':mod,'../services/nativeOrderOperations':base,
  });
  const app=express();app.use(express.json());app.use('/api/notification-preferences-native',routes.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,headers,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/notification-preferences-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{
   assert.equal((await post('/list',{},{})).status,401);assert.equal((await post('/list',{Authorization:'Bearer fixture'},{})).status,403);
   assert.equal((await post('/list',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);
   const r=await post('/list',auth,{});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');const data=await r.json();assert.equal(data.scope,'account_admin');assert.equal(data.brand_id,'a');assert.ok(!JSON.stringify(data).includes('PRIVATE'));
   assert.equal((await post('/save',auth,{scope:'account_admin',confirm:false,changes:[]})).status,400);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_NOTIFICATION_PREFERENCES_ENABLED;return pg.close();});
}
