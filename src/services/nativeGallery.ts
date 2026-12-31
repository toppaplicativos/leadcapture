import {createHash} from "crypto";
import {constants} from "fs";
import {open,realpath} from "fs/promises";
import path from "path";
import sharp from "sharp";
import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type GalleryScope={userId:string;brandId:string};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(x:any)=>typeof x==="string"&&/^[a-zA-Z0-9_-]{1,100}$/.test(x);
const op=(x:any)=>typeof x==="string"&&/^[a-f0-9]{32}$/.test(x);
const scoped=(s:GalleryScope)=>[s.userId,s.brandId];
const digest=(x:any)=>createHash("sha256").update(JSON.stringify(x)).digest("hex");
const fields=(v:any,keys:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!keys.includes(k)))fail("invalid_input");};
const label=(v:any,max=120)=>typeof v==="string"?v.replace(/[\x00-\x1f\x7f]/g," ").trim().slice(0,max):"";
const folderNames:Record<string,string>={uploads:"Uploads",ia:"Criativos IA",campanhas:"Campanhas",posts:"Posts",produtos:"Produtos",publicidade:"Publicidade"};
const meta="(metadata::jsonb)";
const creativeScope=`user_id=? AND status='completed' AND asset_type IN ('image','video') AND file_url IS NOT NULL
    AND (? IN (${meta}->>'brandId',${meta}->>'brand_id',${meta}#>>'{studio,brandId}'))
    AND COALESCE(NULLIF(${meta}->>'brandId',''),?)=? AND COALESCE(NULLIF(${meta}->>'brand_id',''),?)=? AND COALESCE(NULLIF(${meta}#>>'{studio,brandId}',''),?)=?`;
