import {createHash,createHmac,timingSafeEqual,randomUUID,randomBytes} from "crypto";
import {getPool} from "../config/database";
import {NativeOrderOperations,OrderOperationError} from "./nativeOrderOperations";
import {validSlug,storeSql,listingSql,product} from "./nativeStorefront";

type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
const reject=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const hash=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const secret=(v:any)=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const checkoutKey=()=>{const key=process.env.NATIVE_PUBLIC_CHECKOUT_KEY;if(!key||! /^[a-f0-9]{64}$/.test(key))reject("checkout_disabled",403);return key!;};
function issueOperation(storeId:string){
 const payload=Math.floor(Date.now()/1000).toString(16).padStart(8,"0")+randomBytes(12).toString("hex");
 return payload+createHmac("sha256",checkoutKey()).update(storeId+":"+payload).digest("hex").slice(0,32);
}
function verifyOperation(storeId:string,operation:string){
 if(!secret(operation))reject("invalid_operation");
 const payload=operation.slice(0,32),sig=createHmac("sha256",checkoutKey()).update(storeId+":"+payload).digest("hex").slice(0,32);
 if(!timingSafeEqual(Buffer.from(sig),Buffer.from(operation.slice(32))))reject("invalid_operation");
 const age=Math.floor(Date.now()/1000)-parseInt(payload.slice(0,8),16);
 if(age< -60)reject("invalid_operation");
 return age;
}
const id=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const keys=(v:any,allowed:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!allowed.includes(k)))reject("invalid_input");};
const clean=(v:any,max:number,min=1):string=>{if(typeof v!=="string"||v.trim().length<min||v.trim().length>max||/[\x00-\x1f\x7f]/.test(v))reject("invalid_input");return v.trim();};
const json=(v:any)=>typeof v==="string"?JSON.parse(v):v;
const cents=(v:any)=>v==null||v===""?NaN:Math.round(Number(v)*100);
const asInt=(v:any)=>Number.isSafeInteger(v)&&v>=0;
export function parseCheckout(v:any){
 keys(v,["items","customer","fulfillment","coupon","payment","consent","store_id"]);
 if(!id(v.store_id)||v.consent!==true||!["pix","cartao"].includes(v.payment))reject("invalid_input");
 if(!Array.isArray(v.items)||!v.items.length||v.items.length>12)reject("invalid_cart");
 const seen=new Set();
 const items=v.items.map((x:any)=>{keys(x,["listing_id","quantity","price_cents"]);
  if(!id(x.listing_id)||seen.has(x.listing_id)||!Number.isInteger(x.quantity)||x.quantity<1||x.quantity>20||!asInt(x.price_cents)||x.price_cents<1||x.price_cents>99999999900)reject("invalid_cart");
  seen.add(x.listing_id);return {listing_id:x.listing_id,quantity:x.quantity,price_cents:x.price_cents};
 }).sort((a:any,b:any)=>a.listing_id.localeCompare(b.listing_id)) as {listing_id:string;quantity:number;price_cents:number}[];
 keys(v.customer,["name","phone","email"]);
 const name=clean(v.customer.name,160,2),phone=clean(v.customer.phone,25);
 if(!/^\+?[0-9 ().-]{10,25}$/.test(phone)||!/^\d{10,13}$/.test(phone.replace(/\D/g,"")))reject("invalid_phone");
 const email=clean(v.customer.email??"",180,0);if(email&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))reject("invalid_email");
 keys(v.fulfillment,["method","cep","street","number","district","city","state","complement"]);
 const method=v.fulfillment.method;
 let address:Record<string,string>={};
 if(method==="pickup"){if(Object.keys(v.fulfillment).length!==1)reject("invalid_address");}
 else if(method==="delivery"){
  const f=v.fulfillment,cep=clean(f.cep,9).replace("-",""),state=clean(f.state,2).toUpperCase();
  if(!/^\d{8}$/.test(cep)||!["AC","AL","AP","AM","BA","CE","DF","ES","GO","MA","MT","MS","MG","PA","PB","PR","PE","PI","RJ","RN","RS","RO","RR","SC","SP","SE","TO"].includes(state))reject("invalid_address");
  address={cep,street:clean(f.street,140),number:clean(f.number,20),district:clean(f.district,100),city:clean(f.city,100),state,complement:clean(f.complement??"",100,0)};
 }else reject("invalid_address");
 const coupon=clean(v.coupon??"",64,0).toUpperCase();if(coupon&&!/^[A-Z0-9_-]{1,64}$/.test(coupon))reject("invalid_coupon");
 return {store_id:v.store_id as string,items,customer:{name,phone:phone.replace(/\D/g,""),email},fulfillment:{method,address},coupon,payment:v.payment as string,consent:true};
}
type Input=ReturnType<typeof parseCheckout>;

