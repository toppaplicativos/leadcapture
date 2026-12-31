import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const basic=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const mod=load('../src/services/nativePlatformActions.ts',{'../config/database':db,'./nativeOrderOperations':basic});
 const svc=new mod.NativePlatformActions(),scope={userId:'owner',brandId:'a'},other={userId:'owner',brandId:'b'};
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 CREATE TABLE native_notifications_pilot_brands(user_id text,brand_id text,enabled boolean);
 CREATE TABLE platform_actions(id text primary key,organization_id text,app_context text,assigned_to_user_id text,created_by text,source_event_key text,entity_type text,entity_id text,title text,description text,action_type text,priority text,status text,due_at timestamp,completed_at timestamp,sla_minutes int,requires_confirmation boolean not null default false,requires_evidence boolean not null default false,metadata_json json,created_at timestamp default now(),updated_at timestamp default now());
 CREATE TABLE action_logs(id bigserial primary key,action_id text,user_id text,event_type text,message text,metadata_json jsonb,created_at timestamptz default now());
 INSERT INTO brand_units VALUES ('a','owner','active'),('b','owner','active'),('c','other','active'),('closed','owner','archived');
 INSERT INTO platform_actions(id,organization_id,app_context,assigned_to_user_id,title,description,action_type,priority,status,due_at,requires_evidence,metadata_json) VALUES
 ('a1','a','admin','owner','Responder cliente','Abra o atendimento e confira a resposta.','reply_lead','high','open',now()-interval '1 minute',false,'{"deep_link":"https://evil.invalid","secret":"private"}'),
 ('a2','a','admin','owner','Revisar evidência','A evidência está pendente.','generic','critical','waiting',now()+interval '1 day',true,'{}'),
 ('a3','a','admin','owner','Conferir estoque','Contagem da loja.','update_stock','normal','in_progress',null,false,'{}'),
 ('a4','a','admin','owner','Concluída','Encerrada anteriormente.','generic','low','completed',null,false,'{}'),
 ('b1','b','admin','owner','PRIVATE OTHER BRAND','Outra marca.','generic','critical','open',null,false,'{}'),
 ('foreign','a','admin','other','PRIVATE OTHER USER','Dono divergente.','generic','high','open',null,false,'{}'),
 ('affiliate','a','affiliate','owner','PRIVATE OTHER APP','Aplicativo divergente.','generic','high','open',null,false,'{}'),
 ('fallback','owner','admin','owner','PRIVATE OWNER FALLBACK','Sem marca.','generic','high','open',null,false,'{}');
 UPDATE platform_actions SET completed_at=now() WHERE id='a4';
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-platform-actions.sql',import.meta.url),'utf8'));
 const list=(filter='open',s=scope)=>svc.list(s,{filter,search:'',offset:0});
 const op=()=>crypto.randomBytes(16).toString('hex');
 const pick=async key=>(await list('all')).items.find(x=>x.id===key);
 test('exact org/assignee/admin, priority/SLA, safe fields and evidence gating',async()=>{
  const a=await list();assert.equal(a.counts.open,3);assert.equal(a.counts.overdue,1);assert.equal(a.counts.closed,1);
  assert.deepEqual(Array.from(a.items,x=>x.id),['a2','a1','a3']);assert.equal(a.items[1].route,'/mensagens');assert.equal(a.items[1].overdue,true);
  assert.ok(!JSON.stringify(a).includes('PRIVATE'));assert.ok(!JSON.stringify(a).includes('evil.invalid'));assert.ok(!JSON.stringify(a).includes('private'));
  assert.equal((await list('open',other)).items[0].id,'b1');assert.equal((await list('overdue')).items.length,1);
  assert.equal((await list('closed')).items[0].id,'a4');await assert.rejects(list('open',{userId:'other',brandId:'a'}),e=>e.code==='brand_scope_required');
 });
 test('explicit pilot, scoped revision and idempotent state receipt; evidence cannot be bypassed',async()=>{
  let a=await pick('a1'),input={operation_id:op(),revision:a.revision,status:'in_progress',confirm:true};
  await assert.rejects(svc.transition(scope,'a1',input),e=>e.code==='pilot_disabled');
  process.env.NATIVE_PLATFORM_ACTIONS_ENABLED='true';await pg.exec("INSERT INTO native_notifications_pilot_brands VALUES ('owner','a',true)");
  for(const key of ['b1','foreign','affiliate','fallback'])await assert.rejects(svc.transition(scope,key,{...input,operation_id:op()}),e=>e.code==='task_not_found');
  const accepted=await svc.transition(scope,'a1',input);assert.equal(accepted.state,'committed');assert.equal(accepted.task.status,'in_progress');
  assert.equal((await svc.transition(scope,'a1',input)).task.revision,accepted.task.revision);
  assert.equal((await svc.recover(scope,{operation_id:input.operation_id,retire:false})).state,'committed');
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM action_logs")).rows[0].n,1);
  await assert.rejects(svc.transition(scope,'a1',{...input,operation_id:op(),status:'completed'}),e=>e.code==='revision_conflict');
  const evidence=await pick('a2');assert.ok(!evidence.actions.includes('completed'));
  await assert.rejects(svc.transition(scope,'a2',{operation_id:op(),revision:evidence.revision,status:'completed',note:'não é prova',confirm:true}),e=>e.code==='evidence_required');
  a=await pick('a1');
  const completed=await svc.transition(scope,'a1',{operation_id:op(),revision:a.revision,status:'completed',note:'Conferido no atendimento QA.',confirm:true});
  assert.equal(completed.task.completion_note,'Conferido no atendimento QA.');assert.equal(completed.task.status,'completed');
  const row=(await pg.query("SELECT metadata_json,status FROM platform_actions WHERE id='a1'")).rows[0];
  assert.equal(row.metadata_json.secret,'private');assert.equal(row.metadata_json.completion_notes,'Conferido no atendimento QA.');
  assert.equal((await pg.query("SELECT status FROM platform_actions WHERE id='b1'")).rows[0].status,'open');
 });
 test('recovery tombstone fences delayed submission; no side effects from unknown read',async()=>{
  const a=await pick('a3'),operation_id=op();
  assert.equal((await svc.recover(scope,{operation_id,retire:false})).state,'unknown');
  assert.equal((await svc.recover(scope,{operation_id,retire:true})).state,'retired');
  await assert.rejects(svc.transition(scope,'a3',{operation_id,revision:a.revision,status:'completed',confirm:true}),e=>e.code==='operation_conflict');
  assert.equal((await pick('a3')).status,'in_progress');
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM action_logs")).rows[0].n,2);
 });
 test('HTTP only explicit owner/marca, no-store and safe action state',async()=>{
  const express=require('express');
  const routes=load('../src/routes/nativePlatformActions.ts',{
   express,'../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:req.headers['x-fixture-user']||'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:req.user.userId,ownerUserId:req.user.userId,isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativePlatformActions':mod,'../services/nativeOrderOperations':basic,
  });
  const app=express();app.use(express.json());app.use('/api/platform-actions-native',routes.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,headers,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/platform-actions-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{assert.equal((await post('/list',{},{})).status,401);assert.equal((await post('/list',{Authorization:'Bearer fixture'},{})).status,403);
    assert.equal((await post('/list',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);
    const r=await post('/list',auth,{filter:'all'});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).brand_id,'a');
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_PLATFORM_ACTIONS_ENABLED;return pg.close();});
}
