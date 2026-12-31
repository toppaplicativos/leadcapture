import {createHash} from "node:crypto";
import {getPool,query} from "../config/database";
import type {OrderScope} from "./nativeOrders";

export class FreightSettingsError extends Error {
 constructor(public code:string,public status=400){super(code);}
}
const fail=(code:string,status=400):never=>{throw new FreightSettingsError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const object=(v:any):Record<string,any>=>v&&typeof v==="object"&&!Array.isArray(v)?v:{};
const json=(v:any):any=>typeof v==="string"?JSON.parse(v):v;
const keys=(v:any,allowed:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!allowed.includes(k)))fail("invalid_freight");};
const number=(v:any,max:number,min=0,integer=false):number|null=>{
 if(v===null||v==="")return null;
 if(typeof v!=="number"||!Number.isFinite(v)||v<min||v>max||(integer&&!Number.isInteger(v)))fail("invalid_freight");
 return Math.round(v*100)/100;
};
const text=(v:any,max:number):string|null=>{if(v==null||v==="")return null;if(typeof v!=="string"||v.trim().length>max||/[\x00-\x1f\x7f]/.test(v))fail("invalid_freight");return v.trim()||null;};
const states=["AC","AL","AP","AM","BA","CE","DF","ES","GO","MA","MT","MS","MG","PA","PB","PR","PE","PI","RJ","RN","RS","RO","RR","SC","SP","SE","TO"];
const defaultTiers=[
 {id:"short",label:"Curta distância",mode:"fixed",from_km:0,to_km:5,fixed_fee:12,eta_minutes:60},
 {id:"medium",label:"Média distância",mode:"per_km",from_km:5,to_km:15,base_fee:10,price_per_km:2.5,eta_minutes:120},
 {id:"long",label:"Longa distância",mode:"per_km",from_km:15,to_km:40,base_fee:15,price_per_km:3.2,eta_minutes:180},
];
const logisticsKeys=["shipping_mode","delivery_fee","delivery_radius_km","free_shipping_above","free_shipping_min_weight_kg","free_shipping_max_distance_km","default_eta_minutes","delivery_time_text","frete_texto","expedition_phone","cep_provider","origin","tiers"];
const tierKeys=["id","label","mode","from_km","to_km","fixed_fee","base_fee","price_per_km","eta_minutes"];
function strictLogistics(raw:any){
 keys(raw,logisticsKeys);
 if(logisticsKeys.some(k=>!Object.prototype.hasOwnProperty.call(raw,k)))fail("invalid_freight");
 if(!["delivery","pickup","both","none"].includes(raw.shipping_mode)||!["auto","brasilapi","viacep"].includes(raw.cep_provider))fail("invalid_freight");
 const radius=number(raw.delivery_radius_km,10000,.1);
 const fee=number(raw.delivery_fee,1000000),free=number(raw.free_shipping_above,10000000,0.01),weight=number(raw.free_shipping_min_weight_kg,100000,.01),freeDistance=number(raw.free_shipping_max_distance_km,10000,.1),eta=number(raw.default_eta_minutes,43200,1,true);
 const phone=text(raw.expedition_phone,25);if(phone&&!/^\d{10,15}$/.test(phone))fail("invalid_phone");
 keys(raw.origin,["cep","address","city","state"]);
 const o=raw.origin,cep=text(o.cep,8),state=text(o.state,2);
 if(cep&&!/^\d{8}$/.test(cep)||state&&!states.includes(state))fail("invalid_origin");
 const origin={cep,address:text(o.address,300),city:text(o.city,120),state};
 if(!Array.isArray(raw.tiers)||raw.tiers.length>25)fail("invalid_tiers");
 const seen=new Set<string>();
 const tiers=raw.tiers.map((t:any)=>{
  keys(t,tierKeys);if(!id(t.id)||seen.has(t.id)||!["fixed","km_range","per_km"].includes(t.mode))fail("invalid_tiers");
  seen.add(t.id);
  const label=text(t.label,80),from=number(t.from_km,10000),to=number(t.to_km,10000,.01),fixed=number(t.fixed_fee,1000000),base=number(t.base_fee,1000000),per=number(t.price_per_km,1000000),tierEta=number(t.eta_minutes,43200,1,true);
  if(!label||from===null||to!==null&&to<=from||t.mode==="per_km"&&(base===null||per===null)||t.mode!=="per_km"&&fixed===null&&fee===null)fail("invalid_tiers");
  return {id:t.id,label,mode:t.mode,from_km:from!,to_km:to,fixed_fee:fixed,base_fee:base,price_per_km:per,eta_minutes:tierEta};
 }).sort((a:any,b:any)=>a.from_km-b.from_km);
 for(let i=1;i<tiers.length;i++)if(tiers[i-1].to_km===null||tiers[i].from_km<tiers[i-1].to_km)fail("overlapping_tiers");
 const max=Math.max(0,...tiers.filter((t:any)=>t.to_km!==null).map((t:any)=>t.to_km));
 if(radius!==null&&!tiers.some((t:any)=>t.to_km===null)&&max>radius)fail("radius_below_tiers");
 if(["delivery","both"].includes(raw.shipping_mode)&&!tiers.length&&fee===null)fail("freight_policy_required");
 if(freeDistance!==null&&weight===null)fail("weight_required");
 return {shipping_mode:raw.shipping_mode,delivery_fee:fee,delivery_radius_km:radius,free_shipping_above:free,free_shipping_min_weight_kg:weight,free_shipping_max_distance_km:freeDistance,default_eta_minutes:eta,delivery_time_text:text(raw.delivery_time_text,300),frete_texto:text(raw.frete_texto,500),expedition_phone:phone,cep_provider:raw.cep_provider,origin,tiers};
}
export const parseFreightLogistics=strictLogistics;
const projection=(raw:any)=>{
 const lg=object(json(raw)),origin=object(lg.origin);
 const n=(v:any)=>v==null||v===""?null:Number.isFinite(Number(v))?Number(v):null;
 const str=(v:any)=>typeof v==="string"?v:null;
 const tiers=Array.isArray(lg.tiers)&&lg.tiers.length?lg.tiers:defaultTiers;
 return {
  shipping_mode:lg.shipping_mode??"delivery",delivery_fee:n(lg.delivery_fee),delivery_radius_km:lg.delivery_radius_km===undefined?40:n(lg.delivery_radius_km),free_shipping_above:n(lg.free_shipping_above),free_shipping_min_weight_kg:n(lg.free_shipping_min_weight_kg),free_shipping_max_distance_km:n(lg.free_shipping_max_distance_km),default_eta_minutes:lg.default_eta_minutes===undefined?40:n(lg.default_eta_minutes),delivery_time_text:str(lg.delivery_time_text),frete_texto:str(lg.frete_texto),expedition_phone:str(lg.expedition_phone),cep_provider:lg.cep_provider??"auto",origin:{cep:str(origin.cep)?.replace(/\D/g,"")??null,address:str(origin.address),city:str(origin.city),state:str(origin.state)},tiers:tiers.map((t:any,i:number)=>({id:t.id??`tier_${i}`,label:t.label??`Faixa ${i+1}`,mode:t.mode??"fixed",from_km:n(t.from_km)??0,to_km:n(t.to_km),fixed_fee:n(t.fixed_fee),base_fee:n(t.base_fee),price_per_km:n(t.price_per_km),eta_minutes:n(t.eta_minutes)}))
 };
};
function parsePilot(raw:any){
 keys(raw,["pickup_address","delivery_prefixes","delivery_cents"]);
 if(!Object.prototype.hasOwnProperty.call(raw,"pickup_address")||!Object.prototype.hasOwnProperty.call(raw,"delivery_prefixes")||!Object.prototype.hasOwnProperty.call(raw,"delivery_cents"))fail("invalid_pilot");
 const pickup=text(raw.pickup_address,400),prefixes=raw.delivery_prefixes;
 if(!Array.isArray(prefixes)||prefixes.length>100||prefixes.some(v=>typeof v!=="string"||!/^\d{5}$/.test(v))||new Set(prefixes).size!==prefixes.length)fail("invalid_pilot");
 const delivery=number(raw.delivery_cents,100000,0,true);
 if((prefixes.length>0)!==(delivery!==null)||(!pickup&&!prefixes.length))fail("invalid_pilot");
 return {pickup_address:pickup,delivery_prefixes:[...prefixes].sort(),delivery_cents:delivery};
}
const pilotProjection=(p:any)=>p?{enabled:p.enabled===true,pickup_address:p.pickup_address??null,delivery_prefixes:json(p.delivery_prefixes)||[],delivery_cents:p.delivery_cents===null?null:Number(p.delivery_cents)}:null;
const canonical=(raw:any):any=>Array.isArray(raw)?raw.map(canonical):raw&&typeof raw==="object"?Object.fromEntries(Object.keys(raw).sort().map(k=>[k,canonical(raw[k])])):raw;
const revision=(lg:any,p:any,storeId:string)=>createHash("sha256").update(JSON.stringify(canonical([storeId,lg,p]))).digest("hex");
export function simulateFreight(logistics:any,raw:any){
 const lg=strictLogistics(logistics);keys(raw,["distance_km","cart_total","weight_kg","method"]);
 const d=number(raw.distance_km,10000),cart=number(raw.cart_total,10000000),weight=number(raw.weight_kg,100000);
 if(!["pickup","delivery"].includes(raw.method))fail("invalid_freight");
 if(raw.method==="pickup"){
  if(!["pickup","both"].includes(lg.shipping_mode))return {ok:false,reason:"pickup_unavailable"};
  return {ok:true,fee:0,eta_minutes:null,tier:null,free_shipping:true,method:"pickup",kind:"simulation"};
 }
 if(!["delivery","both"].includes(lg.shipping_mode))return {ok:false,reason:"delivery_unavailable"};
 if(d===null){return lg.delivery_fee===null?{ok:false,reason:"distance_required"}:{ok:true,fee:lg.free_shipping_above!==null&&cart!==null&&cart>=lg.free_shipping_above?0:lg.delivery_fee,eta_minutes:lg.default_eta_minutes,tier:null,method:"delivery",kind:"simulation_fixed_fallback"};}
 const distance=Math.round(d*10)/10;
 const max=lg.delivery_radius_km===null?(lg.tiers.some((t:any)=>t.to_km===null)?null:Math.max(...lg.tiers.map((t:any)=>t.to_km))):lg.delivery_radius_km;
 if(max!==null&&max!==-Infinity&&distance>max)return {ok:false,reason:"outside_radius"};
 // The legacy resolver uses default ranges when no tiers exist.
 const tiers=lg.tiers.length?lg.tiers:defaultTiers;
 const t=tiers.find((t:any)=>distance>=t.from_km&&(t.to_km===null||distance<=t.to_km+1e-9));
 if(!t)return {ok:false,reason:"no_tier"};
 const f1=lg.free_shipping_above!==null&&cart!==null&&cart>=lg.free_shipping_above;
 const f2=lg.free_shipping_min_weight_kg!==null&&weight!==null&&weight>=lg.free_shipping_min_weight_kg&&(lg.free_shipping_max_distance_km===null||distance<=lg.free_shipping_max_distance_km);
 const fee=f1||f2?0:t.mode==="per_km"?Number(t.base_fee)+distance*Number(t.price_per_km):Number(t.fixed_fee??lg.delivery_fee??0);
 return {ok:true,fee:Math.round(fee*100)/100,eta_minutes:t.eta_minutes??lg.default_eta_minutes,tier:t.label,free_shipping:f1||f2,method:"delivery",kind:"simulation"};
}

