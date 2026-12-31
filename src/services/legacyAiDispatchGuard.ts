/**
 * Restrictive last-dispatch check for the existing legacy engine.
 * It does not grant permission to send, activate automation, check provider
 * quotas, or guarantee withdrawal of a request already handed to WhatsApp.
 * Missing scope, changed state or database failure always blocks dispatch.
 */
export type LegacyAiTarget = {userId:string; brandId:string; conversationId:string;instanceId:string;remoteJid:string;mode:"autonomous"|"supervised"};
type PoolReader = {execute(sql:string,args:any[]):Promise<any>};

export async function legacyAiDispatchRevision(pool:PoolReader,target:LegacyAiTarget):Promise<string|null> {
  if(!target.userId||!target.brandId||!target.conversationId||!target.instanceId||!target.remoteJid
     ||!["autonomous","supervised"].includes(target.mode))return null;
  try {
    const [rows]=await pool.execute(
      `SELECT COALESCE(to_jsonb(c)->>'ai_updated_at','') AS revision
        FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id
        JOIN ai_global_settings g ON g.brand_id=i.brand_id
        WHERE i.created_by=? AND i.brand_id=? AND c.id=? AND c.instance_id=? AND c.remote_jid=?
          AND c.ai_mode=? AND g.auto_reply_enabled=TRUE
          AND NOT COALESCE((to_jsonb(i)->>'native_manually_stopped')::boolean,FALSE) LIMIT 1`,
      [target.userId,target.brandId,target.conversationId,target.instanceId,target.remoteJid,target.mode],
    );
    return rows?.[0]&&typeof rows[0].revision==="string"?rows[0].revision:null;
  } catch {return null;}
}
export async function legacyAiMayDispatch(pool:PoolReader,target:LegacyAiTarget,expectedRevision:string):Promise<boolean> {
  const current=await legacyAiDispatchRevision(pool,target);
  return current!==null&&current===expectedRevision;
}
