import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import {PGlite} from '@electric-sql/pglite';
import express from 'express';
const require=createRequire(import.meta.url),ts=require('typescript');
const output=ts.transpileModule(readFileSync(new URL('../src/routes/nativeAffiliateAttendance.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
assert.equal(output.diagnostics.filter(x=>x.category===ts.DiagnosticCategory.Error).length,0);
const exports={};
vm.runInNewContext(output.outputText,{exports,Date,JSON,require:p=>p==='../config/database'?{query(){throw Error('No live connection');}}:require(p)});
const {createAffiliatePortalAttendanceRouter}=exports;
const A={ownerUserId:'owner-a',brandId:'brand-a',affiliateUserId:'actor-a',credentialId:'cred-a'};
async function fixture(t){
 const db=new PGlite();await db.waitReady;t.after(()=>db.close());
 await db.exec(`
 CREATE TABLE affiliates(id text,owner_user_id text,brand_id text,affiliate_user_id text,credential_id text,status text,assistant_enabled boolean,phone text);
 CREATE TABLE affiliate_app_credentials(id text,owner_user_id text,brand_id text,affiliate_user_id text,is_active boolean,credential_type text,email text);
 INSERT INTO affiliates VALUES ('a','owner-a','brand-a','actor-a','cred-a','active',true,'PRIVATE_PHONE'),('b','owner-b','brand-b','actor-a','cred-b','active',true,'FOREIGN_PHONE'),('c','owner-a','brand-a','actor-c','cred-c','active',true,'OTHER_PHONE');
 INSERT INTO affiliate_app_credentials VALUES ('cred-a','owner-a','brand-a','actor-a',true,'afiliado','PRIVATE_EMAIL'),('cred-b','owner-b','brand-b','actor-a',true,'afiliado','FOREIGN_EMAIL'),('cred-c','owner-a','brand-a','actor-c',true,'afiliado','OTHER_EMAIL');
 CREATE TABLE affiliate_attendance_tasks(id text,owner_user_id text,brand_id text,affiliate_id text,ref_type text,task_type text,contact_channel text,due_at timestamp,status text,completed_at timestamp,instruction text,ref_id text);
 INSERT INTO affiliate_attendance_tasks VALUES ('task-a','owner-a','brand-a','a','assignment','followup_2','whatsapp',now()-interval '1 day','pending',null,'PRIVATE_TEXT','private-ref'),('task-next','owner-a','brand-a','a','affiliate_lead','first_contact','email',now()+interval '1 day','pending',null,'PRIVATE_TEXT','private-ref'),('task-done','owner-a','brand-a','a','assignment','post_sale','phone',now()-interval '3 days','done',now(),'PRIVATE_TEXT','private-ref'),('bad','owner-b','brand-a','a','assignment','first_contact','whatsapp',now(),'pending',null,'FOREIGN_INSTRUCTION','foreign-ref'),('bad-2','owner-a','brand-b','a','assignment','first_contact','whatsapp',now(),'pending',null,'FOREIGN_INSTRUCTION','foreign-ref');
 CREATE TABLE products(id text,user_id text,brand_id text,active boolean,name text,category text,price numeric,promo_price numeric,unit text);
 INSERT INTO products VALUES ('product-a','owner-a','brand-a',true,'Produto QA','Categoria QA',99,89,'un'),('product-disabled','owner-a','brand-a',false,'HIDDEN',null,1,null,'un'),('product-b','owner-b','brand-a',true,'FOREIGN_PRODUCT',null,1,null,'un'),('product-c','owner-a','brand-b',true,'FOREIGN_PRODUCT',null,1,null,'un');
 CREATE TABLE affiliate_distribution_status(owner_user_id text,brand_id text,affiliate_id text,affiliate_user_id text,distribution_status text,whatsapp_status text,membership_status text,terms_accepted boolean,training_complete boolean,updated_at timestamp);
 INSERT INTO affiliate_distribution_status VALUES ('owner-a','brand-a','a','actor-a','available','connected','active',true,false,now()),('owner-a','brand-a','c','actor-c','paused','none','pending',false,false,now());
 CREATE TABLE prospect_assignments(id text,owner_user_id text,brand_id text,affiliate_id text,affiliate_user_id text,assignment_status text,current_stage text,conversion_status text,assigned_at timestamp,initial_message_status text,initial_message_at timestamp,prospect_phone text,initial_message_error text);
 INSERT INTO prospect_assignments VALUES ('assign-a','owner-a','brand-a','a','actor-a','active','engaged','open',now(),'sent',now(),'PRIVATE_PHONE','PRIVATE_ERROR'),('assign-p','owner-a','brand-a','a','actor-a','assigned','assigned_to_affiliate','open',now(),'pending',null,'PRIVATE_PHONE',null),('assign-b','owner-b','brand-a','a','actor-a','active','engaged','open',now(),'sent',now(),'FOREIGN_PHONE',null),('assign-c','owner-a','brand-a','a','actor-c','active','engaged','open',now(),'sent',now(),'FOREIGN_PHONE',null);
 CREATE TABLE whatsapp_instances(id text,created_by text,brand_id text,owner_actor_id text,owner_type text,status text,token text);
 INSERT INTO whatsapp_instances VALUES ('i1','owner-a','brand-a','actor-a','affiliate','connected','PRIVATE_TOKEN'),('i2','owner-a','brand-a','actor-a','affiliate','closed','PRIVATE_TOKEN'),('i3','owner-a',null,'actor-a','affiliate','connected','FOREIGN_TOKEN'),('i4','owner-b','brand-a','actor-a','affiliate','connected','FOREIGN_TOKEN'),('i5','owner-a','brand-a','actor-c','affiliate','connected','FOREIGN_TOKEN');
 CREATE TABLE whatsapp_conversations(id text,instance_id text,ai_mode text,unread_count int,status text,remote_jid text);
 INSERT INTO whatsapp_conversations VALUES ('c1','i1','autonomous',1,'open','PRIVATE_JID'),('c2','i2','manual',0,'closed','PRIVATE_JID'),('c3','i3','autonomous',1,'open','FOREIGN_JID'),('c4','i4','autonomous',1,'open','FOREIGN_JID'),('c5','i5','autonomous',1,'open','FOREIGN_JID');
 CREATE TABLE campaign_history(instance_id text,status text);
 INSERT INTO campaign_history VALUES ('i1','running'),('i3','running'),('i5','active');
 CREATE TABLE ai_global_settings(brand_id text,auto_reply_enabled boolean);
 INSERT INTO ai_global_settings VALUES ('brand-a',false),('brand-b',true);
 `);
 let scope=A;
 const statements=[];
 const q=async(sql,args=[])=>{statements.push(sql);let i=0;return (await db.query(sql.replace(/\?/g,()=>'$'+(++i)),args)).rows};
 const app=express();
 app.use('/attendance-native',createAffiliatePortalAttendanceRouter(async(_req,res)=>{if(!scope){res.status(401).json({error:'no_token'});return null;}return scope;},q));
 const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));t.after(()=>new Promise(r=>server.close(r)));
 const url='http://127.0.0.1:'+server.address().port+'/attendance-native/snapshot';
 return {db,statements,get:async()=>{const r=await fetch(url);return {status:r.status,cache:r.headers.get('cache-control'),body:await r.json()}},setScope:s=>scope=s};
}
test('exact owner brand actor credential, no PII or side effects',async t=>{
 const {get,statements}=await fixture(t);const r=await get();assert.equal(r.status,200);assert.equal(r.cache,'no-store');const b=r.body;
 assert.deepEqual(b.tasks.map(x=>x.id).sort(),['task-a','task-done','task-next']);
 assert.deepEqual(b.products.map(x=>x.id),['product-a']);
 assert.equal(b.activity.total,2);assert.equal(b.activity.pending,1);assert.equal(b.connections.total,2);assert.equal(b.connections.registered_connected,1);assert.equal(b.connections.runtime_verified,false);
 assert.equal(b.conversations.total,1);assert.equal(b.campaigns.active,1);assert.equal(b.assistant.effective_configured,false);assert.equal(b.distribution.training_complete,false);assert.equal(b.execution_enabled,false);
 assert(!/PRIVATE_|FOREIGN_|HIDDEN|private-ref/.test(JSON.stringify(b)));
 assert(statements.every(sql=>/^SELECT\s/i.test(sql.trim())));
});
test('revoked, cross-owner or cross-brand credentials fail closed',async t=>{
 const {get,setScope,db}=await fixture(t);
 for(const s of [null,{...A,ownerUserId:'owner-b'},{...A,brandId:'brand-b'},{...A,affiliateUserId:'actor-c'},{...A,credentialId:'cred-c'},{...A,credentialId:''}]){
   setScope(s);assert([401,403].includes((await get()).status));
 }
 setScope(A);await db.exec("UPDATE affiliate_app_credentials SET is_active=false WHERE id='cred-a'");assert.equal((await get()).status,403);
});
test('missing section yields null instead of fabricated zero; other sections continue',async t=>{
 const {get,db}=await fixture(t);await db.exec('DROP TABLE campaign_history; DROP TABLE affiliate_distribution_status');
 const r=await get();assert.equal(r.status,200);
 assert.equal(r.body.sections.campaigns,false);assert.equal(r.body.campaigns,null);
 assert.equal(r.body.sections.distribution,false);assert.equal(r.body.distribution,null);
 assert.equal(r.body.connections.total,2);
});
