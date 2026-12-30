import { randomUUID } from "crypto";
import { lockNativeMobProjection, applyNativeMobProjection } from "./nativeMobProjection";

type Connection = {
  query<T = any>(sql: string, args?: any[]): Promise<[T, { affectedRows?: number; rowCount?: number }]>;
};
type Pool = { getConnection(): Promise<Connection & { release(): void }> };
type Scope = { ownerUserId: string; brandId: string; orderId?: string; modality?: "own" | "pickup" | "third_party"; nativeDispatch?: boolean; nativeMobEnabled?: boolean };
type NativeDispatch = { status:"ready_for_dispatch"; modality:"own"; address:string; customerName:string; customerPhone:string; customerEmail:string|null; productsTotal:number; deliveryFee:number; paymentMethod:string };
const dispatchConflict=():never=>{throw Error("native_dispatch_reconciliation_required");};
function canonicalAddress(raw:any):string {
  if(typeof raw==="string"){try{raw=JSON.parse(raw);}catch{throw Error("native_dispatch_address_required");}}
  const limits:Record<string,number>={cep:8,street:140,number:20,district:100,city:100,state:2,complement:100};
  if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!Object.hasOwn(limits,k)))throw Error("native_dispatch_address_required");
  const parts:Record<string,string>={};
  for(const [k,max] of Object.entries(limits)){
    const value=raw[k]??(k==="complement"?"":null);
    if(typeof value!=="string"||value.length>max||(!value.trim()&&k!=="complement")||/[\x00-\x1f\x7f]/.test(value))throw Error("native_dispatch_address_required");
    parts[k]=value.trim();
  }
  if(!/^\d{8}$/.test(parts.cep)||!(/^[A-Z]{2}$/.test(parts.state)))throw Error("native_dispatch_address_required");
  return [parts.street,parts.number,parts.district,parts.city+" - "+parts.state,parts.cep,parts.complement].filter(Boolean).join(", ");
}
type Event = { deliveryId: string; fromStatus: string | null; toStatus: string; actorType: string; actorId?: string; courierId?: string; lat?: number; lng?: number; source?: string; deviceInfo?: string; note?: string };
const rows = async (db: Connection, sql: string, args: any[] = []) => (await db.query<any[]>(sql, args))[0];

export async function mobTransaction<T>(pool: Pool, action: (db: Connection) => Promise<T>): Promise<T> {
  const db = await pool.getConnection();
  try {
    await db.query("BEGIN");
    const result = await action(db);
    await db.query("COMMIT");
    return result;
  } catch (error) {
    await db.query("ROLLBACK").catch(() => undefined);
    throw error;
  } finally {
    db.release();
  }
}

export async function appendMobEvent(db: Connection, event: Event): Promise<string> {
  const eventId = randomUUID();
  await db.query(
    "INSERT INTO mob_delivery_events (id, delivery_id, from_status, to_status, actor_type, actor_id, courier_id, lat, lng, source, device_info, note) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    [eventId, event.deliveryId, event.fromStatus, event.toStatus, event.actorType, event.actorId || null,
      event.courierId || null, event.lat ?? null, event.lng ?? null, event.source || null, event.deviceInfo || null, event.note || null]
  );
  return eventId;
}

