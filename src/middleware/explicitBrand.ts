/** An explicit brand may never silently fall back to owner-wide data. */
export function matchesExplicitBrand(requested: unknown, resolved: unknown): boolean {
  const requestedId = typeof requested === "string" ? requested.trim() : "";
  return !requestedId || requestedId === String(resolved ?? "").trim();
}
