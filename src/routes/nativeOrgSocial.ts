import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeOrgSocial,OrgSocialError,SocialArea} from "../services/nativeOrgSocial";
const router=Router(),store=new NativeOrgSocial();
router.use(authMiddleware,requireBrandContext);
function endpoint(area:SocialArea,action:"read"|"template"|"draft"|"save"|"archive"){
 return async(req:BrandRequest,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{
   const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
   const access=await getEntitlements(a.ownerUserId,brand);
   if(!access.brand.active||access.maintenance_mode||(area==="facebook"&&access.modules.facebook!==true))return res.status(403).json({error:"module_unavailable"});
   const s={userId:a.ownerUserId,brandId:brand};
   return res.json({success:true,brand_id:brand,...(action==="read"?area==="facebook"?await store.facebook(s):await store.emails(s):action==="template"?await store.template(s,req.body):action==="draft"?await store.draft(s,area,req.body):action==="save"?await store.save(s,area,req.body):await store.archive(s,area,req.body))});
  }catch(e){return e instanceof OrgSocialError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"social_studio_unavailable"});}
 };
}
router.get("/facebook",endpoint("facebook","read"));
router.get("/emails",endpoint("emails","read"));
router.post("/emails/template",endpoint("emails","template"));
for(const area of ["facebook","emails"] as const){
 router.post("/"+area+"/draft/read",endpoint(area,"draft"));
 router.post("/"+area+"/draft/save",endpoint(area,"save"));
 router.post("/"+area+"/draft/archive",endpoint(area,"archive"));
}
export default router;
