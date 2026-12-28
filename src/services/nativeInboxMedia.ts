import { createHash } from "crypto";
import { constants } from "fs";
import { open, realpath } from "fs/promises";
import path from "path";
import { getPool, query, queryOne } from "../config/database";
import { InboxScope, NativeInboxError, NativeInboxStore, SendReceipt, directReplyPhone } from "./nativeInbox";

/** Per-file limit is deliberately below the general legacy upload limit. */
export const NATIVE_MEDIA_MAX_BYTES = 8 * 1024 * 1024;
export const NATIVE_MEDIA_MAX_CAPTION = 1024;
type MediaKind = "image" | "video" | "audio" | "document";
type MediaFormat = { kind: MediaKind; mime: string };
const formats: Record<string,MediaFormat> = {
  png:{kind:"image",mime:"image/png"}, jpg:{kind:"image",mime:"image/jpeg"},
  jpeg:{kind:"image",mime:"image/jpeg"}, webp:{kind:"image",mime:"image/webp"},
  pdf:{kind:"document",mime:"application/pdf"}, mp4:{kind:"video",mime:"video/mp4"},
  webm:{kind:"video",mime:"video/webm"}, mp3:{kind:"audio",mime:"audio/mpeg"},
  wav:{kind:"audio",mime:"audio/wav"}, ogg:{kind:"audio",mime:"audio/ogg"},
  opus:{kind:"audio",mime:"audio/ogg"}, m4a:{kind:"audio",mime:"audio/mp4"},
};
export type NativeAttachment = MediaFormat & {filename:string; bytes:Buffer; caption:string; operationId:string; hash:string};
export type ScopedMediaFile = MediaFormat & {filename:string; bytes:Buffer; legacy:boolean;};
export const safeMediaFilename = (value: string) => {
  const name = value.normalize("NFKD").replace(/[\u0300-\u036f]/g,"").replace(/[^a-zA-Z0-9_. -]/g,"_").replace(/^[. ]+/,"").trim();
  return name.length && name.length<=120 ? name : "";
};
function isId(value:unknown) { return typeof value==="string" && /^[a-zA-Z0-9_:-]{1,120}$/.test(value); }
function mediaFormat(name:string) { return formats[name.split(".").pop()?.toLowerCase()||""]; }
function dimensionsSafe(ext:string,b:Buffer):boolean {
  const safe=(w:number,h:number)=>Number.isInteger(w)&&Number.isInteger(h)&&w>0&&h>0&&w<=4096&&h<=4096&&w*h<=16*1024*1024;
  if(ext==="png")return b.length>=24&&safe(b.readUInt32BE(16),b.readUInt32BE(20));
  if(ext==="webp"){
    if(b.length<30)return false;
    const chunk=b.subarray(12,16).toString("ascii");
    if(chunk==="VP8X")return (b[20]&2)===0&&safe(b.readUIntLE(24,3)+1,b.readUIntLE(27,3)+1);
    if(chunk==="VP8L"&&b[20]===0x2f)return safe((b.readUInt32LE(21)&0x3fff)+1,((b.readUInt32LE(21)>>>14)&0x3fff)+1);
    if(chunk==="VP8 "&&b[23]===0x9d&&b[24]===1&&b[25]===0x2a)return safe(b.readUInt16LE(26)&0x3fff,b.readUInt16LE(28)&0x3fff);
    return false;
  }
  if(ext==="jpg"||ext==="jpeg"){
    let pos=2;
    const sof=new Set([0xc0,0xc1,0xc2,0xc3,0xc5,0xc6,0xc7,0xc9,0xca,0xcb,0xcd,0xce,0xcf]);
    while(pos+4<b.length){
      if(b[pos]!==0xff)return false;
      while(pos<b.length&&b[pos]===0xff)pos++;
      if(pos>=b.length)return false;
      const marker=b[pos++];
      if(marker===0xda||marker===0xd9||pos+2>b.length)return false;
      const size=b.readUInt16BE(pos);
      if(size<2||pos+size>b.length)return false;
      if(sof.has(marker))return size>=8&&safe(b.readUInt16BE(pos+5),b.readUInt16BE(pos+3));
      pos+=size;
    }
    return false;
  }
  return true;
}
function magicMatches(ext:string, b:Buffer):boolean {
  const ascii=(start:number,end:number)=>b.subarray(start,end).toString("ascii");
  if(b.length < 12)return false;
  switch(ext) {
    case "png":return b.subarray(0,8).equals(Buffer.from([137,80,78,71,13,10,26,10]))&&ascii(12,16)==="IHDR";
    case "jpg":case "jpeg":return b[0]===0xff&&b[1]===0xd8&&b[2]===0xff;
    case "webp":return ascii(0,4)==="RIFF"&&ascii(8,12)==="WEBP";
    case "pdf":return ascii(0,5)==="%PDF-";
    case "mp3":return ascii(0,3)==="ID3"||(b[0]===0xff&&(b[1]&0xe0)===0xe0&&(b[1]&0x06)!==0);
    case "wav":return ascii(0,4)==="RIFF"&&ascii(8,12)==="WAVE";
    case "ogg":case "opus":return ascii(0,4)==="OggS"&&(b.subarray(0,256).includes(Buffer.from("OpusHead"))||b.subarray(0,256).includes(Buffer.from("vorbis")));
    case "webm":return b.subarray(0,4).equals(Buffer.from([0x1a,0x45,0xdf,0xa3]))&&b.subarray(0,128).includes(Buffer.from("webm"));
    case "mp4":case "m4a": {
      if(ascii(4,8)!=="ftyp"||b.readUInt32BE(0)>b.length||b.readUInt32BE(0)<16)return false;
      const brand=ascii(8,12);
      return ext==="m4a"?["M4A ","M4B ","mp42","isom"].includes(brand):["isom","iso2","mp41","mp42","avc1","M4V ","dash"].includes(brand);
    }
    default:return false;
  }
}
/** Allowlist + observed signature, not a promise of malware scanning. Reject
 * executable/HTML/SVG/archives and MIME disagreements. Never sniff URLs. */
