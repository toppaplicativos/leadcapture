import { Router, Request, Response } from "express";
import crypto from "crypto";
import { logger } from "../utils/logger";
import { settingsService } from "../services/settings";
import { instagramService } from "../services/instagram";
import { dispatchInstagramEvent } from "../services/instagramEventDispatcher";
import { classifyInstagramAttachments } from "../services/instagramInboundMedia";

const router = Router();



async function getVerifyToken(): Promise<string> {
  return (
    process.env.META_WEBHOOK_VERIFY_TOKEN
    || (await settingsService.getSetting("meta_webhook_verify_token"))
    || ""
  );
}

async function getAppSecret(): Promise<string> {
  return process.env.META_APP_SECRET || (await settingsService.getSetting("meta_app_secret")) || "";
}

/** Collect candidate secrets (settings + connection rows) — mismatch was a silent drop in the past. */
async function getAppSecretCandidates(): Promise<string[]> {
  const set = new Set<string>();
  const primary = await getAppSecret();
  if (primary.trim()) set.add(primary.trim());
  if (process.env.META_APP_SECRET?.trim()) set.add(process.env.META_APP_SECRET.trim());
  try {
    const { query } = await import("../config/database");
    const rows = await query<any[]>(
      `SELECT DISTINCT app_secret FROM instagram_connections
       WHERE app_secret IS NOT NULL AND app_secret <> '' LIMIT 10`,
    );
    for (const r of rows || []) {
      if (r.app_secret) set.add(String(r.app_secret).trim());
    }
  } catch {
    /* ignore */
  }
  return [...set];
}

function verifyHmac(rawBody: Buffer | undefined, signature: string, appSecret: string): boolean {
  if (!appSecret.trim()) return false;
  if (!signature || !rawBody || rawBody.length === 0) return false;
  // Verify the exact bytes with the configured secret. Never reinterpret parsed JSON.
  const expected=Buffer.from(`sha256=${crypto.createHmac("sha256",appSecret).update(rawBody).digest("hex")}`);
  const given=Buffer.from(signature.trim());
  return given.length===expected.length&&crypto.timingSafeEqual(given,expected);
}

async function verifyHmacAny(
  rawBody: Buffer | undefined,
  signature: string,
): Promise<{ ok: boolean; secretCount: number; reason?: string }> {
  const secrets = await getAppSecretCandidates();
  if (!secrets.length) {
    logger.error("[Meta Webhook] App Secret nao configurado; recusando evento (padrao Tattoo AI)");
    return { ok: false, secretCount: 0, reason: "no_secret" };
  }
  if (!rawBody || rawBody.length === 0) {
    return { ok: false, secretCount: secrets.length, reason: "empty_body" };
  }
  if (!signature) {
    return { ok: false, secretCount: secrets.length, reason: "no_signature" };
  }
  for (const s of secrets) {
    if (verifyHmac(rawBody, signature, s)) return { ok: true, secretCount: secrets.length };
  }
  return { ok: false, secretCount: secrets.length, reason: "mismatch" };
}

/** Resolve raw body whether mounted with express.raw (preferred) or json+verify. */
function resolveRawBody(req: Request): Buffer | undefined {
  if (Buffer.isBuffer(req.body)) return req.body;
  const rb=(req as any).rawBody;
  if(Buffer.isBuffer(rb))return rb;
  return undefined;
}

function parseWebhookBody(req: Request, rawBody: Buffer | undefined): any {
  if (rawBody && rawBody.length) {
    try {
      return JSON.parse(rawBody.toString("utf8"));
    } catch {
      return null;
    }
  }
  if (req.body && typeof req.body === "object" && !Buffer.isBuffer(req.body)) return req.body;
  return null;
}

