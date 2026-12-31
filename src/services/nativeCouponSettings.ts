import {createHash} from "crypto";
import {getPool} from "../config/database";
import type {OrderScope} from "./nativeOrders";

type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class CouponSettingsError extends Error {constructor(public code:string,public status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new CouponSettingsError(code,status);};
const id=(v:unknown):v is string=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const uuid=(v:unknown):v is string=>typeof v==="string"&&/^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/.test(v);
const code=(v:unknown)=>typeof v==="string"&&/^[A-Z0-9_-]{1,64}$/.test(v.trim().toUpperCase())?v.trim().toUpperCase():fail("invalid_code");
const keys=(v:any,allowed:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!allowed.includes(k)))fail("invalid_input");};
function money(v:any,maximum:number,nullable=false):number|null{
 if(v===null&&nullable)return null;
 if(typeof v!=="number"||!Number.isSafeInteger(Math.round(v*100))||Math.abs(v*100-Math.round(v*100))>1e-7||v<=0||v>maximum)fail("invalid_discount");
 return v;
}
function limit(v:any){if(v===null)return null;if(!Number.isSafeInteger(v)||v<1||v>1000000)fail("invalid_limit");return Number(v);}
function date(v:any){if(v===null)return null;if(typeof v!=="string"||!/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?Z$/.test(v))fail("invalid_period");const dt=new Date(v);if(!Number.isFinite(dt.getTime())||dt.toISOString().slice(0,19)!==v.slice(0,19))fail("invalid_period");return dt.toISOString();}
const json=(v:any)=>typeof v==="string"?JSON.parse(v):v;
const n=(v:any)=>v===null||v===undefined?null:Number(v);
const bool=(v:any)=>v===true||v===1||v==="1";
const iso=(v:any)=>v?new Date(v).toISOString():null;
const hash=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
export function couponInput(v:any){
 keys(v,["code","description","discount_type","discount_value","min_subtotal","max_discount_cap","starts_at","expires_at","usage_limit_total","active","applies_to","applies_to_ids"]);
 const c=code(v.code),description=v.description===null?null:typeof v.description==="string"&&v.description.trim().length<=500&&!/[\x00-\x1f\x7f]/.test(v.description)?v.description.trim()||null:fail("invalid_input");
 if(!["percentage","fixed"].includes(v.discount_type)||typeof v.active!=="boolean")fail("invalid_input");
 const type=v.discount_type as "percentage"|"fixed",value=money(v.discount_value,type==="percentage"?100:10000000)!;
 const min=money(v.min_subtotal,10000000,true),cap=money(v.max_discount_cap,10000000,true);
 if(type==="fixed"&&cap!==null)fail("invalid_discount"); // fixed cap differs between checkout engines
 const starts=date(v.starts_at),expires=date(v.expires_at);
 if(starts&&expires&&starts>=expires)fail("invalid_period");
 const applies=v.applies_to;if(!["all","product"].includes(applies)||!Array.isArray(v.applies_to_ids)||v.applies_to_ids.length>30||v.applies_to_ids.some((x:any)=>!id(x)))fail("unsupported_target");
 const ids=[...new Set<string>(v.applies_to_ids)].sort();
 if(ids.length!==v.applies_to_ids.length||(applies==="all"?ids.length!==0:ids.length===0))fail("unsupported_target");
 return {code:c,description,discount_type:type,discount_value:value,min_subtotal:min,max_discount_cap:cap,applies_to:applies,applies_to_ids:ids,starts_at:starts,expires_at:expires,usage_limit_total:limit(v.usage_limit_total),active:v.active};
}
type Input=ReturnType<typeof couponInput>;

