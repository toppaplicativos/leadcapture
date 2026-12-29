import {getPool} from "../config/database";
import {quotaOverview} from "./nativeSharedQuota";
import {OrderOperationError} from "./nativeOrderOperations";

type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type ReadinessScope={userId:string;brandId:string};
export type ReadinessAccess={campaigns:boolean;automations:boolean;monthlyLimit:number|null};
type State="observed"|"blocked"|"unknown";
type Area="campaigns"|"automations"|"pilot";
type Evidence="configuration"|"qa"|"legacy"|"implementation";
type Action="campaigns"|"automations"|"connections"|null;
type Check={id:string;area:Area;state:State;evidence:Evidence;reason:string;count:number|null;more:boolean;action:Action};
const valid=(v:unknown)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,80}$/.test(v);
const scope="user_id=? AND brand_id=?";
const cap=200;
const required={
 native_campaign_plans:["user_id","brand_id","id","version","archived","strategy"],
 native_campaign_plan_receipts:["user_id","brand_id","operation_id"],
 native_campaign_plan_pilot_brands:["user_id","brand_id","enabled"],
 native_campaign_marketing_proofs:["user_id","brand_id","instance_id","sender_phone","phone","channel","purpose","source","proof_ref","notice_version","granted_at","verified_at","revoked_at"],
 lgpd_optouts:["phone_normalized","email_normalized"],wa_send_blocks:["user_id","brand_id","phone_normalized","scope","active","expires_at"],wa_message_consents:["user_id","brand_id","phone_normalized","purpose","revoked_at"],
 whatsapp_instances:["created_by","brand_id","owner_type","status","phone"],
 native_campaign_sandbox_runs:["user_id","brand_id","id","state","integrated"],
 native_campaign_sandbox_actors:["user_id","brand_id","run_id","actor","consent"],
 native_campaign_sandbox_tasks:["user_id","brand_id","run_id","state","attempts"],
 native_campaign_sandbox_commands:["user_id","brand_id","run_id","operation_id"],
 native_campaign_sandbox_provider_events:["user_id","brand_id","run_id","outcome"],
 native_campaign_sandbox_gate_channels:["user_id","brand_id","account","enabled","revision"],
 native_campaign_sandbox_gate_subjects:["user_id","brand_id","account","purpose","actor","decision"],
 native_campaign_sandbox_gate_reviews:["user_id","brand_id","run_id","plan_fingerprint","audience_fingerprint","channel_revision"],
 native_campaign_sandbox_status_attempts:["user_id","brand_id","run_id","seq","attempt"],
 native_campaign_sandbox_status_events:["user_id","brand_id","run_id","outcome"],
 campaign_history:["user_id","brand_id","status"],
 native_automation_draft_revisions:["user_id","brand_id","id","version","definition"],
 native_automation_draft_receipts:["user_id","brand_id","operation_id"],
 native_automation_draft_pilot_brands:["user_id","brand_id","enabled"],
 automation_definitions:["user_id","brand_id","ativa","status"],
 brand_automations:["user_id","brand_id","status"]
} as const;
type Table=keyof typeof required;
const campaignTables=(Object.keys(required) as Table[]).filter(x=>!["native_automation_draft_revisions","native_automation_draft_receipts","native_automation_draft_pilot_brands","automation_definitions","brand_automations"].includes(x));
const automationTables=(Object.keys(required) as Table[]).filter(x=>!campaignTables.includes(x));

