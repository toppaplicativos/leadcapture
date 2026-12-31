import {Router,Response} from "express";
import {authMiddleware,AuthRequest} from "../middleware/auth";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeOrgAccountManagement,OrgAccountManagementError} from "../services/nativeOrgAccountManagement";
const router=Router(),service=new NativeOrgAccountManagement();
router.use(authMiddleware);
// Do NOT attach/requireBrandContext: the old resolver changes active brand even on GET.
async function run(req:AuthRequest,res:Response,action:"read"|"save"|"apply-type"){
 res.setHeader("Cache-Control","no-store");
 try{
  const a=resolveInstanceAuthScope(req),brand=req.headers["x-brand-id"],user=req.user as any;
  if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||typeof brand!=="string"||!/^[A-Za-z0-9_-]{1,100}$/.test(brand)||isPlatformPrincipal(req.user||{})||user?.radar_only===true)return res.status(403).json({error:"brand_scope_required"});
  const scope={userId:a.ownerUserId,brandId:brand};await service.assertScope(scope);
  const access=await getEntitlements(a.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode)return res.status(403).json({error:"module_unavailable"});
  if(action==="save"){const proposal=await service.save(scope,req.body);return res.json({success:true,brand_id:brand,mode:"private_proposal",execution_enabled:false,proposal});}
  if(action==="apply-type"){if(access.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});const applied=await service.applyType(scope,req.body);return res.json({success:true,brand_id:brand,mode:"private_proposal",execution_enabled:false,applied});}
  const plan={limit:typeof access.limits.brands==="number"?access.limits.brands:null,used:typeof access.usage.brands==="number"?access.usage.brands:null,multi_brand:typeof access.features.multi_brand==="boolean"?access.features.multi_brand:null};
  return res.json({success:true,...await service.snapshot(scope,plan)});
 }catch(e){return e instanceof OrgAccountManagementError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"org_management_unavailable"});}
}
router.get("/",(r,s)=>run(r,s,"read"));
router.put("/proposal",(r,s)=>run(r,s,"save"));
router.post("/apply-type",(r,s)=>run(r,s,"apply-type"));
export default router;
