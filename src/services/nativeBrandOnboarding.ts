import {createHash,randomUUID} from "crypto";
import {getPool} from "../config/database";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class OnboardingError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new OnboardingError(code,status)};
const limits:Record<string,number>={
 customer_name:160,customer_document:40,customer_phone:40,customer_email:160,
 customer_city:120,customer_state:60,customer_address:255,brand_name:160,brand_slug:140,
 company_name:160,business_segment:120,instagram_url:255,website_url:255,
 product_name:160,product_category:120,product_description:2000,product_price:80,
 product_cost:80,target_audience:1000,shipping_mode:120,delivery_radius_km:40,
 delivery_fee:80,launch_deadline:40,notes:3000
};
const allowedChannels=["WhatsApp","Instagram","Loja Online","Marketplace","Loja Física"];
const allowedPayments=["PIX","Cartão de crédito","Cartão de débito","Boleto","Dinheiro"];
const allowedModes=["retirada","entrega_local","transportadora"];
const required=["customer_name","customer_phone","customer_email","brand_name","product_name"];
const normalizeSlug=(x:string)=>x.normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase().replace(/[^a-z0-9]+/g,"-").replace(/^-+|-+$/g,"").slice(0,120);
function normalize(raw:any){
 if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>![...Object.keys(limits),"sales_channels","payment_methods","contact_consent","operation_id"].includes(k))||raw.contact_consent!==true||typeof raw.operation_id!=="string"||!/^[a-f0-9]{32}$/.test(raw.operation_id))fail("invalid_onboarding");
 const data:Record<string,string|null|string[]|boolean>={};
 for(const [k,n] of Object.entries(limits)){const v=raw[k];if(v!==undefined&&v!==null&&typeof v!=="string")fail("invalid_onboarding");const s=String(v??"").trim();if(s.length>n||/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(s))fail("invalid_onboarding");data[k]=s||null;}
 for(const k of required)if(!data[k])fail("required_fields");
 const email=String(data.customer_email).toLowerCase();
 if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))fail("invalid_email");
 data.customer_email=email;
 const phone=String(data.customer_phone).replace(/[^0-9]/g,"");if(phone.length<10||phone.length>15)fail("invalid_phone");
 for(const k of ["product_price","product_cost","delivery_radius_km","delivery_fee"]){const v=data[k];if(v!=null&&(!/^\d{1,8}([.,]\d{1,2})?$/.test(String(v))||Number(String(v).replace(",","."))>100000000))fail("invalid_number");if(v!=null)data[k]=String(v).replace(",",".");}
 if(data.shipping_mode!=null&&!allowedModes.includes(String(data.shipping_mode)))fail("invalid_shipping");
 for(const [key,allowed] of [["sales_channels",allowedChannels],["payment_methods",allowedPayments]] as const){
  const v=raw[key]??[];if(!Array.isArray(v)||v.length>allowed.length||v.some(x=>typeof x!=="string"||!allowed.includes(x))||new Set(v).size!==v.length)fail("invalid_onboarding");
  data[key]=allowed.filter(x=>v.includes(x));
 }
 if(data.website_url){let url:URL;try{url=new URL(String(data.website_url));}catch{return fail("invalid_website");}if(url.protocol!=="https:"&&url.protocol!=="http:"||url.username||url.password)fail("invalid_website");}
 if(data.launch_deadline&&!/^\d{4}-\d{2}-\d{2}$/.test(String(data.launch_deadline)))fail("invalid_deadline");
 const slug=normalizeSlug(String(data.brand_slug||data.brand_name));if(!slug)fail("invalid_slug");data.brand_slug=slug;
 data.contact_consent=true;
 return {op:raw.operation_id as string,data,fingerprint:createHash("sha256").update(JSON.stringify(data)).digest("hex")};
}
const rows=async(db:Db,q:string,a:any[]=[])=>{const [r]=await db.query<any[]>(q,a);return r;};
export class NativeBrandOnboarding{
 constructor(private readonly pool=getPool){}
 async submit(raw:any){
  if(process.env.NATIVE_BRAND_ONBOARDING_ENABLED!=="true")fail("intake_disabled",403);
  const {op,data,fingerprint}=normalize(raw);
  const db=await this.pool().getConnection();try{
   await db.query("BEGIN");
   const [t]=await rows(db,"SELECT to_regclass('native_brand_onboarding_operations') AS ops,to_regclass('brand_onboarding_submissions') AS submissions");if(!t?.ops||!t.submissions)fail("intake_storage_unavailable",503);
   const id=randomUUID();
   const [,r]=await db.query("INSERT INTO native_brand_onboarding_operations(operation_id,fingerprint,submission_id) VALUES(?,?,?) ON CONFLICT(operation_id) DO NOTHING",[op,fingerprint,id]);
   if(Number(r.affectedRows)===1){
    await db.query("INSERT INTO brand_onboarding_submissions(id,customer_name,customer_phone,customer_email,brand_name,brand_slug,product_name,payload,status) VALUES(?,?,?,?,?,?,?,?::jsonb,'new')",[id,data.customer_name,data.customer_phone,data.customer_email,data.brand_name,data.brand_slug,data.product_name,JSON.stringify(data)]);
   }
   const [stored]=await rows(db,"SELECT fingerprint,submission_id,outcome FROM native_brand_onboarding_operations WHERE operation_id=? FOR SHARE",[op]);
   if(stored?.outcome==="retired")fail("operation_retired",409);
   if(!stored||stored.fingerprint!==fingerprint||stored.outcome!=="committed")fail("operation_conflict",409);
   await db.query("COMMIT");
   return {success:true,operation_id:op,receipt:String(stored.submission_id),status:"received"};
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }

 async receipt(raw:any){
  if(process.env.NATIVE_BRAND_ONBOARDING_ENABLED!=="true")fail("intake_disabled",403);
  if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!["operation_id","retire"].includes(k))||typeof raw.operation_id!=="string"||!/^[a-f0-9]{32}$/.test(raw.operation_id)||typeof raw.retire!=="boolean")fail("invalid_onboarding");
  const op=raw.operation_id as string,db=await this.pool().getConnection();
  try{await db.query("BEGIN");
   const [t]=await rows(db,"SELECT to_regclass('native_brand_onboarding_operations') AS ops");if(!t?.ops)fail("intake_storage_unavailable",503);
   if(raw.retire)await db.query("INSERT INTO native_brand_onboarding_operations(operation_id,outcome) VALUES(?,'retired') ON CONFLICT DO NOTHING",[op]);
   const [r]=await rows(db,"SELECT outcome,submission_id FROM native_brand_onboarding_operations WHERE operation_id=? FOR SHARE",[op]);
   await db.query("COMMIT");
   return {success:true,operation_id:op,status:r?.outcome==="committed"?"received":r?.outcome==="retired"?"retired":"unknown",receipt:r?.outcome==="committed"?String(r.submission_id):null};
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
}
