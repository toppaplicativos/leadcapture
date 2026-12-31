import type { ParsedLead } from "./types";

export interface ExistingContact {
  id: string;
  name: string;
  phone: string | null;
  email: string | null;
}

const emailKey = (value: unknown) => String(value || "").trim().toLowerCase();
const suffix = (value: unknown) => {
  const digits = String(value || "").replace(/\D/g, "");
  return digits.length >= 8 ? digits.slice(-8) : "";
};

/** Pure duplicate classification; only receives contacts already scoped by owner + brand. */
export function classifyDuplicates(
  leads: ParsedLead[],
  existing: ExistingContact[],
  normalize: (value: unknown) => string | null
): ParsedLead[] {
  const byPhone = new Map<string, ExistingContact>();
  const byInvalidSuffix = new Map<string, ExistingContact>();
  const byAnySuffix = new Map<string, ExistingContact>();
  const byEmail = new Map<string, ExistingContact>();
  for (const contact of existing) {
    const phone = normalize(contact.phone);
    const tail = suffix(contact.phone);
    const email = emailKey(contact.email);
    if (phone && !byPhone.has(phone)) byPhone.set(phone, contact);
    if (tail && !byAnySuffix.has(tail)) byAnySuffix.set(tail, contact);
    if (!phone && tail && !byInvalidSuffix.has(tail)) byInvalidSuffix.set(tail, contact);
    if (email && !byEmail.has(email)) byEmail.set(email, contact);
  }
  const batchPhone = new Map<string, ParsedLead>();
  const batchEmail = new Map<string, ParsedLead>();
  const batchInvalidSuffix = new Map<string, ParsedLead>();
  const batchAnySuffix = new Map<string, ParsedLead>();
  return leads.map((lead) => {
    // Don't trust stale flags from previous files or before a user edited a row.
    const out: ParsedLead = {
      ...lead,
      duplicateOf: null,
      warnings: (Array.isArray(lead.warnings) ? lead.warnings : []).filter(
        (warning) => typeof warning === "string" && !/^(duplicado de|repetido no proprio lote|email repetido no lote)/i.test(warning)
      ),
    };
    const phone = normalize(out.phone);
    const tail = suffix(out.phone);
    const email = emailKey(out.email);
    const found = (phone ? byPhone.get(phone) || byInvalidSuffix.get(tail) : byAnySuffix.get(tail)) || byEmail.get(email);
    if (found) {
      out.duplicateOf = { id: String(found.id), name: found.name, phone: found.phone };
      out.warnings.push(`duplicado de "${found.name}"`);
    } else {
      const prior = (phone ? batchPhone.get(phone) || batchInvalidSuffix.get(tail) : batchAnySuffix.get(tail)) || batchEmail.get(email);
      if (prior) {
        out.duplicateOf = { id: `batch:${prior.index}`, name: prior.name };
        out.warnings.push(`repetido no proprio lote (linha ${prior.index + 1})`);
      }
    }
    if (phone && !batchPhone.has(phone)) batchPhone.set(phone, out);
    if (tail && !batchAnySuffix.has(tail)) batchAnySuffix.set(tail, out);
    if (!phone && tail && !batchInvalidSuffix.has(tail)) batchInvalidSuffix.set(tail, out);
    if (email && !batchEmail.has(email)) batchEmail.set(email, out);
    return out;
  });
}
