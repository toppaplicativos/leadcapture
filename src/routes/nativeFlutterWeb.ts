import express,{Router,Request,Response} from "express";
import {existsSync,readFileSync,statSync} from "fs";
import path from "path";
import {validSlug} from "../services/nativeStorefront";
import {publicReferralQuery} from "../services/publicReferralQuery";
import {readStorePage,readBrandAsset,StorePageReader,PublicAssetReader,manifestFor,renderPwaIcon,renderStoreHtml,parseStorePath,canonicalStorePath} from "../services/nativePwa";

const shellRoutes=new Set(["/","/inicio","/lp","/login","/planos","/cadastro","/cadastro/sucesso","/brand-onboarding","/assistente","/admin","/leads","/busca","/radar-login","/mensagens","/whatsapp","/clientes","/dashboard","/pedidos","/produtos","/estoque","/estoque/acessos","/afiliados/gestao","/loja/experiencia","/configuracoes/organizacao","/tirar-pedido","/loja","/pagamentos","/frete","/cupons","/notificacoes","/campanhas","/campanha","/automacoes","/fluxos","/afiliados","/instagram","/criativos","/creative","/criativos/avancado","/video-studio","/configuracoes","/galeria","/privacidade","/privacidade/solicitacoes","/privacy","/privacy/policy","/agente","/habilidades","/skills","/atendente","/facebook","/emails","/clube","/avaliacoes","/administrativo","/contabilidade","/entregas","/mob","/dominio","/provedores-ia","/design","/index.html"]);
// Affiliate portal paths are independent from organization and partner-global routes.
const affiliateSegments=new Set(["resumo","oportunidades","atendimento","suporte","copiloto","ao-vivo","vendas","financeiro","comissoes","saques","pagamentos","divulgacao","materiais","materials","links","contatos","leads","mercado","notificacoes","alertas","preferencias","notificacoes-prefs","push","clientes","aprendizado","produtos","perfil","conexoes","mensagens","ranking","premios","premiacoes","onboarding"]);
const affiliateSlug=(v:string)=>/^[a-z0-9_-]{1,100}$/.test(v);
const affiliateRef=(v:string)=>/^[A-Za-z0-9_-]{1,80}$/.test(v);
export function affiliatePath(pathname:string):{slug:string|null;referral?:boolean}|null{
 const p=pathname.split("/").filter(Boolean);
 if(p[0]==="afiliado"&&p.length===2&&affiliateRef(p[1]))return {slug:null,referral:true};
 if(p[0]!=="central-afiliado")return null;
 if(p.length===1)return {slug:null};
 if(!affiliateSlug(p[1]))return null;
 if(p.length===2||p.length===3&&p[2]==="painel")return {slug:p[1]};
 if(p[2]!=="painel"||!affiliateSegments.has(p[3])||p.length>5)return null;
 if(p.length===5&&(p[3]!=="onboarding"||!affiliateRef(p[4])))return null;
 return {slug:p[1]};
}
export function partnersPath(pathname:string):boolean{
 const p=pathname.split("/").filter(Boolean);
 if(p[0]!=="parceiros")return false;
 if(p.length===1||p.length===2&&["entrar","painel"].includes(p[1]))return true;
 if(p[1]!=="painel")return false;
 if(p.length===3&&["resumo","mercado","programas","alertas","perfil"].includes(p[2]))return true;
 if(p.length===4&&["mercado","onboarding"].includes(p[2])&&/^[A-Za-z0-9_-]{1,100}$/.test(p[3]))return true;
 if(p[2]!=="programa"||!affiliateSlug(p[3]||""))return false;
 return p.length===4||p[4]==="painel"&&!!affiliatePath("/central-afiliado/"+p.slice(3).join("/"));
}
const manifestPath=(slug:string|null)=>"/pwa-native/affiliate/"+(slug??"~portal")+"/manifest.webmanifest";
export function affiliateManifest(slug:string|null) {
 const partner=slug==="~partners";
 const base=partner?"/parceiros/":"/central-afiliado/"+(slug?slug+"/":"");
 return {id:base,scope:base,start_url:slug?base+"painel":base,name:partner?"LeadCapture Parceiros":slug?"LeadCapture Afiliados · "+slug:"LeadCapture Afiliados",short_name:partner?"Parceiros":"Afiliados",display:"standalone",background_color:"#ffffff",theme_color:"#0d352b",icons:[192,512].map(n=>({src:"/icons/Icon-"+n+".png",sizes:n+"x"+n,type:"image/png"}))};
}
function affiliateHtml(template:string,slug:string|null){
 return template.replace('<link rel="manifest" href="manifest.json">','<meta name="lc-pwa-affiliate" content="'+(slug??"~portal")+'"><link rel="manifest" href="'+manifestPath(slug)+'">')
 .replace('<title>LeadCapture · Sistema operacional de crescimento</title>','<title>LeadCapture · Central do Afiliado</title>')
 .replace('Seu ambiente de crescimento.','Sua próxima parceria.');
}
const files=new Set(["/main.dart.js","/flutter_bootstrap.js","/flutter.js","/manifest.json","/favicon.png","/version.json","/lc-shell-worker.js","/lc-install.js","/lc-entry.css"]);
const validMarketingQuery=["utm_source","utm_medium","utm_campaign","utm_content","utm_term"];
function originalQuery(req:Request){return new URL(req.originalUrl,"https://preview.invalid").searchParams;}
function redirectQuery(req:Request,tracking:boolean){
 if(tracking)return "";
 const input=originalQuery(req),params=publicReferralQuery(input);
 for(const key of validMarketingQuery){
  const values=input.getAll(key);if(values.length===1&&/^[a-zA-Z0-9_.-]{1,100}$/.test(values[0]))params.set(key,values[0]);
 }
 return params.size?"?"+params.toString():"";
}
export type NativeWebConfig={root:string;origin:string;storeReader?:StorePageReader;assetReader?:PublicAssetReader;allowLocal?:boolean;affiliateBrandReader?:(slug:string)=>Promise<boolean>};
export function createNativeFlutterWebRouter(config:NativeWebConfig){
 const origin=new URL(config.origin);
 if(origin.username||origin.password||origin.pathname!=="/"||origin.search||origin.hash||
   !(origin.protocol==="https:"||config.allowLocal&&origin.protocol==="http:"&&["127.0.0.1","localhost"].includes(origin.hostname)))throw Error("invalid_native_preview_origin");
 if(!path.isAbsolute(config.root)||!existsSync(config.root)||!statSync(config.root).isDirectory()||
   !["index.html","main.dart.js","flutter_bootstrap.js","lc-shell-worker.js","lc-install.js","lc-entry.css"].every(file=>existsSync(path.join(config.root,file))))throw Error("native_preview_build_missing");
 const root=path.resolve(config.root),template=readFileSync(path.join(root,"index.html"),"utf8");
 if(!template.includes("<!-- LC_PUBLIC_HEAD_BEGIN -->")||!template.includes("<!-- LC_PUBLIC_BODY_BEGIN -->"))throw Error("native_preview_template_missing");
 const read=config.storeReader??readStorePage,asset=config.assetReader??readBrandAsset;
 const router=Router();
 const staticFiles=express.static(root,{index:false,redirect:false,dotfiles:"deny",maxAge:0,fallthrough:true,setHeaders:(res,filename)=>{
  res.setHeader("Cache-Control",filename.endsWith("lc-shell-worker.js")?"no-store":"no-cache");
  res.setHeader("X-Content-Type-Options","nosniff");
 }});
 // This router belongs only on a dedicated preview host. API and approved
 // public uploads can continue to existing services; legacy frontend routes
 // are never replaced on any other host.
 router.use((req,res,next)=>{
  if(String(req.get("host")||"").toLowerCase()!==origin.host.toLowerCase())return next("router");
  if(req.path.startsWith("/api/")||req.path.startsWith("/uploads/"))return next("router");
  res.setHeader("X-Content-Type-Options","nosniff");
  res.setHeader("Referrer-Policy","no-referrer");
  res.setHeader("X-Robots-Tag","noindex, nofollow"); // preview must not be indexed
  res.setHeader("Cache-Control","no-store");
  next();
 });
 router.get("/pwa-native/store/:slug/manifest.webmanifest",async(req,res)=>{
  try{
   const slug=req.params.slug;if(!validSlug(slug))return res.status(404).end();
   const page=await read(slug);if(!page||page.store.slug!==slug)return res.status(404).end();
   const manifest=manifestFor(page.store);if(!manifest)return res.status(404).end();
   return res.type("application/manifest+json").send(JSON.stringify(manifest));
  }catch{return res.status(503).end();}
 });
 router.get("/pwa-native/store/:slug/icons/:file",async(req,res)=>{
  try{
   const slug=req.params.slug,file=req.params.file,match=file.match(/^(192|512)(-maskable)?\.png$/);
   if(!validSlug(slug)||!match||match[1]==="192"&&match[2])return res.status(404).end();
   const page=await read(slug);if(!page||page.store.slug!==slug||!manifestFor(page.store))return res.status(404).end();
   return res.type("png").send(await renderPwaIcon(page.store,Number(match[1]) as 192|512,!!match[2],asset));
  }catch{return res.status(503).end();}
 });
 router.get(["/vitrine","/vitrine/*","/loja/*","/catalogo/*"],async(req,res)=>{
  const route=parseStorePath(req.path);
  if(!route)return res.status(404).type("text/plain").send("Vitrine não encontrada.");
  try{
   const page=await read(route.slug,route.productSlug);
   if(!page)return res.status(404).type("text/html").send("<!doctype html><html lang=pt-BR><meta charset=utf-8><title>Vitrine indisponível</title><h1>Vitrine ou produto não encontrado</h1><p>Confira o endereço da loja.</p></html>");
   const target=canonicalStorePath(page,route.kind);
   // Existing public URLs without trailing slash and saved slug aliases work.
   // Tracking codes are fragments and never get into server redirects or HTML.
   if(req.path!==target)return res.redirect(302,target+redirectQuery(req,route.kind==="tracking")+(/\/historico\/?$/.test(req.path)?"#":""));
   return res.type("html").send(renderStoreHtml(template,origin.origin,page,route.kind,originalQuery(req)));
  }catch{return res.status(503).type("html").send("<!doctype html><html lang=pt-BR><meta charset=utf-8><title>Vitrine temporariamente indisponível</title><h1>Não foi possível carregar a loja</h1><p>Tente novamente em instantes.</p></html>");}
 });
 router.get("/pwa-native/affiliate/:slug/manifest.webmanifest",async(req,res)=>{
  const slug=req.params.slug;
  if(slug==="~partners")return res.type("application/manifest+json").send(JSON.stringify(affiliateManifest("~partners")));
  if(slug==="~portal")return res.type("application/manifest+json").send(JSON.stringify(affiliateManifest(null)));
  if(!affiliateSlug(slug))return res.status(404).end();
  try{if(!config.affiliateBrandReader||!await config.affiliateBrandReader(slug))return res.status(404).end();
   return res.type("application/manifest+json").send(JSON.stringify(affiliateManifest(slug)));
  }catch{return res.status(503).end();}
 });
 router.get("*",(req,res,next)=>{
  if(shellRoutes.has(req.path))return res.type("html").send(template);
  if(partnersPath(req.path))return res.type("html").send(affiliateHtml(template,"~partners"));
  const aff=affiliatePath(req.path);
  if(aff)return res.type("html").send(aff.referral?template:affiliateHtml(template,aff.slug));
  if(files.has(req.path)||/^\/(assets|canvaskit|icons)\//.test(req.path))return staticFiles(req,res,next);
  return res.status(404).type("text/plain").send("Página não encontrada.");
 });
 router.use((_req,res)=>res.status(404).end());
 return router;
}
export function nativeFlutterWebFromEnv(){
 if(process.env.NATIVE_FLUTTER_WEB_ENABLED!=="true")return null;
 if(process.env.NATIVE_FLUTTER_WEB_ACK!=="isolated-preview-host")throw Error("native_preview_ack_missing");
 const origin=process.env.NATIVE_FLUTTER_WEB_ORIGIN||"",root=process.env.NATIVE_FLUTTER_WEB_ROOT||"";
 const u=new URL(origin);
 if(["leadcapture.online","www.leadcapture.online","app.leadcapture.online","mob.leadcapture.online","admin.leadcapture.online","parceiros.leadcapture.online","afiliados.leadcapture.online"].includes(u.hostname))throw Error("native_preview_cannot_replace_existing_host");
 return createNativeFlutterWebRouter({origin,root,affiliateBrandReader:async slug=>{
   const {publicBrand,portalDb}=await import("../services/nativeAffiliatePortal");
   try{await publicBrand(portalDb,slug);return true;}catch{return false;}
 }});
}