// Read-only inspection. No provider, recipient identity, proof payload, credentials,
// real execution, enablement or mutation is accessible here. "observed" is
// evidence about a source, never permission for a real pilot.
export class NativeOperationalReadiness {
 constructor(private pool=getPool,private now=()=>new Date()){}
 async report(s:ReadinessScope,access:ReadinessAccess,raw:unknown){
  if(!valid(s.userId)||!valid(s.brandId)||!access.campaigns&&!access.automations)throw new OrderOperationError("brand_scope_required",403);
  if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).length)throw new OrderOperationError("invalid_input",400);
  const db=await this.pool().getConnection();
  try{
   await db.query("BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   await db.query("SET LOCAL statement_timeout = '5s'");
   // A denied or hidden aggregate must not become a reassuring zero.
   await db.query("SET LOCAL row_security = off");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'",[s.brandId,s.userId]);
   if(b.length!==1)throw new OrderOperationError("brand_scope_required",403);
   const tables=[...(access.campaigns?campaignTables:[]),...(access.automations?automationTables:[])];
   const [cols]=await db.query<any[]>("SELECT table_name,column_name FROM information_schema.columns WHERE table_schema=current_schema() AND table_name IN ("+tables.map(()=>"?").join(",")+")",tables);
   const has=(...ts:Table[])=>ts.every(t=>required[t].every(c=>cols.some(r=>r.table_name===t&&r.column_name===c)));
   const counted=async(sql:string,args:any[]=[s.userId,s.brandId])=>{
    const [r]=await db.query<any[]>("SELECT count(*)::int AS n FROM ("+sql+" LIMIT "+(cap+1)+") bounded",args);
    const n=Number(r[0]?.n);if(!Number.isSafeInteger(n)||n<0||n>cap+1)throw Error("invalid_count");
    return {count:Math.min(n,cap),more:n>cap};
   };
   const enabled=async(table:Table,flag:string,available:boolean)=>{
    if(!available)return "schema_missing";
    if(process.env[flag]!=="true")return "flag_disabled";
    const [r]=await db.query<any[]>("SELECT enabled FROM "+table+" WHERE "+scope,[s.userId,s.brandId]);
    return r.length===1&&r[0].enabled===true?"enabled":"not_enrolled";
   };
   const checks:Check[]=[];
   const add=(id:string,area:Area,state:State,evidence:Evidence,reason:string,action:Action=null,n:{count:number;more:boolean}|null=null)=>checks.push({id,area,state,evidence,reason,count:n?.count??null,more:n?.more??false,action});
   const config=(id:string,area:Area,reason:string,action:Action,n:{count:number;more:boolean}|null=null)=>add(id,area,reason==="enabled"?"observed":reason==="schema_missing"?"unknown":"blocked","configuration",reason,action,n);
   if(access.campaigns){
    const planning=await enabled("native_campaign_plan_pilot_brands","NATIVE_CAMPAIGN_PLANNING_ENABLED",has("native_campaign_plans","native_campaign_plan_receipts","native_campaign_plan_pilot_brands"));
    const plans=has("native_campaign_plans")?await counted("SELECT 1 FROM native_campaign_plans WHERE "+scope+" AND archived=false AND strategy IS NOT NULL"):null;
    config("campaign_planning","campaigns",planning,"campaigns",plans);
    const sources=has("native_campaign_marketing_proofs","lgpd_optouts","wa_send_blocks","wa_message_consents","whatsapp_instances");
    config("audience_sources","campaigns",!sources?"schema_missing":planning!=="enabled"?planning:process.env.NATIVE_CAMPAIGN_AUDIENCE_ENABLED==="true"?"enabled":"flag_disabled","campaigns");
    if(has("whatsapp_instances")){
     // Same syntactic phone condition as the existing audience review.
     // COUNT only, no sender number/identifier is disclosed or probed.
     const n=await counted("SELECT 1 FROM whatsapp_instances WHERE created_by=? AND brand_id=? AND owner_type='admin' AND status='connected' AND phone ~ '^[+]{0,1}[0-9 ().-]+$' AND regexp_replace(phone,'[^0-9]','','g') ~ '^55[1-9][0-9]{9,10}$'");
     add("sender_record","campaigns",n.count?"observed":"blocked","legacy",n.count?"connected_record":"no_connected_record",null,n);
    }else add("sender_record","campaigns","unknown","legacy","schema_missing");
    const sandbox=has("native_campaign_sandbox_runs","native_campaign_sandbox_actors","native_campaign_sandbox_tasks","native_campaign_sandbox_commands","native_campaign_sandbox_provider_events","native_campaign_sandbox_gate_channels","native_campaign_sandbox_gate_subjects","native_campaign_sandbox_gate_reviews","native_campaign_sandbox_status_attempts","native_campaign_sandbox_status_events");
    const qaReason=!sandbox?"schema_missing":planning!=="enabled"?planning:["NATIVE_CAMPAIGN_SANDBOX_ENABLED","NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED","NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED"].every(f=>process.env[f]==="true")?"enabled":"flag_disabled";
    const runs=has("native_campaign_sandbox_runs")?await counted("SELECT 1 FROM native_campaign_sandbox_runs WHERE "+scope+" AND integrated=true"):null;
    config("queue_configuration","campaigns",qaReason,"campaigns",runs);
    if(sandbox){
     const unresolved=await counted("SELECT 1 FROM native_campaign_sandbox_tasks t JOIN native_campaign_sandbox_runs r ON r.user_id=t.user_id AND r.brand_id=t.brand_id AND r.id=t.run_id WHERE t.user_id=? AND t.brand_id=? AND r.integrated=true AND t.state IN ('leased','uncertain','failed')");
     const accepted=await counted("SELECT 1 FROM native_campaign_sandbox_provider_events e JOIN native_campaign_sandbox_runs r ON r.user_id=e.user_id AND r.brand_id=e.brand_id AND r.id=e.run_id WHERE e.user_id=? AND e.brand_id=? AND r.integrated=true AND e.outcome='accepted'");
     add("queue_reconciliation","campaigns",unresolved.count?"blocked":accepted.count?"observed":"unknown","qa",unresolved.count?"unresolved_attempts":accepted.count?"no_pending_qa":"no_qa_receipts","campaigns",unresolved);
     add("queue_receipts","campaigns",accepted.count?"observed":"unknown","qa",accepted.count?"fake_receipts":"no_qa_receipts","campaigns",accepted);
    }else{
     add("queue_reconciliation","campaigns","unknown","qa","schema_missing","campaigns");
     add("queue_receipts","campaigns","unknown","qa","schema_missing","campaigns");
    }
    if(has("campaign_history")){
     const n=await counted("SELECT 1 FROM campaign_history WHERE "+scope+" AND status IN ('running','scheduled')");
     add("legacy_campaigns","campaigns",n.count?"blocked":"observed","legacy",n.count?"legacy_active":"no_active_rows","campaigns",n);
    }else add("legacy_campaigns","campaigns","unknown","legacy","schema_missing","campaigns");
   }
   if(access.automations){
    const draft=await enabled("native_automation_draft_pilot_brands","NATIVE_AUTOMATION_DRAFTS_ENABLED",has("native_automation_draft_revisions","native_automation_draft_receipts","native_automation_draft_pilot_brands"));
    const n=has("native_automation_draft_revisions")?await counted("SELECT DISTINCT id FROM native_automation_draft_revisions WHERE "+scope):null;
    config("automation_editor","automations",draft,"automations",n);
    // The laboratory doesn't persist reports: cannot assert replay passed for
    // any saved rule just because some revisions exist.
    add("automation_replay","automations","unknown","qa","replay_not_persisted","automations");
    if(has("automation_definitions","brand_automations")){
     const defs=await counted("SELECT 1 FROM automation_definitions WHERE "+scope+" AND ativa=true");
     const brand=await counted("SELECT 1 FROM brand_automations WHERE "+scope+" AND status='active'");
     const count=Math.min(cap,defs.count+brand.count),more=defs.more||brand.more||defs.count+brand.count>cap;
     add("legacy_automations","automations",count?"blocked":"observed","legacy",count?"legacy_active":"no_active_rows","automations",{count,more});
    }else add("legacy_automations","automations","unknown","legacy","schema_missing","automations");
   }
   // These are deliberately hard release gaps in this build, independent
   // of installed tables, legacy "connected" state and fictional proof.
   if(access.campaigns||access.automations){
    add("trusted_consent","pilot","blocked","implementation","trusted_ingress_missing");
    add("official_sender","pilot","blocked","implementation","official_sender_unverified");
    add("shared_budget","pilot","blocked","implementation","shared_quota_missing");
    add("worker","pilot","blocked","implementation","native_worker_missing");
    add("callback","pilot","blocked","implementation","official_callback_missing");
    add("rollback","pilot","unknown","implementation","staging_rollback_unverified");
   }
   const limit=access.campaigns&&typeof access.monthlyLimit==="number"&&Number.isSafeInteger(access.monthlyLimit)&&access.monthlyLimit>=-1?access.monthlyLimit:null;
   const qa_budget=access.campaigns&&access.automations?await quotaOverview(db,s,this.now()):null;
   const out={qa_budget,mode:"read_only_preflight",dispatch_enabled:false,pilot_ready:false,checked_at:this.now().toISOString(),modules:{campaigns:access.campaigns,automations:access.automations},monthly_plan_limit:limit,shared_usage_verified:false,checks};
   await db.query("COMMIT");return out;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
}
