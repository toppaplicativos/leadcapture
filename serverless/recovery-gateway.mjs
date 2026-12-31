// Recovery front door, deliberately not mounted or deployed. The Edge handler
// must independently authenticate sessions, enforce brand membership and
// entitlement and restrict CRM to read-only statements; only authentication
// creates or revokes the private recovery session.
const FIRST_USE = new Map([
  ['/api/public/plans', {method:'GET', public:true}],
  ['/api/auth/login', {method:'POST', public:true, login:true}],
  ['/api/auth/me', {method:'GET'}],
  ['/api/auth/logout', {method:'POST', logout:true}],
  ['/api/brands', {method:'GET'}],
  ['/api/entitlements', {method:'GET', brand:true}],
  ['/api/customers', {method:'GET', brand:true, list:true}],
  ['/api/customers/filter-options', {method:'GET', brand:true}],
  ['/api/leads/stats', {method:'GET', brand:true}],
]);
const FILTERS = new Set(['page','limit','search','status','category','city','tags','source','state','minRating','hasWhatsapp']);
const ID = /^[A-Za-z0-9_-]{1,100}$/;
const TOKEN = /^Bearer [A-Za-z0-9_.-]{1,4096}$/;
const PUBLIC_KEY = /^(?:sb_publishable_[A-Za-z0-9_-]+|eyJ[A-Za-z0-9_.-]+)$/;
const MAX_LOGIN_BYTES=8192;
const EDGE_PATH='/functions/v1/leadcapture-recovery';
function route(path) {
  return FIRST_USE.get(path) ??
    (/^\/api\/customers\/[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(path) ? {method:'GET',brand:true} : null);
}
function validQuery(url, entry) {
  if (!entry.list) return url.search === '';
  if (url.search.length > 2048) return false;
  const seen=new Set();
  for(const [key,value] of url.searchParams){
    if(!FILTERS.has(key)||seen.has(key)||value.length>500||/[\u0000-\u001f\u007f]/.test(value))return false;
    seen.add(key);
    if(key==='page'&&(!/^\d{1,5}$/.test(value)||Number(value)<1||Number(value)>10000))return false;
    if(key==='limit'&&value!=='50')return false;
    if(key==='minRating'&&(!/^(?:[0-4](?:\.\d+)?|5(?:\.0+)?)$/.test(value)||Number(value)>5))return false;
    if(key==='hasWhatsapp'&&!['true','false'].includes(value))return false;
  }
  return seen.has('page')&&seen.has('limit');
}
async function readLogin(request){
  const n=request.headers.get('content-length');
  if(n!==null&&(!/^\d+$/.test(n)||Number(n)>MAX_LOGIN_BYTES))return null;
  if(!request.body)return null;
  const reader=request.body.getReader();
  let bytes=0;const chunks=[];
  try{
    while(true){
      const {done,value}=await reader.read();if(done)break;
      bytes+=value.byteLength;
      if(bytes>MAX_LOGIN_BYTES){await reader.cancel();return null;}
      chunks.push(value);
    }
    const raw=new Uint8Array(bytes);
    let pos=0;for(const chunk of chunks){raw.set(chunk,pos);pos+=chunk.byteLength;}
    const data=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(raw));
    if(!data||typeof data!=='object'||Array.isArray(data)||Object.keys(data).sort().join(',')!=='email,password')return null;
    if(typeof data.email!=='string'||data.email.trim().length<3||data.email.length>190||
       typeof data.password!=='string'||!data.password.length||new TextEncoder().encode(data.password).length>72)return null;
    // Preserve the original password bytes; the independently reviewed Edge
    // login adapter decides existing bcrypt compatibility.
    return JSON.stringify({email:data.email.trim(),password:data.password});
  }catch{return null;}
  finally{reader.releaseLock();}
}
function secureHeaders(origin){
  return new Headers({'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Vary':'Origin',
    ...(origin?{'Access-Control-Allow-Origin':origin}: {})});
}
function reply(status,code,origin=''){
  const headers=secureHeaders(origin);headers.set('Content-Type','application/json');
  return new Response(JSON.stringify({success:false,error:code}),{status,headers});
}
export function createRecoveryGateway({enabled=false,edgeOrigin,publishableKey,allowedOrigins=[],fetchImpl=fetch,timeoutMs=12000}={}){
  if(!Number.isInteger(timeoutMs)||timeoutMs<100||timeoutMs>15000)throw new TypeError('invalid_timeout');
  const endpoint=new URL(edgeOrigin??'https://invalid.invalid');
  if(enabled&&(!/^[a-z]{20}\.supabase\.co$/.test(endpoint.hostname)||endpoint.protocol!=='https:'||endpoint.port||endpoint.pathname!=='/'||
    endpoint.username||endpoint.password||endpoint.search||endpoint.hash||
    !PUBLIC_KEY.test(publishableKey??'')||!publishableKey.startsWith('sb_publishable_')))throw new TypeError('invalid_edge_configuration');
  const origins=new Set(allowedOrigins.map(value=>{
    const u=new URL(value);
    if(u.protocol!=='https:'||u.origin!==value||u.username||u.password)throw new TypeError('invalid_origin');
    return value;
  }));
  return async function handle(request){
    const origin=request.headers.get('origin')??'';
    if(origin&&!origins.has(origin))return reply(403,'origin_not_allowed');
    const url=new URL(request.url), entry=route(url.pathname);
    if(!enabled)return reply(503,'recovery_not_enabled',origin);
    if(!entry||!validQuery(url,entry))return reply(404,'route_not_available',origin);
    if(request.method==='OPTIONS'){
      const methods=request.headers.get('access-control-request-method');
      const headers=(request.headers.get('access-control-request-headers')??'').split(',').map(s=>s.trim().toLowerCase()).filter(Boolean);
      if(!origin||methods!==entry.method||headers.some(s=>!['authorization','content-type','x-brand-id'].includes(s)))return reply(403,'preflight_rejected',origin);
      const h=secureHeaders(origin);h.set('Access-Control-Allow-Methods',entry.method);
      h.set('Access-Control-Allow-Headers','Authorization, Content-Type, X-Brand-Id');
      return new Response(null,{status:204,headers:h});
    }
    if(request.method!==entry.method)return reply(405,'method_not_available',origin);
    const auth=request.headers.get('authorization');
    const brand=request.headers.get('x-brand-id');
    if(entry.public?(auth!==null||brand!==null):!TOKEN.test(auth??''))return reply(401,'invalid_session',origin);
    if(entry.logout&&!/^Bearer [0-9a-f]{64}$/.test(auth??''))return reply(401,'invalid_session',origin);
    if(entry.brand?!ID.test(brand??''):brand!==null)return reply(403,'brand_context_required',origin);
    const headers=new Headers({'Accept':'application/json','apikey':publishableKey});
    if(!entry.public)headers.set('Authorization',auth);
    if(entry.brand)headers.set('X-Brand-Id',brand);
    let body;
    if(entry.login){
      if(!/^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(request.headers.get('content-type')??''))return reply(415,'invalid_content_type',origin);
      body=await readLogin(request);
      if(body===null)return reply(400,'invalid_credentials_payload',origin);
      headers.set('Content-Type','application/json');
    } else if(request.body!==null){return reply(400,'unexpected_body',origin);}
    const dest=new URL(endpoint.origin);
    dest.pathname=EDGE_PATH+url.pathname;dest.search=url.search;
    let upstream;
    try{
      upstream=await fetchImpl(dest,{method:entry.method,headers,body,redirect:'manual',signal:AbortSignal.timeout(timeoutMs)});
    }catch{return reply(503,'recovery_backend_unavailable',origin);}
    // Never follow credential-bearing redirects, expose cookies, or let an
    // upstream HTML error page enter the PWA shell.
    if(upstream.status>=300&&upstream.status<400)return reply(502,'unexpected_backend_redirect',origin);
    if(upstream.status>=500)return reply(503,'recovery_backend_unavailable',origin);
    if(!/^application\/json(?:\s*;|$)/i.test(upstream.headers.get('content-type')??''))return reply(502,'unexpected_backend_response',origin);
    const out=secureHeaders(origin);out.set('Content-Type','application/json; charset=utf-8');
    const retry=upstream.headers.get('retry-after');if(retry&&/^\d{1,6}$/.test(retry))out.set('Retry-After',retry);
    return new Response(upstream.body,{status:upstream.status,headers:out});
  };
}
