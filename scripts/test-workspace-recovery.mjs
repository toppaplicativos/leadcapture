import {test} from 'node:test';
import assert from 'node:assert/strict';
import { PGlite } from '@electric-sql/pglite';
import bcrypt from 'bcryptjs';
import {createRecoveryGateway} from '../serverless/recovery-gateway.mjs';
import {readFile} from 'node:fs/promises';
import {createWorkspaceRecovery} from '../supabase/functions/leadcapture-recovery/core.mjs';

test('recovery uses explicit per-function JWT configuration and denies private calls without an application token',async()=>{
 const config=await readFile(new URL('../supabase/config.toml',import.meta.url),'utf8');
 assert.match(config,/\[functions\.leadcapture-recovery\]\s*verify_jwt\s*=\s*false(?:\s|$)/);
 const calls=[];
 const db={read:async()=>{calls.push('read');throw Error('unexpected database read');},tx:async()=>{calls.push('tx');throw Error('unexpected transaction');}};
 const h=createWorkspaceRecovery({db,bcrypt,enabled:true});
 for(const path of ['/api/auth/me','/api/brands','/api/entitlements','/api/customers/search','/api/customers/filter-options','/api/leads/stats','/api/customers/00000000-0000-0000-0000-000000000001']){
  for(const authorization of [undefined,'Bearer invalid.jwt.token']){
   const headers={'apikey':'sb_publishable_SYNTHETIC_TEST_ONLY','x-brand-id':'brand-a',...(authorization?{authorization}:{})};
   const r=await h(new Request('https://qa.invalid/functions/v1/leadcapture-recovery'+path,{headers,...(path.endsWith('/search')?{method:'POST',body:'{}'}:{})}));
   assert.equal(r.status,401);
   assert.equal((await r.json()).error,'invalid_session');
  }
 }
 assert.deepEqual(calls,[]);
 const disabled=createWorkspaceRecovery({db,bcrypt});
 assert.equal((await disabled(new Request('https://qa.invalid/functions/v1/leadcapture-recovery/api/public/plans'))).status,503);
 assert.deepEqual(calls,[]);
});

