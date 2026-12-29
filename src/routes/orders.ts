import { Router, Response, NextFunction } from "express";
import { isNativeManagedOrder } from "../services/nativeOrderGuard";
import { AuthRequest } from "../middleware/auth";
import { requirePermission } from "../middleware/permissions";
import { BrandUnitsService } from "../services/brandUnits";
import { CommerceService, CommerceOrderStatus } from "../services/commerce";
import { FlowExecutorService } from "../services/flowExecutor";
import { query, queryOne, update } from "../config/database";
import { OrderManagementService } from "../services/orderManagement";
import { InventoryService } from "../services/inventory";
import { InstanceManager } from "../core/instanceManager";
import { logger } from "../utils/logger";

const inventoryService = new InventoryService();

type BusinessOrderStatus =
  | "novo"
  | "aguardando_pagamento"
  | "pago"
  | "em_preparacao"
  | "em_entrega"
  | "entregue"
  | "cancelado";

type OrderOrigin = "site" | "manual" | "whatsapp" | "api";

const router = Router();

const commerceService = new CommerceService();
const brandUnitsService = new BrandUnitsService();
const omsService = new OrderManagementService();

router.use((req: AuthRequest, res: Response, next: NextFunction) => {
  const method = String(req.method || "GET").toUpperCase();
  const perm =
    method === "GET" || method === "HEAD"
      ? "orders:read"
      : method === "DELETE"
        ? "orders:delete"
        : "orders:write";
  return requirePermission(perm)(req, res, next);
});

router.use(async (req: AuthRequest, res, next) => {
  if (["GET","HEAD","OPTIONS"].includes(req.method)) return next();
  try {
    const parts=req.path.split("/").filter(Boolean);
    const target=parts[0]==="oms"&&parts[1]!=="templates"?parts[1]:parts.length>1&&parts[0]!=="oms"?parts[0]:null;
    const ids=parts[0]==="bulk-status"&&Array.isArray(req.body?.order_ids)?req.body.order_ids.slice(0,500).map(String):target?[target]:[];
    const uid=String(req.user?.userId||"");
    const brand=ids.length?await resolveBrandId(req):null;
    for(const id of ids) if(uid&&brand&&await isNativeManagedOrder(id,uid,brand)) return res.status(409).json({error:"Pedido gerenciado pelo PDV nativo."});
    next();
  } catch { res.status(503).json({error:"Não foi possível verificar a operação do pedido."}); }
});

let schemaReady = false;
let schemaPromise: Promise<void> | null = null;

async function ensureOrdersSchema(): Promise<void> {
  if (schemaReady) return;
  if (schemaPromise) {
    await schemaPromise;
    return;
  }

  schemaPromise = (async () => {
    await query(`
      CREATE TABLE IF NOT EXISTS order_management_meta (
        order_id VARCHAR(36) PRIMARY KEY,
        user_id VARCHAR(36) NOT NULL,
        brand_id VARCHAR(36) NULL,
        store_id VARCHAR(36) NULL,
        origin ENUM('site','manual','whatsapp','api') NOT NULL DEFAULT 'site',
        channel VARCHAR(40) NULL,
        created_by VARCHAR(36) NULL,
        business_status ENUM('novo','aguardando_pagamento','pago','em_preparacao','em_entrega','entregue','cancelado') NOT NULL DEFAULT 'novo',
        payment_status VARCHAR(24) NOT NULL DEFAULT 'pending',
        delivery_status VARCHAR(32) NOT NULL DEFAULT 'nao_iniciado',
        notes TEXT NULL,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        KEY idx_order_meta_user_brand (user_id, brand_id, business_status),
        KEY idx_order_meta_channel (channel)
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    `);

    await query(`
      CREATE TABLE IF NOT EXISTS order_management_timeline (
        id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
        order_id VARCHAR(36) NOT NULL,
        user_id VARCHAR(36) NOT NULL,
        brand_id VARCHAR(36) NULL,
        status VARCHAR(50) NOT NULL,
        event_key VARCHAR(80) NULL,
        actor_type ENUM('system','admin','customer','automation') NOT NULL DEFAULT 'system',
        updated_by VARCHAR(36) NULL,
        payload_json JSON NULL,
        timestamp TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        KEY idx_order_timeline_order (order_id),
        KEY idx_order_timeline_user_brand (user_id, brand_id)
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci
    `);

    // Migrations adicionais — colunas opcionais adicionadas após o DDL inicial
    const ensureMetaColumn = async (col: string, ddl: string) => {
      try {
        const [rows] = await query<any[]>(
          `SELECT 1 FROM information_schema.columns
           WHERE table_name = 'order_management_meta' AND column_name = ? LIMIT 1`, [col]
        );
        if (!Array.isArray(rows) || rows.length === 0) {
          await query(`ALTER TABLE order_management_meta ADD COLUMN ${ddl}`);
        }
      } catch { /* ignora se já existir */ }
    };
    await ensureMetaColumn("seller_name",          "seller_name VARCHAR(255) NULL");
    await ensureMetaColumn("scheduled_at",         "scheduled_at DATETIME NULL");
    await ensureMetaColumn("agent_instance_id",    "agent_instance_id VARCHAR(255) NULL");
    await ensureMetaColumn("attributed_channel",   "attributed_channel VARCHAR(100) NULL");
    await ensureMetaColumn("attributed_to",        "attributed_to VARCHAR(255) NULL");

    schemaReady = true;
  })().finally(() => {
    schemaPromise = null;
  });

  await schemaPromise;
}

function normalizePaymentStatus(value: unknown): "pending" | "paid" | "failed" | "refunded" {
  const v = String(value || "").trim().toLowerCase();
  if (["paid", "pago"].includes(v)) return "paid";
  if (["failed", "erro", "falhou"].includes(v)) return "failed";
  if (["refunded", "estornado"].includes(v)) return "refunded";
  return "pending";
}

function normalizeBusinessStatus(value: unknown): BusinessOrderStatus {
  const v = String(value || "").trim().toLowerCase();
  if (["novo", "new"].includes(v)) return "novo";
  if (["aguardando_pagamento", "aguardando pagamento", "pending_payment"].includes(v)) return "aguardando_pagamento";
  if (["pago", "paid", "aprovado", "approved"].includes(v)) return "pago";
  if (["em_preparacao", "em preparação", "preparacao", "preparing"].includes(v)) return "em_preparacao";
  if (["em_entrega", "saiu_para_entrega", "saiu para entrega", "delivery"].includes(v)) return "em_entrega";
  if (["entregue", "delivered", "concluido", "concluído"].includes(v)) return "entregue";
  if (["cancelado", "canceled", "cancelled"].includes(v)) return "cancelado";
  return "novo";
}

function businessToCommerceStatus(status: BusinessOrderStatus): CommerceOrderStatus {
  if (status === "cancelado") return "cancelado";
  if (status === "aguardando_pagamento") return "aguardando_pagamento";
  // Store exact status in status_pedido for PostgreSQL compat (meta table may not exist)
  return status as unknown as CommerceOrderStatus;
}