async function logWebhookDebug(entry: Record<string, unknown>): Promise<void> {
  try {
    const { query } = await import("../config/database");
    await query(`
      CREATE TABLE IF NOT EXISTS instagram_webhook_debug (
        id BIGSERIAL PRIMARY KEY,
        type VARCHAR(60),
        payload_json JSONB,
        created_at TIMESTAMPTZ DEFAULT NOW()
      )
    `).catch(() => undefined);
    const { insert } = await import("../config/database");
    await insert(
      `INSERT INTO instagram_webhook_debug (type, payload_json) VALUES (?, ?)`,
      [String(entry.type || "event"), JSON.stringify(entry)],
    );
  } catch {
    /* best-effort like Tattoo AI */
  }
}

interface IgMessagingEvent {
  sender: { id: string };
  recipient: { id: string };
  timestamp: number;
  message?: {
    mid?: string;
    text?: string;
    is_echo?: boolean;
    attachments?: Array<{ type: string; payload?: Record<string, any> }>;
    quick_reply?: { payload?: string };
  };
  /** Button template / generic template postback */
  postback?: {
    mid?: string;
    title?: string;
    payload?: string;
  };
}

interface IgEntry {
  id: string;
  time?: number;
  changes?: Array<{ field: string; value: Record<string, any> }>;
  messaging?: IgMessagingEvent[];
}

// ─── GET  /api/meta/webhook ── Verification challenge ───────────────
router.get("/", async (req: Request, res: Response) => {
  const mode = req.query["hub.mode"];
  const token = req.query["hub.verify_token"];
  const challenge = req.query["hub.challenge"];
  const verifyToken = await getVerifyToken();

  if (verifyToken && mode === "subscribe" && token === verifyToken) {
    logger.info("[Meta Webhook] Verification OK");
    return res.status(200).send(challenge);
  }

  logger.warn("[Meta Webhook] Verification FAILED — token mismatch");
  return res.status(403).json({ error: "Forbidden" });
});

// ─── POST /api/meta/webhook ── Receive events ───────────────────────
// Mounted with express.raw BEFORE express.json (index.ts) — req.body is Buffer.
// Aliases: /api/instagram/webhook, /api/webhooks/meta/instagram
router.post("/", async (req: Request, res: Response) => {
  const rawBody = resolveRawBody(req);
  const signature = String(req.headers["x-hub-signature-256"] || "");
  const hmac = await verifyHmacAny(rawBody, signature);

  const body = parseWebhookBody(req, rawBody);
  if (!body) {
    if (!hmac.ok) {
      return res.status(401).json({ error: "invalid_signature", reason: hmac.reason });
    }
    return res.status(400).json({ error: "invalid_json" });
  }

  if (!hmac.ok) {
    logger.warn(`[Meta Webhook] HMAC rejected reason=${hmac.reason}`);
    return res.status(401).json({error:"invalid_signature"});
  }

  // Respond immediately (Meta 20s timeout) — same pattern as Tattoo AI
  res.status(200).send("EVENT_RECEIVED");

  try {
    const entryCount = Array.isArray(body.entry) ? body.entry.length : 0;
    logger.info(
      `[Meta Webhook] POST object=${body.object} entries=${entryCount} ids=${(body.entry || [])
        .map((e: any) => e?.id)
        .join(",")
        .slice(0, 120)} bodyLen=${rawBody?.length || 0}`,
    );
    await logWebhookDebug({
      type: "received",
      object: body.object ?? null,
      entries: entryCount,
      entryIds: (body.entry || []).map((e: any) => e?.id),
      fields: (body.entry || []).flatMap((e: any) => {
        const changes = (e.changes || []).map((c: any) => c.field);
        const messaging = (e.messaging || []).length;
        return [...changes, ...(messaging > 0 ? ["messaging"] : [])];
      }),

    });
    if (body.object === "instagram") {
      await Promise.allSettled(
        (body.entry || []).map((entry: IgEntry) =>
          processInstagramEntry(entry,rawBody,signature).catch((err: any) => {
            logger.error(`[Meta Webhook] processEntry error: ${err.message}`);
          }),
        ),
      );
    } else if (body.object === "page") {
      // Page-linked payloads require the same verified Instagram account identity.
      for(const entry of body.entry||[]){
        await processInstagramEntry(entry as IgEntry,rawBody,signature).catch(()=>logger.warn("[Meta Webhook] page identity not resolved"));
      }
    } else {
      logger.info(`[Meta Webhook] ignored object=${body.object}`);
    }
  } catch (err: any) {
    logger.error("[Meta Webhook] Error processing event:", err.message);
  }
});

