import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(path,modules={}){
 const exp={},src=readFileSync(new URL(path,import.meta.url),'utf8');
 const r=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});
 assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports:exp,Buffer,process,JSON,Date,require:p=>p==='node:crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});
 return exp;
}
const mod=load('../src/services/nativeOrgAccountManagement.ts',{'../config/database':{getPool(){throw Error('unbound');}}});
const migration=readFileSync(new URL('../docs/migrations/native-org-account-management.sql',import.meta.url),'utf8');
const a={userId:'owner-a',brandId:'brand-a'},b={userId:'owner-b',brandId:'brand-b'},plan={limit:5,used:3,multi_brand:true};
async function fixture(t){
 process.env.NATIVE_ORG_ACCOUNT_MANAGEMENT_ENABLED='true';
 const pg=new PGlite();await pg.waitReady;t.after(async()=>{delete process.env.NATIVE_ORG_ACCOUNT_MANAGEMENT_ENABLED;await pg.close();});
 await pg.exec(`CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE TABLE users(id text PRIMARY KEY,account_kind text,role text,is_active bool,is_super_admin bool);
 INSERT INTO users VALUES('owner-a','org','org',true,false),('owner-b','org','admin',true,false),('staff','staff','manager',true,false),('master','org','admin',true,true);
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,name text,slug text,status text,is_default bool,created_at timestamptz DEFAULT now(),updated_at timestamptz DEFAULT now());
 INSERT INTO brand_units(id,user_id,name,slug,status,is_default) VALUES('brand-a','owner-a','Aurora','aurora','active',true),('brand-a2','owner-a','Estúdio','estudio','active',false),('brand-a3','owner-a','Anterior','anterior','archived',false),('brand-b','owner-b','FOREIGN BRAND','foreign-brand','active',true),('brand-staff','staff','Staff','staff','active',false),('brand-master','master','Master','master','active',false);
 CREATE TABLE user_brand_context(user_id text PRIMARY KEY,active_brand_id text);
 INSERT INTO user_brand_context VALUES('owner-a','brand-a'),('owner-b','brand-b');
 CREATE TABLE storefront_stores(id text,slug text);
 INSERT INTO storefront_stores VALUES('s1','already-used');
 CREATE TABLE client_types(id text PRIMARY KEY,user_id text,brand_id text,name text,color text,description text,icon text,updated_at timestamptz DEFAULT now());
 INSERT INTO client_types(id,user_id,brand_id,name,color,description) VALUES('type-a','owner-a','brand-a','Premium','#116a48',''),('type-a2','owner-a','brand-a2','PRIVATE SIBLING','#123456',''),('type-global','owner-a',NULL,'PRIVATE ACCOUNT','#000000',''),('type-b','owner-b','brand-b','FOREIGN TYPE','#123456','');
 CREATE TABLE roles(id text PRIMARY KEY,brand_id text,name text,slug text,description text,is_system bool,is_active bool,updated_at timestamptz DEFAULT now());
 INSERT INTO roles(id,brand_id,name,slug,description,is_system,is_active) VALUES('role-admin','brand-a','Administrador','admin','Sistema',true,true),('role-a','brand-a','Atendimento','atendimento','Equipe',false,true),('role-b','brand-b','FOREIGN ROLE','foreign','Other',false,true);
 CREATE TABLE permissions(id text PRIMARY KEY,resource text,action text,description text);
 INSERT INTO permissions VALUES('permission-1','clients','read','Consultar clientes'),('permission-2','inbox','write','Responder');
 CREATE TABLE role_permissions(role_id text,permission_id text);
 INSERT INTO role_permissions VALUES('role-admin','permission-1'),('role-admin','permission-2'),('role-a','permission-1'),('role-b','permission-2');
 CREATE TABLE user_brand_roles(id text,user_id text,brand_id text,role_id text,is_blocked bool);
 INSERT INTO user_brand_roles VALUES('r1','SECRET_MEMBER_A','brand-a','role-a',false),('r2','SECRET_MEMBER_B','brand-a','role-a',true),('r3','FOREIGN_MEMBER','brand-b','role-b',false);
 `);
 await pg.exec(migration);await pg.exec("INSERT INTO native_org_management_pilot_users(user_id,enabled) VALUES('owner-a',true),('owner-b',true),('staff',true),('master',true)");
 const pool=()=>({getConnection:async()=>({query:async(sql,args=[])=>{
   let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);
   const meta={rowCount:r.affectedRows??r.rows.length,affectedRows:r.affectedRows??r.rows.length};
   return [/^\s*SELECT/i.test(sql)?r.rows:meta,meta];
  },release(){}})});
 return {pg,service:new mod.NativeOrgAccountManagement(pool)};
}
const input=(id,kind,target,base,revision,document)=>({id,kind,target_id:target,base_revision:base,revision,document});
test('real owner metadata and current context, no PII or account-wide type leakage',async t=>{
 const {pg,service}=await fixture(t),x=await service.snapshot(a,plan);
 assert.equal(x.active_brand_id,'brand-a');assert.equal(x.brands.length,3);assert.equal(x.types.items.length,1);
 assert.equal(x.types.legacy_unscoped_count,1);
 const second=x.brands.find(r=>r.id==='brand-a2');assert.equal(second.can_archive,true);
 assert.equal(x.brands.find(r=>r.id==='brand-a').can_archive,false);
 assert.equal(x.team.roles.find(r=>r.id==='role-a').active_members,1);assert.equal(x.team.roles.find(r=>r.id==='role-a').blocked_members,1);
 assert.ok(!JSON.stringify(x).includes('FOREIGN'));assert.ok(!JSON.stringify(x).includes('PRIVATE'));assert.ok(!JSON.stringify(x).includes('SECRET'));
 await assert.rejects(service.snapshot({userId:a.userId,brandId:b.brandId},plan),/brand_scope_required/);
 await assert.rejects(service.snapshot({userId:'staff',brandId:'brand-staff'},plan),/owner_required/);
 await assert.rejects(service.snapshot({userId:'master',brandId:'brand-master'},plan),/owner_required/);
 assert.equal((await pg.query("SELECT active_brand_id FROM user_brand_context WHERE user_id='owner-a'")).rows[0].active_brand_id,'brand-a');
 assert.equal((await pg.query("SELECT has_table_privilege('anon','native_org_management_proposals','SELECT') AS allowed")).rows[0].allowed,false);
});
test('proposal create/rename/archive source revisions and receipt replay, no canonical mutation',async t=>{
 const {pg,service}=await fixture(t),x=await service.snapshot(a,plan),second=x.brands.find(r=>r.id==='brand-a2');
 const request=input('p1','brand_rename',second.id,second.revision,0,{name:'Estúdio Novo'});
 const first=await service.save(a,request),again=await service.save(a,request);assert.equal(first.receipt,again.receipt);assert.equal(first.revision,1);
 await assert.rejects(service.save(a,{...request,document:{name:'Outro'}}),/revision_conflict/);
 await pg.exec("UPDATE brand_units SET name='Alterado',updated_at=now()+interval '5 minutes' WHERE id='brand-a2'");
 assert.equal((await service.save(a,request)).receipt,first.receipt);
 await assert.rejects(service.save(a,{...request,revision:1,document:{name:'Novo'}}),/source_changed/);
 const refreshed=await service.snapshot(a,plan),source=refreshed.brands.find(r=>r.id==='brand-a2');
 const edit=await service.save(a,{...request,base_revision:source.revision,revision:1,document:{name:'Novo'}});assert.equal(edit.revision,2);
 const archive=await service.save(a,input('p2','brand_archive',source.id,source.revision,0,{reason:'Planejamento privado'}));assert.equal(archive.kind,'brand_archive');
 const current=refreshed.brands.find(r=>r.id==='brand-a');await assert.rejects(service.save(a,input('p3','brand_archive',current.id,current.revision,0,{reason:'não'})),/archive_protected/);
 await assert.rejects(service.save(a,input('p4','brand_create',null,null,0,{name:'Already Used'})),/slug_in_use/);
 await assert.rejects(service.save(a,input('p5','brand_create',null,null,0,{name:'Foreign Brand'})),/slug_in_use/);
 const create=await service.save(a,input('p6','brand_create',null,null,0,{name:'Nova operação'}));assert.equal(create.revision,1);
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM brand_units WHERE user_id='owner-a'")).rows[0].n,3);
 assert.equal((await pg.query("SELECT status,slug FROM brand_units WHERE id='brand-a2'")).rows[0].status,'active');
 assert.equal((await pg.query("SELECT slug FROM brand_units WHERE id='brand-a2'")).rows[0].slug,'estudio');
 assert.equal((await service.snapshot(b,plan)).proposals.length,0);
});
test('types and role proposals scope exact brand, system protected, no permission granting',async t=>{
 const {pg,service}=await fixture(t),x=await service.snapshot(a,plan),type=x.types.items[0],role=x.team.roles.find(r=>r.id==='role-a'),system=x.team.roles.find(r=>r.id==='role-admin');
 await assert.rejects(service.save(a,input('bad','type_edit','type-b','1'.repeat(64),0,{name:'x',color:'#111111',description:''})),/target_unavailable/);
 await assert.rejects(service.save(a,input('bad2','type_create',null,null,0,{name:'premium',color:'#111111',description:''})),/name_in_use/);
 const saved=await service.save(a,input('type-proposal','type_edit',type.id,type.revision,0,{name:'VIP',color:'#ABCDEF',description:'Teste'}));assert.equal(saved.document.color,'#abcdef');
 await assert.rejects(service.save({userId:a.userId,brandId:'brand-a2'},input('type-proposal','type_edit',type.id,type.revision,1,{name:'VIP',color:'#abcdef',description:''})),/proposal_conflict/);
 assert.equal((await service.snapshot({userId:a.userId,brandId:'brand-a2'},plan)).proposals.length,0);
 await assert.rejects(service.save(a,input('sys','role_edit',system.id,system.revision,0,{name:'sys',description:'',permission_ids:['permission-1']})),/target_unavailable/);
 await assert.rejects(service.save(a,input('fake','role_create',null,null,0,{name:'new',description:'',permission_ids:['unknown']})),/invalid_permissions/);
 const r=await service.save(a,input('role-proposal','role_edit',role.id,role.revision,0,{name:'Atendimento revisado',description:'escopo',permission_ids:['permission-2','permission-1']}));
 assert.deepEqual(Array.from(r.document.permission_ids),['permission-1','permission-2']);
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM role_permissions WHERE role_id='role-a'")).rows[0].n,1);
 assert.equal((await pg.query("SELECT name FROM client_types WHERE id='type-a'")).rows[0].name,'Premium');
});
test('actual HTTP route exact auth guard before entitlement and no delete/activate/invite endpoint',async t=>{
 const {service}=await fixture(t),express=require('express');let calls=0;
 const route=load('../src/routes/nativeOrgAccountManagement.ts',{
   express,'../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer fixture')return res.sendStatus(401);req.user={userId:a.userId,radar_only:req.headers['x-radar']==='yes',platform:req.headers['x-platform']==='yes'};next();}},
   '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:a.userId,ownerUserId:a.userId,isAffiliate:req.headers['x-affiliate']==='yes'})},
   '../services/planEntitlements':{getEntitlements:async()=>{calls++;return {brand:{active:true},maintenance_mode:false,limits:{brands:5},usage:{brands:3},features:{multi_brand:true}};}},
   '../config/identity':{isPlatformPrincipal:u=>u.platform===true},
   '../services/nativeOrgAccountManagement':{...mod,NativeOrgAccountManagement:class{constructor(){return service;}}}
 }).default;
 const app=express();app.use(express.json());app.use('/org',route);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.on('listening',r));t.after(()=>server.close());
 const url='http://127.0.0.1:'+server.address().port+'/org',headers={Authorization:'Bearer fixture','X-Brand-Id':a.brandId,'Content-Type':'application/json'};
 assert.equal((await fetch(url)).status,401);
 for(const h of [{'X-Brand-Id':b.brandId},{'X-Affiliate':'yes'},{'X-Platform':'yes'},{'X-Radar':'yes'}])assert.equal((await fetch(url,{headers:{...headers,...h}})).status,403);
 assert.equal(calls,0);
 const res=await fetch(url,{headers});assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'no-store');assert.equal((await res.json()).execution_enabled,false);
 assert.equal((await fetch(url+'/proposal',{headers,method:'PUT',body:JSON.stringify(input('qa','brand_create',null,null,0,{name:'Planejada'}))})).status,200);
 for(const p of ['/activate','/invite','/delete'])assert.equal((await fetch(url+p,{headers,method:'POST',body:'{}'})).status,404);
});
test('actual QA-only canonical client type creation/rename, exact idempotent application receipt, no delete',async t=>{
 const {pg,service}=await fixture(t),oldMode=process.env.NODE_ENV;
 delete process.env.NODE_ENV;process.env.NATIVE_ORG_CLIENT_TYPE_MUTATION_ENABLED='true';
 t.after(()=>{delete process.env.NATIVE_ORG_CLIENT_TYPE_MUTATION_ENABLED;delete process.env.NATIVE_ORG_CLIENT_TYPE_MUTATION_ENV;if(oldMode!==undefined)process.env.NODE_ENV=oldMode;else delete process.env.NODE_ENV;});
 const p=await service.save(a,input('qa-create','type_create',null,null,0,{name:'Revenda Especial',color:'#123456',description:'QA'}));
 const request={proposal_id:p.id,revision:p.revision,proposal_receipt:p.receipt,confirm_qa:true};
 await assert.rejects(service.applyType(a,request),/type_mutation_disabled/);
 process.env.NATIVE_ORG_CLIENT_TYPE_MUTATION_ENV='isolated_qa';
 await assert.rejects(service.applyType(a,request),/type_mutation_disabled/);
 await pg.exec("UPDATE native_org_management_pilot_users SET type_mutation_enabled=true WHERE user_id='owner-a'");
 assert.equal((await service.snapshot(a,plan)).type_mutation_enabled,true);
 process.env.NODE_ENV='production';await assert.rejects(service.applyType(a,request),/type_mutation_disabled/);delete process.env.NODE_ENV;
 await assert.rejects(service.applyType(a,{...request,confirm_qa:false}),/invalid_request/);
 await assert.rejects(service.applyType({userId:a.userId,brandId:'brand-a2'},request),/proposal_unavailable/);
 const applied=await service.applyType(a,request),replay=await service.applyType(a,request);
 assert.equal(applied.receipt,replay.receipt);assert.equal(applied.result.id,replay.result.id);assert.equal(applied.type_mutation,'qa_only');
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM client_types WHERE brand_id='brand-a' AND name='Revenda Especial'")).rows[0].n,1);
 assert.equal((await service.snapshot(a,plan)).proposals.find(p=>p.id==='qa-create').applied.receipt,applied.receipt);
 await assert.rejects(service.save(a,input('qa-create','type_create',null,null,1,{name:'Other',color:'#ffffff',description:''})),/already_applied/);
 await pg.query("UPDATE client_types SET icon='preserve-icon' WHERE id=$1",[applied.result.id]);
 const current=(await service.snapshot(a,plan)).types.items.find(t=>t.id===applied.result.id);
 const rename=await service.save(a,input('qa-edit','type_edit',current.id,current.revision,0,{name:'Revenda Especial Nova',color:'#998877',description:'Editar'}));
 const r=await service.applyType(a,{proposal_id:rename.id,revision:rename.revision,proposal_receipt:rename.receipt,confirm_qa:true});
 assert.equal(r.result.id,current.id);assert.equal(r.result.name,'Revenda Especial Nova');
 const row=(await pg.query("SELECT * FROM client_types WHERE id=$1",[current.id])).rows[0];assert.equal(row.icon,'preserve-icon');assert.equal(row.brand_id,'brand-a');
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM native_org_management_type_receipts")).rows[0].n,2);
 assert.equal((await pg.query("SELECT name FROM client_types WHERE id='type-b'")).rows[0].name,'FOREIGN TYPE');
 const arch=await service.save(a,input('qa-archive','type_archive',r.result.id,r.result.revision,0,{reason:'Não aplicar'}));
 await assert.rejects(service.applyType(a,{proposal_id:arch.id,revision:arch.revision,proposal_receipt:arch.receipt,confirm_qa:true}),/proposal_unavailable/);
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM client_types WHERE id=$1",[current.id])).rows[0].n,1);
 const stale=await service.save(a,input('qa-stale','type_edit',r.result.id,r.result.revision,0,{name:'not applied',color:'#ffffff',description:''}));
 await pg.query("UPDATE client_types SET name='externo',updated_at=now()+interval '1 minute' WHERE id=$1",[current.id]);
 await assert.rejects(service.applyType(a,{proposal_id:stale.id,revision:stale.revision,proposal_receipt:stale.receipt,confirm_qa:true}),/source_changed/);
});