function commerceToBusinessStatus(status: string): BusinessOrderStatus {
  const v = String(status || "").trim().toLowerCase();
  // Recognize all business statuses stored directly in commerce_orders
  const known: Record<string, BusinessOrderStatus> = {
    novo: "novo", aguardando_pagamento: "aguardando_pagamento", pago: "pago",
    em_preparacao: "em_preparacao", em_entrega: "em_entrega", entregue: "entregue",
    cancelado: "cancelado", estornado: "cancelado", abandonado: "aguardando_pagamento",
  };
  return known[v] || "novo";
}

function commerceOriginToOrderOrigin(origem: unknown): OrderOrigin {
  const v = String(origem || "").trim().toLowerCase();
  if (v === "whatsapp") return "whatsapp";
  if (v === "checkout_web") return "site";
  return "site";
}

function channelFromOrigin(origin: OrderOrigin): string {
  if (origin === "manual") return "Manual";
  if (origin === "api") return "API";
  if (origin === "whatsapp") return "WhatsApp";
  return "Site";
}

function getRequestedBrandId(req: any): string | null {
  const fromHeader = String(req.headers["x-brand-id"] || "").trim();
  if (fromHeader) return fromHeader;
  const fromQuery = String((req.query || {}).brand_id || "").trim();
  if (fromQuery) return fromQuery;
  const body = (req.body || {}) as Record<string, any>;
  const fromBody = String(body.brand_id || body.brandId || "").trim();
  if (fromBody) return fromBody;
  return null;
}

async function resolveBrandId(req: AuthRequest): Promise<string | null> {
  const userId = req.user?.userId as string | undefined;
  if (!userId) return null;
  return brandUnitsService.resolveActiveBrandId(userId, getRequestedBrandId(req));
}

async function ensureOrderMeta(input: {
  orderId: string;
  userId: string;
  brandId: string | null;
  storeId?: string | null;
  origin: OrderOrigin;
  createdBy?: string | null;
  businessStatus?: BusinessOrderStatus;
  paymentStatus?: "pending" | "paid" | "failed" | "refunded";
  deliveryStatus?: string;
  notes?: string | null;
  extraFields?: Record<string, any>;
}): Promise<void> {
  // Two-step upsert to avoid PostgreSQL ON CONFLICT ambiguity issues
  try {
    if (await isNativeManagedOrder(input.orderId)) return;
    await ensureOrdersSchema();
    const existing = await queryOne<{ order_id: string }>(
      `SELECT order_id FROM order_management_meta WHERE order_id = ? LIMIT 1`,
      [input.orderId]
    );

    const extra = input.extraFields || {};
    const extraSetClauses = Object.keys(extra).map(k => `${k} = ?`).join(", ");
    const extraValues = Object.values(extra);

    if (existing) {
      await update(
        `UPDATE order_management_meta SET
          user_id = ?, brand_id = ?, store_id = ?,
          origin = ?, channel = ?, business_status = ?,
          payment_status = ?, delivery_status = ?,
          updated_at = CURRENT_TIMESTAMP
          ${extraSetClauses ? ", " + extraSetClauses : ""}
        WHERE order_id = ?`,
        [
          input.userId,
          input.brandId || null,
          input.storeId || input.brandId || null,
          input.origin,
          channelFromOrigin(input.origin),
          input.businessStatus || "novo",
          input.paymentStatus || "pending",
          input.deliveryStatus || "nao_iniciado",
          ...extraValues,
          input.orderId,
        ]
      );
    } else {
      const extraCols = Object.keys(extra).length ? ", " + Object.keys(extra).join(", ") : "";
      const extraPlaceholders = Object.keys(extra).length ? ", " + Object.keys(extra).map(() => "?").join(", ") : "";
      await query(
        `INSERT INTO order_management_meta (
          order_id, user_id, brand_id, store_id, origin, channel, created_by,
          business_status, payment_status, delivery_status, notes${extraCols}
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?${extraPlaceholders})`,
        [
          input.orderId,
          input.userId,
          input.brandId || null,
          input.storeId || input.brandId || null,
          input.origin,
          channelFromOrigin(input.origin),
          input.createdBy || null,
          input.businessStatus || "novo",
          input.paymentStatus || "pending",
          input.deliveryStatus || "nao_iniciado",
          input.notes || null,
          ...extraValues,
        ]
      );
    }
  } catch (err: any) { logger.warn(`ensureOrderMeta failed: ${err.message}`); }
}

async function appendTimeline(input: {
  orderId: string;
  userId: string;
  brandId: string | null;
  status: string;
  eventKey?: string;
  actorType?: "system" | "admin" | "customer" | "automation";
  updatedBy?: string | null;
  payload?: Record<string, unknown>;
}): Promise<void> {
  await ensureOrdersSchema();
  await query(
    `INSERT INTO order_management_timeline (
      order_id, user_id, brand_id, status, event_key, actor_type, updated_by, payload_json
    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)` ,
    [
      input.orderId,
      input.userId,
      input.brandId || null,
      input.status,
      input.eventKey || null,
      input.actorType || "system",
      input.updatedBy || null,
      input.payload ? JSON.stringify(input.payload) : null,
    ]
  );
}

function deriveLifecycleState(status: BusinessOrderStatus): {
  paymentStatus: "pending" | "paid" | "failed" | "refunded";
  deliveryStatus: string;
} {
  return {
    paymentStatus:
      status === "cancelado" ? "failed" : ["pago", "em_preparacao", "em_entrega", "entregue"].includes(status) ? "paid" : "pending",
    deliveryStatus:
      status === "em_entrega"
        ? "saiu_para_entrega"
        : status === "entregue"
        ? "entregue"
        : status === "em_preparacao"
        ? "em_preparacao"
        : status === "cancelado"
        ? "cancelado"
        : "nao_iniciado",
  };
}

async function getCurrentBusinessStatus(orderId: string): Promise<BusinessOrderStatus | null> {
  await ensureOrdersSchema();
  // commerce_orders is the source of truth (meta upsert may fail on PostgreSQL)
  const order = await queryOne<{ status_pedido?: string }>(
    "SELECT status_pedido FROM commerce_orders WHERE id = ? LIMIT 1",
    [orderId]
  );
  if (order?.status_pedido) return commerceToBusinessStatus(order.status_pedido);
  // Fallback to meta
  const meta = await queryOne<{ business_status?: string }>(
    "SELECT business_status FROM order_management_meta WHERE order_id = ? LIMIT 1",
    [orderId]
  );
  return meta?.business_status ? normalizeBusinessStatus(meta.business_status) : null;
}

function ensureAllowedTransition(currentStatus: BusinessOrderStatus | null, nextStatus: BusinessOrderStatus): void {
  if (!currentStatus || currentStatus === nextStatus) return;
  if (!omsService.canTransition(currentStatus as any, nextStatus as any)) {
    throw new Error(`Invalid status transition: ${currentStatus} -> ${nextStatus}`);
  }
}

async function fireOrderEvents(
  userId: string,
  eventName: string,
  payload: Record<string, unknown>
): Promise<void> {
  const executor = FlowExecutorService.get();
  const underscored = eventName.split(".").join("_");
  await Promise.allSettled([
    executor.fire(eventName, userId, payload),
    executor.fire(underscored, userId, payload),
  ]);
}