const creativeArgs=(s:GalleryScope)=>[s.userId,...Array(7).fill(s.brandId)];
const sourceKeys=["media","creative","catalog","private"] as const;
const parseTags=(x:any):string[]=>Array.isArray(x)?[...new Set(x.filter((t:any)=>typeof t==="string").map(t=>label(t,40)).filter(Boolean))].slice(0,12) as string[]:[];
const folder=(x:any)=>typeof x==="string"&&/^[a-z0-9-]{1,50}$/.test(x)?x:"uploads";
const revision=(r:any)=>Number(r.revision);
const iso=(x:any)=>{const date=new Date(x);return !x||!Number.isFinite(+date)?null:date.toISOString();};
const privateCols="id,name,folder,tags,width,height,octet_length(bytes) AS size,revision,archived,created_at";
const privateView=(r:any)=>({id:"private:"+r.id,name:r.name,folder:r.folder,tags:parseTags(r.tags),kind:"image",source:"private",size:Number(r.size),created_at:iso(r.created_at),preview:true,editable:true,archived:r.archived===true,revision:revision(r),width:Number(r.width),height:Number(r.height)});
const mediaName=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(?:png|jpe?g|webp)$/i;
function legacyPreviewPath(r:any):string|null {
 if(r.category!=="image"||typeof r.stored_name!=="string"||!mediaName.test(r.stored_name))return null;
 const expected="/uploads/images/"+r.stored_name;
 if(r.file_path!==expected||(r.url&&r.url!==expected))return null;
 return expected;
}
function legacyMedia(r:any){return {id:"media:"+r.id,name:label(r.original_name)||"Arquivo",folder:folder(r.folder_slug),tags:parseTags(r.tags),kind:r.category,source:"media",size:Number.isSafeInteger(Number(r.file_size))?Number(r.file_size):null,created_at:iso(r.created_at),preview:!!legacyPreviewPath(r),editable:false,archived:false,revision:null,width:null,height:null};}
type Item=ReturnType<typeof privateView>|ReturnType<typeof legacyMedia>;
const inputLimit=5*1024*1024,storedLimit=3*1024*1024;
async function normalize(bytes:Buffer,thumbOnly=false){
 if(bytes.length<12||bytes.length>inputLimit)fail("invalid_image",413);
 try {
  const image=sharp(bytes,{limitInputPixels:16*1024*1024,failOn:"error",animated:false});
  const meta=await image.metadata();if(!["jpeg","png","webp"].includes(meta.format||"")||!meta.width||!meta.height||meta.width>4096||meta.height>4096||Number(meta.pages||1)!==1)fail("invalid_image");
  const size=thumbOnly?320:1800;
  const out=await image.rotate().resize({width:size,height:size,fit:"inside",withoutEnlargement:true}).webp({quality:thumbOnly?73:88}).toBuffer({resolveWithObject:true});
  if(out.data.length>(thumbOnly?131072:storedLimit))fail("image_too_large",413);
  return {bytes:out.data,width:out.info.width,height:out.info.height};
 }catch(e){if(e instanceof OrderOperationError)throw e;return fail("invalid_image");}
}
function metadata(raw:any){
 const name=label(raw.name);if(name!==raw.name||!name||typeof raw.folder!=="string"||folder(raw.folder)!==raw.folder||!Array.isArray(raw.tags)||raw.tags.length>12||raw.tags.some((t:any)=>typeof t!=="string"||!t||label(t,40)!==t)||new Set(raw.tags).size!==raw.tags.length)fail("invalid_metadata");
 return {name,folder:raw.folder,tags:raw.tags as string[]};
}
export class NativeGallery {
 constructor(private pool=getPool,private uploadRoot=path.join(__dirname,"../../uploads")){}
 private async tx<T>(work:(db:Db)=>Promise<T>,write=false){
  const db=await this.pool().getConnection();try{await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");const result=await work(db);await db.query("COMMIT");return result;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async context(db:Db,s:GalleryScope,write=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const [r]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(r.length!==1)fail("brand_scope_required",403);
  const [tables]=await db.query<any[]>("SELECT to_regclass('native_gallery_pilot_brands') AS p,to_regclass('native_gallery_private_assets') AS a,to_regclass('native_gallery_receipts') AS r");
  const available=!!(tables[0].p&&tables[0].a&&tables[0].r);
  let enabled=false;if(available&&process.env.NATIVE_GALLERY_ENABLED==="true"){const [p]=await db.query<any[]>("SELECT enabled FROM native_gallery_pilot_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),scoped(s));enabled=p[0]?.enabled===true;}
  return {available,enabled};
 }
 private async optional(db:Db,sql:string,args:any[]){
  await db.query("SAVEPOINT source");
  try{const [rows]=await db.query<any[]>(sql,args);await db.query("RELEASE SAVEPOINT source");return {rows,available:true};}
  catch{await db.query("ROLLBACK TO SAVEPOINT source");await db.query("RELEASE SAVEPOINT source");return {rows:[] as any[],available:false};}
 }
 private async folders(db:Db,s:GalleryScope){
  const legacy=await this.optional(db,"SELECT slug,label FROM gallery_folders WHERE brand_id=? ORDER BY sort_order,label LIMIT 101",[s.brandId]);
  const result=[...Object.entries(folderNames).map(([slug,name])=>({slug,name,private_destination:true})),...legacy.rows.filter(r=>typeof r.slug==="string"&&folder(r.slug)===r.slug&&!Object.prototype.hasOwnProperty.call(folderNames,r.slug)&&r.slug!=="all"&&label(r.label)).slice(0,100).map(r=>({slug:r.slug,name:label(r.label,100),private_destination:true}))];
  return {items:result,available:legacy.available,limited:legacy.rows.length>100};
 }
 async listing(s:GalleryScope,raw:any){
  fields(raw,["search","folder","kind","source","tag","archived","offset"]);
  const search=raw.search??"",f=raw.folder??"all",kind=raw.kind??"all",source=raw.source??"all",tag=raw.tag??"",archived=raw.archived??false,offset=raw.offset??0;
  if(typeof search!=="string"||search.length>120||typeof tag!=="string"||tag.length>40||typeof f!=="string"||f!=="all"&&folder(f)!==f||!["all","image","video"].includes(kind)||!["all",...sourceKeys].includes(source)||typeof archived!=="boolean"||!Number.isInteger(offset)||offset<0||offset>800)fail("invalid_filter");
  return this.tx(async db=>{
   const ctx=await this.context(db,s),folders=await this.folders(db,s);
   const sourceState:Record<string,string>={},limited:Record<string,boolean>={},items:Item[]=[];
   const add=(key:string,result:{rows:any[];available:boolean},map:(r:any)=>any)=>{sourceState[key]=result.available?"available":"unavailable";limited[key]=result.rows.length>200;items.push(...result.rows.slice(0,200).filter(r=>id(r.id)).map(map));};
   const selectMedia="SELECT id,original_name,stored_name,category,file_path,url,file_size,folder_slug,tags,created_at FROM media_files WHERE user_id=? AND brand_id=? AND is_active=TRUE AND category IN ('image','video') ORDER BY created_at DESC,id LIMIT 201";
   const media=await this.optional(db,selectMedia,scoped(s));add("media",media,legacyMedia);
   const canLink=(value:any)=>typeof value==="string"&&media.rows.slice(0,200).filter(r=>legacyPreviewPath(r)===value).length===1;
   // Exact explicit metadata brand only. Conflicting declarations and unassigned
   // assets never inherit the active brand. No prompt, file URL, or metadata exposed.
   const ca=await this.optional(db,`SELECT id,asset_type,created_at,file_url,${meta}->>'name' AS name,${meta}->>'folder' AS folder,${meta}->'tags' AS tags
    FROM creative_assets WHERE ${creativeScope} ORDER BY created_at DESC,id LIMIT 201`,creativeArgs(s));
   add("creative",ca,r=>({id:"creative:"+r.id,name:label(r.name)||"Criativo IA",folder:r.folder?folder(r.folder):"ia",tags:parseTags(r.tags),kind:r.asset_type,source:"creative",size:null,created_at:iso(r.created_at),preview:r.asset_type==="image"&&canLink(r.file_url),editable:false,archived:false,revision:null,width:null,height:null}));
   const products=await this.optional(db,"SELECT id,name,created_at,image_url FROM products WHERE user_id=? AND brand_id=? AND image_url IS NOT NULL AND image_url<>'' ORDER BY created_at DESC,id LIMIT 201",scoped(s));
   add("catalog",products,r=>({id:"catalog:"+r.id,name:label(r.name)||"Produto",folder:"produtos",tags:[],kind:"image",source:"catalog",size:null,created_at:iso(r.created_at),preview:canLink(r.image_url),editable:false,archived:false,revision:null,width:null,height:null}));
   const priv=ctx.available?await this.optional(db,`SELECT ${privateCols} FROM native_gallery_private_assets WHERE user_id=? AND brand_id=? ORDER BY created_at DESC,id LIMIT 201`,scoped(s)):{rows:[],available:false};
   add("private",priv,privateView);
   // A record with an unrecognized folder still remains visible under Todos.
   const known=new Set(folders.items.map(x=>x.slug));if(items.some(i=>!known.has(i.folder))){for(const item of items){if(!known.has(item.folder))item.folder="sem-pasta";}folders.items.push({slug:"sem-pasta",name:"Pasta não reconhecida",private_destination:false});}
   const active=items.filter(i=>i.archived===archived),matches=active.filter(i=>(f==="all"||i.folder===f)&&(kind==="all"||i.kind===kind)&&(source==="all"||i.source===source)&&(!tag||i.tags.includes(tag))&&(!search||[i.name,...i.tags].some(t=>t.toLowerCase().includes(search.toLowerCase())))).sort((a,b)=>String(b.created_at).localeCompare(String(a.created_at))||a.id.localeCompare(b.id));
   return {items:matches.slice(offset,offset+24),more:matches.length>offset+24,matched:matches.length,limited:Object.values(limited).some(Boolean)||folders.limited,source_states:sourceState,mutation_enabled:ctx.enabled,private_only_upload:true,folders:[{slug:"all",name:"Todos",private_destination:false,count:active.length},...folders.items.map(x=>({...x,count:active.filter(i=>i.folder===x.slug).length}))],tags:[...new Set(active.flatMap(i=>i.tags))].sort().slice(0,80)};
  });
 }
 private async destination(db:Db,s:GalleryScope,f:string){
  if(Object.prototype.hasOwnProperty.call(folderNames,f))return;
  const [r]=await db.query<any[]>("SELECT slug FROM gallery_folders WHERE brand_id=? AND slug=?",[s.brandId,f]);if(r.length!==1)fail("folder_unavailable",409);
 }
 private async receiptRow(db:Db,s:GalleryScope,operation:string){
  const [rows]=await db.query<any[]>("SELECT operation_id,payload_hash,item_id,revision,outcome FROM native_gallery_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scoped(s),operation]);return rows[0]??null;
 }
 private receiptView(r:any,operation:string){return {operation_id:operation,outcome:r?.outcome??"unconfirmed",item_id:r?.item_id?"private:"+r.item_id:null,revision:r?.revision==null?null:Number(r.revision)};}
 async receipt(s:GalleryScope,raw:any){
  fields(raw,["operation_id","retire"]);if(!op(raw.operation_id)||typeof raw.retire!=="boolean")fail("invalid_input");
  return this.tx(async db=>{const c=await this.context(db,s,raw.retire);if(!c.available)fail("receipt_unavailable",503);const old=await this.receiptRow(db,s,raw.operation_id);if(old||!raw.retire)return this.receiptView(old,raw.operation_id);
   await db.query("INSERT INTO native_gallery_receipts(user_id,brand_id,operation_id,outcome) VALUES(?,?,?,'retired')",[...scoped(s),raw.operation_id]);return this.receiptView({outcome:"retired"},raw.operation_id);},raw.retire);
 }
 async upload(s:GalleryScope,raw:any){
  fields(raw,["operation_id","confirm","name","folder","tags","base64"]);if(!op(raw.operation_id)||raw.confirm!==true||typeof raw.base64!=="string"||raw.base64.length>Math.ceil(inputLimit/3)*4||!/^[A-Za-z0-9+/]+={0,2}$/.test(raw.base64))fail("invalid_upload");
  const m=metadata(raw),bytes=Buffer.from(raw.base64,"base64");if(bytes.toString("base64")!==raw.base64)fail("invalid_upload");
  const hash=digest(["upload",m,createHash("sha256").update(bytes).digest("hex")]),target=digest(["gallery",s.userId,s.brandId,raw.operation_id]).slice(0,40);
  // Decode only after the exact owner + active brand + pilot admission.
  return this.tx(async db=>{const ctx=await this.context(db,s,true);if(!ctx.available||!ctx.enabled)fail("pilot_disabled",403);const old=await this.receiptRow(db,s,raw.operation_id);if(old){if(old.outcome==="committed"&&old.payload_hash!==hash)fail("operation_conflict",409);return this.receiptView(old,raw.operation_id);}
   await this.destination(db,s,m.folder);const [quota]=await db.query<any[]>("SELECT count(*)::int AS n,COALESCE(SUM(octet_length(bytes)+octet_length(thumb)),0)::bigint AS bytes FROM native_gallery_private_assets WHERE user_id=? AND brand_id=?",scoped(s));
   if(Number(quota[0].n)>=100)fail("gallery_quota",409);
   const decoded=await normalize(bytes),thumb=await normalize(decoded.bytes,true);
   if(Number(quota[0].bytes)+decoded.bytes.length+thumb.bytes.length>128*1024*1024)fail("gallery_quota",409);
   await db.query("INSERT INTO native_gallery_private_assets(user_id,brand_id,id,name,folder,tags,width,height,bytes,thumb) VALUES(?,?,?,?,?,?,?,?,?,?)",[...scoped(s),target,m.name,m.folder,JSON.stringify(m.tags),decoded.width,decoded.height,decoded.bytes,thumb.bytes]);
   await db.query("INSERT INTO native_gallery_receipts(user_id,brand_id,operation_id,payload_hash,item_id,outcome,revision) VALUES(?,?,?,?,?,'committed',1)",[...scoped(s),raw.operation_id,hash,target]);return this.receiptView({outcome:"committed",item_id:target,revision:1},raw.operation_id);
  },true);
 }
 async edit(s:GalleryScope,raw:any){
  fields(raw,["operation_id","confirm","id","revision","name","folder","tags","archived"]);
  if(!op(raw.operation_id)||raw.confirm!==true||typeof raw.id!=="string"||!/^private:[a-f0-9]{40}$/.test(raw.id)||!Number.isInteger(raw.revision)||raw.revision<1||typeof raw.archived!=="boolean")fail("invalid_edit");
  const m=metadata(raw),target=raw.id.slice(8),hash=digest(["edit",target,raw.revision,m,raw.archived]);
  return this.tx(async db=>{const c=await this.context(db,s,true);if(!c.available||!c.enabled)fail("pilot_disabled",403);const old=await this.receiptRow(db,s,raw.operation_id);if(old){if(old.outcome==="committed"&&old.payload_hash!==hash)fail("operation_conflict",409);return this.receiptView(old,raw.operation_id);}
   const [r]=await db.query<any[]>("SELECT revision FROM native_gallery_private_assets WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[...scoped(s),target]);if(r.length!==1)fail("item_unavailable",404);if(Number(r[0].revision)!==raw.revision)fail("revision_conflict",409);await this.destination(db,s,m.folder);
   const next=raw.revision+1;await db.query("UPDATE native_gallery_private_assets SET name=?,folder=?,tags=?,archived=?,revision=?,updated_at=NOW() WHERE user_id=? AND brand_id=? AND id=?",[m.name,m.folder,JSON.stringify(m.tags),raw.archived,next,...scoped(s),target]);
   await db.query("INSERT INTO native_gallery_receipts(user_id,brand_id,operation_id,payload_hash,item_id,outcome,revision) VALUES(?,?,?,?,?,'committed',?)",[...scoped(s),raw.operation_id,hash,target,next]);return this.receiptView({outcome:"committed",item_id:target,revision:next},raw.operation_id);
  },true);
 }
 async preview(s:GalleryScope,encoded:string,full=false){
  if(typeof encoded!=="string"||!(/^(private|media|creative|catalog):[A-Za-z0-9_-]{1,100}$/.test(encoded)))fail("preview_unavailable",404);
  return this.tx(db=>this.readImageInTransaction(db,s,encoded,full));
 }
 // Caller must have opened a transaction; context and object ownership are rechecked here.
 async readImageInTransaction(db:Db,s:GalleryScope,encoded:string,full=false,activeOnly=false){
   if(typeof encoded!=="string"||!(/^(private|media|creative|catalog):[A-Za-z0-9_-]{1,100}$/.test(encoded)))fail("preview_unavailable",404);
   const ctx=await this.context(db,s),[kind,target]=encoded.split(":");
   if(kind==="private"){
    if(!ctx.available)fail("preview_unavailable",404);const [r]=await db.query<any[]>(`SELECT ${full?"bytes":"thumb"} AS bytes FROM native_gallery_private_assets WHERE user_id=? AND brand_id=? AND id=?${activeOnly?" AND archived=FALSE":""}`,[...scoped(s),target]);if(r.length!==1)fail("preview_unavailable",404);
    const bytes=Buffer.from(r[0].bytes);if(!bytes.length||bytes.length>(full?storedLimit:131072))fail("preview_unavailable",404);return bytes;
   }
   let r:any[];
   if(kind==="media"){[r]=await db.query<any[]>("SELECT stored_name,category,file_path,url FROM media_files WHERE user_id=? AND brand_id=? AND id=? AND is_active=TRUE",[...scoped(s),target]);}
   else{
    const [links]=kind==="creative"?await db.query<any[]>(`SELECT file_url AS link FROM creative_assets WHERE ${creativeScope} AND asset_type='image' AND id=?`,[...creativeArgs(s),target]):await db.query<any[]>("SELECT image_url AS link FROM products WHERE user_id=? AND brand_id=? AND id=?"+(activeOnly?" AND active=TRUE":""),[...scoped(s),target]);
    if(links.length!==1||typeof links[0].link!=="string"||!links[0].link.startsWith("/uploads/images/"))fail("preview_unavailable",404);
    [r]=await db.query<any[]>("SELECT stored_name,category,file_path,url FROM media_files WHERE user_id=? AND brand_id=? AND file_path=? AND is_active=TRUE", [...scoped(s),links[0].link]);
   }
   if(r.length!==1||!legacyPreviewPath(r[0]))fail("preview_unavailable",404);
   // Uniqueness across stored paths prevents an ambiguous attachment from being
   // used to retrieve another brand's known filename. Never return a local path.
   const [duplicates]=await db.query<any[]>("SELECT count(*)::int AS n FROM media_files WHERE stored_name=? OR file_path=? OR url=?",[r[0].stored_name,r[0].file_path,r[0].file_path]);if(Number(duplicates[0].n)!==1)fail("preview_unavailable",404);
   try{const root=await realpath(this.uploadRoot),dir=path.join(root,"images");if(await realpath(dir)!==dir)fail("preview_unavailable",404);
    const filename=path.join(dir,r[0].stored_name);if(await realpath(filename)!==filename)fail("preview_unavailable",404);
    const file=await open(filename,constants.O_RDONLY|constants.O_NOFOLLOW);try{const stat=await file.stat();if(!stat.isFile()||stat.size<12||stat.size>inputLimit)fail("preview_unavailable",404);const bytes=Buffer.alloc(stat.size);let position=0;while(position<bytes.length){const next=await file.read(bytes,position,bytes.length-position,position);if(next.bytesRead<=0)fail("preview_unavailable",404);position+=next.bytesRead;}if((await file.stat()).size!==stat.size)fail("preview_unavailable",404);return (await normalize(bytes,!full)).bytes;}finally{await file.close();}
   }catch{return fail("preview_unavailable",404);}
 }
}
