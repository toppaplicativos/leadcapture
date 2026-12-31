import {Router,Response} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeClubReviews,ClubReviewsError} from "../services/nativeClubReviews";
const router=Router(),svc=new NativeClubReviews();
router.use(authMiddleware,requireBrandContext,requirePermission("storefront:read"));
const endpoint=(fn:(r:BrandRequest,s:{userId:string;brandId:string})=>Promise<any>)=>async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");
 try{const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");if(!a||a.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
 const ent=await getEntitlements(a.ownerUserId,brand);if(!ent.brand.active||ent.maintenance_mode||ent.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});
 return res.json({success:true,brand_id:brand,...await fn(req,{userId:a.ownerUserId,brandId:brand})});
 }catch(e){if(e instanceof ClubReviewsError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"unavailable"});}
};
router.get("/club",endpoint((_r,s)=>svc.club(s)));
router.put("/club",requirePermission("storefront:write"),endpoint((r,s)=>svc.saveClub(s,r.body)));
router.post("/members",endpoint((r,s)=>svc.members(s,r.body)));
router.patch("/members/status",requirePermission("storefront:write"),endpoint((r,s)=>svc.memberStatus(s,r.body)));
router.post("/reviews",endpoint((r,s)=>svc.reviews(s,r.body)));
router.patch("/reviews/moderate",requirePermission("storefront:write"),endpoint((r,s)=>svc.moderate(s,r.body)));
export default router;