router.get("/dashboard", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });

    await ensureOrdersSchema();
    const brandId = await resolveBrandId(req);
    const brandClause = brandId ? "o.brand_id = ?" : "o.brand_id IS NULL";
    const params = brandId ? [userId, brandId] : [userId];

    const totals = await queryOne<any>(
      `SELECT
        SUM(CASE WHEN DATE(o.created_at) = CURDATE() THEN o.valor_total ELSE 0 END) AS faturamento_dia,
        SUM(CASE WHEN DATE(o.created_at) = CURDATE() THEN 1 ELSE 0 END) AS pedidos_novos,
        AVG(NULLIF(o.valor_total, 0)) AS ticket_medio,
        SUM(CASE WHEN COALESCE(m.business_status, 'novo') = 'cancelado' THEN 1 ELSE 0 END) AS pedidos_cancelados,
        AVG(CASE
          WHEN COALESCE(m.business_status, '') = 'entregue' THEN TIMESTAMPDIFF(HOUR, o.created_at, o.updated_at)
          ELSE NULL
        END) AS tempo_medio_entrega_horas
      FROM commerce_orders o
      LEFT JOIN order_management_meta m ON m.order_id = o.id
      WHERE o.user_id = ? AND ${brandClause}`,
      params
    );

    res.json({
      success: true,
      indicators: {
        faturamento_dia: Number(totals?.faturamento_dia || 0),
        pedidos_novos: Number(totals?.pedidos_novos || 0),
        conversao: null,
        ticket_medio: Number(totals?.ticket_medio || 0),
        pedidos_cancelados: Number(totals?.pedidos_cancelados || 0),
        tempo_medio_ate_entrega_horas: totals?.tempo_medio_entrega_horas ? Number(totals.tempo_medio_entrega_horas) : null,
      },
    });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to load orders dashboard" });
  }
});

router.get("/curation", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });

    await ensureOrdersSchema();
    const brandId = await resolveBrandId(req);
    const brandClause = brandId ? "o.brand_id = ?" : "o.brand_id IS NULL";
    const params = brandId ? [userId, brandId] : [userId];

    const duplicateCandidates = await query<any[]>(
      `SELECT customer_phone, DATE_FORMAT(created_at, '%Y-%m-%d %H:%i') as minute_key, COUNT(*) AS total
       FROM commerce_orders o
       WHERE o.user_id = ? AND ${brandClause}
         AND COALESCE(customer_phone, '') <> ''
         AND created_at >= DATE_SUB(NOW(), INTERVAL 48 HOUR)
       GROUP BY customer_phone, minute_key
       HAVING COUNT(*) > 1
       ORDER BY total DESC
       LIMIT 20`,
      params
    );

    const stalePayments = await queryOne<any>(
      `SELECT COUNT(*) AS total
       FROM commerce_orders o
       LEFT JOIN order_management_meta m ON m.order_id = o.id
       WHERE o.user_id = ? AND ${brandClause}
         AND COALESCE(m.business_status, '${commerceToBusinessStatus("aguardando_pagamento")}') = 'aguardando_pagamento'
         AND o.created_at < DATE_SUB(NOW(), INTERVAL 24 HOUR)`,
      params
    );

    const stalledPreparation = await queryOne<any>(
      `SELECT COUNT(*) AS total
       FROM commerce_orders o
       LEFT JOIN order_management_meta m ON m.order_id = o.id
       WHERE o.user_id = ? AND ${brandClause}
         AND COALESCE(m.business_status, 'novo') = 'em_preparacao'
         AND o.updated_at < DATE_SUB(NOW(), INTERVAL 8 HOUR)`,
      params
    );

    const invalidAddress = await queryOne<any>(
      `SELECT COUNT(*) AS total
       FROM commerce_orders o
       WHERE o.user_id = ? AND ${brandClause}
         AND (o.customer_name IS NULL OR o.customer_name = '' OR o.customer_phone IS NULL OR o.customer_phone = '')`,
      params
    );

    const webhookFailures = await queryOne<any>(
      `SELECT COUNT(*) AS total
       FROM payment_transactions t
       JOIN commerce_orders o ON o.id = t.order_id
       WHERE o.user_id = ? AND ${brandClause}
         AND t.status = 'failed'
         AND t.created_at >= DATE_SUB(NOW(), INTERVAL 7 DAY)`,
      params
    ).catch(() => ({ total: 0 }));

    res.json({
      success: true,
      summary: {
        duplicate_orders: Number(duplicateCandidates.length || 0),
        waiting_payment_24h: Number(stalePayments?.total || 0),
        stalled_orders: Number(stalledPreparation?.total || 0),
        invalid_address_or_contact: Number(invalidAddress?.total || 0),
        payment_failures: Number(webhookFailures?.total || 0),
      },
      highlights: [
        `⚠ ${Number(stalePayments?.total || 0)} pedidos aguardando pagamento há +24h`,
        `⚠ ${Number(webhookFailures?.total || 0)} pedidos com falha de pagamento/webhook`,
        `⚠ ${Number(stalledPreparation?.total || 0)} pedidos parados em preparação`,
      ],
      duplicate_candidates: duplicateCandidates,
    });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to load curation summary" });
  }
});

router.get("/", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });

    await ensureOrdersSchema();
    const brandId = await resolveBrandId(req);

    const status = String(req.query.status || "").trim();
    const customer = String(req.query.client || req.query.customer || "").trim();
    const payment = String(req.query.payment || "").trim();
    const channel = String(req.query.channel || "").trim();
    const periodStart = String(req.query.period_start || "").trim();
    const periodEnd = String(req.query.period_end || "").trim();
    const limit = Math.max(1, Math.min(300, Number(req.query.limit || 80)));
    const offset = Math.max(0, Number(req.query.offset || 0));

    const where: string[] = ["o.user_id = ?", brandId ? "o.brand_id = ?" : "o.brand_id IS NULL"];
    const params: any[] = brandId ? [userId, brandId] : [userId];

    if (status) {
      where.push("COALESCE(m.business_status, CASE o.status_pedido WHEN 'pago' THEN 'pago' WHEN 'aguardando_pagamento' THEN 'aguardando_pagamento' WHEN 'cancelado' THEN 'cancelado' WHEN 'estornado' THEN 'cancelado' ELSE 'novo' END) = ?");
      params.push(normalizeBusinessStatus(status));
    }
    if (customer) {
      where.push("(o.customer_name LIKE ? OR o.customer_phone LIKE ? OR o.customer_email LIKE ?)");
      params.push(`%${customer}%`, `%${customer}%`, `%${customer}%`);
    }
    if (payment) {
      where.push("o.forma_pagamento = ?");
      params.push(String(payment).toLowerCase());
    }
    if (channel) {
      where.push("COALESCE(m.channel, CASE o.origem WHEN 'whatsapp' THEN 'WhatsApp' WHEN 'checkout_web' THEN 'Site' ELSE 'Site' END) = ?");
      params.push(channel);
    }
    if (periodStart) {
      where.push("o.created_at >= ?");
      params.push(periodStart);
    }
    if (periodEnd) {
      where.push("o.created_at <= ?");
      params.push(periodEnd);
    }

    const rows = await query<any[]>(
      `SELECT
        o.id,
        o.customer_name,
        o.customer_phone,
        o.customer_email,
        o.valor_total,
        o.forma_pagamento,
        o.created_at,
        o.updated_at,
        o.status_pedido,
        o.origem,
        o.payment_link,
        COALESCE(m.store_id, o.brand_id) AS resolved_store_id,
        COALESCE(m.origin, CASE o.origem WHEN 'whatsapp' THEN 'whatsapp' WHEN 'checkout_web' THEN 'site' ELSE 'site' END) AS origin,
        COALESCE(m.channel, CASE o.origem WHEN 'whatsapp' THEN 'WhatsApp' WHEN 'checkout_web' THEN 'Site' ELSE 'Site' END) AS channel,
        COALESCE(m.business_status, CASE o.status_pedido WHEN 'pago' THEN 'pago' WHEN 'aguardando_pagamento' THEN 'aguardando_pagamento' WHEN 'cancelado' THEN 'cancelado' WHEN 'estornado' THEN 'cancelado' ELSE 'novo' END) AS business_status,
        COALESCE(m.payment_status, CASE WHEN o.status_pedido = 'pago' THEN 'paid' ELSE 'pending' END) AS payment_status,
        COALESCE(m.delivery_status, 'nao_iniciado') AS delivery_status
      FROM commerce_orders o
      LEFT JOIN order_management_meta m ON m.order_id = o.id
      WHERE ${where.join(" AND ")}
      ORDER BY o.created_at DESC
      LIMIT ${limit} OFFSET ${offset}`,
      params
    );

    // Identificador legível (não há coluna order_number no schema legado)
    const orders = (rows || []).map((row: any) => {
      const id = String(row.id || "");
      const orderNumber = id
        .replace(/[^a-z0-9]/gi, "")
        .slice(0, 8)
        .toUpperCase();
      return { ...row, order_number: orderNumber };
    });

    // Backfill meta em background (não bloqueia a lista — era causa de 8–16s)
    void Promise.all(
      orders.map(async (row: any) => {
        try {
          await ensureOrderMeta({
            orderId: String(row.id),
            userId,
            brandId,
            storeId: row.resolved_store_id ? String(row.resolved_store_id) : null,
            origin: String(row.origin || "site") as OrderOrigin,
            businessStatus: normalizeBusinessStatus(row.business_status),
            paymentStatus: normalizePaymentStatus(row.payment_status),
            deliveryStatus: String(row.delivery_status || "nao_iniciado"),
          });
        } catch { /* meta backfill is best-effort */ }
      }),
    );

    res.json({ success: true, orders });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to list managed orders" });
  }
});

