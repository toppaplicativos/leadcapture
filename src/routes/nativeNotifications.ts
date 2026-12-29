import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeNotifications,NoticeScope} from "../services/nativeNotifications";
import {OrderOperationError} from "../services/nativeOrderOperations";
const router=Router(),store=new NativeNotifications();
router.use(authMiddleware,requireBrandContext);
function endpoint(fn:(req:BrandRequest,s:NoticeScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{
   const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   // Preview is restricted to the verified brand owner. No global/unscoped
   // notifications, affiliates, platform impersonation, or staff inference.
   if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||
    isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
   const access=await getEntitlements(actor.ownerUserId,brand);
   if(!access.brand.active||access.maintenance_mode)return res.status(403).json({error:"module_unavailable"});
   const result=await fn(req,{userId:actor.actorUserId,brandId:brand,includeOrders:access.modules.catalog===true});
   return res.json({success:true,brand_id:brand,...result});
  }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"notifications_unavailable"});}
 };
}
router.post("/list",endpoint((req,s)=>store.list(s,req.body)));
router.post("/summary",endpoint((req,s)=>store.summary(s,req.body)));
router.post("/read-all",endpoint((req,s)=>store.readAll(s,req.body)));
router.post("/:source/:id/state",endpoint((req,s)=>store.change(s,String(req.params.source) as any,String(req.params.id),req.body)));
export default router;
