/** Load duplicate candidates in the exact same tenant as the import. Never
 * fall back to owner-wide data when a schema column or database request fails. */
import { query } from "../../config/database";
import { normalizePhone } from "./phoneNormalizer";
import { classifyDuplicates, type ExistingContact } from "./duplicateRules";
import type { ParsedLead } from "./types";

async function loadExistingContacts(userId: string, brandId: string): Promise<ExistingContact[]> {
  if (!userId || !brandId) throw new Error("Organização não confirmada para verificar duplicados.");
  // CustomersService prefers owner_user_id; older schemas use user_id/owner_id.
  // These names are a fixed allowlist, never request-supplied identifiers.
  for (const owner of ["owner_user_id", "user_id", "owner_id"]) {
    try {
      const rows = await query<ExistingContact[]>(
        `SELECT id, name, phone, email FROM customers WHERE ${owner} = ? AND brand_id = ?`,
        [userId, brandId]
      );
      if (!Array.isArray(rows)) throw new Error("invalid scoped result");
      return rows;
    } catch (error: any) {
      // Only try another owner column on the known undefined-column error.
      if (error?.code === "42703" || error?.code === "ER_BAD_FIELD_ERROR") continue;
      throw new Error("Não foi possível verificar duplicados desta organização.");
    }
  }
  throw new Error("Não foi possível verificar duplicados desta organização.");
}

export async function markDuplicates(leads: ParsedLead[], userId: string, brandId: string): Promise<ParsedLead[]> {
  const existing = await loadExistingContacts(userId, brandId);
  return classifyDuplicates(leads, existing, (value) => normalizePhone(value).e164);
}
