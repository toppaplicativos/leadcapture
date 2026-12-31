import {createHash,randomUUID} from "crypto";
import {getPool,query,queryOne} from "../config/database";
import {parsePresentation, unitVolume, normalizeDraftPhoto, normalizeType, draftTypes, PreparedImage} from "./nativeCatalogPresentation";
import type {OrderScope} from "./nativeOrders";
export class CatalogError extends Error {constructor(public code:string,public status=400){super(code);}}
const fail=(c:string,s=400):never=>{throw new CatalogError(c,s);};
const hash=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const key=(s:OrderScope)=>{if(!s.userId||!s.brandId)fail("brand_scope_required",403);return [s.userId,s.brandId];};
const id=(v:unknown):v is string=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const operation=(v:unknown):v is string=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
export const offerTypes=["physical","physical_product","digital_product","service","vehicle","real_estate","subscription","consortium","food","custom_quote","appointment","course","event","bundle"];
export function catalogFilters(q:Record<string,unknown>){
 const str=(k:string,f="")=>{const v=q[k]??f;if(typeof v!=="string")fail("invalid_filter");return String(v).trim();};
 const search=str("q"),status=str("status"),type=str("type"),category=str("category"),page=Number(str("page","1"));
 if(search.length>100||status&&!["active","draft","inactive"].includes(status)||type&&!offerTypes.includes(type)||category&&!id(category)||!Number.isInteger(page)||page<1||page>10000)fail("invalid_filter");
 return {search,status,type,category,page};
}
const fields=`p.id,p.name,p.category AS category_id,c.name AS category_name,
 p.type,p.unit,ROUND(p.price*100)::bigint AS price_cents,ROUND(p.promo_price*100)::bigint AS promo_cents,
 p.stock_quantity,p.stock_threshold_low,p.stock_status,p.active,CASE WHEN length(p.image_url)<=2048 THEN p.image_url END AS image_url,p.updated_at,
 CASE WHEN p.active THEN 'active' WHEN p.metadata_json->>'is_draft'='true' THEN 'draft' ELSE 'inactive' END AS status,
 (SELECT COUNT(*)::int FROM product_variants v WHERE v.product_id=p.id) AS variant_count,
 COALESCE(p.metadata_json->>'availability_mode','') AS availability_mode`;
const from=`FROM products p LEFT JOIN categories c ON c.id=p.category AND c.user_id=p.user_id AND c.brand_id=p.brand_id WHERE p.user_id=? AND p.brand_id=?`;
const revision=(p:any)=>hash(p);
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
const links=`SELECT EXISTS(SELECT 1 FROM commerce_products WHERE id=?) OR EXISTS(SELECT 1 FROM inventory WHERE product_id=?)
 OR EXISTS(SELECT 1 FROM storefront_products WHERE id=? OR metadata_json->>'source_product_id'=?)
 OR EXISTS(SELECT 1 FROM product_variants WHERE product_id=?)
 OR EXISTS(SELECT 1 FROM price_table_items WHERE product_id=?)
 OR EXISTS(SELECT 1 FROM product_relations WHERE product_id=? OR related_product_id=?) AS linked`;
