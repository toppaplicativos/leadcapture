// Candidate front door for Flutter web + the restricted Supabase recovery API.
// No live account, route, DNS or deployment is configured by this source.
import {createRecoveryGateway} from './recovery-gateway.mjs';
const EDGE='https://pkgqdewqaonkzhzprpgq.supabase.co';
const SHELL=new Set(['','inicio','login','planos','assistente','leads','busca','mensagens','whatsapp','clientes','dashboard','pedidos','produtos','estoque','tirar-pedido','loja','pagamentos','frete','cupons','notificacoes','campanhas','automacoes','fluxos','afiliados','radar-login','configuracoes','galeria','privacidade','privacidade/solicitacoes']);
const BOOT=new Set(['index.html','main.dart.js','flutter_bootstrap.js','flutter.js','manifest.json','lc-shell-worker.js','lc-install.js','lc-entry.css','version.json']);
const safeJson=(status,code)=>new Response(JSON.stringify({success:false,error:code}),{status,headers:{'Content-Type':'application/json','Cache-Control':'no-store','X-Content-Type-Options':'nosniff','X-Robots-Tag':'noindex, nofollow'}});
const reserved=(p,name)=>p===name||p.startsWith(name+'/');
const approvedOrigin=s=>{try{const u=new URL(s);return u.protocol==='https:'&&u.origin===s&&!u.username&&!u.password;}catch{return false;}};
export function createFrontDoor({fetchImpl=fetch}={}){
 return async function handle(request,env){
  const u=new URL(request.url),p=u.pathname;
  if(p.includes('%')&&/%(?:2f|5c|00|2e)/i.test(p))return safeJson(400,'invalid_path');
  if(reserved(p,'/api')){
   const allowed=String(env.LC_FRONTDOOR_ORIGINS??'').split(',').map(s=>s.trim()).filter(Boolean);
   const enabled=env.LC_RECOVERY_ENABLED==='true'&&env.LC_EDGE_ORIGIN===EDGE&&allowed.length>0&&allowed.every(approvedOrigin)&&allowed.includes(u.origin);
   try{
    const gateway=createRecoveryGateway({enabled,edgeOrigin:env.LC_EDGE_ORIGIN,publishableKey:env.LC_PUBLIC_KEY,allowedOrigins:allowed.filter(approvedOrigin),fetchImpl});
    const response=await gateway(request);const headers=new Headers(response.headers);headers.set('X-Robots-Tag','noindex, nofollow');return new Response(response.body,{status:response.status,headers});
   }catch{return safeJson(503,'recovery_backend_unavailable');}
  }
  if(reserved(p,'/vitrine')||reserved(p,'/catalogo'))return safeJson(503,'storefront_not_recovered');
  if(reserved(p,'/uploads'))return safeJson(404,'legacy_media_not_recovered');
  if(reserved(p,'/functions')||reserved(p,'/rest')||reserved(p,'/auth')||reserved(p,'/serverless')||reserved(p,'/health'))return safeJson(404,'route_not_available');
  if(request.method!=='GET'&&request.method!=='HEAD')return safeJson(405,'method_not_available');
  const name=p.slice(1).replace(/\/$/,'');
  const shell=SHELL.has(name);
  if(!shell&&!BOOT.has(name)&&name!=='favicon.png'&&!/^(assets|canvaskit|icons)\/[A-Za-z0-9_.%/-]+$/.test(name))return safeJson(404,'asset_not_found');
  if(!env.ASSETS?.fetch)return safeJson(503,'static_build_unavailable');
  // Build is public, and never receives authorization, cookies, or tracking
  // query parameters. Shell URLs remain unchanged for Flutter path routing.
  const dest=new URL(shell?'/index.html':p,u.origin);
  const res=await env.ASSETS.fetch(new Request(dest,{method:request.method}));
  if(!res.ok)return safeJson(res.status===404?404:503,'static_build_unavailable');
  const headers=new Headers(res.headers);
  headers.delete('Set-Cookie');headers.delete('Location');
  headers.set('X-Content-Type-Options','nosniff');headers.set('X-Robots-Tag','noindex, nofollow');headers.set('Referrer-Policy','no-referrer');
  if(shell||BOOT.has(name))headers.set('Cache-Control','no-store');
  return new Response(request.method==='HEAD'?null:res.body,{status:res.status,headers});
 };
}
export default {fetch:createFrontDoor()};