/** Normalize Meta payload shapes into messaging events we already handle. */
function extractMessagingEvents(entry: IgEntry): IgMessagingEvent[] {
  const fromMessaging = Array.isArray(entry.messaging) ? [...entry.messaging] : [];
  // Instagram Login + Meta App Dashboard "Test" often deliver DMs under changes[].field = "messages"
  // (not entry.messaging). Real webhooks may use either shape.
  for (const change of entry.changes || []) {
    const field = String(change?.field || "");
    const value = change?.value || {};
    if (field === "messages" || field === "message" || field === "messaging") {
      // value may be the messaging event itself, or wrap message/sender
      if (value.sender || value.message || value.postback) {
        fromMessaging.push(value as IgMessagingEvent);
      } else if (value.messaging) {
        const nested = Array.isArray(value.messaging) ? value.messaging : [value.messaging];
        for (const m of nested) fromMessaging.push(m as IgMessagingEvent);
      }
    }
  }
  return fromMessaging;
}

/** Meta Test payloads use string timestamps / placeholders that crash Date#toISOString. */
function safeIsoTimestamp(value: unknown): string {
  if (value == null || value === "") return new Date().toISOString();
  if (typeof value === "number" && Number.isFinite(value)) {
    const ms = value > 0 && value < 1e12 ? value * 1000 : value;
    const d = new Date(ms);
    if (!Number.isNaN(d.getTime())) return d.toISOString();
  }
  const s = String(value).trim();
  if (/^\d+$/.test(s)) {
    let n = Number(s);
    if (n > 0 && n < 1e12) n *= 1000;
    const d = new Date(n);
    if (!Number.isNaN(d.getTime())) return d.toISOString();
  }
  const parsed = Date.parse(s);
  if (!Number.isNaN(parsed)) return new Date(parsed).toISOString();
  return new Date().toISOString();
}

async function processInstagramEntry(entry: IgEntry,rawBody:Buffer|undefined,signature:string) {
  const igUserId = String(entry.id || "");
  const messagingEvents = extractMessagingEvents(entry);
  const changeFields = (entry.changes || []).map((c) => c.field).join(",");
  logger.info(
    `[Meta Webhook] entry id=${igUserId} messaging=${messagingEvents.length} changes=${(entry.changes || []).length} fields=[${changeFields}] keys=${Object.keys(entry || {}).join(",")}`,
  );

  const connection=await instagramService.getConnectionByIgUserId(igUserId);
  if(!connection){logger.warn("[Meta Webhook] exact connection not resolved");return;}
  // A different organization's signing key must not authorize this entry.
  const ownSecret=String(connection.app_secret||"").trim();
  const globalAppId=String(process.env.META_APP_ID||await settingsService.getSetting("meta_app_id")||"").trim();
  const secret=ownSecret||((globalAppId&&connection.app_id===globalAppId)?await getAppSecret():"");
  if(!verifyHmac(rawBody,signature,secret)){logger.warn("[Meta Webhook] connection signature rejected");return;}
  for (const msg of messagingEvents) {
    await processInstagramMessage(igUserId, connection, msg);
  }

  for (const change of entry.changes || []) {
    const field = String(change?.field || "");
    // Already handled as messaging above
    if (field === "messages" || field === "message" || field === "messaging") continue;
    await processInstagramChange(igUserId, connection, change);
  }
}

