import {createHash} from "crypto";
import {getPool} from "../config/database";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class PublishLabError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new PublishLabError(code,status);};
const args=(s:Scope)=>[s.userId,s.brandId];
const digest=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const parse=(v:any)=>typeof v==="string"?JSON.parse(v):v;
const validJob=(v:any)=>typeof v==="string"&&/^[a-f0-9]{40}$/.test(v);
async function rows(db:Db,sql:string,a:any[]=[]){const[r]=await db.query<any[]>(sql,a);return r;}
const view=(r:any)=>({id:r.id,draft_id:r.draft_id,draft_revision:Number(r.draft_revision),caption:parse(r.payload).caption,status:r.status,attempts:Number(r.attempts),receipt:r.receipt??null,proposal_utc:r.proposal_utc??null,mode:"synthetic",external_actions:0});
export class NativeInstagramPublishLab{
 constructor(private pool=getPool){}
 private async tx<T>(s:Scope,write:boolean,work:(db:Db)=>Promise<T>){
  if(process.env.NATIVE_INSTAGRAM_PUBLISH_LAB_ENABLED!=="true")fail("publish_lab_disabled",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const u=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(u.length!==1)fail("scope_required",403);
   const [t]=await rows(db,"SELECT to_regclass('native_instagram_publish_lab_brands') AS pilot,to_regclass('native_instagram_publish_lab_jobs') AS jobs,to_regclass('native_instagram_publish_lab_receipts') AS receipts,to_regclass('native_instagram_drafts') AS drafts");
   if(!t.pilot||!t.jobs||!t.receipts||!t.drafts)fail("publish_lab_disabled",403);
   const [p]=await rows(db,"SELECT enabled FROM native_instagram_publish_lab_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),args(s));if(p?.enabled!==true)fail("publish_lab_disabled",403);
   const r=await work(db);await db.query("COMMIT");return r;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async inspect(db:Db,s:Scope,d:any){
  const p=parse(d.draft),media=p.media;
  if(!Array.isArray(media)||!["IMAGE","CAROUSEL","REELS","VIDEO","STORY"].includes(p.type)||media.length<(p.type==="CAROUSEL"?2:1)||media.length>(p.type==="CAROUSEL"?10:1)||new Set(media).size!==media.length)fail("media_incomplete",409);
  for(const id of media){
   if(/^private:[0-9a-f]{40}$/.test(id)&&!["REELS","VIDEO"].includes(p.type)){
    const [r]=await rows(db,"SELECT id FROM native_gallery_private_assets WHERE user_id=? AND brand_id=? AND id=? AND archived=false FOR SHARE",[...args(s),id.slice(8)]);if(!r)fail("media_unavailable",409);
   }else if(/^video:[0-9a-f]{40}$/.test(id)&&p.type!=="IMAGE"){
    const [r]=await rows(db,"SELECT kind FROM native_instagram_video_assets WHERE user_id=? AND brand_id=? AND id=? AND status='ready' FOR SHARE",[...args(s),id.slice(6)]);if(!r||r.kind!==(p.type==="CAROUSEL"?"VIDEO":p.type))fail("media_unavailable",409);
   }else fail("media_unavailable",409);
  }
  return p;
 }
 async list(s:Scope){return this.tx(s,false,async db=>(await rows(db,"SELECT * FROM native_instagram_publish_lab_jobs WHERE user_id=? AND brand_id=? ORDER BY updated_at DESC,id LIMIT 100",args(s))).map(view));}
 async prepare(s:Scope,raw:any){
  if(!raw||typeof raw!=="object"||Object.keys(raw).some(k=>!["draft_id","revision","confirm_synthetic"].includes(k))||typeof raw.draft_id!=="string"||!/^[0-9a-f-]{36}$/.test(raw.draft_id)||!Number.isInteger(raw.revision)||raw.revision<1||raw.confirm_synthetic!==true)fail("invalid_lab_job");
  return this.tx(s,true,async db=>{
   const [old]=await rows(db,"SELECT * FROM native_instagram_publish_lab_jobs WHERE user_id=? AND brand_id=? AND draft_id=? AND draft_revision=?",[...args(s),raw.draft_id,raw.revision]);if(old)return view(old);
   const [d]=await rows(db,"SELECT id,revision,draft FROM native_instagram_drafts WHERE user_id=? AND brand_id=? AND id=? FOR SHARE",[...args(s),raw.draft_id]);if(!d||Number(d.revision)!==raw.revision)fail("draft_revision_changed",409);
   const p=await this.inspect(db,s,d),id=digest(["ig-publish-lab",...args(s),d.id,d.revision]).slice(0,40),fingerprint=digest(p);
   const [n]=await rows(db,"SELECT count(*)::int AS n FROM native_instagram_publish_lab_jobs WHERE user_id=? AND brand_id=?",args(s));if(Number(n.n)>=100)fail("lab_limit",409);
   await db.query("INSERT INTO native_instagram_publish_lab_jobs(user_id,brand_id,id,draft_id,draft_revision,fingerprint,payload,proposal_utc,status) VALUES(?,?,?,?,?,?,?,?,'queued')",[...args(s),id,d.id,d.revision,fingerprint,JSON.stringify(p),p.proposed_utc]);
   return view({id,draft_id:d.id,draft_revision:d.revision,payload:p,status:"queued",attempts:0,proposal_utc:p.proposed_utc});
  });
 }
 async run(s:Scope,raw:any){
  if(!raw||Object.keys(raw).some(k=>!["id","scenario"].includes(k))||!validJob(raw.id)||!["normal","lost_ack","unknown","recover","cancel"].includes(raw.scenario))fail("invalid_lab_job");
  return this.tx(s,true,async db=>{
   const [j]=await rows(db,"SELECT * FROM native_instagram_publish_lab_jobs WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[...args(s),raw.id]);if(!j)fail("job_unavailable",404);
   const getReceipt=async()=> (await rows(db,"SELECT receipt FROM native_instagram_publish_lab_receipts WHERE user_id=? AND brand_id=? AND job_id=?",[...args(s),j.id]))[0];
   const receipt=await getReceipt();
   const status=async(state:string,receiptId:string|null,attempts:number)=>{await db.query("UPDATE native_instagram_publish_lab_jobs SET status=?,receipt=?,attempts=?,updated_at=NOW() WHERE user_id=? AND brand_id=? AND id=?",[state,receiptId,attempts,...args(s),j.id]);return view({...j,status:state,receipt:receiptId,attempts});};
   if(["confirmed","cancelled","stale"].includes(j.status))return view(j);
   if(receipt)return status("confirmed",receipt.receipt,1);
   if(j.status==="uncertain")return view(j); // No blind repeat after unknown acceptance.
   if(raw.scenario==="recover")return view(j);
   if(raw.scenario==="cancel")return status("cancelled",null,0);
   const [d]=await rows(db,"SELECT id,revision,draft FROM native_instagram_drafts WHERE user_id=? AND brand_id=? AND id=? FOR SHARE",[...args(s),j.draft_id]);if(!d||Number(d.revision)!==Number(j.draft_revision)||digest(parse(d.draft))!==j.fingerprint)return status("stale",null,0);
   try{await this.inspect(db,s,d);}catch(e){if(e instanceof PublishLabError)return status("stale",null,0);throw e;}
   if(raw.scenario==="unknown")return status("uncertain",null,1);
   // Synthetic provider acceptance + durable receipt share the transaction.
   const id="qa-"+digest(["synthetic-ig",...args(s),j.id,j.fingerprint]).slice(0,25);
   await db.query("INSERT INTO native_instagram_publish_lab_receipts(user_id,brand_id,job_id,receipt) VALUES(?,?,?,?)",[...args(s),j.id,id]);
   return status(raw.scenario==="lost_ack"?"accepted":"confirmed",raw.scenario==="lost_ack"?null:id,1);
  });
 }
}