router.get("/export/csv", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);

    const orders = await query<any[]>(
      `SELECT
        o.id,
        o.customer_name,
        o.customer_phone,
        o.customer_email,
        o.valor_total,
        o.forma_pagamento,
        o.created_at,
        o.updated_at,
        COALESCE(m.business_status, CASE o.status_pedido WHEN 'pago' THEN 'pago' WHEN 'aguardando_pagamento' THEN 'aguardando_pagamento' WHEN 'cancelado' THEN 'cancelado' WHEN 'estornado' THEN 'cancelado' ELSE 'novo' END) AS business_status,
        COALESCE(m.origin, CASE o.origem WHEN 'whatsapp' THEN 'whatsapp' WHEN 'checkout_web' THEN 'site' ELSE 'site' END) AS origin,
        COALESCE(m.channel, CASE o.origem WHEN 'whatsapp' THEN 'WhatsApp' WHEN 'checkout_web' THEN 'Site' ELSE 'Site' END) AS channel
      FROM commerce_orders o
      LEFT JOIN order_management_meta m ON m.order_id = o.id
      WHERE o.user_id = ? AND ${brandId ? "o.brand_id = ?" : "o.brand_id IS NULL"}
      ORDER BY o.created_at DESC
      LIMIT 2000`,
      brandId ? [userId, brandId] : [userId]
    );

    const header = [
      "order_id",
      "customer_name",
      "customer_phone",
      "customer_email",
      "total",
      "business_status",
      "payment_method",
      "origin",
      "channel",
      "created_at",
      "updated_at",
    ];

    const lines = [
      header.join(","),
      ...orders.map((row) =>
        [
          row.id,
          row.customer_name || "",
          row.customer_phone || "",
          row.customer_email || "",
          Number(row.valor_total || 0).toFixed(2),
          row.business_status || "",
          row.forma_pagamento || "",
          row.origin || "",
          row.channel || "",
          row.created_at || "",
          row.updated_at || "",
        ]
          .map((field) => `"${String(field).replace(/"/g, '""')}"`)
          .join(",")
      ),
    ];

    res.setHeader("Content-Type", "text/csv; charset=utf-8");
    res.setHeader("Content-Disposition", `attachment; filename="orders-${new Date().toISOString().slice(0, 10)}.csv"`);
    res.send(lines.join("\n"));
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to export orders CSV" });
  }
});

router.get("/:id", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });

    await ensureOrdersSchema();
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const orderBundle = await commerceService.getOrderById(userId, brandId, orderId);
    if (!orderBundle) return res.status(404).json({ error: "Pedido não encontrado" });

    try {
      await ensureOrderMeta({
        orderId,
        userId,
        brandId,
        storeId: orderBundle.order.brand_id || null,
        origin: commerceOriginToOrderOrigin(orderBundle.order.origem),
        businessStatus: commerceToBusinessStatus(orderBundle.order.status_pedido),
        paymentStatus: orderBundle.order.status_pedido === "pago" ? "paid" : "pending",
        deliveryStatus: "nao_iniciado",
      });
    } catch { /* meta backfill best-effort */ }

    const meta = await queryOne<any>(`SELECT * FROM order_management_meta WHERE order_id = ? LIMIT 1`, [orderId]);
    const timeline = await query<any[]>(
      `SELECT status, event_key, actor_type, updated_by, payload_json, timestamp
       FROM order_management_timeline
       WHERE order_id = ?
       ORDER BY id ASC`,
      [orderId]
    );

    const legacyEvents = await query<any[]>(
      `SELECT event_type, payload_json, created_at
       FROM commerce_order_events
       WHERE order_id = ?
       ORDER BY id ASC`,
      [orderId]
    );

    const combinedTimeline = [
      ...legacyEvents.map((event) => ({
        status: String(event.event_type || "evento"),
        event_key: String(event.event_type || "evento"),
        actor_type: "system",
        updated_by: null,
        payload_json: event.payload_json,
        timestamp: event.created_at,
      })),
      ...timeline,
    ].sort((a, b) => new Date(a.timestamp).getTime() - new Date(b.timestamp).getTime());

    const customerSummary = {
      name: orderBundle.order.customer_name || null,
      phone: orderBundle.order.customer_phone || null,
      email: orderBundle.order.customer_email || null,
      address: null,
    };

    const profile = await queryOne<any>(
      `SELECT
        COUNT(*) AS total_orders,
        SUM(valor_total) AS total_spent,
        AVG(valor_total) AS average_ticket,
        SUM(CASE WHEN status_pedido = 'pago' THEN 1 ELSE 0 END) AS paid_orders
      FROM commerce_orders
      WHERE user_id = ?
        AND ${brandId ? "brand_id = ?" : "brand_id IS NULL"}
        AND customer_phone = ?`,
      brandId
        ? [userId, brandId, String(orderBundle.order.customer_phone || "")]
        : [userId, String(orderBundle.order.customer_phone || "")]
    );

    res.json({
      success: true,
      order: {
        ...orderBundle.order,
        business_status: normalizeBusinessStatus(meta?.business_status || commerceToBusinessStatus(orderBundle.order.status_pedido)),
        origin: (meta?.origin || commerceOriginToOrderOrigin(orderBundle.order.origem)) as OrderOrigin,
        channel: String(meta?.channel || channelFromOrigin(commerceOriginToOrderOrigin(orderBundle.order.origem))),
        payment_status: normalizePaymentStatus(meta?.payment_status || (orderBundle.order.status_pedido === "pago" ? "paid" : "pending")),
        delivery_status: String(meta?.delivery_status || "nao_iniciado"),
      },
      items: orderBundle.items,
      customer: customerSummary,
      timeline: combinedTimeline,
      customer_profile: {
        total_orders: Number(profile?.total_orders || 0),
        total_spent: Number(profile?.total_spent || 0),
        average_ticket: Number(profile?.average_ticket || 0),
        vip: Number(profile?.total_spent || 0) >= 2000,
        score: Math.min(100, Number(profile?.paid_orders || 0) * 10),
      },
    });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to fetch order detail" });
  }
});