export function validateMedia(name:string,declared:string,b:Buffer):MediaFormat {
  const format=mediaFormat(name), ext=name.split(".").pop()!.toLowerCase();
  if(!name||safeMediaFilename(name)!==name||!format||!Buffer.isBuffer(b)||b.length>NATIVE_MEDIA_MAX_BYTES||
    declared!==format.mime||!magicMatches(ext,b)||!dimensionsSafe(ext,b))throw new NativeInboxError("invalid_media",400);
  // The application only previews raster images, with size bounds on decode.
  return format;
}
export function parseNativeAttachment(fields:any,file?:{buffer:Buffer;originalname:string;mimetype:string;size:number}):NativeAttachment {
  const operationId=fields?.operationId, caption=fields?.caption==null?"":fields.caption;
  if(typeof operationId!=="string"||!/^[0-9a-f]{32}$/.test(operationId)||typeof caption!=="string"||
     caption.length>NATIVE_MEDIA_MAX_CAPTION||typeof fields?.filename!=="string"||typeof fields?.mime!=="string"||
     !file||file.originalname!==fields.filename||file.size!==file.buffer.length||
     (file.mimetype!=="application/octet-stream"&&file.mimetype!==fields.mime))throw new NativeInboxError("invalid_media",400);
  const filename=fields.filename, bytes=file.buffer;
  if(bytes.length>NATIVE_MEDIA_MAX_BYTES)throw new NativeInboxError("media_too_large",413);
  const selected=validateMedia(filename,fields.mime,bytes);
  const trimmed=caption.trim();
  if(selected.kind==="audio"&&trimmed)throw new NativeInboxError("audio_caption_unavailable",400);
  const hash=createHash("sha256").update(JSON.stringify(["native-attachment-v1",filename,selected.mime,trimmed]))
    .update(Buffer.from([0])).update(bytes).digest("hex");
  return {...selected,filename,bytes,caption:trimmed,operationId,hash};
}
const scopeSql="i.created_by=? AND i.brand_id=? AND i.owner_type='admin'";
const args=(s:InboxScope)=>[s.userId,s.brandId];
const scopeJoin=" JOIN whatsapp_instances i ON i.id=c.instance_id";
const projection="operation_id, conversation_id, state, remote_id, reason, updated_at";
let schemaReady:Promise<void>|undefined;
async function schema(){
  if(!schemaReady)schemaReady=(async()=>{
    await query(`CREATE TABLE IF NOT EXISTS native_inbox_media (
      user_id TEXT NOT NULL,brand_id TEXT NOT NULL,conversation_id TEXT NOT NULL,message_id TEXT NOT NULL,
      instance_id TEXT NOT NULL,remote_jid TEXT NOT NULL,filename TEXT NOT NULL,mime TEXT NOT NULL,kind TEXT NOT NULL,
      bytes BYTEA NOT NULL CHECK(octet_length(bytes) BETWEEN 1 AND ${NATIVE_MEDIA_MAX_BYTES}),
      created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
      PRIMARY KEY(user_id,brand_id,conversation_id,message_id),
      FOREIGN KEY(message_id) REFERENCES whatsapp_messages(id) ON DELETE CASCADE,
      FOREIGN KEY(conversation_id) REFERENCES whatsapp_conversations(id) ON DELETE CASCADE
    )`);
    await query("ALTER TABLE native_inbox_media ENABLE ROW LEVEL SECURITY");
  })().catch(e=>{schemaReady=undefined;throw e;});
  await schemaReady;
}
let metadataReady:Promise<void>|undefined;
/** The existing legacy schema has versions missing these fields. Prepare only
 * after a scoped request and before any provider send, not in read paths. */
