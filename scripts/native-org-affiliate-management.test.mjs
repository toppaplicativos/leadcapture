import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const code=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});assert.equal(code.diagnostics.length,0);vm.runInNewContext(code.outputText,{exports,Date,Buffer,URL,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const base=load('../src/services/nativeOrgAffiliateManagement.ts',{'../config/database':{}});
const scope={userId:'owner',brandId:'a'},other={userId:'owner',brandId:'b'},op=i=>i.toString(16).padStart(32,'0');
const values=(kind)=>Object.fromEntries(base.affiliateManagementTools[kind].fields.map(f=>[f.key,f.initial||(!f.required?'':f.type==='program'?'p1':f.type==='product'?'prod1':f.type==='domain'?'qa.example.invalid':'Texto QA')]));
test('all 13 domain-specific editors validate and reject invalid fields/limits, no activation payloads',()=>{
 assert.equal(Object.keys(base.affiliateManagementTools).length,13);
 for(const k of Object.keys(base.affiliateManagementTools))assert.doesNotThrow(()=>base.validateManagementFields(k,values(k)),k);
 assert.throws(()=>base.validateManagementFields('programs',{...values('programs'),commission_value:'101'}),e=>e.code==='invalid_commission');
 assert.throws(()=>base.validateManagementFields('programs',{...values('programs'),publish:true}),e=>e.code==='invalid_input');
 assert.throws(()=>base.validateManagementFields('distribution',{...values('distribution'),per_instance_hourly_limit:'80'}),e=>e.code==='invalid_limits');
 assert.throws(()=>base.validateManagementFields('domains',{...values('domains'),domain:'https://evil.invalid'}),e=>e.code==='invalid_domain');
 assert.throws(()=>base.validateManagementFields('domains',{...values('domains'),path_template:'//other.invalid/{{code}}'}),e=>e.code==='invalid_path');
 assert.throws(()=>base.validateManagementFields('push_campaigns',{...values('push_campaigns'),trigger_type:'schedule'}),e=>e.code==='invalid_trigger');
});
const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE||'@electric-sql/pglite');const pg=new PGlite();await pg.waitReady;
const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
const db={getPool:()=>({getConnection:async()=>({query:run,release(){}})})};
const mod=load('../src/services/nativeOrgAffiliateManagement.ts',{'../config/database':db});const svc=new mod.NativeOrgAffiliateManagement();
await pg.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,status text);
 CREATE TABLE affiliate_programs(id text PRIMARY KEY,owner_user_id text,brand_id text,name text,description text,status text,is_default boolean,is_marketplace_visible boolean,accept_applications boolean,auto_approve_applications boolean,commission_mode text,commission_value numeric,updated_at timestamp default now());
 CREATE TABLE affiliate_program_offers(id text PRIMARY KEY,program_id text,title text,product_id text,is_active boolean,updated_at timestamp default now());
 CREATE TABLE affiliate_program_steps(id text PRIMARY KEY,program_id text,title text,is_required boolean,updated_at timestamp default now());
 CREATE TABLE affiliate_program_trainings(id text PRIMARY KEY,program_id text,title text,is_required boolean,updated_at timestamp default now());
 CREATE TABLE affiliate_program_applications(id text,program_id text);CREATE TABLE affiliate_program_enrollments(id text,program_id text);
 CREATE TABLE affiliate_program_memberships(id text,program_id text);CREATE TABLE affiliate_invitations(id text,program_id text);
 CREATE TABLE products(id text PRIMARY KEY,user_id text,brand_id text,name text,active boolean,updated_at timestamp default now());
 CREATE TABLE affiliate_product_guides(id text,owner_user_id text,brand_id text,product_id text,status text);
 CREATE TABLE affiliate_materials(id text PRIMARY KEY,owner_user_id text,brand_id text,title text,is_published boolean,is_active boolean,copy_text text,program_id text,product_id text,updated_at timestamp default now());
 CREATE TABLE affiliate_learning_modules(id text PRIMARY KEY,owner_user_id text,brand_id text,title text,is_published boolean,updated_at timestamp default now());
 CREATE TABLE affiliate_message_templates(id text PRIMARY KEY,owner_user_id text,brand_id text,title text,is_active boolean,body text,updated_at timestamp default now());
 CREATE TABLE lead_distribution_rules(id text PRIMARY KEY,owner_user_id text,brand_id text,is_enabled boolean,updated_at timestamp default now());
 CREATE TABLE lead_distribution_queue(id text,owner_user_id text,brand_id text,queue_status text,prospect_phone text);
 CREATE TABLE affiliate_tracking_domains(id text PRIMARY KEY,owner_user_id text,brand_id text,label text,is_active boolean,domain text,path_template text,updated_at timestamp default now());
 CREATE TABLE affiliate_challenges(id text PRIMARY KEY,owner_user_id text,brand_id text,title text,status text,updated_at timestamp default now());
 CREATE TABLE affiliate_rank_entries(owner_user_id text,brand_id text,period_key text,sales_count int,affiliate_id text);
 CREATE TABLE affiliate_push_overrides(id text PRIMARY KEY,owner_user_id text,brand_id text,event_key text,is_enabled boolean,updated_at timestamp default now());
 CREATE TABLE affiliate_push_campaigns(id text PRIMARY KEY,owner_user_id text,brand_id text,title text,status text,updated_at timestamp default now());
 INSERT INTO brand_units VALUES ('a','owner','active'),('b','owner','active'),('s','owner','suspended'),('x','other','active');
 INSERT INTO affiliate_programs(id,owner_user_id,brand_id,name,description,status,is_default,is_marketplace_visible,accept_applications,auto_approve_applications,commission_mode,commission_value)VALUES
 ('p1','owner','a','Programa QA','Original','draft',false,false,false,false,'percentage',10),
 ('p2','owner','a','Programa ativo','Ativo','active',false,true,true,false,'percentage',10),
 ('p3','other','a','BAD OWNER','Privado','draft',false,false,false,false,'percentage',10),
 ('p4','owner','b','FOREIGN','Privado','draft',false,false,false,false,'percentage',10);
 INSERT INTO products(id,user_id,brand_id,name,active) VALUES ('prod1','owner','a','Kit QA',true),('prod2','owner','b','FOREIGN',true),('prod3','other','a','BAD OWNER',true);
 INSERT INTO affiliate_product_guides VALUES ('guide','owner','a','prod1','completed');
 INSERT INTO affiliate_program_offers(id,program_id,title,product_id,is_active) VALUES ('o1','p1','Oferta QA','prod2',true),('o2','p4','FOREIGN','prod2',true);
 INSERT INTO affiliate_program_steps(id,program_id,title,is_required) VALUES ('st1','p1','Etapa QA',true);
 INSERT INTO affiliate_program_trainings(id,program_id,title,is_required) VALUES ('tr1','p1','Treino QA',true);
 INSERT INTO affiliate_materials(id,owner_user_id,brand_id,title,is_published,is_active,copy_text,program_id,product_id)VALUES('m1','owner','a','Material QA',false,false,'Original','p1','prod1'),('m2','owner','a','Material publicado',true,true,'Publicado','p1','prod1');
 INSERT INTO affiliate_learning_modules(id,owner_user_id,brand_id,title,is_published)VALUES('l1','owner','a','Aprendizado QA',false);
 INSERT INTO affiliate_message_templates(id,owner_user_id,brand_id,title,is_active,body)VALUES('t1','owner','a','Mensagem QA',true,'Texto QA');
 INSERT INTO lead_distribution_rules(id,owner_user_id,brand_id,is_enabled)VALUES('d1','owner','a',true);
 INSERT INTO lead_distribution_queue VALUES('q1','owner','a','pending','SECRET_PHONE'),('q2','owner','b','pending','FOREIGN');
 INSERT INTO affiliate_tracking_domains(id,owner_user_id,brand_id,label,is_active,domain,path_template)VALUES('dm1','owner','a','Domínio QA',true,'qa.example.invalid','/?ref={{code}}');
 INSERT INTO affiliate_challenges(id,owner_user_id,brand_id,title,status)VALUES('ch1','owner','a','Desafio QA','draft');
 INSERT INTO affiliate_rank_entries VALUES('owner','a','2026-12',2,'SECRET_AFFILIATE'),('owner','b','2026-12',20,'FOREIGN');
 INSERT INTO affiliate_push_overrides(id,owner_user_id,brand_id,event_key,is_enabled)VALUES('pe1','owner','a','affiliate.challenge.available',true);
 INSERT INTO affiliate_push_campaigns(id,owner_user_id,brand_id,title,status)VALUES('pc1','owner','a','Push QA','draft');
