import { randomUUID } from "crypto";
import { lockNativeMobProjection, applyNativeMobProjection } from "./nativeMobProjection";

type Connection = {
  query<T = any>(sql: string, args?: any[]): Promise<[T, { affectedRows?: number; rowCount?: number }]>;
};
type Pool = { getConnection(): Promise<Connection & { release(): void }> };
type Scope = { ownerUserId: string; brandId: string; orderId?: string; modality?: "own" | "pickup" | "third_party" };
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
  insertDelivery: (db: Connection) => Promise<unknown>
): Promise<{ id: string; created: boolean }> {
  if (scope.orderId) {
    const order = (await rows(db, "SELECT id,status_pedido,data_pagamento FROM commerce_orders WHERE id=? AND user_id=? AND brand_id=? FOR UPDATE",
      [scope.orderId, scope.ownerUserId, scope.brandId]))[0];
    if (!order) throw new Error("mob_order_not_found");
    const meta = (await rows(db, "SELECT user_id,brand_id,business_status,payment_status FROM order_management_meta WHERE order_id=? FOR SHARE", [scope.orderId]))[0];
    if (meta && (meta.user_id !== scope.ownerUserId || meta.brand_id !== scope.brandId)) throw new Error("mob_order_scope_conflict");
    // Enrolled native checkout orders must honor the already-confirmed
    // fulfillment choice, not infer delivery from Mob's default mode.
    let checkoutPickup: boolean | null = null;
    const [tables] = await rows(db, "SELECT to_regclass('native_mob_projection_pilot_brands') AS pilot,to_regclass('native_checkout_fulfillment') AS fulfillment");
    if (tables?.pilot && tables?.fulfillment) {
      const [pilot] = await rows(db, "SELECT enabled FROM native_mob_projection_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE", [scope.ownerUserId,scope.brandId]);
      if (pilot?.enabled === true) {
        const linkedFulfillment = await rows(db, "SELECT user_id,brand_id,method FROM native_checkout_fulfillment WHERE order_id=? FOR SHARE", [scope.orderId]);
        if (linkedFulfillment.length && (linkedFulfillment.length !== 1 ||
            linkedFulfillment[0].user_id !== scope.ownerUserId || linkedFulfillment[0].brand_id !== scope.brandId ||
            (linkedFulfillment[0].method === "pickup") !== (scope.modality === "pickup"))) {
          throw new Error("mob_order_fulfillment_conflict");
        }
        if (linkedFulfillment.length === 1) checkoutPickup = linkedFulfillment[0].method === "pickup";
      }
    }
    const existing = await rows(db, "SELECT id,owner_user_id,brand_id,modality FROM mob_deliveries WHERE order_id=? ORDER BY id", [scope.orderId]);
    if (existing.some(row => row.owner_user_id !== scope.ownerUserId || row.brand_id !== scope.brandId) || existing.length > 1)
      throw new Error("mob_order_reconciliation_required");
    if (existing.length === 1) {
      if (checkoutPickup !== null && (existing[0].modality === "pickup") !== checkoutPickup) throw new Error("mob_order_fulfillment_conflict");
      return { id: String(existing[0].id), created: false };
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
  await insertDelivery(db);
  await appendMobEvent(db, { deliveryId: id, fromStatus: null, toStatus: status, actorType: "system", source: "create_delivery", note: "Corrida criada" });
  return { id, created: true };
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

