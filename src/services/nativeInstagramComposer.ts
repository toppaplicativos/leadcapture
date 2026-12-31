import {createHash,randomUUID} from "crypto";
import {getPool} from "../config/database";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class ComposerError extends Error {constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new ComposerError(code,status)};
const op=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const draftId=(v:any)=>typeof v==="string"&&/^[0-9a-f-]{36}$/.test(v);
const privateId=(v:any)=>typeof v==="string"&&/^private:[a-f0-9]{40}$/.test(v);
const videoId=(v:any)=>typeof v==='string'&&/^video:[a-f0-9]{40}$/.test(v);
const scopeArgs=(s:Scope)=>[s.userId,s.brandId];
const digest=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const parse=(v:any)=>typeof v==="string"?JSON.parse(v):v;
function fields(v:any,keys:string[]){if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");}
function str(v:any,max:number){if(typeof v!=="string"||[...v].length>max||/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(v))fail("invalid_input");return v as string;}
export function proposedUtc(wall:any){
 if(wall===null)return null;
 if(typeof wall!=="string"||!/^20\d\d-\d\d-\d\dT\d\d:\d\d$/.test(wall))fail("invalid_proposal_date");
 const iso=new Date(wall+":00-03:00");
 if(!Number.isFinite(+iso)||new Date(+iso-3*3600000).toISOString().slice(0,16)!==wall)fail("invalid_proposal_date");
 return iso.toISOString();
}
function validate(raw:any){
 fields(raw,["type","caption","media","alt_text","location","tags","collaborators","share_to_feed","audio_name","proposed_wall"]);
 const type=raw.type;if(!["IMAGE","CAROUSEL","REELS","VIDEO","STORY"].includes(type))fail("invalid_format");
 if(!Array.isArray(raw.media)||raw.media.length>(type==="CAROUSEL"?10:1)||raw.media.some((m:any)=>!(privateId(m)&&!["REELS","VIDEO"].includes(type)||videoId(m)&&type!=="IMAGE"))||new Set(raw.media).size!==raw.media.length)fail("invalid_media");
 function usernames(v:any,max:number){if(!Array.isArray(v)||v.length>max||v.some((x:any)=>typeof x!=="string"||!/^[\w.]{1,30}$/.test(x))||new Set(v).size!==v.length)fail("invalid_tags");return v;}
 if(typeof raw.share_to_feed!=="boolean")fail("invalid_input");
 const wall=raw.proposed_wall??null;
 return {type,caption:str(raw.caption,2200),media:raw.media as string[],alt_text:str(raw.alt_text,1000),location:str(raw.location,200),tags:usernames(raw.tags,20),collaborators:usernames(raw.collaborators,3),share_to_feed:raw.share_to_feed,audio_name:str(raw.audio_name,100),proposed_wall:wall,proposed_utc:proposedUtc(wall),zone:"America/Fortaleza"};
}
async function rows(db:Db,sql:string,args:any[]=[]){const [r]=await db.query<any[]>(sql,args);return r;}
export class NativeInstagramComposer {
 constructor(private pool=getPool){}
 private async tx<T>(s:Scope,write:boolean,work:(db:Db)=>Promise<T>){
  if(!/^[A-Za-z0-9_-]{1,64}$/.test(s.userId)||!/^[A-Za-z0-9_-]{1,64}$/.test(s.brandId))fail("brand_scope_required",403);
  if(process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED!=="true")fail("composer_disabled",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN READ ONLY");
   const owner=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(owner.length!==1)fail("brand_scope_required",403);
   const [tables]=await rows(db,"SELECT to_regclass('native_instagram_composer_brands') AS pilot,to_regclass('native_instagram_drafts') AS drafts,to_regclass('native_instagram_draft_receipts') AS receipts");
   if(!tables.pilot||!tables.drafts||!tables.receipts)fail("composer_disabled",403);
   const p=await rows(db,"SELECT enabled FROM native_instagram_composer_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),scopeArgs(s));
   if(p[0]?.enabled!==true)fail("composer_disabled",403);
   const result=await work(db);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async list(s:Scope){return this.tx(s,false,async db=>{
  const ds=await rows(db,"SELECT id,revision,draft FROM native_instagram_drafts WHERE user_id=? AND brand_id=? ORDER BY updated_at DESC,id LIMIT 101",scopeArgs(s));
  if(ds.length>100)fail("draft_limit",409);
  return ds.map(r=>({id:r.id,revision:Number(r.revision),...parse(r.draft)}));
 });}
 async save(s:Scope,raw:any){
  fields(raw,["operation_id","id","revision","draft"]);
  if(!op(raw.operation_id)||!(raw.id===null||draftId(raw.id))||!Number.isInteger(raw.revision)||raw.revision<0||(raw.id===null)!==(raw.revision===0))fail("invalid_input");
  const data=validate(raw.draft),hash=digest([raw.id,raw.revision,data]);
  return this.tx(s,true,async db=>{
   const old=await rows(db,"SELECT payload_hash,result FROM native_instagram_draft_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scopeArgs(s),raw.operation_id]);
   if(old.length){if(old[0].payload_hash!==hash)fail("operation_conflict",409);return parse(old[0].result);}
   if(data.media.length){
    const [t]=await rows(db,"SELECT to_regclass('native_gallery_private_assets') AS gallery,to_regclass('native_instagram_video_assets') AS videos");
    for(const m of data.media){
     if(videoId(m)){
      if(!t.videos)fail("media_unavailable",409);
      const v=await rows(db,"SELECT kind FROM native_instagram_video_assets WHERE user_id=? AND brand_id=? AND id=? AND status='ready' FOR SHARE",[...scopeArgs(s),m.slice(6)]);
      if(v.length!==1||v[0].kind!==(data.type==="CAROUSEL"?"VIDEO":data.type))fail("media_unavailable",409);
     }else{
      if(!t.gallery)fail("media_unavailable",409);
      const a=await rows(db,"SELECT id FROM native_gallery_private_assets WHERE user_id=? AND brand_id=? AND id=? AND archived=false FOR SHARE",[...scopeArgs(s),m.slice(8)]);
      if(a.length!==1)fail("media_unavailable",409);
     }
    }
   }
   let id=raw.id??randomUUID(),rev=raw.revision+1;
   if(raw.id===null){
    const [c]=await rows(db,"SELECT count(*)::int AS n FROM native_instagram_drafts WHERE user_id=? AND brand_id=?",scopeArgs(s));if(Number(c.n)>=100)fail("draft_limit",409);
    await db.query("INSERT INTO native_instagram_drafts(user_id,brand_id,id,revision,draft) VALUES(?,?,?,?,?)",[...scopeArgs(s),id,rev,JSON.stringify(data)]);
   }else{
    const row=await rows(db,"SELECT revision FROM native_instagram_drafts WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[...scopeArgs(s),id]);
    if(row.length!==1)fail("draft_unavailable",404);if(Number(row[0].revision)!==raw.revision)fail("revision_conflict",409);
    await db.query("UPDATE native_instagram_drafts SET revision=?,draft=?,updated_at=NOW() WHERE user_id=? AND brand_id=? AND id=?",[rev,JSON.stringify(data),...scopeArgs(s),id]);
   }
   const result={operation_id:raw.operation_id,draft:{id,revision:rev,...data}};
   await db.query("INSERT INTO native_instagram_draft_receipts(user_id,brand_id,operation_id,payload_hash,result) VALUES(?,?,?,?,?)",[...scopeArgs(s),raw.operation_id,hash,JSON.stringify(result)]);
   return result;
  });
 }
 async templates(s:Scope){
  return this.tx(s,false,async db=>{
   const [t]=await rows(db,"SELECT to_regclass('instagram_caption_templates') AS templates");if(!t.templates)fail("templates_unavailable",503);
   return (await rows(db,"SELECT id,label,body FROM instagram_caption_templates WHERE brand_id=? ORDER BY created_at DESC,id LIMIT 50",[s.brandId])).map(r=>({id:r.id,label:r.label,body:r.body}));
  });
 }
 async saveTemplate(s:Scope,raw:any){
  fields(raw,["operation_id","label","body"]);if(!op(raw.operation_id))fail("invalid_input");
  const label=str(raw.label,120).trim(),body=str(raw.body,2200).trim();if(!label||!body)fail("invalid_input");
  const bytes=digest(["caption-template",...scopeArgs(s),raw.operation_id]).slice(0,32);
  const id=[bytes.slice(0,8),bytes.slice(8,12),bytes.slice(12,16),bytes.slice(16,20),bytes.slice(20)].join("-"), hash=digest(["caption-template",label,body]);
  return this.tx(s,true,async db=>{
   const [t]=await rows(db,"SELECT to_regclass('instagram_caption_templates') AS templates");if(!t.templates)fail("templates_unavailable",503);
   const receipt=await rows(db,"SELECT payload_hash,result FROM native_instagram_draft_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scopeArgs(s),raw.operation_id]);
   if(receipt.length){if(receipt[0].payload_hash!==hash)fail("operation_conflict",409);return parse(receipt[0].result);}
   const old=await rows(db,"SELECT id,brand_id,label,body FROM instagram_caption_templates WHERE id=? FOR UPDATE",[id]);
   if(old.length)fail("operation_conflict",409);
   const [n]=await rows(db,"SELECT count(*)::int AS n FROM instagram_caption_templates WHERE brand_id=?",[s.brandId]);if(Number(n.n)>=50)fail("template_limit",409);
   await db.query("INSERT INTO instagram_caption_templates(id,brand_id,label,body) VALUES(?,?,?,?)",[id,s.brandId,label,body]);
   const result={id,label,body};
   await db.query("INSERT INTO native_instagram_draft_receipts(user_id,brand_id,operation_id,payload_hash,result) VALUES(?,?,?,?,?)",[...scopeArgs(s),raw.operation_id,hash,JSON.stringify(result)]);
   return result;
  });
 }
 async deleteTemplate(s:Scope,raw:any){
  fields(raw,["id","label","body","confirm"]);if(!draftId(raw.id)||raw.confirm!==true)fail("invalid_input");
  const label=str(raw.label,255),body=str(raw.body,2200);
  return this.tx(s,true,async db=>{
   const existing=await rows(db,"SELECT id,label,body FROM instagram_caption_templates WHERE brand_id=? AND id=? FOR UPDATE",[s.brandId,raw.id]);
   if(!existing.length)return {removed:false};
   if(existing[0].label!==label||existing[0].body!==body)fail("revision_conflict",409);
   await db.query("DELETE FROM instagram_caption_templates WHERE brand_id=? AND id=?",[s.brandId,raw.id]);return {removed:true};
  });
 }

}
