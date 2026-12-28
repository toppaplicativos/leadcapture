import { createHash, randomUUID } from "crypto";
import { getPool, queryOne, query } from "../config/database";
import { InboxScope, NativeInboxError } from "./nativeInbox";

export type NativeAiMode = "manual" | "supervised_review" | "autonomous_legacy" | "supervised_legacy" | "unknown";
type ControlMode = "manual" | "supervised_review";
type Row = Record<string, any>;
const scopeSql = "i.created_by = ? AND i.brand_id = ? AND i.owner_type = 'admin'";
const modes: NativeAiMode[] = ["manual", "supervised_review", "autonomous_legacy", "supervised_legacy", "unknown"];
const args = (s: InboxScope, id: string) => [s.userId, s.brandId, id];
const ownedSql = `SELECT c.id,
  to_jsonb(c)->>'ai_mode' AS legacy_mode,
  to_jsonb(c)->>'ai_last_decision_json' AS last_decision,
  to_jsonb(c)->>'ai_updated_at' AS updated_at,
  jsonb_exists(to_jsonb(c),'ai_mode')
    AND jsonb_exists(to_jsonb(c),'ai_lock_human')
    AND jsonb_exists(to_jsonb(c),'ai_last_decision_json')
    AND jsonb_exists(to_jsonb(c),'ai_updated_at')
    AND jsonb_exists(to_jsonb(c),'ai_updated_by') AS control_ready
  FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id
  WHERE ${scopeSql} AND c.id=?`;
const validId = (v: unknown) => typeof v === "string" && /^[a-zA-Z0-9_:-]{1,120}$/.test(v);

function requireId(id: string) {
  if (!validId(id)) throw new NativeInboxError("invalid_conversation");
}
function object(v: unknown): Row {
  try {
    if (typeof v === "string") v=JSON.parse(v);
    return v && typeof v === "object" && !Array.isArray(v) ? v as Row : {};
  } catch {return {};}
}
function legacyMode(v: unknown): "manual" | "supervised" | "autonomous" | "unknown" {
  return v === "manual" || v === "supervised" || v === "autonomous" ? v : "unknown";
}
export function readNativeMode(row: Row): NativeAiMode {
  const legacy = legacyMode(row.legacy_mode);
  if (legacy === "autonomous") return "autonomous_legacy";
  // Legacy supervised mode is NOT an approval queue: it dispatches automatically.
  if (legacy === "supervised") return "supervised_legacy";
  if (legacy !== "manual") return "unknown";
  const decision = object(row.last_decision);
  return decision.event === "native_review_enabled" && decision.native_mode === "supervised_review"
    ? "supervised_review" : "manual";
}
function revision(row: Row) {
  return createHash("sha256").update(JSON.stringify([row.legacy_mode, row.last_decision, row.updated_at])).digest("hex");
}
export function parseNativeAiChange(b: any): {mode: ControlMode; expectedMode: NativeAiMode; expectedRevision: string} {
  if (b?.mode !== "manual" && b?.mode !== "supervised_review") {
    throw new NativeInboxError("unsafe_ai_mode", 409);
  }
  if (b?.acknowledge !== true || !modes.includes(b.expected_mode)
     || typeof b.expected_revision !== "string" || !/^[a-f0-9]{64}$/.test(b.expected_revision)) {
    throw new NativeInboxError("ai_confirmation_required");
  }
  return {mode:b.mode,expectedMode:b.expected_mode,expectedRevision:b.expected_revision};
}

const allowedDecisionTypes = new Set([
  "human_takeover","review_enabled","mode_update","auto_escalation","global_disabled_skip",
  "affiliate_paused_skip","bot_loop_blocked","reply_rejected","send_failed","autonomous_reply",
]);
function safeDecision(row: Row) {
  const type=String(row.decision_type||"");
  return {
    type:allowedDecisionTypes.has(type)?type:"other",
    mode:legacyMode(row.mode),
    created_at:row.created_at??null,
  };
}
async function tableExists(name: string) {
  return !!(await queryOne<{present:boolean}>("SELECT to_regclass(?) IS NOT NULL AS present",[name]))?.present;
}

/**
 * The native control is intentionally restrictive. It never invokes an AI
 * provider, outbound manager, legacy PATCH/auto-respond, or another brand's data.
 * Native supervised_review is an operator review preference stored on the
 * existing manual conversation state; legacy supervised mode remains visible
 * but is NOT a human approval workflow.
 */
