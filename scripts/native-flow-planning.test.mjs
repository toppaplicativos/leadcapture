import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const errors=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const flowTypes=load('../src/services/flowTypes.ts');
 const mod=load('../src/services/nativeFlowPlanning.ts',{'../config/database':db,'./nativeOrderOperations':errors,'./flowTypes':flowTypes});
 const svc=new mod.NativeFlowPlanning(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active');
 CREATE TABLE flow_automations(id text primary key,user_id text,brand_id text,name text,status text,description text,published_version int,updated_at timestamptz default now(),nodes_json jsonb,connections_json jsonb);
 CREATE TABLE flow_automation_executions(id text primary key,flow_id text,user_id text,brand_id text,status text,trigger_subtype text,published_version int,started_at timestamptz,finished_at timestamptz,contact_key text,context_json jsonb);
 INSERT INTO flow_automations(id,user_id,brand_id,name,status,description,published_version,nodes_json,connections_json) VALUES
 ('ha','owner','a','Jornada de atendimento','active','Estrutura registrada',3,'[{"id":"start","type":"trigger","subtype":"message_received","label":"Entrada","data":{"token":"SECRET_CONFIG"}},{"id":"end","type":"end","subtype":"completed","label":"Fim","data":{}}]','[{"id":"edge","from":"start","fromHandle":"default","to":"end"}]'),
 ('hb','owner','b','SECRET_BRAND','active','Outra',2,'[]','[]'),('hc','other','a','SECRET_OWNER','active','Outra',1,'[]','[]'),('hn','owner',null,'SECRET_NULL','active','Outra',1,'[]','[]');
 INSERT INTO flow_automation_executions VALUES('ra','ha','owner','a','completed','message_received',3,now(),now(),'SECRET_CONTACT','{"private":"SECRET_CTX"}'),('rb','ha','owner','b','failed','message_received',2,now(),now(),'SECRET_OTHER','{}');
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-flow-planning.sql',import.meta.url),'utf8'));
 const u=n=>n.toString(16).padStart(32,'0');
 const [start,cond,act,wait,endYes,endNo]=[1,2,3,4,5,6].map(u),pid=u(101),op=u(102);
 const node=(id,type,subtype,label,data)=>({id,type,subtype,label,data}),edge=(id,from,fromHandle,to)=>({id:u(id),from,fromHandle,to});
 const g={nodes:[node(start,'trigger','message_received','Entrada',{}),node(cond,'condition','score_check','Score mínimo',{threshold:70}),node(act,'action','send_message','Oferta planejada',{note:'Sem envio'}),node(wait,'wait','wait_reply','Aguardar resposta',{note:'Aguardar no futuro'}),node(endYes,'end','completed','Fim positivo',{}),node(endNo,'end','cancelled','Fim alternativo',{})],connections:[edge(11,start,'main',cond),edge(12,cond,'yes',act),edge(13,cond,'no',endNo),edge(14,act,'main',wait),edge(15,wait,'main',endYes)]};
 const scenario={score:75,order_value:150,tags:['interessado'],status:'novo',city:'Fortaleza',payment_method:'pix',resume_waits:true,confirmation:'yes'};
 const body={id:pid,operation_id:op,version:0,title:'Jornada QA',description:'Laboratório de caminhos',archived:false,graph:g,confirm:true};
 test('legacy graph exact brand, no null/other scope, configuration and contact records omitted',async()=>{
  const list=await svc.list(a,{});assert.equal(list.history.length,1);assert.equal(list.history[0].id,'ha');assert.equal(list.mutation_enabled,false);assert.equal(list.execution_enabled,false);
  const h=await svc.detail(a,{id:'ha'});assert.equal(h.flow.nodes.length,2);assert.equal(h.flow.connections[0].fromHandle,'main');assert.equal(h.runs.length,1);assert.ok(!JSON.stringify(h).includes('SECRET'));
  for(const id of ['hb','hc','hn'])await assert.rejects(svc.detail(a,{id}),e=>e.code==='flow_not_found');
  await assert.rejects(svc.list({userId:'other',brandId:'a'},{}),e=>e.code==='brand_scope_required');
 });
 test('canonical graph validation, static yes/no routes, wait gate, no side effects',async()=>{
  const v=await svc.validate(a,{graph:g});assert.equal(v.valid,true);assert.equal(v.execution_enabled,false);
  const x=await svc.simulate(a,{graph:g,scenario,synthetic:true});assert.equal(x.outcome,'ended');assert.equal(x.actions_executed,0);assert.equal(x.trace.length,5);assert.equal(x.trace[1].handle,'yes');assert.equal(x.trace[2].effect,'action_not_executed');assert.equal(x.trace[3].effect,'synthetic_resume');
  const no=await svc.simulate(a,{graph:g,scenario:{...scenario,score:30},synthetic:true});assert.equal(no.trace[1].handle,'no');assert.equal(no.trace.at(-1).node_id,endNo);assert.equal(no.actions_executed,0);
  const waiting=await svc.simulate(a,{graph:g,scenario:{...scenario,resume_waits:false},synthetic:true});assert.equal(waiting.outcome,'waiting_user');assert.equal(waiting.trace.at(-1).node_id,wait);
  const incomplete={...g,connections:g.connections.filter(c=>c.fromHandle!=='no')};
  const missing=await svc.simulate(a,{graph:incomplete,scenario,synthetic:true});assert.equal(missing.valid,false);assert.equal(missing.trace.length,0);assert.ok(missing.errors.length>=1);
  const cyclic={...g,connections:g.connections.map(c=>c.from===wait?{...c,to:cond}:c)};
  await assert.rejects(svc.validate(a,{graph:cyclic}),e=>e.code==='graph_cycle');
  await assert.rejects(svc.simulate(a,{graph:g,scenario,synthetic:false}),e=>e.code==='synthetic_required');
  const dyn={...g,nodes:g.nodes.map(n=>n.id===cond?{...n,subtype:'custom_expr',data:{expr:'not executed'}}:n)};
  await assert.rejects(svc.validate(a,{graph:dyn}),e=>e.code==='invalid_node');
  assert.equal((await pg.query('SELECT COUNT(*)::int AS n FROM flow_automation_executions')).rows[0].n,2);
 });
 test('isolated design pilot, revision, idempotent receipt, archive/restore; engine rows untouched',async()=>{
  await assert.rejects(svc.save(a,body),e=>e.code==='pilot_disabled');
  process.env.NATIVE_FLOW_PLANNING_ENABLED='true';await pg.exec("INSERT INTO native_flow_plan_pilot_brands VALUES('owner','a',true)");
  await assert.rejects(svc.save(b,body),e=>e.code==='pilot_disabled');
  await assert.rejects(svc.save(a,{...body,published:true}),e=>e.code==='invalid_input');
  const r=await svc.save(a,body);assert.equal(r.receipt.version,1);
  const repeat=await svc.save(a,body);assert.equal(repeat.receipt.version,1);
  await assert.rejects(svc.save(a,{...body,title:'Different'}),e=>e.code==='idempotency_conflict');
  await assert.rejects(svc.save(a,{...body,operation_id:u(103)}),e=>e.code==='revision_conflict');
  const p=await svc.plan(a,{id:pid});assert.equal(p.plan.graph.nodes.length,6);assert.equal(p.plan.execution_enabled,false);
  await assert.rejects(svc.plan(b,{id:pid}),e=>e.code==='plan_not_found');assert.equal((await svc.receipt(b,{operation_id:op})).receipt,null);
  const revise={...body,version:1,operation_id:u(103),title:'Revisão QA',graph:{...g,connections:g.connections.filter(e=>e.fromHandle!=='no')}};
  await svc.save(a,revise);assert.equal((await svc.plan(a,{id:pid})).plan.version,2); // incomplete but structurally safe drafts persist
  await svc.save(a,{...revise,version:2,operation_id:u(104),archived:true});assert.equal((await svc.plan(a,{id:pid})).plan.archived,true);
  await svc.save(a,{...revise,version:3,operation_id:u(105),archived:false});assert.equal((await svc.plan(a,{id:pid})).plan.archived,false);
  assert.equal((await svc.receipt(a,{operation_id:op})).receipt.version,1);
  assert.equal((await pg.query("SELECT published_version FROM flow_automations WHERE id='ha'")).rows[0].published_version,3);
 });
 test('HTTP gate for both plan features, no publish or execute endpoints',async()=>{
  const express=require('express');const routes=load('../src/routes/nativeFlowPlanning.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async(_u,b)=>({brand:{active:true},maintenance_mode:false,modules:{flow_builder:true,automations:true},features:{flow_builder:b!=='b',automations:true}})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeFlowPlanning':mod,'../services/nativeOrderOperations':errors});
  const app=express();app.use(express.json());app.use('/api/flows-native',routes.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,headers,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/flows-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{assert.equal((await post('/list',{},{})).status,401);assert.equal((await post('/list',{Authorization:'Bearer fixture'},{})).status,403);assert.equal((await post('/list',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);assert.equal((await post('/list',{...auth,'x-brand-id':'b'},{})).status,403);
   const r=await post('/simulate',auth,{graph:g,scenario,synthetic:true});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).actions_executed,0);assert.equal((await post('/publish',auth,{})).status,404);assert.equal((await post('/execute',auth,{})).status,404);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>{delete process.env.NATIVE_FLOW_PLANNING_ENABLED;return pg.close();});
}
