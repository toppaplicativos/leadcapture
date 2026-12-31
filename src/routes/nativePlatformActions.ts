import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativePlatformActions,TaskScope} from "../services/nativePlatformActions";
import {OrderOperationError} from "../services/nativeOrderOperations";
const router=Router(),store=new NativePlatformActions();
router.use(authMiddleware,requireBrandContext);
function endpoint(fn:(req:BrandRequest,s:TaskScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{
   const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
   const access=await getEntitlements(actor.ownerUserId,brand);
   if(!access.brand.active||access.maintenance_mode)return res.status(403).json({error:"module_unavailable"});
   return res.json({success:true,brand_id:brand,...await fn(req,{userId:actor.actorUserId,brandId:brand})});
  }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"actions_unavailable"});}
 };
}
router.post("/list",endpoint((req,s)=>store.list(s,req.body)));
router.post("/recover",endpoint((req,s)=>store.recover(s,req.body)));
router.post("/:id/transition",endpoint((req,s)=>store.transition(s,String(req.params.id),req.body)));
export default router;
