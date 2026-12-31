import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url);
const ts=require('typescript');
const migration=readFileSync(new URL('../docs/migrations/native-org-agent-tools.sql',import.meta.url),'utf8');
function load(path,modules={}){
 const exp={},src=readFileSync(new URL(path,import.meta.url),'utf8');
 const r=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});
 assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports:exp,Buffer,process,JSON,Date,require:p=>p==='node:crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});
 return exp;
}
const templates=load('../src/services/nativeOrgAgentTemplates.ts');
const mod=load('../src/services/nativeOrgAgentTools.ts',{'../config/database':{getPool(){throw Error('unbound');}},'./nativeOrgAgentTemplates':templates});
const a={userId:'owner-a',brandId:'brand-a'}, b={userId:'owner-b',brandId:'brand-b'};
function profile(name='Aurora'){
 return {agent_name:name,tone:'professional',include_emojis:true,max_length:500,objective:'Atender',business_context:'Produtos',
  communication_rules:'Respeitar consentimento',training_notes:'Treinar',first_contact_script:'Olá',value_proposition:'Qualidade',preferred_terms:'cliente',forbidden_terms:'spam',objections:'preço => explicar'};
}
function channel(){
 return {enabled:false,training_channel:'Teste',persona_override:'',tone_override:'',first_contact_override:'',
  channel_rules:'',faq_json:'pergunta => resposta',max_chars:500,max_bubbles:3,sales_mode:'assist',split_long_replies:true,
  include_catalog:true,include_kb:true,include_skills:true};
}
async function fixture(t){
 process.env.NATIVE_ORG_AGENT_TOOLS_ENABLED='true';
 const pg=new PGlite();await pg.waitReady;
 t.after(async()=>{delete process.env.NATIVE_ORG_AGENT_TOOLS_ENABLED;await pg.close();});
 await pg.exec(`CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text NOT NULL,status text NOT NULL);
 INSERT INTO brand_units VALUES ('brand-a','owner-a','active'),('brand-b','owner-b','active'),('brand-old','owner-a','suspended');
 CREATE TABLE ai_agent_profiles_brand(user_id text,brand_id text,agent_name text,tone text,include_emojis boolean,max_length int,objective text,preferred_terms jsonb,objections_json jsonb);
 INSERT INTO ai_agent_profiles_brand VALUES('owner-a','brand-a','Aurora','friendly',true,500,'A','["oi"]','[{"signal":"p","response":"r"}]'),('owner-b','brand-b','SECRET FOREIGN','formal',false,500,'B','[]','[]');
 CREATE TABLE ai_agent_profiles(user_id text,brand_id text,company_id text,agent_name text,updated_at timestamptz);
 INSERT INTO ai_agent_profiles VALUES('owner-a',NULL,'brand-old','NO COMPANY FALLBACK',now());
 CREATE TABLE brand_channel_attendance(brand_id text,channel text,enabled bool,persona_override text,max_chars int,faq_json jsonb);
 INSERT INTO brand_channel_attendance VALUES('brand-a','instagram',false,'Aurora IG',500,'[{"q":"oi","a":"ola"}]'),('brand-b','whatsapp',true,'FOREIGN PERSONA',500,'[]');
 CREATE TABLE ai_global_settings(brand_id text,auto_reply_enabled bool);
 INSERT INTO ai_global_settings VALUES('brand-a',false),('brand-b',true);
 CREATE TABLE brand_skills(id text, user_id text,brand_id text, name text,slug text,description text,skill_type text,instructions text,trigger_keywords jsonb,is_active bool,confidence_score int,sort_order int,created_at timestamptz);
 INSERT INTO brand_skills VALUES('skill-a','owner-a','brand-a','FAQ','faq','Perguntas','info','Responder','["oi"]',true,90,1,now()),('skill-b','owner-b','brand-b','FOREIGN SKILL','foreign','Outro','info','PRIVATE','[]',true,99,1,now());
 CREATE TABLE knowledge_base(id text,user_id text,company_id text,title text,content text,updated_at timestamptz);
 INSERT INTO knowledge_base VALUES('legacy-k','owner-a','brand-a','SECRET ACCOUNT','não expor',now());`);
 await pg.exec(migration);
 await pg.exec("INSERT INTO native_org_agent_tools_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true),('owner-a','brand-old',true)");
 const pool=()=>({getConnection:async()=>({query:async(sql,args=[])=>{
   let n=0;const psql=sql.replace(/\?/g,()=>'$'+(++n));
   const r=await pg.query(psql,args);
   const selected=/^\s*SELECT/i.test(sql),meta={rowCount:r.affectedRows??r.rows.length,affectedRows:r.affectedRows??r.rows.length};
   return [selected?r.rows:meta,meta];
  },release(){}})});
 return {pg,service:new mod.NativeOrgAgentTools(pool)};
}
test('strict scope and real source state, no account-level knowledge or sibling leakage',async t=>{
 const {pg,service}=await fixture(t),s=await service.snapshot(a);
 assert.equal(s.profile.agent_name,'Aurora');assert.equal(s.profile_source,'brand');
 assert.equal(s.channels.instagram.persona_override,'Aurora IG');assert.equal(s.channel_sources.whatsapp,'not_configured');
 assert.equal(s.global_ai,false);assert.equal(s.skills.length,1);assert.equal(s.skills[0].id,'skill-a');
 assert.equal(s.templates.length,10);assert.equal(s.knowledge_status,'account_scope_unavailable');assert.equal(s.knowledge.length,0);
 assert.ok(!JSON.stringify(s).includes('FOREIGN'));assert.ok(!JSON.stringify(s).includes('SECRET'));
 await assert.rejects(service.snapshot({userId:a.userId,brandId:b.brandId}),/brand_scope_required/);
 await assert.rejects(service.snapshot({userId:a.userId,brandId:'brand-old'}),/brand_scope_required/);
 assert.equal((await pg.query("SELECT has_table_privilege('anon','native_org_agent_tools_drafts','SELECT') AS allowed")).rows[0].allowed,false);
});
test('revision-bound save, ambiguous-response retry reuses exact receipt, no canonical writes',async t=>{
 const {pg,service}=await fixture(t),d=await service.save(a,{section:'profile',revision:0,document:profile()});
 assert.equal(d.revision,1);assert.match(d.receipt,/^[a-f0-9]{32}$/);
 const replay=await service.save(a,{section:'profile',revision:0,document:profile()});assert.equal(replay.receipt,d.receipt);
 await assert.rejects(service.save(a,{section:'profile',revision:0,document:profile('changed')}),/revision_conflict/);
 const next=await service.save(a,{section:'profile',revision:1,document:profile('Changed')});assert.equal(next.revision,2);
 const s=await service.snapshot(a);assert.equal(s.drafts[0].document.agent_name,'Changed');
 assert.equal(s.profile.agent_name,'Aurora');assert.equal((await pg.query("SELECT count(*)::int AS n FROM native_org_agent_tools_drafts")).rows[0].n,1);
 assert.equal((await service.snapshot(b)).drafts.length,0);
 assert.equal((await pg.query("SELECT auto_reply_enabled FROM ai_global_settings WHERE brand_id='brand-a'")).rows[0].auto_reply_enabled,false);
});
test('validates channel caps, exact field list, text pairs and feature opt-in; no arbitrary activation',async t=>{
 const {pg,service}=await fixture(t);
 await assert.rejects(service.save(a,{section:'instagram',revision:0,document:{...channel(),max_chars:4096}}),/invalid_field/);
 await assert.rejects(service.save(a,{section:'instagram',revision:0,document:{...channel(),api_key:'never'}}),/invalid_document/);
 await assert.rejects(service.save(a,{section:'instagram',revision:0,document:{...channel(),faq_json:'sem resposta'}}),/invalid_pairs/);
 await assert.rejects(service.save(a,{section:'skill:bad',revision:0,document:{name:'x'}}),/incomplete_document/);
 await service.save(a,{section:'instagram',revision:0,document:channel()});
 const row=(await pg.query("SELECT max_chars,enabled FROM brand_channel_attendance WHERE brand_id='brand-a'")).rows[0];assert.equal(row.max_chars,500);assert.equal(row.enabled,false);
 await pg.exec("UPDATE native_org_agent_tools_brands SET enabled=false WHERE user_id='owner-a'");
 await assert.rejects(service.snapshot(a),/pilot_disabled/);
});
test('HTTP route rejects affiliate/platform/foreign header, disabled plan, and has no execution endpoint',async t=>{
 const {service}=await fixture(t),express=require('express');
 let feature=true;
 const route=load('../src/routes/nativeOrgAgentTools.ts',{
   express,
   '../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer fixture')return res.sendStatus(401);req.user={userId:a.userId,credential_type:req.headers['x-affiliate']==='yes'?'afiliado':'owner',platform:req.headers['x-platform']==='yes'};next();}},
   '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId=a.brandId;next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:a.userId,ownerUserId:a.userId,isAffiliate:req.headers['x-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{agent_workspace:true},features:{agent_workspace:feature}})},
   '../config/identity':{isPlatformPrincipal:u=>u.platform===true},
   '../services/nativeOrgAgentTools':{...mod,NativeOrgAgentTools:class{constructor(){return service;}}}
 }).default;
 const app=express();app.use(express.json());app.use('/agent',route);
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.on('listening',r));t.after(()=>server.close());
 const url='http://127.0.0.1:'+server.address().port+'/agent',headers={Authorization:'Bearer fixture','X-Brand-Id':a.brandId,'Content-Type':'application/json'};
 assert.equal((await fetch(url)).status,401);
 assert.equal((await fetch(url,{headers:{...headers,'X-Brand-Id':b.brandId}})).status,403);
 assert.equal((await fetch(url,{headers:{...headers,'X-Affiliate':'yes'}})).status,403);
 assert.equal((await fetch(url,{headers:{...headers,'X-Platform':'yes'}})).status,403);
 feature=false;assert.equal((await fetch(url,{headers})).status,403);feature=true;
 const res=await fetch(url,{headers});assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'no-store');assert.equal((await res.json()).execution_enabled,false);
 const saved=await fetch(url+'/draft',{headers,method:'PUT',body:JSON.stringify({section:'profile',revision:0,document:profile()})});assert.equal(saved.status,200);assert.equal((await saved.json()).draft.revision,1);
 assert.equal((await fetch(url+'/generate',{headers,method:'POST',body:'{}'})).status,404);
 assert.equal((await fetch(url+'/activate',{headers,method:'POST',body:'{}'})).status,404);
});
