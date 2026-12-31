import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
const migration=readFileSync(new URL('../docs/migrations/native-org-social.sql',import.meta.url),'utf8');
const exports={};
const compiled=ts.transpileModule(readFileSync(new URL('../src/services/nativeOrgSocial.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert.equal(compiled.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
vm.runInNewContext(compiled.outputText,{exports,process,URL,Date,JSON,require:p=>p==='crypto'?crypto:p==='../config/database'?{getPool(){throw Error('unbound');}}:require(p)});
const a={userId:'owner-a',brandId:'brand-a'},b={userId:'owner-b',brandId:'brand-b'};
async function fixture(t){
 process.env.NATIVE_ORG_SOCIAL_ENABLED='true';
 const pg=new PGlite();await pg.waitReady;t.after(async()=>{delete process.env.NATIVE_ORG_SOCIAL_ENABLED;await pg.close();});
 await pg.exec(`CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,status text);
 INSERT INTO brand_units VALUES('brand-a','owner-a','active'),('brand-b','owner-b','active'),('old-brand','owner-a','suspended');
 CREATE TABLE facebook_connections(user_id text,brand_id text,page_name text,page_category text,followers_count int,fan_count int,is_active bool,updated_at timestamptz,token_expires_at timestamptz,page_access_token text);
 INSERT INTO facebook_connections VALUES('owner-a','brand-a','Aurora','Studio',250,210,true,now(),NULL,'SECRET A'),('owner-b','brand-b','FOREIGN BRAND','Other',10000,10000,true,now(),NULL,'SECRET B');
 CREATE TABLE facebook_posts(id text,brand_id text,post_type text,message text,status text,scheduled_at timestamptz,published_at timestamptz,updated_at timestamptz,likes_count int,comments_count int,shares_count int,reach int,media_url text);
 INSERT INTO facebook_posts VALUES('post-a','brand-a','text','Coleção Aurora','published',NULL,now(),now(),18,2,4,200,'https://example.invalid/private-a'),('post-b','brand-b','text','FOREIGN POST','published',NULL,now(),now(),300,20,50,10000,'https://example.invalid/private-b');
 CREATE TABLE email_templates(slug text,scope text,brand_id text,subject_template text,html_template text,text_template text,variables jsonb,description text,is_active boolean,updated_at timestamptz);
 INSERT INTO email_templates VALUES('status-pedido','tenant',NULL,'Pedido {{order_id}}','<p>Status</p>','Status','["order_id"]','Envio',true,now()),('status-pedido','tenant','brand-a','Aurora {{order_id}}','<p>Aurora</p>','Aurora','["order_id"]','Personalizado',false,now()),('status-pedido','tenant','brand-b','FOREIGN SUBJECT','<p>FOREIGN</p>','SECRET','[]','Outro',true,now()),('admin-system','system',NULL,'SYSTEM SECRET','Admin','Admin','[]','System',true,now());
 CREATE TABLE email_logs(template_slug text,scope text,brand_id text,status text,created_at timestamptz,to_email text,subject text,error_message text);
 INSERT INTO email_logs VALUES('status-pedido','tenant','brand-a','sent',now(),'private@example.invalid','PRIVATE SUBJECT','PRIVATE ERROR'),('status-pedido','tenant','brand-a','failed',now(),'private2@example.invalid','PRIVATE2','PRIVATE2'),('status-pedido','tenant','brand-b','sent',now(),'foreign@example.invalid','FOREIGN LOG','FOREIGN'),('admin-system','system','brand-a','sent',now(),'system@example.invalid','SYSTEM LOG','SYSTEM'),('status-pedido','tenant','brand-a','sent',now()-interval '90 days','old@example.invalid','OLD LOG','OLD');`);
 await pg.exec(migration);
 await pg.exec("INSERT INTO native_org_social_brands VALUES ('owner-a','brand-a',true),('owner-b','brand-b',true),('owner-a','old-brand',true)");
 const pool=()=>({getConnection:async()=>({query:async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);const meta={rowCount:r.affectedRows??r.rows.length,affectedRows:r.affectedRows??r.rows.length};return [/^\s*SELECT/i.test(sql)?r.rows:meta,meta];},release(){}})});
 return {pg,svc:new exports.NativeOrgSocial(pool)};
}
const op=n=>n.toString(16).padStart(32,'0');
const post=(n=1,p={})=>({operation_id:op(n),id:null,revision:0,kind:'facebook_post',payload:{title:'Coleção',body:'Conheça a coleção',link:'https://example.invalid/produto',proposed_wall:'2027-01-05T10:30',...p}});
test('Facebook reads exact owner brand, recorded metrics only, no URL or token',async t=>{
 const {pg,svc}=await fixture(t);
 const r=await svc.facebook(a);
 assert.equal(r.connection.status,'registered');assert.equal(r.connection.followers,250);assert.equal(r.posts.length,1);assert.equal(r.posts[0].media_present,true);
 assert.equal(r.external_actions_enabled,false);assert.equal(r.metrics_scope,'local_recorded');
 assert.doesNotMatch(JSON.stringify(r),/SECRET|FOREIGN|example.invalid/);
 await assert.rejects(svc.facebook({userId:'owner-a',brandId:'brand-b'}),/brand_scope_required/);
 await assert.rejects(svc.facebook({userId:'owner-a',brandId:'old-brand'}),/brand_scope_required/);
 await pg.exec("UPDATE facebook_connections SET user_id='owner-b' WHERE brand_id='brand-a'");
 await assert.rejects(svc.facebook(a),/connection_scope_conflict/);
});
test('Email tenant default + override detail and aggregate privacy; never system template',async t=>{
 const {svc}=await fixture(t);
 const r=await svc.emails(a);assert.equal(r.templates.length,1);assert.equal(r.templates[0].active,false);assert.equal(r.templates[0].overridden,true);
 assert.equal(r.logs.length,2);assert.equal(r.logs.reduce((s,l)=>s+l.total,0),2);
 assert.doesNotMatch(JSON.stringify(r),/PRIVATE|FOREIGN|SYSTEM|OLD|@/);
 const d=await svc.template(a,{slug:'status-pedido'});
 assert.equal(d.template.subject,'Aurora {{order_id}}');assert.equal(d.default_template.subject,'Pedido {{order_id}}');
 assert.equal((await svc.template(b,{slug:'status-pedido'})).template.subject,'FOREIGN SUBJECT');
 await assert.rejects(svc.template(a,{slug:'admin-system'}),/template_unavailable/);
});
test('private Facebook draft idempotency, exact revision, cross-brand rejection and archive',async t=>{
 const {pg,svc}=await fixture(t);
 const first=await svc.save(a,'facebook',post());
 assert.equal(first.draft.payload.proposed_utc,'2027-01-05T13:30:00.000Z');
 assert.equal((await svc.save(a,'facebook',post())).draft.id,first.draft.id);
 await assert.rejects(svc.save(a,'facebook',post(1,{body:'changed'})),/operation_conflict/);
 await assert.rejects(svc.draft(b,'facebook',{id:first.draft.id}),/draft_unavailable/);
 await assert.rejects(svc.draft(a,'emails',{id:first.draft.id}),/invalid_kind/);
 const second=await svc.save(a,'facebook',{...post(2,{body:'Edited'}),id:first.draft.id,revision:1});
 assert.equal(second.draft.revision,2);assert.equal((await svc.draft(a,'facebook',{id:first.draft.id})).draft.payload.body,'Edited');
 await assert.rejects(svc.save(a,'facebook',{...post(3),id:first.draft.id,revision:1}),/revision_conflict/);
 const arc={operation_id:op(4),id:first.draft.id,revision:2,confirm:true};
 assert.equal((await svc.archive(a,'facebook',arc)).archived,true);assert.equal((await svc.archive(a,'facebook',arc)).archived,true);
 assert.equal((await svc.facebook(a)).drafts.length,0);assert.equal((await svc.facebook(a)).posts.length,1);
 assert.equal((await pg.query("SELECT has_table_privilege('anon','native_org_social_drafts','SELECT') AS allowed")).rows[0].allowed,false);
 assert.equal((await pg.query("SELECT status FROM facebook_posts WHERE id='post-a'")).rows[0].status,'published');
});
test('email editing stays private, source conflict blocks stale draft and pilot off blocks write',async t=>{
 const {pg,svc}=await fixture(t);
 const src=(await svc.template(a,{slug:'status-pedido'})).template;
 const data={slug:src.slug,source_revision:src.source_revision,subject:'Nova proposta',html:'<p>Proposta</p>',body:'Proposta',proposed_active:true};
 const request={operation_id:op(1),id:null,revision:0,kind:'email_template',payload:data};
 const r=await svc.save(a,'emails',request);
 assert.equal(r.draft.payload.subject,'Nova proposta');
 const summary=await svc.emails(a);assert.equal(summary.templates[0].subject,'Aurora {{order_id}}');assert.equal(summary.templates[0].active,false);assert.equal(summary.drafts.length,1);assert.equal(summary.drafts[0].title,'Nova proposta');assert.equal('payload' in summary.drafts[0],false);
 await pg.exec("UPDATE email_templates SET subject_template='Atualizado fora do Studio' WHERE brand_id='brand-a'");
 await assert.rejects(svc.save(a,'emails',{...request,operation_id:op(2),id:r.draft.id,revision:1}),/source_revision_conflict/);
 await pg.exec("UPDATE native_org_social_brands SET enabled=false WHERE brand_id='brand-a'");
 assert.equal((await svc.emails(a)).private_enabled,false);assert.equal((await svc.emails(a)).drafts.length,0);
 await assert.rejects(svc.save(a,'facebook',post(8)),/private_studio_disabled/);
});
test('invalid inputs, links, proposal dates and external activation are rejected',async t=>{
 const {svc}=await fixture(t);
 await assert.rejects(svc.save(a,'facebook',post(1,{status:'published'})),/invalid_input/);
 await assert.rejects(svc.save(a,'facebook',post(2,{link:'http://example.invalid'})),/invalid_link/);
 await assert.rejects(svc.save(a,'facebook',post(3,{proposed_wall:'2027-02-31T12:00'})),/invalid_proposal_date/);
 await assert.rejects(svc.save(a,'facebook',{...post(4),kind:'email_template'}),/invalid_kind/);
 for(const kind of ['facebook_automation','facebook_reply']){
  const r=await svc.save(a,'facebook',{operation_id:kind.endsWith('reply')?op(5):op(6),id:null,revision:0,kind,payload:{title:'Proposta',trigger:'Dúvida',body:'Resposta de exemplo'}});
  assert.equal(r.draft.kind,kind);
 }
 assert.equal((await svc.facebook(a)).drafts.length,2);
});
test('route surface has no publish/send actions and denies affiliate, platform, mismatched header and disabled feature',async()=>{
 const out={};
 const route=ts.transpileModule(readFileSync(new URL('../src/routes/nativeOrgSocial.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.equal(route.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 const modules={
  express:require('express'),
  '../middleware/auth':{authMiddleware:(req,res,next)=>next()},
  '../middleware/brandContext':{requireBrandContext:(req,res,next)=>next()},
  '../services/instanceOwnership':{resolveInstanceAuthScope:req=>req.scope},
  '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{facebook:false}})},
  '../config/identity':{isPlatformPrincipal:user=>user?.platform===true},
  '../services/nativeOrgSocial':{
   NativeOrgSocial:class{async emails(s){return{seen:s,external_actions_enabled:false};}async facebook(){throw Error('disabled route called');}},
   OrgSocialError:exports.OrgSocialError
  }
 };
 vm.runInNewContext(route.outputText,{exports:out,require:p=>modules[p]??require(p)});
 const router=out.default,paths=router.stack.filter(l=>l.route).map(l=>l.route.path);
 assert.deepEqual(paths.sort(),['/facebook','/facebook/draft/read','/facebook/draft/save','/facebook/draft/archive','/emails','/emails/template','/emails/draft/read','/emails/draft/save','/emails/draft/archive'].sort());
 async function req(path,over={}){
  const r=router.stack.find(l=>l.route?.path===path).route.stack[0].handle;
  const res={code:200,value:null,headers:{},status(n){this.code=n;return this;},json(v){this.value=v;return this;},setHeader(k,v){this.headers[k]=v;}};
  await r({headers:{'x-brand-id':'brand-a'},brandId:'brand-a',scope:{actorUserId:'owner-a',ownerUserId:'owner-a',isAffiliate:false},user:{},...over},res);return res;
 }
 for(const over of [{headers:{'x-brand-id':'brand-b'}},{scope:{actorUserId:'aff',ownerUserId:'owner-a',isAffiliate:true}},{user:{platform:true}}]){
  assert.equal((await req('/emails',over)).code,403);
 }
 assert.equal((await req('/facebook')).code,403);
 const ready=await req('/emails');assert.equal(ready.code,200);assert.equal(ready.value.brand_id,'brand-a');assert.equal(ready.value.seen.userId,'owner-a');assert.equal(ready.headers['Cache-Control'],'no-store');
});
