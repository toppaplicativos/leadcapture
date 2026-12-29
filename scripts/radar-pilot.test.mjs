import test from 'node:test';
import assert from 'node:assert/strict';
import {createHmac,randomBytes} from 'node:crypto';
import {readFile} from 'node:fs/promises';
import {createHandler} from '../supabase/functions/radar-pilot/core.mjs';
import {placesProvider} from '../supabase/functions/radar-pilot/provider.mjs';
const PGlite=(await import(process.env.RADAR_PGLITE_MODULE||'@electric-sql/pglite')).PGlite;
const db=new PGlite();
const secret='test-only-generated-fixture-secret-long-enough', ticketSecret='test-only-other-generated-fixture-secret';
const jwt=(u='owner',extra={})=>{
  const h=Buffer.from(JSON.stringify({alg:'HS256',typ:'JWT'})).toString('base64url'),
    p=Buffer.from(JSON.stringify({userId:u,role:'org',account_kind:'org',exp:Math.floor(Date.now()/1000)+600,...extra})).toString('base64url');
  return h+'.'+p+'.'+createHmac('sha256',secret).update(h+'.'+p).digest('base64url');
};
let tail=Promise.resolve();
const transaction=work=>{
  const next=tail.then(async()=>{
    await db.exec('BEGIN; SET LOCAL ROLE leadcapture_radar_edge');
    try{const value=await work(db);await db.exec('COMMIT');return value;}
    catch(e){await db.exec('ROLLBACK');throw e;}
  });tail=next.catch(()=>{});return next;
};
const place=(id,lat= -3.73,phone='85999991111')=>({id,displayName:{text:'QA '+id},formattedAddress:'Rua QA, Fortaleza',internationalPhoneNumber:phone,location:{latitude:lat,longitude:-38.52},rating:4.8,userRatingCount:20,websiteUri:'https://example.test'});
let calls=0, providerFails=false, supplied=[place('p1'),place('p2',-3.73,'85999992222'),place('p3',-3.73,'85999993333'),place('outside',-7,'85999994444'),place('optout',-3.73,'85999995555')];
const provider=async()=>{calls++;if(providerFails)throw new Error('fixture provider lost reply');return supplied;};
const make=(enabled=true)=>createHandler({transaction,provider,captureEnabled:true,jwtSecret:secret,ticketSecret,enabled,origins:['https://qa.example.test']});
let handler=make();
const req=async(route,body,opts={})=>{
  const res=await (opts.handler||handler)(new Request('https://edge.qa.test/functions/v1/radar-pilot/'+route,{
    method:body===undefined?'GET':'POST',headers:{'Authorization':'Bearer '+(opts.token??jwt()),'x-brand-id':opts.brand??'a','Content-Type':'application/json',...(opts.origin?{origin:opts.origin}:{})},
    ...(body===undefined?{}:{body:JSON.stringify(body)})}));
  return {status:res.status,data:await res.json(),headers:res.headers};
};
const explore={query:'tatuagem',latitude:-3.73,longitude:-38.52,radius:3000,maxResults:20,minRating:0,minReviews:0};
const op=n=>n.toString(16).padStart(32,'0');
let leads,body;
const count=async()=> (await db.query("SELECT count(*)::int n FROM customers WHERE owner_user_id='owner' AND brand_id='a'")).rows[0].n;
test.before(async()=>{
 await db.exec(`
 CREATE ROLE anon; CREATE ROLE authenticated;
 CREATE TABLE users(id text primary key,is_active boolean,account_kind text,role text);
 CREATE TABLE brand_units(id text primary key,user_id text,status text,name text);
 CREATE TABLE user_brand_context(user_id text primary key,active_brand_id text);
 CREATE TABLE master_settings(key text primary key,value jsonb);
 CREATE TABLE plans(id text primary key,limits jsonb);
 CREATE TABLE subscriptions(id text primary key,user_id text,account_id text,brand_id text,status text,current_period_end timestamptz,trial_ends_at timestamptz,plan_id text,updated_at timestamptz default now());
 CREATE TABLE lgpd_optouts(phone_normalized text);
 CREATE TABLE customers(id text primary key,owner_user_id text,user_id text,brand_id text,google_place_id text,name text,phone text,address text,website text,latitude numeric,longitude numeric,category text,google_rating numeric,google_reviews_count int,google_maps_uri text,business_status text,source text,status text,source_details jsonb,tags jsonb,created_at timestamptz default now(),UNIQUE(owner_user_id,brand_id,google_place_id));
 INSERT INTO users VALUES('owner',true,'org','org'),('other',true,'org','org'),('staff',true,'staff','manager');
 INSERT INTO brand_units VALUES('a','owner','active','QA Marca A'),('b','other','active','QA Marca B');
 INSERT INTO user_brand_context VALUES('owner','a'),('other','b');
 INSERT INTO master_settings VALUES('platform_tools','{"maintenance_mode":false,"modules":{"prospect_radar":true}}');
 INSERT INTO lgpd_optouts VALUES('85999995555');
 INSERT INTO customers(id,owner_user_id,user_id,brand_id,google_place_id,name,phone) VALUES('existing-other','other','other','b','p1','Other private record','85999991111');
 `);
 await db.exec("ALTER TABLE users ENABLE ROW LEVEL SECURITY; ALTER TABLE brand_units ENABLE ROW LEVEL SECURITY; ALTER TABLE user_brand_context ENABLE ROW LEVEL SECURITY; ALTER TABLE master_settings ENABLE ROW LEVEL SECURITY; ALTER TABLE plans ENABLE ROW LEVEL SECURITY; ALTER TABLE subscriptions ENABLE ROW LEVEL SECURITY; ALTER TABLE customers ENABLE ROW LEVEL SECURITY; ALTER TABLE lgpd_optouts ENABLE ROW LEVEL SECURITY");
 await db.exec(await readFile(new URL('../docs/migrations/native-radar-pilot.sql',import.meta.url),'utf8'));
 await db.exec(await readFile(new URL('../docs/migrations/native-radar-jobs.sql',import.meta.url),'utf8'));
});
test('disabled, unenrolled, wrong brand and invalid/expired/staff tokens fail before provider',async()=>{
 for(const opts of [{handler:make(false)},{brand:'b'},{token:jwt('owner',{exp:1})},{token:jwt('owner',{role:'manager',account_kind:'staff'})},{token:jwt()+'a'},{token:jwt('other')}])assert.ok((await req('radar-explore',explore,opts)).status>=400);
 assert.equal((await req('radar-explore',explore)).status,403);assert.equal(calls,0);
 await db.exec("INSERT INTO radar_pilot_brands VALUES('owner','a',true,10,10)");
 assert.equal((await req('radar-explore',explore,{origin:'https://evil.test'})).status,403);
});
test('unreviewed live provider gate refuses search, old capture tickets, queue and worker; permits safe reads',async()=>{
 const noCapture=createHandler({transaction,provider,jwtSecret:secret,ticketSecret,enabled:true,jobsEnabled:true,workerSecret:'fixture-worker-strong-secret-123456'});
 const before=calls,existing=await count();
 for(const [route,input] of [['radar-location?q=Fortaleza',undefined],['radar-explore',explore],['radar-capture-v2',{operationId:op(999),leads:[]}],['radar-jobs-create',{operationId:op(999)}],['radar-worker',{}]]){
  const r=await req(route,input,{handler:noCapture});assert.equal(r.status,503,route);assert.equal(r.data.error,'provider_rights_unverified',route);
 }
 assert.equal(calls,before);assert.equal(await count(),existing);
 assert.equal((await req('radar-context',undefined,{handler:noCapture,brand:''})).status,200);
 assert.equal((await req('radar-operations',undefined,{handler:noCapture})).status,200);
});
test('stored session and active Radar context boot independently',async()=>{
 const r=await req('radar-context',undefined,{brand:''});
 assert.equal(r.status,200);assert.equal(r.data.brand.id,'a');assert.equal(r.data.user.id,'owner');
 assert.equal(r.data.entitlements.modules.whatsapp,false);
 assert.equal((await req('radar-context',undefined,{token:jwt('other')})).status,403);
});
test('location and provider rate budget, strict area, cross-brand dedup and opt-out',async()=>{
 let r=await req('radar-location?q=Fortaleza&limit=6');assert.equal(r.status,200);assert.equal(r.data.locations.length,5);
 assert.equal((await req('radar-explore',explore)).status,429);
 await db.exec("UPDATE radar_pilot_provider_usage SET last_request=now()-interval '3 seconds'");
 r=await req('radar-explore',explore,{origin:'https://qa.example.test'});assert.equal(r.status,200);assert.equal(r.headers.get('access-control-allow-origin'),'https://qa.example.test');
 leads=r.data.leads;assert.deepEqual(leads.map(x=>x.id),['p1','p2','p3']);assert.ok(leads.every(p=>p.captureStatus==='new'&&p.pilotTicket));
});
test('transactional capture, no WhatsApp, verified ticket, replay, brand scope and tamper',async()=>{
 body={operationId:op(1),mode:'crm_only',validateWhatsApp:false,query:explore.query,location:'Fortaleza',radius:3000,leads:[leads[0]],draftTemplate:'Olá {empresa}'};
 assert.equal((await req('radar-capture-v2',{...body,validateWhatsApp:true})).status,403);
 assert.equal((await req('radar-capture-v2',{...body,leads:[{...leads[0],pilotTicket:'bad'}]})).status,400);
 assert.equal(await count(),0);
 const r=await req('radar-capture-v2',{...body,leads:[{...leads[0],name:'TAMPER'}]});assert.equal(r.status,200);
 assert.equal(r.data.operation.receipt.created,1);assert.equal(r.data.operation.receipt.validation_queued,0);
 assert.equal(r.data.operation.receipt.drafts[0].text,'Olá QA p1');
 const replay=await req('radar-capture-v2',body);assert.deepEqual(replay.data.operation,r.data.operation);
 assert.equal(await count(),1);
 assert.equal((await db.query("SELECT name FROM customers WHERE brand_id='a'")).rows[0].name,'QA p1');
 assert.equal((await req('radar-capture-v2',{...body,location:'other'})).status,409);
 assert.equal((await req('radar-operations?operationId='+op(1),undefined,{brand:'b'})).status,403);
 const history=await req('radar-operations?operationId='+op(1));assert.equal(history.data.operation.status,'completed');
 assert.equal(history.data.recent.length,1);
});
test('same brand existing lead, opt-out after search, review acknowledgement and cancellation',async()=>{
 const r=await req('radar-capture-v2',{...body,operationId:op(2),leads:[leads[0]]});assert.equal(r.data.operation.receipt.results[0].status,'existing');
 await db.exec("INSERT INTO lgpd_optouts VALUES('85999992222')");
 const blocked=await req('radar-capture-v2',{...body,operationId:op(3),leads:[leads[1]]});assert.equal(blocked.data.operation.status,'review');assert.equal(await count(),1);
 assert.equal((await req('radar-capture-v2',{...body,operationId:op(4),leads:[leads[2]]})).status,409);
 assert.equal((await req('radar-operations/close',{operationId:op(3),acknowledge:true})).data.operation.status,'acknowledged');
 assert.equal((await req('radar-operations/close',{operationId:op(4),acknowledge:false})).data.operation.status,'cancelled');
 assert.equal((await req('radar-capture-v2',{...body,operationId:op(4),leads:[leads[2]]})).data.operation.status,'cancelled');
});
test('plan and maintenance gates, auto batch, no duplicate on concurrent retries',async()=>{
 await db.exec("UPDATE master_settings SET value='{\"maintenance_mode\":true,\"modules\":{\"prospect_radar\":true}}'");
 assert.equal((await req('radar-capture-v2',{...body,operationId:op(5),leads:[leads[2]]})).status,403);
 await db.exec("UPDATE master_settings SET value='{\"maintenance_mode\":false,\"modules\":{\"prospect_radar\":true}}'");
 await db.exec("INSERT INTO plans VALUES('plan','{\"leads_per_day\":1,\"leads_per_month\":1,\"features\":{\"radar\":true}}'); INSERT INTO subscriptions(id,user_id,brand_id,status,plan_id) VALUES('s','owner','a','active','plan')");
 assert.equal((await req('radar-capture-v2',{...body,operationId:op(5),leads:[leads[2]]})).status,429);
 await db.exec("DELETE FROM subscriptions; DELETE FROM plans");
 const payload={...body,operationId:op(5),leads:[leads[2]],auto:{runId:op(88),limit:10}};
 const [a,b]=await Promise.all([req('radar-capture-v2',payload),req('radar-capture-v2',payload)]);
 assert.equal(a.status,200);assert.deepEqual(a.data.operation,b.data.operation);assert.equal(await count(),2);
});
test('second-row failure rolls back CRM and receipt; same request can recover safely',async()=>{
 await db.exec("UPDATE radar_pilot_provider_usage SET last_request=now()-interval '3 seconds'; ALTER TABLE customers ADD CONSTRAINT qa_second_row_failure CHECK (name <> 'QA p5')");
 supplied=[place('p4',-3.73,'85999996666'),place('p5',-3.73,'85999997777')];
 const results=await req('radar-explore',explore);
 assert.equal(results.status,200);
 const payload={...body,operationId:op(6),leads:results.data.leads};
 const before=await count();
 const failed=await req('radar-capture-v2',payload);assert.equal(failed.status,503);assert.equal(await count(),before);
 assert.equal((await req('radar-operations?operationId='+op(6))).data.operation,null);
 await db.exec('ALTER TABLE customers DROP CONSTRAINT qa_second_row_failure');
 const recovered=await req('radar-capture-v2',payload);assert.equal(recovered.status,200);
 assert.equal(recovered.data.operation.receipt.created,2);assert.equal(await count(),before+2);
});
test('provider adapter fixed HTTPS endpoint, explicit quota error, request bounded and no retry',async()=>{
 let seen=[];
 const p=placesProvider({kind:'google',key:'qa-only',fetcher:async(url,options)=>{seen.push([url,options]);return new Response(JSON.stringify({places:[place('p')]}));}});
 assert.equal((await p({query:'QA',location:false,lat:-3,lng:-38,radius:3000,limit:40})).length,1);
 assert.equal(seen[0][0],'https://places.googleapis.com/v1/places:searchText');assert.equal(seen[0][1].redirect,'error');
 assert.equal(JSON.parse(seen[0][1].body).maxResultCount,20);
 const limit=placesProvider({kind:'rapid',key:'qa-only',fetcher:async()=>new Response('',{status:429})});
 await assert.rejects(limit({query:'QA',location:true,limit:6}),e=>e.status===429);
});
test('least-privilege role: deny opt-out writes and enrollment changes, RLS hides other scopes',async()=>{
 await assert.rejects(transaction(d=>d.query("INSERT INTO public.lgpd_optouts VALUES('123')")),/permission denied/);
 await assert.rejects(transaction(d=>d.query("SELECT value FROM public.master_settings")),/permission denied/);
 await assert.rejects(transaction(d=>d.query("SELECT phone_normalized FROM public.lgpd_optouts")),/permission denied/);
 await assert.rejects(transaction(d=>d.query("UPDATE public.radar_pilot_brands SET enabled=false")),/permission denied/);
 const rows=await transaction(d=>d.query("SELECT operation_id FROM public.radar_capture_operations"));
 assert.equal(rows.rows.length,0);
});
test('missing source RLS fails closed, no provider calls',async()=>{
 const before=calls;
 await db.exec('ALTER TABLE customers DISABLE ROW LEVEL SECURITY');
 assert.equal((await req('radar-explore',explore)).status,503);
 assert.equal(calls,before);
 await db.exec('ALTER TABLE customers ENABLE ROW LEVEL SECURITY');
});