async function processInstagramMessage(
  igUserId: string,
  connection: { id: string; brand_id: string; user_id: string; ig_user_id?: string; account_id?:string },
  msg: IgMessagingEvent,
) {
  const identities=[igUserId,connection.ig_user_id,connection.account_id].filter(Boolean).map(String);
  if(!msg.recipient?.id||!identities.includes(String(msg.recipient.id)))return;
  const isOutbound = Boolean(msg.message?.is_echo || identities.includes(String(msg.sender?.id||"")));
  // Allow postback-only events (button template) without message body
  if (isOutbound) {
    logger.info(`[Meta Webhook] skip outbound/echo from=${msg.sender?.id}`);
    return;
  }
  if (!msg.message && !msg.postback) {
    logger.info(`[Meta Webhook] skip event without message/postback keys=${Object.keys(msg || {}).join(",")}`);
    return;
  }

  const senderId = String(msg.sender?.id || "");
  const postbackPayload = String(msg.postback?.payload || msg.message?.quick_reply?.payload || "");
  const postbackTitle = String(msg.postback?.title || "");
  const messageText = String(
    msg.message?.text || postbackTitle || (postbackPayload ? `[btn:${postbackPayload}]` : ""),
  );
  const messageId = String(
    msg.message?.mid || msg.postback?.mid || "",
  );
  const timestamp = safeIsoTimestamp(msg.timestamp);

  if (!senderId || !messageId) {
    logger.warn("[Meta Webhook] skip DM without sender.id");
    return;
  }

  const media=classifyInstagramAttachments(msg.message?.attachments);
  if(!messageText&&!media.hasAttachment&&!postbackPayload)return;
  // Best-effort store — never block reply orchestration for any user
  await instagramService.storeIncomingMessage({
    connectionId: connection.id,
    brandId: connection.brand_id,
    senderId,
    messageId,
    messageText: messageText || media.label || "",
    timestamp,
  }).catch((err: any) => {
    logger.warn(`[Meta Webhook] storeIncomingMessage: ${err?.message || err}`);
  });

  const dedupKey = `dm:${messageId}`; // Keep prior dedup namespace to prevent replay of already-processed messages.
  const isNew = await instagramService.recordWebhookEvent({
    brandId: connection.brand_id,
    igUserId,
    eventType: media.mention ? "mencao_story" : media.hasAttachment ? "dm_attachment" : postbackPayload ? "dm_keyword" : "resposta_padrao_dm",
    field: "messaging",
    triggeredBy: senderId,
    dedupKey,
    payload: {
      sender_id: senderId,
      text: messageText,
      mid: messageId,
      timestamp: msg.timestamp,
      has_share: media.share,
      attachment_label:media.label,
      postback: postbackPayload || undefined,
    },
  });
  if (!isNew) {
    logger.info(`[Meta Webhook] dedup skip mid=${messageId}`);
    return;
  }

  // Ordinary shared posts and attachments remain in history, never a Story mention or auto-answer.
  if(media.hasAttachment&&!media.mention)return;
  if (media.mention) {
    const { dispatchInstagramEvent } = await import("../services/instagramEventDispatcher");
    const dispatch = await dispatchInstagramEvent({
      brandId: connection.brand_id,
      userId: connection.user_id,
      igUserId,
      evento: "mencao_story",
      triggeredBy: senderId,
      payload: {
        sender_id: senderId,
        text: messageText,
        interaction_type: "story_mention",
      },
    });
    logger.info(`[Meta Webhook] mention DM dispatch matched=${dispatch.matched}`);
    return;
  }

  // Unified DM path for every brand:
  // 1) dm_keyword (palavras-chave / botões) → 2) resposta_padrao_dm (template + contexto da marca)
  const { handleIncomingInstagramDm } = await import("../services/instagramDmOrchestrator");
  const navText = postbackPayload
    ? [postbackTitle, postbackPayload, messageText].filter(Boolean).join(" ")
    : messageText;

  const outcome = await handleIncomingInstagramDm({
    brandId: connection.brand_id,
    userId: connection.user_id,
    igUserId,
    senderId,
    messageText: navText,
    messageId,
    postbackPayload: postbackPayload || undefined,
    postbackTitle: postbackTitle || undefined,
    isButton: Boolean(postbackPayload || msg.message?.quick_reply),
  });

  logger.info(
    `[Meta Webhook] DM done brand=${connection.brand_id} path=${outcome.path} keywordMatched=${outcome.keywordMatched} defaultMatched=${outcome.defaultMatched} results=${JSON.stringify(outcome.results).slice(0, 400)}`,
  );
}

