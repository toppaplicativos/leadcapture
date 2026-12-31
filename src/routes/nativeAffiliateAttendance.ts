import { Router, Request, Response } from "express";
import { query } from "../config/database";

export interface AffiliateAttendanceScope {
  ownerUserId: string; brandId: string; affiliateUserId: string; credentialId: string;
}
type Query = (sql: string, params: any[]) => Promise<any[]>;
type Resolve = (req: Request, res: Response) => Promise<AffiliateAttendanceScope | null>;
const defaultQuery: Query = (sql, params) => query<any[]>(sql, params);
const fields = (s: AffiliateAttendanceScope) => [s.ownerUserId, s.brandId, s.affiliateUserId];
const allowed = (v: unknown, values: string[]): string => values.includes(String(v)) ? String(v) : "unknown";
const num = (v: unknown): number => Number.isFinite(Number(v)) ? Number(v) : 0;
const bool = (v: unknown): boolean|null => typeof v === "boolean" ? v : null;
const timestamp = (v: unknown): string|null => v instanceof Date ? v.toISOString() : typeof v === "string" && !Number.isNaN(Date.parse(v)) ? new Date(v).toISOString() : null;
const safeId = (v: unknown): string|null => typeof v === "string" && /^[a-zA-Z0-9_-]{1,64}$/.test(v) ? v : null;
const safeNumber = (v: unknown): number|null => v !== null && v !== undefined && Number.isFinite(Number(v)) && Number(v)>=0 ? Number(v) : null;

