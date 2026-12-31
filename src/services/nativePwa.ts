import {createHash} from "crypto";
import sharp from "sharp";
import {NativeStorefront,PublicStoreIdentity,PublicProductIdentity,validSlug,publicImage} from "./nativeStorefront";
import {NativeStoreSettings} from "./nativeStoreSettings";
import {publicReferralSuffix} from "./publicReferralQuery";

export type StorePageIdentity={store:PublicStoreIdentity;product:PublicProductIdentity|null};
export type StorePageReader=(slug:string,productSlug?:string)=>Promise<StorePageIdentity|null>;
export type PublicAssetReader=(id:string)=>Promise<{bytes:Buffer|Uint8Array}>;
const brandAssets=new NativeStoreSettings();
const source=new NativeStorefront();
export const readStorePage:StorePageReader=(slug,product)=>source.identity(slug,product);
export const readBrandAsset:PublicAssetReader=(id)=>brandAssets.publicAsset(id);
const esc=(v:unknown)=>(typeof v==="string"?v:"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]!));
const plain=(v:unknown,max:number)=>typeof v==="string"?v.replace(/[\x00-\x1f\x7f]/g," ").replace(/\s+/g," ").trim().slice(0,max):"";
const theme=(s:PublicStoreIdentity)=>/^#[0-9a-f]{6}$/i.test(s.primary||"")?s.primary!:"#315443";
const home=(slug:string)=>"/vitrine/"+slug+"/";
const productPath=(slug:string,product:string)=>home(slug)+"produto/"+product;
const orderPath=(slug:string)=>home(slug)+"pedido";
export type StorePageKind="store"|"product"|"tracking"|"cart"|"checkout"|"club";
const assets=(slug:string)=>"/pwa-native/store/"+slug;
const iconPath=(slug:string,size:192|512,maskable=false)=>assets(slug)+"/icons/"+size+(maskable?"-maskable":"")+".png";
const manifestPath=(slug:string)=>assets(slug)+"/manifest.webmanifest";
const storeId=(id:string)=>createHash("sha256").update("lc-store-pwa-v1:"+id).digest("hex").slice(0,32);

export function manifestFor(store:PublicStoreIdentity){
 if(!validSlug(store.slug)||!store.pwa_enabled||!store.id||!plain(store.name,180))return null;
 return {
  id:"/pwa-native/id/"+storeId(store.id),
  name:plain(store.name,100),short_name:plain(store.name,22),
  description:plain(store.description,240)||"Vitrine, compras e acompanhamento de pedidos.",
  lang:"pt-BR",start_url:home(store.slug),scope:home(store.slug),
  display:"standalone",orientation:"any",theme_color:theme(store),background_color:"#ffffff",
  categories:["shopping"],prefer_related_applications:false,
  icons:[{src:iconPath(store.slug,192),sizes:"192x192",type:"image/png",purpose:"any"},
   {src:iconPath(store.slug,512),sizes:"512x512",type:"image/png",purpose:"any"},
   {src:iconPath(store.slug,512,true),sizes:"512x512",type:"image/png",purpose:"maskable"}],
  shortcuts:[{name:"Vitrine",url:home(store.slug)},{name:"Meus pedidos",url:orderPath(store.slug)}],
 };
}

export async function renderPwaIcon(store:PublicStoreIdentity,size:192|512,maskable:boolean,readAsset:PublicAssetReader=readBrandAsset){
 if(!manifestFor(store)||![192,512].includes(size)||maskable&&size!==512)throw Error("icon_unavailable");
 const bg=theme(store);
 const rgb=[1,3,5].map(i=>parseInt(bg.slice(i,i+2),16)/255).map(v=>v<=.04045?v/12.92:((v+.055)/1.055)**2.4);
 const fg=.2126*rgb[0]+.7152*rgb[1]+.0722*rgb[2]>.42?"#152018":"#ffffff";
 const match=String(store.logo||"").match(/^\/api\/storefront-native\/public\/brand-assets\/([a-f0-9-]{36})$/);
 if(match){
  try{
   // Only active public DB asset; no arbitrary external URL or user filename fetch.
   const data=await readAsset(match[1]);const bytes=Buffer.from(data.bytes);
   if(bytes.length<12||bytes.length>4*1024*1024)throw Error("invalid_logo");
   const inner=Math.round(size*(maskable?.58:.78));
   const image=sharp(bytes,{limitInputPixels:16777216,failOn:"error",animated:false});
   const meta=await image.metadata();if(!["webp","png","jpeg"].includes(meta.format||""))throw Error("format");
   const logo=await image.resize(inner,inner,{fit:"contain",background:{r:0,g:0,b:0,alpha:0}}).png().toBuffer();
   return sharp({create:{width:size,height:size,channels:4,background:bg}}).composite([{input:logo,gravity:"center"}]).png().toBuffer();
  }catch{/* deterministic fallback; do not fetch remote media */}
 }
 const initials=plain(store.name,90).normalize("NFKD").replace(/[\u0300-\u036f]/g,"").split(/\s+/).map(w=>w.replace(/[^\p{L}\p{N}]/gu,"").slice(0,1)).filter(Boolean).slice(0,2).join("").toUpperCase()||"L";
 const svg='<svg xmlns="http://www.w3.org/2000/svg" width="'+size+'" height="'+size+'" viewBox="0 0 '+size+' '+size+'"><rect width="100%" height="100%" fill="'+bg+'"/><text x="50%" y="51%" dominant-baseline="middle" text-anchor="middle" fill="'+fg+'" font-family="sans-serif" font-weight="700" font-size="'+Math.round(size*(initials.length===1?.47:.35))+'">'+esc(initials)+'</text></svg>';
 return sharp(Buffer.from(svg)).png().toBuffer();
}

function replaceBlock(html:string,start:string,end:string,value:string){
 const a=html.indexOf(start),b=html.indexOf(end);
 if(a<0||b<=a||html.indexOf(start,a+start.length)>=0||html.indexOf(end,b+end.length)>=0)throw Error("invalid_shell");
 return html.slice(0,a+start.length)+value+html.slice(b);
}
export function renderStoreHtml(template:string,origin:string,page:StorePageIdentity,kind:StorePageKind,query=new URLSearchParams()){
 const {store,product}=page;
 if(!validSlug(store.slug)||!store.name||kind==="product"&&(!product||!validSlug(product.slug)))throw Error("invalid_page");
 const tracking=kind==="tracking",privatePage=tracking||kind==="cart"||kind==="checkout"||kind==="club",p=kind==="product"?product:null;
 const section=tracking?"Acompanhar pedido":kind==="cart"?"Sacola":kind==="checkout"?"Finalizar pedido":kind==="club"?"Clube":null;
 const title=section?section+" · "+plain(store.name,100):p?plain(p.name,150)+" · "+plain(store.name,100):plain(store.name,150)+" · Loja oficial";
 const description=tracking?"Consulte o andamento do seu pedido por código seguro.":privatePage?"Continue na experiência da loja.":plain(p?.description||store.description,260)||"Conheça os produtos e serviços disponíveis na loja.";
 const canonical=new URL(canonicalStorePath(page,kind),origin).href;
 const safeImage=privatePage?null:publicImage(p?.images?.[0]||store.cover||store.logo);
 const image=safeImage?new URL(safeImage,origin).href:null;
 const install=store.pwa_enabled&&!privatePage;
 const head=[
  '<title>'+esc(title)+'</title>',
  '<meta name="description" content="'+esc(description)+'">',
  '<meta name="theme-color" content="'+theme(store)+'">',
  '<meta name="apple-mobile-web-app-title" content="'+esc(plain(store.name,22))+'">',
  '<meta name="robots" content="'+(privatePage?"noindex,nofollow":"index,follow")+'">',
  '<link rel="canonical" href="'+esc(canonical)+'">',
  '<meta property="og:title" content="'+esc(title)+'">',
  '<meta property="og:description" content="'+esc(description)+'">',
  '<meta property="og:url" content="'+esc(canonical)+'">',
  '<meta property="og:type" content="'+(p?"product":"website")+'">',
  ...(image?['<meta property="og:image" content="'+esc(image)+'">']:[]),
  ...(install?['<meta name="lc-pwa-store" content="'+esc(store.slug)+'">','<link rel="manifest" href="'+manifestPath(store.slug)+'">','<link rel="apple-touch-icon" href="'+iconPath(store.slug,192)+'">','<link rel="icon" href="'+iconPath(store.slug,192)+'" type="image/png">']:['<link rel="icon" href="/favicon.png">']),
 ].join("\n  ");
 // Genuine visible loading shell: no hidden keyword text, no private customer
 // data. Removed on the first rendered Flutter frame; also useful without JS.
 const content='<main id="lc-entry-preview" class="lc-entry-preview"><section class="lc-entry-panel">'+
  (install?'<img class="lc-entry-icon" src="'+iconPath(store.slug,192)+'" width="60" height="60" alt="">':'')+
  '<p class="lc-entry-eyebrow">'+(tracking?"PEDIDOS":"LOJA OFICIAL")+'</p>'+
  '<h1>'+esc(section??(p?plain(p.name,150):plain(store.name,150)))+'</h1>'+
  '<p>'+esc(description)+'</p>'+
  (tracking?'':'<a href="'+esc(home(store.slug)+publicReferralSuffix(query))+'">Ver vitrine</a>')+
  '<p class="lc-entry-loading" role="status">Carregando experiência da loja…</p></section></main>';
 return replaceBlock(replaceBlock(template,"<!-- LC_PUBLIC_HEAD_BEGIN -->","<!-- LC_PUBLIC_HEAD_END -->","\n  "+head+"\n  "),"<!-- LC_PUBLIC_BODY_BEGIN -->","<!-- LC_PUBLIC_BODY_END -->","\n  "+content+"\n  ");
}

export function parseStorePath(path:string){
 // Only slugs and known public suffixes; /loja itself remains private organization.
 const m=path.match(/^\/(?:vitrine|loja|catalogo)\/([a-z0-9-]{1,140})(?:\/(produto)\/([a-z0-9-]{1,140})|\/(pedido|historico|sacola|cart|checkout|clube))?\/?$/);
 if(!m||!validSlug(m[1])||m[2]&&!validSlug(m[3]))return null;
 const kind:StorePageKind=m[2]?"product":m[4]==="pedido"||m[4]==="historico"?"tracking":m[4]==="cart"||m[4]==="sacola"?"cart":m[4]==="checkout"?"checkout":m[4]==="clube"?"club":"store";
 return {slug:m[1],productSlug:m[2]?m[3]:undefined,kind};
}
export function canonicalStorePath(page:StorePageIdentity,kind:StorePageKind){
 return kind==="tracking"?orderPath(page.store.slug):kind==="product"?productPath(page.store.slug,page.product!.slug):kind==="cart"?home(page.store.slug)+"sacola":kind==="checkout"?home(page.store.slug)+"checkout":kind==="club"?home(page.store.slug)+"clube":home(page.store.slug);
}
