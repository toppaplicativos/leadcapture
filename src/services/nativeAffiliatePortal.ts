import {createHash,randomUUID} from "crypto";
import {PUSH_EVENT_SEED} from "../config/push-events";
import {getPool,query} from "../config/database";
export type AffiliatePortalScope={ownerUserId:string;brandId:string;affiliateUserId:string;credentialId:string};
export type PortalDb={rows:(sql:string,args?:any[])=>Promise<any[]>};
type Tx=PortalDb & {exec:(sql:string,args?:any[])=>Promise<void>};
export type PortalStore=PortalDb & {transaction:<T>(fn:(tx:Tx)=>Promise<T>)=>Promise<T>};
export const portalDb:PortalStore={
 rows:(sql,args=[])=>query<any[]>(sql,args),
 async transaction<T>(fn:(tx:Tx)=>Promise<T>):Promise<T>{
  const c=await getPool().getConnection();
  try{await c.query("BEGIN");const out=await fn({
   rows:async(sql,args=[])=>{const [rows]=await c.query(sql,args);return rows as any[]},
   exec:async(sql,args=[])=>{await c.query(sql,args);}
  });await c.query("COMMIT");return out;}catch(e){await c.query("ROLLBACK").catch(()=>{});throw e;}finally{c.release();}
 }
};
export class PortalError extends Error{
 constructor(public status:number,public code:string){super(code)}
}
const id=(v:any):v is string=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,80}$/.test(v);
export const slugOk=(v:any):v is string=>typeof v==="string"&&/^[a-z0-9_-]{1,100}$/.test(v);
const opOk=(v:any):v is string=>typeof v==="string"&&/^[A-Za-z0-9_-]{16,100}$/.test(v);
const object=(v:any):v is Record<string,any>=>v!==null&&typeof v==="object"&&!Array.isArray(v);
const invalid=()=>{throw new PortalError(400,"invalid_draft")};
const one=(v:any,allowed:string[])=>typeof v==="string"&&allowed.includes(v);
const scopedArgs=(s:AffiliatePortalScope)=>[s.ownerUserId,s.brandId,s.affiliateUserId,s.credentialId];
const baseJoin=`FROM affiliate_app_credentials c
 JOIN affiliates a ON a.credential_id=c.id AND a.owner_user_id=c.owner_user_id AND a.brand_id=c.brand_id AND a.affiliate_user_id=c.affiliate_user_id
 JOIN brand_units b ON b.id=c.brand_id AND b.user_id=c.owner_user_id AND b.status='active'
 JOIN users u ON u.id=c.affiliate_user_id AND u.is_active=TRUE
 JOIN affiliate_program_config p ON p.owner_user_id=c.owner_user_id AND p.brand_id=c.brand_id AND p.is_enabled=TRUE
 WHERE c.credential_type='afiliado' AND c.is_active=TRUE AND a.status='active'`;
