import { Router, Response } from "express";
import { BrandRequest, requireBrandContext } from "../middleware/brandContext";
import { authMiddleware } from "../middleware/auth";
import { requireModuleAndPlan } from "../middleware/planGuard";
import { getPlatformTools } from "../services/platformTools";
import { resolveInstanceAuthScope } from "../services/instanceOwnership";
import { InboxScope, NativeInboxError } from "../services/nativeInbox";
import { NativeInboxAiStore, parseNativeAiChange } from "../services/nativeInboxAi";
import { logger } from "../utils/logger";

const router=Router(),store=new NativeInboxAiStore();
router.use(authMiddleware,requireBrandContext,requireModuleAndPlan("whatsapp"));

function endpoint(fn:(req:BrandRequest,res:Response,s:InboxScope)=>Promise<void>) {
  return async(req:BrandRequest,res:Response)=>{
    res.setHeader("Cache-Control","no-store");
    try {
      const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
      if(!actor||actor.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)throw new NativeInboxError("brand_scope_required",403);
      const tools=await getPlatformTools();
      if(tools.maintenance_mode||tools.modules.whatsapp!==true)throw new NativeInboxError("module_unavailable",403);
      await fn(req,res,{userId:actor.ownerUserId,brandId:brand});
    } catch(e) {
      if(e instanceof NativeInboxError) {res.status(e.status).json({success:false,error:e.code});return;}
      logger.error("Native inbox AI control unavailable");
      res.status(500).json({success:false,error:"ai_control_unavailable"});
    }
  };
}
router.get("/conversations/:id",endpoint(async(req,res,s)=>{
  const ai=await store.read(s,String(req.params.id));
  res.json({success:true,brand_id:s.brandId,ai});
}));
router.patch("/conversations/:id",endpoint(async(req,res,s)=>{
  const input=parseNativeAiChange(req.body);
  const ai=await store.change(s,String(req.params.id),input);
  res.json({success:true,brand_id:s.brandId,ai});
}));
export default router;
