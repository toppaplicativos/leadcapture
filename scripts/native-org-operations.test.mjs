import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
const compiled=ts.transpileModule(readFileSync(new URL('../src/services/nativeOrgOperations.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert.equal(compiled.diagnostics.filter(x=>x.category===ts.DiagnosticCategory.Error).length,0);
const exports={};
vm.runInNewContext(compiled.outputText,{exports,Date,JSON,process,require:p=>p==='crypto'?crypto:p==='../config/database'?{getPool(){throw Error('No live connection');}}:require(p)});
const {NativeOrgOperations}=exports;
const A={userId:'owner-a',brandId:'brand-a'},B={userId:'owner-b',brandId:'brand-b'},ownSibling={userId:'owner-a',brandId:'brand-c'};
const migration=readFileSync(new URL('../docs/migrations/native-org-operations-access.sql',import.meta.url),'utf8');
async function fixture(t){
 const db=new PGlite();await db.waitReady;t.after(()=>db.close());
 await db.exec(`
 CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,name text,slug text,status text);
 INSERT INTO brand_units VALUES ('brand-a','owner-a','Aurora','aurora','active'),('brand-b','owner-b','Brisa','brisa','active'),('brand-c','owner-a','Cais','cais','active'),('inactive','owner-a','Inactive','inactive','suspended');
 CREATE TABLE users(id text PRIMARY KEY,name text,email text,account_kind text,role text,is_super_admin bool,password_hash text,is_active bool DEFAULT true);
 INSERT INTO users(id,name,email,account_kind,role,is_super_admin,password_hash) VALUES ('owner-a','Owner A','oa@invalid','org','org',false,'SECRET'),('owner-b','Owner B','ob@invalid','org','org',false,'SECRET-C'),('staff-a','Ana','a@invalid','staff','operator',false,'SECRET-A'),('staff-b','Bento','b@invalid','staff','manager',false,'SECRET-B'),('master','Master','master@invalid','platform','admin',true,'SECRET-M');
 CREATE TABLE roles(id text PRIMARY KEY,brand_id text,name text,slug text,description text,is_active bool);
 INSERT INTO roles VALUES ('ra','brand-a','Financeiro','financeiro','Financeiro',true),('rb','brand-b','Gestor','gerente','Gerente',true),('rc','brand-c','Pessoas','rh','RH',true);
 CREATE TABLE user_brand_roles(id text PRIMARY KEY,user_id text,brand_id text,role_id text,is_blocked bool,updated_at timestamp DEFAULT now());
 INSERT INTO user_brand_roles(id,user_id,brand_id,role_id,is_blocked) VALUES ('aba','staff-a','brand-a','ra',false),('aba-o','owner-a','brand-a','ra',false),('aba-m','master','brand-a','ra',false),('abb','staff-b','brand-b','rb',false),('abc','staff-a','brand-c','rc',false);
 CREATE TABLE stock_app_credentials(id text PRIMARY KEY,owner_user_id text,brand_id text,manager_user_id text,email text,credential_type text,is_active bool,updated_at timestamp DEFAULT now());
 INSERT INTO stock_app_credentials(id,owner_user_id,brand_id,manager_user_id,email,credential_type,is_active) VALUES ('sa','owner-a','brand-a','staff-a','a@invalid','estoque',true),('sb','owner-b','brand-b','staff-b','b@invalid','estoque',true),('sc','owner-a','brand-c','staff-a','a@invalid','estoque',true),('so','owner-a','brand-a','owner-a','oa@invalid','estoque',true);
 CREATE TABLE administrative_audit_log(id varchar(36) PRIMARY KEY,brand_id text,actor_user_id text,action text,resource_type text,resource_id text,summary text);
 CREATE TABLE mob_settings(id text PRIMARY KEY,owner_user_id text,brand_id text,enabled bool,operation_name text,contact_phone text,logistics_manager_name text,default_origin_address text,prep_time_minutes int,max_radius_km float,distribution_mode text,max_concurrent_per_courier int,pricing_model text,pricing_config_json jsonb,modes_json jsonb,show_courier_location_to_customer bool,updated_at timestamp DEFAULT now(),proof_mode text,require_otp bool);
 INSERT INTO mob_settings(id,owner_user_id,brand_id,enabled,operation_name,contact_phone,logistics_manager_name,default_origin_address,prep_time_minutes,max_radius_km,distribution_mode,max_concurrent_per_courier,pricing_model,pricing_config_json,modes_json,show_courier_location_to_customer,proof_mode,require_otp) VALUES
 ('ma','owner-a','brand-a',true,'Aurora Mob','00','Ana','Rua teste',25,12,'manual',3,'per_km','{"base_fee":5,"per_km":2,"free_km":1,"free_above":100,"min_order":10,"bands":[{"up_to_km":3,"fee":7}]}','{"own":true,"pickup":true}',true,'pin',true),
 ('mb','owner-b','brand-b',false,'Brisa','00','Bento','Outro',30,5,'manual',1,'fixed','{"fixed_fee":24}','{}',false,'photo',false);
 CREATE TABLE mob_couriers(id text PRIMARY KEY,full_name text,ops_status text,cadastro_status text,rating_avg float,vehicle_json jsonb,cpf text,pix_key text,last_lat float,last_lng float);
 INSERT INTO mob_couriers VALUES ('ca','Ana Demo','available','approved',4.9,'{"type":"moto"}','SECRET-CPF','SECRET-PIX',99,99),('cb','Bento Demo','busy','approved',4.1,'{"type":"bike"}','FOREIGN-CPF','FOREIGN-PIX',1,2);
 CREATE TABLE mob_courier_memberships(id text PRIMARY KEY,courier_id text,owner_user_id text,brand_id text,status text,created_at timestamp DEFAULT now());
 INSERT INTO mob_courier_memberships(id,courier_id,owner_user_id,brand_id,status) VALUES ('cma','ca','owner-a','brand-a','approved'),('cmb','cb','owner-b','brand-b','approved'),('cmc','ca','owner-b','brand-b','approved');
 CREATE TABLE mob_deliveries(id text PRIMARY KEY,owner_user_id text,brand_id text,order_id text,modality text,status text,priority int,courier_id text,customer_name text,distance_km float,delivery_fee decimal,eta_minutes int,created_at timestamp DEFAULT now(),updated_at timestamp DEFAULT now(),sla_deadline_at timestamp,courier_payout decimal,delivery_pin text,tracking_token text);
 INSERT INTO mob_deliveries(id,owner_user_id,brand_id,order_id,modality,status,priority,courier_id,customer_name,distance_km,delivery_fee,eta_minutes,courier_payout,delivery_pin,tracking_token) VALUES
 ('d1','owner-a','brand-a','o1','own','ready_for_dispatch',1,NULL,'Cliente QA',3,12,20,NULL,'PIN-1','SECRET-TRACKER'),
 ('d2','owner-a','brand-a','o2','own','en_route',0,'ca','Cliente QA2',5,15,30,NULL,'PIN-2','SECRET-TRACKER'),
 ('d3','owner-a','brand-a','o3','pickup','ready_for_dispatch',0,NULL,'Retirada QA',0,0,0,NULL,'PIN-3','SECRET-TRACKER'),
 ('d4','owner-a','brand-a','o4','own','delivered',0,'ca','Entregue QA',6,19,30,NULL,'PIN-4','SECRET-TRACKER'),
 ('d5','owner-a','brand-a','o5','own','delivered',0,'ca','Entregue QA2',2,9,20,4,'PIN-5','SECRET-TRACKER'),
 ('d6','owner-b','brand-b','o6','own','en_route',0,'ca','FOREIGN',2,16,20,NULL,'PIN-6','SECRET-TRACKER');
 CREATE TABLE mob_location_points(id serial PRIMARY KEY,courier_id text,delivery_id text,brand_id text,lat float,lng float,recorded_at timestamp);
 INSERT INTO mob_location_points(courier_id,delivery_id,brand_id,lat,lng,recorded_at) VALUES ('ca','d2','brand-a',-3.7,-38.5,now()),('ca','d6','brand-b',-10,-11,now()),('ca','d4','brand-a',-12,-13,now()),('ca','d2','brand-a',-15,-16,now()-interval '19 minutes');
 CREATE TABLE mob_routes(id text PRIMARY KEY,owner_user_id text,brand_id text,status text,total_distance_km float,total_stops int,updated_at timestamp DEFAULT now());
 INSERT INTO mob_routes(id,owner_user_id,brand_id,status,total_distance_km,total_stops) VALUES ('ruta','owner-a','brand-a','active',9,3),('rutb','owner-b','brand-b','active',8,2);
 CREATE TABLE mob_vehicle_types(id text PRIMARY KEY,owner_user_id text,brand_id text,name text,is_system bool);
 INSERT INTO mob_vehicle_types VALUES('vt',NULL,NULL,'Moto',true),('foreign-vt','owner-b','brand-b','FOREIGN-TYPE',false);
 CREATE TABLE mob_vehicles(id text PRIMARY KEY,owner_user_id text,brand_id text,label text,make text,model text,year int,status text,ownership text,capacity_kg float,capacity_m3 float,vehicle_type_id text,updated_at timestamp DEFAULT now());
 INSERT INTO mob_vehicles(id,owner_user_id,brand_id,label,make,model,year,status,ownership,capacity_kg,capacity_m3,vehicle_type_id) VALUES ('v1','owner-a','brand-a','Moto QA','Marca','Modelo',2020,'available','own',20,0.5,'vt'),('v2','owner-b','brand-b','FOREIGN','Marca','Modelo',2020,'available','own',20,0.5,'foreign-vt');
 CREATE TABLE mob_vehicle_maintenances(id text PRIMARY KEY,vehicle_id text,owner_user_id text,brand_id text,kind text,status text,scheduled_at timestamp,next_due_at timestamp);
 INSERT INTO mob_vehicle_maintenances VALUES('m1','v1','owner-a','brand-a','preventive','scheduled',now(),now()),('m2','v2','owner-b','brand-b','preventive','scheduled',now(),now());
 `);
 await db.exec(migration);
 await db.exec("INSERT INTO native_org_operations_pilot_brands VALUES ('owner-a','brand-a',true,true)");
 const adapt=()=>({getConnection:async()=>({query:async(sql,args=[])=>{let n=0;const r=await db.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [r.rows??[],{affectedRows:r.affectedRows??0}];},release(){}})});
 return {db,service:new NativeOrgOperations(adapt,()=>true,()=>true),readOnly:new NativeOrgOperations(adapt,()=>false,()=>false)};
}
test('administrative and stock list exact owner/brand only; no seed; protected users cannot be modified',async t=>{
 const {db,service,readOnly}=await fixture(t);const a=await service.access(A,'administrative'),st=await service.access(A,'stock');
 assert.equal(a.items.length,3);assert.equal(a.items.find(r=>r.id==='staff-a').manageable,true);assert.equal(a.items.find(r=>r.id==='master').manageable,false);
 assert.equal(st.items.length,2);assert.equal(st.items.find(r=>r.id==='so').manageable,false);
 assert.equal(JSON.stringify([a,st]).includes('SECRET'),false);assert.equal((await readOnly.access(A,'stock')).mutation_enabled,false);
 await assert.rejects(service.access({userId:'owner-a',brandId:'brand-b'},'stock'),/scope_required/);
 await assert.rejects(service.access({userId:'staff-a',brandId:'brand-a'},'administrative'),/scope_required/);
 await assert.rejects(service.access({userId:'owner-a',brandId:'inactive'},'stock'),/scope_required/);
 assert.equal((await db.query('SELECT count(*)::int n FROM roles')).rows[0].n,3);
 await db.query("UPDATE users SET is_active=false WHERE id='owner-a'");await assert.rejects(service.access(A,'stock'),/scope_required/);
});
test('access mutation requires enrollment, optimistic revision, exact scope, protects owner and is replay-safe',async t=>{
 const {db,service,readOnly}=await fixture(t);
 const a=await service.access(A,'administrative'),row=a.items.find(r=>r.id==='staff-a'),op={operation_id:'a'.repeat(32),revision:row.revision,blocked:true,confirm:true};
 await assert.rejects(readOnly.updateAccess(A,'administrative','staff-a',op),/pilot_disabled/);
 const receipt=await service.updateAccess(A,'administrative','staff-a',op);assert.equal(receipt.item.blocked,true);
 const dupe=await service.updateAccess(A,'administrative','staff-a',op);assert.equal(dupe.item.revision,receipt.item.revision);
 assert.equal((await readOnly.updateAccess(A,'administrative','staff-a',op)).item.revision,receipt.item.revision);
 await assert.rejects(service.updateAccess(A,'administrative','staff-a',{...op,blocked:false}),/operation_conflict/);
 await assert.rejects(service.updateAccess(A,'administrative','staff-a',{...op,operation_id:'b'.repeat(32),blocked:false}),/revision_conflict/);
 await assert.rejects(service.updateAccess(A,'administrative','owner-a',{...op,operation_id:'c'.repeat(32),revision:a.items.find(x=>x.id==='owner-a').revision}),/principal_protected/);
 const st=await service.access(A,'stock'),s=st.items.find(x=>x.id==='sa');
 await assert.rejects(service.updateAccess(A,'stock','sc',{...op,operation_id:'d'.repeat(32),revision:s.revision}),/access_not_found/);
 await service.updateAccess(A,'stock','sa',{...op,operation_id:'d'.repeat(32),revision:s.revision});
 const audit=await db.query('SELECT count(*)::int n FROM administrative_audit_log');assert.equal(audit.rows[0].n,2);
 const checks=await db.query("SELECT is_active FROM stock_app_credentials WHERE id IN ('sb','sc') ORDER BY id");assert(checks.rows.every(r=>r.is_active===true));
 const global=await db.query("SELECT password_hash FROM users WHERE id='staff-a'");assert.equal(global.rows[0].password_hash,'SECRET-A');
 assert.equal((await db.query("SELECT is_blocked FROM user_brand_roles WHERE id='abc'")).rows[0].is_blocked,false);
});
test('all eight Mob sections, safe projection and exact-brand active GPS only; preserve unknown real payouts',async t=>{
 const {service}=await fixture(t);
 const overview=await service.mob(A,'overview');assert.equal(overview.summary.total,5);assert.equal(overview.summary.active,3);assert.equal(overview.summary.unassigned,1);
 const dispatch=await service.mob(A,'dispatch');assert.equal(dispatch.deliveries.length,1);assert.equal(dispatch.couriers[0].active_load,1);
 const settings=await service.mob(A,'settings');assert.equal(settings.settings.enabled,true);assert.equal(settings.settings_mutation_enabled,true);
 const couriers=await service.mob(A,'couriers');assert.equal(couriers.couriers.length,1);
 const fleet=await service.mob(A,'fleet');assert.equal(fleet.vehicles.length,1);assert.equal(fleet.maintenances.length,1);
 const deliveries=await service.mob(A,'deliveries');assert.equal(deliveries.deliveries.length,5);
 const map=await service.mob(A,'map');assert.equal(map.points.length,1);assert.equal(map.points[0].delivery_id,'d2');assert.equal(map.points[0].lat,-3.7);assert.equal(map.routes.length,1);
 const finance=await service.mob(A,'finance');assert.equal(finance.summary.fees_recorded,'28');assert.equal(finance.summary.payouts_recorded,'4');assert.equal(finance.summary.payouts_unknown,1);
 for(const r of [overview,dispatch,settings,couriers,fleet,deliveries,map,finance])assert(!/SECRET|FOREIGN|PIN-/.test(JSON.stringify(r)));
 await assert.rejects(service.mob(A,'finance',1,365),/invalid_days/);
});
test('current settings quote uses configured per-km, free-above, min order and radius; no generation/provider',async t=>{
 const {service}=await fixture(t);
 const q=await service.quote(A,3,50);assert.equal(q.delivery_fee,9);assert.equal(q.eta_minutes,33);
 assert.equal((await service.quote(A,3,120)).delivery_fee,0);
 assert.equal((await service.quote(A,13,50)).available,false);
 assert.equal((await service.quote(A,3,5)).available,false);
 assert.equal((await service.quote(B,3,50)).available,false);
 await assert.rejects(service.quote(A,-3,50),/invalid_quote_inputs/);
});
test('scoped opt-in settings update has durable receipt; never enables or changes dispatch/proof; preserves unknown pricing rules',async t=>{
 const {db,service,readOnly}=await fixture(t);const r=await service.mob(A,'settings');
 const payload={operation_id:'e'.repeat(32),revision:r.settings.revision,confirm:true,draft:{operation_name:'Aurora QA',contact_phone:'00',logistics_manager_name:'Ana',default_origin_address:'Teste',prep_time_minutes:35,max_radius_km:15,max_concurrent_per_courier:4,pricing_model:'fixed',pricing:{fixed_fee:22,free_above:100}}};
 await assert.rejects(readOnly.updateSettings(A,payload),/pilot_disabled/);
 const done=await service.updateSettings(A,payload);assert.equal(done.settings.operation_name,'Aurora QA');assert.equal((await service.quote(A,3,50)).delivery_fee,22);assert.equal((await service.updateSettings(A,payload)).settings.revision,done.settings.revision);assert.equal((await readOnly.updateSettings(A,payload)).settings.revision,done.settings.revision);
 await assert.rejects(service.updateSettings(A,{...payload,operation_id:'f'.repeat(32)}),/revision_conflict/);
 await assert.rejects(service.updateSettings(A,{...payload,draft:{...payload.draft,distribution_mode:'auto'}}),/invalid_settings/);
 const row=(await db.query("SELECT enabled,distribution_mode,proof_mode,require_otp,pricing_config_json FROM mob_settings WHERE id='ma'")).rows[0];
 assert.equal(row.enabled,true);assert.equal(row.distribution_mode,'manual');assert.equal(row.proof_mode,'pin');assert.equal(row.require_otp,true);assert.equal(row.pricing_config_json.min_order,10);
 assert.equal((await db.query("SELECT operation_name FROM mob_settings WHERE id='mb'")).rows[0].operation_name,'Brisa');
});
test('HTTP boundary rejects foreign header, affiliate/Radar, wrong owner and nonexisting paid/create routes',async t=>{
 const {service}=await fixture(t);
 const express=require('express');
 const src=ts.transpileModule(readFileSync(new URL('../src/routes/nativeOrgOperations.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.equal(src.diagnostics.filter(x=>x.category===ts.DiagnosticCategory.Error).length,0);
 const route={};
 const mods={
  express,
  '../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer fixture')return res.status(401).json({error:'unauthorized'});req.user={id:req.headers['x-fixture-owner']||'owner-a',credential_type:req.headers['x-fixture-type'],radar_only:req.headers['x-fixture-radar']==='true'};next();}},
  '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId=req.headers['x-fixture-resolved']||req.headers['x-brand-id'];next();}},
  '../config/identity':{isPlatformPrincipal:u=>u.id==='platform'},
  '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({ownerUserId:req.user.id,isAffiliate:req.user.credential_type==='afiliado'})},
  '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},
  '../services/permissions':{permissionsService:{invalidateUserCache(){}}},
  '../services/nativeOrgOperations':{...exports,NativeOrgOperations:class{constructor(){return service;}}},
 };
 vm.runInNewContext(src.outputText,{exports:route,require:p=>mods[p]??require(p)});
 const app=express();app.use(express.json(),route.default);
 const server=app.listen(0,'127.0.0.1');await new Promise((resolve,reject)=>{server.once('listening',resolve);server.once('error',reject);});
 t.after(()=>new Promise(resolve=>server.close(resolve)));
 const url='http://127.0.0.1:'+server.address().port;
 const h={'Authorization':'Bearer fixture','x-brand-id':'brand-a','Content-Type':'application/json'};
 const response=await fetch(url+'/administrative',{headers:h});assert.equal(response.status,200);assert.equal(response.headers.get('cache-control'),'no-store');assert.equal((await response.json()).brand_id,'brand-a');
 for(const extra of [{'x-fixture-resolved':'brand-b'},{'x-fixture-owner':'staff-a'},{'x-fixture-radar':'true'},{'x-fixture-type':'afiliado'},{'x-fixture-type':'estoque'},{'x-fixture-owner':'platform'}]){
   const r=await fetch(url+'/administrative',{headers:{...h,...extra}});assert.equal(r.status,403,JSON.stringify(extra));
 }
 for(const path of ['/administrative','/stock','/mob/dispatch','/mob/invite','/mob/deliveries']){
   assert.equal((await fetch(url+path,{method:'POST',headers:h,body:'{}'})).status,404,path);
 }
});
