import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const code=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});assert.equal(code.diagnostics.length,0);vm.runInNewContext(code.outputText,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const def={enabled:false,name:'Clube QA',tagline:'Benefícios',description:'Bem-vindo',banner:{title:'Faça parte',subtitle:'Oferta QA',cta_label:'Entrar',highlight:'VIP'},benefits:[{id:'b1',title:'Vantagens',description:'Ofertas'}],discount:{enabled:true,type:'percentage',value:10,max_cap:null,min_subtotal:null},shipping:{free_shipping:false,free_shipping_above:150,discount_type:'percentage',discount_value:50,note:'Frete VIP'},frequency:{billing:'none',membership_fee:null,renewal_reminder_days:7,label:'Sem taxa'},guarantees:[],special_conditions:[],affiliate:{track_referral:true,attribute_lifetime:true,commission_boost_pct:null,note:'Interno'},form_fields:{require_email:true,require_cpf:false,require_address:false}};
const defaultClubConfig=brand_id=>({...structuredClone(def),id:'',brand_id,created_at:'',updated_at:''});
const scope={userId:'owner',brandId:'a'},foreign={userId:'owner',brandId:'b'};
const basic=load('../src/services/nativeClubReviews.ts',{'../config/database':{},'./subscriberClub':{defaultClubConfig}});
test('club input requires complete exact shapes and guards commercial value boundaries',()=>{
 assert.equal(basic.clubConfigInput(def).discount.value,10);
 for(const bad of [{...def,name:''},{...def,brand_id:'b'},{...def,discount:{...def.discount,value:101}},{...def,shipping:{...def.shipping,discount_value:200}},{...def,affiliate:{...def.affiliate,commission_boost_pct:51}},{...def,frequency:{...def.frequency,renewal_reminder_days:91}},{...def,benefits:[]},{...def,benefits:[def.benefits[0],def.benefits[0]]},{...def,form_fields:{...def.form_fields,require_cpf:'false'}}]) assert.throws(()=>basic.clubConfigInput(bad));
});
const modulePath=process.env.RADAR_PGLITE_MODULE||'@electric-sql/pglite';
const {PGlite}=await import(modulePath);const pg=new PGlite();await pg.waitReady;
const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
const db={getPool:()=>({getConnection:async()=>({query:run,release(){}})})};
const mod=load('../src/services/nativeClubReviews.ts',{'../config/database':db,'./subscriberClub':{defaultClubConfig}});const svc=new mod.NativeClubReviews();
await pg.exec(`
CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,status text);
CREATE TABLE native_club_reviews_pilot_brands(user_id text,brand_id text,enabled boolean,PRIMARY KEY(user_id,brand_id));
CREATE TABLE subscriber_club_config(id text PRIMARY KEY,brand_id text UNIQUE,enabled boolean,name text,tagline text,description text,banner_json jsonb,benefits_json jsonb,discount_json jsonb,shipping_json jsonb,frequency_json jsonb,guarantees_json jsonb,special_conditions_json jsonb,affiliate_json jsonb,form_fields_json jsonb,created_at timestamp default now(),updated_at timestamp default now());
CREATE TABLE subscriber_club_members(id text PRIMARY KEY,brand_id text,name text,phone text,phone_digits text,email text,cpf text,address text,affiliate_id text,status text,joined_at timestamp default now(),source text,cancelled_at timestamp,updated_at timestamp default now());
CREATE TABLE affiliates(id text PRIMARY KEY,brand_id text,display_name text);
CREATE TABLE products(id text PRIMARY KEY,user_id text,brand_id text,name text,reviews_count int DEFAULT 0,reviews_avg numeric default 0,updated_at timestamp default now());
CREATE TABLE product_reviews(id text PRIMARY KEY,brand_id text,product_id text,customer_name text,rating int,comment text,verified_purchase boolean,status text,created_at timestamp default now(),moderated_at timestamp);
INSERT INTO brand_units VALUES('a','owner','active'),('b','owner','active'),('x','other','active'),('s','owner','suspended');
INSERT INTO affiliates VALUES('ra','a','Afiliado QA'),('rx','b','PRIVATE FOREIGN');
INSERT INTO subscriber_club_members(id,brand_id,name,phone,phone_digits,email,cpf,address,affiliate_id,status,source) VALUES
 ('m1','a','Alice QA','(85) 99999-1234','85999991234','alice@example.invalid','SECRET CPF','SECRET ENDERECO','ra','active','catalog'),
 ('m2','a','Bob QA','1234567890','1234567890',NULL,NULL,NULL,'rx','paused','catalog'),
 ('m3','b','FOREIGN QA','1234','1234',NULL,NULL,NULL,NULL,'active','catalog');
INSERT INTO products(id,user_id,brand_id,name) VALUES('pa','owner','a','Kit A'),('pb','owner','b','Kit B'),('px','other','a','BAD OWNER');
INSERT INTO product_reviews(id,brand_id,product_id,customer_name,rating,comment,verified_purchase,status) VALUES
 ('r1','a','pa','Alice QA',5,'Excelente',true,'pending'),('r2','a','pa','Bob QA',3,'Bom',false,'approved'),
 ('r3','b','pb','FOREIGN QA',1,'private',true,'pending'),('r4','a','px','BAD OWNER',5,'private',true,'pending'),('r5','b','pa','MISLINKED',1,'private',true,'approved');
`);
test('read scope, default configuration does not create data, masked member data, exact name search and review owner/product join',async()=>{
 delete process.env.NATIVE_CLUB_REVIEWS_ENABLED;
 const club=await svc.club(scope);assert.equal(club.exists,false);assert.equal(club.mutation_enabled,false);assert.equal(club.stats.total,2);assert.equal((await pg.query('SELECT count(*)::int n FROM subscriber_club_config')).rows[0].n,0);
 const members=await svc.members(scope,{search:'Alice'});assert.equal(members.total,1);assert.equal(members.members[0].phone,'•••• 1234');assert.equal(members.members[0].email,'a•••@example.invalid');assert.ok(!JSON.stringify(members).includes('SECRET'));
 const all=await svc.members(scope,{});assert.equal(all.members.find(x=>x.id==='m2').affiliate_name,null);assert.ok(!JSON.stringify(all).includes('FOREIGN'));
 const reviews=await svc.reviews(scope,{});assert.deepEqual(Array.from(reviews.reviews.map(r=>r.id)).sort(),['r1','r2']);assert.equal(reviews.stats.pending,1);
 for(const s of [{userId:'other',brandId:'a'},{userId:'owner',brandId:'s'}])await assert.rejects(svc.club(s),e=>e.code==='brand_scope_required');
 await assert.rejects(svc.saveClub(scope,{revision:club.revision,config:def,confirm:true}),e=>e.code==='pilot_disabled');
});
test('write pilot + conflict checks, canonical club config, no automatic outreach, member status isolation',async()=>{
 process.env.NATIVE_CLUB_REVIEWS_ENABLED='true';const c=await svc.club(scope);await assert.rejects(svc.saveClub(scope,{revision:c.revision,config:def,confirm:true}),e=>e.code==='pilot_disabled');
 await pg.exec("INSERT INTO native_club_reviews_pilot_brands VALUES ('owner','a',true)");
 const saved=await svc.saveClub(scope,{revision:c.revision,config:{...def,name:'Clube Novo',enabled:true},confirm:true});assert.equal(saved.config.name,'Clube Novo');assert.ok(saved.config.enabled);
 await assert.rejects(svc.saveClub(scope,{revision:c.revision,config:def,confirm:true}),e=>e.code==='revision_conflict');assert.equal((await svc.club(foreign)).exists,false);
 const member=(await svc.members(scope,{})).members.find(x=>x.id==='m1');const changed=await svc.memberStatus(scope,{id:member.id,revision:member.revision,status:'cancelled',confirm:true});assert.equal(changed.member.status,'cancelled');assert.equal(changed.stats.active,0);
 await assert.rejects(svc.memberStatus(scope,{id:'m3',revision:member.revision,status:'cancelled',confirm:true}),e=>e.code==='not_found');
 await assert.rejects(svc.memberStatus(scope,{id:member.id,revision:member.revision,status:'active',confirm:true}),e=>e.code==='revision_conflict');
 assert.equal((await pg.query("SELECT status FROM subscriber_club_members WHERE id='m3'")).rows[0].status,'active');
});
test('scoped moderation, exact product aggregate atomic, foreign and stale denied',async()=>{
 const item=(await svc.reviews(scope,{status:'pending'})).reviews[0];assert.equal(item.id,'r1');
 await assert.rejects(svc.moderate(scope,{id:'r3',revision:item.revision,status:'approved',confirm:true}),e=>e.code==='not_found');
 await assert.rejects(svc.moderate(scope,{id:'r4',revision:item.revision,status:'approved',confirm:true}),e=>e.code==='not_found');
 await assert.rejects(svc.moderate(scope,{id:'r1',revision:item.revision,status:'approved',confirm:false}),e=>e.code==='confirmation_required');
 const approved=await svc.moderate(scope,{id:item.id,revision:item.revision,status:'approved',confirm:true});assert.equal(approved.review.status,'approved');
 const p=(await pg.query("SELECT reviews_count,reviews_avg FROM products WHERE id='pa'")).rows[0];assert.equal(p.reviews_count,2);assert.equal(Number(p.reviews_avg),4);
 await assert.rejects(svc.moderate(scope,{id:item.id,revision:item.revision,status:'rejected',confirm:true}),e=>e.code==='revision_conflict');
 const rejected=await svc.moderate(scope,{id:item.id,revision:approved.review.revision,status:'rejected',confirm:true});assert.equal(rejected.review.status,'rejected');assert.equal((await pg.query("SELECT reviews_count FROM products WHERE id='pa'")).rows[0].reviews_count,1);
 assert.equal((await pg.query("SELECT status FROM product_reviews WHERE id='r3'")).rows[0].status,'pending');
});
test('unknown stored configuration fields are hidden and prevent silent overwrite',async()=>{
 const before=await svc.club(scope);
 await pg.exec(`UPDATE subscriber_club_config SET affiliate_json=affiliate_json||'{"internal_secret":"DO NOT RETURN"}'::jsonb WHERE brand_id='a'`);
 const after=await svc.club(scope);assert.equal(after.editable,false);assert.ok(!JSON.stringify(after).includes('DO NOT RETURN'));
 await assert.rejects(svc.saveClub(scope,{revision:after.revision,config:def,confirm:true}),e=>e.code==='legacy_config_read_only');
 assert.equal((await pg.query("SELECT affiliate_json->>'internal_secret' AS value FROM subscriber_club_config WHERE brand_id='a'")).rows[0].value,'DO NOT RETURN');
 await pg.exec("UPDATE subscriber_club_config SET affiliate_json=affiliate_json-'internal_secret' WHERE brand_id='a'");
});
test('HTTP exact owner header, module entitlements, permission and no-store',async()=>{
 const express=require('express');const router=load('../src/routes/nativeClubReviews.ts',{'../services/nativeClubReviews':mod,'../middleware/auth':{authMiddleware:(r,s,n)=>n()},'../middleware/brandContext':{requireBrandContext:(r,s,n)=>{r.brandId=r.headers['x-brand-id']??'a';n()}},'../middleware/permissions':{requirePermission:p=>(r,s,n)=>r.headers['x-deny']===p?s.status(403).json({error:'denied'}):n()},'../services/instanceOwnership':{resolveInstanceAuthScope:r=>({ownerUserId:'owner',isAffiliate:r.headers['x-affiliate']==='1'})},'../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})}}).default;
 const app=express();app.use(express.json());app.use('/api/club-reviews-native',router);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));try{const base='http://127.0.0.1:'+server.address().port+'/api/club-reviews-native';
 const x=await fetch(base+'/club');assert.equal(x.status,403);
 const y=await fetch(base+'/club',{headers:{'x-brand-id':'a'}});assert.equal(y.status,200);assert.equal(y.headers.get('cache-control'),'no-store');assert.equal((await y.json()).brand_id,'a');
 const a=await fetch(base+'/club',{headers:{'x-brand-id':'a','x-affiliate':'1'}});assert.equal(a.status,403);
 const b=await fetch(base+'/club',{method:'PUT',headers:{'x-brand-id':'a','x-deny':'storefront:write','content-type':'application/json'},body:'{}'});assert.equal(b.status,403);
 }finally{await new Promise(r=>server.close(r));}
});
test.after(async()=>{delete process.env.NATIVE_CLUB_REVIEWS_ENABLED;await pg.close()});
