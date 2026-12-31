import {Router,Request,Response} from "express";
import {getPool} from "../config/database";
import {createHash} from "crypto";
export type AffiliatePortalScope={ownerUserId:string;brandId:string;affiliateUserId:string;credentialId:string};
type Db={query:<T=any>(sql:string,args?:any[])=>Promise<[T,any]>;release:()=>void};
type Provider=()=>{getConnection:()=>Promise<Db>};
const views=["pool","tasks","history","contacts","customers","received"];
const esc=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,100}$/.test(v);
const allowed=(v:any,valid:string[])=>valid.includes(String(v))?String(v):"unknown";
const date=(v:any)=>v&&Number.isFinite(new Date(v).getTime())?new Date(v).toISOString():null;
const status=["new","contacted","negotiating","engaged","lost","converted","assigned","active","open","recycled","dismiss","channel_unavailable","not_matching","pending","done","cancelled"];
const sources=["distribution","panfleteiro_capture","capture","catalog","store","manual","campaign","affiliate","organic","referral","link"];
const actions=["note","contacted","engaged","lost","converted","convert","follow_up","dismiss","channel_unavailable","not_matching","call","message","email","whatsapp","visit","no_answer","sent","replied","task_done","followup","negotiating","auto_reply","waiting","post_sale_completed","called","voicemail","busy","callback_requested"];
const channels=["whatsapp","phone","email","instagram","visit","other","none"];
const key=(v:any)=>esc(v)?String(v):null;
const label=(prefix:string,id:string)=>prefix+" "+createHash("sha256").update(id).digest("hex").slice(0,6).toUpperCase();
const safeRow=(view:string,r:any)=>{
 const id=key(r.id);if(!id)return null;
 const ref=key(r.ref_id);const refType=allowed(r.ref_type,["affiliate_lead","assignment","pool","task"]);
 const common={id,ref_id:ref||id,ref_type:refType,label:label(view==="pool"?"Oportunidade":view==="tasks"?"Tarefa":view==="history"?"Registro":view==="customers"?"Cliente":"Contato",id),status:allowed(r.status,status),source:allowed(r.source,sources),at:date(r.at)};
 if(view==="pool")return {...common,has_channel:r.has_channel===true,priority:Number(r.priority)||0};
 if(view==="tasks")return {...common,task_type:allowed(r.task_type,["initial_contact","first_contact","followup_1","followup_2","followup_3","followup_4","followup_5","followup_6","followup_7","qualify","proposal","close","post_sale","note","follow_up","followup","call","message","check_reply","manual","reminder","contact","whatsapp","email","review"]),channel:allowed(r.channel,channels),due_at:date(r.due_at),completed_at:date(r.completed_at)};
 if(view==="history")return {...common,ref_id:r.contact_exists===true?ref:null,action:allowed(r.action,actions),channel:allowed(r.channel,channels),contact_exists:r.contact_exists===true};
 if(view==="customers")return {...common,has_order:r.has_order===true,order_evidence:"recorded_not_reconciled",contact_permission:"unverified"};
 return {...common,has_channel:r.has_channel===true,has_order:r.has_order===true,next_followup_at:date(r.next_followup_at),contact_permission:"unverified"};
};
const leadRef="(t.ref_type='affiliate_lead' AND EXISTS(SELECT 1 FROM affiliate_leads l WHERE l.id=t.ref_id AND l.owner_user_id=t.owner_user_id AND l.brand_id=t.brand_id AND l.affiliate_id=t.affiliate_id))";
const assignRef="(t.ref_type='assignment' AND EXISTS(SELECT 1 FROM prospect_assignments p WHERE p.id=t.ref_id AND p.owner_user_id=t.owner_user_id AND p.brand_id=t.brand_id AND p.affiliate_id=t.affiliate_id AND EXISTS(SELECT 1 FROM affiliates a WHERE a.id=p.affiliate_id AND a.owner_user_id=p.owner_user_id AND a.brand_id=p.brand_id AND a.affiliate_user_id=p.affiliate_user_id)))";
const contacts= "SELECT l.id,l.id AS ref_id,'affiliate_lead' AS ref_type,l.affiliate_status AS status,l.source_type AS source,l.updated_at AS at,(COALESCE(l.phone,'')<>'' OR COALESCE(l.email,'')<>'') AS has_channel,(COALESCE(l.order_id,'')<>'') AS has_order,NULL::timestamp AS next_followup_at FROM affiliate_leads l WHERE l.owner_user_id=? AND l.brand_id=? AND l.affiliate_id=? UNION ALL SELECT p.id,p.id,'assignment',CASE WHEN p.conversion_status='converted' THEN 'converted' ELSE p.assignment_status END,p.source,COALESCE(p.last_interaction_at,p.assigned_at),(COALESCE(p.prospect_phone,'')<>''),(COALESCE(p.converted_order_id,'')<>''),p.next_followup_at FROM prospect_assignments p WHERE p.owner_user_id=? AND p.brand_id=? AND p.affiliate_id=? AND p.affiliate_user_id=?";
/** Read-only projection: no legacy ensureSchema, rule creation, assignment or distribution synchronization. */
export function createAffiliatePortalOpportunitiesRouter(resolve:(req:Request,res:Response)=>Promise<AffiliatePortalScope|null>,dbProvider:Provider=getPool) {
 const router=Router();
 router.get("/",async(req,res)=>{
  res.setHeader("Cache-Control","no-store");
  let db:Db|undefined;
  try{
   const s=await resolve(req,res);if(!s)return;
   if(![s.ownerUserId,s.brandId,s.affiliateUserId,s.credentialId].every(esc))return res.status(403).json({error:"scope_required"});
   const focus=req.query.focus;const view=String(req.query.view||"pool"),page=Number(req.query.page||1),limit=Number(req.query.limit||50);
   if(!views.includes(view)||!Number.isInteger(page)||page<1||page>1000||!Number.isInteger(limit)||limit<1||limit>80||Object.keys(req.query).some(k=>!["view","page","limit","focus"].includes(k))||(focus!==undefined&&!esc(focus)))return res.status(400).json({error:"invalid_query"});
   db=await dbProvider().getConnection();await db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const [ident]=await db.query<any[]>("SELECT a.id FROM affiliates a JOIN affiliate_app_credentials c ON c.id=a.credential_id AND c.owner_user_id=a.owner_user_id AND c.brand_id=a.brand_id AND c.affiliate_user_id=a.affiliate_user_id JOIN brand_units b ON b.id=a.brand_id AND b.user_id=a.owner_user_id AND b.status='active' WHERE a.owner_user_id=? AND a.brand_id=? AND a.affiliate_user_id=? AND a.credential_id=? AND c.is_active=TRUE AND c.credential_type='afiliado' AND a.status='active'",[s.ownerUserId,s.brandId,s.affiliateUserId,s.credentialId]);
   if(ident.length!==1){await db.query("ROLLBACK");return res.status(403).json({error:"scope_required"});}
   const scope=[s.ownerUserId,s.brandId,ident[0].id];let sql="",args:any[]=scope,poolEnabled:boolean|null=null;
   if(view==="pool"){
    const [rule]=await db.query<any[]>("SELECT open_pool_enabled FROM lead_distribution_rules WHERE owner_user_id=? AND brand_id=? AND program_id IS NULL",[s.ownerUserId,s.brandId]);
    poolEnabled=rule.length===1&&rule[0].open_pool_enabled===true;
    // No claim eligibility implied; program-specific rows are withheld.
    sql="SELECT q.id,q.id AS ref_id,'pool' AS ref_type,'pending' AS status,q.source,q.queued_at AS at,TRUE AS has_channel,q.priority_score AS priority FROM lead_distribution_queue q WHERE q.owner_user_id=? AND q.brand_id=? AND q.queue_status='pending' AND q.program_id IS NULL AND LENGTH(REGEXP_REPLACE(COALESCE(q.prospect_phone,''),'[^0-9]','','g'))>=10 AND NOT EXISTS(SELECT 1 FROM affiliate_pool_skips k WHERE k.queue_id=q.id AND k.owner_user_id=q.owner_user_id AND k.brand_id=q.brand_id AND k.affiliate_id=?) AND NOT EXISTS(SELECT 1 FROM affiliate_prospect_suppressions x WHERE x.owner_user_id=q.owner_user_id AND x.brand_id=q.brand_id AND x.is_active=TRUE AND (x.prospect_id=q.prospect_id OR x.phone_digits=REGEXP_REPLACE(COALESCE(q.prospect_phone,''),'[^0-9]','','g'))) AND NOT EXISTS(SELECT 1 FROM prospect_assignments p WHERE p.owner_user_id=q.owner_user_id AND p.brand_id=q.brand_id AND p.prospect_id=q.prospect_id AND p.conversion_status='open')";
    if(!poolEnabled)sql+=" AND FALSE";
   }else if(view==="tasks"){
    sql="SELECT t.id,t.ref_id,t.ref_type,t.status,t.due_at AS at,t.task_type,t.contact_channel AS channel,t.due_at,t.completed_at FROM affiliate_attendance_tasks t WHERE t.owner_user_id=? AND t.brand_id=? AND t.affiliate_id=? AND (("+leadRef+") OR ("+assignRef+")) AND (t.status='done' OR (t.status='pending' AND t.due_at<=CURRENT_TIMESTAMP+INTERVAL '30 days'))";
   }else if(view==="history"){
    sql="SELECT t.id,t.ref_id,t.ref_type,t.action,t.channel,t.created_at AS at,("+leadRef+" OR "+assignRef+") AS contact_exists FROM affiliate_manual_actions t WHERE t.owner_user_id=? AND t.brand_id=? AND t.affiliate_id=? AND t.ref_type IN ('assignment','affiliate_lead')";
   }else{
    sql="SELECT * FROM ("+contacts+") c"+(view==="customers"?" WHERE c.status='converted' OR c.has_order=TRUE":view==="received"?" WHERE c.status IN ('assigned','new','active')":"");args=[...scope,...scope,s.affiliateUserId];
   }
   const [count]=await db.query<any[]>("SELECT COUNT(*)::int AS total FROM ("+sql+") v",args);
   const [rows]=await db.query<any[]>("SELECT * FROM ("+sql+") v ORDER BY "+(view==="pool"?"priority DESC,at ASC":view==="tasks"?"at ASC":"at DESC")+",id LIMIT ? OFFSET ?",[...args,limit,(page-1)*limit]);
   const [focused]=focus?await db.query<any[]>("SELECT * FROM ("+sql+") v WHERE v.id=? OR v.ref_id=? LIMIT 2",[...args,focus,focus]):[[]];
   const [sales]=view==="customers"?await db.query<any[]>("SELECT COUNT(*)::int AS recorded_sales,COALESCE(SUM(order_total),0)::text AS recorded_order_total,COALESCE(SUM(commission_amount),0)::text AS recorded_commission FROM affiliate_sales WHERE owner_user_id=? AND brand_id=? AND affiliate_id=?",scope):[[]];
   const [time]=await db.query<any[]>("SELECT CURRENT_TIMESTAMP AS now");
   await db.query("COMMIT");
   return res.json({success:true,view,page,limit,total:Number(count[0]?.total)||0,items:rows.map(r=>safeRow(view,r)).filter(Boolean),as_of:date(time[0]?.now),focus_item:focused.length===1?safeRow(view,focused[0]):null,sales_summary:sales[0]||null,pool_enabled:poolEnabled,execution_enabled:false,contact_permission:"unverified"});
  }catch{if(db)await db.query("ROLLBACK").catch(()=>{});return res.status(503).json({error:"opportunity_projection_unavailable"});}finally{db?.release();}
 });return router;
}
