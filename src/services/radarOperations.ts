import { createHash, randomUUID } from "crypto";
import { getPool, query, queryOne, update } from "../config/database";

export type RadarOperationStatus = "running" | "completed" | "review" | "acknowledged" | "cancelled";
export type AutoPolicy = { runId: string; limit: number };
export type RadarOperation = {
  operation_id: string; status: RadarOperationStatus; fingerprint: string;
  claim_token?: string; place_ids: string[]; requested_count: number;
  run_id: string | null; run_limit: number | null; run_signature: string | null;
  receipt: any | null; created_at?: string; updated_at?: string;
};
export type RadarScope = { userId: string; brandId: string };
export type ClaimInput = {
  operationId: string; fingerprint: string; placeIds: string[];
  auto: AutoPolicy | null; runSignature: string | null;
};
export class RadarOperationError extends Error {
  constructor(public readonly code: string, public readonly status: number = 409) { super(code); }
}
export function validRadarId(id: unknown): id is string {
  return typeof id === "string" && /^[a-f0-9]{32}$/.test(id);
}
export function canonicalRadarHash(value: unknown): string {
  const stable = (v: any): any => Array.isArray(v) ? v.map(stable)
    : v && typeof v === "object" ? Object.fromEntries(Object.keys(v).sort().map((k) => [k, stable(v[k])]))
    : v;
  return createHash("sha256").update(JSON.stringify(stable(value))).digest("hex");
}
function readJson(value: any, fallback: any) {
  if (typeof value === "string") {
    try { return JSON.parse(value); } catch { return fallback; }
  }
  return value ?? fallback;
}
function fromRow(row: any): RadarOperation {
  return { ...row, place_ids: readJson(row.place_ids, []), receipt: readJson(row.receipt, null),
    requested_count: Number(row.requested_count), run_limit: row.run_limit == null ? null : Number(row.run_limit) };
}
export function publicRadarOperation(op: RadarOperation | null) {
  if (!op) return null;
  // Never expose claim ownership, payload hashes, or other tenants.
  return { operation_id: op.operation_id, status: op.status, place_ids: op.place_ids,
    requested_count: op.requested_count, run_id: op.run_id, run_limit: op.run_limit,
    receipt: op.receipt, created_at: op.created_at, updated_at: op.updated_at };
}
let schema: Promise<void> | undefined;
async function ensureSchema() {
  if (!schema) schema = (async () => {
    await query(`
      CREATE TABLE IF NOT EXISTS radar_capture_operations (
        user_id TEXT NOT NULL, brand_id TEXT NOT NULL, operation_id TEXT NOT NULL,
        fingerprint TEXT NOT NULL, claim_token TEXT NOT NULL,
        status TEXT NOT NULL CHECK (status IN ('running','completed','review','acknowledged','cancelled')),
        place_ids JSONB NOT NULL, requested_count INTEGER NOT NULL,
        run_id TEXT NULL, run_limit INTEGER NULL, run_signature TEXT NULL,
        receipt JSONB NULL,
        created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
        updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY(user_id, brand_id, operation_id)
      )
    `);
    await query("ALTER TABLE radar_capture_operations ENABLE ROW LEVEL SECURITY");
    await query(`CREATE UNIQUE INDEX IF NOT EXISTS radar_one_unresolved
      ON radar_capture_operations(user_id, brand_id) WHERE status IN ('running','review')`);
    await query(`CREATE INDEX IF NOT EXISTS radar_operations_run
      ON radar_capture_operations(user_id, brand_id, run_id)`);
    await query(`CREATE INDEX IF NOT EXISTS radar_operations_recent
      ON radar_capture_operations(user_id, brand_id, updated_at DESC)`);
  })().catch(e => { schema = undefined; throw e; });
  await schema;
}
const scopeArgs = (s: RadarScope) => [s.userId, s.brandId];
const scoped = "user_id = ? AND brand_id = ?";
const byId = `SELECT * FROM radar_capture_operations WHERE ${scoped} AND operation_id = ?`;
const blocking = `SELECT * FROM radar_capture_operations WHERE ${scoped}
  AND status IN ('running','review') LIMIT 1`;

