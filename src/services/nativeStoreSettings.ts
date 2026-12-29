import {createHash,randomUUID} from "crypto";
import {getPool} from "../config/database";
import {normalizeDraftPhoto} from "./nativeCatalogPresentation";
import {publicImage} from "./nativeStorefront";
import type {OrderScope} from "./nativeOrders";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class StoreSettingsError extends Error {constructor(public code:string,public status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new StoreSettingsError(code,status);};
const digest=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const ident=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const op=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const rev=(v:any)=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const obj=(v:any):Record<string,any>=>{if(typeof v==="string")v=JSON.parse(v);return v&&typeof v==="object"&&!Array.isArray(v)?v:{};};
const str=(v:any,max=500)=>typeof v==="string"?v.slice(0,max):"";
const safe=(v:any,max:number,min=0)=>{if(typeof v!=="string"||v.trim().length<min||v.trim().length>max||/[\x00-\x1f\x7f]/.test(v))fail("invalid_field");return v.trim();};
const bool=(v:any)=>v===true||v===1||v==="1"||v==="true";
const hex=(v:any,fallback:string)=>typeof v==="string"&&/^#[0-9a-fA-F]{6}$/.test(v)?v.toUpperCase():fallback;
const only=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");};
const methodNames=["pix","card","boleto","wallet"] as const;
type Method=typeof methodNames[number];
const account=(s:OrderScope)=>{if(!ident(s.userId)||!ident(s.brandId)||s.userId.length+s.brandId.length+2>120)fail("invalid_scope");return s.userId+"::"+s.brandId;};
const brandWhere=[ "userId","brandId"] as const;
const args=(s:OrderScope)=>brandWhere.map(k=>s[k]);
const nowString=(v:any)=>v==null?"":String(v);
const storeQuery=`SELECT s.id,s.slug,s.name,s.status,s.brand_json,s.theme_json,s.settings_json,s.updated_at,
 b.name AS brand_name,b.slogan,b.logo_url,b.cover_image,b.primary_color,b.secondary_color,b.whatsapp_phone,b.updated_at AS brand_updated_at
 FROM storefront_stores s JOIN brand_units b ON b.id=s.brand_id AND b.user_id=s.owner_user_id
 WHERE s.owner_user_id=? AND s.brand_id=? AND b.status='active' AND s.status IN ('active','draft')`;
const methodAllowed=(r:any,t:Method)=>r?bool(r["allow_"+t]):t==="pix"||t==="card";
function identity(row:any){
 const b=obj(row.brand_json),t=obj(row.theme_json);
 return {brand_name:str(row.brand_name,120),store_name:str(row.name,180),slogan:str(row.slogan||b.slogan,255),description:str(b.description,500),
 logo_url:publicImage(b.logo_url||row.logo_url||t.logo_url)||"",cover_image:publicImage(b.cover_image||row.cover_image||t.cover_image)||"",
 primary_color:hex(b.primary_color||row.primary_color||t.primary_color,"#111827"),secondary_color:hex(b.secondary_color||row.secondary_color||t.secondary_color,"#3B82F6"),
 whatsapp_phone:str(row.whatsapp_phone||b.whatsapp_phone,40)};
}
function preferences(row:any){
 const b=obj(row.brand_json),settings=obj(row.settings_json),checkout=obj(settings.checkout),marketing=obj(settings.marketing),announcement=obj(marketing.announcement_bar),pwa=obj(marketing.pwa_install||settings.pwa_install),design=obj(settings.design),cat=obj(design.categories_carousel);
 return {open:b.status!=="fechado",collect_email:checkout.collect_email===true,collect_address:checkout.collect_address!==false,announcement_enabled:announcement.enabled===true,announcement_text:str(announcement.text,160),pwa_enabled:pwa.enabled!==false,pwa_title:str(pwa.title,80),pwa_subtitle:str(pwa.subtitle,240),category_carousel:cat.enabled!==false,category_shape:["round","circle","rounded","square"].includes(cat.shape)?cat.shape:"rounded"};
}
const assetPath="/api/storefront-native/public/brand-assets/";
const assetId=(v:any)=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/.test(v);
const keysIdentity=["logo_upload","cover_upload","brand_name","store_name","slogan","description","logo_url","cover_image","primary_color","secondary_color","whatsapp_phone"];
const keysPrefs=["open","collect_email","collect_address","announcement_enabled","announcement_text","pwa_enabled","pwa_title","pwa_subtitle","category_carousel","category_shape"];
function parsePatch(kind:"identity"|"preferences",value:any){
 only(value,kind==="identity"?keysIdentity:keysPrefs);if(!Object.keys(value).length)fail("invalid_input");
 const patch:Record<string,any>={};
 for(const [k,v] of Object.entries(value)){
  if(["logo_upload","cover_upload"].includes(k)){if(typeof v!=="string"||v.length>2097152||v.length<8||v.length%4!==0||!/^[A-Za-z0-9+/]+={0,2}$/.test(v))fail("invalid_image");patch[k]=v;}
  else if(["brand_name","store_name"].includes(k))patch[k]=safe(v,k==="brand_name"?120:180,1);
  else if(["logo_url","cover_image"].includes(k)){const x=safe(v,2048);if(x&&!publicImage(x))fail("invalid_image");patch[k]=x;}
  else if(["primary_color","secondary_color"].includes(k)){if(typeof v!=="string"||!/^#[0-9a-fA-F]{6}$/.test(v))fail("invalid_color");patch[k]=String(v).toUpperCase();}
  else if(k==="whatsapp_phone"){const x=safe(v,40);if(x&&!/^\+?[0-9() .-]+$/.test(x))fail("invalid_phone");const digits=x.replace(/\D/g,"");if(digits&&!/^\d{10,15}$/.test(digits))fail("invalid_phone");patch[k]=digits;}
  else if(k==="category_shape"){if(!["round","circle","rounded","square"].includes(String(v)))fail("invalid_field");patch[k]=v;}
  else if(["open","collect_email","collect_address","announcement_enabled","pwa_enabled","category_carousel"].includes(k)){if(typeof v!=="boolean")fail("invalid_field");patch[k]=v;}
  else patch[k]=safe(v,k==="description"?500:k==="slogan"?255:k==="pwa_title"?80:k==="pwa_subtitle"?240:160);
 }
 if(patch.logo_upload!==undefined&&patch.logo_url!==undefined||patch.cover_upload!==undefined&&patch.cover_image!==undefined)fail("invalid_image");
 return patch;
}
export class NativeStoreSettings {
 constructor(private pool=getPool){}
 private async transaction<T>(fn:(db:Db)=>Promise<T>):Promise<T>{
  const db=await this.pool().getConnection();try{await db.query("BEGIN");const value=await fn(db);await db.query("COMMIT");return value;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async gate(db:Db,s:OrderScope,lock=false){
  if(process.env.NATIVE_STORE_SETTINGS_ENABLED!=="true")return false;
  const [table]=await db.query<any[]>("SELECT to_regclass('native_store_settings_pilot_brands') AS present");
  if(!table[0]?.present)return false;
  const [rows]=await db.query<any[]>("SELECT enabled FROM native_store_settings_pilot_brands WHERE user_id=? AND brand_id=?"+(lock?" FOR SHARE":""),args(s));
  return rows.length===1&&rows[0].enabled===true;
 }
 private async brand(db:Db,s:OrderScope,lock=false){
  const [rows]=await db.query<any[]>("SELECT id,name FROM brand_units WHERE user_id=? AND id=? AND status='active'"+(lock?" FOR UPDATE":""),args(s));
  if(rows.length!==1)fail("brand_not_found",404);return rows[0];
 }
 async list(s:OrderScope){return this.transaction(async db=>{
  const brand=await this.brand(db,s);
  const [rows]=await db.query<any[]>(storeQuery+" ORDER BY s.name,s.id LIMIT 100",args(s));
  return {brand_name:brand.name,stores:rows.map(r=>({id:r.id,name:r.name,slug:r.slug,status:r.status})),mutation_enabled:await this.gate(db,s)};
 });}
 private async row(db:Db,s:OrderScope,id:string,lock=false){
  if(!ident(id))fail("invalid_store");
  const [rows]=await db.query<any[]>(storeQuery+" AND s.id=?"+(lock?" FOR UPDATE OF s,b":""),[...args(s),id]);
  if(rows.length!==1)fail("store_not_found",404);return rows[0];
 }
 private view(row:any,enabled:boolean){
  const a=identity(row),p=preferences(row);
  return {store_id:row.id,slug:row.slug,status:row.status,identity:a,preferences:p,
   identity_revision:digest([row.id,a,nowString(row.updated_at),nowString(row.brand_updated_at)]),
   preferences_revision:digest([row.id,p,nowString(row.updated_at)]),mutation_enabled:enabled};
 }
 async detail(s:OrderScope,id:string){return this.transaction(async db=>this.view(await this.row(db,s,id),await this.gate(db,s)));}
 private async receipt(db:Db,s:OrderScope,operation:string,fingerprint:string,section:string){
  await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":store-settings:"+operation]);
  const [rows]=await db.query<any[]>("SELECT fingerprint,section FROM native_store_settings_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...args(s),operation]);
  if(rows.length&& (rows[0].fingerprint!==fingerprint||rows[0].section!==section))fail("operation_conflict",409);
  return rows.length>0;
 }
 private async remember(db:Db,s:OrderScope,operation:string,fingerprint:string,section:string){
  await db.query("INSERT INTO native_store_settings_receipts(user_id,brand_id,operation_id,fingerprint,section) VALUES (?,?,?,?,?)",[...args(s),operation,fingerprint,section]);
 }
 async saveStore(s:OrderScope,id:string,kind:"identity"|"preferences",body:any){
  only(body,["operation_id","revision","patch","confirm"]);if(!op(body.operation_id)||!rev(body.revision)||body.confirm!==true)fail("confirmation_required");
  const patch=parsePatch(kind,body.patch),fingerprint=digest([id,kind,body.revision,patch]);
  return this.transaction(async db=>{
   if(!await this.gate(db,s,true))fail("pilot_disabled",403);
   const exists=await this.receipt(db,s,body.operation_id,fingerprint,kind);
   const row=await this.row(db,s,id,true),v=this.view(row,true);
   if(exists)return {...v,replayed:true};
   if(v[kind==="identity"?"identity_revision":"preferences_revision"]!==body.revision)fail("revision_conflict",409);
   const b=obj(row.brand_json),t=obj(row.theme_json),settings=obj(row.settings_json);
   if(b.id!=null&&b.id!==s.brandId)fail("brand_reconciliation_required",409);
   if(kind==="identity"){
    for(const [upload,field] of [["logo_upload","logo_url"],["cover_upload","cover_image"]]){
     if(patch[upload]!==undefined){
      const [count]=await db.query<any[]>("SELECT COUNT(*)::int AS count FROM native_store_brand_images WHERE user_id=? AND brand_id=?",args(s));
      if(Number(count[0]?.count)>=50)fail("asset_limit",409);
      let image;try{image=await normalizeDraftPhoto(patch[upload]);}catch{fail("invalid_image");}
      const asset=image!;
      await db.query("INSERT INTO native_store_brand_images(id,user_id,brand_id,mime,bytes,width,height) VALUES (?,?,?,'image/webp',?,?,?)",[asset.id,...args(s),Buffer.from(asset.base64,"base64"),asset.width,asset.height]);
      patch[field]=assetPath+asset.id;delete patch[upload];
     }
     const url=patch[field];
     if(typeof url==="string"&&url.startsWith(assetPath)){
      const [owned]=await db.query<any[]>("SELECT id FROM native_store_brand_images WHERE id=? AND user_id=? AND brand_id=?",[url.slice(assetPath.length),...args(s)]);
      if(owned.length!==1)fail("invalid_image");
     }
    }
    const brandPatch:Record<string,any>={};
    for(const [k,value] of Object.entries(patch)){
     if(k==="store_name"||k==="description")continue;
     const field=k==="brand_name"?"name":k;
     brandPatch[field]=value||null;
     b[field]=value||null;
     if(["logo_url","cover_image","primary_color","secondary_color"].includes(k))t[k]=value||null;
    }
    if(patch.description!==undefined)b.description=patch.description;
    if(Object.keys(brandPatch).length){
     await db.query("UPDATE brand_units SET "+Object.keys(brandPatch).map(k=>k+"=?").join(",")+",updated_at=NOW() WHERE user_id=? AND id=? AND status='active'",[...Object.values(brandPatch),...args(s)]);
    }
    await db.query("UPDATE storefront_stores SET name=?,brand_json=?,theme_json=?,updated_at=NOW() WHERE owner_user_id=? AND brand_id=? AND id=?",[patch.store_name??row.name,JSON.stringify(b),JSON.stringify(t),...args(s),id]);
   }else{
    if(patch.open!==undefined)b.status=patch.open?"aberto":"fechado";
    const checkout=obj(settings.checkout),marketing=obj(settings.marketing),announcement=obj(marketing.announcement_bar),pwa=obj(marketing.pwa_install||settings.pwa_install),design=obj(settings.design),categories=obj(design.categories_carousel);
    if(patch.collect_email!==undefined)checkout.collect_email=patch.collect_email;
    if(patch.collect_address!==undefined)checkout.collect_address=patch.collect_address;
    if(patch.announcement_enabled!==undefined)announcement.enabled=patch.announcement_enabled;
    if(patch.announcement_text!==undefined)announcement.text=patch.announcement_text;
    if(patch.pwa_enabled!==undefined)pwa.enabled=patch.pwa_enabled;
    if(patch.pwa_title!==undefined)pwa.title=patch.pwa_title;
    if(patch.pwa_subtitle!==undefined)pwa.subtitle=patch.pwa_subtitle;
    if(patch.category_carousel!==undefined)categories.enabled=patch.category_carousel;
    if(patch.category_shape!==undefined)categories.shape=patch.category_shape;
    settings.checkout=checkout;settings.marketing={...marketing,announcement_bar:announcement,pwa_install:pwa};settings.design={...design,categories_carousel:categories};
    await db.query("UPDATE storefront_stores SET brand_json=?,settings_json=?,updated_at=NOW() WHERE owner_user_id=? AND brand_id=? AND id=?",[JSON.stringify(b),JSON.stringify(settings),...args(s),id]);
   }
   await this.remember(db,s,body.operation_id,fingerprint,kind);
   return this.view(await this.row(db,s,id),true);
  });
 }
 private async paymentRows(db:Db,s:OrderScope,lock=false){
  const key=account(s);
  const [tables]=await db.query<any[]>("SELECT to_regclass('payment_settings') AS settings,to_regclass('payment_methods_config') AS methods,to_regclass('payment_gateways') AS gateways,to_regclass('payment_pix_settings') AS pix");
  const ts=tables[0];if(!ts?.settings||!ts?.methods)return {settings:null,methods:[],gateways:[],pix:null,schema:false};
  const [settings]=await db.query<any[]>("SELECT id,default_currency,auto_approve_orders,allow_pix,allow_card,allow_boleto,allow_wallet,updated_at FROM payment_settings WHERE account_id=?"+(lock?" FOR UPDATE":""),[key]);
  const [methods]=await db.query<any[]>("SELECT method_type,enabled,max_installments,min_installment_value,interest_type,interest_percentage,fee_fixed,fee_percentage,updated_at FROM payment_methods_config WHERE account_id=? ORDER BY method_type"+(lock?" FOR UPDATE":""),[key]);
  if(settings.length>1||new Set(methods.map(m=>m.method_type)).size!==methods.length)fail("payment_reconciliation_required",409);
  const [gateways]=ts.gateways?await db.query<any[]>("SELECT gateway_name,environment,active FROM payment_gateways WHERE account_id=? ORDER BY gateway_priority LIMIT 30",[key]):[[]];
  const [pix]=ts.pix?await db.query<any[]>("SELECT provider,enabled,is_production FROM payment_pix_settings WHERE account_id=? LIMIT 2",[key]):[[]];
  return {settings:settings[0]??null,methods,gateways,pix:pix.length===1?pix[0]:null,schema:true};
 }
 private paymentView(rows:Awaited<ReturnType<NativeStoreSettings["paymentRows"]>>,enabled:boolean){
  const r=rows.settings,methods=methodNames.map(type=>{
   const m=rows.methods.find(x=>x.method_type===type);
   return {type,allowed:methodAllowed(r,type),configured:m?bool(m.enabled):null,max_installments:m?Number(m.max_installments):1,
    min_installment_cents:m?Math.round(Number(m.min_installment_value)*100):500,interest_type:m?str(m.interest_type,30):"none",
    interest_percentage:m?Number(m.interest_percentage):0,fee_cents:m?Math.round(Number(m.fee_fixed)*100):0,fee_percentage:m?Number(m.fee_percentage):0};
  });
  return {configured:!!r,schema_available:rows.schema,mutation_enabled:enabled&&rows.schema,currency:r?.default_currency??"BRL",auto_approve_orders:r?bool(r.auto_approve_orders):false,methods,
   gateways:rows.gateways.map(x=>({name:str(x.gateway_name,60),environment:str(x.environment,20),active:bool(x.active)})),
   pix:rows.pix?{provider:str(rows.pix.provider,24),enabled:bool(rows.pix.enabled),production:bool(rows.pix.is_production)}:null,
   revision:digest([r,rows.methods])};
 }
 async payments(s:OrderScope){return this.transaction(async db=>{await this.brand(db,s);return this.paymentView(await this.paymentRows(db,s),await this.gate(db,s));});}
 async savePayments(s:OrderScope,body:any){
  only(body,["operation_id","revision","patch","confirm"]);if(!op(body.operation_id)||!rev(body.revision)||body.confirm!==true)fail("confirmation_required");
  only(body.patch,methodNames.map(m=>"allow_"+m));
  if(!Object.keys(body.patch).length||Object.values(body.patch).some(v=>typeof v!=="boolean"))fail("invalid_input");
  const patch=Object.fromEntries(methodNames.filter(m=>Object.prototype.hasOwnProperty.call(body.patch,"allow_"+m)).map(m=>["allow_"+m,body.patch["allow_"+m]]));
  const fingerprint=digest(["payments",body.revision,patch]);
  return this.transaction(async db=>{
   if(!await this.gate(db,s,true))fail("pilot_disabled",403);
   const replay=await this.receipt(db,s,body.operation_id,fingerprint,"payments");
   await this.brand(db,s,true);
   const rows=await this.paymentRows(db,s,true),v=this.paymentView(rows,true);
   if(replay)return {...v,replayed:true};
   if(!rows.schema)fail("payment_schema_unavailable",409);
   if(v.revision!==body.revision)fail("revision_conflict",409);
   const next=Object.fromEntries(methodNames.map(m=>["allow_"+m,patch["allow_"+m]??methodAllowed(rows.settings,m)]));
   if(rows.settings){
    await db.query("UPDATE payment_settings SET "+Object.keys(next).map(k=>k+"=?").join(",")+",updated_at=NOW() WHERE account_id=?",[...Object.values(next),account(s)]);
   }else{
    // Merchant explicitly saves preferences; no gateway activation, no auto-approval.
    await db.query("INSERT INTO payment_settings(id,account_id,default_currency,auto_approve_orders,allow_pix,allow_card,allow_boleto,allow_wallet,created_at,updated_at) VALUES (?,?,'BRL',FALSE,?,?,?,?,NOW(),NOW())",[randomUUID(),account(s),...Object.values(next)]);
   }
   await this.remember(db,s,body.operation_id,fingerprint,"payments");
   return this.paymentView(await this.paymentRows(db,s),true);
  });
 }
 async asset(s:OrderScope,id:string){
  if(!assetId(id))fail("invalid_image",404);
  return this.transaction(async db=>{
   await this.brand(db,s);
   const [rows]=await db.query<any[]>("SELECT mime,bytes FROM native_store_brand_images WHERE id=? AND user_id=? AND brand_id=?",[id,...args(s)]);
   if(rows.length!==1)fail("asset_not_found",404);return rows[0];
  });
 }
 async publicAsset(id:string){
  if(!assetId(id))fail("invalid_image",404);
  const path=assetPath+id;
  return this.transaction(async db=>{
   const [rows]=await db.query<any[]>(`SELECT a.mime,a.bytes FROM native_store_brand_images a JOIN brand_units b ON b.id=a.brand_id AND b.user_id=a.user_id AND b.status='active'
    WHERE a.id=? AND EXISTS(SELECT 1 FROM storefront_stores s WHERE s.brand_id=a.brand_id AND s.owner_user_id=a.user_id AND s.status='active'
      AND (s.brand_json->>'logo_url'=? OR s.brand_json->>'cover_image'=? OR s.theme_json->>'logo_url'=? OR s.theme_json->>'cover_image'=? OR b.logo_url=? OR b.cover_image=?))`,[id,path,path,path,path,path,path]);
   if(rows.length!==1)fail("asset_not_found",404);return rows[0];
  });
 }
}
