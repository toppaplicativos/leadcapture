import {createHash,randomUUID,randomBytes} from "crypto";
import {getPool,query,queryOne} from "../config/database";
import {resolveServerProductVolumePrice} from "./productVolumePricing";
import type {OrderScope} from "./nativeOrders";

export class OrderOperationError extends Error {
 constructor(public code:string,public status=400){super(code);}
}
const fail=(c:string,s=400):never=>{throw new OrderOperationError(c,s);};
const id=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const opId=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const hash=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const scope=(s:OrderScope)=>[s.userId,s.brandId];
const money=(v:any)=>{if(v===null||v===undefined||v==="")return NaN;const n=Number(v);return Number.isFinite(n)&&n>=0&&n<=99999999.99?Math.round(n*100):NaN;};
const object=(v:any):Record<string,any>=>{if(typeof v==="string"){try{v=JSON.parse(v);}catch{fail("invalid_metadata",409);}}return v&&typeof v==="object"&&!Array.isArray(v)?v:{};};
function allowed(raw:any,keys:string[]){if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!keys.includes(k)))fail("invalid_input");}
function text(v:any,max:number,required=false){if(v==null&&!required)return null;if(typeof v!=="string"||v.trim().length>max||(required&&!v.trim()))fail("invalid_input");return v.trim()||null;}
type Sale={customer_name:string;customer_phone:string|null;customer_email:string|null;payment_method:string;channel:string;items:{product_id:string;quantity:number}[]};
export function parseSale(raw:any):Sale {
 allowed(raw,["customer_name","customer_phone","customer_email","payment_method","channel","items"]);
 const customer_name=text(raw.customer_name,160,true)!,customer_phone=text(raw.customer_phone,25),customer_email=text(raw.customer_email,180);
 if(customer_phone&&(!/^\+?[0-9 ().-]{8,25}$/.test(customer_phone)||!/^\d{8,15}$/.test(customer_phone.replace(/\D/g,""))))fail("invalid_phone");
 if(customer_email&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(customer_email))fail("invalid_email");
 if(!["pix","cartao","boleto","desconhecido"].includes(raw.payment_method)||!["Balcão","WhatsApp","Telefone","Instagram","Outros"].includes(raw.channel))fail("invalid_input");
 if(!Array.isArray(raw.items)||raw.items.length<1||raw.items.length>30)fail("invalid_cart");
 const seen=new Set<string>(),items=raw.items.map((it:any)=>{
  allowed(it,["product_id","quantity"]);if(!id(it.product_id)||!Number.isInteger(it.quantity)||it.quantity<1||it.quantity>999||seen.has(it.product_id))fail("invalid_cart");
  seen.add(it.product_id);return {product_id:it.product_id,quantity:it.quantity};
 }).sort((a:any,b:any)=>a.product_id.localeCompare(b.product_id));
 return {customer_name,customer_phone,customer_email,payment_method:raw.payment_method,channel:raw.channel,items};
}
const guardCheck=`SELECT COUNT(*)::int AS installed FROM pg_trigger t
 WHERE t.tgname='native_order_guard' AND t.tgenabled IN ('O','A') AND NOT t.tgisinternal
 AND t.tgrelid IN (to_regclass('commerce_orders'),to_regclass('commerce_order_items'),to_regclass('commerce_order_events'),to_regclass('order_management_meta'),to_regclass('order_management_timeline'),to_regclass('order_dispatch_status'),to_regclass('stock_reservations'),to_regclass('stock_movements'))`;
