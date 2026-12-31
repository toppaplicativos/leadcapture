import {isSearchJson,readSearchFilters} from './search.mjs';
// First-use owner pilot. Actual PostgreSQL queries; no legacy service startup.
const P='workspace_recovery_private.';
const encoder=new TextEncoder();
const hex=b=>Array.from(new Uint8Array(b),x=>x.toString(16).padStart(2,'0')).join('');
const digest=async s=>hex(await crypto.subtle.digest('SHA-256',encoder.encode(s)));
const row=async(db,sql,args=[]) => (await db.query(sql,args)).rows[0]??null;
const rows=async(db,sql,args=[]) => (await db.query(sql,args)).rows;
const json=(obj,status=200)=>new Response(JSON.stringify(obj),{status,headers:{'content-type':'application/json','cache-control':'no-store','x-content-type-options':'nosniff'}});
const err=(status,code)=>json({success:false,error:code},status);
const owner=s=>({id:s.id,name:s.name,email:s.email,role:s.role,account_kind:s.account_kind,is_super_admin:false,recovery_session:true});
const paths=new Set(['/api/auth/me','/api/brands','/api/entitlements','/api/customers/search','/api/customers/filter-options','/api/leads/stats']);
const detailRe=/^\/api\/customers\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})$/i;
const planDefaults={radar:true,crm:true};
function parseTags(v){try {const a=JSON.parse(v);return Array.isArray(a)?a.filter(x=>typeof x==='string'):[];}catch{return [];}}
async function access(db,s){
 const platform=await row(db,'SELECT maintenance_mode,modules FROM '+P+'platform');
 const sub=await row(db,'SELECT * FROM '+P+'subscriptions WHERE owner_id=$1 AND brand_id=$2 ORDER BY (subscription_brand_id=brand_id) DESC NULLS LAST,updated_at DESC NULLS LAST,id DESC LIMIT 1',[s.id,s.brand_id]);
 // Missing subscription uses legacy starter defaults. If a recorded plan
 // is malformed, fail closed, rather than expanding access.
 const f=sub?sub.plan_limits?.features:planDefaults;
 const valid=!!f&&typeof f==='object'&&!Array.isArray(f);
 const radar=valid&&(f.radar??true)===true;
 const crm=valid&&(f.crm??true)===true;
 const malformed=!!platform&&(platform.maintenance_mode!==null&&typeof platform.maintenance_mode!=='boolean'||platform.modules!==null&&(typeof platform.modules!=='object'||Array.isArray(platform.modules)));
 const maintenance=platform?.maintenance_mode===true||malformed||(platform?.modules?.prospect_radar!==undefined&&typeof platform.modules.prospect_radar!=='boolean');
 const allowed=radar&&crm&&platform?.modules?.prospect_radar!==false&&!maintenance;
 // Only available features in this first-use slice; no pretending the other
 // modules are live. Brand selection and writes are separate future slices.
 const modules=Object.fromEntries(['catalog','whatsapp','instagram','facebook','campaigns','automations','affiliates','ai_creatives','prospect_radar','video_studio','agent_workspace','flow_builder','lead_import'].map(k=>[k,k==='prospect_radar'&&allowed]));
 return {brand:{id:s.brand_id,active:true,status:s.brand_status},maintenance_mode:maintenance,modules,features:{radar:allowed,crm:allowed,crm_write:false,agent_workspace:false},subscription:{id:sub?.id??null,status:sub?.status??'none',plan_id:sub?.plan_id??null,plan_slug:sub?.plan_slug??null,plan_name:sub?.plan_name??null,brand_id:s.brand_id},is_super_admin:false};
}
const scoped=' WHERE owner_user_id=$1 AND brand_id=$2';
// Known read aliases from legacy customer statistics and campaign status variants.
// One expression serves the row projection, facet groups, filtering and statistics.
// Unknown states remain verbatim; no customer record or legacy workflow is changed.
const statusAliases={
 new:['new','novo','new lead','lead novo','novo lead'],
 contacted:['contacted','contatado','contatados','contato iniciado','em contato'],
 qualified:['qualified','qualificado','interested','interessado'],
 replied:['replied','respondeu','respondido','engajado'],
 negotiating:['negotiating','negociando','em negociacao','em negociação'],
 converted:['converted','convertido','cliente','won','fechado'],
 lost:['lost','perdido','descartado','nao interessado','não interessado'],
 inactive:['inactive','inativo'],
 assigned:['assigned'],contact_attempted:['contact_attempted'],phone_only:['phone_only']
};
// Only static strings from the allowlist above enter SQL, never request parameters.
const sqlStrings=items=>items.map(v=>"'"+v.replaceAll("'","''")+"'").join(',');
const statusExpr='(CASE '+Object.entries(statusAliases).map(([key,aliases])=>'WHEN lower(trim(status)) IN ('+sqlStrings(aliases)+') THEN '+sqlStrings([key])).join(' ')+' ELSE status END)';
const crmSelect='SELECT *, '+statusExpr+' AS recovery_status FROM '+P+'crm';
const projectCustomer=({recovery_status,...customer})=>({...customer,status:recovery_status});
const filterCols={status:statusExpr,category:'category',city:'city',source:'source',state:'state'};
function queryFilters(params,s){
 const values=[s.id,s.brand_id];const clauses=[];
 const put=v=>{values.push(v);return '$'+values.length;};
 for(const [key,v] of params){
  if(key==='page'||key==='limit')continue;
  if(v.length>500)throw Error('bad_filter');
  if(Object.hasOwn(filterCols,key)){clauses.push(filterCols[key]+' = ANY('+put(v.split(',').filter(Boolean))+'::text[])');continue;}
  if(key==='search'){const q=put('%'+v.replace(/[\\%_]/g,x=>'\\'+x)+'%');const search=['name','trade_name','phone','email','city','state','category','subcategory','notes','address','tags'].map(col=>'coalesce('+col+',\'\') ILIKE '+q);const digits=v.replace(/\D/g,'');if(digits.length>=3)search.push("regexp_replace(coalesce(phone,''),'[^0-9]','','g') LIKE "+put('%'+digits+'%'));clauses.push('('+search.join(' OR ')+')');continue;}
  if(key==='minRating'&&/^(?:[0-4](?:\.\d+)?|5(?:\.0+)?)$/.test(v)){clauses.push('google_rating >= '+put(Number(v)));continue;}
  if(key==='hasWhatsapp'&&['true','false'].includes(v)){clauses.push('has_whatsapp = '+put(v==='true')+' AND whatsapp_checked_at IS NOT NULL');continue;}
  if(key==='tags'){// Legacy text JSON arrays: text-token matching, not executable SQL.
   for(const tag of v.split(',').filter(Boolean)){clauses.push('position(lower('+put(JSON.stringify(tag))+') in lower(coalesce(tags,\'\')))>0');}continue;
  }
  throw Error('bad_filter');
 }
 return {where:scoped+(clauses.length?' AND '+clauses.join(' AND '):''),values};
}
export function createWorkspaceRecovery({db,bcrypt,enabled=false,now=()=>new Date()}){
 const prefix='/leadcapture-recovery';
 const realPrefix='/functions/v1/leadcapture-recovery';
 const dummy='$2a$12$JaC83OPPaT/d.WvO9AfPGOaZ1JHfUmkuJ5DzqaNtzxw/imwDMtV16';
 const login=async request=>{
  if(request.headers.has('authorization')||request.headers.has('x-brand-id'))return err(400,'invalid_request');
  if(Number(request.headers.get('content-length')||0)>8192)return err(400,'invalid_request');
  // Gateway limits body; direct Edge calls also need a bounded reader.
  const reader=request.body?.getReader();if(!reader)return err(400,'invalid_request');
  let size=0;let parts=[];try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>8192){await reader.cancel();return err(400,'invalid_request');}parts.push(value);}}finally{reader.releaseLock();}
  const bytes=new Uint8Array(size);let i=0;for(const p of parts){bytes.set(p,i);i+=p.length;}
  let data;try{data=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));}catch{return err(400,'invalid_request');}
  if(!data||typeof data.email!=='string'||typeof data.password!=='string'||Object.keys(data).sort().join(',')!=='email,password')return err(400,'invalid_request');
  const email=data.email.trim().toLowerCase(),password=data.password;
  if(email.length<3||email.length>190||encoder.encode(password).length<1||encoder.encode(password).length>72)return err(400,'invalid_request');
  const rateKey=await digest(email);const bucket=new Date(Math.floor(now().getTime()/900000)*900000).toISOString();
  const charged=await db.tx(async q=>{
   const charge=async(key,max)=>row(q,'INSERT INTO '+P+'attempts(bucket,rate_key,attempts) VALUES ($1,$2,1) ON CONFLICT(bucket,rate_key) DO UPDATE SET attempts=attempts.attempts+1 WHERE attempts.attempts < $3 RETURNING attempts',[bucket,key,max]);
   return !!(await charge('global',60))&&!!(await charge(rateKey,5));
  });
  if(!charged)return err(429,'rate_limited');
  const matches=await db.read(q=>rows(q,'SELECT * FROM '+P+'identity WHERE lower(email)=$1 LIMIT 2',[email]));
  let s=matches.length===1?matches[0]:null;
  const validHash=s&&/^\$2[aby]\$12\$[./A-Za-z0-9]{53}$/.test(s.password_hash);
  // Match existing cost-12 bcrypt credentials. No raw password stored.
  const ok=await bcrypt.compare(password.trim(),validHash?s.password_hash:dummy);
  if(!validHash||!ok)return err(401,'invalid_credentials');
  const token=hex(crypto.getRandomValues(new Uint8Array(32))),tokenHash=await digest(token),fingerprint=await digest(s.password_hash);
  const issued=await db.tx(async q=>{
   await q.query('SELECT pg_advisory_xact_lock(hashtext($1))',[s.id]);
   const current=await row(q,'SELECT * FROM '+P+'identity WHERE id=$1 AND brand_id=$2',[s.id,s.brand_id]);
   if(!current||await digest(current.password_hash)!==fingerprint)return false;
   const count=await row(q,'SELECT count(*)::int AS n FROM '+P+'sessions WHERE owner_id=$1 AND brand_id=$2 AND expires_at>$3 AND password_fingerprint=$4',[s.id,s.brand_id,now().toISOString(),fingerprint]);
   if(count.n>=5)return false;
   await q.query('INSERT INTO '+P+'sessions(token_hash,owner_id,brand_id,password_fingerprint,expires_at) VALUES ($1,$2,$3,$4,$5)',[tokenHash,s.id,s.brand_id,fingerprint,new Date(now().getTime()+8*3600000).toISOString()]);
   return true;
  });
  return issued?json({success:true,token,user:owner(s)}):err(429,'session_limit_or_changed');
 };
 return async request=>{
  if(!enabled)return err(503,'recovery_not_enabled');
  try{
   const url=new URL(request.url);const p=url.pathname.startsWith(realPrefix+'/')?url.pathname.slice(realPrefix.length):url.pathname.startsWith(prefix+'/')?url.pathname.slice(prefix.length):'';
   const detail=p.match(detailRe);
   if(p==='/api/auth/login'&&request.method==='POST'&&!url.search)return await login(request);
   // Revocation of the presented session only, even if now expired or
   // unenrolled. A repeated request is indistinguishable from an absent hash.
   if(p==='/api/auth/logout'&&request.method==='POST'){
    if(url.search||request.body!==null||request.headers.has('x-brand-id'))return err(400,'invalid_request');
    const auth=request.headers.get('authorization')?.match(/^Bearer ([0-9a-f]{64})$/);
    if(!auth)return err(401,'invalid_session');
    const hash=await digest(auth[1]);
    await db.tx(q=>q.query('DELETE FROM '+P+'sessions WHERE token_hash=$1',[hash]));
    return json({success:true,revoked:true});
   }
   if(request.method!==(p==='/api/customers/search'?'POST':'GET'))return err(405,'method_not_available');
   if(p==='/api/public/plans'&&!url.search&&!request.headers.has('authorization')&&!request.headers.has('x-brand-id'))return await db.read(async q=>json({success:true,plans:await rows(q,'SELECT * FROM '+P+'plans ORDER BY sort_order,slug')}));
   if(!paths.has(p)&&!detail)return err(404,'route_not_available');
   if(url.search)return err(400,'bad_query');
   const auth=request.headers.get('authorization')?.match(/^Bearer ([0-9a-f]{64})$/);
   if(!auth)return err(401,'invalid_session');
   let filters=null;
   if(p==='/api/customers/search'){
    if(!isSearchJson(request))return err(415,'invalid_content_type');
    filters=await readSearchFilters(request);
    if(filters===null)return err(400,'bad_query');
   }
   const tokenHash=await digest(auth[1]);
   return await db.read(async q=>{
    const s=await row(q,'SELECT i.*,x.password_fingerprint FROM '+P+'sessions x JOIN '+P+'identity i ON i.id=x.owner_id AND i.brand_id=x.brand_id WHERE x.token_hash=$1 AND x.expires_at>$2',[tokenHash,now().toISOString()]);
    if(!s||await digest(s.password_hash)!==s.password_fingerprint)return err(401,'invalid_session');
    const b=request.headers.get('x-brand-id');
    if(p==='/api/auth/me'&&!b)return json({success:true,user:owner(s)});
    if(p==='/api/brands'&&!b)return json({success:true,brands:[{id:s.brand_id,name:s.brand_name,logo_url:s.logo_url,status:s.brand_status,secondary_color:s.secondary_color}],active_brand_id:s.brand_id});
    if(b!==s.brand_id)return err(403,'brand_context_mismatch');
    const entitlements=await access(q,s);
    if(p==='/api/entitlements')return json({success:true,entitlements});
    if(!entitlements.modules.prospect_radar)return err(403,'module_disabled');
    const args=[s.id,s.brand_id];
    if(detail){const customer=await row(q,crmSelect+scoped+' AND id=$3',[...args,detail[1]]);return customer?json({success:true,customer:projectCustomer(customer)}):err(404,'not_found');}
    if(p==='/api/customers/search'){
     const page=Number(filters.page);
     let f;try{f=queryFilters(Object.entries(filters),s);}catch{return err(400,'bad_query');}
     const total=await row(q,'SELECT count(*)::int AS total FROM '+P+'crm'+f.where,f.values);
     const customers=await rows(q,crmSelect+f.where+' ORDER BY created_at DESC NULLS LAST,id LIMIT 50 OFFSET $'+(f.values.length+1),[...f.values,(page-1)*50]);
     return json({success:true,customers:customers.map(projectCustomer),total:total.total,page,limit:50,totalPages:Math.ceil(total.total/50)});
    }
    if(p==='/api/customers/filter-options'){
     const result={};
     for(const [key,col] of Object.entries({categories:'category',cities:'city',statuses:statusExpr,sources:'source',states:'state'})){
      // Keep known states in the capped facets even when many unknown states exist.
      const order=key==='statuses'?'CASE WHEN value IN ('+sqlStrings(Object.keys(statusAliases))+') THEN 0 ELSE 1 END,':'';
      result[key]=await rows(q,'SELECT value,count(*)::int AS count FROM (SELECT '+col+' AS value FROM '+P+'crm'+scoped+') scoped_values WHERE value IS NOT NULL GROUP BY value ORDER BY '+order+'count DESC,value LIMIT 30',args);
     }
     result.tags=[...new Set((await rows(q,'SELECT tags FROM '+P+'crm'+scoped+' AND tags IS NOT NULL LIMIT 200',args)).flatMap(x=>parseTags(x.tags)))].sort();
     result.total=(await row(q,'SELECT count(*)::int AS total FROM '+P+'crm'+scoped,args)).total;
     return json({success:true,...result});
    }
    if(p==='/api/leads/stats'){
     const grouped=await rows(q,'SELECT '+statusExpr+' AS status,count(*)::int AS n FROM '+P+'crm'+scoped+' GROUP BY 1',args);
     const stats={total:grouped.reduce((n,x)=>n+x.n,0)};
     for(const key of ['new','contacted','qualified','replied','negotiating','converted','lost'])stats[key==='new'?'new_count':key]=grouped.find(g=>g.status===key)?.n??0;
     return json({success:true,stats});
    }
    return err(404,'route_not_available');
   });
  }catch{return err(503,'recovery_backend_unavailable');}
 };
}
