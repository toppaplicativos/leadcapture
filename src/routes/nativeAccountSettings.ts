import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeAccountSettings,AccountSettingsScope} from "../services/nativeAccountSettings";
import {OrderOperationError} from "../services/nativeOrderOperations";
const router=Router(),store=new NativeAccountSettings();
router.use(authMiddleware,requireBrandContext);
function endpoint(fn:(req:BrandRequest,s:AccountSettingsScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{
   const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
   const access=await getEntitlements(actor.ownerUserId,brand);
   if(!access.brand.active||access.maintenance_mode)return res.status(403).json({error:"module_unavailable"});
   const result=await fn(req,{userId:actor.actorUserId,brandId:brand});
   if(result.outcome==="rate_limited")return res.status(429).json({error:"password_rate"});
   if(result.outcome==="current_password_invalid")return res.status(409).json({error:"current_password_invalid"});
   return res.json({success:true,brand_id:brand,...result});
  }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"account_settings_unavailable"});}
 };
}
router.post("/read",endpoint((req,s)=>store.read(s,req.body)));
router.post("/save",endpoint((req,s)=>store.save(s,req.body)));
router.post("/password",endpoint((req,s)=>store.password(s,req.body)));
router.post("/receipt",endpoint((req,s)=>store.receipt(s,req.body)));
export default router;