`);
await pg.exec(readFileSync(new URL('../docs/migrations/native-affiliate-management-drafts.sql',import.meta.url),'utf8'));
const savePayload=(kind,operation,opts={})=>({kind,id:null,revision:0,source_id:null,source_revision:null,values:values(kind),operation_id:operation,confirm:true,status:'draft',...opts});
test('13 live source queries scoped, foreign link withheld, no PII or side effects, writes closed before enrollment',async()=>{
 delete process.env.NATIVE_AFFILIATE_MANAGEMENT_ENABLED;
 for(const kind of Object.keys(mod.affiliateManagementTools)){
  const out=await svc.list(scope,{kind});assert.equal(out.source_available,true,kind);assert.ok(out.sources.length>0,kind);assert.equal(out.mutation_enabled,false);assert.equal(out.execution_enabled,false);
  assert.ok(!JSON.stringify(out).includes('FOREIGN'));assert.ok(!JSON.stringify(out).includes('BAD OWNER'));assert.ok(!JSON.stringify(out).includes('SECRET_PHONE'));assert.ok(!JSON.stringify(out).includes('SECRET_AFFILIATE'));
 }
 const offers=(await svc.list(scope,{kind:'offers'})).sources;assert.equal(offers[0].values.product_id,'');
 const dist=(await svc.list(scope,{kind:'distribution'})).statistics;assert.equal(dist.queue[0].total,1);
 const ranking=(await svc.list(scope,{kind:'ranking'})).statistics;assert.equal(ranking.ranking[0].sales_count,2);
 await assert.rejects(svc.list({userId:'other',brandId:'a'},{kind:'programs'}),e=>e.code==='brand_scope_required');
 await assert.rejects(svc.save(scope,savePayload('programs',op(1))),e=>e.code==='pilot_disabled');
});
test('private proposals across all tools, immutable canonical state, receipts, revisions, archive, stale/foreign references',async()=>{
 process.env.NATIVE_AFFILIATE_MANAGEMENT_ENABLED='true';await pg.exec("INSERT INTO native_affiliate_management_pilot_brands VALUES('owner','a',true)");
 for(const [i,kind] of Object.keys(mod.affiliateManagementTools).entries()){const p=savePayload(kind,op(10+i));const first=await svc.save(scope,p);assert.equal(first.draft.revision,1);assert.equal((await svc.save(scope,p)).draft.id,first.draft.id);assert.equal((await svc.receipt(scope,{operation_id:p.operation_id})).found,true);}
 assert.equal((await pg.query("SELECT name FROM affiliate_programs WHERE id='p1'")).rows[0].name,'Programa QA');
 const current=(await svc.list(scope,{kind:'programs'})).drafts[0];
 const change=savePayload('programs',op(30),{id:current.id,revision:current.revision,values:{...current.values,name:'Novo QA'}});
 const updated=await svc.save(scope,change);assert.equal(updated.draft.revision,2);
 await assert.rejects(svc.save(scope,{...change,operation_id:op(31)}),e=>e.code==='revision_conflict');
 await assert.rejects(svc.save(scope,{...change,values:{...change.values,name:'Outro'}}),e=>e.code==='operation_conflict');
 await assert.rejects(svc.save(scope,savePayload('offers',op(40),{values:{...values('offers'),product_id:'prod2'}})),e=>e.code==='invalid_reference');
 await assert.rejects(svc.save(scope,savePayload('training',op(41),{values:{...values('training'),step_id:'wrong'}})),e=>e.code==='invalid_reference');
 const archived=await svc.save(scope,savePayload('programs',op(42),{id:updated.draft.id,revision:2,status:'archived',values:{}}));assert.equal(archived.draft.status,'archived');
 await assert.rejects(svc.save(scope,savePayload('programs',op(45),{id:updated.draft.id,revision:3})),e=>e.code==='archived');
 assert.equal((await svc.receipt(other,{operation_id:op(42)})).found,false);
});
test('canonical apply only hidden draft program metadata: gate, source revision, receipt retry, active denial',async()=>{
 const source=(await svc.list(scope,{kind:'programs'})).sources.find(x=>x.id==='p1');
 const privateDraft=(await svc.save(scope,savePayload('programs',op(50),{source_id:source.id,source_revision:source.revision,values:{...source.values,name:'Clube Novo',description:'Texto novo',commission_value:'99'}}))).draft;
 const p={kind:'programs',id:privateDraft.id,revision:privateDraft.revision,operation_id:op(51),confirm:true};
 await assert.rejects(svc.applyMetadata(scope,p),e=>e.code==='canonical_disabled');
 process.env.NATIVE_AFFILIATE_MANAGEMENT_CANONICAL_ENABLED='true';
 assert.equal((await svc.list(scope,{kind:'programs'})).drafts.find(x=>x.id===privateDraft.id).can_apply_metadata,true);
 const result=await svc.applyMetadata(scope,p);assert.equal(result.canonical_applied,true);assert.equal(result.draft.revision,2);assert.equal((await svc.applyMetadata(scope,p)).draft.revision,2);
 const actual=(await pg.query("SELECT name,description,status,commission_value,is_marketplace_visible FROM affiliate_programs WHERE id='p1'")).rows[0];assert.equal(actual.name,'Clube Novo');assert.equal(actual.description,'Texto novo');assert.equal(actual.status,'draft');assert.equal(Number(actual.commission_value),10);assert.equal(actual.is_marketplace_visible,false);
 const active=(await svc.list(scope,{kind:'programs'})).sources.find(x=>x.id==='p2');
 const activeDraft=(await svc.save(scope,savePayload('programs',op(52),{source_id:'p2',source_revision:active.revision,values:active.values}))).draft;
 await assert.rejects(svc.applyMetadata(scope,{kind:'programs',id:activeDraft.id,revision:1,operation_id:op(53),confirm:true}),e=>e.code==='canonical_unsafe');
 const material=(await svc.list(scope,{kind:'materials'})).sources.find(x=>x.id==='m1');
 const md=(await svc.save(scope,savePayload('materials',op(54),{source_id:'m1',source_revision:material.revision,values:{...material.values,title:'Material novo',copy_text:'Copy novo'}}))).draft;
 const applied=await svc.applyMetadata(scope,{kind:'materials',id:md.id,revision:1,operation_id:op(55),confirm:true});assert.equal(applied.canonical_applied,true);
 assert.equal((await pg.query("SELECT is_published,is_active,title FROM affiliate_materials WHERE id='m1'")).rows[0].title,'Material novo');
 const updatedSource=(await svc.list(scope,{kind:'programs'})).sources.find(x=>x.id==='p1');await pg.exec("UPDATE affiliate_programs SET description='Changed' WHERE id='p1'");
 await assert.rejects(svc.save(scope,savePayload('programs',op(56),{source_id:'p1',source_revision:updatedSource.revision,values:updatedSource.values})),e=>e.code==='source_changed');
 await pg.exec("INSERT INTO affiliate_invitations VALUES ('invite','p1')");
 assert.equal((await svc.list(scope,{kind:'programs'})).drafts.find(x=>x.id===privateDraft.id).can_apply_metadata,false);
});
test('receipt tombstone prevents late write and reports missing sources honestly',async()=>{
 const opId=op(60);assert.equal((await svc.receipt(scope,{operation_id:opId})).found,false);
 const retired=await svc.retire(scope,{operation_id:opId,confirm:true});assert.equal(retired.retired,true);assert.equal((await svc.receipt(scope,{operation_id:opId})).retired,true);
 await assert.rejects(svc.save(scope,savePayload('messages',opId)),e=>e.code==='operation_conflict');
 await pg.exec("DROP TABLE affiliate_learning_modules");
 const r=await svc.list(scope,{kind:'learning'});assert.equal(r.source_available,false);assert.equal(r.sources.length,0);assert.ok(r.drafts.length>0);
});
test('HTTP exact owner header, reject affiliate/platform, entitlements, private only no-store',async()=>{
 const express=require('express');const router=load('../src/routes/nativeOrgAffiliateManagement.ts',{'../services/nativeOrgAffiliateManagement':mod,'../middleware/auth':{authMiddleware:(r,s,n)=>{r.user={role:r.headers['x-role']};n();}},'../middleware/brandContext':{requireBrandContext:(r,s,n)=>{r.brandId=r.headers['x-brand-id']??'a';n();}},'../middleware/permissions':{requirePermission:p=>(r,s,n)=>r.headers['x-deny']===p?s.status(403).json({error:'denied'}):n()},'../services/instanceOwnership':{resolveInstanceAuthScope:r=>({ownerUserId:'owner',actorUserId:r.headers['x-actor']??'owner',isAffiliate:r.headers['x-affiliate']==='1'})},'../config/identity':{isPlatformPrincipal:r=>r.role==='master'},'../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{affiliates:true},features:{affiliates:true}})}}).default;
 const app=express();app.use(express.json());app.use('/api/affiliate-management-native',router);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));try{const url='http://127.0.0.1:'+server.address().port+'/api/affiliate-management-native/list',post=h=>fetch(url,{method:'POST',headers:{'content-type':'application/json',...h},body:JSON.stringify({kind:'programs'})});
 assert.equal((await post({})).status,403);for(const h of [{'x-affiliate':'1'},{'x-actor':'delegate'},{'x-role':'master'}])assert.equal((await post({'x-brand-id':'a',...h})).status,403);
 const ok=await post({'x-brand-id':'a'});assert.equal(ok.status,200);assert.equal(ok.headers.get('cache-control'),'no-store');assert.equal((await ok.json()).execution_enabled,false);
 }finally{await new Promise(r=>server.close(r));}
});
test.after(async()=>{delete process.env.NATIVE_AFFILIATE_MANAGEMENT_ENABLED;delete process.env.NATIVE_AFFILIATE_MANAGEMENT_CANONICAL_ENABLED;await pg.close();});