router.post("/", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });

    const brandId = await resolveBrandId(req);
    const body = req.body || {};
    const origin = (String(body.origin || "manual").trim().toLowerCase() || "manual") as OrderOrigin;

    const created = await commerceService.createOrder(userId, brandId, {
      lead_id: body.lead_id ? String(body.lead_id) : undefined,
      instance_id: body.instance_id ? String(body.instance_id) : undefined,
      origem: body.origem === "checkout_web" ? "checkout_web" : "whatsapp",
      forma_pagamento: body.forma_pagamento,
      customer_name: body.customer_name,
      customer_email: body.customer_email,
      customer_phone: body.customer_phone,
      cupom_codigo: body.cupom_codigo,
      desconto: body.desconto,
      checkout_base_url: String(body.checkout_base_url || process.env.CHECKOUT_BASE_URL || process.env.FRONTEND_PUBLIC_URL || "").replace(/\/+$/, "") || "http://localhost:5173",
      itens: Array.isArray(body.itens) ? body.itens : [],
    });

    const scheduledAt = body.scheduled_at ? new Date(body.scheduled_at) : null;
    const isScheduled = scheduledAt && scheduledAt > new Date();

    await ensureOrderMeta({
      orderId: created.order.id,
      userId,
      brandId,
      storeId: body.store_id ? String(body.store_id) : brandId,
      origin,
      createdBy: String(body.created_by || userId),
      businessStatus: created.order.status_pedido === "pago" ? "pago" : "aguardando_pagamento",
      paymentStatus: created.order.status_pedido === "pago" ? "paid" : "pending",
      deliveryStatus: "nao_iniciado",
      extraFields: {
        ...(body.seller_name        ? { seller_name:          String(body.seller_name) }           : {}),
        ...(body.agent_name         ? { seller_name:          String(body.agent_name) }            : {}),
        ...(body.agent_instance_id  ? { agent_instance_id:   String(body.agent_instance_id) }     : {}),
        ...(body.attributed_channel ? { attributed_channel:  String(body.attributed_channel) }    : {}),
        ...(body.attributed_to      ? { attributed_to:       String(body.attributed_to) }          : {}),
        ...(isScheduled ? { scheduled_at: scheduledAt!.toISOString().slice(0, 19).replace("T", " ") } : {}),
      },
    });

    await appendTimeline({
      orderId: created.order.id,
      userId,
      brandId,
      status: "pedido_criado",
      eventKey: "order.created",
      actorType: "admin",
      updatedBy: userId,
      payload: {
        origin,
        created_by: String(body.created_by || userId),
      },
    });

    await fireOrderEvents(userId, "order.created", {
      order_id: created.order.id,
      origin,
      created_by: String(body.created_by || userId),
      total: created.order.valor_total,
    });

    // OMS: auto-trigger template notifications on order creation
    const vars = omsService.buildOrderVariables(
      { ...created.order, items: Array.isArray(body.itens) ? body.itens : [] }
    );
    omsService.processOrderEvent({ userId, brandId, orderId: created.order.id, event: "order.created", variables: vars }).catch(() => {});

    // IMS: reserve stock for order items
    const orderItems = (Array.isArray(body.itens) ? body.itens : []).map((it: any) => ({
      product_id: String(it.product_id || ""),
      quantity: Number(it.quantidade || it.quantity || 1),
    })).filter((it: any) => it.product_id);
    inventoryService.handleOrderCreated(userId, brandId, created.order.id, orderItems).catch(() => {});

    res.status(201).json({
      success: true,
      ...created,
      metadata: {
        order_id: created.order.id,
        origin,
        created_by: String(body.created_by || userId),
      },
    });
  } catch (error: any) {
    const msg = String(error?.message || "");
    if (msg.includes("obrigatório") || msg.includes("inválido") || msg.includes("carrinho")) {
      return res.status(400).json({ error: msg });
    }
    res.status(500).json({ error: error.message || "Failed to create manual order" });
  }
});

router.patch("/bulk-status", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderIds = Array.isArray(req.body?.order_ids)
      ? req.body.order_ids.map((id: unknown) => String(id || "").trim()).filter(Boolean)
      : [];
    if (!orderIds.length) return res.status(400).json({ error: "order_ids obrigatórios" });

    const status = normalizeBusinessStatus(req.body?.status);
    let updatedCount = 0;

    for (const orderId of orderIds.slice(0, 500)) {
      const currentStatus = await getCurrentBusinessStatus(orderId);
      ensureAllowedTransition(currentStatus, status);

      const updated = await commerceService.updateOrderStatus(userId, brandId, orderId, {
        status_pedido: businessToCommerceStatus(status),
      });
      if (!updated) continue;
      updatedCount += 1;
      const lifecycle = deriveLifecycleState(status);

      await ensureOrderMeta({
        orderId,
        userId,
        brandId,
        origin: commerceOriginToOrderOrigin(updated.order.origem),
        businessStatus: status,
        paymentStatus: lifecycle.paymentStatus,
        deliveryStatus: lifecycle.deliveryStatus,
      });

      await appendTimeline({
        orderId,
        userId,
        brandId,
        status,
        eventKey: "order.status_changed",
        actorType: "admin",
        updatedBy: userId,
      });

      const statusEventMap: Record<string, string> = {
        pago: "order.paid",
        em_preparacao: "order.preparing",
        em_entrega: "order.shipped",
        entregue: "order.delivered",
        cancelado: "order.cancelled",
      };
      const omsEvent = statusEventMap[status];
      if (omsEvent) {
        const vars = omsService.buildOrderVariables({ ...updated.order, items: updated.items });
        await omsService.processOrderEvent({ userId, brandId, orderId, event: omsEvent as any, variables: vars }).catch(() => {});
      }

      const statusItems = (updated.items || [])
        .map((it: any) => ({ product_id: String(it.product_id || ""), quantity: Number(it.quantidade || it.quantity || 1) }))
        .filter((it: any) => it.product_id);
      if (status === "pago") {
        await inventoryService.handleOrderPaid(userId, brandId, orderId, statusItems).catch(() => {});
      } else if (status === "cancelado") {
        await inventoryService.handleOrderCancelled(userId, brandId, orderId, statusItems).catch(() => {});
      }

      try {
        const { syncMobDeliveryFromOrderStatusAsync } = await import("../services/mobOrderBridge");
        syncMobDeliveryFromOrderStatusAsync({
          ownerUserId: userId,
          brandId,
          orderId,
          businessStatus: status,
          customerName: updated.order.customer_name,
          customerPhone: updated.order.customer_phone,
          customerEmail: updated.order.customer_email,
          productsTotal: Number(updated.order.valor_total || 0),
          paymentMethod: updated.order.forma_pagamento,
        });
      } catch {
        /* non-blocking */
      }
    }

    await fireOrderEvents(userId, "order.status_changed", {
      order_ids: orderIds,
      status,
      count: updatedCount,
    });

    res.json({ success: true, updated: updatedCount, status });
  } catch (error: any) {
    const statusCode = String(error.message || "").startsWith("Invalid status transition") ? 400 : 500;
    res.status(statusCode).json({ error: error.message || "Failed to bulk update orders" });
  }
});