function draftInput(raw:any){
 if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!["name","description","category_id","price_cents","promo_cents","unit","presentation"].includes(k)))fail("invalid_input");
 const str=(x:any,max:number,required=false)=>{if(typeof x!=="string"||x.trim().length>max||required&&!x.trim())fail("invalid_input");return x.trim();};
 const name=str(raw.name,180,true),description=str(raw.description,5000),unit=str(raw.unit,40,true),category_id=raw.category_id??null;
 const price_cents=raw.price_cents,promo_cents=raw.promo_cents??null;
 if(category_id!==null&&!id(category_id)||!Number.isSafeInteger(price_cents)||price_cents<0||price_cents>999999999999||promo_cents!==null&&(!Number.isSafeInteger(promo_cents)||promo_cents<=0||promo_cents>=price_cents))fail("invalid_input");
 let presentation;try{presentation=parsePresentation(raw.presentation);if(presentation?.volume)unitVolume(presentation.volume,unit,price_cents,promo_cents);}catch{fail("invalid_presentation");}
 return {name,description,category_id,price_cents,promo_cents,unit,presentation};
}
export class NativeCatalog{
 constructor(private pool=getPool,private one=queryOne,private many=query){}
 async capability(s:OrderScope){try{return (await this.one<any>("SELECT enabled FROM native_catalog_pilot_brands WHERE user_id=? AND brand_id=? AND to_regclass('native_catalog_draft_media') IS NOT NULL",key(s)))?.enabled===true;}catch{return false;}}
 async list(s:OrderScope,f:ReturnType<typeof catalogFilters>){
  const filters:string[]=[],args:any[]=[...key(s)];
  if(f.search){filters.push("(position(lower(?) in lower(name))>0 OR position(lower(?) in lower(COALESCE(category_name,'')))>0 OR position(lower(?) in lower(id))>0)");args.push(f.search,f.search,f.search);}
  if(f.status){filters.push("status=?");args.push(f.status);}
  if(f.type==="physical_product"||f.type==="physical"){filters.push("type IN ('physical','physical_product')");}else if(f.type){filters.push("type=?");args.push(f.type);}
  if(f.category){filters.push("category_id=?");args.push(f.category);}
  const where=filters.length?" WHERE "+filters.join(" AND "):"";
  const result=await this.one<any>(`WITH catalog AS (SELECT ${fields} ${from}), filtered AS (SELECT * FROM catalog${where}),
  page AS (SELECT * FROM filtered ORDER BY name,id LIMIT 24 OFFSET ?)
  SELECT (SELECT COUNT(*)::int FROM catalog) AS catalog_count,(SELECT COUNT(*)::int FROM catalog WHERE status='active') AS active_count,
  (SELECT COUNT(*)::int FROM catalog WHERE status='draft') AS draft_count,
  (SELECT COUNT(*)::int FROM catalog WHERE active AND stock_quantity IS NOT NULL AND stock_quantity<=stock_threshold_low) AS attention_count,
  (SELECT COUNT(*)::int FROM filtered) AS total,
  COALESCE((SELECT jsonb_agg(page ORDER BY name,id) FROM page),'[]'::jsonb) AS products`,[...args,(f.page-1)*24]);
  const categories=await this.many<any[]>("SELECT id,name FROM categories WHERE user_id=? AND brand_id=? ORDER BY name,id LIMIT 500",key(s));
  return {...result,categories,page:f.page,page_size:24,mutation_enabled:await this.capability(s)};
 }
 async detail(s:OrderScope,pid:string){
  if(!id(pid))fail("invalid_id");
  const row=await this.one<any>(`SELECT ${fields},p.description,p.subtitle,p.features,p.cta_type,p.metadata_json,p.configurator_json,p.bundle_items_json,p.service_config_json,p.currency_prices_json,p.seo_json,p.media_json ${from} AND p.id=?`,[...key(s),pid]);
  if(!row)return null;
  const variants=await this.many<any[]>(`SELECT v.id,v.name,v.sku,v.attributes_json,ROUND(v.price*100)::bigint AS price_cents,ROUND(v.promo_price*100)::bigint AS promo_cents,v.stock_quantity,v.is_active FROM product_variants v JOIN products p ON p.id=v.product_id WHERE p.id=? AND p.user_id=? AND p.brand_id=? ORDER BY v.position,v.id LIMIT 100`,[pid,...key(s)]);
  const tables=await this.many<any[]>(`SELECT t.id,t.name,t.active,ROUND(i.custom_price*100)::bigint AS price_cents,ROUND(i.custom_promo_price*100)::bigint AS promo_cents FROM price_table_items i JOIN price_tables t ON t.id=i.price_table_id JOIN products p ON p.id=i.product_id WHERE p.id=? AND p.user_id=? AND p.brand_id=? AND t.user_id=p.user_id AND t.brand_id=p.brand_id ORDER BY t.name,t.id LIMIT 100`,[pid,...key(s)]);
  const metadata=row.metadata_json||{};
  const {metadata_json,configurator_json,bundle_items_json,service_config_json,currency_prices_json,seo_json,media_json,...product}=row;
  let editable=false;
  if(row.status==="draft"&&(["physical","physical_product"].includes(row.type)||(metadata.native_draft_presentation===true&&draftTypes.includes(row.type)))&&row.stock_quantity===null&&(row.category_id===null||row.category_name!=null)&&await this.capability(s)){
   try{editable=(await this.one<any>(links,Array(8).fill(pid)))?.linked===false;}catch{}
  }
  let inventory:any=null,inventory_state="unavailable",store_links:any[]=[],store_state="unavailable";
  try{
   const inv=await this.many<any[]>("SELECT stock_current,stock_reserved,stock_available,stock_min FROM inventory WHERE product_id=? AND user_id=? AND brand_id=? LIMIT 2",[pid,...key(s)]);
   if(inv.length===0)inventory_state=row.stock_quantity===null?"untracked":"review";
   else if(inv.length===1){inventory=inv[0];const {stock_current,stock_reserved,stock_available,stock_min}=inventory;inventory_state=row.stock_quantity!==null&&[stock_current,stock_reserved,stock_available,stock_min].every(x=>Number.isInteger(Number(x))&&Number(x)>=0)&&Number(stock_current)-Number(stock_reserved)===Number(stock_available)&&Number(stock_available)===Number(row.stock_quantity)&&Number(stock_min)===Number(row.stock_threshold_low)?"consistent":"review";}
   else inventory_state="review";
  }catch{}
  try{
   store_links=await this.many<any[]>(`SELECT s.id AS store_id,s.name AS store_name,s.status AS store_status,sp.id AS listing_id,sp.is_active AS listing_active,ROUND(sp.price*100)::bigint AS price_cents,sp.currency
   FROM storefront_products sp JOIN storefront_stores s ON s.id=sp.store_id
   WHERE s.owner_user_id=? AND s.brand_id=? AND (sp.id=? OR sp.metadata_json->>'source_product_id'=?)
   ORDER BY s.name,sp.id LIMIT 100`,[...key(s),pid,pid]);
   store_state="available";
  }catch{}
  // Expose only the known presentation fields, not arbitrary metadata/provider secrets.
  const rawGallery=metadata.gallery_images??metadata.galleryImages??metadata.media?.gallery??metadata.images;
  const gallery=Array.isArray(rawGallery)?Array.from(new Set(rawGallery.filter((x:any)=>typeof x==="string"&&x.length<=2048))).slice(0,12):[];
  // Private media is fetched only with the selected draft's authenticated detail.
  let private_gallery:any[]=[],private_gallery_state="available";
  if(row.status==="draft"){
   try{private_gallery=(await this.many<any[]>(`SELECT id,width,height,encode(payload,'base64') AS base64 FROM native_catalog_draft_media WHERE user_id=? AND brand_id=? AND product_id=? ORDER BY position LIMIT 3`,[...key(s),pid])).map(x=>({...x,base64:String(x.base64).replace(/\s/g,"")}));}catch{private_gallery_state="unavailable";editable=false;}
  }
  const volume=metadata.volume_pricing;
  const nativeVolume=metadata.native_unit_volume===true&&volume?.enabled&&Array.isArray(volume.tiers)&&volume.tiers.length===2?{minimum:Number(volume.tiers[0].up_to)+1,price_cents:Math.round(Number(volume.tiers[1].price_per_measure)*100)}:null;
  return {product,revision:revision(row),variants,price_tables:tables,editable,inventory,inventory_state,store_links,store_state,private_gallery,private_gallery_state,presentation:{seo:{meta_title:typeof seo_json?.meta_title==="string"?seo_json.meta_title:"",meta_description:typeof seo_json?.meta_description==="string"?seo_json.meta_description:""},native_volume:nativeVolume,legacy_volume:!!volume?.enabled&&!nativeVolume},advanced:{configurator:Object.keys(configurator_json||{}).length>0,bundle:Array.isArray(bundle_items_json)&&bundle_items_json.length>0,service:Object.keys(service_config_json||{}).length>0,currencies:Object.keys(currency_prices_json||{}),volume_pricing:!!metadata.volume_pricing,seo:Object.keys(seo_json||{}).length>0,gallery}};
 }
 private async tx<T>(s:OrderScope,fn:(db:Db)=>Promise<T>){
  const db=await this.pool().getConnection();
  try{await db.query("BEGIN");const [r]=await db.query<any[]>("SELECT enabled FROM native_catalog_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",key(s));if(r[0]?.enabled!==true)fail("pilot_disabled",403);const res=await fn(db);await db.query("COMMIT");return res;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async receipt(s:OrderScope,op:string){if(!operation(op))fail("invalid_operation");return (await this.one<any>("SELECT result FROM native_catalog_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...key(s),op]))?.result??null;}
 async retire(s:OrderScope,op:string,confirm:boolean){
  if(!operation(op)||!confirm)fail("invalid_operation");
  return this.tx(s,async db=>{await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":catalog:"+op]);const [r]=await db.query<any[]>("SELECT result FROM native_catalog_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...key(s),op]);if(r.length)return r[0].result;const result={operation_id:op,state:"retired",product_id:null};await db.query("INSERT INTO native_catalog_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES(?,?,?,?,?::jsonb)",[...key(s),op,"retired",JSON.stringify(result)]);return result;});
 }
 private async writePresentation(db:Db,s:OrderScope,pid:string,draft:ReturnType<typeof draftInput>){
  const p=draft.presentation;if(!p)return;
  const meta:Record<string,any>={native_draft_presentation:true};
  if(p.volume!==undefined){meta.native_unit_volume=!!p.volume;meta.volume_pricing=p.volume?unitVolume(p.volume,draft.unit,draft.price_cents,draft.promo_cents):{enabled:false};}
  if(p.images!==undefined){
   const [existing]=await db.query<any[]>(`SELECT id,width,height,encode(payload,'base64') AS base64 FROM native_catalog_draft_media WHERE user_id=? AND brand_id=? AND product_id=? FOR UPDATE`,[...key(s),pid]);
   const next:PreparedImage[]=[];
   for(const x of p.images){
    if("existing_id" in x){const old=existing.find(r=>r.id===x.existing_id);if(!old)fail("media_unavailable",409);next.push({...old,base64:String(old.base64).replace(/\s/g,"")});}
    else{try{next.push(await normalizeDraftPhoto(x.base64));}catch{fail("invalid_media",400);}}
   }
   await db.query("DELETE FROM native_catalog_draft_media WHERE user_id=? AND brand_id=? AND product_id=?",[...key(s),pid]);
   for(const [position,x] of next.entries())await db.query(`INSERT INTO native_catalog_draft_media(user_id,brand_id,product_id,id,position,mime,payload,width,height) VALUES(?,?,?,?,?,'image/webp',decode(?,'base64'),?,?)`,[...key(s),pid,x.id,position,x.base64,x.width,x.height]);
   meta.native_media_revision=hash(next.map(x=>x.id));
  }
  await db.query(`UPDATE products SET subtitle=?,features=?::jsonb,cta_type=?,seo_json=COALESCE(seo_json,'{}'::jsonb)||?::jsonb,metadata_json=COALESCE(metadata_json,'{}'::jsonb)||?::jsonb,updated_at=now() WHERE id=? AND user_id=? AND brand_id=? AND active=FALSE`,[p.subtitle,p.features.length?JSON.stringify(p.features):"[]",p.cta_type,JSON.stringify(p.seo),JSON.stringify(meta),pid,...key(s)]);
 }
 async save(s:OrderScope,raw:any){
  if(!raw||typeof raw!=="object"||Object.keys(raw).some(k=>!["operation_id","product_id","revision","draft","confirm"].includes(k))||!operation(raw.operation_id)||raw.confirm!==true||raw.product_id!=null&&!id(raw.product_id)||raw.product_id!=null&&!/^[a-f0-9]{64}$/.test(raw.revision)||raw.product_id==null&&raw.revision!=null)fail("invalid_input");
  const draft=draftInput(raw.draft),op=raw.operation_id,pid=raw.product_id??randomUUID(),fingerprint=hash({product_id:raw.product_id??null,revision:raw.revision??null,draft});
  return this.tx(s,async db=>{
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":catalog:"+op]);
   const [r]=await db.query<any[]>("SELECT fingerprint,result FROM native_catalog_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...key(s),op]);if(r.length){if(r[0].fingerprint!==fingerprint)fail("operation_conflict",409);return r[0].result;}
   if(draft.category_id){const [c]=await db.query<any[]>("SELECT id FROM categories WHERE id=? AND user_id=? AND brand_id=? FOR SHARE",[draft.category_id,...key(s)]);if(c.length!==1)fail("category_unavailable",409);}
   if(raw.product_id){
    // Lock the product itself. Do not lock the outer-joined category with FOR UPDATE.
    const [p]=await db.query<any[]>(`SELECT ${fields},p.description,p.subtitle,p.features,p.cta_type,p.metadata_json,p.configurator_json,p.bundle_items_json,p.service_config_json,p.currency_prices_json,p.seo_json,p.media_json ${from} AND p.id=? FOR UPDATE OF p`,[...key(s),pid]);
    if(!p.length)fail("product_not_found",404);
    if(revision(p[0])!==raw.revision)fail("revision_conflict",409);
    const [l]=await db.query<any[]>(links,Array(8).fill(pid));
    if(p[0].status!=="draft"||(!["physical","physical_product"].includes(p[0].type)&&!(p[0].metadata_json?.native_draft_presentation===true&&draftTypes.includes(p[0].type)))||p[0].stock_quantity!==null||l[0]?.linked!==false)fail("specialized_product",409);
    if(p[0].metadata_json?.native_draft_presentation===true&&!draft.presentation)fail("specialized_product",409);
    if(draft.presentation&&normalizeType(p[0].type)!==draft.presentation.type)fail("specialized_product",409);
    if(p[0].metadata_json?.volume_pricing?.enabled&&p[0].metadata_json?.native_unit_volume!==true&&(draft.unit!==p[0].unit||draft.price_cents!==Number(p[0].price_cents)||(draft.promo_cents??null)!==(p[0].promo_cents==null?null:Number(p[0].promo_cents))))fail("specialized_product",409);
    if(p[0].metadata_json?.native_unit_volume===true&&draft.presentation?.volume===undefined)fail("invalid_presentation",409);
    if(draft.presentation?.volume!==undefined&&p[0].metadata_json?.volume_pricing?.enabled&&p[0].metadata_json?.native_unit_volume!==true)fail("specialized_product",409);
    await this.writePresentation(db,s,pid,draft);
    await db.query(`UPDATE products SET name=?,description=?,category=?,price=?::numeric/100,promo_price=?::numeric/100,unit=?,updated_at=now(),
     metadata_json=COALESCE(metadata_json,'{}'::jsonb)||?::jsonb WHERE id=? AND user_id=? AND brand_id=? AND active=FALSE`,
     [draft.name,draft.description,draft.category_id,draft.price_cents,draft.promo_cents,draft.unit,JSON.stringify({is_draft:true,missing_fields:draft.category_id?[]:["category"],draft_saved_at:new Date().toISOString()}),pid,...key(s)]);
   }else{
    await db.query(`INSERT INTO products(id,user_id,brand_id,name,description,category,price,promo_price,unit,type,cta_type,active,stock_quantity,stock_status,metadata_json,created_at,updated_at)
    VALUES(?,?,?,?,?,?,?::numeric/100,?::numeric/100,?,?,?,FALSE,NULL,'unlimited',?::jsonb,now(),now())`,[pid,...key(s),draft.name,draft.description,draft.category_id,draft.price_cents,draft.promo_cents,draft.unit,draft.presentation?.type??"physical_product",draft.presentation?.cta_type??"buy",JSON.stringify({is_draft:true,missing_fields:draft.category_id?[]:["category"],draft_saved_at:new Date().toISOString()})]);
    await this.writePresentation(db,s,pid,draft);
   }
   const result={operation_id:op,state:"saved",product_id:pid};
   await db.query("INSERT INTO native_catalog_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES(?,?,?,?,?::jsonb)",[...key(s),op,fingerprint,JSON.stringify(result)]);return result;
  });
 }
}
