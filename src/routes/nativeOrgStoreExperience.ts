import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeOrgStoreExperience,OrgStoreExperienceError} from "../services/nativeOrgStoreExperience";
const router=Router(),service=new NativeOrgStoreExperience();
router.use((_req,res,next)=>{res.setHeader("Cache-Control","no-store");next();},authMiddleware,requireBrandContext);
function endpoint(action:"list"|"detail"|"save"|"apply"){return async(req:BrandRequest,res:Response)=>{
 try{
  const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(a.ownerUserId,brand);if(!access.brand.active||access.maintenance_mode||access.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});
  const s={userId:a.ownerUserId,brandId:brand};
  return res.json({success:true,brand_id:brand,...(action==="list"?await service.list(s):action==="detail"?await service.detail(s,String(req.params.id)):action==="apply"?await service.apply(s,String(req.params.id),req.body):await service.save(s,String(req.params.id),req.body))});
 }catch(e){return e instanceof OrgStoreExperienceError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"store_experience_unavailable"});}
};}
router.get("/stores",requirePermission("storefront:read"),endpoint("list"));
router.get("/stores/:id",requirePermission("storefront:read"),endpoint("detail"));
router.post("/stores/:id/draft",requirePermission("storefront:write"),requirePermission("settings:write"),endpoint("save"));
router.post("/stores/:id/apply",requirePermission("storefront:write"),requirePermission("settings:write"),endpoint("apply"));
export default router;