type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class NativeFreightSettings {
 constructor(private pool=getPool, private many=query){}
 private async tx<T>(fn:(db:Db)=>Promise<T>):Promise<T>{
  const db=await this.pool().getConnection();try{await db.query("BEGIN");const result=await fn(db);await db.query("COMMIT");return result;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async enabled(db:Db,s:OrderScope,lock=false){
  if(process.env.NATIVE_STORE_SETTINGS_ENABLED!=="true")return false;
  const [table]=await db.query<any[]>("SELECT to_regclass('native_store_settings_pilot_brands') AS present");if(!table[0]?.present)return false;
  const [rows]=await db.query<any[]>("SELECT enabled FROM native_store_settings_pilot_brands WHERE user_id=? AND brand_id=?"+(lock?" FOR SHARE":""),[s.userId,s.brandId]);return rows.length===1&&rows[0].enabled===true;
 }
 private async store(db:Db,s:OrderScope,storeId:string,lock=false){
  if(!id(storeId))fail("invalid_store");
  const [brand]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active' FOR SHARE",[s.brandId,s.userId]);
  if(brand.length!==1)fail("store_not_found",404);
  const [rows]=await db.query<any[]>("SELECT s.id,s.name,s.slug,s.status,s.settings_json FROM storefront_stores s JOIN brand_units b ON b.id=s.brand_id AND b.user_id=s.owner_user_id AND b.status='active' WHERE s.id=? AND s.owner_user_id=? AND s.brand_id=?"+(lock?" FOR UPDATE OF s":" FOR SHARE OF s"),[storeId,s.userId,s.brandId]);
  if(rows.length!==1)fail("store_not_found",404);return rows[0];
 }
 private async pilot(db:Db,s:OrderScope,storeId:string,lock=false){
  const [table]=await db.query<any[]>("SELECT to_regclass('native_checkout_pilot_stores') AS present");if(!table[0]?.present)return null;
  const [rows]=await db.query<any[]>("SELECT pickup_address,delivery_prefixes,delivery_cents,enabled FROM native_checkout_pilot_stores WHERE store_id=? AND user_id=? AND brand_id=?"+(lock?" FOR UPDATE":" FOR SHARE"),[storeId,s.userId,s.brandId]);
  return rows.length===1?rows[0]:null;
 }
 private response(row:any,p:any,enabled:boolean){
  const raw=object(json(row.settings_json)).logistics??{};
  return {store:{id:row.id,name:row.name,slug:row.slug,status:row.status},logistics:projection(raw),pilot:pilotProjection(p),revision:revision(raw,p,row.id),mutation_enabled:enabled};
 }
 async list(s:OrderScope){
  return this.tx(async db=>{
   const [stores]=await db.query<any[]>("SELECT s.id,s.name,s.slug,s.status FROM storefront_stores s JOIN brand_units b ON b.id=s.brand_id AND b.user_id=s.owner_user_id AND b.status='active' WHERE s.owner_user_id=? AND s.brand_id=? ORDER BY s.name,s.id LIMIT 101",[s.userId,s.brandId]);return {stores:stores.slice(0,100),truncated:stores.length>100,mutation_enabled:await this.enabled(db,s)};
  });
 }
 async detail(s:OrderScope,storeId:string){return this.tx(async db=>{const row=await this.store(db,s,storeId),p=await this.pilot(db,s,storeId);return this.response(row,p,await this.enabled(db,s));});}
 async save(s:OrderScope,storeId:string,raw:any){
  keys(raw,["revision","logistics","pilot"]);if(typeof raw.revision!=="string"||!/^[0-9a-f]{64}$/.test(raw.revision))fail("invalid_revision");
  const lg=strictLogistics(raw.logistics);
  const requestedPilot=raw.pilot===undefined?undefined:parsePilot(raw.pilot);
  return this.tx(async db=>{
   if(!await this.enabled(db,s,true))fail("pilot_disabled",403);
   const row=await this.store(db,s,storeId,true),p=await this.pilot(db,s,storeId,true);
   const previous=this.response(row,p,true);if(previous.revision!==raw.revision)fail("revision_conflict",409);
   const settings=object(json(row.settings_json)),old=object(settings.logistics),oldOrigin=object(old.origin);
   const changed=["cep","address","city","state"].some(k=>String(oldOrigin[k]??"")!==String((lg.origin as any)[k]??""));
   const oldTiers=Array.isArray(old.tiers)?old.tiers:[];
   const merged={...old,...lg,origin:{...oldOrigin,...lg.origin,...(changed?{lat:null,lng:null}:{})},tiers:lg.tiers.map((t:any)=>({...object(oldTiers.find((o:any)=>o?.id===t.id)),...t}))};
   let updatedPilot=p;
   if(requestedPilot!==undefined){
    if(!p)fail("checkout_pilot_not_registered",409);
    await db.query("UPDATE native_checkout_pilot_stores SET pickup_address=?,delivery_prefixes=?::jsonb,delivery_cents=? WHERE store_id=? AND user_id=? AND brand_id=?",[requestedPilot.pickup_address,JSON.stringify(requestedPilot.delivery_prefixes),requestedPilot.delivery_cents,storeId,s.userId,s.brandId]);
    updatedPilot={...p,...requestedPilot};
   }
   const next={...settings,logistics:merged};
   await db.query("UPDATE storefront_stores SET settings_json=?::jsonb,updated_at=NOW() WHERE id=? AND owner_user_id=? AND brand_id=?",[JSON.stringify(next),storeId,s.userId,s.brandId]);
   return this.response({...row,settings_json:next},updatedPilot,true);
  });
 }
 async preview(s:OrderScope,storeId:string,raw:any){
  keys(raw,["logistics","simulation"]);
  await this.detail(s,storeId);return {preview:simulateFreight(raw.logistics,raw.simulation)};
 }
}