/** Read-only projection. Unknown/missing modules never become false zero activity. */
export function createAffiliatePortalAttendanceRouter(resolve: Resolve, db: Query = defaultQuery) {
  const router = Router();
  router.get("/snapshot", async (req, res) => {
    res.set("Cache-Control", "no-store");
    try {
      const s = await resolve(req, res);
      if (!s) return;
      if (!s.credentialId || !s.ownerUserId || !s.brandId || !s.affiliateUserId) {
        return res.status(403).json({error:"affiliate_scope_required"});
      }
      const matches = await db(`SELECT a.id,a.status,to_jsonb(a)->>'assistant_enabled' AS assistant_enabled
        FROM affiliates a JOIN affiliate_app_credentials c ON c.id=a.credential_id
         AND c.owner_user_id=a.owner_user_id AND c.brand_id=a.brand_id AND c.affiliate_user_id=a.affiliate_user_id
        WHERE a.owner_user_id=? AND a.brand_id=? AND a.affiliate_user_id=? AND a.credential_id=?
         AND c.is_active=TRUE AND c.credential_type='afiliado' AND a.status='active' LIMIT 2`, [...fields(s), s.credentialId]);
      if (matches.length !== 1) return res.status(403).json({error:"affiliate_scope_required"});
      const a = matches[0], affParams = [s.ownerUserId,s.brandId,a.id];
      const sections: Record<string, boolean> = {};
      async function part<T>(section: string, run:()=>Promise<T>): Promise<T|null> {
        try { const result = await run(); sections[section] = true; return result; }
        catch { sections[section] = false; return null; }
      }
      const strictInstance = "i.created_by=? AND i.brand_id=? AND i.owner_actor_id=? AND i.owner_type='affiliate'";
      const [tasks,products,distribution,activity,connections,conversations,campaigns,organization] = await Promise.all([
        part("tasks", async ()=>(await db(`SELECT id,ref_type,task_type,contact_channel,due_at,status,completed_at
          FROM affiliate_attendance_tasks WHERE owner_user_id=? AND brand_id=? AND affiliate_id=?
            AND ((status='pending' AND due_at<=NOW()+INTERVAL '30 days') OR status='done')
          ORDER BY CASE WHEN status='pending' THEN 0 ELSE 1 END,
            CASE WHEN status='pending' THEN due_at ELSE NULL END ASC,
            CASE WHEN status='done' THEN completed_at ELSE NULL END DESC NULLS LAST LIMIT 200`, affParams)).map(r=>({
          id:safeId(r.id),ref_type:allowed(r.ref_type,["assignment","affiliate_lead"]),task_type:allowed(r.task_type,["first_contact","followup_1","followup_2","followup_3","followup_4","followup_5","followup_6","followup_7","proposal","post_sale","note","follow_up","followup","call","message","whatsapp","email","manual","review","contact","send_offer","qualify","reply","close","retry","recontact","check_response","send_catalog","send_proposal"]),contact_channel:allowed(r.contact_channel,["whatsapp","phone","call","email","instagram","sms","in_person","other"]),due_at:timestamp(r.due_at),status:allowed(r.status,["pending","done"]),completed_at:timestamp(r.completed_at)
        })).filter(r=>r.id)),
        part("products",async()=> (await db(`SELECT id,name,category,price,promo_price,unit FROM products
           WHERE user_id=? AND brand_id=? AND active=TRUE ORDER BY name,id LIMIT 150`,[s.ownerUserId,s.brandId])).map(r=>({id:safeId(r.id),name:String(r.name||"Produto").slice(0,180),category:String(r.category||"").slice(0,80),price:safeNumber(r.price),promo_price:safeNumber(r.promo_price),unit:String(r.unit||"").slice(0,40)})).filter(r=>r.id)),
        part("distribution",async()=>{
          const rows=await db(`SELECT distribution_status,whatsapp_status,membership_status,terms_accepted,training_complete,updated_at FROM affiliate_distribution_status
         WHERE owner_user_id=? AND brand_id=? AND affiliate_id=? AND affiliate_user_id=? LIMIT 1`,[...affParams,s.affiliateUserId]);
          if(!rows.length)return null;
          const r=rows[0];
          return {status:allowed(r.distribution_status,["available","ineligible","paused","blocked","inactive","pending"]),whatsapp_status:allowed(r.whatsapp_status,["none","connected","open","disconnected","pending","registered","offline"]),membership_status:allowed(r.membership_status,["active","approved","pending","rejected","inactive","paused"]),terms_accepted:bool(r.terms_accepted),training_complete:bool(r.training_complete),updated_at:timestamp(r.updated_at)};
        }),
        part("activity",async()=>{
          const params=[...affParams,s.affiliateUserId];
          const predicate="owner_user_id=? AND brand_id=? AND affiliate_id=? AND affiliate_user_id=?";
          const rows=await db(`SELECT id,assignment_status,current_stage,conversion_status,assigned_at,initial_message_status,initial_message_at
          FROM prospect_assignments WHERE ${predicate} ORDER BY assigned_at DESC,id LIMIT 100`,params);
          const counts=(await db(`SELECT COUNT(*)::int AS total,
            COUNT(*) FILTER(WHERE initial_message_status='sent' AND initial_message_at >= (date_trunc('day',NOW() AT TIME ZONE 'America/Fortaleza') AT TIME ZONE 'America/Fortaleza') AT TIME ZONE 'UTC')::int AS sent_today,
            COUNT(*) FILTER(WHERE initial_message_status='failed' AND assigned_at >= (date_trunc('day',NOW() AT TIME ZONE 'America/Fortaleza') AT TIME ZONE 'America/Fortaleza') AT TIME ZONE 'UTC')::int AS failed_assigned_today,
            COUNT(*) FILTER(WHERE initial_message_status='pending')::int AS pending,
            COUNT(*) FILTER(WHERE current_stage='engaged')::int AS engaged,
            COUNT(*) FILTER(WHERE assignment_status='converted' OR conversion_status='converted')::int AS converted
            FROM prospect_assignments WHERE ${predicate}`,params))[0];
          return {total:num(counts?.total),sent_today:num(counts?.sent_today),failed_assigned_today:num(counts?.failed_assigned_today),pending:num(counts?.pending),engaged:num(counts?.engaged),converted:num(counts?.converted),
          items:rows.map(r=>({id:safeId(r.id),assignment_status:allowed(r.assignment_status,["assigned","lost","converted","released","removed","active","closed","rejected","expired"]),current_stage:allowed(r.current_stage,["assigned_to_affiliate","engaged","qualified","proposal_sent","converted","waiting","closed","contacted"]),conversion_status:allowed(r.conversion_status,["open","converted","lost"]),assigned_at:timestamp(r.assigned_at),initial_message_status:allowed(r.initial_message_status,["sent","failed","not_sent","disabled","pending","unknown"]),initial_message_at:timestamp(r.initial_message_at)})).filter(r=>r.id)};
        }),
        part("connections",async()=>{
          const rows=await db(`SELECT COUNT(*)::int AS total, COUNT(*) FILTER(WHERE LOWER(COALESCE(i.status,'')) IN ('connected','open'))::int AS registered_connected
          FROM whatsapp_instances i WHERE ${strictInstance}`,fields(s));
          return {total:num(rows[0]?.total),registered_connected:num(rows[0]?.registered_connected),runtime_verified:false};
        }),
        part("conversations",async()=>{
          const rows=await db(`SELECT COUNT(*)::int AS total,
            COUNT(*) FILTER(WHERE c.ai_mode='autonomous')::int AS autonomous,
            COUNT(*) FILTER(WHERE c.unread_count>0)::int AS waiting
          FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id
          WHERE ${strictInstance} AND c.status='open'`,fields(s));
          return {total:num(rows[0]?.total),autonomous:num(rows[0]?.autonomous),waiting:num(rows[0]?.waiting)};
        }),
        part("campaigns",async()=>{
          const rows=await db(`SELECT COUNT(*)::int AS active FROM campaign_history c JOIN whatsapp_instances i ON i.id=c.instance_id
            WHERE ${strictInstance} AND c.status IN ('active','running','scheduled','paused')`,fields(s));
          return {active:num(rows[0]?.active)};
        }),
        part("organization",async()=>{
          const rows=await db("SELECT auto_reply_enabled FROM ai_global_settings WHERE brand_id=? LIMIT 1",[s.brandId]);
          return rows.length?bool(rows[0].auto_reply_enabled):null;
        }),
      ]);
      const person = a.assistant_enabled === "true" ? true : a.assistant_enabled === "false" ? false : null;
      return res.json({success:true,checked_at:new Date().toISOString(),sections,
        assistant:{affiliate_enabled:person,organization_enabled:organization,effective_configured:person===null||organization===null?null:person&&organization},
        tasks, products, distribution, activity, connections, conversations, campaigns, execution_enabled:false});
    } catch { return res.status(503).json({error:"attendance_unavailable"}); }
  });
  return router;
}
