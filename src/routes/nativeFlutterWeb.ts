import express,{Router,Request,Response} from "express";
import {existsSync,readFileSync,statSync} from "fs";
import path from "path";
import {validSlug} from "../services/nativeStorefront";
import {publicReferralQuery} from "../services/publicReferralQuery";
import {readStorePage,readBrandAsset,StorePageReader,PublicAssetReader,manifestFor,renderPwaIcon,renderStoreHtml,parseStorePath,canonicalStorePath} from "../services/nativePwa";

const shellRoutes=new Set(["/","/inicio","/lp","/login","/planos","/cadastro","/cadastro/sucesso","/brand-onboarding","/assistente","/admin","/leads","/busca","/radar-login","/mensagens","/whatsapp","/clientes","/dashboard","/pedidos","/produtos","/estoque","/estoque/acessos","/afiliados/gestao","/loja/experiencia","/configuracoes/organizacao","/tirar-pedido","/loja","/pagamentos","/frete","/cupons","/notificacoes","/campanhas","/campanha","/automacoes","/fluxos","/afiliados","/instagram","/criativos","/creative","/criativos/avancado","/video-studio","/configuracoes","/galeria","/privacidade","/privacidade/solicitacoes","/privacy","/privacy/policy","/agente","/habilidades","/skills","/atendente","/facebook","/emails","/clube","/avaliacoes","/administrativo","/contabilidade","/entregas","/mob","/dominio","/provedores-ia","/design","/index.html"]);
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
export type NativeWebConfig={root:string;origin:string;storeReader?:StorePageReader;assetReader?:PublicAssetReader;allowLocal?:boolean};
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
 router.get("*",(req,res,next)=>{
  if(shellRoutes.has(req.path))return res.type("html").send(template);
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
 return createNativeFlutterWebRouter({origin,root});
}


