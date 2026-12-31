import {listJobs,createJob,cancelJob,claimJob,checkLease,finishJob} from './jobs.mjs';
// Runtime-neutral handler; actual Edge entry point and local HTTP integration
// tests use this same implementation. No Express, VPS, WhatsApp or worker.
export class Failure extends Error {
  constructor(code, status=400) { super(code); this.status=status; }
}
const fail=(code,status)=>{throw new Failure(code,status)};
const enc=new TextEncoder(), dec=new TextDecoder();
const b64=(data)=>btoa(String.fromCharCode(...new Uint8Array(data))).replace(/=/g,'').replace(/\+/g,'-').replace(/\//g,'_');
const un64=(v)=>Uint8Array.from(atob(v.replace(/-/g,'+').replace(/_/g,'/')),c=>c.charCodeAt(0));
const json64=(v)=>b64(enc.encode(JSON.stringify(v)));
const parse64=(v)=>JSON.parse(dec.decode(un64(v)));
const safe=(v,n)=>typeof v==='string'?v.trim().slice(0,n):'';
const id=(v)=>typeof v==='string'&&/^[a-f0-9]{32}$/.test(v);
const coordinate=(a,b)=>typeof a==='number'&&typeof b==='number'&&Number.isFinite(a)&&Number.isFinite(b)&&Math.abs(a)<=90&&Math.abs(b)<=180;
const integer=(v,min,max)=>Number.isInteger(v)&&v>=min&&v<=max;
const num=(v,min,max)=>typeof v==='number'&&Number.isFinite(v)&&v>=min&&v<=max;
const digest=async v=>b64(await crypto.subtle.digest('SHA-256',enc.encode(JSON.stringify(v))));
async function key(secret) {
  if (typeof secret!=='string'||enc.encode(secret).length<32) fail('pilot_secret_unavailable',503);
  return crypto.subtle.importKey('raw',enc.encode(secret),{name:'HMAC',hash:'SHA-256'},false,['sign','verify']);
}
async function sign(k,data) {return b64(await crypto.subtle.sign('HMAC',k,enc.encode(data)));}
async function valid(k,data,signature) {
  try{return await crypto.subtle.verify('HMAC',k,un64(signature),enc.encode(data));}catch{return false;}
}
async function authenticate(req,k,now){
  const token=req.headers.get('authorization')?.match(/^Bearer ([A-Za-z0-9_.-]+)$/)?.[1];
  if(!token||token.length>4096)fail('invalid_session',401);
  const [h,p,s,...rest]=token.split('.');
  let header,claims;
  try{header=parse64(h);claims=parse64(p);}catch{fail('invalid_session',401);}
  if(rest.length||header?.alg!=='HS256'||!s||!(await valid(k,h+'.'+p,s))||
    !Number.isFinite(claims?.exp)||claims.exp<=now/1000||
    (claims.nbf!==undefined&&(!Number.isFinite(claims.nbf)||claims.nbf>now/1000))||
    claims.account_kind!=='org'||!['org','admin'].includes(claims.role)||claims.is_super_admin===true||claims.credential_type||claims.owner_user_id||
    !safe(claims.userId,100)||claims.userId.length>100)fail('invalid_session',401);
  return claims.userId;
}
// New limited session tokens have a separate signing key, issuer, audience,
 // exact brand and revocable registry. Never accepted by the legacy API.
const textId=v=>typeof v==='string'&&/^[A-Za-z0-9_-]{1,100}$/.test(v);
async function principal(req,legacyKey,radarKey,now){
  const token=req.headers.get('authorization')?.match(/^Bearer ([A-Za-z0-9_.-]+)$/)?.[1];
  if(!token||token.length>4096)fail('invalid_session',401);
  const [h,p,s,...rest]=token.split('.');let header,claims;
  try{header=parse64(h);claims=parse64(p);}catch{fail('invalid_session',401);}
  if(header?.typ!=='RADAR-JWT')return {u:await authenticate(req,legacyKey,now),restricted:false};
  if(!radarKey||rest.length||header.alg!=='HS256'||!s||!await valid(radarKey,h+'.'+p,s)||
    claims?.iss!=='leadcapture-radar-edge'||claims.aud!=='leadcapture-radar'||claims.scope!=='radar'||
    !textId(claims.sub)||!textId(claims.brand)||!id(claims.sid)||!Number.isInteger(claims.iat)||!Number.isInteger(claims.exp)||
    claims.exp<=now/1000||claims.iat>now/1000+5||claims.exp-claims.iat>8*3600+5)fail('invalid_session',401);
  return {u:claims.sub,brand:claims.brand,sid:claims.sid,restricted:true};
}
async function limitedToken(k,owner,brand,sid,expires,now){
  const header=json64({alg:'HS256',typ:'RADAR-JWT'}),payload=json64({
    iss:'leadcapture-radar-edge',aud:'leadcapture-radar',scope:'radar',sub:owner,brand,sid,
    iat:Math.floor(now/1000),exp:Math.floor(new Date(expires).getTime()/1000)
  });
  return header+'.'+payload+'.'+await sign(k,header+'.'+payload);
}
async function readJson(req,max){
  const reader=req.body?.getReader();let length=0;const chunks=[];
  if(!reader)fail('invalid_body');
  while(true){const {done,value}=await reader.read();if(done)break;length+=value.length;
    if(length>max){await reader.cancel();fail('body_too_large',413);}chunks.push(value);}
  const all=new Uint8Array(length);let offset=0;for(const c of chunks){all.set(c,offset);offset+=c.length;}
  let data;try{data=JSON.parse(dec.decode(all));}catch{fail('invalid_body');}
  if(!data||typeof data!=='object'||Array.isArray(data))fail('invalid_body');return data;
}
const row=async(db,sql,args=[])=> (await db.query(sql,args)).rows[0]??null;
const rows=async(db,sql,args=[])=> (await db.query(sql,args)).rows;
const opFields='operation_id,status,place_ids,requested_count,run_id,run_limit,receipt,created_at,updated_at';
const publicOp=o=>o?Object.fromEntries(opFields.split(',').map(k=>[k,o[k]])):null;
const getOp=(db,u,b,i)=>row(db,'SELECT * FROM public.radar_capture_operations WHERE user_id=$1 AND brand_id=$2 AND operation_id=$3',[u,b,i]);
async function lock(db,u,b){
  // Existing native operations lock by identical owner/brand key. Additionally
  // serialize pilot requests across brands for plan-wide limits.
  await db.query('SELECT pg_advisory_xact_lock(hashtext($1))',[u]);
  await db.query('SELECT pg_advisory_xact_lock(hashtext($1),hashtext($2))',[u,b]);
}
async function scopeDb(db,u,b){
  await db.query("SELECT set_config('leadcapture.radar_user',$1,true),set_config('leadcapture.radar_brand',$2,true)",[u,b]);
}
async function authorize(db,u,b){
  await scopeDb(db,u,b);
  // Do not run on an unreviewed legacy schema where default table grants or
  // absent RLS could expose owner records to the dedicated connection.
  const rls=await row(db,`SELECT count(*)::int n FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relrowsecurity AND c.relname IN ('users','brand_units','user_brand_context','subscriptions','customers')`);
  if(rls?.n!==5)fail('radar_schema_not_homologated',503);
  const enrolled=await row(db,`SELECT p.*, b.name AS brand_name FROM public.radar_pilot_brands p
  JOIN public.users u ON u.id=p.user_id AND u.is_active=true AND u.account_kind='org' AND u.role IN ('org','admin')
  JOIN public.brand_units b ON b.id=p.brand_id AND b.user_id=p.user_id AND b.status='active'
  JOIN public.user_brand_context c ON c.user_id=p.user_id AND c.active_brand_id=p.brand_id
  WHERE p.user_id=$1 AND p.brand_id=$2 AND p.enabled=true`,[u,b]);
  if(!enrolled)fail('radar_pilot_not_enrolled',403);
  const flags=await row(db,'SELECT value FROM radar_pilot_private.platform_flags');
  if(!flags||flags.value?.maintenance_mode!==false||flags.value?.modules?.prospect_radar!==true)fail('radar_unavailable',403);
  // Conservative pilot: no owner-wide fallback to another brand's subscription,
  // no superadmin bypass, no past-due or expired subscription; no plan = starter.
  const plans=await rows(db,`SELECT s.status,s.current_period_end,s.trial_ends_at,p.limits
    FROM public.subscriptions s LEFT JOIN public.plans p ON p.id=s.plan_id
    WHERE (s.user_id=$1 OR s.account_id=$1) AND (s.brand_id=$2 OR s.brand_id IS NULL)
      ORDER BY (s.brand_id=$2) DESC NULLS LAST,s.updated_at DESC NULLS LAST LIMIT 1`,[u,b]);
  const plan=plans[0];
  if(!plan&&await row(db,"SELECT 1 FROM public.subscriptions WHERE user_id=$1 OR account_id=$1 LIMIT 1",[u]))fail('radar_unavailable',403);
  if(plan&&(!plan.limits||!['active','trialing'].includes(plan.status)||
    (plan.current_period_end&&new Date(plan.current_period_end).getTime()<=Date.now())||
    (plan.status==='trialing'&&plan.trial_ends_at&&new Date(plan.trial_ends_at).getTime()<=Date.now())))fail('radar_unavailable',403);
  const limits=plan?.limits??{};
  if(typeof limits!=='object'||Array.isArray(limits)||(limits.features!=null&&(typeof limits.features!=='object'||Array.isArray(limits.features)))||limits.features?.radar===false||limits.features?.crm===false)fail('radar_unavailable',403);
  const daily=Number(limits.leads_per_day??50), monthly=Number(limits.leads_per_month??1500);
  if(!Number.isInteger(daily)||daily< -1||!Number.isInteger(monthly)||monthly< -1)fail('radar_unavailable',403);
  return {...enrolled,daily,monthly};
}
async function budget(db,u,b,limit){
  const q=await row(db,`INSERT INTO public.radar_pilot_provider_usage(user_id,brand_id,day,requests)
    VALUES($1,$2,(now() AT TIME ZONE 'UTC')::date,1)
    ON CONFLICT(user_id,brand_id,day) DO UPDATE SET requests=radar_pilot_provider_usage.requests+1,last_request=now()
    WHERE radar_pilot_provider_usage.requests < $3 AND radar_pilot_provider_usage.last_request < now()-interval '2 seconds'
    RETURNING requests`,[u,b,limit]);
  if(!q)fail('provider_budget',429);
}
const distance=(a,b,c,d)=>{
  const r=Math.PI/180,h=Math.sin((c-a)*r/2)**2+Math.cos(a*r)*Math.cos(c*r)*Math.sin((d-b)*r/2)**2;
  return 12742000*Math.asin(Math.sqrt(Math.min(1,h)));
};
function prospect(p){
  const latitude=p?.location?.latitude,longitude=p?.location?.longitude;
  if(!coordinate(latitude,longitude)||typeof p?.id!=='string'||p.id.length>200||!safe(p.id,200)||!safe(p?.displayName?.text,255))return null;
  const phone=safe(p.internationalPhoneNumber||p.nationalPhoneNumber,60).replace(/\D/g,'');
  return {id:safe(p.id,200),placeId:safe(p.id,200),name:safe(p.displayName.text,255),
    phone:phone.length<=20?phone:'',
    address:safe(p.formattedAddress,500),rating:num(p.rating,0,5)?p.rating:0,
    reviews:integer(p.userRatingCount,0,2147483647)?p.userRatingCount:0,category:safe(p.types?.[0],100),
    website:safe(p.websiteUri,255),googleMapsUri:safe(p.googleMapsUri,500),businessStatus:safe(p.businessStatus,80),
    location:{latitude,longitude}};
}
async function existing(db,u,b,p){
  return await row(db,`SELECT id FROM public.customers WHERE owner_user_id=$1 AND brand_id=$2 AND
    (google_place_id=$3 OR source_details::jsonb->>'google_place_id'=$3 OR
     ($4<>'' AND regexp_replace(coalesce(phone,''),'[^0-9]','','g')=$4)) LIMIT 1`,[u,b,p.id,p.phone]);
}
async function optedOut(db,p){
  return p.phone&&(await row(db,'SELECT radar_pilot_private.is_opted_out($1) AS blocked',[p.phone])).blocked===true;
}
async function ticket(k,u,b,p,q,r,now){
  const body=json64({u,b,p,q,r,expires:now+15*60000});return body+'.'+await sign(k,body);
}
async function verifiedTicket(k,u,b,p,q,r,now){
  const v=p?.pilotTicket;
  if(typeof v!=='string'||v.length>10000)fail('invalid_prospect_ticket');
  const [body,s,...rest]=v.split('.');
  if(rest.length||!s||!(await valid(k,body,s)))fail('invalid_prospect_ticket');
  let data;try{data=parse64(body);}catch{fail('invalid_prospect_ticket');}
  if(data.u!==u||data.b!==b||data.p?.id!==p.placeId||data.q!==q||data.r!==r||data.expires<=now)fail('invalid_prospect_ticket');
  return data.p;
}
const unresolved=(db,u,b)=>row(db,"SELECT * FROM public.radar_capture_operations WHERE user_id=$1 AND brand_id=$2 AND status IN ('running','review') LIMIT 1",[u,b]);
async function remainingCapture(db,u,b,plan){
  const usage=await row(db,`SELECT count(*) FILTER(WHERE created_at>=date_trunc('day',now()))::int AS day_count,
    count(*) FILTER(WHERE created_at>=date_trunc('month',now()))::int AS month_count FROM public.customers
    WHERE owner_user_id=$1 OR user_id=$1`,[u]);
  const dailyCount=await row(db,`SELECT coalesce(sum(requested_count),0)::int n FROM public.radar_capture_operations
    WHERE user_id=$1 AND brand_id=$2 AND created_at>=date_trunc('day',now())`,[u,b]);
  return Math.max(0,Math.min(plan.daily<0?Infinity:plan.daily-usage.day_count,
    plan.monthly<0?Infinity:plan.monthly-usage.month_count,plan.daily_capture_limit-dailyCount.n));
}
async function capture(db,u,b,body,k,now){
  const q=safe(body.query,120),l=safe(body.location,200),r=body.radius,list=body.leads,op=body.operationId;
  if(!id(op)||body.mode!=='crm_only'||body.validateWhatsApp!==false||body.executeAutomation||body.distribute||body.autoFeed||
    q.length<2||!l||!integer(r,100,50000)||!Array.isArray(list)||!integer(list.length,1,40))fail(body.validateWhatsApp===true?'validation_unavailable':'invalid_capture_contract',body.validateWhatsApp===true?403:400);
  const ids=list.map(p=>p.placeId), auto=body.auto??null, draft=body.draftTemplate??null;
  if(ids.some(v=>!safe(v,200))||new Set(ids).size!==ids.length||
    (auto&&(!id(auto.runId)||![10,25,50].includes(auto.limit)))||
    (draft!==null&&(typeof draft!=='string'||draft.length<5||draft.length>300)))fail('invalid_capture_contract');
  const fingerprint=await digest([q,l,r,list.map(p=>[p.placeId,p.pilotTicket]),auto,draft]);
  const current=await getOp(db,u,b,op);
  if(current){
    if(current.status!=='cancelled'&&current.fingerprint!==fingerprint)fail('radar_operation_payload_mismatch',409);
    return current;
  }
  if(await unresolved(db,u,b))fail('radar_operation_unresolved',409);
  const plan=await authorize(db,u,b);
  if(await remainingCapture(db,u,b,plan)<list.length)fail('capture_plan_limit',429);
  const sig=auto?await digest([q,l,r,draft]):null;
  if(auto){
    const run=await row(db,`SELECT coalesce(sum(requested_count),0)::int n,
      min(run_limit) min,max(run_limit) max,min(run_signature) signature,max(run_signature) signature_max,
      coalesce(min(created_at)<now()-interval '15 minutes',false) expired
      FROM public.radar_capture_operations WHERE user_id=$1 AND brand_id=$2 AND run_id=$3`,[u,b,auto.runId]);
    if(run.expired||run.n+list.length>auto.limit||(run.n&&(run.min!==auto.limit||run.max!==auto.limit||run.signature!==sig||run.signature_max!==sig)))fail('radar_run_limit',429);
  }
  const places=await Promise.all(list.map(p=>verifiedTicket(k,u,b,p,q,r,now)));
  const results=[],drafts=[];
  await db.query('SELECT radar_pilot_private.lock_optouts()');
  for(const p of places){
    // Exact original CRM-only behavior: never create opted-out records.
    if(await optedOut(db,p)){results.push({place_id:p.id,status:'unconfirmed'});continue;}
    if(await existing(db,u,b,p)){results.push({place_id:p.id,status:'existing'});continue;}
    const label=q.toLowerCase(), meta={google_place_id:p.id,website:p.website,rating:p.rating,google_reviews_count:p.reviews,
      google_maps_uri:p.googleMapsUri,business_status:p.businessStatus,category:p.category,address:p.address,
      capture_queries:[label],last_capture_query:label,last_capture_location:l,last_capture_radius:r,last_capture_at:new Date(now).toISOString(),capture_count:1};
    // Both owner columns deliberately written: original CRM reads owner_user_id,
    // plan usage reads user_id. Entire batch plus receipt is one transaction.
    await db.query(`INSERT INTO public.customers(id,owner_user_id,user_id,brand_id,google_place_id,name,phone,address,website,
      latitude,longitude,category,google_rating,google_reviews_count,google_maps_uri,business_status,source,status,source_details,tags)
      VALUES($1,$2,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,'google_places','new',$16::jsonb,$17::jsonb)`,
      [crypto.randomUUID(),u,b,p.id,p.name,p.phone||null,p.address||null,p.website||null,p.location.latitude,p.location.longitude,
      p.category||null,p.rating,p.reviews,p.googleMapsUri||null,p.businessStatus||null,JSON.stringify(meta),JSON.stringify(['busca:'+label])]);
    results.push({place_id:p.id,status:'created'});
    if(draft)drafts.push({place_id:p.id,name:p.name,text:draft.replace(/\{(empresa|segmento)\}/g,(_,key)=>key==='empresa'?p.name:q).slice(0,480)});
  }
  const created=results.filter(x=>x.status==='created').length,review=results.some(x=>x.status==='unconfirmed');
  const receipt={success:true,brand_id:b,mode:'crm_only',operation_id:op,total:results.length,created,skipped:results.length-created,results,
    automation:{enabled:false,queued_jobs:0},distribution_queued:0,validation_queued:0,validation_uncertain:false,drafts};
  return await row(db,`INSERT INTO public.radar_capture_operations(user_id,brand_id,operation_id,fingerprint,claim_token,status,place_ids,requested_count,run_id,run_limit,run_signature,receipt)
    VALUES($1,$2,$3,$4,$5,$6,$7::jsonb,$8,$9,$10,$11,$12::jsonb) RETURNING *`,
    [u,b,op,fingerprint,crypto.randomUUID(),review?'review':'completed',JSON.stringify(ids),ids.length,auto?.runId??null,auto?.limit??null,sig,JSON.stringify(receipt)]);
}
export function createHandler({transaction,provider,jwtSecret,ticketSecret,enabled=false,captureEnabled=false,jobsEnabled=false,workerSecret='',authEnabled=false,sessionSecret='',origins=[],clock=Date.now}){
  // Fail closed before requests if no separate strong ticket secret.
  let keys;
  const authReady=authEnabled&&typeof sessionSecret==='string'&&enc.encode(sessionSecret).length>=32&&![jwtSecret,ticketSecret,workerSecret].includes(sessionSecret);
  let sessionKey;
  const jobReady=jobsEnabled&&typeof workerSecret==='string'&&workerSecret.length>=32&&workerSecret!==jwtSecret&&workerSecret!==ticketSecret;
  return async req=>{
    const origin=req.headers.get('origin'),headers={'Content-Type':'application/json','Cache-Control':'no-store','Vary':'Origin'};
    if(origin&&origins.includes(origin))Object.assign(headers,{'Access-Control-Allow-Origin':origin,'Access-Control-Allow-Headers':'authorization,content-type,x-brand-id,apikey','Access-Control-Allow-Methods':'GET,POST,OPTIONS'});
    const reply=(data,status=200)=>new Response(JSON.stringify(data),{status,headers});
    try{
      if(origin&&!origins.includes(origin))fail('origin_not_allowed',403);
      if(req.method==='OPTIONS')return new Response(null,{status:204,headers});
      if(!enabled)fail('radar_pilot_disabled',503);
      if(jwtSecret===ticketSecret)fail('pilot_secret_unavailable',503);
      keys??=Promise.all([key(jwtSecret),key(ticketSecret)]);
      const [jwt,tickets]=await keys,now=clock();
      const url=new URL(req.url),route=url.pathname.split('/').filter(Boolean).at(-1);
      // A handler must explicitly admit capture. The managed Edge entry point
      // does not: Google Places and the Google-shaped Rapid route have no
      // verified rights for persistent CRM records and an external map.
      // Block exploration, old tickets, new jobs, and workers before provider
      // I/O, quota reservations, data changes or lease claims. Login, read and
      // recovery/cancellation remain available for controlled QA.
      if(!captureEnabled&&['radar-location','radar-explore','radar-capture-v2','radar-jobs-create','radar-worker'].includes(route)){
        fail('provider_rights_unverified',503);
      }
      if(req.method==='POST'&&route==='radar-worker'){
        if(!jobReady||origin)fail('radar_worker_disabled',503);
        // Cron sends a one-use signed ticket, never the persistent secret.
        // The pg_net request queue may retain headers temporarily.
        const supplied=req.headers.get('x-radar-worker-ticket')??'';
        const [ts,nonce,signature,...extra]=supplied.split('.');
        if(extra.length||!/^\d{10}$/.test(ts)||!id(nonce)||! /^[a-f0-9]{64}$/.test(signature??'')||
          Number(ts)<Math.floor(now/1000)-90||Number(ts)>Math.floor(now/1000)+10)fail('worker_unauthorized',401);
        const workerKey=await key(workerSecret);
        const bytes=Uint8Array.from(signature.match(/../g),x=>parseInt(x,16));
        if(!(await crypto.subtle.verify('HMAC',workerKey,bytes,enc.encode('radar-worker:'+ts+':'+nonce))))fail('worker_unauthorized',401);
        const job=await transaction(async db=>{
          const inserted=await row(db,`INSERT INTO radar_pilot_private.worker_invocations(nonce) VALUES($1)
            ON CONFLICT(nonce) DO NOTHING RETURNING nonce`,[nonce]);
          if(!inserted)fail('worker_ticket_replayed',409);
          return claimJob(db);
        });
        if(!job)return reply({success:true,state:'idle'});
        const u=job.user_id,b=job.brand_id,j=job;
        let providerStarted=false,allowedResults=0;
        try{
          await transaction(async db=>{
            await lock(db,u,b);
            const a=await authorize(db,u,b);
            await checkLease(db,j,fail);
            if(await unresolved(db,u,b)||await getOp(db,u,b,j.job_id))fail('radar_operation_unresolved',409);
            allowedResults=Math.min(j.max_results,await remainingCapture(db,u,b,a));
            if(allowedResults<=0)fail('capture_plan_limit',429);
            await budget(db,u,b,a.daily_provider_requests);
          });
          providerStarted=true;
          const found=await provider({query:j.query,location:false,lat:j.latitude,lng:j.longitude,radius:j.radius,limit:allowedResults});
          await transaction(async db=>{
            await lock(db,u,b);await authorize(db,u,b);await checkLease(db,j,fail);
            const unique=[...new Map(found.map(prospect).filter(Boolean).map(p=>[p.id,p])).values()],selected=[];
            for(const p of unique){
              if(distance(j.latitude,j.longitude,p.location.latitude,p.location.longitude)>j.radius||await optedOut(db,p)||await existing(db,u,b,p))continue;
              selected.push({...p,pilotTicket:await ticket(tickets,u,b,p,j.query,j.radius,clock())});
              if(selected.length>=allowedResults)break;
            }
            if(!selected.length){
              await finishJob(db,j,'completed',{found:unique.length,created:0,existing:0,unconfirmed:0},null,fail);
              return;
            }
            const op=await capture(db,u,b,{operationId:j.job_id,mode:'crm_only',validateWhatsApp:false,query:j.query,location:j.location_label,
              radius:j.radius,leads:selected},tickets,clock());
            if(!op.receipt||op.status==='running'||op.status==='cancelled')fail('radar_operation_unresolved',409);
            // Same transaction as CRM and shared receipt; no split-brain job state.
            const r=op.receipt;
            await finishJob(db,j,op.status==='review'?'review':'completed',{found:unique.length,operation_id:op.operation_id,
              created:r.created,existing:r.results.filter(x=>x.status==='existing').length,unconfirmed:r.results.filter(x=>x.status==='unconfirmed').length},null,fail);
          });
          return reply({success:true,state:'processed'});
        }catch(e){
          // Provider may have consumed quota; no automatic repeat. Persist only
          // machine-readable reason; worker response never reveals owner data.
          try{await transaction(async db=>{
            await lock(db,u,b);await scopeDb(db,u,b);await checkLease(db,j,fail);
            await finishJob(db,j,providerStarted?'review':'failed',null,e instanceof Failure?e.message:'worker_interrupted',fail);
          });}catch{/* Expired lease is reconciled by the next worker claim. */}
          return reply({success:true,state:'stopped'});
        }
      }
      if(authReady)sessionKey??=key(sessionSecret);
      const rk=sessionKey?await sessionKey:null;
      if(req.method==='POST'&&route==='radar-login'){
        if(!authReady||!rk||req.headers.has('authorization')||req.headers.has('x-brand-id'))fail('radar_login_disabled',503);
        const body=await readJson(req,4096);
        if(Object.keys(body).some(k=>!['email','password','confirm'].includes(k))||body.confirm!==true||
          typeof body.email!=='string'||typeof body.password!=='string')fail('invalid_credentials',401);
        const email=body.email.trim().toLowerCase(),password=body.password.trim();
        if(email.length<3||email.length>190||!/^\S+@\S+\.\S+$/.test(email)||password.length<1||enc.encode(password).length>72||password.includes('\0'))fail('invalid_credentials',401);
        const rate=await sign(rk,'radar-login-rate:'+email),sid=crypto.randomUUID().replace(/-/g,'');
        // The definer commits both rate buckets even for unknown/wrong credentials.
        // No password hash is returned to the Edge; never log login inputs.
        const issued=await transaction(db=>row(db,'SELECT * FROM radar_pilot_private.issue_radar_session($1,$2,$3,$4)',[email,password,rate,sid]));
        if(issued?.outcome==='rate_limited'||issued?.outcome==='session_limit')fail('radar_login_rate',429);
        if(issued?.outcome==='unavailable')fail('radar_login_unavailable',503);
        if(issued?.outcome!=='issued'||!textId(issued.owner_id)||!textId(issued.active_brand_id))fail('invalid_credentials',401);
        const uid=issued.owner_id,bid=issued.active_brand_id;
        let allowed;
        try{allowed=await transaction(async db=>{
          const active=await row(db,'SELECT radar_pilot_private.radar_session_active($1,$2,$3) AS active',[sid,uid,bid]);
          if(active?.active!==true)fail('invalid_session',401);
          return authorize(db,uid,bid);
        });}catch(e){
          await transaction(db=>row(db,'SELECT radar_pilot_private.revoke_radar_session($1,$2,$3) AS revoked',[sid,uid,bid])).catch(()=>{});
          throw e;
        }
        const token=await limitedToken(rk,uid,bid,sid,issued.session_expires,clock());
        return reply({success:true,scope:'radar_only',brand_id:bid,token,expires_at:issued.session_expires,
          user:{id:uid,name:allowed.brand_name,account_kind:'org',radar_only:true,brand_id:bid}});
      }
      const actor=await principal(req,jwt,rk,now),u=actor.u,b=safe(req.headers.get('x-brand-id'),100);
      if(actor.restricted&&b&&b!==actor.brand)fail('brand_context_mismatch',403);
      if(req.method==='POST'&&route==='radar-logout'){
        if(!actor.restricted||b!==actor.brand)fail('invalid_session',401);
        const body=await readJson(req,1024);if(Object.keys(body).length)fail('invalid_body');
        const r=await transaction(db=>row(db,'SELECT radar_pilot_private.revoke_radar_session($1,$2,$3) AS revoked',[actor.sid,u,actor.brand]));
        if(r?.revoked!==true)fail('invalid_session',401);
        return reply({success:true,brand_id:actor.brand,revoked:true});
      }
      // Commit revocation for an observed invalid restricted session, even
      // when its account/brand is later restored. A wrong brand header alone
      // does not revoke a legitimate session.
      if(actor.restricted){
        const active=await transaction(async db=>{
          const r=await row(db,'SELECT radar_pilot_private.radar_session_active($1,$2,$3) AS active',[actor.sid,u,actor.brand]);
          if(r?.active!==true)await row(db,'SELECT radar_pilot_private.revoke_radar_session($1,$2,$3) AS revoked',[actor.sid,u,actor.brand]);
          return r?.active===true;
        });
        if(!active)fail('invalid_session',401);
      }
      const authorizeRequest=async(db,owner,brand)=>{
        if(actor.restricted){
          if(owner!==u||brand!==actor.brand)fail('brand_context_mismatch',403);
          const active=await row(db,'SELECT radar_pilot_private.radar_session_active($1,$2,$3) AS active',[actor.sid,u,brand]);
          if(active?.active!==true)fail('invalid_session',401);
        }
        return authorize(db,owner,brand);
      };
      if(req.method==='GET'&&route==='radar-context'){
        return await transaction(async db=>{
          await scopeDb(db,u,'');
          const context=await row(db,'SELECT active_brand_id FROM public.user_brand_context WHERE user_id=$1',[u]);
          if(!context?.active_brand_id)fail('brand_context_mismatch',403);
          const active=context.active_brand_id,allowed=await authorizeRequest(db,u,active);
          return reply({success:true,brand_id:active,user:{id:u,name:allowed.brand_name,account_kind:'org',...(actor.restricted?{radar_only:true,brand_id:active}:{})},
            brand:{id:active,name:allowed.brand_name,status:'active'},jobs_enabled:jobReady,entitlements:{brand:{active:true},
            maintenance_mode:false,is_super_admin:false,modules:{prospect_radar:true,whatsapp:false,agent_workspace:false,
            campaigns:false,automations:false,catalog:false,lead_import:false},features:{agent_workspace:false}}});
        });
      }
      if(!b)fail('brand_context_mismatch',403);
      let body={};
      if(req.method==='POST')body=await readJson(req,512000);
      if((req.method==='GET'&&route==='radar-location')||(req.method==='POST'&&route==='radar-explore')){
        const location=route==='radar-location',q=safe(location?url.searchParams.get('q'):body.query,location?160:120);
        const lat=body.latitude,lng=body.longitude,r=body.radius,limit=location?Math.min(10,Math.max(1,Number(url.searchParams.get('limit'))||6)):body.maxResults;
        if(q.length<2||!integer(limit,1,location?10:40)||(!location&&(!coordinate(lat,lng)||!integer(r,100,50000))))fail('invalid_search');
        await transaction(async db=>{await lock(db,u,b);const a=await authorizeRequest(db,u,b);await budget(db,u,b,a.daily_provider_requests);});
        // No DB connection held during provider IO. Budget reserved before call.
        const found=await provider({query:q,location,lat,lng,radius:r,limit});
        const unique=[...new Map(found.map(prospect).filter(Boolean).map(p=>[p.id,p])).values()];
        return await transaction(async db=>{
          await authorizeRequest(db,u,b);
          if(location)return reply({brand_id:b,locations:unique.slice(0,limit).map(p=>({id:p.id,label:p.address||p.name,shortLabel:p.name,...p.location,source:'places'}))});
          const leads=[];
          for(const p of unique){
            if(distance(lat,lng,p.location.latitude,p.location.longitude)>r||await optedOut(db,p))continue;
            const captured=!!await existing(db,u,b,p);
            if(body.onlyUncaptured===true&&captured||(body.hasPhone===true||body.hasPhoneFilter===true)&&!p.phone||
              (body.hasWebsite===true||body.hasWebsiteFilter===true)&&!p.website||
              p.rating<(Number(body.minRating)||0)||p.reviews<(Number(body.minReviews)||0))continue;
            leads.push({...p,captureStatus:captured?'captured':'new',captureQuery:q,pilotTicket:await ticket(tickets,u,b,p,q,r,now)});
            if(leads.length>=limit)break;
          }
          return reply({success:true,brand_id:b,leads,center:{latitude:lat,longitude:lng},radius:r,filteredOut:unique.length-leads.length,stale:false});
        });
      }
      return await transaction(async db=>{
        await lock(db,u,b);await authorizeRequest(db,u,b);
        if(['radar-jobs','radar-jobs-create','radar-jobs-cancel'].includes(route)){
          if(!jobReady)fail('radar_jobs_disabled',503);
          if(req.method==='GET'&&route==='radar-jobs')return reply({success:true,brand_id:b,jobs:await listJobs(db,u,b)});
          if(req.method==='POST'&&route==='radar-jobs-create')return reply({success:true,brand_id:b,job:await createJob(db,u,b,body,now,fail)});
          if(req.method==='POST'&&route==='radar-jobs-cancel')return reply({success:true,brand_id:b,job:await cancelJob(db,u,b,body,fail)});
          fail('unknown_route',404);
        }
        if(req.method==='GET'&&route==='radar-operations'){
          const op=url.searchParams.get('operationId');if(op!==null&&!id(op))fail('invalid_operation_id');
          return reply({success:true,brand_id:b,operation:op?publicOp(await getOp(db,u,b,op)):null,
            unresolved:publicOp(await unresolved(db,u,b)),recent:(await rows(db,`SELECT ${opFields} FROM public.radar_capture_operations
              WHERE user_id=$1 AND brand_id=$2 AND receipt IS NOT NULL ORDER BY updated_at DESC LIMIT 10`,[u,b])).map(publicOp)});
        }
        if(req.method==='POST'&&route==='close'){
          const i=body.operationId;if(!id(i)||typeof body.acknowledge!=='boolean')fail('invalid_operation_id');
          let op=await getOp(db,u,b,i);
          if(!op)op=await row(db,`INSERT INTO public.radar_capture_operations(user_id,brand_id,operation_id,fingerprint,claim_token,status,place_ids,requested_count)
            VALUES($1,$2,$3,'cancelled',$4,'cancelled','[]'::jsonb,0) RETURNING *`,[u,b,i,crypto.randomUUID()]);
          else if(op.status==='review'&&body.acknowledge)op=await row(db,`UPDATE public.radar_capture_operations SET status='acknowledged',updated_at=now()
            WHERE user_id=$1 AND brand_id=$2 AND operation_id=$3 AND status='review' RETURNING *`,[u,b,i]);
          return reply({success:true,brand_id:b,operation:publicOp(op)});
        }
        if(req.method==='POST'&&route==='radar-capture-v2')return reply({success:true,brand_id:b,operation:publicOp(await capture(db,u,b,body,tickets,now))});
        if(req.method==='GET'&&route==='radar-state')return reply({success:true,brand_id:b,state:{}});
        fail('unknown_route',404);
      });
    }catch(e){return reply({success:false,error:e instanceof Failure?e.message:'radar_pilot_unavailable'},e instanceof Failure?e.status:503);}
  };
}