// All order-linked creation uses the same commerce order row as the
// expedition journal; no new UNIQUE constraint or legacy deduplication here.
export async function createMobDeliveryReceipt(
  db: Connection, scope: Scope, id: string, status: string,
  insertDelivery: (db: Connection, native?:NativeDispatch) => Promise<unknown>
): Promise<{ id: string; created: boolean; nativeManaged?:boolean }> {
  let native:NativeDispatch|undefined;
  if (scope.orderId) {
    // All opted-in native checkout paths lock control first, then commerce
    // order, metadata and dispatch. Same ordering as inverse projection.
    const [tables] = await rows(db, "SELECT to_regclass('native_mob_projection_pilot_brands') AS pilot,to_regclass('native_order_control') AS control,to_regclass('native_checkout_fulfillment') AS fulfillment");
    let control:any=null,enrolled=false;
    if(tables?.pilot){
      const [pilot]=await rows(db,"SELECT enabled FROM native_mob_projection_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",[scope.ownerUserId,scope.brandId]);
      enrolled=pilot?.enabled===true;
      if(enrolled&&(!tables.control||!tables.fulfillment))dispatchConflict();
    }
    if(tables?.control){
      const controls=await rows(db,"SELECT order_id,user_id,brand_id,stage FROM native_order_control WHERE order_id=? FOR UPDATE",[scope.orderId]);
      if(controls.length&&(controls.length!==1||controls[0].user_id!==scope.ownerUserId||controls[0].brand_id!==scope.brandId))dispatchConflict();
      control=controls[0]??null;
    }
    const order = (await rows(db, "SELECT id,status_pedido,data_pagamento,to_jsonb(commerce_orders) AS canonical FROM commerce_orders WHERE id=? AND user_id=? AND brand_id=? FOR UPDATE",
      [scope.orderId, scope.ownerUserId, scope.brandId]))[0];
    if (!order) throw new Error("mob_order_not_found");
    const meta = (await rows(db, "SELECT user_id,brand_id,business_status,payment_status,to_jsonb(order_management_meta) AS canonical FROM order_management_meta WHERE order_id=? FOR SHARE", [scope.orderId]))[0];
    if (meta && (meta.user_id !== scope.ownerUserId || meta.brand_id !== scope.brandId)) throw new Error("mob_order_scope_conflict");
    const nativeManaged=!!control&&order.canonical?.origem==="checkout_web";
    let fulfillment:any=null;
    if(nativeManaged){
      if(!enrolled||!tables.fulfillment)throw Error("native_dispatch_disabled");
      const fs=await rows(db,"SELECT method,user_id,brand_id,store_id,address_json,shipping_cents FROM native_checkout_fulfillment WHERE order_id=? FOR SHARE",[scope.orderId]);
      if(fs.length!==1||fs[0].user_id!==scope.ownerUserId||fs[0].brand_id!==scope.brandId)dispatchConflict();
      fulfillment=fs[0];
      if(fulfillment.method==="pickup")throw Error("native_dispatch_pickup");
      if(fulfillment.method!=="delivery")dispatchConflict();
    }
    const existing = await rows(db, "SELECT id,owner_user_id,brand_id,modality,status FROM mob_deliveries WHERE order_id=? ORDER BY id", [scope.orderId]);
    if (existing.some(row => row.owner_user_id !== scope.ownerUserId || row.brand_id !== scope.brandId) || existing.length > 1)
      throw new Error("mob_order_reconciliation_required");
    if (existing.length === 1) {
      if(nativeManaged&&(existing[0].modality!=="own"||["payment_pending","order_received","payment_approved","preparing"].includes(existing[0].status)))dispatchConflict();
      return { id: String(existing[0].id), created: false, ...(nativeManaged?{nativeManaged:true}:{}) };
    }
    if(nativeManaged){
      if(!scope.nativeDispatch)throw Error("native_dispatch_explicit_required");
      if(!scope.nativeMobEnabled)throw Error("native_dispatch_disabled");
      if(control.stage!=="ready")throw Error("native_dispatch_not_ready");
      const [orderPilot]=await rows(db,"SELECT enabled FROM native_order_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",[scope.ownerUserId,scope.brandId]);
      const [guard]=await rows(db,"SELECT COUNT(*)::int AS installed FROM pg_trigger t WHERE t.tgname='native_order_guard' AND t.tgenabled IN ('O','A') AND NOT t.tgisinternal AND t.tgrelid IN (to_regclass('commerce_orders'),to_regclass('commerce_order_items'),to_regclass('commerce_order_events'),to_regclass('order_management_meta'),to_regclass('order_management_timeline'),to_regclass('order_dispatch_status'),to_regclass('stock_reservations'),to_regclass('stock_movements'))");
      const ds=await rows(db,"SELECT user_id,brand_id,logistic_status::text AS logistic FROM order_dispatch_status WHERE order_id=? FOR UPDATE",[scope.orderId]);
      if(orderPilot?.enabled!==true||Number(guard?.installed)!==8||String(order.status_pedido)!=="pago"||!order.data_pagamento||meta?.payment_status!=="paid"||meta?.business_status!=="em_preparacao"||meta?.canonical?.delivery_status!=="pronto_para_envio"||ds.length!==1||ds[0].user_id!==scope.ownerUserId||ds[0].brand_id!==scope.brandId||ds[0].logistic!=="pronto_para_envio")dispatchConflict();
      const [reviewTable]=await rows(db,"SELECT to_regclass('native_checkout_address_reviews') AS present");
      if(reviewTable?.present){
        const reviews=await rows(db,"SELECT user_id,brand_id,store_id,status FROM native_checkout_address_reviews WHERE order_id=? FOR SHARE",[scope.orderId]);
        if(reviews.length&&(reviews.length!==1||reviews[0].user_id!==scope.ownerUserId||reviews[0].brand_id!==scope.brandId||reviews[0].store_id!==fulfillment.store_id||!["cep_matched","merchant_confirmed"].includes(reviews[0].status)))throw Error("native_dispatch_address_required");
      }
      const co=order.canonical, shipping=Number(fulfillment.shipping_cents), total=Math.round(Number(co.valor_total)*100);
      if(!Number.isSafeInteger(shipping)||shipping<0||!Number.isSafeInteger(total)||total<=shipping||!["pix","cartao"].includes(co.forma_pagamento)||typeof co.customer_name!=="string"||!co.customer_name.trim()||typeof co.customer_phone!=="string"||!/^\d{10,13}$/.test(co.customer_phone))dispatchConflict();
      native={status:"ready_for_dispatch",modality:"own",address:canonicalAddress(fulfillment.address_json),customerName:co.customer_name,customerPhone:co.customer_phone,customerEmail:typeof co.customer_email==="string"?co.customer_email:null,productsTotal:(total-shipping)/100,deliveryFee:shipping/100,paymentMethod:co.forma_pagamento};
      status=native.status;
    }
    if (["cancelado","entregue"].includes(String(order.status_pedido)) ||
        ["cancelado","entregue"].includes(String(meta?.business_status)) ||
        ["cancelled","delivered"].includes(status))
      throw new Error("mob_order_terminal");
    // Draft/pending deliveries can be prepared, but cannot enter the
    // paid/dispatch queue merely because a caller asserted payment.
    if (!["order_received","payment_pending"].includes(status)) {
      const state = String(meta?.business_status ?? order.status_pedido);
      const paid = meta ? meta.payment_status === "paid" : Boolean(order.data_pagamento);
      if (!paid || !["pago","em_preparacao","em_entrega"].includes(state)) throw new Error("mob_order_payment_not_confirmed");
      if (!["payment_approved","preparing","ready_for_dispatch","awaiting_courier"].includes(status))
        throw new Error("mob_order_invalid_initial_status");
    }
  }
  await insertDelivery(db,native);
  await appendMobEvent(db, { deliveryId: id, fromStatus: null, toStatus: status, actorType: "system", source: "create_delivery", note: "Corrida criada" });
  return { id, created: true, ...(native?{nativeManaged:true}:{}) };
}

