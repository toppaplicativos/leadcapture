import { Router, Response, json } from "express";
import { attachBrandContext, BrandRequest } from "../middleware/brandContext";
import { CustomersService } from "../services/customers";
import { generateImportPreview, SmartImportPayload } from "../services/smartLeadImport";
import { logger } from "../utils/logger";
import { safeErrorPayload } from "../utils/safeError";
import { matchesExplicitBrand } from "../middleware/explicitBrand";
import { markDuplicates } from "../services/smartLeadImport/dedup";

const router = Router();
const customersService = new CustomersService();

/* 10 MB of original bytes become approximately 13.34 MB in base64. */
router.use(json({ limit: "15mb" }));
router.use(attachBrandContext);
router.use((req: BrandRequest, res: Response, next) => {
  const requested = String(req.headers["x-brand-id"] || "").trim();
  if (!matchesExplicitBrand(requested, req.brandId)) {
    res.status(403).json({ error: "brand_context_mismatch" });
    return;
  }
  next();
});

/**
 * POST /api/lead-import/parse
 *
 * Body:
 *   { mode: "text" | "file" | "image", payload: string, mimeType?: string, fileName?: string }
 *
 * Resposta:
 *   { success: true, preview: ImportPreview }
 */
router.post("/parse", async (req: BrandRequest, res: Response) => {
  try {
    const userId = req.user?.userId;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    if (!req.brandId) return res.status(400).json({ error: "brand_id is required" });

    const body = (req.body || {}) as SmartImportPayload;
    if (!body.mode || !body.payload) {
      return res.status(400).json({ error: "mode e payload sao obrigatorios" });
    }
    if (!["text", "file", "image"].includes(body.mode)) {
      return res.status(400).json({ error: "mode invalido (use: text, file, image)" });
    }

    const preview = await generateImportPreview(body, { userId, brandId: req.brandId });

    res.json({ success: true, preview });
  } catch (error: any) {
    /* Bug-6: never echo provider errors to the client — they contain our prompts.
     * Log the FULL error server-side (logger sanitizer masks PII; prompt content
     * is fine in logs since they're SSH-restricted) but return only a classified,
     * non-leaky payload. */
    logger.error(
      { err: error, userId: req.user?.userId, brandId: req.brandId, mode: req.body?.mode },
      "[lead-import] parse failed"
    );
    const payload = safeErrorPayload(error, {
      hint: "Verifique se há chave de IA configurada em Provedores IA e se o arquivo tem até 10MB.",
    });
    /* Map error code to appropriate HTTP status */
    const status =
      payload.code === "AI_AUTH" ? 401 :
      payload.code === "AI_QUOTA" ? 429 :
      payload.code === "FILE_TOO_LARGE" ? 413 :
      payload.code === "FILE_UNSUPPORTED" ? 415 :
      payload.code === "AI_MODEL_UNAVAILABLE" ? 503 :
      payload.code === "AI_TIMEOUT" ? 504 :
      500;
    res.status(status).json(payload);
  }
});

/**
 * POST /api/lead-import/confirm
 *
 * Body:
 *   { leads: ParsedLead[], skipDuplicates?: boolean }
 *
 * Cria os leads em `customers` (tabela de leads/prospects — NÃO clientes).
 * Reusa CustomersService.create para cada lead já editado/confirmado pelo user.
 */
router.post("/confirm", async (req: BrandRequest, res: Response) => {
  try {
    const userId = req.user?.userId;
    if (!userId) return res.status(401).json({ error: "Unauthorized" });
    if (!req.brandId) return res.status(400).json({ error: "brand_id is required" });

    let leads = Array.isArray(req.body?.leads) ? req.body.leads : null;
    if (!leads || !leads.length) return res.status(400).json({ error: "leads vazio" });
    const skipDuplicates = req.body?.skipDuplicates !== false; // default true

    // The Flutter client opts into a fresh, scoped duplicate check after
    // edits/merging files. This does not re-run the AI or OCR.
    // Existing clients that do not send the flag preserve their contract.
    if (req.body?.recheckDuplicates === true) {
      if (leads.length > 500 || leads.some((lead: any) => !lead || typeof lead !== "object" || Array.isArray(lead))) {
        return res.status(400).json({ error: "Revise até 500 contatos por vez." });
      }
      {
        leads = await markDuplicates(
          leads.map((lead: any, index: number) => ({ ...lead, index, duplicateOf: null })),
          userId,
          req.brandId
        );
      }
    }

    let imported = 0;
    const errors: Array<{ name: string; error: string }> = [];

    for (const lead of leads) {
      if (skipDuplicates && lead.duplicateOf && !(req.body?.recheckDuplicates === true && lead.allowDuplicate === true)) continue;
      if (!lead.name && !lead.phone && !lead.email) continue;

      try {
        /* CustomerCreateDTO usa `tags: string` (será normalizada para JSON pelo service).
           Interesse/temperatura/empresa vão em `extra_source_details` (merge em source_details). */
        const tagsJson = Array.isArray(lead.tags) && lead.tags.length > 0
          ? JSON.stringify(lead.tags)
          : JSON.stringify(["smart-import"]);

        const notes = [
          lead.notes,
          lead.interest ? `Interesse: ${lead.interest}` : null,
          lead.temperature ? `Temperatura: ${lead.temperature}` : null,
          lead.company ? `Empresa: ${lead.company}` : null,
        ]
          .filter(Boolean)
          .join(" · ");

        await customersService.create(
          {
            name: String(lead.name || "Sem nome").trim(),
            phone: lead.phone || "",
            email: lead.email || undefined,
            city: lead.city || undefined,
            state: lead.state || undefined,
            tags: tagsJson,
            notes: notes || undefined,
            source: "smart_import" as any,
            status: "new",
            extra_source_details: {
              smart_import: {
                interest: lead.interest || null,
                temperature: lead.temperature || null,
                company: lead.company || null,
                imported_at: new Date().toISOString(),
              },
            },
          },
          userId,
          req.brandId
        );
        imported++;
      } catch (err: any) {
        logger.warn({ code: err?.code, userId, brandId: req.brandId }, "[lead-import] row not imported");
        errors.push({
          name: String(lead.name || "?"),
          error: err?.code === "LGPD_OPTED_OUT"
            ? "Contato não autorizado para recaptura (LGPD)."
            : "Não foi possível salvar este contato.",
        });
      }
    }

    res.json({
      success: true,
      imported,
      total: leads.length,
      skipped: leads.length - imported - errors.length,
      errors,
    });
  } catch (error: any) {
    logger.error({ err: error, userId: req.user?.userId, brandId: req.brandId }, "[lead-import] confirm failed");
    res.status(500).json(safeErrorPayload(error));
  }
});

export default router;
