import { Router, Response } from "express";
import multer from "multer";
import { BrandRequest, requireBrandContext } from "../middleware/brandContext";
import { authMiddleware } from "../middleware/auth";
import { requireModuleAndPlan } from "../middleware/planGuard";
import { getPlatformTools } from "../services/platformTools";
import { resolveInstanceAuthScope } from "../services/instanceOwnership";
import { lgpdOptoutService } from "../services/lgpdOptout";
import { runWithWaSendContext, whatsappSendEligibility } from "../services/whatsappSendEligibility";
import { NativeInboxStore, NativeInboxError, InboxScope } from "../services/nativeInbox";
import { NativeInboxMediaStore, parseNativeAttachment, mediaTarget, NATIVE_MEDIA_MAX_BYTES } from "../services/nativeInboxMedia";
import { logger } from "../utils/logger";

const router=Router(), inbox=new NativeInboxStore(), media=new NativeInboxMediaStore(inbox);
const upload=multer({storage:multer.memoryStorage(),limits:{fileSize:NATIVE_MEDIA_MAX_BYTES,files:1,fields:4,fieldSize:8192,parts:6}}).single("file");
router.use(authMiddleware,requireBrandContext,requireModuleAndPlan("whatsapp"));
function scope(req:BrandRequest):InboxScope {
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)throw new NativeInboxError("brand_scope_required",403);
  return {userId:actor.ownerUserId,brandId:brand};
}
function endpoint(fn:(req:BrandRequest,res:Response,s:InboxScope)=>Promise<any>){
  return async(req:BrandRequest,res:Response)=>{
    res.setHeader("Cache-Control","private, no-store, max-age=0");
    res.setHeader("Pragma","no-cache");
    try{
      const s=scope(req),tools=await getPlatformTools();
      if(tools.maintenance_mode||tools.modules.whatsapp!==true)throw new NativeInboxError("module_unavailable",403);
      return await fn(req,res,s);
    }catch(e){
      if(e instanceof NativeInboxError)return res.status(e.status).json({error:e.code});
      // Do not log uploaded bytes, names, recipient text or raw media errors.
      logger.warn("Native inbox media request failed");
      return res.status(500).json({error:"media_unavailable"});
    }
  };
}
router.post("/conversations/:id/send",endpoint(async(req,res,s)=>{
  const id=String(req.params.id);
  // Reject unauthorized thread and module before buffering upload in memory.
  await inbox.owned(s,id);
  await new Promise<void>((resolve,reject)=>upload(req,res,(err:any)=>{
    if(err)reject(new NativeInboxError(err.code==="LIMIT_FILE_SIZE"?"media_too_large":"invalid_media",err.code==="LIMIT_FILE_SIZE"?413:400));
    else resolve();
  }));
  const input=parseNativeAttachment(req.body,req.file);
  const claimed=await inbox.claim(s,id,{operationId:input.operationId,text:input.caption,hash:input.hash});
  if(!claimed.owned)return res.json({success:true,brand_id:s.brandId,receipt:claimed.receipt});
  // Same ledger and lock as text. No second send (including late HTTP replay)
  // while pending/uncertain; no fallback, rotation, LID translation or first outreach.
  let target:Awaited<ReturnType<typeof mediaTarget>>;
  try{
    await media.prepareSend();
    target=await mediaTarget(inbox,s,id);
    if(await lgpdOptoutService.isOptedOut(target.phone,null,true)||(await whatsappSendEligibility.isBlocked(target.phone,{userId:s.userId,brandId:s.brandId})).blocked)
      throw new NativeInboxError("recipient_blocked");
  }catch(e){
    const receipt=await inbox.finish(s,id,input.operationId,"blocked",null,e instanceof NativeInboxError?e.code:"eligibility_unavailable");
    return res.json({success:true,brand_id:s.brandId,receipt});
  }
  const dispatchAt=new Date();
  let remoteId:string|null=null;
  try{
    const manager=req.app.get("instanceManager");
    if(manager)remoteId=await runWithWaSendContext({purpose:"human_reply",source:"inbox",userId:s.userId,brandId:s.brandId},
      ()=>manager.sendNativeInboxMedia(target.instanceId,target.jid,input,s.userId,s.brandId));
  }catch{/* A dispatch error does not prove non-delivery. */}
  let receipt;
  if(remoteId){
    try{receipt=await media.confirm(s,id,input,remoteId,dispatchAt,target);}
    catch{
      // The ACK may have been committed by WhatsApp even when DB response
      // vanished. Never retry. If transaction committed, finish preserves it.
      receipt=await inbox.finish(s,id,input.operationId,"uncertain",null,"history_sync_unconfirmed");
    }
  }else receipt=await inbox.finish(s,id,input.operationId,"uncertain",null,"ack_unconfirmed");
  return res.json({success:true,brand_id:s.brandId,receipt});
}));
router.get("/conversations/:id/messages/:mid/file",endpoint(async(req,res,s)=>{
  const id=String(req.params.id),mid=String(req.params.mid);
  const attachment=await media.file(s,id,mid);
  res.setHeader("Content-Type",attachment.mime);
  res.setHeader("X-Content-Type-Options","nosniff");
  res.setHeader("Content-Security-Policy","default-src 'none'; sandbox");
  res.setHeader("Content-Disposition",`attachment; filename="${attachment.filename}"`);
  res.setHeader("X-Media-Name",attachment.filename);
  res.setHeader("X-Media-Id",mid);
  res.setHeader("X-Brand-Id",s.brandId);
  res.setHeader("X-Media-Legacy",attachment.legacy?"1":"0");
  res.setHeader("Access-Control-Expose-Headers","X-Media-Name, X-Media-Id, X-Brand-Id, X-Media-Legacy, Content-Disposition, Content-Length");
  res.setHeader("Content-Length",String(attachment.bytes.length));
  // Do not use sendFile, redirects, or public static upload handlers.
  res.status(200).end(attachment.bytes);
}));
export default router;
