import {Router,Response} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {isPlatformPrincipal} from "../config/identity";
import {getEntitlements} from "../services/planEntitlements";
import {NativeOrgAffiliateManagement,OrgAffiliateManagementError} from "../services/nativeOrgAffiliateManagement";
const router=Router(),svc=new NativeOrgAffiliateManagement();
router.use(authMiddleware,requireBrandContext,requirePermission("affiliates:read"));
const endpoint=(fn:(raw:any,s:{userId:string;brandId:string})=>Promise<any>)=>async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");try{
 const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||isPlatformPrincipal(req.user||{})||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
 const e=await getEntitlements(a.ownerUserId,brand);if(!e.brand.active||e.maintenance_mode||e.modules.affiliates!==true||e.features.affiliates!==true)return res.status(403).json({error:"module_unavailable"});
 return res.json({success:true,brand_id:brand,...await fn(req.body,{userId:a.ownerUserId,brandId:brand})});
 }catch(e){if(e instanceof OrgAffiliateManagementError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"unavailable"});}
};
router.post("/list",endpoint((raw,s)=>svc.list(s,raw)));
router.post("/receipt",endpoint((raw,s)=>svc.receipt(s,raw)));
router.post("/retire",requirePermission("affiliates:write"),endpoint((raw,s)=>svc.retire(s,raw)));
router.post("/apply-metadata",requirePermission("affiliates:write"),endpoint((raw,s)=>svc.applyMetadata(s,raw)));
router.post("/save",requirePermission("affiliates:write"),endpoint((raw,s)=>svc.save(s,raw)));
export default router;