router.patch("/:id/status", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const status = normalizeBusinessStatus(req.body?.status || req.body?.business_status);
    const currentStatus = await getCurrentBusinessStatus(orderId);
    ensureAllowedTransition(currentStatus, status);

    const updated = await commerceService.updateOrderStatus(userId, brandId, orderId, {
      status_pedido: businessToCommerceStatus(status),
      forma_pagamento: req.body?.forma_pagamento,
      data_pagamento: req.body?.data_pagamento,
    });
    if (!updated) return res.status(404).json({ error: "Pedido não encontrado" });
    const lifecycle = deriveLifecycleState(status);

    await ensureOrderMeta({
      orderId,
      userId,
      brandId,
      origin: commerceOriginToOrderOrigin(updated.order.origem),
      businessStatus: status,
      paymentStatus: lifecycle.paymentStatus,
      deliveryStatus: lifecycle.deliveryStatus,
    });

    await appendTimeline({
      orderId,
      userId,
      brandId,
      status,
      eventKey: "order.status_changed",
      actorType: "admin",
      updatedBy: userId,
      payload: {
        payment_method: req.body?.forma_pagamento || updated.order.forma_pagamento,
      },
    });

    await fireOrderEvents(userId, "order.status_changed", {
      order_id: orderId,
      status,
      payment_status: lifecycle.paymentStatus,
    });

    // OMS: auto-trigger template notifications on status change
    const statusEventMap: Record<string, string> = {
      pago: "order.paid",
      em_preparacao: "order.preparing",
      em_entrega: "order.shipped",
      entregue: "order.delivered",
      cancelado: "order.cancelled",
    };
    const omsEvent = statusEventMap[status];
    if (omsEvent) {
      const vars = omsService.buildOrderVariables(
        { ...updated.order, items: updated.items },
        { cancel_reason: req.body?.reason }
      );
      omsService.processOrderEvent({ userId, brandId, orderId, event: omsEvent as any, variables: vars }).catch(() => {});
    }

    // IMS: handle stock deduction on payment or release on cancellation
    const statusItems = (updated.items || []).map((it: any) => ({
      product_id: String(it.product_id || ""),
      quantity: Number(it.quantidade || it.quantity || 1),
    })).filter((it: any) => it.product_id);
    if (status === "pago") {
      inventoryService.handleOrderPaid(userId, brandId, orderId, statusItems).catch(() => {});
    } else if (status === "cancelado") {
      inventoryService.handleOrderCancelled(userId, brandId, orderId, statusItems).catch(() => {});
    }

    /* Lead Capture Mob — sync entrega + tracking */
    let mobTracking: { tracking_url: string | null; delivery_id?: string | null; status?: string | null } = {
      tracking_url: null,
    };
    try {
      const { syncMobDeliveryFromOrderStatus } = await import("../services/mobOrderBridge");
      const mob = await syncMobDeliveryFromOrderStatus({
        ownerUserId: userId,
        brandId,
        orderId,
        businessStatus: status,
        customerName: updated.order.customer_name,
        customerPhone: updated.order.customer_phone,
        customerEmail: updated.order.customer_email,
        productsTotal: Number(updated.order.valor_total || 0),
        paymentMethod: updated.order.forma_pagamento,
      });
      mobTracking = {
        tracking_url: mob.tracking_url,
        delivery_id: mob.delivery?.id || null,
        status: mob.delivery?.status || null,
      };
    } catch {
      /* non-blocking */
    }

    res.json({
      success: true,
      order: updated.order,
      items: updated.items,
      business_status: status,
      mob: mobTracking.tracking_url ? mobTracking : undefined,
    });
  } catch (error: any) {
    const statusCode = String(error.message || "").startsWith("Invalid status transition") ? 400 : 500;
    res.status(statusCode).json({ error: error.message || "Failed to update managed order status" });
  }
});

router.post("/:id/payment-link", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const orderBundle = await commerceService.getOrderById(userId, brandId, orderId);
    if (!orderBundle) return res.status(404).json({ error: "Pedido não encontrado" });

    const paymentLink =
      String(orderBundle.order.payment_link || "").trim() ||
      `${String(process.env.CHECKOUT_BASE_URL || process.env.FRONTEND_PUBLIC_URL || "http://localhost:5173").replace(/\/+$/, "")}/pedido/${orderBundle.order.checkout_token}`;

    await update("UPDATE commerce_orders SET payment_link = ? WHERE id = ?", [paymentLink, orderId]);

    await appendTimeline({
      orderId,
      userId,
      brandId,
      status: "link_pagamento_gerado",
      eventKey: "order.payment_link_sent",
      actorType: "admin",
      updatedBy: userId,
      payload: { payment_link: paymentLink },
    });

    await fireOrderEvents(userId, "order.payment_link_sent", {
      order_id: orderId,
      payment_link: paymentLink,
    });

    res.json({ success: true, order_id: orderId, payment_link: paymentLink });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to generate payment link" });
  }
});

router.post("/:id/cancel", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const updated = await commerceService.updateOrderStatus(userId, brandId, orderId, {
      status_pedido: "cancelado",
    });
    if (!updated) return res.status(404).json({ error: "Pedido não encontrado" });

    await ensureOrderMeta({
      orderId,
      userId,
      brandId,
      origin: commerceOriginToOrderOrigin(updated.order.origem),
      businessStatus: "cancelado",
      paymentStatus: "failed",
      deliveryStatus: "cancelado",
    });

    await appendTimeline({
      orderId,
      userId,
      brandId,
      status: "cancelado",
      eventKey: "order.cancelled",
      actorType: "admin",
      updatedBy: userId,
      payload: { reason: String(req.body?.reason || "cancelled_by_operator") },
    });

    await fireOrderEvents(userId, "order.cancelled", {
      order_id: orderId,
      reason: String(req.body?.reason || "cancelled_by_operator"),
    });

    // OMS: auto-trigger cancellation notifications
    const cancelVars = omsService.buildOrderVariables(
      { ...updated.order, items: updated.items },
      { cancel_reason: String(req.body?.reason || "cancelled_by_operator") }
    );
    omsService.processOrderEvent({ userId, brandId, orderId, event: "order.cancelled", variables: cancelVars }).catch(() => {});

    // IMS: release reserved stock
    const cancelItems = (updated.items || []).map((it: any) => ({
      product_id: String(it.product_id || ""),
      quantity: Number(it.quantidade || it.quantity || 1),
    })).filter((it: any) => it.product_id);
    inventoryService.handleOrderCancelled(userId, brandId, orderId, cancelItems).catch(() => {});

    res.json({ success: true, order: updated.order, items: updated.items });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to cancel order" });
  }
});