const scopeFilter=" AND c.owner_user_id=? AND c.brand_id=? AND c.affiliate_user_id=? AND c.id=?";
const projection="a.id AS affiliate_id,a.display_name,b.id AS brand_id,b.slug,b.name AS brand_name";
export async function scopeProfile(db:PortalDb,s:AffiliatePortalScope,lock=false){
 if(!scopedArgs(s).every(id))return null;
 const rows=await db.rows(`SELECT ${projection} ${baseJoin} ${scopeFilter} LIMIT 2${lock?" FOR UPDATE OF a,c":""}`,scopedArgs(s));
 return rows.length===1&&slugOk(rows[0].slug)?rows[0]:null;
}
export function publicProfile(r:any){
 return {credential_type:"afiliado",brand:{id:String(r.brand_id),slug:String(r.slug),name:String(r.brand_name||"Programa").slice(0,160)},affiliate:{display_name:String(r.display_name||"Afiliado").slice(0,120)}};
}
export async function publicBrand(db:PortalDb,slug:any){
 if(!slugOk(slug))throw new PortalError(400,"invalid_slug");
 const rows=await db.rows(`SELECT b.slug,b.name,p.accept_new_affiliates FROM brand_units b
 JOIN affiliate_program_config p ON p.brand_id=b.id AND p.owner_user_id=b.user_id AND p.is_enabled=TRUE
 WHERE b.slug=? AND b.status='active' LIMIT 2`,[slug]);
 if(rows.length!==1)throw new PortalError(404,"program_unavailable");
 return {brand:{slug:rows[0].slug,name:String(rows[0].name||"Programa").slice(0,160)},registration_available:rows[0].accept_new_affiliates===true};
}
export async function loginCandidate(db:PortalDb,slug:any,email:any){
 if(!slugOk(slug)||typeof email!=="string"||email.length>190||!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))return null;
 const rows=await db.rows(`SELECT ${projection}, c.owner_user_id,c.affiliate_user_id,c.id AS credential_id,u.password_hash
 ${baseJoin} AND b.slug=? AND LOWER(c.email)=LOWER(?) AND LOWER(u.email)=LOWER(?) LIMIT 2`,[slug,email,email]);
 return rows.length===1?rows[0]:null;
}
export async function resolveReferral(db:PortalDb,code:any){
 if(!id(code))throw new PortalError(400,"invalid_referral");
 // No click recording, no coupon synchronization and no external navigation.
 const matches=await db.rows(`SELECT a.code,a.coupon_code,a.brand_id,a.owner_user_id,a.status,c.is_active,c.credential_type,b.status AS brand_status,p.is_enabled
 FROM affiliates a LEFT JOIN affiliate_app_credentials c ON c.id=a.credential_id
 AND c.owner_user_id=a.owner_user_id AND c.brand_id=a.brand_id AND c.affiliate_user_id=a.affiliate_user_id
 LEFT JOIN brand_units b ON b.id=a.brand_id AND b.user_id=a.owner_user_id
 LEFT JOIN affiliate_program_config p ON p.brand_id=a.brand_id AND p.owner_user_id=a.owner_user_id
 WHERE LOWER(a.code)=LOWER(?) LIMIT 2`,[code]);
 if(matches.length!==1)throw new PortalError(matches.length?409:404,"referral_unavailable");
 const a=matches[0];if(a.status!=='active'||a.is_active!==true||a.credential_type!=='afiliado'||a.brand_status!=='active'||a.is_enabled!==true)throw new PortalError(404,'referral_unavailable');const stores=await db.rows("SELECT slug FROM storefront_stores WHERE owner_user_id=? AND brand_id=? AND status='active' LIMIT 2",[a.owner_user_id,a.brand_id]);
 if(stores.length!==1||!slugOk(stores[0].slug)||!id(a.code))throw new PortalError(409,"referral_unavailable");
 const coupon=a.coupon_code;
 if(coupon!=null&&coupon!==""&&(!id(coupon)||coupon.length>60))throw new PortalError(409,"referral_unavailable");
 return {store_slug:stores[0].slug,ref:a.code,...(coupon?{cupom:coupon}:{}),tracking_recorded:false};
}
const kinds=["commerce_order","opportunity_review","contact_progress","attendance_task_review","attendance_assist","attendance_automation","promotion","growth_application","growth_learning","growth_challenge","growth_onboarding","identity_preferences"] as const;
type Kind=typeof kinds[number];
const keys=(p:Record<string,any>,required:string[],optional:string[]=[])=>{
 if(!required.every(k=>Object.hasOwn(p,k))||Object.keys(p).some(k=>![...required,...optional].includes(k)))invalid();
};
const ids=(p:Record<string,any>,fields:string[])=>{if(fields.some(k=>p[k]!==undefined&&!id(p[k])))invalid();};
export function validateDraft(kind:any,p:any):{kind:Kind,payload:Record<string,any>}{
 if(!kinds.includes(kind)||!object(p)||JSON.stringify(p).length>10000)invalid();
 switch(kind){
  case "commerce_order":
   keys(p,["items","payment_method"]);
   if(!Array.isArray(p.items)||p.items.length<1||p.items.length>30||!p.items.every((i:any)=>object(i)&&Object.keys(i).length===2&&id(i.product_id)&&Number.isInteger(i.quantity)&&i.quantity>0&&i.quantity<=100)||new Set(p.items.map((i:any)=>i.product_id)).size!==p.items.length||!one(p.payment_method,["pix","card","cash","boleto","manual","credit_card","debit_card","other","pending","cartao"]))invalid();break;
  case "opportunity_review": keys(p,["ref_id","ref_type","decision"]);ids(p,["ref_id"]);if(p.ref_type!=="pool"||!one(p.decision,["review","skip_review"]))invalid();break;
  case "contact_progress": keys(p,["ref_id","ref_type","stage","consent_review"]);ids(p,["ref_id"]);if(!one(p.ref_type,["assignment","affiliate_lead"])||!one(p.stage,["review","follow_up","engaged","lost","converted"])||!one(p.consent_review,["unknown","verify","withdrawal_review"]))invalid();break;
  case "attendance_task_review": keys(p,["ref_id","ref_type","decision"]);ids(p,["ref_id"]);if(p.ref_type!=="task"||!one(p.decision,["review","defer_review","completion_review"]))invalid();break;
  case "attendance_assist": keys(p,["intent","tone"],["product_id","task_id"]);ids(p,["product_id","task_id"]);if(!one(p.intent,["general","price","availability","delivery","objection","followup"])||!one(p.tone,["professional","warm","concise"]))invalid();break;
  case "attendance_automation":keys(p,["enabled"]);if(typeof p.enabled!=="boolean")invalid();break;
  case "promotion":keys(p,["kit","purpose"],["program_id","product_id","material_id"]);ids(p,["program_id","product_id","material_id"]);if(!one(p.kit,["catalog","product","material","short","program"])||!one(p.purpose,["whatsapp_dm","whatsapp_status","whatsapp_broadcast","instagram_feed","instagram_story","instagram_reels","seo_link"]))invalid();break;
  case "growth_application":keys(p,["program_id"]);ids(p,["program_id"]);break;
  case "growth_learning":keys(p,["module_id"]);ids(p,["module_id"]);break;
  case "growth_challenge":keys(p,["challenge_id","decision"]);ids(p,["challenge_id"]);if(!one(p.decision,["accept","decline","review"]))invalid();break;
  case "growth_onboarding":keys(p,["enrollment_id","item_type","item_id","reviewed"]);ids(p,["enrollment_id","item_id"]);if(!one(p.item_type,["step","training"])||typeof p.reviewed!=="boolean")invalid();break;
  case "identity_preferences": {
   keys(p,["events","quiet_hours"]);
   const allowed=new Map(PUSH_EVENT_SEED.filter(e=>e.app_context==="affiliate").map(e=>[e.event_key,e]));
   if(!Array.isArray(p.events)||p.events.length<1||p.events.length>allowed.size||
      !p.events.every((e:any)=>object(e)&&Object.keys(e).length===5&&allowed.has(e.key)&&["push","in_app","sound","quiet"].every(k=>typeof e[k]==="boolean")&&(!allowed.get(e.key)?.mandatory||(e.push&&e.in_app)))||
      new Set(p.events.map((e:any)=>e.key)).size!==p.events.length||
      !p.events.some((e:any)=>e.key==="whatsapp_disconnected")||!object(p.quiet_hours))invalid();
   keys(p.quiet_hours,["enabled","start_minute","end_minute"]);
   if(typeof p.quiet_hours.enabled!=="boolean"||!["start_minute","end_minute"].every(k=>Number.isInteger(p.quiet_hours[k])&&p.quiet_hours[k]>=0&&p.quiet_hours[k]<=1439))invalid();break;
  }
  default:invalid();
 }
 return {kind,payload:p};
}
async function validateRefs(tx:PortalDb,s:AffiliatePortalScope,a:string,k:Kind,p:Record<string,any>){
 const scope=[s.ownerUserId,s.brandId];
 const exist=async(sql:string,args:any[])=>{if(!(await tx.rows(sql,args)).length)throw new PortalError(404,"draft_target_unavailable");};
 const product=(v:string)=>exist("SELECT id FROM products WHERE id=? AND user_id=? AND brand_id=? AND active=TRUE",[v,...scope]);
 const task=(v:string)=>exist(`SELECT t.id FROM affiliate_attendance_tasks t WHERE t.id=? AND t.owner_user_id=? AND t.brand_id=? AND t.affiliate_id=? AND
 ((t.ref_type='affiliate_lead' AND EXISTS(SELECT 1 FROM affiliate_leads l WHERE l.id=t.ref_id AND l.owner_user_id=t.owner_user_id AND l.brand_id=t.brand_id AND l.affiliate_id=t.affiliate_id)) OR (t.ref_type='assignment' AND EXISTS(SELECT 1 FROM prospect_assignments a WHERE a.id=t.ref_id AND a.owner_user_id=t.owner_user_id AND a.brand_id=t.brand_id AND a.affiliate_id=t.affiliate_id)))`,[v,...scope,a]);
 const enrolled=(v:string)=>exist("SELECT id FROM affiliate_program_enrollments WHERE program_id=? AND owner_user_id=? AND brand_id=? AND affiliate_id=? AND affiliate_user_id=? AND status='active' AND resources_unlocked_at IS NOT NULL",[v,...scope,a,s.affiliateUserId]);
 switch(k){
  case "commerce_order":for(const i of p.items)await product(i.product_id);break;
  case "opportunity_review":await exist(`SELECT q.id FROM lead_distribution_queue q WHERE q.id=? AND q.owner_user_id=? AND q.brand_id=? AND q.queue_status='pending' AND q.program_id IS NULL AND LENGTH(REGEXP_REPLACE(COALESCE(q.prospect_phone,''),'[^0-9]','','g'))>=10
    AND EXISTS(SELECT 1 FROM lead_distribution_rules r WHERE r.owner_user_id=q.owner_user_id AND r.brand_id=q.brand_id AND r.program_id IS NULL AND r.open_pool_enabled=TRUE)
    AND NOT EXISTS(SELECT 1 FROM affiliate_pool_skips k WHERE k.queue_id=q.id AND k.owner_user_id=q.owner_user_id AND k.brand_id=q.brand_id AND k.affiliate_id=?)
    AND NOT EXISTS(SELECT 1 FROM affiliate_prospect_suppressions x WHERE x.owner_user_id=q.owner_user_id AND x.brand_id=q.brand_id AND x.is_active=TRUE AND (x.prospect_id=q.prospect_id OR x.phone_digits=REGEXP_REPLACE(COALESCE(q.prospect_phone,''),'[^0-9]','','g')))
    AND NOT EXISTS(SELECT 1 FROM prospect_assignments p WHERE p.owner_user_id=q.owner_user_id AND p.brand_id=q.brand_id AND p.prospect_id=q.prospect_id AND p.conversion_status='open')`,[p.ref_id,...scope,a]);break;
  case "contact_progress":await (p.ref_type==="assignment"?exist("SELECT id FROM prospect_assignments WHERE id=? AND owner_user_id=? AND brand_id=? AND affiliate_id=? AND affiliate_user_id=?",[p.ref_id,...scope,a,s.affiliateUserId]):exist("SELECT id FROM affiliate_leads WHERE id=? AND owner_user_id=? AND brand_id=? AND affiliate_id=?",[p.ref_id,...scope,a]));break;
  case "attendance_task_review":await task(p.ref_id);break;
  case "attendance_assist":if(p.product_id)await product(p.product_id);if(p.task_id)await task(p.task_id);break;
  case "promotion":if(p.product_id){await product(p.product_id); await exist(`SELECT l.id FROM storefront_products l JOIN storefront_stores s ON s.id=l.store_id
    JOIN products p ON p.id=COALESCE(NULLIF(l.metadata_json->>'source_product_id',''),NULLIF(l.metadata_json->>'source_product_id_legacy',''),NULLIF(l.metadata_json->>'commerce_product_id','')) AND p.id=? AND p.active=TRUE AND p.user_id=s.owner_user_id AND p.brand_id=s.brand_id AND COALESCE(p.metadata_json->>'is_draft','false')<>'true'
    WHERE s.owner_user_id=? AND s.brand_id=? AND s.status='active' AND l.is_active=TRUE AND COALESCE(l.metadata_json->>'is_draft','false')<>'true'
    AND (COALESCE(l.metadata_json->>'source_brand_id','')='' OR l.metadata_json->>'source_brand_id'=s.brand_id)
    AND (COALESCE(l.metadata_json->>'source_product_id','')='' OR l.metadata_json->>'source_product_id'=p.id)
    AND (COALESCE(l.metadata_json->>'source_product_id_legacy','')='' OR l.metadata_json->>'source_product_id_legacy'=p.id)
    AND (COALESCE(l.metadata_json->>'commerce_product_id','')='' OR l.metadata_json->>'commerce_product_id'=p.id)`,[p.product_id,...scope]); if(p.program_id)await exist("SELECT o.product_id FROM affiliate_program_offers o JOIN affiliate_programs p ON p.id=o.program_id WHERE o.product_id=? AND o.program_id=? AND o.is_active=TRUE AND p.owner_user_id=? AND p.brand_id=? AND p.status='active'",[p.product_id,p.program_id,...scope]);} if(p.program_id)await enrolled(p.program_id);if(p.material_id)await exist(`SELECT m.id FROM affiliate_materials m JOIN affiliates a ON a.id=? AND a.owner_user_id=m.owner_user_id AND a.brand_id=m.brand_id
    WHERE m.id=? AND m.owner_user_id=? AND m.brand_id=? AND m.is_active=TRUE AND m.is_published=TRUE
    AND (m.region IS NULL OR m.region='' OR LOWER(m.region)=LOWER(a.region))
    AND (m.program_id IS NULL OR EXISTS(SELECT 1 FROM affiliate_program_enrollments e WHERE e.program_id=m.program_id AND e.affiliate_id=a.id AND e.owner_user_id=m.owner_user_id AND e.brand_id=m.brand_id AND e.affiliate_user_id=? AND e.status='active' AND e.resources_unlocked_at IS NOT NULL))`,[a,p.material_id,...scope,s.affiliateUserId]);break;
  case "growth_application":await exist("SELECT id FROM affiliate_programs WHERE id=? AND owner_user_id=? AND brand_id=? AND status='active' AND is_marketplace_visible=TRUE AND accept_applications=TRUE",[p.program_id,...scope]);break;
  case "growth_learning":await exist(`SELECT m.id FROM affiliate_learning_modules m JOIN affiliates a ON a.id=? AND a.owner_user_id=m.owner_user_id AND a.brand_id=m.brand_id
   WHERE m.id=? AND m.owner_user_id=? AND m.brand_id=? AND m.is_published=TRUE
   AND (m.region IS NULL OR m.region='' OR LOWER(m.region)=LOWER(a.region))
   AND (m.program_id IS NULL OR EXISTS(SELECT 1 FROM affiliate_program_enrollments e WHERE e.program_id=m.program_id AND e.owner_user_id=m.owner_user_id AND e.brand_id=m.brand_id AND e.affiliate_id=? AND e.affiliate_user_id=? AND e.status IN ('onboarding','active','completed')))`,[a,p.module_id,...scope,a,s.affiliateUserId]);break;
  case "growth_challenge":await exist("SELECT id FROM affiliate_challenges WHERE id=? AND owner_user_id=? AND brand_id=? AND status='active'",[p.challenge_id,...scope]);break;
  case "growth_onboarding":await exist(`SELECT x.id FROM affiliate_program_enrollments e JOIN ${p.item_type==="step"?"affiliate_program_steps":"affiliate_program_trainings"} x ON x.program_id=e.program_id
   WHERE e.id=? AND e.owner_user_id=? AND e.brand_id=? AND e.affiliate_id=? AND e.affiliate_user_id=? AND e.status='onboarding' AND x.id=?`,[p.enrollment_id,...scope,a,s.affiliateUserId,p.item_id]);break;
 }
}
const keyOrder=(v:any):any=>Array.isArray(v)?v.map(keyOrder):object(v)?Object.fromEntries(Object.keys(v).sort().map(k=>[k,keyOrder(v[k])])):v;
const fingerprint=(v:any)=>createHash("sha256").update(JSON.stringify(keyOrder(v))).digest("hex");
const draftScope="owner_user_id=? AND brand_id=? AND affiliate_user_id=? AND credential_id=?";
const proj="id,kind,payload,revision,operation_id,updated_at";
const parseJson=(x:any)=>typeof x==="string"?JSON.parse(x):x;
const safeDraft=(x:any)=>({...x,payload:parseJson(x.payload)});
export class AffiliatePortalDrafts{
 constructor(private db:PortalStore=portalDb){}
 async list(s:AffiliatePortalScope,kind:any){
  if(!kinds.includes(kind))invalid();
  return {drafts:(await this.db.rows(`SELECT ${proj} FROM native_affiliate_portal_drafts WHERE ${draftScope} AND kind=? ORDER BY updated_at DESC,id LIMIT 30`,[...scopedArgs(s),kind])).map(safeDraft)};
 }
 async receipt(s:AffiliatePortalScope,operation:any){
  if(!opOk(operation))invalid();
  const r=await this.db.rows(`SELECT result FROM native_affiliate_portal_receipts WHERE ${draftScope} AND operation_id=?`,[...scopedArgs(s),operation]);
  if(r.length!==1)throw new PortalError(404,"receipt_not_found");
  return {draft:parseJson(r[0].result)};
 }
 async save(s:AffiliatePortalScope,raw:any){
  if(!object(raw))invalid();keys(raw,["kind","payload","operation_id"],["revision"]);
  if(!opOk(raw.operation_id)||(raw.revision!==undefined&&!opOk(raw.revision)))invalid();
  const {kind,payload}=validateDraft(raw.kind,raw.payload);
  const hash=fingerprint({kind,payload,revision:raw.revision??null});
  if(process.env.NATIVE_AFFILIATE_PORTAL_DRAFTS_ENABLED!=="true")throw new PortalError(403,"pilot_disabled");
  return this.db.transaction(async tx=>{
   const profile=await scopeProfile(tx,s,true);if(!profile)throw new PortalError(403,"scope_unavailable");
   const pilot=await tx.rows("SELECT 1 FROM native_affiliate_portal_pilots WHERE owner_user_id=? AND brand_id=? AND enabled=TRUE",[s.ownerUserId,s.brandId]);
   if(pilot.length!==1)throw new PortalError(403,"pilot_disabled");
   const prior=await tx.rows(`SELECT request_hash,result FROM native_affiliate_portal_receipts WHERE ${draftScope} AND operation_id=?`,[...scopedArgs(s),raw.operation_id]);
   if(prior.length){if(prior[0].request_hash!==hash)throw new PortalError(409,"operation_mismatch");return {draft:parseJson(prior[0].result)};}
   await validateRefs(tx,s,profile.affiliate_id,kind,payload);
   const revision=randomUUID();let draftId=randomUUID();
   if(raw.revision!==undefined){
    const old=await tx.rows(`SELECT id FROM native_affiliate_portal_drafts WHERE ${draftScope} AND kind=? AND revision=? FOR UPDATE`,[...scopedArgs(s),kind,raw.revision]);
    if(old.length!==1)throw new PortalError(409,"revision_conflict");
    draftId=old[0].id;
    await tx.exec(`UPDATE native_affiliate_portal_drafts SET payload=CAST(? AS jsonb),revision=?,operation_id=?,updated_at=NOW() WHERE ${draftScope} AND id=?`,[JSON.stringify(payload),revision,raw.operation_id,...scopedArgs(s),draftId]);
   }else{
    const counts=await tx.rows(`SELECT COUNT(*) AS n FROM native_affiliate_portal_drafts WHERE ${draftScope} AND kind=?`,[...scopedArgs(s),kind]);
    if(Number(counts[0].n)>=30)throw new PortalError(409,"draft_limit");
    await tx.exec("INSERT INTO native_affiliate_portal_drafts(id,owner_user_id,brand_id,affiliate_user_id,credential_id,kind,payload,revision,operation_id) VALUES(?,?,?,?,?,?,CAST(? AS jsonb),?,?)",[draftId,...scopedArgs(s),kind,JSON.stringify(payload),revision,raw.operation_id]);
   }
   const [r]=await tx.rows(`SELECT ${proj} FROM native_affiliate_portal_drafts WHERE ${draftScope} AND id=?`,[...scopedArgs(s),draftId]);const result=safeDraft(r);
   await tx.exec("INSERT INTO native_affiliate_portal_receipts(owner_user_id,brand_id,affiliate_user_id,credential_id,operation_id,request_hash,result) VALUES(?,?,?,?,?,?,CAST(? AS jsonb))",[...scopedArgs(s),raw.operation_id,hash,JSON.stringify(result)]);
   return {draft:result};
  });
 }
}