async function processInstagramChange(
  igUserId: string,
  connection: { id: string; brand_id: string; user_id: string },
  change: { field: string; value: Record<string, any> },
) {
  const value = change.value || {};
  const fromUser = value.from as { id?: string; username?: string } | undefined;

  if (fromUser?.id && String(fromUser.id) === igUserId) {
    return;
  }

  const triggeredBy = fromUser?.id ? String(fromUser.id) : undefined;
  const username = fromUser?.username ? String(fromUser.username) : undefined;
  const text = String(value.text || "");
  const commentId = String(value.id || "");

  let evento: "comentario_keyword" | "mencao_story" | "novo_seguidor" | null = null;
  if (change.field === "comments") evento = "comentario_keyword";
  else if (change.field === "mentions") evento = "mencao_story";
  else if (change.field === "follow" || change.field === "follows") evento = "novo_seguidor";

  if (!evento) {
    logger.info(`[Meta Webhook] Ignored field: ${change.field}`);
    return;
  }

  const dedupKey = commentId
    ? `${change.field}:${commentId}`
    : `${change.field}:${triggeredBy || "unknown"}:${value.media_id || value.media?.id || entryTime(value)}`;

  const isNew = await instagramService.recordWebhookEvent({
    brandId: connection.brand_id,
    igUserId,
    eventType: evento,
    field: change.field,
    triggeredBy: change.field === "comments" && commentId ? commentId : triggeredBy,
    dedupKey,
    payload: { ...value, text, username, comment_id: commentId, sender_id: triggeredBy },
  });
  if (!isNew) return;

  logger.info(
    `[Meta Webhook] ${change.field} brand=${connection.brand_id} by @${username || "?"}: "${text.slice(0, 50)}"`,
  );

  if (evento === "novo_seguidor") {
    logger.info(`[Meta Webhook] Novo seguidor ${triggeredBy} — automação de boas-vindas ainda não seedada`);
    return;
  }

  if (evento === "comentario_keyword") {
    const { getBrandDispatchMode, shouldApplyGlobalAutoReplyGates } = await import(
      "../services/automationDispatchMode"
    );
    const mode = await getBrandDispatchMode(connection.brand_id);
    if (shouldApplyGlobalAutoReplyGates(mode)) {
      const aiSettings = await instagramService.getAiSettings(connection.brand_id);
      if (!aiSettings.auto_reply_comments) {
        logger.info(`[Meta Webhook] comment auto-reply OFF brand=${connection.brand_id} mode=${mode}`);
        return;
      }
    }
  }

  const commentTriggeredBy = change.field === "comments" && commentId ? commentId : triggeredBy;
  const dispatch = await dispatchInstagramEvent({
    brandId: connection.brand_id,
    userId: connection.user_id,
    igUserId,
    evento,
    triggeredBy: commentTriggeredBy,
    payload: {
      sender_id: triggeredBy,
      from_id: triggeredBy,
      from_username: username,
      username,
      text,
      comment_id: commentId,
      media_id: value.media_id || value.media?.id,
    },
    matchKeyword: text,
  });

  logger.info(`[Meta Webhook] ${evento} dispatch matched=${dispatch.matched}`);
}

function entryTime(value: Record<string, any>): string {
  return String(value.timestamp || value.created_time || Date.now());
}

export default router;