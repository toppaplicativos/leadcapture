import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={};const r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;vm.runInNewContext(r,{exports,Date,Buffer,process,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const scope={userId:'owner',brandId:'a'},op=i=>'00000000-0000-4000-8000-'+String(i).padStart(12,'0');
const input={code:'QA10',description:'Promoção QA',discount_type:'percentage',discount_value:10,min_subtotal:50,max_discount_cap:20,starts_at:null,expires_at:null,usage_limit_total:12,active:true,applies_to:'all',applies_to_ids:[]};
const basic=load('../src/services/nativeCouponSettings.ts',{'../config/database':{}});
test('strict coupon fields, precise money, dates, code, targeting, and no user supplied counters',()=>{
 assert.equal(basic.couponInput({...input,code:' qa10 '}).code,'QA10');
 for(const v of [{...input,discount_value:101},{...input,discount_value:0.001},{...input,discount_type:'fixed'},{...input,usage_limit_total:0},{...input,expires_at:'2027-02-30T00:00:00Z'},{...input,starts_at:'2027-01-02T00:00:00Z',expires_at:'2027-01-01T00:00:00Z'},{...input,applies_to:'category'},{...input,applies_to:'product'},{...input,used_count:0},{...input,usage_limit_per_customer:1},{...input,code:'x y'}])assert.throws(()=>basic.couponInput(v));
});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);const pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})})};
 const mod=load('../src/services/nativeCouponSettings.ts',{'../config/database':db});const svc=new mod.NativeCouponSettings();
 await pg.exec(`
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,name text,status text);
 CREATE TABLE native_store_settings_pilot_brands(user_id text,brand_id text,enabled boolean,PRIMARY KEY(user_id,brand_id));
 CREATE TABLE products(id text PRIMARY KEY,user_id text,brand_id text,name text,active boolean);
 CREATE TABLE coupons(id text PRIMARY KEY,brand_id text,account_id text,code text,description text,discount_type text,discount_value numeric(12,2),min_subtotal numeric,max_discount_cap numeric,applies_to text DEFAULT 'all',applies_to_ids jsonb DEFAULT '[]',starts_at timestamp,expires_at timestamp,usage_limit_total int,usage_limit_per_customer int,used_count int DEFAULT 0,active boolean DEFAULT TRUE,metadata_json jsonb DEFAULT '{}',created_at timestamp DEFAULT NOW(),updated_at timestamp DEFAULT NOW(),UNIQUE(brand_id,code));
 CREATE TABLE coupon_redemptions(id bigserial PRIMARY KEY,coupon_id text,order_id text UNIQUE,customer_id text,subtotal numeric,discount_applied numeric);
 CREATE TABLE affiliates(id text PRIMARY KEY,brand_id text,coupon_code text,status text);
 CREATE TABLE affiliate_program_enrollments(id text PRIMARY KEY,brand_id text,coupon_code text);
 INSERT INTO brand_units VALUES ('a','owner','Marca A','active'),('b','owner','Marca B','active'),('c','other','Foreign','active'),('d','owner','Inactive','suspended');
 INSERT INTO products VALUES ('p1','owner','a','Kit QA',true),('p2','owner','a','Inativo',false),('p3','owner','b','PRIVATE',true),('p4','other','a','FOREIGN OWNER',true);
 INSERT INTO coupons(id,brand_id,code,discount_type,discount_value,metadata_json) VALUES ('a1','a','AFIL','percentage',10,'{"source":"affiliate_program","private":"SECRET"}'),('b1','b','QA10','fixed',15,'{}'),('a2','a','ENROLL','fixed',8,'{}'),('a3','a','CLUB','fixed',10,'{"source":"club"}'),('a4','a','DRIFT','fixed',7,'{}'),('a5','a','TARGET','percentage',20,'{}'),('a6','a','AFFOLD','percentage',20,'{}');
 UPDATE coupons SET used_count=2 WHERE id='a4';UPDATE coupons SET applies_to='category',applies_to_ids='["cat"]' WHERE id='a5';
 INSERT INTO affiliate_program_enrollments VALUES ('e','a','ENROLL');INSERT INTO affiliates VALUES ('aff','a','AFFOLD','inactive'),('aff2','a','RESERVED','active');
 `);
 const create=(i,p=input,s=scope)=>svc.create(s,{operation_id:op(i),coupon:p});
 const find=async(id)=>(await svc.list(scope)).coupons.find(c=>c.id===id);
 let row;
 test('owner and brand isolation, read only before flag, no metadata exposed, specialized rows locked',async()=>{
   delete process.env.NATIVE_STORE_SETTINGS_ENABLED;
   const d=await svc.list(scope);assert.equal(d.mutation_enabled,false);assert.deepEqual(Array.from(d.products.map(p=>p.id)),['p1']);assert.ok(!JSON.stringify(d).includes('SECRET'));assert.ok(!JSON.stringify(d).includes('PRIVATE'));
   assert.equal((await find('a1')).restriction,'managed');assert.equal((await find('a2')).restriction,'managed');assert.equal((await find('a3')).restriction,'managed');assert.equal((await find('a4')).restriction,'audit_required');assert.equal((await find('a5')).restriction,'specialized');assert.equal((await find('a6')).restriction,'managed');
   await assert.rejects(svc.list({userId:'other',brandId:'a'}),e=>e.code==='brand_scope_required');await assert.rejects(svc.list({userId:'owner',brandId:'d'}),e=>e.code==='brand_scope_required');
   await assert.rejects(create(1),e=>e.code==='pilot_disabled');process.env.NATIVE_STORE_SETTINGS_ENABLED='true';await assert.rejects(create(1),e=>e.code==='pilot_disabled');
   await pg.exec("INSERT INTO native_store_settings_pilot_brands VALUES ('owner','a',true)");
 });
 test('canonical create, replay, duplicate/affiliate collision, scope and product target validation',async()=>{
   row=(await create(1)).coupon;assert.equal(row.code,'QA10');assert.equal(row.checkout,'native_simple');assert.equal((await create(1)).coupon.id,row.id);
   await assert.rejects(create(1,{...input,discount_value:11}),e=>e.code==='operation_conflict');await assert.rejects(create(2,{...input,code:'qa10'}),e=>e.code==='duplicate_code');
   await assert.rejects(create(2,{...input,code:'RESERVED'}),e=>e.code==='managed_coupon');await assert.rejects(create(2,{...input,code:'LEGACY',applies_to:'product',applies_to_ids:['p3']}),e=>e.code==='invalid_product');
   await assert.rejects(create(2,{...input,code:'LEGACY',applies_to:'product',applies_to_ids:['p2']}),e=>e.code==='invalid_product');const advanced=(await create(2,{...input,code:'LEGACY',applies_to:'product',applies_to_ids:['p1']})).coupon;assert.equal(advanced.checkout,'legacy');
   assert.equal((await pg.query("SELECT COUNT(*)::int n FROM coupons WHERE brand_id='b'")).rows[0].n,1);
 });
 test('revision conflict, used code immutable and limits; exact redemption untouched on edit and disable',async()=>{
   await pg.exec(`INSERT INTO coupon_redemptions(coupon_id,order_id,customer_id,subtotal,discount_applied) VALUES ('${row.id}','ord','private customer',100,10);UPDATE coupons SET used_count=1 WHERE id='${row.id}'`);
   await assert.rejects(svc.update(scope,row.id,{revision:row.revision,coupon:input}),e=>e.code==='revision_conflict');const fresh=await find(row.id);
   await assert.rejects(svc.update(scope,row.id,{revision:fresh.revision,coupon:{...input,code:'NEW'}}),e=>e.code==='used_code_immutable');
   const changed=(await svc.update(scope,row.id,{revision:fresh.revision,coupon:{...input,discount_value:15}})).coupon;assert.equal(changed.used_count,1);assert.equal(changed.redemptions,1);
   await assert.rejects(svc.disable(scope,'b1',{revision:'a'.repeat(64),confirm:true}),e=>e.code==='coupon_not_found');
   await assert.rejects(svc.disable(scope,'a1',{revision:(await find('a1')).revision,confirm:true}),e=>e.code==='managed_coupon');
   const disabled=(await svc.disable(scope,row.id,{revision:changed.revision,confirm:true})).coupon;assert.equal(disabled.active,false);
   const audit=(await pg.query("SELECT discount_applied,customer_id FROM coupon_redemptions")).rows[0];assert.equal(Number(audit.discount_applied),10);assert.ok(!JSON.stringify(await svc.list(scope)).includes(audit.customer_id));
   assert.equal((await find(row.id)).used_count,1);
 });
 test('HTTP route exact brand, permissions, affiliate denial, no-store and pilot required',async()=>{
  const express=require('express');
  const auth=(req,res,next)=>{req.user={userId:'owner'};req.userId='owner';next();};
  const router=load('../src/routes/nativeCouponSettings.ts',{
    '../services/nativeCouponSettings':mod,'../middleware/auth':{authMiddleware:auth},'../middleware/brandContext':{requireBrandContext:(r,_s,n)=>{r.brandId=r.headers['x-brand-id']||'a';n();}},
    '../middleware/permissions':{requirePermission:p=>(r,s,n)=>r.headers['x-deny']===p?s.status(403).json({error:'denied'}):n()},
    '../services/instanceOwnership':{resolveInstanceAuthScope:r=>({ownerUserId:'owner',isAffiliate:r.headers['x-affiliate']==='1'})},
    '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{catalog:true}})},
  }).default;
  const app=express();app.use(express.json());app.use('/api/coupon-settings-native',router);const server=app.listen(0,'127.0.0.1');await new Promise(resolve=>server.once('listening',resolve));try{const url='http://127.0.0.1:'+server.address().port+'/api/coupon-settings-native';
   let r=await fetch(url);assert.equal(r.status,403);r=await fetch(url,{headers:{'x-brand-id':'a'}});assert.equal(r.status,200);assert.equal(r.headers.get('cache-control'),'no-store');
   r=await fetch(url,{headers:{'x-brand-id':'a','x-affiliate':'1'}});assert.equal(r.status,403);
   r=await fetch(url,{method:'POST',headers:{'x-brand-id':'a','x-deny':'storefront:write','content-type':'application/json'},body:JSON.stringify({operation_id:op(3),coupon:input})});assert.equal(r.status,403);
  }finally{await new Promise(resolve=>server.close(resolve));}
 });
 test.after(async()=>{delete process.env.NATIVE_STORE_SETTINGS_ENABLED;await pg.close();});
}