const workerSecret='fixture-only-worker-secret-unique-long-enough';
const jobHandler=createHandler({transaction,provider,captureEnabled:true,jwtSecret:secret,ticketSecret,enabled:true,jobsEnabled:true,workerSecret});
const jobBody=n=>({jobId:op(n),query:'restaurante',location:'Fortaleza',latitude:-3.73,longitude:-38.52,radius:3000,maxResults:5,runAt:new Date(Date.now()+120000+n*1000).toISOString(),confirm:true});
function workerTicket(key=workerSecret,ts=Math.floor(Date.now()/1000),nonce=randomBytes(16).toString('hex')){
 return ts+'.'+nonce+'.'+createHmac('sha256',key).update('radar-worker:'+ts+':'+nonce).digest('hex');
}
async function worker(key=workerSecret,origin,ticket=workerTicket(key)){
 const res=await jobHandler(new Request('https://edge.qa.test/functions/v1/radar-pilot/radar-worker',{method:'POST',headers:{'x-radar-worker-ticket':ticket,...(origin?{origin}:{})}}));
 return {status:res.status,data:await res.json()};
}
const jobList=async()=> (await req('radar-jobs',undefined,{handler:jobHandler})).data.jobs;
test('scheduled capture: capability, explicit confirmation, idempotency, owner isolation and cancel',async()=>{
 await db.exec("UPDATE radar_pilot_brands SET daily_capture_limit=50 WHERE brand_id='a'");
 assert.equal((await req('radar-jobs')).status,503);
 assert.equal((await req('radar-context',undefined,{handler:jobHandler})).data.jobs_enabled,true);
 const j=jobBody(101);
 assert.equal((await req('radar-jobs-create',{...j,confirm:false},{handler:jobHandler})).status,400);
 assert.equal((await req('radar-jobs-create',{...j,runAt:new Date(Date.now()-1).toISOString()},{handler:jobHandler})).status,400);
 assert.equal((await req('radar-jobs-create',j,{handler:jobHandler,brand:'b'})).status,403);
 const created=await req('radar-jobs-create',j,{handler:jobHandler});
 assert.equal(created.status,200);assert.equal(created.data.job.status,'scheduled');
 assert.deepEqual((await req('radar-jobs-create',j,{handler:jobHandler})).data.job,created.data.job);
 assert.equal((await req('radar-jobs-create',{...j,maxResults:6},{handler:jobHandler})).status,409);
 assert.equal((await req('radar-jobs-create',{...j,jobId:op(999)},{handler:jobHandler})).status,409);
 assert.equal((await req('radar-jobs-cancel',{jobId:j.jobId,confirm:true},{handler:jobHandler})).data.job.status,'cancelled');
 assert.equal((await jobList()).find(x=>x.job_id===j.jobId).status,'cancelled');
});
test('worker only authenticated internal call; capture due with app absent and atomic receipt; never rerun',async()=>{
 const j=jobBody(102);
 assert.equal((await req('radar-jobs-create',j,{handler:jobHandler})).status,200);
 assert.equal((await worker('invalid')).status,401);
 assert.equal((await worker(workerSecret,undefined,workerTicket(workerSecret,Math.floor(Date.now()/1000)-100))).status,401);
 const replayable=workerTicket();
 assert.equal((await worker(workerSecret,undefined,replayable)).data.state,'idle');
 assert.equal((await worker(workerSecret,undefined,replayable)).status,409);
 assert.equal((await worker(workerSecret,'https://evil.test')).status,403);
 const before=await count();supplied=[place('j1',-3.73,'85999998881'),place('j2',-3.73,'85999998882')];
 assert.equal((await worker()).data.state,'idle');assert.equal(await count(),before);
 await db.exec("UPDATE radar_pilot_provider_usage SET last_request=now()-interval '3 seconds'; UPDATE radar_pilot_jobs SET run_at=now()-interval '1 second' WHERE job_id='"+j.jobId+"'");
 const [a,b]=await Promise.all([worker(),worker()]);
 assert.deepEqual([a.data.state,b.data.state].sort(),['idle','processed']);
 const job=(await jobList()).find(x=>x.job_id===j.jobId);
 assert.equal(job.status,'completed');assert.equal(job.result.created,2);
 assert.equal(await count(),before+2);
 assert.equal((await req('radar-operations?operationId='+j.jobId,undefined,{handler:jobHandler})).data.operation.receipt.created,2);
 assert.equal((await worker()).data.state,'idle');assert.equal(await count(),before+2);
 assert.equal((await req('radar-jobs-cancel',{jobId:j.jobId,confirm:true},{handler:jobHandler})).status,409);
});
test('worker honors changed plan and expired/uncertain leases without provider retry',async()=>{
 const a=jobBody(103),b=jobBody(104),c=jobBody(105);
 for(const j of [a,b,c])assert.equal((await req('radar-jobs-create',j,{handler:jobHandler})).status,200);
 await db.query("UPDATE radar_pilot_jobs SET run_at=now()-interval '1 second' WHERE job_id=$1",[a.jobId]);
 await db.query("UPDATE radar_pilot_jobs SET status='running',lease_until=now()-interval '1 second' WHERE job_id=$1",[b.jobId]);
 await db.query("UPDATE radar_pilot_jobs SET run_at=now()-interval '31 minutes' WHERE job_id=$1",[c.jobId]);
 await db.exec("UPDATE users SET is_active=false WHERE id='owner'");
 const before=calls;assert.equal((await worker()).data.state,'stopped');assert.equal(calls,before);
 await db.exec("UPDATE users SET is_active=true WHERE id='owner'");
 const list=await jobList();assert.equal(list.find(x=>x.job_id===a.jobId).status,'failed');
 assert.equal(list.find(x=>x.job_id===b.jobId).status,'review');assert.equal(list.find(x=>x.job_id===c.jobId).status,'expired');
 assert.equal((await worker()).data.state,'idle');assert.equal(calls,before);
});
test('lost provider response becomes review without additional calls or CRM updates',async()=>{
 const j=jobBody(106);assert.equal((await req('radar-jobs-create',j,{handler:jobHandler})).status,200);
 await db.exec("UPDATE radar_pilot_provider_usage SET last_request=now()-interval '3 seconds'");
 await db.query("UPDATE radar_pilot_jobs SET run_at=now()-interval '1 second' WHERE job_id=$1",[j.jobId]);
 const before=calls,records=await count();providerFails=true;
 assert.equal((await worker()).data.state,'stopped');providerFails=false;
 assert.equal(calls,before+1);assert.equal(await count(),records);
 assert.equal((await jobList()).find(x=>x.job_id===j.jobId).status,'review');
 assert.equal((await worker()).data.state,'idle');assert.equal(calls,before+1);
});
test.after(async()=>{await db.close();});
