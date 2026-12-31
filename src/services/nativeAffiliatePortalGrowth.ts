import {query as defaultQuery} from "../config/database";

export type GrowthScope={ownerUserId:string;brandId:string;affiliateUserId:string;credentialId:string};
export type GrowthQuery=(sql:string,args?:any[])=>Promise<any>;
export class GrowthReadError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(c:string,s=400):never=>{throw new GrowthReadError(c,s);};
const ident=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const flag=(v:any)=>v===true||v===1||v==="1";
const count=(v:any)=>Number.isFinite(Number(v))?Number(v):0;
const text=(v:any,limit=10000)=>typeof v==="string"?v.slice(0,limit):"";
const scope=(s:GrowthScope)=>{if(![s.ownerUserId,s.brandId,s.affiliateUserId,s.credentialId].every(ident))fail("affiliate_scope_required",403);return [s.ownerUserId,s.brandId];};
/** Render authored copy as inert text. Never insert markup or open arbitrary media URLs. */
export function growthText(v:any):string{
 return text(v,50000).replace(/<(script|style|iframe|object)\b[^>]*>[\s\S]*?<\/\1\s*>/gi,"").replace(/<br\s*\/?\s*>|<\/(?:p|li|div|h[1-6]|tr)>/gi,"\n").replace(/<li\b[^>]*>/gi,"• ").replace(/<[^>]*>/g,"")
 .replace(/&(?:amp|lt|gt|quot|apos|nbsp|#39);/g,x=>({"&amp;":"&","&lt;":"<","&gt;":">","&quot;":'"',"&apos;":"'","&#39;":"'","&nbsp;":" "} as any)[x])
 .replace(/\n{3,}/g,"\n\n").trim().slice(0,16000);
}
function json(v:any){if(v==null||v==="")return {};if(typeof v==="object"&&!Array.isArray(v))return v;if(typeof v==="string"){try{const x=JSON.parse(v);return x&&typeof x==="object"&&!Array.isArray(x)?x:null;}catch{return null;}}return null;}
function periodStart(p:string,now:Date){
 if(p==="all")return null;
 if(p==="week"||p==="30d")return new Date(now.getTime()-(p==="week"?7:30)*86400_000).toISOString();
 const parts=new Intl.DateTimeFormat("en",{timeZone:"America/Fortaleza",year:"numeric",month:"2-digit"}).formatToParts(now);
 return new Date(parts.find(x=>x.type==="year")!.value+"-"+parts.find(x=>x.type==="month")!.value+"-01T00:00:00-03:00").toISOString();
}
const displayName=(r:any)=>text(r.display_name,120).trim()||"Parceiro";
const score=(m:any)=>m.sales_gmv+m.sales_kg*8+m.commission*2+m.sales_count*50+m.conversions*40+m.claims*15+m.clicks*.1;
const eligible=(a:any,r:any):{eligible:boolean|null;eligibility_reason:string|null}=>{
 const e=json(r.eligibility_json);if(e==null||Object.keys(e).some(k=>!["require_active","min_sales","regions"].includes(k)))return {eligible:null,eligibility_reason:"Critérios adicionais não confirmados nesta leitura"};
 if(e.require_active!==false&&a.status!=="active")return {eligible:false,eligibility_reason:"Afiliado precisa estar ativo"};
 if(e.min_sales!=null&&(typeof e.min_sales!=="number"||!Number.isFinite(e.min_sales)||e.min_sales<0))return {eligible:null,eligibility_reason:"Critério de vendas não confirmado"};
 if(e.min_sales!=null&&count(a.total_sales)<e.min_sales)return {eligible:false,eligibility_reason:"Não atingiu o mínimo de vendas no histórico"};
 if(e.regions!=null&&(!Array.isArray(e.regions)||e.regions.some((v:any)=>typeof v!=="string")))return {eligible:null,eligibility_reason:"Critério regional não confirmado"};
 if(e.regions?.length){
  const region=text(a.region,120).toLowerCase().trim();
  if(!region)return {eligible:null,eligibility_reason:"Região não confirmada"};
  if(!e.regions.map((v:string)=>v.trim().toLowerCase()).filter(Boolean).some((v:string)=>region===v))return {eligible:false,eligibility_reason:"Região não elegível"};
 }
 return {eligible:true,eligibility_reason:null};
};

export class AffiliatePortalGrowthRead {
 constructor(private db:GrowthQuery=defaultQuery as GrowthQuery,private clock=()=>new Date()){}
 private async rows(sql:string,args:any[]=[]):Promise<any[]>{const r=await this.db(sql,args);if(!Array.isArray(r))fail("growth_unavailable",503);return r;}
 private async affiliate(s:GrowthScope){
  const a=await this.rows(`SELECT a.id,a.status,a.region,a.total_sales FROM affiliates a
    JOIN brand_units b ON b.id=a.brand_id AND b.user_id=a.owner_user_id
    WHERE a.owner_user_id=? AND a.brand_id=? AND a.affiliate_user_id=? AND a.credential_id=?
      AND b.status='active' AND a.status NOT IN ('blocked','deleted','suspended','rejected') LIMIT 2`,[...scope(s),s.affiliateUserId,s.credentialId]);
  if(a.length!==1)fail("affiliate_scope_required",403);return a[0];
 }
 async marketplace(s:GrowthScope){
  const a=await this.affiliate(s),args=scope(s);
  const programs=await this.rows(`SELECT p.id,p.slug,p.name,p.description,p.commission_mode,p.commission_value,p.commission_rules,p.eligibility_rules,
     p.payment_days,p.min_withdrawal,p.accept_applications,p.auto_approve_applications,p.updated_at
    FROM affiliate_programs p JOIN affiliate_program_config c ON c.brand_id=p.brand_id AND c.owner_user_id=p.owner_user_id
    WHERE p.owner_user_id=? AND p.brand_id=? AND c.is_enabled=TRUE AND p.status='active' AND p.is_marketplace_visible=TRUE
    ORDER BY p.sort_order,p.name,p.id LIMIT 101`,args);
  const applications=await this.rows(`SELECT id,program_id,status FROM affiliate_program_applications
    WHERE owner_user_id=? AND brand_id=? AND affiliate_user_id=? AND credential_id=? AND (affiliate_id=? OR affiliate_id IS NULL)`,[...args,s.affiliateUserId,s.credentialId,a.id]);
  const enrollments=await this.rows(`SELECT id,program_id,status,onboarding_completed_at FROM affiliate_program_enrollments
    WHERE owner_user_id=? AND brand_id=? AND affiliate_user_id=? AND affiliate_id=?`,[...args,s.affiliateUserId,a.id]);
  const offers=await this.rows(`SELECT o.id,o.program_id,o.title,o.description,o.offer_type,p.name AS product_name
    FROM affiliate_program_offers o JOIN affiliate_programs r ON r.id=o.program_id
    LEFT JOIN products p ON p.id=o.product_id AND p.user_id=r.owner_user_id AND p.brand_id=r.brand_id
    WHERE r.owner_user_id=? AND r.brand_id=? AND r.status='active' AND r.is_marketplace_visible=TRUE AND o.is_active=TRUE
       AND (o.product_id IS NULL OR p.id IS NOT NULL) ORDER BY o.sort_order,o.id LIMIT 1001`,args);
  return {opportunities:programs.slice(0,100).map(p=>{
    const app=applications.find(x=>x.program_id===p.id),en=enrollments.find(x=>x.program_id===p.id);
    const status=String(en?.status||app?.status||"not_applied");
    return {id:p.id,slug:p.slug,name:text(p.name,160),description:growthText(p.description),commission_mode:p.commission_mode,commission_value:p.commission_value,
      commission_rules:growthText(p.commission_rules),eligibility_rules:growthText(p.eligibility_rules),payment_days:p.payment_days,min_withdrawal:p.min_withdrawal,updated_at:p.updated_at,
      offers:offers.filter(o=>o.program_id===p.id).map(o=>({id:o.id,title:text(o.title,160),description:growthText(o.description),product_name:o.product_name,offer_type:o.offer_type})),
      participation_status:status,can_apply:a.status==="active"&&flag(p.accept_applications)&&!app&&!en,
      can_continue:!!en&&["onboarding","active","completed"].includes(String(en.status)),
      enrollment_id:en?.id||null,resources_unlocked:false,application_id:app?.id||null,requires_review:!flag(p.auto_approve_applications)};
  }),partial:programs.length>100||offers.length>1000,actual_application_allowed:false};
 }
 async learning(s:GrowthScope){
  const a=await this.affiliate(s),args=scope(s);
  const modules=await this.rows(`SELECT m.id,m.slug,m.title,m.module_type,m.content_html,m.is_required,m.media_url,m.updated_at
   FROM affiliate_learning_modules m WHERE m.owner_user_id=? AND m.brand_id=? AND m.is_published=TRUE
   AND (m.region IS NULL OR m.region='' OR LOWER(m.region)=LOWER(?))
   AND (m.program_id IS NULL OR EXISTS(SELECT 1 FROM affiliate_program_enrollments e
     JOIN affiliate_programs p ON p.id=e.program_id AND p.owner_user_id=e.owner_user_id AND p.brand_id=e.brand_id
     WHERE e.owner_user_id=m.owner_user_id AND e.brand_id=m.brand_id AND e.program_id=m.program_id
     AND e.affiliate_id=? AND e.affiliate_user_id=? AND e.status IN ('onboarding','active','completed')))
   ORDER BY m.sort_order,m.created_at,m.id LIMIT 151`,[...args,a.region||"",a.id,s.affiliateUserId]);
  const config=(await this.rows(`SELECT terms_html,training_html,commission_rules,default_commission_mode,default_commission_value,payment_days,min_withdrawal
   FROM affiliate_program_config WHERE owner_user_id=? AND brand_id=? AND is_enabled=TRUE LIMIT 2`,args));
  if(config.length>1)fail("growth_unavailable",503);
  const c=config[0];
  return {modules:modules.slice(0,150).map(m=>({id:m.id,slug:m.slug,title:text(m.title,160),module_type:m.module_type,content_text:growthText(m.content_html),is_required:flag(m.is_required),media_declared:!!m.media_url,updated_at:m.updated_at})),
   training:c?{terms_text:growthText(c.terms_html),training_text:growthText(c.training_html),commission_rules:growthText(c.commission_rules),commission_mode:c.default_commission_mode,commission_value:c.default_commission_value,min_withdrawal:c.min_withdrawal,payment_days:c.payment_days}:null,
   partial:modules.length>150,completion_source:"private_draft"};
 }
 async onboarding(s:GrowthScope,id:string){
  if(!ident(id))fail("enrollment_not_found",404);
  const a=await this.affiliate(s),args=scope(s);
  const rows=await this.rows(`SELECT e.id,e.program_id,e.status,e.onboarding_completed_at,e.resources_unlocked_at,
    e.enrollment_code,e.coupon_code,p.name AS program_name,p.commission_mode,p.commission_value,p.commission_rules,p.terms_html,p.policies_html,p.orientation_html,p.updated_at
   FROM affiliate_program_enrollments e JOIN affiliate_programs p ON p.id=e.program_id AND p.brand_id=e.brand_id AND p.owner_user_id=e.owner_user_id
   WHERE e.owner_user_id=? AND e.brand_id=? AND e.affiliate_user_id=? AND e.affiliate_id=? AND e.id=? LIMIT 2`,[...args,s.affiliateUserId,a.id,id]);
  if(rows.length!==1)fail("enrollment_not_found",404);
  const e=rows[0];
  const steps=await this.rows(`SELECT id,title,description,step_type,sort_order,is_required,updated_at FROM affiliate_program_steps WHERE program_id=? ORDER BY sort_order,id LIMIT 101`,[e.program_id]);
  const trainings=await this.rows(`SELECT id,step_id,title,description,content_type,content_html,media_url,completion_criteria,is_required,updated_at FROM affiliate_program_trainings WHERE program_id=? ORDER BY sort_order,id LIMIT 201`,[e.program_id]);
  const progresses=await this.rows(`SELECT item_type,item_id,status FROM affiliate_program_progress WHERE enrollment_id=? AND program_id=? AND affiliate_id=? LIMIT 301`,[id,e.program_id,a.id]);
  if(steps.length>100||trainings.length>200||progresses.length>300)fail("growth_limit",503);
  const status=(type:string,item:string)=>progresses.find(p=>p.item_type===type&&p.item_id===item)?.status==="completed"?"completed":"pending";
  let locked=false;
  const result=steps.map(step=>{
   const sts=status("step",step.id);
   const ts=trainings.filter(t=>t.step_id===step.id).map(t=>({id:t.id,title:text(t.title,160),description:growthText(t.description),content_text:growthText(t.content_html),completion_criteria:growthText(t.completion_criteria),media_declared:!!t.media_url,is_required:flag(t.is_required),status:status("training",t.id),updated_at:t.updated_at}));
   const out={id:step.id,title:text(step.title,160),description:growthText(step.description),step_type:step.step_type,is_required:flag(step.is_required),status:sts,locked:locked&&sts!=="completed",trainings:ts,updated_at:step.updated_at};
   if(step.step_type!=="resource_unlock"&&out.is_required&&(sts!=="completed"||ts.some(t=>t.is_required&&t.status!=="completed")))locked=true;
   return out;
  });
  // Legacy active rows may still lack mandatory terms. Only actual fully completed server records unlock codes.
  const unlocked=!locked&&a.status==="active"&&["active","completed"].includes(String(e.status))&&!!e.resources_unlocked_at;
  return {enrollment:{id:e.id,program_id:e.program_id,program_name:text(e.program_name,160),status:e.status,commission_mode:e.commission_mode,commission_value:e.commission_value,commission_rules:growthText(e.commission_rules),terms_text:growthText(e.terms_html),policies_text:growthText(e.policies_html),orientation_text:growthText(e.orientation_html),updated_at:e.updated_at},
   steps:result,resources_unlocked:unlocked,enrollment_code:unlocked?e.enrollment_code:null,coupon_code:unlocked?e.coupon_code:null,
   actual_completion_allowed:false,draft_allowed:a.status==="active"&&e.status==="onboarding"};
 }
 async ranking(s:GrowthScope,period:string){
  if(!["month","week","30d","all"].includes(period))fail("invalid_period");
  const a=await this.affiliate(s),args=scope(s),start=periodStart(period,this.clock());
  // No ranking service call: legacy GET writes snapshots/rank_position in background.
  const partners=await this.rows(`SELECT id,display_name FROM affiliates WHERE owner_user_id=? AND brand_id=? AND status NOT IN ('rejected','blocked','deleted','suspended') ORDER BY id LIMIT 1001`,args);
  if(partners.length>1000)fail("growth_limit",503);
  const date=start?" AND created_at>=?":"",params=start?[...args,start]:args;
  const sales=await this.rows(`SELECT affiliate_id,COALESCE(SUM(order_total),0) AS sales_gmv,COUNT(*)::int AS sales_count,COALESCE(SUM(commission_amount),0) AS commission,
    COALESCE(SUM(CASE WHEN COALESCE(commission_basis::jsonb->>'total_kg',commission_basis::jsonb->'basis'->>'total_kg','0') ~ '^[0-9]+([.][0-9]+){0,1}$'
       THEN COALESCE(commission_basis::jsonb->>'total_kg',commission_basis::jsonb->'basis'->>'total_kg','0')::numeric ELSE 0 END),0) AS sales_kg
    FROM affiliate_sales WHERE owner_user_id=? AND brand_id=?${date} GROUP BY affiliate_id`,params);
  const clicks=await this.rows(`SELECT affiliate_id,COUNT(*)::int AS clicks FROM affiliate_clicks WHERE owner_user_id=? AND brand_id=?${date} GROUP BY affiliate_id`,params);
  const claims=await this.rows(`SELECT affiliate_id,COUNT(*)::int AS claims,COUNT(*) FILTER(WHERE conversion_status='converted' OR assignment_status='converted')::int AS conversions
    FROM prospect_assignments WHERE owner_user_id=? AND brand_id=?${date} GROUP BY affiliate_id`,params);
  const scored=partners.map(p=>{
    const sm=sales.find(x=>x.affiliate_id===p.id),cm=clicks.find(x=>x.affiliate_id===p.id),cl=claims.find(x=>x.affiliate_id===p.id);
    const row={affiliate_id:p.id,display_name:displayName(p),is_you:p.id===a.id,sales_gmv:count(sm?.sales_gmv),sales_kg:count(sm?.sales_kg),sales_count:count(sm?.sales_count),commission:count(sm?.commission),clicks:count(cm?.clicks),claims:count(cl?.claims),conversions:Math.max(count(cl?.conversions),count(sm?.sales_count))};
    return {...row,score:score(row)};
  }).sort((x,y)=>y.score-x.score||y.sales_gmv-x.sales_gmv||y.commission-x.commission||y.sales_count-x.sales_count||y.clicks-x.clicks||x.display_name.localeCompare(y.display_name,"pt-BR")||String(x.affiliate_id).localeCompare(String(y.affiliate_id)));
  let prev="",rank=0;
  const ranked=scored.map((r,i)=>{const key=[r.score,r.sales_gmv,r.commission,r.sales_count].join("|");if(key!==prev){rank=i+1;prev=key;}return {...r,rank,score:Math.round(r.score*100)/100};});
  const own=ranked.find(r=>r.is_you);
  // Peer rows expose display name/rank/score only; not the peer's commercial figures or private identifier.
  return {period,period_start:start,timezone:"America/Fortaleza",total_affiliates:ranked.length,me:own?{rank:own.rank,score:own.score,sales_gmv:own.sales_gmv,sales_kg:own.sales_kg,sales_count:own.sales_count,commission:own.commission,clicks:own.clicks,claims:own.claims,conversions:own.conversions,of:ranked.length}:null,
   items:ranked.slice(0,80).map(r=>({rank:r.rank,display_name:r.display_name,score:r.score,is_you:r.is_you})),
   metrics_legend:"GMV + kg×8 + comissão×2 + pedidos×50 + conversões×40 + oportunidades×15 + cliques×0,1. Registros do período; não são saldo disponível.",snapshot_written:false};
 }
 async challenges(s:GrowthScope){
  const a=await this.affiliate(s),args=scope(s);
  const ch=await this.rows(`SELECT c.id,c.title,c.description,c.rules_text,c.challenge_type,c.metric,c.target_value,c.prize_label,c.prize_description,c.requires_acceptance,c.status,c.starts_at,c.ends_at,c.eligibility_json,c.cover_url,c.updated_at,
    c.program_id,e.status AS enrollment_status,e.progress_value,e.progress_updated_at,e.is_winner,e.rank_at_win,e.accepted_at
    FROM affiliate_challenges c LEFT JOIN affiliate_challenge_enrollments e ON e.challenge_id=c.id AND e.brand_id=c.brand_id AND e.affiliate_id=?
    WHERE c.owner_user_id=? AND c.brand_id=? AND c.status IN ('active','paused','ended')
      AND (c.program_id IS NULL OR EXISTS(SELECT 1 FROM affiliate_program_enrollments n JOIN affiliate_programs p ON p.id=n.program_id AND p.brand_id=n.brand_id AND p.owner_user_id=n.owner_user_id
       WHERE n.affiliate_id=? AND n.affiliate_user_id=? AND n.owner_user_id=c.owner_user_id AND n.brand_id=c.brand_id AND n.program_id=c.program_id AND n.status IN ('onboarding','active','completed')))
    ORDER BY CASE c.status WHEN 'active' THEN 0 WHEN 'paused' THEN 1 ELSE 2 END,c.created_at DESC,c.id LIMIT 40`,[a.id,...args,a.id,s.affiliateUserId]);
  return {challenges:ch.map(r=>{
   const elig=eligible(a,r),target=count(r.target_value),known=r.progress_value!=null&&!!r.progress_updated_at,progress=known?count(r.progress_value):null;
   const enrollment=r.enrollment_status||(!flag(r.requires_acceptance)?"open":"none");
   const ended=r.ends_at&&new Date(r.ends_at).getTime()<=this.clock().getTime();
   return {id:r.id,title:text(r.title,180),description:growthText(r.description),rules_text:growthText(r.rules_text),challenge_type:r.challenge_type,metric:r.metric,target_value:target,
    prize_label:text(r.prize_label,200),prize_description:growthText(r.prize_description),requires_acceptance:flag(r.requires_acceptance),status:r.status,starts_at:r.starts_at,ends_at:r.ends_at,
    ...elig,cover_declared:!!r.cover_url,enrollment_status:enrollment,is_winner:flag(r.is_winner),rank_at_win:r.rank_at_win,progress_value:progress,progress_pct:progress!=null&&target>0?Math.max(0,Math.min(100,Math.round(progress/target*100))):null,progress_updated_at:r.progress_updated_at,updated_at:r.updated_at,
    can_prepare:a.status==="active"&&r.status==="active"&&!ended&&elig.eligible===true&&flag(r.requires_acceptance)&&!["accepted","declined"].includes(enrollment)&&!flag(r.is_winner)};
  }),progress_source:"recorded",winners_evaluated:false,actual_acceptance_allowed:false};
 }
}
