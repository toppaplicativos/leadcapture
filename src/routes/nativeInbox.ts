import { Router, Response } from "express";
import { BrandRequest, requireBrandContext } from "../middleware/brandContext";
import { authMiddleware } from "../middleware/auth";
import { requireModuleAndPlan } from "../middleware/planGuard";
import { getPlatformTools } from "../services/platformTools";
import { resolveInstanceAuthScope } from "../services/instanceOwnership";
import { lgpdOptoutService } from "../services/lgpdOptout";
import { runWithWaSendContext, whatsappSendEligibility } from "../services/whatsappSendEligibility";
import { NativeInboxStore, NativeInboxError, directReplyPhone, parseReply, performNativeReply, InboxScope } from "../services/nativeInbox";
import { logger } from "../utils/logger";

const router=Router(),store=new NativeInboxStore();
router.use(authMiddleware,requireBrandContext,requireModuleAndPlan("whatsapp"));
function scope(req:BrandRequest):InboxScope {
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  // Native pilot intentionally covers the organization operator only, not affiliate/legacy unassigned sessions.
  if(!actor||actor.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)throw new NativeInboxError("brand_scope_required",403);
  return {userId:actor.ownerUserId,brandId:brand};
}
function endpoint(fn:(req:BrandRequest,res:Response,s:InboxScope)=>Promise<any>){
  return async(req:BrandRequest,res:Response)=>{
    try{
      const s=scope(req),tools=await getPlatformTools();
      if(tools.maintenance_mode||tools.modules.whatsapp!==true)throw new NativeInboxError("module_unavailable",403);
      res.setHeader("Cache-Control","no-store");
      return await fn(req,res,s);
    }catch(e){
      if(e instanceof NativeInboxError)return res.status(e.status).json({error:e.code});
      logger.error(e,"Native inbox request failed");
      return res.status(500).json({error:"inbox_unavailable"});
    }
  };
}
router.get("/conversations",endpoint(async(req,res,s)=>{
  const filter=String(req.query.filter||"all");
  if(!["all","unread","open","closed"].includes(filter))throw new NativeInboxError("invalid_filter");
  const offset=Number(req.query.offset||0);
  if(!Number.isInteger(offset)||offset<0||offset>100000)throw new NativeInboxError("invalid_offset");
  res.json({success:true,brand_id:s.brandId,...await store.list(s,{search:String(req.query.search||"").slice(0,100),filter,offset,limit:40})});
}));
router.get("/conversations/:id/messages",endpoint(async(req,res,s)=>{
  const at=String(req.query.before_at||""),id=String(req.query.before_id||"");
  if((at||id)&&(!at||!id||id.length>120||!Number.isFinite(Date.parse(at))))throw new NativeInboxError("invalid_cursor");
  res.json({success:true,brand_id:s.brandId,...await store.history(s,String(req.params.id),at?{at,id}:undefined)});
}));
router.patch("/conversations/:id",endpoint(async(req,res,s)=>{
  await store.patch(s,String(req.params.id),req.body||{});
  res.json({success:true,brand_id:s.brandId});
}));
router.get("/conversations/:id/replies/:op",endpoint(async(req,res,s)=>{
  res.json({success:true,brand_id:s.brandId,receipt:await store.receipt(s,String(req.params.id),String(req.params.op))});
}));
router.post("/conversations/:id/replies/:op/close",endpoint(async(req,res,s)=>{
  if(req.body?.acknowledge!==true)throw new NativeInboxError("review_required");
  res.json({success:true,brand_id:s.brandId,receipt:await store.close(s,String(req.params.id),String(req.params.op),true)});
}));
router.post("/conversations/:id/reply",endpoint(async(req,res,s)=>{
  const id=String(req.params.id),input=parseReply(req.body);
  await store.owned(s,id);
  const receipt=await performNativeReply(s,id,input,{
    claim:store.claim.bind(store),finish:store.finish.bind(store),recordConfirmed:async(...args)=>{try{await store.recordConfirmed(...args);}catch(e){logger.error(e,"Native inbox confirmed receipt history sync failed");throw e;}},
    authorize:async()=>{
      const c=await store.owned(s,id),phone=directReplyPhone(c);
      if(!phone||c.status!=="open"||c.instance_status!=="connected"||!await store.inbound(s,id))throw new NativeInboxError("reply_not_eligible");
      if(await lgpdOptoutService.isOptedOut(phone,null,true)||(await whatsappSendEligibility.isBlocked(phone,{userId:s.userId,brandId:s.brandId})).blocked)throw new NativeInboxError("recipient_blocked");
      return {instanceId:String(c.instance_id),jid:String(c.remote_jid)};
    },
    send:async(target,text)=>{
      const manager=req.app.get("instanceManager");
      if(!manager)return null;
      return runWithWaSendContext({purpose:"human_reply",source:"inbox",userId:s.userId,brandId:s.brandId},
        ()=>manager.sendNativeInboxReply(target.instanceId,target.jid,text,s.userId,s.brandId));
    }
  });
  res.json({success:true,brand_id:s.brandId,receipt});
}));
export default router;