router.post("/:id/duplicate", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const original = await commerceService.getOrderById(userId, brandId, orderId);
    if (!original) return res.status(404).json({ error: "Pedido não encontrado" });

    const duplicated = await commerceService.createOrder(userId, brandId, {
      lead_id: original.order.lead_id || undefined,
      instance_id: original.order.instance_id || undefined,
      origem: "whatsapp",
      forma_pagamento: original.order.forma_pagamento,
      customer_name: original.order.customer_name || undefined,
      customer_email: original.order.customer_email || undefined,
      customer_phone: original.order.customer_phone || undefined,
      cupom_codigo: original.order.cupom_codigo || undefined,
      desconto: Number(original.order.desconto || 0),
      checkout_base_url: String(process.env.CHECKOUT_BASE_URL || process.env.FRONTEND_PUBLIC_URL || "http://localhost:5173").replace(/\/+$/, ""),
      itens: original.items.map((item) => ({
        product_id: item.product_id || undefined,
        nome: item.nome,
        quantidade: item.quantidade,
        valor_unitario: item.valor_unitario,
      })),
    });

    await ensureOrderMeta({
      orderId: duplicated.order.id,
      userId,
      brandId,
      storeId: brandId,
      origin: "manual",
      createdBy: userId,
      businessStatus: "novo",
      paymentStatus: "pending",
      deliveryStatus: "nao_iniciado",
    });

    await appendTimeline({
      orderId: duplicated.order.id,
      userId,
      brandId,
      status: "duplicado",
      eventKey: "order.created",
      actorType: "admin",
      updatedBy: userId,
      payload: { duplicated_from: orderId },
    });

    await fireOrderEvents(userId, "order.created", {
      order_id: duplicated.order.id,
      duplicated_from: orderId,
      origin: "manual",
    });

    res.status(201).json({ success: true, ...duplicated, duplicated_from: orderId });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to duplicate order" });
  }
});

router.post("/:id/reprocess", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const orderBundle = await commerceService.getOrderById(userId, brandId, orderId);
    if (!orderBundle) return res.status(404).json({ error: "Pedido não encontrado" });

    await appendTimeline({
      orderId,
      userId,
      brandId,
      status: "reprocessado",
      eventKey: "order.updated",
      actorType: "admin",
      updatedBy: userId,
      payload: {
        reason: String(req.body?.reason || "manual_reprocess"),
        order_status: orderBundle.order.status_pedido,
      },
    });

    await fireOrderEvents(userId, "order.updated", {
      order_id: orderId,
      action: "reprocess",
      reason: String(req.body?.reason || "manual_reprocess"),
    });

    res.json({ success: true, order_id: orderId, reprocessed: true });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to reprocess order" });
  }
});

router.post("/:id/send-to-expedition", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const orderBundle = await commerceService.getOrderById(userId, brandId, orderId);
    if (!orderBundle) return res.status(404).json({ error: "Pedido não encontrado" });

    await ensureOrderMeta({
      orderId,
      userId,
      brandId,
      origin: commerceOriginToOrderOrigin(orderBundle.order.origem),
      businessStatus: "em_entrega",
      paymentStatus: orderBundle.order.status_pedido === "pago" ? "paid" : "pending",
      deliveryStatus: "saiu_para_entrega",
    });

    await query(
      `INSERT INTO order_dispatch_status (
        order_id, user_id, brand_id, logistic_status, assigned_to, estimated_delivery, route_id, route_link
      ) VALUES (?, ?, ?, 'em_rota', NULL, NULL, NULL, NULL)
      ON DUPLICATE KEY UPDATE
        logistic_status = 'em_rota',
        updated_at = CURRENT_TIMESTAMP`,
      [orderId, userId, brandId || null]
    ).catch(() => undefined);

    await appendTimeline({
      orderId,
      userId,
      brandId,
      status: "enviado_para_expedicao",
      eventKey: "order.status_changed",
      actorType: "admin",
      updatedBy: userId,
      payload: { target_module: "expedition" },
    });

    await fireOrderEvents(userId, "order.status_changed", {
      order_id: orderId,
      status: "em_entrega",
      delivery_status: "saiu_para_entrega",
    });

    // ── Send WhatsApp notification to expedition team ──
    let whatsappSent = false;
    try {
      // Get expedition phone from store settings or brand settings
      const store = await queryOne<any>(
        `SELECT settings_json FROM storefront_stores WHERE brand_id = ? AND owner_user_id = ? LIMIT 1`,
        [brandId, userId]
      );
      const settings = store?.settings_json ? (typeof store.settings_json === 'string' ? JSON.parse(store.settings_json) : store.settings_json) : {};
      const expeditionPhone = String(settings?.logistics?.expedition_phone || settings?.logistics?.expedition_whatsapp || "").replace(/\D/g, "");

      if (expeditionPhone) {
        // Find any active instance to send from
        const im = req.app.get("instanceManager") as InstanceManager;
        if (!im) throw new Error("No instance manager");
        const instances = im.getAllInstances();
        const activeInstance = instances.find((i: any) => i.status === "authenticated" || i.status === "connected");

        if (activeInstance) {
          const order = orderBundle.order;
          const items = orderBundle.items || [];
          const itemsText = items.map((it: any) => `  • ${it.quantity || 1}x ${it.product_name || it.name}`).join("\n");
          const msg = [
            `📦 *NOVO PEDIDO PARA EXPEDIÇÃO*`,
            ``,
            `Pedido: #${(order as any).order_number || orderId.slice(0, 8)}`,
            `Cliente: ${order.customer_name || "—"}`,
            `Telefone: ${order.customer_phone || "—"}`,
            `Valor: R$ ${Number(order.valor_total || 0).toFixed(2)}`,
            `Pagamento: ${(order.forma_pagamento || "").toUpperCase()}`,
            ``,
            items.length > 0 ? `*Itens:*\n${itemsText}` : "",
            ``,
            `⚠️ Pedido teste de contato a expedição`,
          ].filter(Boolean).join("\n");

          await im.sendMessage(activeInstance.id, expeditionPhone, msg);
          whatsappSent = true;
          logger.info(`Expedition WhatsApp sent to ${expeditionPhone} for order ${orderId}`);
        }
      }
    } catch (err: any) {
      logger.warn(`Failed to send expedition WhatsApp: ${err.message}`);
    }

    res.json({ success: true, order_id: orderId, sent_to_expedition: true, whatsapp_sent: whatsappSent });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to send order to expedition" });
  }
});