test('real isolated PostgreSQL: login, owner and brand, CRM and privilege boundary',async()=>{
 const pg=new PGlite();
 try{
 await pg.exec(`
 CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE TABLE users(id text PRIMARY KEY,email text,password_hash text,name text,role text,account_kind text,is_active bool,is_super_admin bool);
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,name text,logo_url text,secondary_color text,status text);
 CREATE TABLE user_brand_context(user_id text PRIMARY KEY,active_brand_id text);
 CREATE TABLE plans(id text PRIMARY KEY,slug text,name text,tagline text,price_cents int,interval text,billing_type text,features jsonb,limits jsonb,is_featured bool,is_active bool,sort_order int);
 CREATE TABLE subscriptions(id text, user_id text,account_id text,brand_id text,plan_id text,status text,current_period_end timestamptz,updated_at timestamptz);
 CREATE TABLE master_settings(key text PRIMARY KEY,value jsonb);
 CREATE TABLE customers(id text PRIMARY KEY,owner_user_id text,brand_id text,name text,trade_name text,phone text,email text,website text,address text,city text,state text,category text,subcategory text,google_rating numeric,google_reviews_count int,tags text,notes text,source text,status text,has_whatsapp bool,whatsapp_validated_at timestamp,created_at timestamp,updated_at timestamp,google_place_id text);
 `);
 const hash=await bcrypt.hash('QA passphrase only',12);
 for(const [id,mail] of [['owner-a','a@example.invalid'],['owner-b','b@example.invalid']])
 await pg.query("INSERT INTO users VALUES($1,$2,$3,$1,'org','org',true,false)",[id,mail,hash]);
 await pg.exec(`
 INSERT INTO brand_units VALUES ('a1','owner-a','A 1',null,null,'active'),('a2','owner-a','A 2',null,null,'active'),('b1','owner-b','B 1',null,null,'active');
 INSERT INTO user_brand_context VALUES ('owner-a','a1'),('owner-b','b1');
 INSERT INTO plans VALUES ('starter','starter','Starter','',0,'monthly','recurring','[]','{"features":{"radar":true,"crm":true}}',false,true,1);
 INSERT INTO subscriptions VALUES ('s1','owner-a',null,'a1','starter','active','2030-01-01',now());
 INSERT INTO master_settings VALUES ('platform_tools','{"maintenance_mode":false,"modules":{"prospect_radar":true}}');
 INSERT INTO customers(id,owner_user_id,brand_id,name,city,category,tags,status,google_rating,has_whatsapp,whatsapp_validated_at,google_place_id,created_at) VALUES
 ('00000000-0000-0000-0000-000000000001','owner-a','a1','Padaria A','Fortaleza','food','["pão"]','new',4.5,true,now(),'duplicate',now()),
 ('00000000-0000-0000-0000-000000000002','owner-a','a1','Padaria B','Fortaleza','food','["pão"]','converted',4.5,false,now(),'duplicate',now()),
 ('00000000-0000-0000-0000-000000000003','owner-a','a2','Other brand','Fortaleza','food','[]','convertido',5,true,now(),'duplicate',now()),
 ('00000000-0000-0000-0000-000000000004','owner-b','b1','Other owner','Fortaleza','food','[]','new',5,true,now(),'duplicate',now());
 `);
 await pg.exec(await readFile(new URL('../docs/migrations/workspace-recovery-preflight.sql',import.meta.url),'utf8'));
 await pg.exec("INSERT INTO workspace_recovery_private.enrollment VALUES ('owner-a','a1',true)");
 const run=(fn,read)=>pg.transaction(async tx=>{if(read)await tx.exec('SET TRANSACTION READ ONLY');await tx.exec('SET LOCAL ROLE leadcapture_recovery_runtime');return fn(tx);});
 const db={read:fn=>run(fn,true),tx:fn=>run(fn,false)};
 let clock=new Date('2026-12-30T13:00:00Z');
 let h=createWorkspaceRecovery({db,bcrypt,enabled:true,now:()=>clock});
 const call=(p,{token,brand,body,method}={})=>h(new Request('https://qa.invalid/functions/v1/leadcapture-recovery'+p,{method:method??(body?'POST':'GET'),headers:{...(token?{authorization:'Bearer '+token}:{}),...(brand?{'x-brand-id':brand}:{}),'content-type':'application/json'},body:body?JSON.stringify(body):undefined}));
 const gateway=createRecoveryGateway({enabled:true,edgeOrigin:'https://abcdefghijklmnopqrst.supabase.co',publishableKey:'sb_publishable_SYNTHETIC_TEST_ONLY',fetchImpl:(dest,init)=>h(new Request(dest,init))});
 const via=(p,options={})=>gateway(new Request('https://qa.invalid'+p,options));
 const list=(scope,filters={})=>call('/api/customers/search',{...scope,body:{page:'1',limit:'50',...filters}});
 const gwSearch=(token,brand,filters={})=>via('/api/customers/search',{method:'POST',headers:{authorization:'Bearer '+token,'x-brand-id':brand,'content-type':'application/json'},body:JSON.stringify({page:'1',limit:'50',...filters})});

 const gwLogin=await via('/api/auth/login',{method:'POST',headers:{'content-type':'application/json'},body:JSON.stringify({email:'a@example.invalid',password:'QA passphrase only'})});
 assert.equal(gwLogin.status,200);const gwToken=(await gwLogin.json()).token;
 const gwList=await gwSearch(gwToken,'a1');assert.equal(gwList.status,200);assert.equal((await gwList.json()).total,2);
 const invalid=await list({token:'0'.repeat(64),brand:'a1'});assert.equal(invalid.status,401);assert.equal((await invalid.json()).error,'invalid_session');
 for(const method of ['PUT','DELETE']){
  const request=await via('/api/customers/00000000-0000-0000-0000-000000000001',{method,headers:{authorization:'Bearer '+gwToken,'x-brand-id':'a1'},...(method==='PUT'?{body:JSON.stringify({notes:'not allowed'})}:{})});
  assert.equal(request.status,405);
 }
 const plans=await call('/api/public/plans');assert.equal(plans.status,200);assert.equal((await plans.json()).plans.length,1);
 assert.equal((await call('/api/auth/login',{body:{email:'b@example.invalid',password:'QA passphrase only'}})).status,401);
 assert.equal((await call('/api/auth/login',{body:{email:'a@example.invalid',password:'wrong'}})).status,401);
 const auth=await call('/api/auth/login',{body:{email:'a@example.invalid',password:'QA passphrase only'}});assert.equal(auth.status,200);const logged=await auth.json();assert.equal(logged.user.id,'owner-a');assert.equal('password_hash' in logged.user,false);assert.equal(logged.user.recovery_session,true);const token=logged.token;
 assert.equal((await (await call('/api/auth/me',{token})).json()).user.recovery_session,true);
 const logout=token=>via('/api/auth/logout',{method:'POST',headers:{authorization:'Bearer '+token}});
 for(let i=0;i<2;i++){
  const revoked=await logout(gwToken);assert.equal(revoked.status,200);
  assert.deepEqual(await revoked.json(),{success:true,revoked:true});
 }
 assert.equal((await call('/api/auth/me',{token:gwToken})).status,401);
 assert.equal((await call('/api/auth/me',{token})).status,200);
 assert.equal((await call('/api/auth/logout',{method:'POST'})).status,401);
 assert.equal((await call('/api/auth/logout',{method:'POST',token,brand:'a1'})).status,400);
 assert.equal((await call('/api/auth/logout',{method:'POST',token,body:{target:gwToken}})).status,400);
 assert.equal((await call('/api/auth/me',{token})).status,200);

 const brand=await (await call('/api/brands',{token})).json();assert.equal(brand.active_brand_id,'a1');assert.equal(brand.brands.length,1);
 const ent=await (await call('/api/entitlements',{token,brand:'a1'})).json();assert.equal(ent.entitlements.modules.prospect_radar,true);assert.equal(ent.entitlements.modules.whatsapp,false);assert.equal(ent.entitlements.features.crm,true);assert.equal(ent.entitlements.features.crm_write,false);
 const page=await (await gwSearch(token,'a1',{search:'Padaria',tags:'pão'})).json();assert.equal(page.total,2);assert.equal(page.customers.length,2);assert.ok(page.customers.every(x=>x.brand_id==='a1'));
 const all=await (await list({token,brand:'a1'})).json();assert.equal(all.total,2);
 // A synthetic search term is not echoed in URLs or rejected payloads.
 const marker='private-search-qa-7cd2@example.invalid';
 const noMatch=await gwSearch(token,'a1',{search:marker});
 assert.equal(noMatch.status,200);assert.equal((await noMatch.json()).total,0);
 // Only synthetic fixture rows: identical private marker on another brand
 // must not broaden the matched list or reveal its presence.
 await pg.query("UPDATE customers SET email=$1 WHERE id IN ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003')",[marker]);
 const match=await gwSearch(token,'a1',{search:marker,tags:'pão'});
 assert.equal(match.status,200);const matched=await match.json();
 assert.equal(matched.total,1);assert.equal(matched.customers[0].id,'00000000-0000-0000-0000-000000000001');
 await pg.exec("UPDATE customers SET email=NULL WHERE id IN ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003')");

 const stalePath='/api/customers?page=1&limit=50&search='+encodeURIComponent(marker);
 const stale=await call(stalePath,{token,brand:'a1'});
 assert.equal(stale.status,404);assert.equal((await stale.text()).includes(marker),false);
 const oldQuery=await call('/api/customers/search?tags='+encodeURIComponent(marker),{token,brand:'a1',body:{page:'1',limit:'50'}});
 assert.equal(oldQuery.status,400);assert.equal((await oldQuery.text()).includes(marker),false);
 for(const filters of [{limit:'500'},{page:'0'},{owner:marker},{search:'x'.repeat(501)},{hasWhatsapp:'maybe'}]){
  const bad=await list({token,brand:'a1'},filters);assert.equal(bad.status,400);assert.equal((await bad.text()).includes(marker),false);
 }
 assert.equal((await gwSearch(token,'a2',{search:marker})).status,403);
 assert.equal((await gwSearch(gwToken,'a1',{search:marker})).status,401);

 const facets=await (await call('/api/customers/filter-options',{token,brand:'a1'})).json();assert.equal(facets.total,2);assert.deepEqual(facets.tags,['pão']);
 const stats=await (await call('/api/leads/stats',{token,brand:'a1'})).json();assert.equal(stats.stats.converted,1);assert.equal(stats.stats.total,2);
 assert.equal((await call('/api/customers/00000000-0000-0000-0000-000000000003',{token,brand:'a1'})).status,404);
 assert.equal((await list({token,brand:'a2'})).status,403);
 assert.equal((await list({token,brand:'b1'})).status,403);
 assert.equal((await list({token})).status,403);
 assert.equal((await call('/api/customers/00000000-0000-0000-0000-000000000001',{token,brand:'a1',method:'DELETE'})).status,405);
 assert.equal((await pg.query('SELECT count(*)::int n FROM customers')).rows[0].n,4);
 // Synthetic legacy status aliases: the exact facet count used by Flutter must
 // agree with the filtered list and the detail, not merely the stats endpoint.
 const legacyStatuses=[' NOVO ','negociando','em negociação','convertido','Custom state'];
 const legacyIds=legacyStatuses.map((_,i)=>'00000000-0000-0000-0000-00000000000'+(5+i));
 for(let i=0;i<legacyStatuses.length;i++)await pg.query(
  "INSERT INTO customers(id,owner_user_id,brand_id,name,status,created_at) VALUES ($1,'owner-a','a1',$2,$3,now())",
  [legacyIds[i],'Legacy '+i,legacyStatuses[i]]);
 // Rare known states cannot disappear from the capped facet list.
 for(let i=0;i<35;i++)await pg.query(
  "INSERT INTO customers(id,owner_user_id,brand_id,name,status,created_at) VALUES ($1,'owner-a','a1',$2,$2,now())",
  ['00000000-0000-0000-0000-000000000'+String(100+i),'Unknown '+i]);
 const normalizedFacets=await (await call('/api/customers/filter-options',{token,brand:'a1'})).json();
 const normalizedStats=await (await call('/api/leads/stats',{token,brand:'a1'})).json();
 assert.equal(normalizedFacets.total,42);
 assert.equal(normalizedStats.stats.total,42);
 assert.equal(normalizedFacets.statuses.length,30);
 for(const [state,stat,count] of [['new','new_count',2],['negotiating','negotiating',2],['converted','converted',2]]){
  const facet=normalizedFacets.statuses.find(x=>x.value===state);
  assert.equal(facet.count,count);
  assert.equal(normalizedStats.stats[stat],count);
  const list=await gwSearch(token,'a1',{status:state});
  assert.equal(list.status,200);
  const result=await list.json();
  assert.equal(result.total,facet.count);
  assert.equal(result.customers.length,facet.count);
  for(const customer of result.customers){
   assert.equal(customer.status,state);
   assert.equal(customer.brand_id,'a1');
   assert.equal('recovery_status' in customer,false);
   const detail=await (await call('/api/customers/'+customer.id,{token,brand:'a1'})).json();
   assert.equal(detail.customer.status,state);
  }
 }
 const multiple=await (await list({token,brand:'a1'},{status:'new,converted'})).json();
 assert.equal(multiple.total,4);
 const unknown=await (await list({token,brand:'a1'},{status:'Custom state'})).json();
 assert.equal(unknown.total,1);
 assert.equal(unknown.customers[0].status,'Custom state');
 assert.equal((await (await call('/api/customers/'+legacyIds[4],{token,brand:'a1'})).json()).customer.status,'Custom state');
 for(let i=0;i<legacyStatuses.length;i++)assert.equal((await pg.query('SELECT status FROM customers WHERE id=$1',[legacyIds[i]])).rows[0].status,legacyStatuses[i]);

 assert.equal((await pg.query("SELECT active_brand_id FROM user_brand_context WHERE user_id='owner-a'")).rows[0].active_brand_id,'a1');
 for(const sql of ['SELECT * FROM public.users','DELETE FROM public.customers','UPDATE workspace_recovery_private.enrollment SET enabled=true','CREATE TABLE workspace_recovery_private.invalid(x int)'])
 await assert.rejects(db.tx(q=>q.query(sql)));
 await pg.exec("UPDATE master_settings SET value='{\"maintenance_mode\":true,\"modules\":{}}'");
 assert.equal((await list({token,brand:'a1'})).status,403);
 await pg.exec("UPDATE users SET password_hash='changed' WHERE id='owner-a'");
 assert.equal((await call('/api/auth/me',{token})).status,401);
 for(let i=0;i<2;i++)assert.equal((await call('/api/auth/login',{body:{email:'a@example.invalid',password:'wrong'}})).status,401);
 assert.equal((await call('/api/auth/login',{body:{email:'a@example.invalid',password:'wrong'}})).status,429);
 // Repeated explicit sign-out frees a slot without changing the five-session cap
 // or the per-bucket rate limiter. Keep one session alive through all cycles.
 await pg.query("UPDATE users SET password_hash=$1 WHERE id='owner-a'",[hash]);
 await pg.exec("UPDATE master_settings SET value='{\"maintenance_mode\":false,\"modules\":{\"prospect_radar\":true}}'");
 clock=new Date('2026-12-30T13:16:00Z');
 for(let i=0;i<6;i++){
  if(i===5)clock=new Date('2026-12-30T13:32:00Z');
  const signIn=await call('/api/auth/login',{body:{email:'a@example.invalid',password:'QA passphrase only'}});
  assert.equal(signIn.status,200);
  const nextToken=(await signIn.json()).token;
  assert.equal((await logout(nextToken)).status,200);
  assert.equal((await call('/api/auth/me',{token:nextToken})).status,401);
  assert.equal((await call('/api/auth/me',{token})).status,200);
 }
 assert.equal((await pg.query('SELECT count(*)::int n FROM workspace_recovery_private.sessions')).rows[0].n,1);
 clock=new Date('2026-12-30T13:48:00Z');
 const others=[];
 for(let i=0;i<4;i++){
  const signed=await call('/api/auth/login',{body:{email:'a@example.invalid',password:'QA passphrase only'}});
  assert.equal(signed.status,200);others.push((await signed.json()).token);
 }
 const atCapacity=await call('/api/auth/login',{body:{email:'a@example.invalid',password:'QA passphrase only'}});
 assert.equal(atCapacity.status,429);
 assert.equal((await atCapacity.json()).error,'session_limit_or_changed');
 for(const other of others)assert.equal((await logout(other)).status,200);
 assert.equal((await pg.query('SELECT count(*)::int n FROM workspace_recovery_private.sessions')).rows[0].n,1);

 assert.equal((await pg.query('SELECT count(*)::int n FROM customers')).rows[0].n,44);

 }finally{await pg.close();}
});