// Independent opt-in; no public write path exists without these registry entries,
// database guards and server flag. Never treat a quote as a reservation or a payment.
export class NativeCheckout extends NativeOrderOperations{
 private async transaction<T>(fn:(db:Db)=>Promise<T>):Promise<T>{
  const db=await this.pool().getConnection();
  try{await db.query("BEGIN");const result=await fn(db);await db.query("COMMIT");return result;}
  catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async store(db:Db,slug:string,storeId:string){
  if(!validSlug(slug)||!id(storeId))reject("invalid_store");
  const [matches]=await db.query<any[]>(storeSql,[slug,slug]);
  if(matches.length!==1||matches[0].id!==storeId)reject("store_not_found",404);
  const s=matches[0];
  const [lock]=await db.query<any[]>(`SELECT s.id,s.brand_json,to_jsonb(s)->'settings_json' AS settings_json FROM storefront_stores s JOIN brand_units b ON b.id=s.brand_id
   WHERE s.id=? AND s.owner_user_id=? AND s.brand_id=? AND s.status='active' AND b.user_id=s.owner_user_id AND b.status='active' FOR SHARE OF s,b`,[s.id,s.owner_user_id,s.brand_id]);
  if(lock.length!==1)reject("store_not_found",404);
  return {id:s.id,userId:s.owner_user_id,brandId:s.brand_id,storeOpen:json(lock[0].brand_json)?.status!=="fechado",collectEmail:json(lock[0].settings_json)?.checkout?.collect_email===true};
 }
 private async policy(db:Db,s:{id:string;userId:string;brandId:string;storeOpen:boolean;collectEmail:boolean}){
  if(!s.storeOpen)reject("store_closed",409);
  if(process.env.NATIVE_PUBLIC_CHECKOUT_ENABLED!=="true")reject("checkout_disabled",403);
  checkoutKey();
  await this.pilot(db,s);
  const [rows]=await db.query<any[]>("SELECT * FROM native_checkout_pilot_stores WHERE store_id=? AND user_id=? AND brand_id=? AND enabled=TRUE FOR UPDATE",[s.id,s.userId,s.brandId]);
  if(rows.length!==1)reject("checkout_disabled",403);
  const [clubTable]=await db.query<any[]>("SELECT to_regclass('subscriber_club_config') AS present");
  if(clubTable[0]?.present){
   const [club]=await db.query<any[]>("SELECT enabled FROM subscriber_club_config WHERE brand_id=? FOR SHARE",[s.brandId]);
   if(club.some(x=>x.enabled===true))reject("checkout_disabled",403);
  }
  const row=rows[0];let payments=json(row.payment_methods);const prefixes=json(row.delivery_prefixes),pickup=typeof row.pickup_address==="string"?row.pickup_address.trim():"";
  const delivery=Array.isArray(prefixes)&&prefixes.length>0&&prefixes.length<=100&&prefixes.every((p:any)=>typeof p==="string"&&/^\d{5}$/.test(p))&&row.delivery_cents!=null&&asInt(Number(row.delivery_cents));
  if(!pickup&&!delivery||!Array.isArray(payments)||!payments.length||payments.some((x:any)=>!["pix","cartao"].includes(x)))reject("checkout_disabled",403);
  // Intersect the registered manual pilot methods with exact brand preferences.
  // An account-level legacy row must never enable a different brand's methods.
  const [tables]=await db.query<any[]>("SELECT to_regclass('payment_settings') AS settings,to_regclass('payment_methods_config') AS methods");
  const account=s.userId+"::"+s.brandId;
  const bool=(v:any)=>v===true||v===1||v==="1"||v==="true";
  if(tables[0]?.settings){
   const [pref]=await db.query<any[]>("SELECT default_currency,allow_pix,allow_card FROM payment_settings WHERE account_id=? FOR SHARE",[account]);
   if(pref.length>1)reject("checkout_disabled",403);
   if(pref.length){
    if(pref[0].default_currency!=="BRL")reject("checkout_disabled",403);
    payments=payments.filter((m:string)=>bool(pref[0][m==="pix"?"allow_pix":"allow_card"]));
   }
  }
  if(tables[0]?.methods){
   const [configured]=await db.query<any[]>("SELECT method_type,enabled,fee_fixed,fee_percentage,interest_percentage FROM payment_methods_config WHERE account_id=? FOR SHARE",[account]);
   for(const m of payments){const rows=configured.filter(x=>x.method_type===(m==="pix"?"pix":"card"));if(rows.length>1)reject("checkout_disabled",403);}
   // Specialized surcharge/interest configurations stay with the original checkout.
   payments=payments.filter((m:string)=>{const r=configured.find(x=>x.method_type===(m==="pix"?"pix":"card"));return !r||bool(r.enabled)&&Number(r.fee_fixed)===0&&Number(r.fee_percentage)===0&&Number(r.interest_percentage)===0;});
  }
  if(!payments.length)reject("payment_unavailable",409);
  let holdMinutes:number|null=null;
  if(process.env.NATIVE_CHECKOUT_HOLDS_ENABLED==="true"){
   const [holds]=await db.query<any[]>("SELECT hold_minutes FROM native_checkout_hold_pilot_stores WHERE store_id=? AND user_id=? AND brand_id=? AND enabled=TRUE FOR SHARE",[s.id,s.userId,s.brandId]);
   if(holds.length>1)reject("checkout_disabled",403);
   if(holds[0]){holdMinutes=Number(holds[0].hold_minutes);if(!Number.isInteger(holdMinutes)||holdMinutes<5||holdMinutes>60)reject("checkout_disabled",403);}
  }
  return {pickup:pickup.slice(0,400),prefixes:delivery?prefixes:[],delivery:delivery?Number(row.delivery_cents):null,limit:Number(row.pending_limit),payments:payments as string[],collectEmail:s.collectEmail,holdMinutes};
 }
 async options(slug:string,storeId:string){
  return this.transaction(async db=>{
   const s=await this.store(db,slug,storeId),p=await this.policy(db,s);
   await this.releaseOneDue(db,s);
   return {store_id:s.id,pickup_address:p.pickup||null,delivery:p.delivery!==null,payments:p.payments,payment_timing:"manual",coupon:"simple",collect_email:p.collectEmail,...(p.holdMinutes?{reservation_minutes:p.holdMinutes}:{})};
  });
 }
 private async quoteLocked(db:Db,s:{id:string;userId:string;brandId:string},p:Awaited<ReturnType<NativeCheckout["policy"]>>,input:Input){
  const shipping=input.fulfillment.method==="pickup"?(p.pickup?0:null):p.delivery!==null&&p.prefixes.includes(input.fulfillment.address.cep.slice(0,5))?p.delivery:null;
  if(shipping===null)throw new OrderOperationError("delivery_unavailable",409);
  if(!p.payments.includes(input.payment))reject("payment_unavailable",409);
  if(p.collectEmail&&!input.customer.email)reject("email_required",400);
  // Lock public listing identities; lock products and all stock projections in the
  // same sorted order used by the existing administrative order transaction.
  const [locked]=await db.query<any[]>(`SELECT id FROM storefront_products WHERE store_id=? AND is_active=TRUE AND id IN (${input.items.map(()=>"?").join(",")}) ORDER BY id FOR SHARE`,[s.id,...input.items.map(i=>i.listing_id)]);
  if(locked.length!==input.items.length)reject("cart_changed",409);
  const [rows]=await db.query<any[]>(listingSql,[s.id,s.userId,s.brandId]);
  const mapped=input.items.map(i=>{const row=rows.slice(0,500).find(r=>r.id===i.listing_id);if(!row)reject("cart_changed",409);return {i,row};}).sort((a,b)=>String(a.row.source_id).localeCompare(String(b.row.source_id)));
  if(new Set(mapped.map(x=>x.row.source_id)).size!==mapped.length)reject("cart_changed",409);
  const lines:Awaited<ReturnType<NativeCheckout["lockProduct"]>>[]=[];
  for(const {i,row} of mapped){
   const projection=product(row);
   if(!projection.cart_eligible||projection.price_cents!==i.price_cents||i.quantity>projection.purchase_limit)reject("cart_changed",409);
   const [enrolled]=await db.query<any[]>("SELECT enabled FROM native_inventory_pilot_products WHERE product_id=? AND user_id=? AND brand_id=? FOR SHARE",[row.source_id,s.userId,s.brandId]);
   if(enrolled[0]?.enabled!==true)reject("cart_changed",409);
   const line=await this.lockProduct(db,s,row.source_id,i.quantity);
   const [advanced]=await db.query<any[]>(`SELECT to_jsonb(p)->'configurator_json' AS configurator,to_jsonb(p)->'bundle_items_json' AS bundle,
    to_jsonb(p)->'service_config_json' AS service,to_jsonb(p)->'currency_prices_json' AS currencies,p.metadata_json AS metadata
    FROM products p WHERE p.id=? AND p.user_id=? AND p.brand_id=?`,[row.source_id,s.userId,s.brandId]);
   const extra=advanced[0],notEmpty=(x:any)=>{const v=json(x);return v!=null&&(typeof v!=="object"||Object.keys(v).length>0);};
   if(!extra||[extra.configurator,extra.bundle,extra.service,extra.currencies].some(notEmpty)||["configurator","bundle_items","currency_prices","service_config"].some(k=>notEmpty(json(extra.metadata)?.[k])))reject("cart_changed",409);
   const [tables]=await db.query<any[]>("SELECT to_regclass('price_tables') AS tables,to_regclass('price_table_items') AS items");
   if(tables[0]?.tables&&tables[0]?.items){
    const [prices]=await db.query<any[]>("SELECT 1 AS present FROM price_table_items i JOIN price_tables t ON t.id=i.price_table_id WHERE i.product_id=? AND t.user_id=? AND t.brand_id=? AND t.active=TRUE LIMIT 1",[row.source_id,s.userId,s.brandId]);
    if(prices.length)reject("cart_changed",409);
   }
   if(!line.tracked||line.price_cents!==i.price_cents||line.total_cents!==i.price_cents*i.quantity)reject("cart_changed",409);
   lines.push(line);
  }
  // Re-read after obtaining product locks to catch a concurrent price, stock or
  // metadata change; cart-eligible has stricter public conditions than the PDV.
  const [fresh]=await db.query<any[]>(listingSql,[s.id,s.userId,s.brandId]);
  for(const {i,row} of mapped){
   const r=fresh.slice(0,500).find(x=>x.id===i.listing_id&&x.source_id===row.source_id);
   if(!r)reject("cart_changed",409);const value=product(r);
   if(!value.cart_eligible||value.price_cents!==i.price_cents||i.quantity>value.purchase_limit)reject("cart_changed",409);
  }
  const subtotal=lines.reduce((a,x)=>a+x.total_cents,0);if(subtotal<1||subtotal>9999999999)reject("invalid_total");
  let discount=0,couponId:string|null=null;
  if(input.coupon){
   // Only non-targeted, no per-customer-limit, non-affiliate coupons. Verified
   // identity/affiliate/club discounts remain on the original checkout.
   const [rows]=await db.query<any[]>(`SELECT *, (starts_at IS NULL OR starts_at<=NOW()) AND (expires_at IS NULL OR expires_at>NOW()) AS in_window
    FROM coupons WHERE brand_id=? AND UPPER(code)=? FOR UPDATE`,[s.brandId,input.coupon]);
   const c=rows[0];
   if(rows.length!==1||c.active!==true||c.in_window!==true||c.applies_to!=="all"||c.usage_limit_per_customer!=null||c.used_count==null||!asInt(Number(c.used_count))||c.usage_limit_total!=null&&(!asInt(Number(c.usage_limit_total))||Number(c.used_count)>=Number(c.usage_limit_total)))reject("coupon_unavailable",409);
   const [affiliate]=await db.query<any[]>("SELECT id FROM affiliates WHERE brand_id=? AND UPPER(coupon_code)=? AND status='active' LIMIT 1",[s.brandId,input.coupon]);
   if(affiliate.length)reject("coupon_unavailable",409);
   if(c.min_subtotal!=null&&subtotal<cents(c.min_subtotal))reject("coupon_unavailable",409);
   const value=Number(c.discount_value);
   if(!Number.isFinite(value)||value<=0||c.discount_type==="percentage"&&value>100||!["fixed","percentage"].includes(c.discount_type))reject("coupon_unavailable",409);
   discount=c.discount_type==="fixed"?cents(value):Math.round(subtotal*value/100);
   if(c.max_discount_cap!=null)discount=Math.min(discount,cents(c.max_discount_cap));
   discount=Math.min(discount,subtotal);if(!asInt(discount)||discount<1)reject("coupon_unavailable",409);
   couponId=c.id;
  }
  const total=subtotal-discount+shipping;if(total<1||total>9999999999)reject("invalid_total");
  const result={store_id:s.id,items:mapped.map(({i,row},n)=>({listing_id:i.listing_id,name:lines[n].name,quantity:i.quantity,price_cents:i.price_cents,total_cents:lines[n].total_cents})),subtotal_cents:subtotal,discount_cents:discount,shipping_cents:shipping,total_cents:total,payment_timing:"manual",pickup_address:input.fulfillment.method==="pickup"?p.pickup:null,...(p.holdMinutes?{reservation_minutes:p.holdMinutes}:{})};
  return {lines,couponId,result:{...result,quote_revision:hash([s,input,result,couponId])}};
 }
 async publicQuote(slug:string,raw:any){const input=parseCheckout(raw);return this.transaction(async db=>{const s=await this.store(db,slug,input.store_id),p=await this.policy(db,s);await this.releaseOneDue(db,s);return {...(await this.quoteLocked(db,s,p,input)).result,operation:issueOperation(s.id)};});}
 private async operation(db:Db,s:{id:string;userId:string;brandId:string},key:string){
  await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.id,key]);
  const [rows]=await db.query<any[]>("SELECT fingerprint,result FROM native_checkout_receipts WHERE store_id=? AND user_id=? AND brand_id=? AND operation_hash=?",[s.id,s.userId,s.brandId,key]);
  return rows[0]??null;
 }
 private async hold(db:Db,s:{id:string;userId:string;brandId:string},orderId:string){
  const [tables]=await db.query<any[]>("SELECT to_regclass('native_checkout_holds') AS present");
  if(!tables[0]?.present)return null;
  const [rows]=await db.query<any[]>(`SELECT *,expires_at<=clock_timestamp() AS due FROM native_checkout_holds WHERE order_id=? AND store_id=? AND user_id=? AND brand_id=?`,[orderId,s.id,s.userId,s.brandId]);
  return rows[0]??null;
 }
 private async expireLocked(db:Db,s:{id:string;userId:string;brandId:string},orderId:string){
  // Lock canonical order first: admin transitions use the same lock order.
  const [rows]=await db.query<any[]>(`SELECT c.stage,c.revision FROM native_order_control c JOIN native_checkout_holds h ON h.order_id=c.order_id AND h.user_id=c.user_id AND h.brand_id=c.brand_id
    WHERE c.order_id=? AND c.user_id=? AND c.brand_id=? AND h.store_id=? FOR UPDATE OF c`,[orderId,s.userId,s.brandId,s.id]);
  if(rows[0]?.stage!=="awaiting_payment")return false;
  const hold=await this.hold(db,s,orderId);
  if(!hold||hold.state!=="held"||!hold.due)return false;
  await this.pilot(db,s);
  const op=hash(["native-checkout-expiry",orderId]).slice(0,32);
  const raw={revision:Number(rows[0].revision),action:"cancel",operation_id:op,confirm:true};
  await this.transitionLocked(db,s,orderId,raw,op,hash(["expiry",orderId]),null,"expired");
  return true;
 }
 private async releaseOneDue(db:Db,s:{id:string;userId:string;brandId:string}){
  const [tables]=await db.query<any[]>("SELECT to_regclass('native_checkout_holds') AS present");
  if(!tables[0]?.present)return;
  // At most one unrelated due hold per public interaction. An independent
  // bounded worker can drain the remaining queue. Never lock the hold before
  // the canonical order row, and never touch another brand/store.
  await db.query("SAVEPOINT native_checkout_expiry_sweep");
  try {
   const [rows]=await db.query<any[]>(`SELECT c.order_id FROM native_order_control c JOIN native_checkout_holds h ON h.order_id=c.order_id AND h.user_id=c.user_id AND h.brand_id=c.brand_id
     WHERE h.store_id=? AND h.user_id=? AND h.brand_id=? AND h.state='held' AND h.expires_at<=clock_timestamp() AND c.stage='awaiting_payment'
     ORDER BY h.expires_at,h.order_id FOR UPDATE OF c SKIP LOCKED LIMIT 1`,[s.id,s.userId,s.brandId]);
   if(rows[0])await this.expireLocked(db,s,rows[0].order_id);
   await db.query("RELEASE SAVEPOINT native_checkout_expiry_sweep");
  } catch {
   // Keep the inconsistent hold reserved, but don't make unrelated browsing
   // fail. The worker reports review and the pending limit remains enforced.
   await db.query("ROLLBACK TO SAVEPOINT native_checkout_expiry_sweep");
   await db.query("RELEASE SAVEPOINT native_checkout_expiry_sweep");
  }
 }
 async expireDue(limit=10){
  if(process.env.NATIVE_CHECKOUT_HOLD_WORKER_ENABLED!=="true")reject("hold_worker_disabled",403);
  if(!Number.isInteger(limit)||limit<1||limit>20)reject("invalid_limit");
  const due=await this.transaction(async db=>{
   const [rows]=await db.query<any[]>(`SELECT h.order_id,h.store_id,h.user_id,h.brand_id FROM native_checkout_holds h
    JOIN native_order_control c ON c.order_id=h.order_id AND c.user_id=h.user_id AND c.brand_id=h.brand_id
    WHERE h.state='held' AND h.expires_at<=clock_timestamp() AND c.stage='awaiting_payment' ORDER BY h.expires_at,h.order_id LIMIT ?`,[limit]);
   return rows;
  });
  let released=0,review=0;
  for(const r of due){
   try{if(await this.transaction(db=>this.expireLocked(db,{id:r.store_id,userId:r.user_id,brandId:r.brand_id},r.order_id)))released++;}
   catch{review++;}
  }
  return {checked:due.length,released,review};
 }
 private async receiptStatus(db:Db,s:{id:string;userId:string;brandId:string},result:any){
  if(result.stage==="retired")return result;
  let hold=await this.hold(db,s,result.order_id);
  if(hold?.state==="held"&&hold.due){
   // Only on operator-enabled holds. If stock reconciliation cannot be
   // verified, fail this response and keep the durable receipt for recovery.
   await this.expireLocked(db,s,result.order_id);
   hold=await this.hold(db,s,result.order_id);
  }
  const [control]=await db.query<any[]>("SELECT stage FROM native_order_control WHERE order_id=? AND user_id=? AND brand_id=?",[result.order_id,s.userId,s.brandId]);
  if(control.length!==1)reject("checkout_unavailable",503);
  return {...result,stage:control[0].stage,...(hold?{reservation_expires_at:new Date(hold.expires_at).toISOString(),reservation_state:hold.state,reservation_release_reason:hold.release_reason}: {})};
 }
 async recover(slug:string,raw:any){
  keys(raw,["store_id","operation","retire"]);if(!secret(raw.operation)||typeof raw.retire!=="boolean")reject("invalid_operation");
  const key=hash(raw.operation);
  return this.transaction(async db=>{const s=await this.store(db,slug,raw.store_id);const age=verifyOperation(s.id,raw.operation);const old=await this.operation(db,s,key);if(old){
    return this.receiptStatus(db,s,json(old.result));
   }
   if(age>900)return {stage:"retired"};
   if(!raw.retire)return {stage:"unknown"};
   await this.policy(db,s);
   const result={stage:"retired"};
   await db.query("INSERT INTO native_checkout_receipts(store_id,user_id,brand_id,operation_hash,fingerprint,result) VALUES (?,?,?,?,?,?::jsonb)",[s.id,s.userId,s.brandId,key,"retired",JSON.stringify(result)]);return result;
  });
 }
 async submit(slug:string,raw:any){
  keys(raw,["operation","quote_revision","checkout","confirm"]);if(!secret(raw.operation)||!secret(raw.quote_revision)||raw.confirm!==true)reject("confirmation_required");
  const input=parseCheckout(raw.checkout),key=hash(raw.operation),fingerprint=hash([key,input,raw.quote_revision]);
  return this.transaction(async db=>{
   const s=await this.store(db,slug,input.store_id),age=verifyOperation(s.id,raw.operation),old=await this.operation(db,s,key);
   if(old){if(old.fingerprint!==fingerprint)reject("operation_conflict",409);return this.receiptStatus(db,s,json(old.result));}
   if(age>900)reject("quote_expired",409);
   const p=await this.policy(db,s);
   await this.releaseOneDue(db,s);
   // Bound unpaid orders per explicitly enrolled storefront; no unbounded anonymous stock holds.
   const [pending]=await db.query<any[]>(`SELECT COUNT(*)::int AS count FROM native_checkout_receipts r JOIN native_order_control c ON c.order_id=r.order_id AND c.user_id=r.user_id AND c.brand_id=r.brand_id WHERE r.store_id=? AND r.user_id=? AND r.brand_id=? AND c.stage='awaiting_payment'`,[s.id,s.userId,s.brandId]);
   if(Number(pending[0]?.count)>=p.limit)reject("checkout_busy",409);
   const q=await this.quoteLocked(db,s,p,input);if(verifyOperation(s.id,raw.operation)>900)reject("quote_expired",409);if(q.result.quote_revision!==raw.quote_revision)reject("quote_changed",409);
   const oid=randomUUID();await this.authorizeWrite(db,oid);
   const buyer=input.customer;
   await db.query("INSERT INTO native_order_control(order_id,user_id,brand_id,stage) VALUES (?,?,?,'awaiting_payment')",[oid,s.userId,s.brandId]);
   await db.query(`INSERT INTO commerce_orders(id,user_id,brand_id,valor_total,subtotal,desconto,cupom_codigo,forma_pagamento,status_pedido,origem,customer_name,customer_phone,customer_email,checkout_token,checkout_expires_at,payment_link,data_criacao)
     VALUES (?,?,?,?,?,?,?,?,'aguardando_pagamento','checkout_web',?,?,?,?,NOW()-INTERVAL '1 minute',NULL,NOW())`,[oid,s.userId,s.brandId,q.result.total_cents/100,q.result.subtotal_cents/100,q.result.discount_cents/100,input.coupon||null,input.payment,buyer.name,buyer.phone,buyer.email||null,randomBytes(32).toString("hex")]);
   for(const line of q.lines){
    await db.query("INSERT INTO commerce_order_items(order_id,product_id,nome,quantidade,valor_unitario,valor_total,metadata_json) VALUES (?,?,?,?,?,?,?::jsonb)",[oid,line.id,line.name,line.quantity,line.price_cents/100,line.total_cents/100,JSON.stringify(line.metadata)]);
    await db.query("INSERT INTO native_order_allocations(order_id,user_id,brand_id,product_id,quantity,tracked) VALUES (?,?,?,?,?,TRUE)",[oid,s.userId,s.brandId,line.id,line.quantity]);
    await this.stock(db,s,oid,line,"reserve","native_checkout");
   }
   if(q.couponId){
    await db.query("UPDATE coupons SET used_count=used_count+1,updated_at=NOW() WHERE id=? AND brand_id=?",[q.couponId,s.brandId]);
    await db.query("INSERT INTO coupon_redemptions(coupon_id,order_id,customer_id,subtotal,discount_applied) VALUES (?,?,NULL,?,?)",[q.couponId,oid,q.result.subtotal_cents/100,q.result.discount_cents/100]);
   }
   const address=input.fulfillment.method==="pickup"?{pickup_address:p.pickup}:input.fulfillment.address;
   const note=input.fulfillment.method==="pickup"?"Retirada: "+p.pickup:"Entrega: "+Object.values(address).filter(Boolean).join(", ");
   await db.query(`INSERT INTO order_management_meta(order_id,user_id,brand_id,store_id,origin,channel,business_status,payment_status,delivery_status,notes)
     VALUES (?,?,?,?,'site','site','aguardando_pagamento','pending','nao_iniciado',?)`,[oid,s.userId,s.brandId,s.id,note]);
   await db.query("INSERT INTO native_checkout_fulfillment(order_id,store_id,user_id,brand_id,method,address_json,shipping_cents,coupon_id) VALUES (?,?,?,?,?,?::jsonb,?,?)",[oid,s.id,s.userId,s.brandId,input.fulfillment.method,JSON.stringify(address),q.result.shipping_cents,q.couponId]);
   await db.query(`INSERT INTO order_management_timeline(order_id,user_id,brand_id,status,event_key,actor_type,payload_json) VALUES (?,?,?,'aguardando_pagamento','native.checkout.created','customer','{}'::jsonb)`,[oid,s.userId,s.brandId]);
   await db.query("INSERT INTO native_order_notices(id,user_id,brand_id,order_id,event) VALUES (?,?,?,?,'awaiting_payment')",[randomUUID(),s.userId,s.brandId,oid]);
   let holdResult:Record<string,any>={};
   if(p.holdMinutes){
    await db.query(`INSERT INTO native_checkout_holds(order_id,store_id,user_id,brand_id,expires_at)
      VALUES (?,?,?,?,clock_timestamp()+make_interval(mins=>?))`,[oid,s.id,s.userId,s.brandId,p.holdMinutes]);
    const hold=await this.hold(db,s,oid);if(!hold)reject("checkout_unavailable",503);
    holdResult={reservation_expires_at:new Date(hold.expires_at).toISOString(),reservation_state:"held",reservation_release_reason:null};
   }
   const result={order_id:oid,stage:"awaiting_payment",total_cents:q.result.total_cents,store_id:s.id,payment_timing:"manual",...holdResult};
   await db.query("INSERT INTO native_checkout_receipts(store_id,user_id,brand_id,operation_hash,fingerprint,order_id,result) VALUES (?,?,?,?,?,?,?::jsonb)",[s.id,s.userId,s.brandId,key,fingerprint,oid,JSON.stringify(result)]);
   return result;
  });
 }
}
