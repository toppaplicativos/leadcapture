import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,Intl,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const sqlCalls=[];const run=async(sql,args=[])=>{sqlCalls.push(sql);let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const errors=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
 const logic=load('../src/services/automationMatchLogic.ts');
 const mod=load('../src/services/nativeAutomationConsole.ts',{'../config/database':db,'./nativeOrderOperations':errors,'./automationMatchLogic':logic});
 const svc=new mod.NativeAutomationConsole(db.getPool,()=>new Date('2026-12-29T12:00:00Z')),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'};
 await pg.exec(`
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active');
 CREATE TABLE automation_definitions(id text primary key,user_id text,brand_id text,nome text,descricao text,ativa boolean,status text,trigger_json jsonb,pipeline_json jsonb,limites_json jsonb,metrics_json jsonb,next_run_at timestamptz,created_at timestamptz default now(),updated_at timestamptz default now(),priority int);
 CREATE TABLE automation_definition_runs(id text primary key,automation_id text,brand_id text,status text,triggered_by text,started_at timestamptz,completed_at timestamptz,duration_ms int,result_json jsonb,error_message text,actor_id text);
 CREATE TABLE automation_catalog(slug text primary key,name text,description text,category text,default_frequency text,default_cron text,default_config jsonb,is_active boolean,sort_order int);
 CREATE TABLE brand_automations(id text primary key,user_id text,brand_id text,catalog_slug text,status text,frequency text,cron_expression text,next_run_at timestamptz,last_run_at timestamptz,run_count int,success_count int,error_count int,config jsonb);
 CREATE TABLE brand_automation_runs(id text primary key,brand_automation_id text,status text,triggered_by text,started_at timestamptz,completed_at timestamptz,duration_ms int,result jsonb,error_message text);
 INSERT INTO automation_catalog VALUES('report','Relatório semanal','Resumo local','reports','weekly','0 8 * * 1','{"private":"SECRET_CATALOG"}',true,1),('post','Publicação','Modelo social','social','daily','0 9 * * *','{}',true,2),('inactive','SECRET_TEMPLATE','Hidden','social','daily',null,'{}',false,3);
 INSERT INTO brand_automations VALUES('ca','owner','a','report','active','weekly','0 8 * * 1',null,null,8,7,1,'{"private":"SECRET_STATE"}'),('cb','owner','b','post','active','daily',null,null,null,99,99,0,'{}');
 INSERT INTO brand_automation_runs VALUES('ra','ca','success','cron',now(),now(),1400,'{"private":"SECRET_RESULT"}','SECRET_ERROR'),('rb','cb','success','cron',now(),now(),9999,'{}','SECRET_OTHER');
 `);
 const add=async(id,user,brand,title,active,status,keyword,action,priority,limit={})=>pg.query(`INSERT INTO automation_definitions(id,user_id,brand_id,nome,descricao,ativa,status,trigger_json,pipeline_json,limites_json,metrics_json,priority) VALUES($1,$2,$3,$4,'Descrição', $5,$6,$7::jsonb,$8::jsonb,$9::jsonb,$10::jsonb,$11)`,[id,user,brand,title,active,status,JSON.stringify({tipo:'evento',plataforma:'instagram',evento:'comentario',palavrasChave:keyword}),JSON.stringify([{ordem:1,tipo:action,config:{private:'SECRET_CONFIG'}}]),JSON.stringify(limit),JSON.stringify({runs:8,sucessos:7,falhas:1,ultimoErro:{mensagem:'SECRET_RAW'}}),priority]);
 await add('d1','owner','a','Oferta específica',true,'live',['promoção'],'enviar_dm_ig',10,{maxPorUsuario:1,cooldownSegundos:3600});
 await add('d2','owner','a','Resposta geral',true,'live',[],'enviar_dm_ig',100);
 await add('d3','owner','a','Comentário público',true,'live',['promocao'],'comentar_ig',20);
 await add('d4','owner','a','Em pausa',false,'pausado',['promoção'],'enviar_dm_ig',1);
 await add('d5','owner','b','SECRET_BRAND',true,'live',['promoção'],'enviar_dm_ig',0);
 await add('d6','other','a','SECRET_OWNER',true,'live',['promoção'],'enviar_dm_ig',0);
 await pg.exec("INSERT INTO automation_definition_runs VALUES('r1','d1','a','success','event',now(),now(),1000,'{}','SECRET_ERROR','SECRET_ACTOR'),('rx','d1','b','error','event',now(),now(),1000,'{}','SECRET_WRONG','SECRET_ACTOR')");
 test('exact scope, catalog metadata only and stored metrics; run join hides actor/result/error',async()=>{
  const r=await svc.list(a,{});assert.equal(r.definitions.length,4);assert.equal(r.catalog.length,2);assert.equal(r.catalog[0].state.id,'ca');assert.equal(r.catalog[1].state,null);assert.equal(r.execution_enabled,false);assert.ok(!JSON.stringify(r).includes('SECRET'));
  const d=await svc.detail(a,{source:'definition',id:'d1'});assert.equal(d.definition.steps[0].configuration_hidden,true);assert.equal(d.runs.length,1);assert.equal(d.runs[0].id,'r1');assert.ok(!JSON.stringify(d).includes('SECRET'));
  const catalog=await svc.detail(a,{source:'catalog',id:'report'});assert.equal(catalog.runs.length,1);assert.ok(!JSON.stringify(catalog).includes('SECRET'));
  await assert.rejects(svc.detail(a,{source:'definition',id:'d5'}),e=>e.code==='automation_not_found');await assert.rejects(svc.list({userId:'other',brandId:'a'},{}),e=>e.code==='brand_scope_required');
 });
 const scenario={event:'comentario',message:'Quero saber da PROMOÇÃO!',synthetic:true,stats:{count_window:0,count_hour:0,count_day:0,seconds_since_success:null}};
 test('actual pure legacy priority/surface, accent matching and limit decisions; no runtime or writes',async()=>{
  const x=await svc.simulate(a,scenario),by=id=>x.results.find(r=>r.id===id);
  assert.equal(x.execution_enabled,false);assert.equal(x.actual_dispatch_unverified,true);assert.equal(x.results.length,4);
  assert.equal(by('d1').outcome,'would_pass_definition_gate');assert.equal(by('d2').outcome,'surface_conflict');assert.equal(by('d3').outcome,'would_pass_definition_gate');assert.equal(by('d4').outcome,'inactive');
  const blocked=await svc.simulate(a,{...scenario,stats:{...scenario.stats,count_window:1,count_hour:1,count_day:1,seconds_since_success:60}});
  assert.equal(blocked.results.find(r=>r.id==='d1').outcome,'cooldown');assert.equal(blocked.results.find(r=>r.id==='d2').outcome,'surface_conflict');assert.equal(blocked.results.find(r=>r.id==='d3').outcome,'would_pass_definition_gate');
  const unmatched=await svc.simulate(a,{...scenario,message:'Outra pergunta'});assert.equal(unmatched.results.find(r=>r.id==='d1').outcome,'keyword_mismatch');assert.equal(unmatched.results.find(r=>r.id==='d2').outcome,'would_pass_definition_gate');
  assert.equal((await svc.simulate(b,scenario)).results.length,1);
  assert.ok(sqlCalls.every(sql=>/^(SELECT|BEGIN|COMMIT|ROLLBACK)/i.test(sql)));
  assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM automation_definition_runs")).rows[0].n,2);
  await assert.rejects(svc.simulate(a,{...scenario,synthetic:false}),e=>e.code==='simulation_input_required');
  await assert.rejects(svc.simulate(a,{...scenario,stats:{...scenario.stats,count_hour:2,count_day:1}}),e=>e.code==='inconsistent_simulation_stats');
 });
 test('four hypothetical scenarios use one snapshot, highlight conflict and cooldown without writes',async()=>{
  const start=sqlCalls.length,x=await svc.simulate(a,scenario,true);
  assert.equal(x.mode,'synthetic_definition_matrix');assert.equal(x.execution_enabled,false);assert.equal(x.actual_dispatch_unverified,true);
  assert.deepEqual(Array.from(x.scenarios,c=>c.key),['custom','first_contact','repeat_recent','saturation']);
  const by=(k,id)=>x.scenarios.find(c=>c.key===k).results.find(r=>r.id===id).outcome;
  assert.equal(by('first_contact','d1'),'would_pass_definition_gate');
  assert.equal(by('repeat_recent','d1'),'cooldown');assert.equal(by('saturation','d1'),'max_por_usuario');
  assert.equal(by('repeat_recent','d2'),'surface_conflict');assert.equal(by('saturation','d3'),'would_pass_definition_gate');
  assert.equal(sqlCalls.slice(start).filter(s=>s.includes("trigger_json->>'tipo'")).length,1);
  assert.ok(sqlCalls.slice(start).every(sql=>/^(SELECT|BEGIN|COMMIT|ROLLBACK)/i.test(sql)));
  assert.ok(!JSON.stringify(x).includes('SECRET'));
 });
 test('HTTP rejects missing auth, scope, affiliate and plan; no execute route',async()=>{
  const express=require('express');const routes=load('../src/routes/nativeAutomationConsole.ts',{express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async(_u,b)=>({brand:{active:true},maintenance_mode:false,modules:{automations:true},features:{automations:b!=='b'}})},
   '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeAutomationConsole':mod,'../services/nativeOrderOperations':errors});
  const app=express();app.use(express.json());app.use('/api/automations-native',routes.default);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const post=(path,headers,body)=>fetch('http://127.0.0.1:'+server.address().port+'/api/automations-native'+path,{method:'POST',headers:{'Content-Type':'application/json',...headers},body:JSON.stringify(body)});
  const auth={Authorization:'Bearer fixture','x-brand-id':'a'};
  try{assert.equal((await post('/list',{},{})).status,401);assert.equal((await post('/list',{Authorization:'Bearer fixture'},{})).status,403);assert.equal((await post('/list',{...auth,'x-fixture-affiliate':'yes'},{})).status,403);assert.equal((await post('/list',{...auth,'x-brand-id':'b'},{})).status,403);
   const r=await post('/simulate',auth,scenario);assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).execution_enabled,false);assert.equal((await post('/execute',auth,{})).status,404);const m=await post('/simulate-matrix',auth,scenario);assert.equal(m.status,200);assert.equal((await m.json()).scenarios.length,4);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>pg.close());
}
