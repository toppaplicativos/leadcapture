import {query} from "../config/database";
import {offerCatalogService,type Collection} from "./offerCatalog";

/** Read only: no synchronizeStoreProductsFromCatalog, schema creation, cache or private draft media. */
export const validSlug=(v:unknown):v is string=>typeof v==="string"&&/^[a-z0-9](?:[a-z0-9-]{0,138}[a-z0-9])?$/.test(v);
const object=(v:any):Record<string,any>=>{try{if(typeof v==="string")v=JSON.parse(v);return v&&typeof v==="object"&&!Array.isArray(v)?v:{};}catch{return {};}};
const array=(v:any):any[]=>{try{if(typeof v==="string")v=JSON.parse(v);return Array.isArray(v)?v:[];}catch{return [];}};
const str=(v:any,n=300)=>typeof v==="string"?v.trim().slice(0,n):"";
const amount=(v:any)=>v==null||v===""||!Number.isFinite(Number(v))||Number(v)<0||Number(v)>999999999?null:Math.round(Number(v)*100);
const color=(v:any)=>/^#[0-9a-f]{6}$/i.test(String(v))?String(v):null;
// The public projection is explicitly limited to remote public image URLs and legacy public uploads.
export function publicImage(v:any):string|null{
 if(typeof v!=="string"||v.length>2048||/[\\\s]/.test(v))return null;
 if(/^\/api\/storefront-native\/public\/brand-assets\/[a-f0-9-]{36}$/.test(v))return v;
 if(/^\/uploads\/[a-zA-Z0-9_./%-]+\.(?:png|jpe?g|webp|gif|avif)$/i.test(v)&&!v.includes("..")&&!/%(?:2e|2f|5c)/i.test(v)&&!/(?:private|draft|token|signed|auth)/i.test(v))return v;
 try{const u=new URL(v);if(u.protocol==="https:"&&!u.username&&!u.password&&!u.hash&&!u.search&&!/localhost|\.local$|^127\.|^10\.|^192\.168\.|^169\.254\.|^172\.(?:1[6-9]|2\d|3[01])\.|^\[|^0\./i.test(u.hostname)&&!/(?:private|draft|token|signed|auth)/i.test(u.pathname))return u.href;}catch{}
 return null;
}
// Compatibility is restricted to the known historical, already-public fields.
function legacyImageList(v:any):any[]{
 let list:any=v;
 if(typeof list==="string"){
  try{list=JSON.parse(list)}catch{list=v.trim().startsWith("[")||v.trim().startsWith("{")?[]:v.split(",");}
 }
 if(!Array.isArray(list))return [];
 return list.slice(0,24).map(x=>typeof x==="string"?x.trim():str(object(x).url||object(x).src,2048));
}
function projectedBrandImage(b:Record<string,any>,row:any,t:Record<string,any>,field:string,legacyBrand:string|null,legacyTheme:string){
 // The native editor writes explicit null to brand_json and theme_json on removal.
 // Do not resurrect stale aliases in that case or when a configured value is unsafe.
 if(Object.hasOwn(b,field))return publicImage(b[field]);
 if(row[field]!=null&&row[field]!=="")return publicImage(row[field]);
 if(Object.hasOwn(t,field))return publicImage(t[field]);
 if(legacyBrand&&Object.hasOwn(b,legacyBrand))return publicImage(b[legacyBrand]);
 return publicImage(t[legacyTheme]);
}
export function publicBrandImages(r:any){
 const b=object(r.brand_json),t=object(r.theme_json);
 return {logo:projectedBrandImage(b,r,t,"logo_url",null,"logo"),cover:projectedBrandImage(b,r,t,"cover_image","cover_image_url","hero_image")};
}
export const storeSql=`SELECT s.id,s.slug,s.name,s.brand_json,s.theme_json,b.name AS brand_name,b.logo_url,b.cover_image,b.slogan,b.primary_color,
 s.owner_user_id,s.brand_id,to_jsonb(s)->'settings_json' AS settings_json
 FROM storefront_stores s JOIN brand_units b ON b.id=s.brand_id AND b.user_id=s.owner_user_id AND b.status='active'
 WHERE s.status='active' AND (s.slug=? OR EXISTS(SELECT 1 FROM storefront_slug_aliases a WHERE a.store_id=s.id AND a.slug=?))
 LIMIT 2`;
export const listingSql=`SELECT l.id,l.slug,l.name,l.description,l.price,l.compare_at_price,l.currency,l.images_json,l.variants_json,l.metadata_json,
 c.name AS category_name,c.id AS category_id,p.id AS source_id,p.type AS source_type,p.cta_type AS source_cta,p.stock_quantity AS source_stock,p.stock_status AS source_stock_status,p.stock_threshold_low AS source_min,p.metadata_json AS source_metadata,
 EXISTS(SELECT 1 FROM product_variants v WHERE v.product_id=p.id AND v.is_active=TRUE) AS has_variants,
 i.inv_count,i.foreign_inv,i.current_qty,i.reserved_qty,i.available_qty,i.min_qty,
 m.mirror_count,m.foreign_mirror,m.mirror_qty,r.reserved_sum,r.invalid_reservations,
 p.price AS source_price,p.promo_price AS source_promo
 FROM storefront_products l JOIN storefront_stores s ON s.id=l.store_id
 LEFT JOIN products p ON p.id=COALESCE(NULLIF(l.metadata_json->>'source_product_id',''),NULLIF(l.metadata_json->>'source_product_id_legacy',''),NULLIF(l.metadata_json->>'commerce_product_id','')) AND p.user_id=s.owner_user_id AND p.brand_id=s.brand_id AND p.active=TRUE AND COALESCE(p.metadata_json->>'is_draft','false')<>'true'
 LEFT JOIN categories c ON c.id=l.category AND c.user_id=s.owner_user_id AND c.brand_id=s.brand_id
 LEFT JOIN LATERAL (SELECT COUNT(*) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS inv_count,
 COUNT(*) FILTER(WHERE i.user_id IS DISTINCT FROM p.user_id OR i.brand_id IS DISTINCT FROM p.brand_id) AS foreign_inv,
 MIN(i.stock_current) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS current_qty,
 MIN(i.stock_reserved) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS reserved_qty,
 MIN(i.stock_available) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS available_qty,
 MIN(i.stock_min) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS min_qty
 FROM inventory i WHERE i.product_id=p.id) i ON TRUE
 LEFT JOIN LATERAL (SELECT COUNT(*) FILTER(WHERE m.user_id=p.user_id AND m.brand_id=p.brand_id) AS mirror_count,
 COUNT(*) FILTER(WHERE m.user_id IS DISTINCT FROM p.user_id OR m.brand_id IS DISTINCT FROM p.brand_id) AS foreign_mirror,
 MIN(m.estoque) FILTER(WHERE m.user_id=p.user_id AND m.brand_id=p.brand_id) AS mirror_qty
 FROM commerce_products m WHERE m.id=p.id) m ON TRUE
 LEFT JOIN LATERAL (SELECT COALESCE(SUM(r.quantity) FILTER(WHERE r.user_id=p.user_id AND r.brand_id=p.brand_id),0) AS reserved_sum,
 COUNT(*) FILTER(WHERE r.user_id IS DISTINCT FROM p.user_id OR r.brand_id IS DISTINCT FROM p.brand_id OR r.quantity IS NULL OR r.quantity<=0 OR o.id IS NULL) AS invalid_reservations
 FROM stock_reservations r LEFT JOIN commerce_orders o ON o.id=r.order_id AND o.user_id=r.user_id AND o.brand_id=r.brand_id WHERE r.product_id=p.id AND r.status='active') r ON TRUE
 WHERE l.store_id=? AND s.owner_user_id=? AND s.brand_id=? AND s.status='active' AND l.is_active=TRUE
 AND EXISTS(SELECT 1 FROM brand_units b WHERE b.id=s.brand_id AND b.user_id=s.owner_user_id AND b.status='active')
 AND COALESCE(l.metadata_json->>'is_draft','false')<>'true'
 AND (COALESCE(l.metadata_json->>'source','')<>'products_catalog' OR p.id IS NOT NULL)
 AND (COALESCE(l.metadata_json->>'source_product_id','')='' AND COALESCE(l.metadata_json->>'source_product_id_legacy','')='' AND COALESCE(l.metadata_json->>'commerce_product_id','')='' OR p.id IS NOT NULL)
 AND (COALESCE(l.metadata_json->>'source_brand_id','')='' OR l.metadata_json->>'source_brand_id'=s.brand_id)
 AND (COALESCE(l.metadata_json->>'source_product_id','')='' OR l.metadata_json->>'source_product_id'=p.id)
 AND (COALESCE(l.metadata_json->>'source_product_id_legacy','')='' OR l.metadata_json->>'source_product_id_legacy'=p.id)
 AND (COALESCE(l.metadata_json->>'commerce_product_id','')='' OR l.metadata_json->>'commerce_product_id'=p.id)
 AND (p.id IS NULL OR NOT EXISTS(SELECT 1 FROM storefront_products x WHERE x.store_id=l.store_id AND x.id<>l.id AND x.is_active=TRUE AND p.id IN (x.metadata_json->>'source_product_id',x.metadata_json->>'source_product_id_legacy',x.metadata_json->>'commerce_product_id')))
 ORDER BY l.position,l.id LIMIT 501`;
export function product(r:any){
 const m=object(r.metadata_json),source=object(r.source_metadata);
 const gallery=Object.hasOwn(m,"gallery_images")?array(m.gallery_images):array(m.galleryImages);
 const images=[...new Set([...legacyImageList(r.images_json),...gallery.slice(0,24),...array(object(m.media).gallery).slice(0,24)].map(publicImage).filter(Boolean))].slice(0,8);
 const type=str(r.source_type||m.offer_type||"product",40),cta=str(r.source_cta||m.cta_type||"buy",40);
 const currency=["BRL","EUR","USD"].includes(r.currency)?r.currency:null;
 const price=amount(r.price),compare=amount(r.compare_at_price);
 const mode=str(source.availability_mode||m.availability_mode,40);
 const empty=r.source_stock_status==="out_of_stock"||m.stock_status==="out_of_stock"||mode==="sold_out_visible";
 const special=!["physical","physical_product"].includes(type)||cta!=="buy"||r.has_variants===true||array(r.variants_json).length>0||object(m.configurator).enabled===true||array(m.bundle_items).length>0||object(m.volume_pricing).enabled===true||object(source.volume_pricing).enabled===true||Object.keys(object(m.currency_prices)).length>0||!!mode&&mode!=="standard";
 const regular=amount(r.source_price),promo=amount(r.source_promo);
 const canonicalPrice=promo!==null&&promo>0&&regular!==null&&promo<regular?promo:regular;
 // Only an exact reconciliation can establish an observed availability. No physical stock promise or reservation.
 const integer=(v:any)=>v!=null&&v!==""&&Number.isSafeInteger(Number(v))&&Number(v)>=0;
 const consistent=!!r.source_id&&Number(r.inv_count)===1&&Number(r.foreign_inv)===0&&Number(r.foreign_mirror)===0&&Number(r.invalid_reservations)===0&&[r.current_qty,r.reserved_qty,r.available_qty,r.min_qty,r.source_stock,r.source_min,r.reserved_sum].every(integer)&&Number(r.current_qty)-Number(r.reserved_qty)===Number(r.available_qty)&&Number(r.available_qty)===Number(r.source_stock)&&Number(r.min_qty)===Number(r.source_min)&&Number(r.reserved_sum)===Number(r.reserved_qty)&&(Number(r.mirror_count)===0||Number(r.mirror_count)===1&&integer(r.mirror_qty)&&Number(r.mirror_qty)===Number(r.available_qty));
 const soldOut=empty||consistent&&Number(r.available_qty)===0;
 const listable=consistent&&!soldOut&&!special&&currency==="BRL"&&price!==null&&price>0&&price===canonicalPrice&&Number(r.available_qty)>0;
 const purchase_limit=listable?Math.min(20,Number(r.available_qty)):0;
 return {id:String(r.id),slug:r.slug,name:str(r.name,180),subtitle:str(m.subtitle,255),description:str(r.description,5000),category:str(r.category_name,120)||"Produtos",type,cta,price_cents:price,compare_cents:compare!==null&&price!==null&&compare>price?compare:null,currency,images,features:array(m.features).filter(x=>typeof x==="string").slice(0,8).map(x=>str(x,180)),availability:mode==="coming_soon"?"coming_soon":soldOut?"unavailable":listable?"observed":"confirm",cart_eligible:listable,purchase_limit};
}
// Shared public projection for native catalog and HTML/PWA identity. No
// credential, owner id, raw settings, unpublished media or private data leaks.
export function publicStore(r:any){
 const b=object(r.brand_json),t=object(r.theme_json),settings=object(r.settings_json),marketing=object(settings.marketing),
  announcement=object(marketing.announcement_bar),categories=object(object(settings.design).categories_carousel),pwa=object(marketing.pwa_install||settings.pwa_install);
 return {id:String(r.id),slug:r.slug,name:str(r.name||r.brand_name,180),description:str(b.description||b.slogan||r.slogan,500),
  ...publicBrandImages(r),primary:color(b.primary_color||r.primary_color||t.primary_color),
  open:b.status!=="fechado",announcement:announcement.enabled===true?str(announcement.text,160):"",
  category_carousel:categories.enabled!==false,category_shape:["circle","round","rounded","square"].includes(categories.shape)?categories.shape:"rounded",
  pwa_enabled:pwa.enabled!==false,pwa_title:str(pwa.title,80),pwa_subtitle:str(pwa.subtitle,240)};
}
export type PublicStoreIdentity=ReturnType<typeof publicStore>;
export type PublicProductIdentity=ReturnType<typeof product>;
export class NativeStorefront {
 constructor(private many=query){}
 async identity(slug:string,productSlug?:string){
  if(!validSlug(slug)||productSlug!==undefined&&!validSlug(productSlug))return null;
  const stores=await this.many<any[]>(storeSql,[slug,slug]);
  if(stores.length!==1||!validSlug(stores[0].slug))return null;
  const row=stores[0],store=publicStore(row);
  if(!store.name)return null;
  if(productSlug===undefined)return {store,product:null};
  // Same exact listing visibility/scope as the catalog, with a bounded slug predicate.
  const sql=listingSql.replace(" ORDER BY l.position,l.id LIMIT 501"," AND l.slug=? ORDER BY l.position,l.id LIMIT 2");
  const rows=await this.many<any[]>(sql,[row.id,row.owner_user_id,row.brand_id,productSlug]);
  if(rows.length!==1||!str(rows[0].name))return null;
  return {store,product:product(rows[0])};
 }
 async catalog(slug:string){
  if(!validSlug(slug))return null;
  const stores=await this.many<any[]>(storeSql,[slug,slug]);
  if(stores.length!==1)return null;
  const s=stores[0];
  const rows=await this.many<any[]>(listingSql,[s.id,s.owner_user_id,s.brand_id]);
  const visible=rows.slice(0,500).filter(r=>validSlug(r.slug)&&str(r.name));
  const products=visible.map(product);
  let collections:any[]=[],collections_state="available";
  try{
   const entries=await this.many<any[]>(`SELECT id,slug,name,description,type,product_ids,filter_rules,image_url FROM collections WHERE user_id=? AND brand_id=? AND is_active=TRUE ORDER BY position,id LIMIT 60`,[s.owner_user_id,s.brand_id]);
   collections=entries.filter(c=>validSlug(c.slug)&&str(c.name)&&["manual","auto"].includes(c.type)).map(c=>{
    const collection={...c,product_ids:array(c.product_ids).map(String),filter_rules:object(c.filter_rules)} as Collection;
    const selected=c.type==="manual"? visible.filter(r=>r.source_id&&collection.product_ids.includes(String(r.source_id))).map(r=>String(r.id)):offerCatalogService.resolveProductIds(collection,visible.map((r,i)=>({id:String(r.id),price:(products[i].price_cents??0)/100,category:r.category_id||undefined,type:products[i].type,cta_type:products[i].cta})));
    return {id:String(c.id),slug:c.slug,name:str(c.name,180),description:str(c.description,400),image:publicImage(c.image_url),product_ids:selected};
   }).filter(c=>c.product_ids.length>0);
  }catch{collections_state="unavailable";}
  return {store:publicStore(s),products,collections,collections_state,truncated:rows.length>500};
 }
}
