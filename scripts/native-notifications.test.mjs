import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const basic=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativeNotifications.ts',{'../config/database':db,'./nativeOrderOperations':basic});
 const svc=new mod.NativeNotifications(),scope={userId:'owner',brandId:'a',includeOrders:true},other={userId:'owner',brandId:'b',includeOrders:true};
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 CREATE TABLE storefront_stores(id text primary key,owner_user_id text,brand_id text);
 CREATE TABLE notifications(id text primary key,user_id text,brand_id text,app_target text,store_id text,expires_at timestamp,created_at timestamp not null,updated_at timestamp,read_at timestamp,title text,message text,priority text,category text,event text,is_read boolean not null default false,is_archived boolean not null default false,action_required boolean not null default false,deep_link text,metadata_json jsonb);
 CREATE TABLE native_order_control(order_id text primary key,user_id text,brand_id text,stage text);
 CREATE TABLE native_order_notices(id text primary key,user_id text,brand_id text,order_id text,event text,created_at timestamptz);
 INSERT INTO brand_units VALUES ('a','owner','active'),('b','owner','active'),('c','other','active'),('closed','owner','archived');
 INSERT INTO storefront_stores VALUES ('sa','owner','a'),('sb','owner','b'),('sc','other','c');
 INSERT INTO notifications(id,user_id,brand_id,app_target,store_id,created_at,title,message,priority,category,event,action_required,deep_link,metadata_json) VALUES
 ('n1','owner','a','admin','sa','2026-12-29 02:00:00.123456','WhatsApp desconectado','Verifique a seção','critical','whatsapp','whatsapp_disconnected',true,'https://evil.invalid/secret','{"private":"no"}'),
 ('n2','owner','a','admin',null,'2026-12-29 02:00:00.123456','Cliente respondeu','Uma conversa aguarda você','high','leads','client_replied',true,'/admin?token=private','{}'),
 ('b1','owner','b','admin','sb','2026-12-29 02:00:00','Outra marca','PRIVATE B','critical','clients','client_registered',true,null,'{}'),
 ('foreign','other','a','admin','sa','2026-12-29 02:00:00','Outro dono','PRIVATE OWNER','high','orders','new_sale',false,null,'{}'),
 ('unscoped','owner',null,'admin',null,'2026-12-29 02:00:00','Sem marca','PRIVATE UNKNOWN','critical','system','x',true,null,'{}'),
 ('wrong-store','owner','a','admin','sb','2026-12-29 02:00:00','Loja divergente','PRIVATE STORE','critical','orders','new_sale',true,null,'{}'),
 ('affiliate','owner','a','affiliate','sa','2026-12-29 02:00:00','Outro aplicativo','PRIVATE APP','high','system','x',false,null,'{}'),
 ('expired','owner','a','admin','sa','2026-12-29 02:00:00','Expirada','PRIVATE EXPIRED','low','system','x',false,null,'{}');
 UPDATE notifications SET expires_at=(now() AT TIME ZONE 'UTC')-interval '1 minute' WHERE id='expired';
 INSERT INTO native_order_control VALUES ('oa','owner','a','awaiting_payment'),('ob','owner','b','awaiting_payment'),('oc','owner','a','paid_manual');
 INSERT INTO native_order_notices VALUES ('o1','owner','a','oa','awaiting_payment','2026-12-29 02:00:00.123456+00'),('o2','owner','b','ob','awaiting_payment','2026-12-29 02:00:00+00'),('old','owner','a','oc','awaiting_payment','2026-12-29 01:00:00+00'),('bad-order','owner','a','ob','awaiting_payment','2026-12-29 02:00:00+00');
 INSERT INTO notifications(id,user_id,brand_id,app_target,created_at,title,message,priority,category,event)
 SELECT 'batch-'||gs,'owner','a','admin','2026-12-28 01:00:00.123456','Resumo '||gs,'Relatório da organização','low','reports','daily_summary' FROM generate_series(1,28) gs;
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-notifications.sql',import.meta.url),'utf8'));
 const list=(filter='all',search='',cursor=null,s=scope)=>svc.list(s,{filter,search,cursor});
 test('exact owner + brand + app + store scope, safe metadata, stable pagination and real pending order flag',async()=>{
  const a=await list();assert.equal(a.counts.all,32);assert.equal(a.counts.unread,32);assert.equal(a.counts.critical,1);assert.equal(a.counts.action,3);
  assert.equal(a.items.length,25);assert.ok(a.next_cursor);
  const summary=await svc.summary(scope,{});assert.equal(summary.unread,32);assert.equal(summary.partial,false);assert.ok(!JSON.stringify(summary).includes('WhatsApp'));
  const b=await list('all','',a.next_cursor);assert.equal(b.items.length,7);assert.equal(new Set([...a.items,...b.items].map(n=>n.source+':'+n.id)).size,32);
  assert.equal(a.items.find(n=>n.id==='n1').route,'/whatsapp');assert.equal(a.items.find(n=>n.id==='n2').route,'/mensagens');
  for(const secret of ['PRIVATE','deep_link','metadata_json','evil.invalid','token='])assert.ok(!JSON.stringify(a).includes(secret));
  assert.equal(a.items.find(n=>n.id==='old').action_required,false);
  assert.equal((await list('action')).items.length,3);
  assert.equal((await list('all','WhatsApp')).items.length,1);
  assert.equal((await svc.list(scope,{filter:'all',category:'orders'})).items.length,2);
  assert.equal((await list('all','',null,other)).counts.all,2);
  await assert.rejects(list('all','',null,{...scope,userId:'other'}),e=>e.code==='brand_scope_required');
  await assert.rejects(list('all','', 'bad'),e=>e.code==='invalid_cursor');
  await assert.rejects(svc.list(scope,{filter:'all',brand_id:'b'}),e=>e.code==='invalid_input');
 });
 test('mutations disabled until exact pilot, read/unread/archive/restore idempotent and scoped',async()=>{
  await assert.rejects(svc.change(scope,'legacy','n1',{action:'read'}),e=>e.code==='pilot_disabled');
  process.env.NATIVE_NOTIFICATIONS_ENABLED='true';
  await pg.exec("INSERT INTO native_notifications_pilot_brands VALUES ('owner','a',true)");
  assert.equal((await list()).mutation_enabled,true);
  for(const key of ['b1','foreign','unscoped','wrong-store','affiliate','expired'])await assert.rejects(svc.change(scope,'legacy',key,{action:'archive'}),e=>e.code==='notice_not_found');
  await assert.rejects(svc.change(scope,'order','o2',{action:'read'}),e=>e.code==='notice_not_found');
  await svc.change(scope,'legacy','n1',{action:'read'});await svc.change(scope,'legacy','n1',{action:'read'});
  assert.equal((await list('unread')).counts.unread,31);
  await svc.change(scope,'legacy','n1',{action:'unread'});
  await svc.change(scope,'legacy','n2',{action:'archive'});
  assert.equal((await list('archived')).items[0].id,'n2');
  await svc.change(scope,'legacy','n2',{action:'restore'});
  await svc.change(scope,'order','o1',{action:'read'});
  await svc.change(scope,'order','o1',{action:'archive'});
  assert.equal((await list('archived')).items[0].source,'order');
  await svc.change(scope,'order','o1',{action:'restore'});
  assert.equal((await list()).items.find(n=>n.id==='o1').read,true);
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM native_notification_order_state")).rows[0].n,1);
  assert.equal((await pg.query("SELECT stage FROM native_order_control WHERE order_id='oa'")).rows[0].stage,'awaiting_payment');
  const foreign=(await pg.query("SELECT is_read,is_archived FROM notifications WHERE id='b1'")).rows[0];assert.equal(foreign.is_read,false);assert.equal(foreign.is_archived,false);
 });
 test('bulk read uses confirmed snapshot cutoff, respects archives, both sources and other brands',async()=>{
  await svc.change(scope,'legacy','n2',{action:'archive'});
  const before=(await list()).as_of;
  await pg.query("INSERT INTO notifications(id,user_id,brand_id,app_target,created_at,title,message,priority,category,event) VALUES ('newer','owner','a','admin',$1::timestamptz AT TIME ZONE 'UTC'+interval '1 second','Novo','Posterior','medium','system','x')",[before]);
  await assert.rejects(svc.readAll(scope,{confirm:false,before}),e=>e.code==='confirmation_required');
  const result=await svc.readAll(scope,{confirm:true,before});assert.ok(result.affected>0);
  assert.equal((await svc.readAll(scope,{confirm:true,before})).affected,0);
  const after=await list('unread');assert.equal(after.items.length,1);assert.equal(after.items[0].id,'newer');
  assert.equal((await list('archived')).items[0].read,false);
  assert.equal((await list('all','',null,other)).counts.unread,2);
 });
 test('missing source marked unavailable; catalog off does not expose order notices',async()=>{
  assert.equal((await list('all','',null,{...scope,includeOrders:false})).sources.order,'module_disabled');
  await pg.exec("ALTER TABLE native_notification_order_state RENAME TO qa_state_hidden");
  let r=await list();assert.equal(r.sources.order,'unavailable');assert.ok(r.items.every(x=>x.source==='legacy'));
  await pg.exec("ALTER TABLE qa_state_hidden RENAME TO native_notification_order_state");
 });
 test('HTTP auth, explicit scope, no-store and owner-only; no raw URLs',async()=>{
  const express=require('express');
  const routes=load('../src/routes/nativeNotifications.ts',{
   express,'../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:req.headers['x-fixture-user']||'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:req.user.userId,ownerUserId:req.user.userId,isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeNotifications':mod,'../services/nativeOrderOperations':basic,
  });
  const app=express();app.use(express.json());app.use('/api/notifications-native',routes.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,headers,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/notifications-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{
   assert.equal((await post('/list',{},{})).status,401);
   assert.equal((await post('/list',{Authorization:'Bearer fixture'},{})).status,403);
   assert.equal((await post('/list',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);
   assert.equal((await post('/list',{...auth,'x-fixture-user':'other'},{})).status,403);
   const r=await post('/list',auth,{filter:'all'});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).brand_id,'a');
   assert.equal((await post('/legacy/b1/state',auth,{action:'archive'})).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_NOTIFICATIONS_ENABLED;return pg.close();});
}
