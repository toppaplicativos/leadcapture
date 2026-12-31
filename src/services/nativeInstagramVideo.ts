import {createHash} from "crypto";
import {execFile} from "child_process";
import {promisify} from "util";
import {mkdtemp,writeFile,readFile,rm} from "fs/promises";
import {tmpdir} from "os";
import path from "path";
import {getPool} from "../config/database";
const exec=promisify(execFile),MAX=6*1024*1024;
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class VideoError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new VideoError(code,status);};
const digest=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const sha=(bytes:Buffer)=>createHash("sha256").update(bytes).digest("hex");
const args=(s:Scope)=>[s.userId,s.brandId];
const validId=(v:any)=>typeof v==="string"&&/^[a-f0-9]{40}$/.test(v);
const fields=(v:any,ks:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!ks.includes(k)))fail("invalid_video");};
async function rows(db:Db,sql:string,a:any[]=[]){const[r]=await db.query<any[]>(sql,a);return r;}
export interface PrivateVideoStorage {signUpload(key:string):Promise<string>;get(key:string):Promise<Buffer>;signPreview(key:string):Promise<string>;}
/** Dedicated, bucket-scoped server JWT only. Never use an admin password or browser session. */
export class SupabasePrivateVideoStorage implements PrivateVideoStorage{
 constructor(private origin=process.env.NATIVE_IG_VIDEO_STORAGE_ORIGIN||"",private bucket=process.env.NATIVE_IG_VIDEO_BUCKET||"",private publishable=process.env.NATIVE_IG_VIDEO_PUBLISHABLE_KEY||"",private scopedJwt=process.env.NATIVE_IG_VIDEO_SCOPED_JWT||""){
  if(!/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(origin)||!/^ig-private-[a-z0-9-]+$/.test(bucket)||!publishable||!scopedJwt)fail("video_storage_unconfigured",503);
  // Never accept service_role JWT or Supabase secret keys. The dedicated token must be RLS-scoped.
  try{const claims=JSON.parse(Buffer.from(scopedJwt.split(".")[1],"base64url").toString("utf8"));if(claims.role!=="authenticated"||!claims.sub)fail("video_storage_unconfigured",503);}catch{fail("video_storage_unconfigured",503);}
  if(!publishable.startsWith("sb_publishable_"))fail("video_storage_unconfigured",503);
 }
 private address(prefix:string,key:string){if(!/^[a-f0-9]{64}\/[a-f0-9]{40}\.mp4$/.test(key))fail("invalid_video");return this.origin+"/storage/v1/object/"+prefix+"/"+this.bucket+"/"+key;}
 private async sign(prefix:string,key:string,body?:any){
  const url=this.address(prefix,key),r=await fetch(url,{method:"POST",redirect:"error",headers:{apikey:this.publishable,Authorization:"Bearer "+this.scopedJwt,"Content-Type":"application/json","x-upsert":"false"},body:body?JSON.stringify(body):"{}",signal:AbortSignal.timeout(12000)});
  if(!r.ok)fail("storage_unavailable",503);
  const j=await r.json() as any,raw=j.url??j.signedURL;
  const u=new URL(raw,this.origin);const expected=new URL(url);
  // Storage REST may omit /storage/v1 in its relative signed URL.
  if(u.pathname.startsWith("/object/"))u.pathname="/storage/v1"+u.pathname;
  if(u.origin!==expected.origin||u.pathname!==expected.pathname||!u.searchParams.get("token")||u.hash||u.username||u.password)fail("storage_response_invalid",503);
  return u.toString();
 }
 signUpload(key:string){return this.sign("upload/sign",key);}
 signPreview(key:string){return this.sign("sign",key,{expiresIn:60});}
 async get(key:string){
  const r=await fetch(this.address("authenticated",key),{headers:{apikey:this.publishable,Authorization:"Bearer "+this.scopedJwt,"Cache-Control":"no-store"},redirect:"error",signal:AbortSignal.timeout(20000)});
  if(!r.ok||!r.body)fail("video_not_uploaded",409);
  const reader=r.body!.getReader(),parts:Uint8Array[]=[];let size=0;
  try{while(true){const {done,value}=await reader.read();if(done)break;if(value){size+=value.length;if(size>MAX)fail("video_too_large",413);parts.push(value);}}}finally{await reader.cancel().catch(()=>{});}
  return Buffer.concat(parts);
 }
}
export async function inspectVideo(bytes:Buffer,kind:string){
 const folder=await mkdtemp(path.join(tmpdir(),"igvideo-"));const file=path.join(folder,"source.mp4"),poster=path.join(folder,"poster.webp");
 try{
  if(bytes.length<12||bytes.length>MAX||bytes.subarray(4,8).toString()!=="ftyp")fail("invalid_video");
  await writeFile(file,bytes,{mode:0o600});
  const probe=await exec("ffprobe",["-v","error","-protocol_whitelist","file,pipe","-f","mov","-enable_drefs","0","-use_absolute_path","0","-show_streams","-show_format","-of","json",file],{timeout:12000,maxBuffer:200000});
  const data=JSON.parse(probe.stdout),vs=(data.streams||[]).filter((x:any)=>x.codec_type==="video"),as=(data.streams||[]).filter((x:any)=>x.codec_type==="audio");
  if(vs.length!==1||as.length>1||vs[0].codec_name!=="h264"||as.some((x:any)=>x.codec_name!=="aac"))fail("video_codec");
  const w=Number(vs[0].width),h=Number(vs[0].height),ms=Math.round(Number(data.format?.duration)*1000);
  if(!Number.isInteger(w)||!Number.isInteger(h)||w<64||h<64||w>1920||h>1920||!Number.isSafeInteger(ms)||ms<(kind==="REELS"?3000:1000)||ms>(kind==="REELS"?90000:60000)||kind==="REELS"&&w/h>.8)fail("video_format");
  await exec("ffmpeg",["-v","error","-protocol_whitelist","file,pipe","-f","mov","-enable_drefs","0","-use_absolute_path","0","-threads","1","-i",file,"-frames:v","1","-vf","scale=320:320:force_original_aspect_ratio=decrease","-c:v","libwebp","-quality","80",poster],{timeout:12000,maxBuffer:100000});
  const image=await readFile(poster);if(!image.length||image.length>131072)fail("video_poster");
  return {width:w,height:h,duration_ms:ms,poster:image};
 }catch(e){if(e instanceof VideoError)throw e;return fail("video_probe_unavailable",503);}finally{await rm(folder,{recursive:true,force:true});}
}
const view=(r:any)=>({id:"video:"+r.id,name:r.name,kind:r.kind,status:r.status,size:Number(r.expected_size),width:r.width==null?null:Number(r.width),height:r.height==null?null:Number(r.height),duration_ms:r.duration_ms==null?null:Number(r.duration_ms)});
export class NativeInstagramVideo{
 constructor(private pool=getPool,private storage:()=>PrivateVideoStorage=()=>new SupabasePrivateVideoStorage(),private probe=inspectVideo){}
 private async tx<T>(s:Scope,write:boolean,work:(db:Db)=>Promise<T>){
  if(process.env.NATIVE_INSTAGRAM_VIDEO_ENABLED!=="true")fail("video_disabled",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const u=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(u.length!==1)fail("scope_required",403);
   const [t]=await rows(db,"SELECT to_regclass('native_instagram_video_brands') AS pilot,to_regclass('native_instagram_video_assets') AS assets");if(!t.pilot||!t.assets)fail("video_disabled",403);
   const [p]=await rows(db,"SELECT enabled FROM native_instagram_video_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),args(s));if(p?.enabled!==true)fail("video_disabled",403);
   const r=await work(db);await db.query("COMMIT");return r;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async list(s:Scope){return this.tx(s,false,async db=>(await rows(db,"SELECT id,operation_id,name,kind,status,expected_size,width,height,duration_ms FROM native_instagram_video_assets WHERE user_id=? AND brand_id=? ORDER BY created_at DESC,id LIMIT 30",args(s))).map(r=>({...view(r),operation_id:r.operation_id})));}
 async prepare(s:Scope,raw:any){
  fields(raw,["operation_id","name","kind","size","sha256"]);if(typeof raw.operation_id!=="string"||!/^[a-f0-9]{32}$/.test(raw.operation_id)||typeof raw.name!=="string"||!raw.name.trim()||raw.name.length>120||/[\x00-\x1f\x7f]/.test(raw.name)||!["REELS","VIDEO","STORY"].includes(raw.kind)||!Number.isInteger(raw.size)||raw.size<12||raw.size>MAX||typeof raw.sha256!=="string"||!/^[a-f0-9]{64}$/.test(raw.sha256))fail("invalid_video");
  const r=await this.tx(s,true,async db=>{
   const [old]=await rows(db,"SELECT * FROM native_instagram_video_assets WHERE user_id=? AND brand_id=? AND operation_id=?",[...args(s),raw.operation_id]);
   if(old){if(old.name!==raw.name||old.kind!==raw.kind||Number(old.expected_size)!==raw.size||old.expected_sha!==raw.sha256)fail("operation_conflict",409);return old;}
   const [q]=await rows(db,"SELECT count(*)::int AS n,COALESCE(sum(expected_size),0)::bigint AS bytes FROM native_instagram_video_assets WHERE user_id=? AND brand_id=?",args(s));if(Number(q.n)>=30||Number(q.bytes)+raw.size>60*1024*1024)fail("video_quota",409);
   const id=digest(["ig-video",...args(s),raw.operation_id]).slice(0,40),key=digest(args(s))+"/"+id+".mp4";
   await db.query("INSERT INTO native_instagram_video_assets(user_id,brand_id,id,operation_id,name,kind,object_key,expected_size,expected_sha,status) VALUES(?,?,?,?,?,?,?,?,?,'pending')",[...args(s),id,raw.operation_id,raw.name,raw.kind,key,raw.size,raw.sha256]);
   return {id,name:raw.name,kind:raw.kind,status:"pending",object_key:key,expected_size:raw.size};
  });
  // No write lock held while signing. A prior successful upload is finalized instead of overwritten.
  let upload_url:string|null=null;if(r.status==="pending"){
   try{upload_url=await this.storage().signUpload(r.object_key);}catch(e){if(e instanceof VideoError&&e.code==="storage_unavailable")upload_url=null;else throw e;}
  }
  return {...view(r),operation_id:raw.operation_id,upload_url};
 }
 private async find(s:Scope,id:string){
  if(!validId(id))fail("video_unavailable",404);
  return this.tx(s,false,async db=>{const [r]=await rows(db,"SELECT * FROM native_instagram_video_assets WHERE user_id=? AND brand_id=? AND id=?",[...args(s),id]);if(!r)fail("video_unavailable",404);return r;});
 }
 async finalize(s:Scope,id:string){
  const r=await this.find(s,id);if(r.status==="ready")return view(r);if(r.status!=="pending")fail("video_rejected",409);
  const bytes=await this.storage().get(r.object_key);
  if(bytes.length!==Number(r.expected_size)||sha(bytes)!==r.expected_sha)fail("video_digest_mismatch",409);
  const result=await this.probe(bytes,r.kind);
  return this.tx(s,true,async db=>{
   const [current]=await rows(db,"SELECT * FROM native_instagram_video_assets WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[...args(s),id]);
   if(!current||current.expected_sha!==r.expected_sha)fail("video_unavailable",404);if(current.status==="ready")return view(current);if(current.status!=="pending")fail("video_rejected",409);
   await db.query("UPDATE native_instagram_video_assets SET status='ready',width=?,height=?,duration_ms=?,poster=? WHERE user_id=? AND brand_id=? AND id=?",[result.width,result.height,result.duration_ms,result.poster,...args(s),id]);
   return view({...r,...result,status:"ready"});
  });
 }
 async poster(s:Scope,id:string){const r=await this.find(s,id);if(r.status!=="ready")fail("video_unavailable",404);return {video:view(r),poster_base64:Buffer.from(r.poster).toString("base64")};}
 async preview(s:Scope,id:string){const r=await this.find(s,id);if(r.status!=="ready")fail("video_unavailable",404);return {video:view(r),poster_base64:Buffer.from(r.poster).toString("base64"),preview_url:await this.storage().signPreview(r.object_key)};}
}