router.get("/:id/emissions", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const orderBundle = await commerceService.getOrderById(userId, brandId, orderId);
    if (!orderBundle) return res.status(404).json({ error: "Pedido não encontrado" });

    const qrPayload = JSON.stringify({
      order_id: orderId,
      customer: orderBundle.order.customer_name,
      total: orderBundle.order.valor_total,
      generated_at: new Date().toISOString(),
    });

    res.json({
      success: true,
      emissions: {
        comprovante_pdf: {
          type: "pdf_stub",
          title: `Comprovante Pedido #${orderId.slice(0, 8)}`,
          content: {
            order: orderBundle.order,
            items: orderBundle.items,
          },
        },
        nota_simples: {
          type: "json",
          title: `Nota simples #${orderId.slice(0, 8)}`,
          content: {
            customer: {
              name: orderBundle.order.customer_name,
              phone: orderBundle.order.customer_phone,
              email: orderBundle.order.customer_email,
            },
            total: orderBundle.order.valor_total,
          },
        },
        ordem_expedicao: {
          type: "json",
          content: {
            order_id: orderId,
            items: orderBundle.items,
            delivery_status: "saiu_para_entrega",
          },
        },
        etiqueta_envio: {
          type: "label_stub",
          content: {
            order_short: orderId.slice(0, 8).toUpperCase(),
            customer_name: orderBundle.order.customer_name,
            customer_phone: orderBundle.order.customer_phone,
          },
        },
        qr_code_entrega: {
          type: "qr_payload",
          payload: qrPayload,
        },
      },
    });
  } catch (error: any) {
    res.status(500).json({ error: error.message || "Failed to generate emissions" });
  }
});

// ═══════════════════════════════════════════════════════════════════════════
// OMS – Status Flow
// ═══════════════════════════════════════════════════════════════════════════

router.get("/oms/status-flow", async (_req: AuthRequest, res: Response) => {
  try {
    res.json({ success: true, flow: omsService.getStatusFlow() });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.get("/oms/status-flow/:status/transitions", async (req: AuthRequest, res: Response) => {
  try {
    const status = String(req.params.status || "").trim();
    const allowed = omsService.getAllowedTransitions(status as any);
    res.json({ success: true, current: status, allowed });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// ═══════════════════════════════════════════════════════════════════════════
// OMS – Notification Templates
// ═══════════════════════════════════════════════════════════════════════════

router.get("/oms/templates", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const templates = await omsService.listTemplates(userId, brandId);
    res.json({ success: true, templates });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.get("/oms/templates/:id", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const template = await omsService.getTemplate(userId, String(req.params.id));
    if (!template) return res.status(404).json({ error: "Template não encontrado" });
    res.json({ success: true, template });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.post("/oms/templates", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const body = req.body || {};

    if (!body.event || !body.target || !body.body_template) {
      return res.status(400).json({ error: "event, target e body_template são obrigatórios" });
    }

    const template = await omsService.upsertTemplate({
      userId,
      brandId,
      event: body.event,
      target: body.target,
      channel: body.channel || "whatsapp",
      subject: body.subject,
      bodyTemplate: body.body_template,
      isActive: body.is_active !== false,
    });

    res.status(201).json({ success: true, template });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.delete("/oms/templates/:id", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const deleted = await omsService.deleteTemplate(userId, String(req.params.id));
    if (!deleted) return res.status(404).json({ error: "Template não encontrado" });
    res.json({ success: true, deleted: true });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.post("/oms/templates/seed", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const count = await omsService.seedDefaultTemplates(userId, brandId);
    res.json({ success: true, seeded: count });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.post("/oms/templates/preview", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const body = req.body || {};
    if (!body.body_template) return res.status(400).json({ error: "body_template obrigatório" });
    const rendered = await omsService.previewTemplate(body.body_template, body.variables);
    res.json({ success: true, rendered });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// ═══════════════════════════════════════════════════════════════════════════
// OMS – Process Order Event (trigger notifications)
// ═══════════════════════════════════════════════════════════════════════════

router.post("/oms/:id/notify", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const body = req.body || {};
    if (!body.event) return res.status(400).json({ error: "event obrigatório" });

    const orderBundle = await commerceService.getOrderById(userId, brandId, orderId);
    if (!orderBundle) return res.status(404).json({ error: "Pedido não encontrado" });

    const variables = omsService.buildOrderVariables(
      { ...orderBundle.order, items: orderBundle.items },
      body.extra_variables
    );

    const results = await omsService.processOrderEvent({
      userId,
      brandId,
      orderId,
      event: body.event,
      variables,
    });

    res.json({ success: true, notifications: results });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// ═══════════════════════════════════════════════════════════════════════════
// OMS – Responsible Assignment
// ═══════════════════════════════════════════════════════════════════════════

router.get("/oms/:id/responsibles", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });
    const responsibles = await omsService.getOrderResponsibles(orderId);
    res.json({ success: true, responsibles });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.post("/oms/:id/responsibles", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const orderId = String(req.params.id || "").trim();
    if (!orderId) return res.status(400).json({ error: "order_id obrigatório" });

    const body = req.body || {};
    if (!body.responsible_name || !body.role) {
      return res.status(400).json({ error: "responsible_name e role são obrigatórios" });
    }

    const responsible = await omsService.assignResponsible({
      orderId,
      userId,
      brandId,
      responsibleUserId: body.responsible_user_id || userId,
      responsibleName: body.responsible_name,
      role: body.role,
    });

    await appendTimeline({
      orderId,
      userId,
      brandId,
      status: "responsavel_atribuido",
      eventKey: "order.responsible_assigned",
      actorType: "admin",
      updatedBy: userId,
      payload: {
        responsible_name: body.responsible_name,
        role: body.role,
      },
    });

    res.status(201).json({ success: true, responsible });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

router.delete("/oms/:id/responsibles/:role", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const orderId = String(req.params.id || "").trim();
    const role = String(req.params.role || "").trim();
    if (!orderId || !role) return res.status(400).json({ error: "order_id e role obrigatórios" });

    const removed = await omsService.unassignResponsible(orderId, userId, role as any);
    if (!removed) return res.status(404).json({ error: "Responsável não encontrado" });
    res.json({ success: true, removed: true });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// ═══════════════════════════════════════════════════════════════════════════
// OMS – Problem Detection
// ═══════════════════════════════════════════════════════════════════════════

router.get("/oms/problems", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const problems = await omsService.detectProblems(userId, brandId);
    res.json({ success: true, ...problems });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// ═══════════════════════════════════════════════════════════════════════════
// OMS – Advanced Analytics
// ═══════════════════════════════════════════════════════════════════════════

router.get("/oms/analytics", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const period = {
      start: req.query.start ? String(req.query.start) : undefined,
      end: req.query.end ? String(req.query.end) : undefined,
    };
    const analytics = await omsService.getAdvancedAnalytics(userId, brandId, period);
    res.json({ success: true, ...analytics });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

// ═══════════════════════════════════════════════════════════════════════════
// OMS – Automation Log
// ═══════════════════════════════════════════════════════════════════════════

router.get("/oms/automation-log", async (req: AuthRequest, res: Response) => {
  try {
    const userId = req.user?.userId as string | undefined;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    const brandId = await resolveBrandId(req);
    const result = await omsService.getAutomationLog(userId, brandId, {
      orderId: req.query.order_id ? String(req.query.order_id) : undefined,
      event: req.query.event ? String(req.query.event) : undefined,
      target: req.query.target ? String(req.query.target) : undefined,
      limit: req.query.limit ? Number(req.query.limit) : undefined,
      offset: req.query.offset ? Number(req.query.offset) : undefined,
    });
    res.json({ success: true, ...result });
  } catch (error: any) {
    res.status(500).json({ error: error.message });
  }
});

export default router;