const transitions:Record<string,Record<string,string>>={
 awaiting_payment:{record_payment:"paid_manual",cancel:"cancelled"},paid_manual:{prepare:"preparing"},paid_gateway_test:{prepare:"preparing"},preparing:{ready:"ready"},ready:{dispatch:"in_transit"},in_transit:{deliver:"delivered"}
};
const labels:Record<string,string>={awaiting_payment:"aguardando_pagamento",paid_manual:"pago",paid_gateway_test:"pago",preparing:"em_preparacao",ready:"em_preparacao",in_transit:"em_entrega",delivered:"entregue",cancelled:"cancelado"};
const delivery:Record<string,string>={awaiting_payment:"nao_iniciado",paid_manual:"aguardando_separacao",paid_gateway_test:"aguardando_separacao",preparing:"em_separacao",ready:"pronto_para_envio",in_transit:"saiu_para_entrega",delivered:"entregue",cancelled:"cancelado"};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
type Product={id:string;name:string;price_cents:number;quantity:number;total_cents:number;tracked:boolean;available:number|null;inventory:any;metadata:any;mirror:boolean};
export class NativeOrderOperations {
 constructor(protected pool=getPool,private one=queryOne,private many=query){}
 async capability(s:OrderScope){
  try {const row=await this.one<any>("SELECT enabled FROM native_order_pilot_brands WHERE user_id=? AND brand_id=?",scope(s));return row?.enabled===true&&Number((await this.one<any>(guardCheck))?.installed)===8;}catch{return false;}
 }
 protected async pilot(db:Db,s:OrderScope){const [rows]=await db.query<any[]>("SELECT enabled FROM native_order_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",scope(s));if(rows[0]?.enabled!==true)fail("pilot_disabled",403);const [guards]=await db.query<any[]>(guardCheck);if(Number(guards[0]?.installed)!==8)fail("pilot_disabled",403);}
 protected async tx<T>(s:OrderScope,fn:(db:Db)=>Promise<T>):Promise<T>{
  const db=await this.pool().getConnection();
  try{await db.query("BEGIN");await this.pilot(db,s);const x=await fn(db);await db.query("COMMIT");return x;}
  catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async catalog(s:OrderScope,q:string){
  if(!await this.capability(s))fail("pilot_disabled",403);
  return this.many<any[]>(`SELECT p.id,p.name,ROUND(p.price*100)::bigint AS price_cents,
    ROUND(p.promo_price*100)::bigint AS promo_cents,p.stock_quantity,p.unit
    FROM products p WHERE p.user_id=? AND p.brand_id=? AND p.active=TRUE
    AND (position(lower(?) in lower(p.name))>0 OR ?='')
    AND p.type IN ('physical','physical_product')
    AND NOT EXISTS(SELECT 1 FROM product_variants v WHERE v.product_id=p.id AND v.is_active=TRUE)
    AND COALESCE(p.metadata_json->>'availability_mode','')<>'preorder'
    AND NOT EXISTS(SELECT 1 FROM inventory i WHERE i.product_id=p.id AND (i.user_id IS DISTINCT FROM p.user_id OR i.brand_id IS DISTINCT FROM p.brand_id))
    AND NOT EXISTS(SELECT 1 FROM stock_reservations r LEFT JOIN commerce_orders o ON o.id=r.order_id AND o.user_id=r.user_id AND o.brand_id=r.brand_id WHERE r.product_id=p.id AND r.status='active' AND (r.user_id IS DISTINCT FROM p.user_id OR r.brand_id IS DISTINCT FROM p.brand_id OR r.quantity IS NULL OR r.quantity<=0 OR o.id IS NULL))
    AND NOT EXISTS(SELECT 1 FROM commerce_products m WHERE m.id=p.id AND (m.user_id IS DISTINCT FROM p.user_id OR m.brand_id IS DISTINCT FROM p.brand_id OR m.estoque IS DISTINCT FROM p.stock_quantity))
    AND ((p.stock_quantity IS NULL AND NOT EXISTS(SELECT 1 FROM inventory i WHERE i.product_id=p.id) AND NOT EXISTS(SELECT 1 FROM stock_reservations r WHERE r.product_id=p.id AND r.status='active'))
      OR (p.stock_quantity IS NOT NULL AND (SELECT COUNT(*) FROM inventory i WHERE i.product_id=p.id)=1
      AND EXISTS(SELECT 1 FROM inventory i WHERE i.product_id=p.id AND i.user_id=p.user_id AND i.brand_id=p.brand_id
        AND i.stock_current>=0 AND i.stock_reserved>=0 AND i.stock_available>=0 AND i.stock_current-i.stock_reserved=i.stock_available AND i.stock_available=p.stock_quantity AND i.stock_min=p.stock_threshold_low
        AND i.stock_reserved=(SELECT COALESCE(SUM(r.quantity),0) FROM stock_reservations r WHERE r.product_id=p.id AND r.user_id=p.user_id AND r.brand_id=p.brand_id AND r.status='active'))))
    ORDER BY p.name,p.id LIMIT 60`,[...scope(s),q,q]);
 }
 async customers(s:OrderScope,raw:string){
  if(!await this.capability(s))fail("pilot_disabled",403);
  if(!/^\+?[0-9 ().-]{10,25}$/.test(raw))fail("invalid_phone");
  const phone=raw.replace(/\D/g,"");
  if(!/^[1-9][0-9]{9,14}$/.test(phone))fail("invalid_phone");
  return this.many<any[]>("SELECT id,name,phone,email FROM clients WHERE user_id=? AND brand_id=? AND is_active=TRUE AND regexp_replace(COALESCE(phone,''),'[^0-9]','','g')=? ORDER BY name,id LIMIT 10",[...scope(s),phone]);
 }
 protected async lockProduct(db:Db,s:OrderScope,pid:string,quantity:number,price=true):Promise<Product>{
  const [rows]=await db.query<any[]>(`SELECT p.id,p.name,p.price,p.promo_price,p.unit,p.type,p.metadata_json,p.stock_quantity,p.stock_threshold_low,p.active
   FROM products p WHERE p.user_id=? AND p.brand_id=? AND p.id=? FOR UPDATE`,[...scope(s),pid]);
  const p=rows[0];if(!p||price&&p.active!==true)fail("product_unavailable",409);
  const [stockPilot]=await db.query<any[]>("SELECT to_regclass('native_inventory_pilot_products') AS pilot");
  if(stockPilot[0]?.pilot){
   const [enrolled]=await db.query<any[]>("SELECT user_id,brand_id,enabled FROM native_inventory_pilot_products WHERE product_id=? FOR SHARE",[pid]);
   if(enrolled[0]?.enabled===true){
    const [stockGuard]=await db.query<any[]>(`SELECT COUNT(*)::int AS installed FROM pg_trigger t WHERE t.tgname='native_stock_guard' AND t.tgenabled IN ('O','A') AND NOT t.tgisinternal AND t.tgrelid IN(to_regclass('products'),to_regclass('commerce_products'),to_regclass('inventory'),to_regclass('stock_reservations'),to_regclass('stock_movements'),to_regclass('inventory_movements'))`);
    if(enrolled[0].user_id!==s.userId||enrolled[0].brand_id!==s.brandId||Number(stockGuard[0]?.installed)!==6)fail("stock_reconciliation_required",409);
   }
  }
  const md=object(p.metadata_json);
  const [mirrorRows]=await db.query<any[]>("SELECT id,nome,tipo,estoque,preco,preco_promocional,ativo FROM commerce_products WHERE id=? AND user_id=? AND brand_id=? FOR UPDATE",[pid,...scope(s)]);
  const [foreignMirror]=await db.query<any[]>("SELECT 1 AS present FROM commerce_products WHERE id=? AND (user_id IS DISTINCT FROM ? OR brand_id IS DISTINCT FROM ?)",[pid,...scope(s)]);
  if(foreignMirror.length)fail("stock_reconciliation_required",409);
  const mirror=mirrorRows[0];
  if(price){
   const [variants]=await db.query<any[]>("SELECT id FROM product_variants WHERE product_id=? AND is_active=TRUE LIMIT 1",[pid]);
   if(variants.length||md.availability_mode==="preorder"||!["physical","physical_product"].includes(String(p.type)))fail("complex_product",409);
   if(mirror&&(mirror.nome!==p.name||mirror.tipo!=="fisico"||![true,1,"1","true"].includes(mirror.ativo)||money(mirror.preco)!==money(p.price)||(money(mirror.preco_promocional)>0?money(mirror.preco_promocional):null)!==(money(p.promo_price)>0?money(p.promo_price):null)))fail("catalog_reconciliation_required",409);
  }
  const [invs]=await db.query<any[]>(`SELECT * FROM inventory WHERE user_id=? AND brand_id=? AND product_id=? FOR UPDATE`,[...scope(s),pid]);
  const tracked=p.stock_quantity!==null&&p.stock_quantity!==undefined,available=tracked?Number(p.stock_quantity):null,inv=invs[0];
  // A projection alone is not authoritative. Cross-tenant or orphan active reservations
  // must be reconciled before reserving or deducting physical stock.
  const [foreignInventory]=await db.query<any[]>("SELECT id FROM inventory WHERE product_id=? AND (user_id IS DISTINCT FROM ? OR brand_id IS DISTINCT FROM ?) LIMIT 1",[pid,...scope(s)]);
  const [activeReservations]=await db.query<any[]>(`SELECT r.user_id,r.brand_id,r.quantity,r.order_id,o.id AS verified_order FROM stock_reservations r LEFT JOIN commerce_orders o ON o.id=r.order_id AND o.user_id=r.user_id AND o.brand_id=r.brand_id WHERE r.product_id=? AND r.status='active' ORDER BY r.id FOR UPDATE OF r`,[pid]);
  if(foreignInventory.length||activeReservations.some(r=>r.user_id!==s.userId||r.brand_id!==s.brandId||r.verified_order!==r.order_id||!Number.isSafeInteger(Number(r.quantity))||Number(r.quantity)<=0)||activeReservations.reduce((n,r)=>n+Number(r.quantity),0)!==(tracked?Number(inv?.stock_reserved):0))fail("stock_reconciliation_required",409);
  if(mirror&&(mirror.estoque==null?null:Number(mirror.estoque))!==available)fail("stock_reconciliation_required",409);
  if(tracked){
   if(invs.length!==1||!Number.isInteger(available)||available!<0||!Number.isInteger(Number(inv.stock_current))||!Number.isInteger(Number(inv.stock_reserved))||Number(inv.stock_reserved)<0||Number(inv.stock_current)-Number(inv.stock_reserved)!==available||Number(inv.stock_available)!==available||Number(inv.stock_min)!==Number(p.stock_threshold_low))fail("stock_reconciliation_required",409);
   if(price&&available!<quantity)fail("insufficient_stock",409);
  }else if(invs.length)fail("stock_reconciliation_required",409);
  const promo=money(p.promo_price),base=money(p.price);
  const volume=price?resolveServerProductVolumePrice({unit:p.unit,metadata:md,quantity}):null;
  const cents=volume?money(volume.itemUnitPrice):promo>0?promo:base;
  const total=volume?money(Number((volume.itemUnitPrice*quantity).toFixed(2))):cents*quantity;
  if(price&&(!Number.isSafeInteger(cents)||cents<1||!Number.isSafeInteger(total)||total<1||total>9999999999))fail("invalid_price",409);
  return {id:pid,name:String(p.name),price_cents:cents,quantity,total_cents:total,tracked,available,inventory:inv,mirror:!!mirror,metadata:volume?{pricing:{source:"volume_pricing",tier_id:volume.tier.id,unit_price_exact:volume.itemUnitPrice,measure_quantity:volume.measureQuantity}}:{pricing:{source:"catalog"}}};
 }
 private async quoteTx(db:Db,s:OrderScope,sale:Sale){
  const lines:Product[]=[];for(const i of sale.items)lines.push(await this.lockProduct(db,s,i.product_id,i.quantity));
  const items=lines.map(({id,name,price_cents,quantity,total_cents,tracked,available})=>({product_id:id,name,price_cents,quantity,total_cents,tracked,available}));
  const total=items.reduce((x,i)=>x+i.total_cents,0);if(total<1||total>9999999999)fail("invalid_total",409);
  return {items,total_cents:total,quote_revision:hash([s.userId,s.brandId,sale,items]),lines};
 }
 async quote(s:OrderScope,raw:any){const sale=parseSale(raw);return this.tx(s,async db=>{const {lines,...quote}=await this.quoteTx(db,s,sale);return quote;});}
 private async receiptTx(db:Db,s:OrderScope,op:string,fingerprint:string){
  await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native-order:"+op]);
  const [rows]=await db.query<any[]>("SELECT fingerprint,result FROM native_order_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scope(s),op]);
  if(rows.length){if(rows[0].fingerprint!==fingerprint)fail("operation_conflict",409);return object(rows[0].result);}return null;
 }
 async receipt(s:OrderScope,op:string){
  if(!opId(op))fail("invalid_operation");if(!await this.capability(s))fail("pilot_disabled",403);
  const row=await this.one<any>("SELECT result FROM native_order_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scope(s),op]);return row?object(row.result):null;
 }
 async retire(s:OrderScope,op:string,confirm:boolean){
  if(!opId(op)||confirm!==true)fail("confirmation_required");
  return this.tx(s,async db=>{
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native-order:"+op]);
   const [rows]=await db.query<any[]>("SELECT result FROM native_order_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scope(s),op]);
   if(rows.length)return object(rows[0].result);
   return this.remember(db,s,op,"retired",{order_id:"",operation_id:op,stage:"retired",revision:0});
  });
 }
 private async remember(db:Db,s:OrderScope,op:string,fingerprint:string,result:any){
  await db.query("INSERT INTO native_order_receipts(user_id,brand_id,operation_id,fingerprint,order_id,result) VALUES (?,?,?,?,?,?::jsonb)",[...scope(s),op,fingerprint,result.order_id,JSON.stringify(result)]);return result;
 }
 protected async authorizeWrite(db:Db,oid:string){await db.query("SELECT set_config('leadcapture.native_order_id',?,true)",[oid]);}
 private async event(db:Db,s:OrderScope,oid:string,stage:string,op:string,reason:"admin"|"expired"|"gateway_paid"|"gateway_expired"="admin"){
  await db.query(`INSERT INTO order_management_timeline(order_id,user_id,brand_id,status,event_key,actor_type,updated_by,payload_json)
    VALUES (?,?,?,?,?,?,?,?::jsonb)`,[oid,...scope(s),labels[stage],(reason==="expired"?"native.checkout.expired":reason==="gateway_expired"?"native.checkout.gateway_test_expired":"native.order."+stage),reason!=="admin"?"system":"admin",reason!=="admin"?null:s.userId,JSON.stringify({operation_id:op,stage,reason})]);
  await db.query("INSERT INTO native_order_notices(id,user_id,brand_id,order_id,event) VALUES (?,?,?,?,?)",[randomUUID(),...scope(s),oid,stage]);
 }
 protected async stock(db:Db,s:OrderScope,oid:string,p:Product,action:"reserve"|"confirm"|"release",origin:"native_pos"|"native_checkout"="native_pos"){
  if(!p.tracked)return;
  const i=p.inventory,q=p.quantity,current=Number(i.stock_current),reserved=Number(i.stock_reserved),available=Number(i.stock_available);
  if(action!=="reserve"){
   const [rs]=await db.query<any[]>(`SELECT id,quantity,status FROM stock_reservations WHERE user_id=? AND brand_id=? AND order_id=? AND product_id=? FOR UPDATE`,[...scope(s),oid,p.id]);
   if(rs.length!==1||rs[0].status!=="active"||Number(rs[0].quantity)!==q||reserved<q||current<q)fail("reservation_conflict",409);
   await db.query("UPDATE stock_reservations SET status=?,updated_at=NOW() WHERE id=? AND user_id=? AND brand_id=? AND order_id=?",[action==="confirm"?"confirmed":"cancelled",rs[0].id,...scope(s),oid]);
  }else{
   if(available<q)fail("insufficient_stock",409);
   await db.query("INSERT INTO stock_reservations(id,product_id,user_id,brand_id,order_id,quantity,status) VALUES (?,?,?,?,?,?,'active')",[randomUUID(),p.id,...scope(s),oid,q]);
  }
  const c=action==="confirm"?current-q:current,r=action==="reserve"?reserved+q:reserved-q,a=c-r;
  if(a<0||r<0)fail("stock_reconciliation_required",409);
  await db.query("UPDATE inventory SET stock_current=?,stock_reserved=?,stock_available=?,updated_at=NOW() WHERE id=? AND user_id=? AND brand_id=? AND product_id=?",[c,r,a,i.id,...scope(s),p.id]);
  await db.query("UPDATE products SET stock_quantity=?,stock_status=?,updated_at=NOW() WHERE id=? AND user_id=? AND brand_id=?",[a,a===0?"out_of_stock":a<=Number(i.stock_min)?"low_stock":"in_stock",p.id,...scope(s)]);
  if(p.mirror)await db.query("UPDATE commerce_products SET estoque=?,updated_at=NOW() WHERE id=? AND user_id=? AND brand_id=?",[a,p.id,...scope(s)]);
  await db.query(`INSERT INTO inventory_movements(id,product_id,user_id,brand_id,type,quantity,stock_before,stock_after,source,reference_id,reason,created_by)
   VALUES (?,?,?,?,?,?,?,?,'pedido',?,?,?)`,[randomUUID(),p.id,...scope(s),action==="reserve"?"reserva":action==="confirm"?"saida":"liberacao",q,current,c,oid,(origin==="native_checkout"?"Checkout nativo: ":"PDV nativo: ")+action,s.userId]);
  if(action!=="confirm")await db.query(`INSERT INTO stock_movements(product_id,delta,reason,balance_after,order_id,user_id,meta_json) VALUES (?,?,?,?,?,?,?::jsonb)`,[p.id,action==="reserve"?-q:q,action==="reserve"?"order:created":"order:cancelled",a,oid,s.userId,JSON.stringify({brand_id:s.brandId,source:origin})]);
 }
 async create(s:OrderScope,raw:any){
  allowed(raw,["operation_id","quote_revision","sale","confirm"]);if(!opId(raw.operation_id)||typeof raw.quote_revision!=="string"||! /^[a-f0-9]{64}$/.test(raw.quote_revision)||raw.confirm!==true)fail("confirmation_required");
  const sale=parseSale(raw.sale),op=raw.operation_id,fingerprint=hash(["create",sale,raw.quote_revision]);
  return this.tx(s,async db=>{
   const old=await this.receiptTx(db,s,op,fingerprint);if(old)return old;
   const q=await this.quoteTx(db,s,sale);if(q.quote_revision!==raw.quote_revision)fail("quote_changed",409);
   const oid=randomUUID();await this.authorizeWrite(db,oid);
   await db.query("INSERT INTO native_order_control(order_id,user_id,brand_id,stage) VALUES (?,?,?,'awaiting_payment')",[oid,...scope(s)]);
   await db.query(`INSERT INTO commerce_orders(id,user_id,brand_id,valor_total,subtotal,desconto,forma_pagamento,status_pedido,origem,customer_name,customer_phone,customer_email,checkout_token,checkout_expires_at,payment_link,data_criacao)
    VALUES (?,?,?,?,?,0,?,'aguardando_pagamento','whatsapp',?,?,?,?,NOW()-INTERVAL '1 minute',NULL,NOW())`,[oid,...scope(s),q.total_cents/100,q.total_cents/100,sale.payment_method,sale.customer_name,sale.customer_phone,sale.customer_email,randomBytes(32).toString("hex")]);
   for(const p of q.lines){
    await db.query(`INSERT INTO commerce_order_items(order_id,product_id,nome,quantidade,valor_unitario,valor_total,metadata_json) VALUES (?,?,?,?,?,?,?::jsonb)`,[oid,p.id,p.name,p.quantity,p.price_cents/100,p.total_cents/100,JSON.stringify(p.metadata)]);
    await db.query("INSERT INTO native_order_allocations(order_id,user_id,brand_id,product_id,quantity,tracked) VALUES (?,?,?,?,?,?)",[oid,...scope(s),p.id,p.quantity,p.tracked]);
    await this.stock(db,s,oid,p,"reserve");
   }
   await db.query(`INSERT INTO order_management_meta(order_id,user_id,brand_id,store_id,origin,channel,created_by,business_status,payment_status,delivery_status)
    VALUES (?,?,?,?,'manual',?,?,'aguardando_pagamento','pending','nao_iniciado')`,[oid,...scope(s),s.brandId,sale.channel,s.userId]);
   await this.event(db,s,oid,"awaiting_payment",op);
   return this.remember(db,s,op,fingerprint,{order_id:oid,stage:"awaiting_payment",revision:1,total_cents:q.total_cents,operation_id:op});
  });
 }
 async state(s:OrderScope,oid:string){
  if(!id(oid))fail("invalid_id");if(!await this.capability(s))fail("pilot_disabled",403);
  const row=await this.one<any>(`SELECT c.order_id,c.stage,c.revision,o.origem AS order_origin,ROUND(o.valor_total*100)::bigint AS total_cents
    FROM native_order_control c JOIN commerce_orders o ON o.id=c.order_id AND o.user_id=c.user_id AND o.brand_id=c.brand_id
    WHERE c.user_id=? AND c.brand_id=? AND c.order_id=?`,[...scope(s),oid]);if(!row)return null;
  let actions=Object.keys(transitions[row.stage]??{}),reservation:any={};
  let fulfillment:any={};
  if(row.order_origin==="checkout_web"){
   const table=await this.one<any>("SELECT to_regclass('native_checkout_fulfillment') AS present");
   const rows=table?.present?await this.many<any[]>("SELECT user_id,brand_id,method FROM native_checkout_fulfillment WHERE order_id=? LIMIT 2",[oid]):[];
   const method=rows.length===1&&rows[0].user_id===s.userId&&rows[0].brand_id===s.brandId&&["pickup","delivery"].includes(rows[0].method)?rows[0].method:null;
   fulfillment=method?{fulfillment:method}:{fulfillment_review:true};
   if(["ready","in_transit"].includes(row.stage)){
    if(method==="pickup")actions=["confirm_pickup"];
    else if(!method)actions=[];
   }
  }
  const table=await this.one<any>("SELECT to_regclass('native_checkout_holds') AS present");
  if(table?.present){
   const h=await this.one<any>("SELECT expires_at,state,release_reason,to_jsonb(native_checkout_holds)->>'kind' AS kind,expires_at<=clock_timestamp() AS due FROM native_checkout_holds WHERE order_id=? AND user_id=? AND brand_id=?",[oid,...scope(s)]);
   if(h){
    reservation={reservation_expires_at:new Date(h.expires_at).toISOString(),reservation_state:h.state,reservation_release_reason:h.release_reason,reservation_due:h.due===true};
    if(h.kind==="gateway_test"){
     reservation.gateway_test=true;
     const intent=await this.one<any>("SELECT state,error_code FROM native_gateway_test_intents WHERE order_id=? AND user_id=? AND brand_id=?",[oid,...scope(s)]);
     reservation.gateway_state=intent?.state??"review";
     if(h.state==="held")actions=actions.filter(a=>a!=="record_payment"&&a!=="cancel");
    }else if(h.state==="held"&&h.due===true)actions=actions.filter(a=>a!=="record_payment");
   }
  }
  let address:any={};
  const reviewTable=await this.one<any>("SELECT to_regclass('native_checkout_address_reviews') AS present");
  if(reviewTable?.present){
   const a=await this.one<any>(`SELECT r.status,f.address_json FROM native_checkout_address_reviews r JOIN native_checkout_fulfillment f ON f.order_id=r.order_id AND f.user_id=r.user_id AND f.brand_id=r.brand_id AND f.store_id=r.store_id
    WHERE r.order_id=? AND r.user_id=? AND r.brand_id=?`,[oid,...scope(s)]);
   if(a){
    address={address_status:a.status,delivery_address:typeof a.address_json==="string"?JSON.parse(a.address_json):a.address_json};
    if(a.status==="manual_review"){
     actions=actions.filter(x=>x!=="record_payment");
     if(row.stage==="awaiting_payment"&&reservation.reservation_state==="held"&&reservation.reservation_due===false&&!reservation.gateway_test)actions.unshift("confirm_address");
    }
   }
  }
  let mobManaged=false;
  if(row.order_origin==="checkout_web"&&["ready","in_transit"].includes(row.stage)){
   const tables=await this.one<any>("SELECT to_regclass('native_mob_projection_pilot_brands') AS pilot,to_regclass('mob_deliveries') AS mob");
   if(tables?.pilot&&tables?.mob){
    const opt=await this.one<any>("SELECT enabled FROM native_mob_projection_pilot_brands WHERE user_id=? AND brand_id=?",scope(s));
    if(opt?.enabled===true){
     const linked=await this.many<any[]>("SELECT id,owner_user_id,brand_id,modality FROM mob_deliveries WHERE order_id=?",[oid]);
     mobManaged=linked.length>0;
     if(mobManaged)actions=actions.filter(x=>x!=="dispatch"&&x!=="deliver"&&x!=="confirm_pickup");
    }
   }
  }
  return {...row,...reservation,...address,...fulfillment,actions,...(mobManaged?{mob_managed_delivery:true}:{})};
 }
 async notices(s:OrderScope){if(!await this.capability(s))fail("pilot_disabled",403);return this.many<any[]>("SELECT order_id,event,created_at FROM native_order_notices WHERE user_id=? AND brand_id=? ORDER BY created_at DESC,id LIMIT 30",scope(s));}
 async transition(s:OrderScope,oid:string,raw:any){
  allowed(raw,["operation_id","revision","action","confirm","payment_reference","amount_cents"]);
  if(!id(oid)||!opId(raw.operation_id)||!Number.isInteger(raw.revision)||raw.revision<1||typeof raw.action!=="string"||raw.confirm!==true)fail("confirmation_required");
  const reference=raw.action==="record_payment"?text(raw.payment_reference,100,true):null;
  if(raw.action==="record_payment"&&(!Number.isSafeInteger(raw.amount_cents)||raw.amount_cents<1))fail("invalid_amount");
  if(raw.action!=="record_payment"&&(raw.payment_reference!=null||raw.amount_cents!=null))fail("invalid_input");
  const op=raw.operation_id,fingerprint=hash(["transition",oid,raw.revision,raw.action,reference,raw.amount_cents??null]);
  return this.tx(s,db=>this.transitionLocked(db,s,oid,raw,op,fingerprint,reference));
 }
 // Only called by trusted checkout expiry/settlement services after checking
 // exact order scope and deadline. The HTTP admin route cannot choose a reason.
 protected async transitionLocked(db:Db,s:OrderScope,oid:string,raw:any,op:string,fingerprint:string,reference:string|null,reason:"admin"|"expired"|"gateway_paid"|"gateway_expired"="admin"){
   const old=await this.receiptTx(db,s,op,fingerprint);if(old)return old;
   // Control first: Mob projection and checkout settlement use this lock order.
   const [controlLock]=await db.query<any[]>("SELECT order_id FROM native_order_control WHERE order_id=? AND user_id=? AND brand_id=? FOR UPDATE",[oid,...scope(s)]);
   if(controlLock.length!==1)fail("order_not_managed",404);
   const [rows]=await db.query<any[]>(`SELECT c.stage,c.revision,o.status_pedido::text AS canonical,o.origem,o.data_pagamento,ROUND(o.valor_total*100)::bigint AS total_cents,m.business_status::text AS business,m.payment_status,m.delivery_status
    FROM native_order_control c JOIN commerce_orders o ON o.id=c.order_id AND o.user_id=c.user_id AND o.brand_id=c.brand_id
    JOIN order_management_meta m ON m.order_id=c.order_id AND m.user_id=c.user_id AND m.brand_id=c.brand_id
    WHERE c.user_id=? AND c.brand_id=? AND c.order_id=? FOR UPDATE OF c,o,m`,[...scope(s),oid]);
   const cur=rows[0];if(!cur)fail("order_not_managed",404);
   if(Number(cur.revision)!==raw.revision)fail("revision_conflict",409);
   let pickup=false;
   if(reason==="admin"&&["dispatch","deliver","confirm_pickup"].includes(raw.action)){
    if(cur.origem==="checkout_web"){
     const [table]=await db.query<any[]>("SELECT to_regclass('native_checkout_fulfillment') AS present");
     if(!table[0]?.present)fail("order_reconciliation_required",409);
     const [rows]=await db.query<any[]>("SELECT user_id,brand_id,method FROM native_checkout_fulfillment WHERE order_id=? LIMIT 2 FOR SHARE",[oid]);
     if(rows.length!==1||rows[0].user_id!==s.userId||rows[0].brand_id!==s.brandId||!["pickup","delivery"].includes(rows[0].method))fail("order_reconciliation_required",409);
     pickup=rows[0].method==="pickup";
     if(pickup!==(raw.action==="confirm_pickup"))fail("invalid_transition",409);
    }else if(raw.action==="confirm_pickup")fail("invalid_transition",409);
   }
   if(reason==="admin"&&cur.origem==="checkout_web"&&["dispatch","deliver","confirm_pickup"].includes(raw.action)){
    const [tables]=await db.query<any[]>("SELECT to_regclass('native_mob_projection_pilot_brands') AS pilot,to_regclass('mob_deliveries') AS mob");
    if(pickup&&tables[0]?.mob){
     const [linked]=await db.query<any[]>("SELECT id FROM mob_deliveries WHERE order_id=? LIMIT 2",[oid]);
     if(linked.length)fail("order_reconciliation_required",409);
    }
    if(tables[0]?.pilot&&tables[0]?.mob){
     const [opt]=await db.query<any[]>("SELECT enabled FROM native_mob_projection_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",scope(s));
     if(opt[0]?.enabled===true){
      const [linked]=await db.query<any[]>("SELECT id,owner_user_id,brand_id,modality FROM mob_deliveries WHERE order_id=?",[oid]);
      if(linked.length>1||linked.some(d=>d.owner_user_id!==s.userId||d.brand_id!==s.brandId))fail("order_reconciliation_required",409);
      if(linked.length&&linked[0].modality!=="pickup")fail("mob_managed_delivery",409);
     }
    }
   }
   const addressConfirmation=raw.action==="confirm_address"&&reason==="admin"&&cur.stage==="awaiting_payment";
   const next=addressConfirmation?"awaiting_payment":reason==="gateway_paid"&&cur.stage==="awaiting_payment"&&raw.action==="record_payment"?"paid_gateway_test":pickup&&raw.action==="confirm_pickup"&&["ready","in_transit"].includes(cur.stage)?"delivered":transitions[cur.stage]?.[raw.action];if(!next)fail("invalid_transition",409);
   const pending=cur.stage==="awaiting_payment";
   if(cur.business!==labels[cur.stage]||cur.delivery_status!==delivery[cur.stage]||cur.canonical!==(pending?"aguardando_pagamento":"pago")||cur.payment_status!==(pending?"pending":"paid")||Boolean(cur.data_pagamento)===pending)fail("order_reconciliation_required",409);
   if(raw.action==="record_payment"&&raw.amount_cents!==Number(cur.total_cents))fail("amount_mismatch",409);
   let hold:any=null;
   if(pending&&cur.origem==="checkout_web"){
    const [tables]=await db.query<any[]>("SELECT to_regclass('native_checkout_holds') AS present");
    if(tables[0]?.present){
     const [holds]=await db.query<any[]>(`SELECT *,expires_at<=clock_timestamp() AS due FROM native_checkout_holds
       WHERE order_id=? AND user_id=? AND brand_id=? FOR UPDATE`,[oid,...scope(s)]);
     hold=holds[0]??null;
     if(hold&&hold.state!=="held")fail("reservation_reconciliation_required",409);
     if(hold?.kind==="gateway_test"&&reason==="admin")fail("gateway_managed_payment",409);
     if(hold?.kind!=="gateway_test"&&(reason==="gateway_paid"||reason==="gateway_expired"))fail("gateway_managed_payment",409);
     if(hold&&hold.due&&raw.action==="record_payment"&&reason==="admin")fail("reservation_expired",409);
     if(reason==="expired"&&(!hold||hold.kind==="gateway_test"||!hold.due||raw.action!=="cancel"))fail("reservation_not_due",409);
     if(reason==="gateway_expired"&&(!hold||hold.kind!=="gateway_test"||raw.action!=="cancel"))fail("reservation_not_due",409);
    }
   }
   if(reason!=="admin"&&(!pending||!hold))fail("reservation_not_due",409);
   if(pending&&cur.origem==="checkout_web"){
    const [tables]=await db.query<any[]>("SELECT to_regclass('native_checkout_address_reviews') AS present");
    if(tables[0]?.present){
     const [addresses]=await db.query<any[]>(`SELECT r.status,r.store_id FROM native_checkout_address_reviews r JOIN native_checkout_fulfillment f ON f.order_id=r.order_id AND f.store_id=r.store_id AND f.user_id=r.user_id AND f.brand_id=r.brand_id
      WHERE r.order_id=? AND r.user_id=? AND r.brand_id=? FOR UPDATE OF r`,[oid,...scope(s)]);
     if(addresses[0]?.status==="manual_review"&&raw.action==="record_payment")fail("address_review_required",409);
     if(addressConfirmation){
      if(addresses.length!==1||addresses[0].status!=="manual_review"||!hold||hold.state!=="held"||hold.kind==="gateway_test"||hold.due||hold.store_id!==addresses[0].store_id)fail("address_review_required",409);
      const revision=Number(cur.revision)+1;
      await this.authorizeWrite(db,oid);
      await db.query("UPDATE native_checkout_address_reviews SET status='merchant_confirmed',confirmed_at=NOW(),confirmed_by=? WHERE order_id=? AND user_id=? AND brand_id=? AND status='manual_review'",[s.userId,oid,...scope(s)]);
      await db.query("UPDATE native_order_control SET revision=?,updated_at=NOW() WHERE order_id=? AND user_id=? AND brand_id=?",[revision,oid,...scope(s)]);
      await db.query(`INSERT INTO order_management_timeline(order_id,user_id,brand_id,status,event_key,actor_type,updated_by,payload_json)
       VALUES (?,?,?,'aguardando_pagamento','native.checkout.address_confirmed','admin',?, '{}'::jsonb)`,[oid,...scope(s),s.userId]);
      return this.remember(db,s,op,fingerprint,{order_id:oid,stage:cur.stage,revision,total_cents:Number(cur.total_cents),operation_id:op,address_status:"merchant_confirmed"});
     }
    }else if(addressConfirmation)fail("address_review_required",409);
   }else if(addressConfirmation)fail("address_review_required",409);


   if(reference){
    await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":payment-reference:"+reference.toLowerCase()]);
    const [dupes]=await db.query<any[]>("SELECT order_id FROM native_order_control WHERE user_id=? AND brand_id=? AND lower(btrim(payment_reference))=lower(btrim(?)) AND order_id<>?",[...scope(s),reference,oid]);
    if(dupes.length)fail("payment_reference_used",409);
   }
   await this.authorizeWrite(db,oid);
   if(pending){
    const [alloc]=await db.query<any[]>("SELECT product_id,quantity,tracked FROM native_order_allocations WHERE user_id=? AND brand_id=? AND order_id=? ORDER BY product_id",[...scope(s),oid]);
    if(!alloc.length)fail("reservation_conflict",409);
    for(const a of alloc){const p=await this.lockProduct(db,s,a.product_id,Number(a.quantity),false);if(p.tracked!==a.tracked)fail("stock_reconciliation_required",409);await this.stock(db,s,oid,p,next==="cancelled"?"release":"confirm",cur.origem==="checkout_web"?"native_checkout":"native_pos");}
    await db.query("UPDATE commerce_orders SET status_pedido=?,data_pagamento="+(next==="cancelled"?"NULL":"NOW()")+",updated_at=NOW() WHERE id=? AND user_id=? AND brand_id=?",[next==="cancelled"?"cancelado":"pago",oid,...scope(s)]);
    if(hold){
     let couponReleased=false;
     if(next==="cancelled"){
      // The historical redemption stays immutable. Release the usage cap
      // exactly once, only for a native checkout that never became paid.
      const [fulfillment]=await db.query<any[]>("SELECT coupon_id FROM native_checkout_fulfillment WHERE order_id=? AND store_id=? AND user_id=? AND brand_id=? FOR UPDATE",[oid,hold.store_id,...scope(s)]);
      if(fulfillment.length!==1)fail("reservation_reconciliation_required",409);
      if(fulfillment[0].coupon_id){
       const [redemptions]=await db.query<any[]>("SELECT coupon_id FROM coupon_redemptions WHERE order_id=? AND coupon_id=? FOR SHARE",[oid,fulfillment[0].coupon_id]);
       if(redemptions.length!==1||hold.coupon_released_at)fail("reservation_reconciliation_required",409);
       const [updated]=await db.query<{affectedRows:number}>("UPDATE coupons SET used_count=used_count-1,updated_at=NOW() WHERE id=? AND brand_id=? AND used_count>0",[fulfillment[0].coupon_id,s.brandId]);
       if(updated.affectedRows!==1)fail("reservation_reconciliation_required",409);
       couponReleased=true;
      }
     }
     await db.query(`UPDATE native_checkout_holds SET state=?,release_reason=?,coupon_released_at=CASE WHEN ? THEN NOW() ELSE coupon_released_at END,updated_at=NOW()
       WHERE order_id=? AND user_id=? AND brand_id=? AND state='held'`,[next==="cancelled"?"released":"settled",next==="cancelled"?((reason==="expired"||reason==="gateway_expired")?"expired":"cancelled"):null,couponReleased,oid,...scope(s)]);
    }

   }
   const paid=next!=="cancelled";
   await db.query("UPDATE order_management_meta SET business_status=?,payment_status=?,delivery_status=?,updated_at=NOW() WHERE order_id=? AND user_id=? AND brand_id=?",[labels[next],paid?"paid":"pending",delivery[next],oid,...scope(s)]);
   if(paid){
    const logistic=next==="in_transit"?"em_rota":delivery[next];
    const [ds]=await db.query<any[]>(`SELECT user_id,brand_id,logistic_status::text AS logistic_status FROM order_dispatch_status WHERE order_id=? FOR UPDATE`,[oid]);
    if(next==="paid_manual"||next==="paid_gateway_test"){
     if(ds.length)fail("dispatch_conflict",409);
     await db.query("INSERT INTO order_dispatch_status(order_id,user_id,brand_id,logistic_status) VALUES (?,?,?,?)",[oid,...scope(s),logistic]);
    }else{
     const exp=cur.stage==="in_transit"?"em_rota":delivery[cur.stage];
     if(ds.length!==1||ds[0].user_id!==s.userId||ds[0].brand_id!==s.brandId||ds[0].logistic_status!==exp)fail("dispatch_conflict",409);
     await db.query("UPDATE order_dispatch_status SET logistic_status=?,updated_at=NOW() WHERE order_id=? AND user_id=? AND brand_id=?",[logistic,oid,...scope(s)]);
    }
   }
   const revision=Number(cur.revision)+1;
   await db.query("UPDATE native_order_control SET stage=?,revision=?,payment_reference=COALESCE(?,payment_reference),updated_at=NOW() WHERE order_id=? AND user_id=? AND brand_id=?",[next,revision,reference,oid,...scope(s)]);
   await this.event(db,s,oid,next,op,reason);
   return this.remember(db,s,op,fingerprint,{order_id:oid,stage:next,revision,total_cents:Number(cur.total_cents),operation_id:op});
 }
}

