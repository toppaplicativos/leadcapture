import {Router,Response} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeCouponSettings,CouponSettingsError} from "../services/nativeCouponSettings";
import type {OrderScope} from "../services/nativeOrders";
const router=Router(),svc=new NativeCouponSettings();
router.use(authMiddleware,requireBrandContext,requirePermission("storefront:read"));
function endpoint(fn:(req:BrandRequest,s:OrderScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{res.setHeader("Cache-Control","no-store");
  try{const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");if(!a||a.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
   const e=await getEntitlements(a.ownerUserId,brand);if(!e.brand.active||e.maintenance_mode||e.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});
   return res.json({success:true,brand_id:brand,...await fn(req,{userId:a.ownerUserId,brandId:brand})});
  }catch(e){if(e instanceof CouponSettingsError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"coupons_unavailable"});}
 };
}
router.get("/",endpoint((_r,s)=>svc.list(s)));
router.post("/",requirePermission("storefront:write"),endpoint((r,s)=>svc.create(s,r.body)));
router.put("/:id",requirePermission("storefront:write"),endpoint((r,s)=>svc.update(s,String(r.params.id),r.body)));
router.post("/:id/disable",requirePermission("storefront:write"),endpoint((r,s)=>svc.disable(s,String(r.params.id),r.body)));
export default router;