export class NativeInboxAiStore {
  private async owned(s:InboxScope,id:string):Promise<Row> {
    requireId(id);
    const row=await queryOne<Row>(ownedSql,args(s,id));
    if(!row)throw new NativeInboxError("conversation_not_found",404);
    return row;
  }
  async read(s:InboxScope,id:string) {
    const row=await this.owned(s,id);
    // Optional legacy tables may not have been provisioned: distinguish unknown from disabled.
    let globalEnabled:boolean|null=null;
    if (await tableExists("ai_global_settings")) {
      const current=await queryOne<Row>(`SELECT COALESCE(g.auto_reply_enabled,FALSE) AS enabled
        FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id
        LEFT JOIN ai_global_settings g ON g.brand_id=i.brand_id
        WHERE ${scopeSql} AND c.id=?`,args(s,id));
      if(!current)throw new NativeInboxError("conversation_not_found",404);
      globalEnabled=current.enabled===true;
    }
    const hasAudit=await tableExists("ai_conversation_decisions");
    const decisions=hasAudit?await query<Row[]>(`SELECT d.decision_type,d.mode,d.created_at
      FROM ai_conversation_decisions d JOIN whatsapp_conversations c ON c.id=d.conversation_id
      JOIN whatsapp_instances i ON i.id=c.instance_id
      WHERE ${scopeSql} AND c.id=? AND d.user_id=i.created_by AND d.brand_id=i.brand_id
      ORDER BY d.created_at DESC,d.id DESC LIMIT 15`,args(s,id)):[];
    // No raw payload, summary, model output, phone, or customer content is returned.
    const canControl=row.control_ready===true&&hasAudit;
    return {
      conversation_id:id, mode:readNativeMode(row),legacy_mode:legacyMode(row.legacy_mode),
      global_enabled:globalEnabled,updated_at:row.updated_at??null,revision:revision(row),
      decisions:decisions.map(safeDecision),
      capabilities:{manual:canControl,supervised_review:canControl,autonomous:false,generation:false},
    };
  }
  async change(s:InboxScope,id:string,input:ReturnType<typeof parseNativeAiChange>) {
    requireId(id);
    // Validate here as well, so future callers cannot bypass the route's parser.
    if(input.mode!=="manual"&&input.mode!=="supervised_review")throw new NativeInboxError("unsafe_ai_mode",409);
    const db=await getPool().getConnection();
    try {
      await db.query("BEGIN");
      // Same exact native conversation scope lock; lock instance + conversation
      // so reassignment or a concurrent legacy edit cannot switch ownership mid-write.
      await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId+":"+s.brandId,id]);
      const [rows]=await db.query<Row[]>(ownedSql+" FOR UPDATE OF c,i",args(s,id));
      const row=rows[0];
      if(!row)throw new NativeInboxError("conversation_not_found",404);
      if(row.control_ready!==true)throw new NativeInboxError("ai_schema_unavailable",503);
      if(readNativeMode(row)!==input.expectedMode||revision(row)!==input.expectedRevision)throw new NativeInboxError("ai_state_changed",409);
      // Idempotent no-op after a confirmed, identical safe state.
      if(readNativeMode(row)===input.mode) {
        await db.query("COMMIT");
      } else {
        const event=input.mode==="supervised_review"?"native_review_enabled":"native_human_takeover";
        const decision={event,native_mode:input.mode,mode:"manual",lock_human:false,updated_by:s.userId,at:new Date().toISOString()};
        const [result]=await db.query<any>(`UPDATE whatsapp_conversations c
          SET ai_mode='manual',ai_lock_human=FALSE,ai_last_decision_json=?,ai_updated_at=NOW(),ai_updated_by=?,updated_at=NOW()
          WHERE c.id=? AND EXISTS(SELECT 1 FROM whatsapp_instances i WHERE i.id=c.instance_id AND ${scopeSql})`,
          [JSON.stringify(decision),s.userId,id,s.userId,s.brandId]);
        if(!result.affectedRows)throw new NativeInboxError("conversation_not_found",404);
        // Existing audit log is part of the same transaction. Failure rolls back the state change.
        await db.query(`INSERT INTO ai_conversation_decisions(id,conversation_id,user_id,brand_id,decision_type,mode,summary,payload_json)
          VALUES(?,?,?,?,?,'manual',?,?)`,
          [randomUUID(),id,s.userId,s.brandId,input.mode==="supervised_review"?"review_enabled":"human_takeover",
            input.mode==="supervised_review"?"Revisão humana de rascunhos; atendimento IA legado manual.":"Operador pausou respostas da IA desta conversa.",JSON.stringify(decision)]);
        await db.query("COMMIT");
      }
    } catch(e) {await db.query("ROLLBACK").catch(()=>{});throw e;}
    finally {db.release();}
    return this.read(s,id);
  }
}
