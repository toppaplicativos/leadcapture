import { Router, Request, Response } from "express";
import QRCode from "qrcode";
import { query } from "../config/database";
import { listingSql, product, publicImage, validSlug } from "../services/nativeStorefront";

export type AffiliatePortalPromotionScope = {
  ownerUserId: string; brandId: string; affiliateUserId: string; credentialId: string;
};
type Resolver = (req: Request,res: Response)=>Promise<AffiliatePortalPromotionScope|null>;
type Db = (sql:string,params:any[])=>Promise<any[]>;
const defaultDb:Db = (sql,params)=>query<any[]>(sql,params);
const text=(x:any,n=300)=>typeof x==="string"?x.trim().slice(0,n):"";
const id=(x:any)=>typeof x==="string"&&/^[A-Za-z0-9_-]{1,80}$/.test(x);
const referral=(x:any)=>typeof x==="string"&&/^[A-Za-z0-9_-]{1,60}$/.test(x);
const cleanOrigin=(x:any):string|null=>{
  try { const u=new URL(x); if(u.protocol==="https:"&&!u.username&&!u.password&&!u.port&&u.pathname==="/"&&!u.search&&!u.hash&&
    !/localhost|\.local$|^127\.|^10\.|^192\.168\.|^169\.254\.|^172\.(?:1[6-9]|2\d|3[01])\.|^\[|^0\./i.test(u.hostname))return u.origin; }catch{}
  return null;
};
const mediaImage=(v:any,origin:string)=>{const safe=publicImage(v);return safe?.startsWith("/")?(cleanOrigin(origin)?cleanOrigin(origin)+safe:null):safe;};
const safeNum=(x:any)=>x!==null&&x!==undefined&&x!==""&&Number.isFinite(Number(x))&&Number(x)>=0?Number(x):null;
const obj=(x:any):Record<string,any>=>{try{if(typeof x==="string")x=JSON.parse(x)}catch{return {}} return x&&typeof x==="object"&&!Array.isArray(x)?x:{};};
const list=(x:any)=>Array.isArray(x)?x.filter(v=>typeof v==="string").slice(0,20).map(v=>text(v,1000)):[];
const guideProjection=(x:any)=>{const g=obj(x);return {
 headline:text(g.headline,180),summary:text(g.summary,2500),ideal_audience:text(g.ideal_audience,1500),strong_points:list(g.strong_points),
 how_to_sell:list(g.how_to_sell),tips:list(g.tips),pitch_ideas:list(g.pitch_ideas),keywords:list(g.keywords),
 objections:Array.isArray(g.objections)?g.objections.slice(0,20).map((o:any)=>({objection:text(o?.objection,1000),response:text(o?.response,1500)})).filter((o:any)=>o.objection&&o.response):[],
 commission_angle:text(g.commission_angle,1500),
};};
const affiliateSql=`SELECT id,code,coupon_code,region FROM affiliates
 WHERE owner_user_id=? AND brand_id=? AND affiliate_user_id=? AND credential_id=? AND status='active' LIMIT 2`;
const enrollSql=`SELECT e.program_id,p.name,e.enrollment_code,e.coupon_code FROM affiliate_program_enrollments e
 JOIN affiliate_programs p ON p.id=e.program_id AND p.owner_user_id=e.owner_user_id AND p.brand_id=e.brand_id AND p.status='active'
 WHERE e.owner_user_id=? AND e.brand_id=? AND e.affiliate_user_id=? AND e.affiliate_id=? AND e.status='active'
 AND e.resources_unlocked_at IS NOT NULL AND e.suspended_at IS NULL ORDER BY p.name,e.program_id LIMIT 100`;
export function createAffiliatePortalPromotionRouter(resolve:Resolver, db:Db=defaultDb, trustedOrigin=process.env.AFFILIATE_PORTAL_PUBLIC_ORIGIN||"") {
 const router=Router();
 const gate=(handler:(req:Request,res:Response,s:AffiliatePortalPromotionScope,a:any)=>Promise<any>)=>async(req:Request,res:Response)=>{
  res.set("Cache-Control","no-store, private");
  try {
   const s=await resolve(req,res); if(!s){if(!res.headersSent)res.status(403).json({error:"Credencial exigida"});return;}
   const found=await db(affiliateSql,[s.ownerUserId,s.brandId,s.affiliateUserId,s.credentialId]);
   if(found.length!==1)return res.status(403).json({error:"Perfil ativo não confirmado"});
   await handler(req,res,s,found[0]);
  } catch {if(!res.headersSent)res.status(503).json({error:"Informação indisponível. Tente novamente."});}
 };
 async function context(req:Request,res:Response,s:AffiliatePortalPromotionScope,a:any){
  const enroll=await db(enrollSql,[s.ownerUserId,s.brandId,s.affiliateUserId,a.id]);
  const pid=req.query.program_id;
  if(pid!==undefined&&(!id(pid)||!enroll.some(e=>e.program_id===pid))){res.status(403).json({error:"Programa não liberado"});return null;}
  const chosen=enroll.find(e=>e.program_id===pid);
  return {enroll,chosen,pid:chosen?.program_id??null};
 }
 async function store(s:AffiliatePortalPromotionScope){
  const rows=await db(`SELECT s.id,s.slug,s.name, (SELECT d.domain FROM storefront_domains d WHERE d.store_id=s.id AND d.is_primary=TRUE AND d.verification_status='verified' ORDER BY d.domain LIMIT 1) AS primary_domain
 FROM storefront_stores s JOIN brand_units b ON b.id=s.brand_id AND b.user_id=s.owner_user_id AND b.status='active'
 WHERE s.owner_user_id=? AND s.brand_id=? AND s.status='active' ORDER BY s.id LIMIT 2`,[s.ownerUserId,s.brandId]);
  return rows.length===1&&validSlug(rows[0].slug)?rows[0]:null;
 }
 function linkContext(st:any, a:any, chosen:any){
  const code=chosen?chosen.enrollment_code:a.code,coupon=chosen?chosen.coupon_code:a.coupon_code;
  const domain=st?.primary_domain?cleanOrigin("https://"+st.primary_domain):null;
  const platform=cleanOrigin(trustedOrigin);
  const origin=domain||platform;
  if(!st||!origin||!referral(code))return {code:null,coupon_code:null,catalog_url:null,short_url:null,productUrl:(_slug:string)=>null};
  const q=new URLSearchParams({ref:code});if(referral(coupon))q.set("cupom",coupon);
  const path=domain?"":"/catalogo/"+encodeURIComponent(st.slug);
  return { code,coupon_code:referral(coupon)?coupon:null,catalog_url:origin+path+"/?"+q,
    short_url:platform&&!chosen?platform+"/afiliado/"+encodeURIComponent(code):null,
    productUrl:(slug:string)=>origin+path+"/produto/"+encodeURIComponent(slug)+"?"+q };
 }
 async function catalog(s:AffiliatePortalPromotionScope,a:any,chosen:any){
  const st=await store(s); const l=linkContext(st,a,chosen);
  if(!st)return {st,l,rows:[]};
  const all=await db(listingSql,[st.id,s.ownerUserId,s.brandId]);
  const offers=chosen?await db(`SELECT product_id FROM affiliate_program_offers WHERE program_id=? AND is_active=TRUE AND product_id IS NOT NULL LIMIT 500`,[chosen.program_id]):[];
  // A selected program with no explicit authorized products is empty, not an unrestricted catalog.
  const allowed=new Set(offers.map(o=>String(o.product_id)));
  const rows=all.slice(0,500).filter(r=>validSlug(r.slug)&&text(r.name)&&(!chosen||allowed.has(String(r.source_id))));
  return {st,l,rows};
 }
 router.get("/context",gate(async(req,res,s,a)=>{
  const c=await context(req,res,s,a);if(!c)return;const st=await store(s);const l=linkContext(st,a,c.chosen);
  res.json({success:true,brand_name:text(st?.name,180),store_state:st?"available":"unavailable",
    programs:c.enroll.map(e=>({id:String(e.program_id),name:text(e.name,160)})), program_id:c.pid,
    code:l.code,coupon_code:l.coupon_code,links_status:c.chosen?"preview_only":"legacy_reference",short_link_shareable:false,links:{catalog_url:l.catalog_url,short_url:l.short_url}});
 }));
 router.get("/materials",gate(async(req,res,s,a)=>{
  const c=await context(req,res,s,a);if(!c)return;
  const rows=await db(`SELECT id,title,type,media_url,copy_text,category,channel,product_id,program_id FROM affiliate_materials
 WHERE owner_user_id=? AND brand_id=? AND is_active=TRUE AND is_published=TRUE
 AND (program_id IS NULL OR program_id=?) AND (region IS NULL OR region='' OR LOWER(region)=LOWER(?))
 ORDER BY sort_order,created_at DESC,id LIMIT 200`,[s.ownerUserId,s.brandId,c.pid,text(a.region,120)]);
  res.json({success:true,materials:rows.filter(m=>id(m.id)&&["image","video"].includes(m.type)).map(m=>({
   id:m.id,title:text(m.title,160),type:m.type,category:text(m.category,60),channel:text(m.channel,40),copy_text:text(m.copy_text,1500),
   product_id:id(m.product_id)?m.product_id:null,program_id:id(m.program_id)?m.program_id:null,
   // No signed/private, raw or arbitrary remote video URLs; preview only explicitly published images that pass the public image validator.
   image_url:m.type==="image"?mediaImage(m.media_url,trustedOrigin):null,media_status:m.type==="video"?"video_unavailable":"image",
  }))});
 }));
 router.get("/products",gate(async(req,res,s,a)=>{
  const c=await context(req,res,s,a);if(!c)return; const cat=await catalog(s,a,c.chosen);
  const guides=await db(`SELECT product_id,generated_at FROM affiliate_product_guides WHERE owner_user_id=? AND brand_id=? AND status='ready' LIMIT 500`,[s.ownerUserId,s.brandId]);
  const g=new Set(guides.map(r=>String(r.product_id)));
  res.json({success:true,store_state:cat.st?"available":"unavailable",products:cat.rows.map(r=>{
   const p=product(r);return {id:p.id,draft_product_id:id(r.source_id)?r.source_id:null,slug:p.slug,name:p.name,description:p.description,category:p.category,
    price_cents:p.price_cents,compare_cents:p.compare_cents,currency:p.currency,image_url:mediaImage(p.images[0],trustedOrigin),availability:p.availability,
    features:p.features,has_guide:!!r.source_id&&g.has(String(r.source_id)),product_url:cat.l.productUrl(p.slug)};
  })});
 }));
 router.get("/products/:id/guide",gate(async(req,res,s,a)=>{
  const c=await context(req,res,s,a);if(!c)return; if(!id(req.params.id))return res.status(404).json({error:"Guia não disponível"});
  const cat=await catalog(s,a,c.chosen);
  const r=cat.rows.find(r=>String(r.id)===req.params.id);
  if(!r?.source_id)return res.status(404).json({error:"Guia não disponível"});
  const rows=await db(`SELECT structure_json,generated_at FROM affiliate_product_guides WHERE owner_user_id=? AND brand_id=? AND product_id=? AND status='ready' LIMIT 2`,[s.ownerUserId,s.brandId,r.source_id]);
  if(rows.length!==1)return res.status(404).json({error:"Guia não disponível"});
  res.json({success:true,guide:guideProjection(rows[0].structure_json),generated_at:rows[0].generated_at});
 }));
 router.get("/qr",gate(async(req,res,s,a)=>{
  const c=await context(req,res,s,a);if(!c)return;
  const kind=req.query.kind;
  let url:string|null=null;
  if(kind==="catalog"||kind==="short"){const st=await store(s);const l=linkContext(st,a,c.chosen);url=kind==="catalog"?l.catalog_url:l.short_url;}
  else if(kind==="product"&&id(req.query.product_id)){const cat=await catalog(s,a,c.chosen);const p=cat.rows.find(r=>String(r.id)===req.query.product_id);if(p)url=cat.l.productUrl(p.slug);}
  if(c.chosen||kind==="short"||!url||url.length>500)return res.status(404).json({error:"Destino não disponível"});
  // Local bundled QR encoder; no request to a QR service or storage.
  const m=QRCode.create(url,{errorCorrectionLevel:"M"}).modules;
  const matrix=Array.from({length:m.size},(_,y)=>Array.from({length:m.size},(_,x)=>m.get(y,x)?1:0).join(""));
  res.json({success:true,url,matrix});
 }));
 router.get("/analytics",gate(async(req,res,s,a)=>{
  const c=await context(req,res,s,a);if(!c)return;
  const days=Number(req.query.days??30);if(![7,30,90].includes(days))return res.status(400).json({error:"Período inválido"});
  const where="owner_user_id=? AND brand_id=? AND affiliate_id=? AND created_at>=CURRENT_TIMESTAMP-(? * INTERVAL '1 day')"+(c.pid?" AND program_id=?":"");
  const params=[s.ownerUserId,s.brandId,a.id,days,...(c.pid?[c.pid]:[])];
  const clicks=await db(`SELECT COUNT(*) AS total FROM affiliate_clicks WHERE ${where}`,params);
  const sales=await db(`SELECT COUNT(*) AS total FROM affiliate_sales WHERE ${where}`,params);
  const series=await db(`SELECT created_at::date::text AS day,COUNT(*) AS clicks FROM affiliate_clicks WHERE ${where} GROUP BY created_at::date ORDER BY created_at::date LIMIT 91`,params);
  const byType=await db(`SELECT COALESCE(link_type,'catalog') AS link_type,COUNT(*) AS clicks FROM affiliate_clicks WHERE ${where} GROUP BY link_type ORDER BY COUNT(*) DESC LIMIT 10`,params);
  const count=safeNum(clicks[0]?.total),conversions=safeNum(sales[0]?.total);
  if(count===null||conversions===null)return res.status(503).json({error:"Consolidação não disponível"});
  // Sales rows are attributed records, not confirmed/net paid revenue or payable commission.
  res.json({success:true,period_days:days,clicks_period:count,attributed_sales:conversions,
    conversion_rate:count>0?conversions/count:null,series:series.map(r=>({day:text(r.day,10),clicks:safeNum(r.clicks)})),
    by_type:byType.filter(r=>["catalog","product","short","coupon"].includes(r.link_type)).map(r=>({link_type:r.link_type,clicks:safeNum(r.clicks)}))});
 }));
 return router;
}