// Proof checks are performed by the service before entering this transaction.
// A subsequent change to status or assignment invalidates that snapshot.
// Status update and event commit (or roll back) together.
export async function commitMobStatusEvent(db: Connection, snapshot: {
  id: string; owner_user_id: string; brand_id: string; status: string; courier_id?: string | null; order_id?: string | null;
}, event: Event, assignments: string[], params: any[]): Promise<boolean> {
  if (snapshot.id !== event.deliveryId || snapshot.status !== event.fromStatus) throw new Error("mob_status_snapshot_conflict");
  const projection = await lockNativeMobProjection(db, snapshot, event.toStatus);
  const current = (await rows(db, "SELECT status,courier_id,order_id FROM mob_deliveries WHERE id=? AND owner_user_id=? AND brand_id=? FOR UPDATE",
    [snapshot.id, snapshot.owner_user_id, snapshot.brand_id]))[0];
  if (!current || (projection && current.order_id !== snapshot.order_id) || (current.courier_id ?? null) !== (snapshot.courier_id ?? null)) throw new Error("mob_status_snapshot_conflict");
  if (current.status === event.toStatus) return false;
  if (current.status !== snapshot.status) throw new Error("mob_status_snapshot_conflict");
  const [, result] = await db.query("UPDATE mob_deliveries SET " + assignments.join(", ") + " WHERE id=?", [...params, snapshot.id]);
  if ((result.affectedRows ?? result.rowCount) !== 1) throw new Error("mob_status_snapshot_conflict");
  const eventId = await appendMobEvent(db, event);
  if (projection) await applyNativeMobProjection(db, projection, snapshot, eventId);
  return true;
}


