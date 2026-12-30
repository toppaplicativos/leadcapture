import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeInstagramStudio} from "../services/nativeInstagramStudio";
const router=Router(),store=new NativeInstagramStudio();
router.use(authMiddleware,requireBrandContext);
router.get("/summary",async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.instagram!==true)return res.status(403).json({error:"module_unavailable"});
  return res.json({success:true,brand_id:brand,...await store.summary({userId:actor.ownerUserId,brandId:brand})});
 }catch{return res.status(503).json({error:"instagram_studio_unavailable"});}
});
export default router;
