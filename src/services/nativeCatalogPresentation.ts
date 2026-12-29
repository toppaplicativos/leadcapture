import {randomUUID} from "crypto";
import sharp = require("sharp");
import {validateVolumePricingTiers} from "./productVolumePricing";

export const draftTypes=["physical_product","digital_product","service","appointment","food","custom_quote","course","event","bundle","subscription","vehicle","real_estate","consortium"];
export const typeCtas:Record<string,string[]>={physical_product:["buy","quote","whatsapp"],digital_product:["buy","quote"],service:["schedule","quote","whatsapp"],appointment:["schedule","quote"],food:["buy","whatsapp"],custom_quote:["quote","whatsapp"],course:["buy","quote"],event:["buy","schedule"],bundle:["buy","quote"],subscription:["subscribe","quote"],vehicle:["visit","quote","whatsapp"],real_estate:["visit","quote","whatsapp"],consortium:["simulate","quote","whatsapp"]};
export const normalizeType=(v:string)=>v==="physical"?"physical_product":v;
const bad=()=>{throw Error("invalid_input");};
const clean=(v:unknown,max:number)=>{if(typeof v!=="string"||v.length>max)bad();return String(v).trim();};
const asObject=(v:any)=>v&&typeof v==="object"&&!Array.isArray(v);
const keys=(v:any,a:string[])=>asObject(v)&&Object.keys(v).every(k=>a.includes(k));
const safeId=(v:any)=>typeof v==="string"&&/^[a-f0-9-]{36}$/.test(v);
const cents=(v:any)=>Number.isSafeInteger(v)&&v>=0&&v<=999999999999;
export type ImageInput={existing_id:string}|{base64:string};
export function parsePresentation(raw:any){
 if(raw===undefined)return undefined;
 if(!keys(raw,["type","cta_type","subtitle","features","seo","volume","images"]))bad();
 const type=raw.type,cta=raw.cta_type;
 if(typeof type!=="string"||!draftTypes.includes(type)||typeof cta!=="string"||!typeCtas[type].includes(cta))bad();
 if(!Array.isArray(raw.features)||raw.features.length>8)bad();
 const features=raw.features.map((x:any)=>clean(x,120)).filter(Boolean);
 if(!keys(raw.seo,["meta_title","meta_description"]))bad();
 const seo={meta_title:clean(raw.seo.meta_title,70),meta_description:clean(raw.seo.meta_description,160)};
 let volume: null|{minimum:number;price_cents:number}|undefined;
 if(raw.volume!==undefined){
  if(raw.volume===null)volume=null;
  else{
   if(!keys(raw.volume,["minimum","price_cents"])||type!=="physical_product"||!Number.isInteger(raw.volume.minimum)||raw.volume.minimum<2||raw.volume.minimum>9999||!cents(raw.volume.price_cents)||raw.volume.price_cents<=0)bad();
   volume={minimum:raw.volume.minimum,price_cents:raw.volume.price_cents};
  }
 }
 let images:ImageInput[]|undefined;
 if(raw.images!==undefined){
  if(!Array.isArray(raw.images)||raw.images.length>3)bad();
  const seen=new Set<string>();
  images=raw.images.map((x:any)=>{
   if(keys(x,["existing_id"])&&safeId(x.existing_id)){
    if(seen.has(x.existing_id))bad();seen.add(x.existing_id);return {existing_id:x.existing_id};
   }
   if(!keys(x,["base64"])||typeof x.base64!=="string"||x.base64.length>2097152||x.base64.length<8||x.base64.length%4!==0||!/^[A-Za-z0-9+/]+={0,2}$/.test(x.base64))bad();
   return {base64:x.base64};
  });
 }
 return {type,cta_type:cta,subtitle:clean(raw.subtitle,255),features,seo,volume,images};
}
export function unitVolume(volume:{minimum:number;price_cents:number},unit:string,priceCents:number,promoCents:number|null){
 if(!["unidade","un","unit"].includes(unit.trim().toLowerCase())||volume.price_cents>=(promoCents??priceCents))bad();
 const tiers=[{id:"native_retail",up_to:volume.minimum-1,price_per_measure:(promoCents??priceCents)/100},{id:"native_wholesale",up_to:null,price_per_measure:volume.price_cents/100}];
 validateVolumePricingTiers(tiers);
 return {enabled:true,measure:"unit",measure_per_item:1,tiers,display:{title:"Preço por quantidade",collapsible:true,default_open:false,show_discounts:true,show_next_hint:true}};
}
export type PreparedImage={id:string;base64:string;width:number;height:number};
export async function normalizeDraftPhoto(base64:string):Promise<PreparedImage>{
 const raw=Buffer.from(base64,"base64");
 if(raw.length>1572864||raw.length<8||raw.toString("base64")!==base64)bad();
 // Raster formats only. Limit source pixels and reject animated/multipage input.
 const candidate=sharp(raw,{limitInputPixels:16000000,failOn:"error",animated:false});
 const m=await candidate.metadata();
 if(!m.format||!["jpeg","png","webp"].includes(m.format)||!m.width||!m.height||(m.pages??1)!==1||m.width*m.height>16000000)bad();
 const {data,info}=await candidate.rotate().resize({width:1200,height:1200,fit:"inside",withoutEnlargement:true}).webp({quality:82}).toBuffer({resolveWithObject:true});
 if(data.length>460800||!info.width||!info.height)bad();
 return {id:randomUUID(),base64:data.toString("base64"),width:info.width,height:info.height};
}
