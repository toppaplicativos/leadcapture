import {createHash,createHmac,randomBytes,timingSafeEqual} from "crypto";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
import {parseBlocks,parseStrategy} from "./nativeCampaignPlanning";
import type {CampaignScope} from "./nativeCampaignPlanning";

type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const uid=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const integer=(v:any)=>Number.isSafeInteger(v)&&v>0;
const fields=(v:any,k:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).length!==k.length||k.some(x=>!Object.prototype.hasOwnProperty.call(v,x)))fail("invalid_consent_lab_input");};
const hash=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const mac=(key:string,v:unknown)=>createHmac("sha256",Buffer.from(key,"hex")).update(JSON.stringify(v)).digest("hex");
const json=(v:any)=>typeof v==="string"?JSON.parse(v):v;
const actions=["authorize","first_accept","confirm","replay","advance","withdraw","rotate_alias","revoke_channel"] as const;
const scenarios=["valid","wrong_account","wrong_actor","wrong_notice","wrong_token","bad_signature"] as const;
type Action=typeof actions[number];type Scenario=typeof scenarios[number];
const account="QA-CONTA",sender="QA-REMETENTE",portfolio="QA-NEGOCIO",notice="qa-marketing-v1",purpose="marketing";
export const CONSENT_LAB_NOTICE="Aceito receber novidades e ofertas desta marca pelo canal WhatsApp de teste. Posso cancelar a qualquer momento. Nenhuma mensagem real será enviada.";
type Consent="absent"|"pending"|"verified"|"expired"|"withdrawn"|"identity_changed";
type Challenge={hash:string;first_event:string;alias:string;issued_at:number;expires_at:number};
type State={channel:"unverified"|"authorized"|"revoked";consent:Consent;clock:number;alias:number;suppressed:boolean;challenge:Challenge|null;proof:{event:string;alias:string;verified_at:number}|null;seen:string[]};
type Binding={owner:string;brand:string;run:string;plan:string;version:number};
type Envelope={kind:string;event:string;owner:string;brand:string;run:string;plan:string;version:number;portfolio:string;account:string;sender:string;actor:string;alias:string;notice:string;purpose:string;token:string};
const binding=(s:CampaignScope,r:any):Binding=>({owner:s.userId,brand:s.brandId,run:r.id,plan:r.plan_id,version:Number(r.plan_version)});
const alias=(n:number)=>"QA.BSUID-"+n;
function envelope(b:Binding,s:State,kind:string,event:string,token=""):Envelope{
 return {kind,event,...b,portfolio,account,sender,actor:"QA-1",alias:alias(s.alias),notice,purpose,token};
}
function signedEqual(a:string,b:string){
 return /^[a-f0-9]{64}$/.test(a)&&/^[a-f0-9]{64}$/.test(b)&&timingSafeEqual(Buffer.from(a,"hex"),Buffer.from(b,"hex"));
}
// An isolated QA signature, never a real provider signature. No network inputs
// or user-controlled provider event body reaches the administrative route.
export function verifyConsentLabEnvelope(key:string,received:Envelope,signature:string,expected:Envelope){
 if(!signedEqual(signature,mac(key,received)))return "signature_invalid";
 if(received.owner!==expected.owner||received.brand!==expected.brand||received.run!==expected.run||received.plan!==expected.plan||received.version!==expected.version||
    received.portfolio!==expected.portfolio||received.account!==expected.account||received.sender!==expected.sender)return "channel_mismatch";
 if(received.actor!==expected.actor||received.alias!==expected.alias)return "actor_mismatch";
 if(received.notice!==expected.notice||received.purpose!==expected.purpose)return "notice_mismatch";
 if(received.kind!==expected.kind||received.event!==expected.event)return "event_mismatch";
 if(!signedEqual(hash(received.token),hash(expected.token)))return "challenge_mismatch";
 return "matched";
}
export function newConsentLabState():State{return {channel:"unverified",consent:"absent",clock:0,alias:1,suppressed:false,challenge:null,proof:null,seen:[]};}
export function consentLabEligible(s:State){return s.channel==="authorized"&&s.consent==="verified"&&!s.suppressed&&s.proof?.alias===alias(s.alias);}
function token(key:string,b:Binding,c:Challenge){return mac(key,[b,c.first_event,c.alias,c.issued_at,c.expires_at,notice,purpose]);}
function expire(s:State){if(s.consent==="pending"&&s.challenge&&s.clock>=s.challenge.expires_at)s.consent="expired";}
export function reduceConsentLab(original:State,b:Binding,key:string,operation:string,action:Action,scenario:Scenario|null){
 const s:State=JSON.parse(JSON.stringify(original));
 // Every action is recorded; the only clock is a synthetic elapsed clock.
 const event=hash([b.run,operation,action]).slice(0,24);
 let ref=event,outcome="state_blocked";
 expire(s);
 const receive=(kind:string,evt:string,rawToken="",variant:Scenario="valid")=>{
  const e=envelope(b,s,kind,evt,rawToken),r={...e};
  if(variant==="wrong_account")r.sender="QA-OUTRO-REMETENTE";
  if(variant==="wrong_actor")r.alias="QA.BSUID-OUTRO";
  if(variant==="wrong_notice")r.notice="qa-marketing-obsolete";
  if(variant==="wrong_token")r.token="qa-token-invalido";
  const checked=verifyConsentLabEnvelope(key,r,variant==="bad_signature"?"0".repeat(64):mac(key,r),e);
  if(checked!=="matched")return checked;
  if(s.seen.includes(evt))return "duplicate_event";
  s.seen.push(evt);
  return "matched";
 };
 switch(action){
  case "authorize":
   if(s.channel==="unverified"&&receive("channel_authorization",event)==="matched"){s.channel="authorized";outcome="channel_verified";}
   break;
  case "first_accept":
   if(s.channel==="authorized"&&!s.suppressed&&["absent","expired","identity_changed"].includes(s.consent)&&receive("subject_first_accept",event)==="matched"){
    const c:Challenge={hash:"",first_event:event,alias:alias(s.alias),issued_at:s.clock,expires_at:s.clock+600};
    c.hash=hash(token(key,b,c));s.challenge=c;s.consent="pending";s.proof=null;outcome="challenge_issued";
   }
   break;
  case "confirm":
   if(s.channel!=="authorized"){outcome="channel_unverified";break;}
   if(s.suppressed){outcome="suppressed";break;}
   if(s.consent==="expired"){outcome="challenge_expired";break;}
   if(s.consent!=="pending"||!s.challenge)break;
   if(s.challenge.alias!==alias(s.alias)){outcome="actor_mismatch";break;}
   const rawToken=token(key,b,s.challenge);
   if(!signedEqual(hash(rawToken),s.challenge.hash)){outcome="challenge_mismatch";break;}
   outcome=receive("subject_second_accept",event,rawToken,scenario??"valid");
   if(outcome==="matched"){s.proof={event,alias:alias(s.alias),verified_at:s.clock};s.consent="verified";outcome="proof_verified";}
   break;
  case "replay":
   if(!s.proof||!s.challenge)break;
   // Reconstruct the exact previously accepted fake envelope; no new grant.
   ref=s.proof.event;
   if(s.proof.alias!==alias(s.alias)){outcome="actor_mismatch";break;}
   outcome=receive("subject_second_accept",ref,token(key,b,s.challenge));
   if(outcome==="matched")outcome="state_blocked";
   break;
  case "advance":
   s.clock+=601;expire(s);outcome=s.consent==="expired"?"challenge_expired":"clock_advanced";
   break;
  case "withdraw":
   if(receive("subject_withdrawal",event)==="matched"){
    s.suppressed=true;s.consent="withdrawn";outcome="suppression_recorded";
   }
   break;
  case "rotate_alias":
   if(receive("verified_alias_change",event)==="matched"){
    s.alias++;
    if(!s.suppressed){s.consent="identity_changed";s.challenge=null;s.proof=null;}
    outcome=s.suppressed?"suppression_preserved":"identity_recheck";
   }
   break;
  case "revoke_channel":
   if(receive("channel_revocation",event)==="matched"){s.channel="revoked";outcome="channel_revoked";}
   break;
 }
 return {state:s,outcome,event_ref:ref};
}
const where="user_id=? AND brand_id=?";
const args=(s:CampaignScope)=>[s.userId,s.brandId];
export class NativeCampaignConsentLab{
 constructor(private pool=getPool){}
 private async tx<T>(s:CampaignScope,write:boolean,fn:(db:Db,enabled:boolean,available:boolean)=>Promise<T>){
  if(!uid(s.userId)||!uid(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();
  try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   await db.query("SET LOCAL statement_timeout = '5s'");await db.query("SET LOCAL row_security = off");
   const [b]=await db.query<any[]>("SELECT id FROM brand_units WHERE user_id=? AND id=? AND status='active'"+(write?" FOR SHARE":""),[s.userId,s.brandId]);
   if(b.length!==1)fail("brand_scope_required",403);
   const [t]=await db.query<any[]>("SELECT to_regclass('native_campaign_plans') AS plans,to_regclass('native_campaign_plan_pilot_brands') AS pilot,to_regclass('native_campaign_consent_lab_runs') AS runs,to_regclass('native_campaign_consent_lab_events') AS events");
   const available=Object.values(t[0]).every(Boolean);let enabled=false;
   if(available&&process.env.NATIVE_CAMPAIGN_CONSENT_LAB_ENABLED==="true"&&process.env.NATIVE_CAMPAIGN_PLANNING_ENABLED==="true"){
    const [p]=await db.query<any[]>("SELECT enabled FROM native_campaign_plan_pilot_brands WHERE "+where+(write?" FOR SHARE":""),args(s));enabled=p.length===1&&p[0].enabled===true;
   }
   if(write&&!enabled)fail("consent_lab_disabled",403);
   const result=await fn(db,enabled,available);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async plan(db:Db,s:CampaignScope,planId:string,version:number,lock=false){
  const [r]=await db.query<any[]>("SELECT version,archived,blocks,strategy FROM native_campaign_plans WHERE "+where+" AND id=?"+(lock?" FOR SHARE":""),[...args(s),planId]);
  if(r.length!==1||Number(r[0].version)!==version||r[0].archived||!r[0].strategy)return false;
  const raw=json(r[0].blocks);
  if(!Array.isArray(raw)||raw.some((b:any)=>b?.useAi!==false||b?.aiInstruction!==""))return false;
  const blocks=parseBlocks(raw.map(({useAi,aiInstruction,...b}:any)=>b));
  parseStrategy(json(r[0].strategy));
  return blocks.some((b:any)=>b.channel==="whatsapp");
 }
 private async get(db:Db,s:CampaignScope,run:string,lock=false){
  const [r]=await db.query<any[]>("SELECT id,plan_id,plan_version,revision,qa_key,state,created_at,updated_at FROM native_campaign_consent_lab_runs WHERE "+where+" AND id=?"+(lock?" FOR UPDATE":""),[...args(s),run]);
  if(r.length!==1)fail("consent_lab_not_found",404);return r[0];
 }
 private async view(db:Db,s:CampaignScope,r:any,enabled:boolean){
  const v:State=json(r.state),current=await this.plan(db,s,r.plan_id,Number(r.plan_version));
  const [events]=await db.query<any[]>("SELECT revision,action,outcome,event_ref,clock_seconds FROM native_campaign_consent_lab_events WHERE "+where+" AND run_id=? ORDER BY revision",[...args(s),r.id]);
  // Refuse a partially hidden or inconsistent receipt trail. A positive QA
  // decision cannot rest on a mutable state label alone.
  if(events.length!==Number(r.revision)-1||events.some((e,i)=>Number(e.revision)!==i+2))fail("consent_lab_evidence_inconsistent",503);
  if(v.channel==="authorized"&&!events.some(e=>e.outcome==="channel_verified"))fail("consent_lab_evidence_inconsistent",503);
  if(v.suppressed&&!events.some(e=>e.outcome==="suppression_recorded"))fail("consent_lab_evidence_inconsistent",503);
  if(v.proof&&(!v.challenge||!v.seen.includes(v.proof.event)||!events.some(e=>e.outcome==="proof_verified"&&e.event_ref===v.proof!.event)||
     !events.some(e=>e.outcome==="challenge_issued"&&e.event_ref===v.challenge!.first_event)||
     !signedEqual(hash(token(r.qa_key,binding(s,r),v.challenge)),v.challenge.hash)))fail("consent_lab_evidence_inconsistent",503);
  if(v.consent==="verified"&&!v.proof)fail("consent_lab_evidence_inconsistent",503);
  return {synthetic:true,dispatch_enabled:false,run:{id:r.id,plan_id:r.plan_id,plan_version:Number(r.plan_version),revision:Number(r.revision),source_current:current,mutation_enabled:enabled&&current,
   account,sender,portfolio,actor:"QA-1",alias:alias(v.alias),notice,notice_text:CONSENT_LAB_NOTICE,purpose,channel:v.channel,consent:v.consent,suppressed:v.suppressed,clock:v.clock,
   challenge_expires_at:v.challenge?.expires_at??null,proof_ref:v.proof?.event??null,proof_alias:v.proof?.alias??null,verified_at:v.proof?.verified_at??null,would_eligible:current&&consentLabEligible(v),events}};
 }
 async list(s:CampaignScope,raw:any){
  fields(raw,["plan_id","version"]);if(!id(raw.plan_id)||!integer(raw.version))fail("invalid_consent_lab_input");
  return this.tx(s,false,async(db,enabled,available)=>{
   if(!available)return {available:false,enabled:false,synthetic:true,dispatch_enabled:false,plan_id:raw.plan_id,version:raw.version,runs:[]};
   const current=await this.plan(db,s,raw.plan_id,raw.version);
   const [runs]=await db.query<any[]>("SELECT id,revision,created_at FROM native_campaign_consent_lab_runs WHERE "+where+" AND plan_id=? AND plan_version=? ORDER BY created_at DESC,id DESC LIMIT 20",[...args(s),raw.plan_id,raw.version]);
   return {available:true,enabled:enabled&&current,synthetic:true,dispatch_enabled:false,plan_id:raw.plan_id,version:raw.version,runs};
  });
 }
 async detail(s:CampaignScope,raw:any){
  fields(raw,["run_id"]);if(!id(raw.run_id))fail("invalid_consent_lab_input");
  return this.tx(s,false,async(db,enabled,available)=>{if(!available)fail("consent_lab_unavailable",503);return this.view(db,s,await this.get(db,s,raw.run_id),enabled);});
 }
 async create(s:CampaignScope,raw:any){
  fields(raw,["id","plan_id","version","synthetic","confirm"]);
  if(!id(raw.id)||!id(raw.plan_id)||!integer(raw.version)||raw.synthetic!==true||raw.confirm!==true)fail("consent_lab_confirmation_required");
  return this.tx(s,true,async(db,enabled)=>{
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":consent-lab"]);
   if(!await this.plan(db,s,raw.plan_id,raw.version,true))fail("consent_lab_plan_required",409);
   const [old]=await db.query<any[]>("SELECT id,plan_id,plan_version,revision,qa_key,state FROM native_campaign_consent_lab_runs WHERE "+where+" AND id=?",[...args(s),raw.id]);
   if(old.length){if(old[0].plan_id!==raw.plan_id||Number(old[0].plan_version)!==raw.version)fail("idempotency_conflict",409);return this.view(db,s,old[0],enabled);}
   const [n]=await db.query<any[]>("SELECT count(*)::int AS n FROM native_campaign_consent_lab_runs WHERE "+where,args(s));if(Number(n[0].n)>=100)fail("consent_lab_limit",409);
   await db.query("INSERT INTO native_campaign_consent_lab_runs(user_id,brand_id,id,plan_id,plan_version,qa_key,state) VALUES(?,?,?,?,?,?,?::jsonb)",[...args(s),raw.id,raw.plan_id,raw.version,randomBytes(32).toString("hex"),JSON.stringify(newConsentLabState())]);
   return this.view(db,s,await this.get(db,s,raw.id),enabled);
  });
 }
 async command(s:CampaignScope,raw:any){
  fields(raw,["run_id","operation_id","revision","action","scenario"]);
  if(!id(raw.run_id)||!id(raw.operation_id)||!integer(raw.revision)||!actions.includes(raw.action)||(raw.action==="confirm"?!scenarios.includes(raw.scenario):raw.scenario!==null))fail("invalid_consent_lab_input");
  const fingerprint=hash([raw.run_id,raw.revision,raw.action,raw.scenario]);
  return this.tx(s,true,async(db,enabled)=>{
   const r=await this.get(db,s,raw.run_id,true);
   const [old]=await db.query<any[]>("SELECT fingerprint FROM native_campaign_consent_lab_events WHERE "+where+" AND run_id=? AND operation_id=?",[...args(s),r.id,raw.operation_id]);
   if(old.length){if(old[0].fingerprint!==fingerprint)fail("idempotency_conflict",409);return this.view(db,s,r,enabled);}
   await this.view(db,s,r,enabled);
   if(Number(r.revision)!==raw.revision||!await this.plan(db,s,r.plan_id,Number(r.plan_version),true))fail("revision_conflict",409);
   if(raw.revision>=101)fail("consent_lab_limit",409);
   const v=reduceConsentLab(json(r.state),binding(s,r),r.qa_key,raw.operation_id,raw.action,raw.scenario);
   const next=raw.revision+1;
   await db.query("INSERT INTO native_campaign_consent_lab_events(user_id,brand_id,run_id,operation_id,revision,fingerprint,action,outcome,event_ref,clock_seconds) VALUES(?,?,?,?,?,?,?,?,?,?)",[...args(s),r.id,raw.operation_id,next,fingerprint,raw.action,v.outcome,v.event_ref,v.state.clock]);
   await db.query("UPDATE native_campaign_consent_lab_runs SET revision=?,state=?::jsonb,updated_at=now() WHERE "+where+" AND id=?",[next,JSON.stringify(v.state),...args(s),r.id]);
   return this.view(db,s,await this.get(db,s,r.id),enabled);
  });
 }
}