export class RadarOperationsStore {
  async get(scope: RadarScope, operationId: string): Promise<RadarOperation | null> {
    await ensureSchema();
    const row = await queryOne<any>(byId, [...scopeArgs(scope), operationId]);
    return row ? fromRow(row) : null;
  }
  async unresolved(scope: RadarScope): Promise<RadarOperation | null> {
    await ensureSchema();
    const row = await queryOne<any>(blocking, scopeArgs(scope));
    return row ? fromRow(row) : null;
  }
  async recent(scope: RadarScope): Promise<RadarOperation[]> {
    await ensureSchema();
    const rows = await query<any[]>(`SELECT * FROM radar_capture_operations WHERE ${scoped}
      AND receipt IS NOT NULL ORDER BY updated_at DESC LIMIT 10`,scopeArgs(scope));
    return rows.map(fromRow);
  }
  // Small transaction only for the reservation. The external CRM/WA work
  // never runs inside it. Advisory lock serializes budget checks per scope.
  private async transaction<T>(scope: RadarScope, fn: (db: Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>) => Promise<T>): Promise<T> {
    await ensureSchema();
    const db = await getPool().getConnection();
    try {
      await db.query("BEGIN");
      await db.query("SELECT pg_advisory_xact_lock(hashtext(?), hashtext(?))", scopeArgs(scope));
      const result = await fn(db);
      await db.query("COMMIT");
      return result;
    } catch (e) {
      await db.query("ROLLBACK").catch(() => undefined);
      throw e;
    } finally { db.release(); }
  }
  async claim(scope: RadarScope, input: ClaimInput): Promise<{ owned: boolean; operation: RadarOperation }> {
    return this.transaction(scope, async db => {
      const args = scopeArgs(scope);
      const [found] = await db.query<any[]>(byId, [...args, input.operationId]);
      if (found[0]) {
        const op = fromRow(found[0]);
        if (op.status !== "cancelled" && op.fingerprint !== input.fingerprint) throw new RadarOperationError("radar_operation_payload_mismatch");
        return { owned: false, operation: op };
      }
      const [pending] = await db.query<any[]>(blocking, args);
      if (pending[0]) throw new RadarOperationError("radar_operation_unresolved");
      if (input.auto) {
        const [rows] = await db.query<any[]>(`
          SELECT COUNT(*) AS batches, COALESCE(SUM(requested_count),0) AS reserved,
            MIN(run_limit) AS min_limit, MAX(run_limit) AS max_limit,
            MIN(run_signature) AS min_signature, MAX(run_signature) AS max_signature,
            COALESCE(MIN(created_at) < CURRENT_TIMESTAMP - INTERVAL '15 minutes', FALSE) AS expired
          FROM radar_capture_operations WHERE ${scoped} AND run_id = ?`, [...args, input.auto.runId]);
        const r = rows[0];
        if (Number(r.batches) && (Number(r.min_limit) !== input.auto.limit ||
            Number(r.max_limit) !== input.auto.limit || r.min_signature !== input.runSignature ||
            r.max_signature !== input.runSignature)) throw new RadarOperationError("radar_run_policy_changed");
        if (r.expired || Number(r.reserved) + input.placeIds.length > input.auto.limit)
          throw new RadarOperationError("radar_run_limit", 429);
      }
      const token = randomUUID();
      await db.query(`INSERT INTO radar_capture_operations
        (user_id,brand_id,operation_id,fingerprint,claim_token,status,place_ids,requested_count,run_id,run_limit,run_signature)
        VALUES (?,?,?,?,?,'running',?::jsonb,?,?,?,?)`, [
        ...args, input.operationId, input.fingerprint, token, JSON.stringify(input.placeIds),
        input.placeIds.length, input.auto?.runId ?? null, input.auto?.limit ?? null, input.runSignature
      ]);
      const [rows] = await db.query<any[]>(byId, [...args, input.operationId]);
      return { owned: true, operation: fromRow(rows[0]) };
    });
  }
  async finish(scope: RadarScope, op: RadarOperation, receipt: any, review: boolean): Promise<RadarOperation> {
    const state = review ? "review" : "completed";
    await update(`UPDATE radar_capture_operations SET status = ?, receipt = ?::jsonb, updated_at = CURRENT_TIMESTAMP
      WHERE ${scoped} AND operation_id = ? AND claim_token = ? AND status = 'running'`,
      [state, JSON.stringify(receipt), ...scopeArgs(scope), op.operation_id, op.claim_token]);
    const current = await this.get(scope, op.operation_id);
    if (!current || current.status !== state || !current.receipt) throw new RadarOperationError("radar_receipt_unconfirmed", 503);
    return current;
  }
  // Missing request can be sealed rather than replayed. A late packet cannot
  // acquire it. A running operation can never be cleared by a client.
  async close(scope: RadarScope, operationId: string, acknowledge: boolean): Promise<RadarOperation> {
    return this.transaction(scope, async db => {
      const args = scopeArgs(scope);
      const [found] = await db.query<any[]>(byId, [...args, operationId]);
      if (!found[0]) {
        await db.query(`INSERT INTO radar_capture_operations
          (user_id,brand_id,operation_id,fingerprint,claim_token,status,place_ids,requested_count)
          VALUES (?,?,?,'cancelled',?,'cancelled','[]'::jsonb,0)`, [...args, operationId, randomUUID()]);
      } else if (found[0].status === "review" && acknowledge) {
        await db.query(`UPDATE radar_capture_operations SET status = 'acknowledged', updated_at = CURRENT_TIMESTAMP
          WHERE ${scoped} AND operation_id = ? AND status = 'review'`, [...args, operationId]);
      }
      const [rows] = await db.query<any[]>(byId, [...args, operationId]);
      return fromRow(rows[0]);
    });
  }
}
export const radarOperations = new RadarOperationsStore();