// Administrative coupon policy shares the canonical coupon rows used by checkout.
// Never calls legacy ensureSchema, delete, apply, or returns redemption/customer details.
export class NativeCouponSettings {
 constructor(private pool=getPool){}
 private async tx<T>(fn:(db:Db)=>Promise<T>){const db=await this.pool().getConnection();try{await db.query("BEGIN");const r=await fn(db);await db.query("COMMIT");return r;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}}
 private async brand(db:Db,s:OrderScope,write=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const [r]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active' FOR "+(write?"UPDATE":"SHARE"),[s.brandId,s.userId]);
  if(r.length!==1)fail("brand_scope_required",403);
 }
 private async pilot(db:Db,s:OrderScope,write=false){
  if(process.env.NATIVE_STORE_SETTINGS_ENABLED!=="true")return false;
  const [table]=await db.query<any[]>("SELECT to_regclass('native_store_settings_pilot_brands') AS present");
  if(!table[0]?.present)return false;
  const [r]=await db.query<any[]>("SELECT enabled FROM native_store_settings_pilot_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),[s.userId,s.brandId]);return r.length===1&&r[0].enabled===true;
 }
 private async related(db:Db){const [r]=await db.query<any[]>("SELECT to_regclass('affiliates') AS affiliate,to_regclass('affiliate_program_enrollments') AS enrollment,to_regclass('coupon_redemptions') AS redemptions");return r[0]||{};}
 private select(related:any){
  return `SELECT c.*,to_jsonb(c)->>'account_id' AS legacy_account,
  ${related.affiliate?"EXISTS(SELECT 1 FROM affiliates a WHERE a.brand_id=c.brand_id AND UPPER(a.coupon_code)=UPPER(c.code))":"FALSE"} AS affiliate,
  ${related.enrollment?"EXISTS(SELECT 1 FROM affiliate_program_enrollments a WHERE a.brand_id=c.brand_id AND UPPER(a.coupon_code)=UPPER(c.code))":"FALSE"} AS enrollment,
  ${related.redemptions?"(SELECT COUNT(*)::int FROM coupon_redemptions r WHERE r.coupon_id=c.id)":"NULL"} AS redemptions
  FROM coupons c WHERE c.brand_id=?`;
 }
 private view(row:any,now=Date.now(),activeProducts?:Set<string>){
  const m=json(row.metadata_json??{}),target=json(row.applies_to_ids??[]);
  const data={id:String(row.id),code:String(row.code),description:row.description||null,discount_type:String(row.discount_type),discount_value:Number(row.discount_value),min_subtotal:n(row.min_subtotal),max_discount_cap:n(row.max_discount_cap),applies_to:String(row.applies_to),applies_to_ids:Array.isArray(target)?target.map(String):[],starts_at:iso(row.starts_at),expires_at:iso(row.expires_at),usage_limit_total:n(row.usage_limit_total),usage_limit_per_customer:n(row.usage_limit_per_customer),used_count:Number(row.used_count),redemptions:n(row.redemptions),active:bool(row.active)};
  let reason:string|null=null;
  if(row.affiliate||row.enrollment||row.legacy_account||!m||typeof m!=="object"||Object.keys(m).length)reason="managed";
  else if(!["all","product"].includes(data.applies_to)||data.usage_limit_per_customer!==null||data.applies_to==="product"&&activeProducts&&data.applies_to_ids.some(x=>!activeProducts.has(x)))reason="specialized";
  else if(data.redemptions===null||!Number.isInteger(data.used_count)||data.used_count<0||data.redemptions!==data.used_count)reason="audit_required";
  else {try{const {id:_id,usage_limit_per_customer:_pc,used_count:_u,redemptions:_r,...input}=data;couponInput(input);}catch{reason="specialized";}}
  const period=data.starts_at&&Date.parse(data.starts_at)>now?"scheduled":data.expires_at&&Date.parse(data.expires_at)<=now?"expired":data.usage_limit_total!==null&&data.used_count>=data.usage_limit_total?"exhausted":"active";
  return {...data,status:!data.active?"inactive":period,restriction:reason,can_edit:reason===null,checkout:data.applies_to==="all"&&data.usage_limit_per_customer===null&&!reason?"native_simple":"legacy",revision:hash(data)};
 }
 private async products(db:Db,s:OrderScope){const [r]=await db.query<any[]>("SELECT id,name FROM products WHERE user_id=? AND brand_id=? AND active=TRUE ORDER BY name,id LIMIT 501",[s.userId,s.brandId]);return r.map(x=>({id:String(x.id),name:String(x.name)}));}
 async list(s:OrderScope){return this.tx(async db=>{await this.brand(db,s);const related=await this.related(db);const [rows]=await db.query<any[]>(this.select(related)+" ORDER BY c.active DESC,c.created_at DESC,c.id LIMIT 201",[s.brandId]);const products=await this.products(db,s);const active=new Set(products.map(p=>p.id));return {coupons:rows.slice(0,200).map(x=>this.view(x,Date.now(),active)),truncated:rows.length>200,products:products.slice(0,500),products_truncated:products.length>500,mutation_enabled:await this.pilot(db,s)};});}
 private async checkCode(db:Db,s:OrderScope,related:any,c:string,except:string|null){
  const [r]=await db.query<any[]>("SELECT id FROM coupons WHERE brand_id=? AND UPPER(code)=? AND (?::text IS NULL OR id<>?) LIMIT 1",[s.brandId,c,except,except]);if(r.length)fail("duplicate_code",409);
  if(related.affiliate){const [a]=await db.query<any[]>("SELECT id FROM affiliates WHERE brand_id=? AND UPPER(coupon_code)=? LIMIT 1",[s.brandId,c]);if(a.length)fail("managed_coupon",409);}
  if(related.enrollment){const [a]=await db.query<any[]>("SELECT id FROM affiliate_program_enrollments WHERE brand_id=? AND UPPER(coupon_code)=? LIMIT 1",[s.brandId,c]);if(a.length)fail("managed_coupon",409);}
 }
 private async targets(db:Db,s:OrderScope,input:Input){
  for(const pid of input.applies_to_ids){const [r]=await db.query<any[]>("SELECT id FROM products WHERE id=? AND brand_id=? AND user_id=? AND active=TRUE FOR SHARE",[pid,s.brandId,s.userId]);if(r.length!==1)fail("invalid_product",409);}
 }
 private async load(db:Db,s:OrderScope,related:any,cid:string){const [r]=await db.query<any[]>(this.select(related)+" AND c.id=? FOR UPDATE OF c",[s.brandId,cid]);if(r.length!==1)fail("coupon_not_found",404);return this.view(r[0]);}
 private editable(v:ReturnType<NativeCouponSettings["view"]>){if(!v.can_edit)fail(v.restriction==="managed"?"managed_coupon":"specialized_coupon",409);}
 async create(s:OrderScope,raw:any){
  keys(raw,["operation_id","coupon"]);if(!uuid(raw.operation_id))fail("invalid_input");const input=couponInput(raw.coupon);
  return this.tx(async db=>{await this.brand(db,s,true);if(!await this.pilot(db,s,true))fail("pilot_disabled",403);
   const related=await this.related(db);if(!related.redemptions)fail("audit_unavailable",503);
   const [existing]=await db.query<any[]>(this.select(related)+" AND c.id=? FOR UPDATE OF c",[s.brandId,raw.operation_id]);
   if(existing.length){const v=this.view(existing[0]);this.editable(v);const {id:_id,usage_limit_per_customer:_pc,used_count:_u,redemptions:_r,status:_s,revision:_rev,can_edit:_e,restriction:_x,checkout:_c,...fields}=v;if(hash(couponInput(fields))===hash(input))return {coupon:v};fail("operation_conflict",409);}
   await this.checkCode(db,s,related,input.code,null);await this.targets(db,s,input);
   await db.query(`INSERT INTO coupons(id,brand_id,code,description,discount_type,discount_value,min_subtotal,max_discount_cap,applies_to,applies_to_ids,starts_at,expires_at,usage_limit_total,usage_limit_per_customer,used_count,active,metadata_json) VALUES (?,?,?,?,?,?,?,?,?,?::jsonb,?,?,?,NULL,0,?,'{}'::jsonb)`,[raw.operation_id,s.brandId,input.code,input.description,input.discount_type,input.discount_value,input.min_subtotal,input.max_discount_cap,input.applies_to,JSON.stringify(input.applies_to_ids),input.starts_at,input.expires_at,input.usage_limit_total,input.active]);
   return {coupon:await this.load(db,s,related,raw.operation_id)};
  });
 }
 async update(s:OrderScope,cid:string,raw:any){
  keys(raw,["revision","coupon"]);if(!id(cid)||typeof raw.revision!=="string"||!/^[a-f0-9]{64}$/.test(raw.revision))fail("invalid_input");const input=couponInput(raw.coupon);
  return this.tx(async db=>{await this.brand(db,s,true);if(!await this.pilot(db,s,true))fail("pilot_disabled",403);const related=await this.related(db);const old=await this.load(db,s,related,cid);this.editable(old);
   if(old.revision!==raw.revision)fail("revision_conflict",409);
   if(old.used_count>0&&input.code!==old.code)fail("used_code_immutable",409);
   if(input.usage_limit_total!==null&&input.usage_limit_total<old.used_count)fail("invalid_limit",409);
   await this.checkCode(db,s,related,input.code,cid);await this.targets(db,s,input);
   await db.query(`UPDATE coupons SET code=?,description=?,discount_type=?,discount_value=?,min_subtotal=?,max_discount_cap=?,applies_to=?,applies_to_ids=?::jsonb,starts_at=?,expires_at=?,usage_limit_total=?,active=?,updated_at=NOW() WHERE id=? AND brand_id=?`,[input.code,input.description,input.discount_type,input.discount_value,input.min_subtotal,input.max_discount_cap,input.applies_to,JSON.stringify(input.applies_to_ids),input.starts_at,input.expires_at,input.usage_limit_total,input.active,cid,s.brandId]);
   return {coupon:await this.load(db,s,related,cid)};
  });
 }
 async disable(s:OrderScope,cid:string,raw:any){
  keys(raw,["revision","confirm"]);if(!id(cid)||raw.confirm!==true||typeof raw.revision!=="string"||!/^[a-f0-9]{64}$/.test(raw.revision))fail("confirmation_required");
  return this.tx(async db=>{await this.brand(db,s,true);if(!await this.pilot(db,s,true))fail("pilot_disabled",403);const related=await this.related(db);const old=await this.load(db,s,related,cid);this.editable(old);if(old.revision!==raw.revision)fail("revision_conflict",409);
   await db.query("UPDATE coupons SET active=FALSE,updated_at=NOW() WHERE id=? AND brand_id=?",[cid,s.brandId]);return {coupon:await this.load(db,s,related,cid)};
  });
 }
}