async function ensureMetadataSchema(){
  if(!metadataReady)metadataReady=(async()=>{
    await schema();
    for(const column of ["body TEXT","caption TEXT","media_filename TEXT","media_mimetype TEXT","media_size BIGINT","media_url TEXT"])
      await query("ALTER TABLE whatsapp_messages ADD COLUMN IF NOT EXISTS "+column);
  })().catch(e=>{metadataReady=undefined;throw e;});
  await metadataReady;
}
export class NativeInboxMediaStore {
  constructor(private inbox=new NativeInboxStore()){}
  async prepareSend(){
    await ensureMetadataSchema();
  }
  // After exact provider ACK: store bytes, metadata and confirm the common
  // receipt in ONE database transaction. No public URL or upload directory.
  // A lost DB response is ambiguous and the caller may only read the ledger.
  async confirm(s:InboxScope,id:string,input:NativeAttachment,remoteId:string,dispatchAt:Date,target:{instanceId:string;jid:string}){
    if(!isId(remoteId))throw new NativeInboxError("ack_unconfirmed",409);
    await ensureMetadataSchema();
    const col=await queryOne<any>(`SELECT data_type FROM information_schema.columns WHERE table_schema=ANY(current_schemas(false))
      AND table_name='whatsapp_messages' AND column_name='message_timestamp' LIMIT 1`);
    const ts=col&&String(col.data_type).includes("timestamp")?dispatchAt:Math.floor(dispatchAt.getTime()/1000);
    const db=await getPool().getConnection();
    try {
      await db.query("BEGIN");
      await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId+":"+s.brandId,id]);
      const [owned]=await db.query<any[]>(`SELECT c.id FROM whatsapp_conversations c${scopeJoin} WHERE ${scopeSql} AND c.id=? AND c.instance_id=? AND c.remote_jid=? LIMIT 1 FOR SHARE OF c,i`,[...args(s),id,target.instanceId,target.jid]);
      if(!owned[0])throw new NativeInboxError("conversation_not_found",404);
      const [receiptRows]=await db.query<any[]>(`SELECT state,fingerprint FROM native_inbox_replies WHERE user_id=? AND brand_id=? AND conversation_id=? AND operation_id=? FOR UPDATE`,[...args(s),id,input.operationId]);
      if(!receiptRows[0]||receiptRows[0].state!=="pending"||receiptRows[0].fingerprint!==input.hash)throw new NativeInboxError("reply_unresolved",409);
      await db.query(`INSERT INTO whatsapp_messages(id,conversation_id,instance_id,remote_jid,from_me,message_type,body,caption,media_filename,media_mimetype,media_size,media_url,status,message_timestamp,created_at)
        SELECT ?,c.id,c.instance_id,c.remote_jid,TRUE,?,?,?,?,?,?,NULL,'sent',?,? FROM whatsapp_conversations c${scopeJoin}
        WHERE ${scopeSql} AND c.id=? AND c.instance_id=? AND c.remote_jid=? ON CONFLICT(id) DO NOTHING`,
        [remoteId,input.kind,input.caption,input.caption,input.filename,input.mime,input.bytes.length,ts,dispatchAt,...args(s),id,target.instanceId,target.jid]);
      // Provider upsert may have won the race. Update metadata only if that
      // exact event is from our scoped conversation; never downgrade read status.
      const [matching]=await db.query<any[]>(`SELECT m.id FROM whatsapp_messages m JOIN whatsapp_conversations c ON c.id=m.conversation_id${scopeJoin}
        WHERE ${scopeSql} AND c.id=? AND m.id=? AND m.instance_id=c.instance_id AND m.remote_jid=c.remote_jid AND m.from_me=TRUE LIMIT 1`,[...args(s),id,remoteId]);
      if(!matching[0])throw new NativeInboxError("ack_unconfirmed",409);
      await db.query(`UPDATE whatsapp_messages m SET message_type=?,body=?,caption=?,media_filename=?,media_mimetype=?,media_size=?,media_url=NULL
        WHERE m.id=? AND m.conversation_id=? AND m.instance_id=? AND m.remote_jid=? AND m.from_me=TRUE`,
        [input.kind,input.caption,input.caption,input.filename,input.mime,input.bytes.length,remoteId,id,target.instanceId,target.jid]);
      await db.query(`INSERT INTO native_inbox_media(user_id,brand_id,conversation_id,message_id,instance_id,remote_jid,filename,mime,kind,bytes)
        VALUES(?,?,?,?,?,?,?,?,?,?)`,
        [...args(s),id,remoteId,target.instanceId,target.jid,input.filename,input.mime,input.kind,input.bytes]);
      await db.query(`UPDATE whatsapp_conversations c SET last_message_text=?,last_message_at=?,last_message_from_me=TRUE,updated_at=NOW()
        WHERE c.id=? AND c.instance_id=? AND c.remote_jid=? AND (c.last_message_at IS NULL OR c.last_message_at<=?)
        AND EXISTS(SELECT 1 FROM whatsapp_instances i WHERE i.id=c.instance_id AND ${scopeSql})`,
        [input.caption||`[Anexo] ${input.filename}`,dispatchAt,id,target.instanceId,target.jid,dispatchAt,...args(s)]);
      await db.query(`UPDATE native_inbox_replies SET state='confirmed',remote_id=?,reason=NULL,updated_at=NOW()
        WHERE user_id=? AND brand_id=? AND conversation_id=? AND operation_id=? AND state='pending'`,
        [remoteId,...args(s),id,input.operationId]);
      const [rows]=await db.query<SendReceipt[]>(`SELECT ${projection} FROM native_inbox_replies WHERE user_id=? AND brand_id=? AND conversation_id=? AND operation_id=?`,[...args(s),id,input.operationId]);
      await db.query("COMMIT");
      return rows[0];
    }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
  }
  async file(s:InboxScope,id:string,mid:string,legacyRoot=path.join(__dirname,"../../uploads/inbox-media/incoming")):Promise<ScopedMediaFile>{
    await this.inbox.owned(s,id);
    if(!isId(mid))throw new NativeInboxError("media_unavailable",404);
    // First resolve the exact scoped message; never accept a file URL or path
    // from the client and never treat arbitrary metadata as a URL to fetch.
    const row=await queryOne<any>(`SELECT m.message_type,m.from_me,to_jsonb(m)->>'media_url' AS media_url,
      to_jsonb(m)->>'media_filename' AS filename,to_jsonb(m)->>'media_mimetype' AS mime FROM whatsapp_messages m
      JOIN whatsapp_conversations c ON c.id=m.conversation_id${scopeJoin}
      WHERE ${scopeSql} AND c.id=? AND m.id=? AND m.instance_id=c.instance_id AND m.remote_jid=c.remote_jid
      AND m.message_type IN ('image','video','audio','document') LIMIT 1`,[...args(s),id,mid]);
    if(!row)throw new NativeInboxError("media_unavailable",404);
    await schema();
    const scoped=await queryOne<any>(`SELECT p.filename,p.mime,p.kind,p.bytes FROM native_inbox_media p
      JOIN whatsapp_messages m ON m.id=p.message_id AND m.conversation_id=p.conversation_id AND m.instance_id=p.instance_id AND m.remote_jid=p.remote_jid
      JOIN whatsapp_conversations c ON c.id=m.conversation_id AND c.instance_id=m.instance_id AND c.remote_jid=m.remote_jid
      ${scopeJoin} WHERE ${scopeSql} AND p.user_id=? AND p.brand_id=? AND p.conversation_id=? AND p.message_id=? LIMIT 1`,
      [...args(s),...args(s),id,mid]);
    if(scoped){
      const bytes=Buffer.from(scoped.bytes),format=validateMedia(scoped.filename,scoped.mime,bytes);
      if(format.kind!==row.message_type||scoped.kind!==format.kind)throw new NativeInboxError("media_unavailable",404);
      return {...format,filename:scoped.filename,bytes,legacy:false};
    }
    // Only pre-existing inbound path produced by legacy persistIncomingMedia.
    // Public old storage remains legacy; this API itself is authenticated.
    // Absolute URLs, traversal/encoded paths, product/catalog refs and legacy
    // outbound paths are intentionally unavailable here.
    if(row.from_me)throw new NativeInboxError("media_unavailable",404);
    return readLegacyInbound(row,mid,legacyRoot);
  }
}
export async function readLegacyInbound(row:{media_url?:string;filename?:string;mime?:string;message_type:string},mid:string,root:string):Promise<ScopedMediaFile>{
  if(!isId(mid))throw new NativeInboxError("media_unavailable",404);
  const match=String(row.media_url||"").match(/^\/uploads\/inbox-media\/incoming\/([0-9]{1,20})_([a-zA-Z0-9_:-]{1,120})\.([a-zA-Z0-9]{2,5})$/);
  if(!match||match[2]!==mid)throw new NativeInboxError("media_unavailable",404);
  const basename=match[1]+"_"+match[2]+"."+match[3], extension=match[3].toLowerCase();
  const inferred=formats[extension];
  if(!inferred||inferred.kind!==row.message_type)throw new NativeInboxError("media_unavailable",404);
  const mime=(row.mime||"").split(";")[0].trim().toLowerCase();
  if(mime&&mime!=="application/octet-stream"&&mime!==inferred.mime)throw new NativeInboxError("media_unavailable",404);
  let handle:Awaited<ReturnType<typeof open>>|undefined;
  try{
    // Never follow a symlink final component and never read a file outside
    // the fixed incoming root, including races after path validation.
    const realRoot=await realpath(root);
    const candidate=path.join(realRoot,basename);
    const resolved=await realpath(candidate);
    if(resolved!==candidate||path.dirname(resolved)!==realRoot)throw new NativeInboxError("media_unavailable",404);
    handle=await open(candidate,constants.O_RDONLY|constants.O_NOFOLLOW);
    const stat=await handle.stat();
    if(!stat.isFile()||stat.size<12||stat.size>NATIVE_MEDIA_MAX_BYTES)throw new NativeInboxError("media_unavailable",404);
    const bytes=Buffer.alloc(stat.size+1);
    let offset=0;
    while(offset<bytes.length){
      const {bytesRead}=await handle.read(bytes,offset,bytes.length-offset,offset);
      if(!bytesRead)break;offset+=bytesRead;
    }
    if(offset!==stat.size)throw new NativeInboxError("media_unavailable",404);
    const safeName=safeMediaFilename(row.filename||"");
    const filename=safeName&&mediaFormat(safeName)?.mime===inferred.mime?safeName:`anexo.${extension}`;
    const body=bytes.subarray(0,offset);
    validateMedia(filename,inferred.mime,body);
    return {...inferred,filename,bytes:body,legacy:true};
  }catch(e){throw new NativeInboxError("media_unavailable",404);}finally{await handle?.close().catch(()=>{});}
}
/** Do not dispatch for an unverified recipient, even if media payload itself is valid. */
export async function mediaTarget(inbox:NativeInboxStore,s:InboxScope,id:string){
  const c=await inbox.owned(s,id),phone=directReplyPhone(c);
  if(!phone||c.status!=="open"||c.instance_status!=="connected"||!await inbox.inbound(s,id))throw new NativeInboxError("reply_not_eligible");
  return {instanceId:String(c.instance_id),jid:String(c.remote_jid),phone};
}
