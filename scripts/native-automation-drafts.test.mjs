import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){
 const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}});
 vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,Intl,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;
}
if(process.env.RADAR_PGLITE_MODULE){
const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
const sqlCalls=[];const run=async(sql,args=[])=>{sqlCalls.push(sql);let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
const errors=load('../src/services/nativeOrderOperations.ts',{'../config/database':db,'./productVolumePricing':{}});
const logic=load('../src/services/automationMatchLogic.ts');
const mod=load('../src/services/nativeAutomationDrafts.ts',{'../config/database':db,'./nativeOrderOperations':errors,'./automationMatchLogic':logic});
const svc=new mod.NativeAutomationDrafts(),a={userId:'owner',brandId:'a'},b={userId:'owner',brandId:'b'},other={userId:'other',brandId:'c'};
const clean=x=>JSON.parse(JSON.stringify(x));
const id='1'.repeat(32),op='2'.repeat(32),op2='3'.repeat(32);
const definition={title:'Orçamento por Direct',description:'Resposta revisada para interesse em orçamento',trigger:{kind:'event',platform:'instagram',event:'dm_keyword',keywords:['orçamento','promoção'],keyword_mode:'any'},conditions:{consent_required:true,exclude_opt_out:true,review_required:true,lead_status:'any',required_tag:''},pipeline:[{id:'4'.repeat(32),type:'enviar_dm_ig',content:'Olá, {{nome}}!',subject:'',delay_seconds:0,target:'event_actor'}],limits:{per_actor:1,cooldown_seconds:3600,per_hour:10,per_day:50,window_seconds:86400,hours:null},priority:25,archived:false};
const body={id,operation_id:op,version:0,definition,confirm:true};
await pg.exec(`CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('c','other','active'),('d','owner','suspended');
 CREATE TABLE automation_definitions(id text primary key,ativa boolean,status text);
 CREATE TABLE automation_definition_runs(id text primary key);
 INSERT INTO automation_definitions VALUES('live',true,'live');INSERT INTO automation_definition_runs VALUES('historic');`);
test('missing migrations degrade to read-only unavailable without DDL; pilot disabled by default',async()=>{
 const l=await svc.list(a,{offset:0});assert.equal(l.available,false);assert.equal(l.execution_enabled,false);assert.equal(l.mutation_enabled,false);
 await assert.rejects(svc.save(a,body),e=>e.code==='pilot_disabled');
 await pg.exec(readFileSync(new URL('../docs/migrations/native-automation-drafts.sql',import.meta.url),'utf8'));
 assert.equal((await svc.list(a,{offset:0})).mutation_enabled,false);
 await assert.rejects(svc.save(a,body),e=>e.code==='pilot_disabled');
 process.env.NATIVE_AUTOMATION_DRAFTS_ENABLED='true';
 await pg.exec("INSERT INTO native_automation_draft_pilot_brands VALUES ('owner','a',true),('owner','b',true),('other','c',true)");
 assert.equal((await svc.list(a,{offset:0})).mutation_enabled,true);
});
test('strict validation: trigger catalogue, schedule, mandatory safeguards and pipeline compatibility',async()=>{
 for(const invalid of [
 {...definition,active:true},
 {...definition,conditions:{...definition.conditions,consent_required:false}},
 {...definition,conditions:{...definition.conditions,exclude_opt_out:false}},
 {...definition,conditions:{...definition.conditions,review_required:false}},
 {...definition,trigger:{...definition.trigger,keywords:[]}},
 {...definition,trigger:{...definition.trigger,keywords:['Promoção','promocao']}},
 {...definition,trigger:{...definition.trigger,keywords:['\u0301']}},
 {...definition,trigger:{...definition.trigger,event:'unverified'}},
 {...definition,pipeline:[{...definition.pipeline[0],type:'enviar_dm_wa'}]},
 {...definition,pipeline:[{...definition.pipeline[0],target:'reviewed_audience'}]},
 {...definition,pipeline:[{...definition.pipeline[0],contact:'secret'}]},
 {...definition,limits:{...definition.limits,per_hour:51}},
 {...definition,limits:{...definition.limits,hours:{start:8,end:8,timezone:'America/Fortaleza'}}},
 {...definition,limits:{...definition.limits,per_actor:0}},
 ])await assert.rejects(svc.save(a,{...body,definition:invalid}),e=>e.status===400);
 const schedule={kind:'schedule',frequency:'semanal',timezone:'America/Fortaleza',time:'09:30',weekdays:[1,5],monthdays:[],date:null,interval_minutes:null};
 const planned={...definition,trigger:schedule,pipeline:[{...definition.pipeline[0],target:'reviewed_audience'}]};
 assert.equal(mod.parseAutomationDraft(planned).trigger.frequency,'semanal');
 for(const t of [{...schedule,weekdays:[]},{...schedule,time:'25:00'},{...schedule,timezone:'invalid'},{...schedule,frequency:'uma_vez',weekdays:[],date:'2027-02-30'},{...schedule,frequency:'intervalo',weekdays:[],time:null,interval_minutes:0}])assert.throws(()=>mod.parseAutomationDraft({...planned,trigger:t}));
 await assert.rejects(svc.save(a,{...body,confirm:false}),e=>e.code==='confirmation_required');
});
test('native keyword predicate rejects normalized empty and duplicates, preserves explicit unfiltered events and substring matching',async()=>{
 const invalid={...definition,trigger:{...definition.trigger,keywords:['\u0301']}};
 assert.throws(()=>mod.parseAutomationDraft(invalid),e=>e.code==='invalid_draft_keywords');
 await assert.rejects(svc.simulate(a,{definition:invalid,synthetic:true,message:'Olá',lead_status:'new',tag:''}),e=>e.code==='invalid_draft_keywords');
 assert.equal(mod.draftKeywordAllowed('Olá','dm_keyword',['\u0301'],'any'),false);
 assert.equal(mod.draftKeywordAllowed('Olá','dm_keyword',[],'any'),false);
 assert.equal(mod.draftKeywordAllowed('Olá','novo_seguidor',[],'any'),true);
 assert.equal(mod.draftKeywordAllowed('Promoção','dm_keyword',['promo'],'any'),true);
 assert.equal(mod.draftKeywordAllowed('ORÇAMENTO','dm_keyword',['orcamento','orçamento'],'all'),false);
 assert.equal(mod.draftKeywordAllowed('ORÇAMENTO','dm_keyword',['orçamento'],'all'),true);
});
test('native hours use configured zone regardless of worker host, with exact boundaries and overnight',()=>{
 const old=process.env.TZ;
 try{
  for(const host of ['UTC','America/Manaus']){
   process.env.TZ=host;
   const at=new Date('2027-01-05T23:30:00Z');
   const hours={start:20,end:21,timezone:'America/Fortaleza'};
   assert.equal(mod.draftHourAllowed(at,hours),true);
   assert.equal(mod.draftHourAllowed(at,{...hours,timezone:'America/Manaus'}),false);
   assert.equal(mod.draftHourAllowed(new Date('2027-01-05T23:00:00Z'),hours),true);
   assert.equal(mod.draftHourAllowed(new Date('2027-01-06T00:00:00Z'),hours),false);
   const overnight={...hours,start:22,end:6};
   assert.equal(mod.draftHourAllowed(new Date('2027-01-06T01:00:00Z'),overnight),true);
   assert.equal(mod.draftHourAllowed(new Date('2027-01-06T08:59:59Z'),overnight),true);
   assert.equal(mod.draftHourAllowed(new Date('2027-01-06T09:00:00Z'),overnight),false);
   assert.equal(mod.draftHourAllowed(at,{...hours,timezone:'UTC'}),false);
  }
 }finally{if(old===undefined)delete process.env.TZ;else process.env.TZ=old;}
});
test('immutable revisions, scoped receipts, optimistic version and exact replay',async()=>{
 const r=await svc.save(a,body);assert.equal(r.receipt.version,1);
 assert.deepEqual(clean(await svc.save(a,body)),clean(r));
 await assert.rejects(svc.save(a,{...body,definition:{...definition,title:'Outro'}}),e=>e.code==='idempotency_conflict');
 await assert.rejects(svc.save(a,{...body,operation_id:op2}),e=>e.code==='revision_conflict');
 const second={...body,operation_id:op2,version:1,definition:{...definition,title:'Orçamento revisado',trigger:{...definition.trigger,keyword_mode:'all'}}};
 assert.equal((await svc.save(a,second)).receipt.version,2);
 assert.equal((await svc.detail(a,{id,version:1})).draft.definition.title,definition.title);
 const latest=await svc.detail(a,{id,version:null});assert.equal(latest.latest_version,2);assert.deepEqual(clean(latest.revisions.map(x=>x.version)),[2,1]);assert.equal(latest.draft.definition.title,second.definition.title);
 assert.equal((await svc.receipt(a,{operation_id:op})).receipt.version,1);
 assert.equal((await svc.receipt(b,{operation_id:op})).receipt,null);
 assert.equal((await svc.list(b,{offset:0})).drafts.length,0);
 for(const s of [b,other])await assert.rejects(svc.detail(s,{id,version:null}),e=>e.code==='draft_not_found');
 await assert.rejects(svc.list({userId:'other',brandId:'a'},{offset:0}),e=>e.code==='brand_scope_required');
 await assert.rejects(svc.list({userId:'owner',brandId:'d'},{offset:0}),e=>e.code==='brand_scope_required');
 assert.equal((await svc.list(a,{offset:0})).drafts[0].version,2);
 assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM native_automation_draft_revisions")).rows[0].n,2);
 assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM native_automation_draft_receipts")).rows[0].n,2);
});
test('synthetic draft scenarios fail closed on consent withdrawal, keywords, saturation; zero writes',async()=>{
 const input={definition,synthetic:true,message:'Quero ORÇAMENTO!',lead_status:'new',tag:''};
 const start=sqlCalls.length;let r=await svc.simulate(a,input);
 assert.equal(r.execution_enabled,false);assert.deepEqual(clean(r.results.map(x=>x.outcome)),['review_required','consent_missing','opted_out','daily_limit']);
 r=await svc.simulate(a,{...input,definition:{...definition,trigger:{...definition.trigger,keyword_mode:'all'}}});assert.ok(r.results.every(x=>x.outcome==='keyword_mismatch'));
 r=await svc.simulate(a,{...input,definition:{...definition,conditions:{...definition.conditions,lead_status:'replied'}}});assert.ok(r.results.every(x=>x.outcome==='status_mismatch'));
 r=await svc.simulate(a,{...input,definition:{...definition,conditions:{...definition.conditions,required_tag:'VIP'}}});assert.ok(r.results.every(x=>x.outcome==='tag_mismatch'));
 assert.ok(sqlCalls.slice(start).every(s=>/^(SELECT|BEGIN|COMMIT|ROLLBACK)/i.test(s)));
 await assert.rejects(svc.simulate(a,{...input,synthetic:false}),e=>e.code==='synthetic_required');
 assert.equal((await pg.query("SELECT status FROM automation_definitions WHERE id='live'")).rows[0].status,'live');
 assert.equal((await pg.query("SELECT COUNT(*)::int AS n FROM automation_definition_runs")).rows[0].n,1);
});
const labRaw={id,version:1,synthetic:true,start_at:"2027-01-05T23:00:00.000Z",hours:6,scenario:"single",message:"ORÇAMENTO",lead_status:"new",tag:""};
const runLab=(def,patch={})=>mod.replayAutomationLab(def,mod.parseLabInput({...labRaw,...patch}));
const step2={...definition.pipeline[0],id:'5'.repeat(32),delay_seconds:60};
const sequence={...definition,pipeline:[definition.pipeline[0],step2]};
test('laboratory reads exact immutable revision, pilot and brand; deterministic and no writes',async()=>{
 const before=sqlCalls.length;
 const a1=await svc.laboratory(a,labRaw),a2=await svc.laboratory(a,labRaw);
 assert.deepEqual(clean(a1),clean(a2));assert.equal(a1.version,1);assert.equal(a1.counts.admitted,1);assert.equal(a1.counts.review,1);
 assert.equal((await svc.laboratory(a,{...labRaw,version:2})).rows[0].outcome,'keyword_mismatch');
 for(const scope of [b,other])await assert.rejects(svc.laboratory(scope,labRaw),e=>e.code==='draft_not_found');
 await assert.rejects(svc.laboratory(a,{...labRaw,version:100}),e=>e.code==='draft_not_found');
 for(const patch of [{synthetic:false},{hours:49},{start_at:'2027-02-30T23:00:00.000Z'},{scenario:'actual'},{phone:'private'},{definition}])await assert.rejects(svc.laboratory(a,{...labRaw,...patch}),e=>e.status===400);
 process.env.NATIVE_AUTOMATION_DRAFTS_ENABLED='false';
 await assert.rejects(svc.laboratory(a,labRaw),e=>e.code==='pilot_disabled');
 process.env.NATIVE_AUTOMATION_DRAFTS_ENABLED='true';
 assert.ok(sqlCalls.slice(before).every(s=>/^(SELECT|BEGIN|COMMIT|ROLLBACK|SET LOCAL)/i.test(s)));
});
test('sequence delay, dedup, no consent, wrong event, revocation, horizon',()=>{
 const r=runLab(sequence);assert.deepEqual(clean(r.rows.map(x=>[x.outcome,x.at])),[
 ['admitted','2027-01-05T23:00:00.000Z'],['review_required','2027-01-05T23:00:00.000Z'],['review_required','2027-01-05T23:01:00.000Z']]);
 assert.equal(runLab(sequence,{scenario:'duplicate'}).counts.duplicates,1);
 assert.equal(runLab(sequence,{scenario:'duplicate'}).counts.review,2);
 assert.equal(runLab(sequence,{scenario:'no_consent'}).counts.review,0);
 assert.equal(runLab(sequence,{scenario:'wrong_event'}).rows[0].outcome,'event_mismatch');
 const withdrawn=runLab(sequence,{scenario:'withdraw'});assert.equal(withdrawn.counts.review,1);assert.equal(withdrawn.counts.blocked,1);
 assert.equal(withdrawn.rows.at(-1).outcome,'opted_out');
 const deferred=runLab({...sequence,pipeline:[{...sequence.pipeline[0],delay_seconds:7200},step2]},{hours:1});assert.equal(deferred.counts.pending,2);assert.equal(deferred.counts.review,0);
});
test('conditions, rolling window, cooldown, hour and civil day boundaries',()=>{
 assert.equal(runLab({...sequence,conditions:{...sequence.conditions,required_tag:'VIP'}}).rows[0].outcome,'tag_mismatch');
 assert.equal(runLab({...sequence,conditions:{...sequence.conditions,required_tag:'\u0301'}}).rows[0].outcome,'tag_mismatch');
 assert.equal(runLab({...sequence,conditions:{...sequence.conditions,lead_status:'replied'}}).rows[0].outcome,'status_mismatch');
 assert.equal(runLab({...sequence,archived:true}).rows[0].outcome,'archived');
 assert.equal(runLab(sequence,{scenario:'repeat'}).counts.admitted,1);
 const repeat=runLab({...sequence,limits:{...sequence.limits,per_actor:4}},{scenario:'repeat'});
 assert.ok(repeat.rows.some(x=>x.outcome==='cooldown'));
 const sliding=runLab({...sequence,limits:{...sequence.limits,per_actor:1,window_seconds:60,cooldown_seconds:0}},{scenario:'repeat'});
 assert.equal(sliding.counts.admitted,4);
 const hour=runLab({...sequence,limits:{...sequence.limits,per_hour:2}},{scenario:'burst'});
 assert.equal(hour.counts.admitted,2);assert.equal(hour.rows.filter(x=>x.outcome==='hourly_limit').length,10);
 const daily=runLab({...sequence,limits:{...sequence.limits,per_hour:2,per_day:2}},{scenario:'burst'});
 assert.equal(daily.counts.admitted,2);
 const overnight=runLab({...sequence,limits:{...sequence.limits,hours:{start:20,end:21,timezone:'America/Fortaleza'}}},{start_at:'2027-01-05T23:59:00.000Z'});
 assert.equal(overnight.counts.review,1);assert.equal(overnight.rows.at(-1).outcome,'outside_hours');
 assert.equal(runLab({...sequence,limits:{...sequence.limits,hours:{start:22,end:6,timezone:'America/Fortaleza'}}},{start_at:'2027-01-06T01:00:00.000Z'}).counts.review,2);
});
const sched=(patch={})=>({...sequence,trigger:{kind:'schedule',frequency:'diario',timezone:'America/Fortaleza',time:'09:00',weekdays:[],monthdays:[],date:null,interval_minutes:null,...patch},pipeline:sequence.pipeline.map(x=>({...x,target:'reviewed_audience'})),limits:{...sequence.limits,per_actor:50,per_hour:50,per_day:50,cooldown_seconds:0}});
test('scheduled occurrences: local daily, weekly, monthly, one-shot and interval anchor',()=>{
 const input={start_at:'2027-01-05T11:00:00.000Z',hours:26};
 const daily=runLab(sched(),input);assert.equal(daily.occurrence_count,2);assert.equal(daily.rows[0].at,'2027-01-05T12:00:00.000Z');
 assert.equal(runLab(sched({frequency:'semanal',weekdays:[2]}),input).occurrence_count,1);
 assert.equal(runLab(sched({frequency:'mensal',monthdays:[6]}),input).rows[0].at,'2027-01-06T12:00:00.000Z');
 assert.equal(runLab(sched({frequency:'uma_vez',date:'2027-01-06'}),input).occurrence_count,1);
 assert.equal(runLab(sched({frequency:'uma_vez',date:'2027-01-08'}),input).occurrence_count,0);
 const interval=runLab(sched({frequency:'intervalo',time:null,interval_minutes:60}),{...input,hours:2});
 assert.equal(interval.occurrence_count,2);assert.equal(interval.rows[0].at,'2027-01-05T12:00:00.000Z');assert.equal(interval.counts.pending,1);
 const capped=runLab(sched({frequency:'intervalo',time:null,interval_minutes:1}),{...input,hours:48});
 assert.equal(capped.occurrence_count,24);assert.equal(capped.truncated,true);
 assert.throws(()=>runLab(sched(),{...input,scenario:'wrong_event'}),e=>e.code==='invalid_lab_scenario');
});
test('civil-day cap resets at local midnight, independently of hourly window',()=>{
 const def=sched({frequency:'intervalo',time:null,interval_minutes:30});
 const r=runLab({...def,limits:{...def.limits,per_actor:1,per_hour:1,per_day:1,window_seconds:60}},{start_at:'2027-01-06T01:00:00.000Z',hours:4,scenario:'burst'});
 assert.ok(r.rows.some(x=>x.outcome==='daily_limit'));
 assert.equal(r.counts.admitted,2);
});
test('HTTP authorization: scope, affiliate, entitlement and no runtime endpoint',async()=>{
 const express=require('express');const routes=load('../src/routes/nativeAutomationDrafts.ts',{express,
 '../middleware/auth':{authMiddleware:(req,res,next)=>{if(!req.headers.authorization)return res.status(401).end();req.user={userId:'owner',role:'org'};next();}},
 '../middleware/brandContext':{requireBrandContext:(req,_res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
 '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:'owner',ownerUserId:'owner',isAffiliate:req.headers['x-fixture-affiliate']==='yes'})},
 '../services/planEntitlements':{getEntitlements:async(_u,brand)=>({brand:{active:true},maintenance_mode:false,modules:{automations:true},features:{automations:brand!=='b'}})},
 '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeAutomationDrafts':mod,'../services/nativeOrderOperations':errors});
 const app=express();app.use(express.json());app.use('/api/automations-native/drafts',routes.default);
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
 const post=(p,h,b)=>fetch('http://127.0.0.1:'+server.address().port+'/api/automations-native/drafts'+p,{method:'POST',headers:{'Content-Type':'application/json',...h},body:JSON.stringify(b)});
 const auth={authorization:'Bearer fixture','x-brand-id':'a'};
 try{
 assert.equal((await post('/list',{}, {offset:0})).status,401);
 assert.equal((await post('/list',{authorization:'Bearer fixture'},{offset:0})).status,403);
 assert.equal((await post('/list',{...auth,'x-fixture-affiliate':'yes'},{offset:0})).status,403);
 assert.equal((await post('/list',{...auth,'x-brand-id':'b'},{offset:0})).status,403);
 const r=await post('/detail',auth,{id,version:1});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');assert.equal((await r.json()).draft.version,1);
 const lab=await post('/laboratory',auth,labRaw);assert.equal(lab.status,200);assert.equal((await lab.json()).counts.admitted,1);
 assert.equal((await post('/laboratory',{...auth,'x-brand-id':'b'},labRaw)).status,403);
 assert.equal((await post('/execute',auth,{})).status,404);assert.equal((await post('/activate',auth,{})).status,404);
 }finally{await new Promise(r=>server.close(r));}
});
test.after(async()=>{delete process.env.NATIVE_AUTOMATION_DRAFTS_ENABLED;await pg.close();});

}
