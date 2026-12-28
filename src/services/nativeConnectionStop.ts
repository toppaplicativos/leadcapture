import { query, queryOne, update } from "../config/database";

// Use JSON projection in reads so the existing service can start before the
// new schema has been provisioned. Only an explicit native action adds it.
export const nativeStopPredicate = "COALESCE((to_jsonb(whatsapp_instances)->>'native_manually_stopped')::boolean,FALSE)";
let schema: Promise<void> | undefined;
async function ensure() {
  if (!schema) {
    schema = query("ALTER TABLE whatsapp_instances ADD COLUMN IF NOT EXISTS native_manually_stopped BOOLEAN NOT NULL DEFAULT FALSE")
      .then(() => undefined)
      .catch(error => { schema = undefined; throw error; });
  }
  await schema;
}
export async function isNativeConnectionStopped(instanceId: string): Promise<boolean> {
  try {
    const row = await queryOne<{ stopped: boolean }>(
      `SELECT ${nativeStopPredicate} AS stopped FROM whatsapp_instances WHERE id=? LIMIT 1`,
      [instanceId]
    );
    // Missing/deleted rows cannot be connected.
    return !row || row.stopped === true;
  } catch {
    // Do not revive or dispatch through an unverifiable section during a
    // database interruption. Event handlers must not leak rejected promises.
    return true;
  }
}
export async function setNativeConnectionStopped(instanceId: string, owner: string, brand: string, stopped: boolean): Promise<void> {
  await ensure();
  const changes = stopped
    ? "native_manually_stopped=TRUE,status='disconnected',updated_at=NOW()"
    : "native_manually_stopped=FALSE,updated_at=NOW()";
  const changed = await update(
    `UPDATE whatsapp_instances SET ${changes} WHERE id=? AND created_by=? AND brand_id=? AND owner_type='admin'`,
    [instanceId, owner, brand]
  );
  if (changed !== 1) throw new Error("native_connection_scope_changed");
}
