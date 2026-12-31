import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeOrgAgentTools,OrgAgentToolsError} from "../services/nativeOrgAgentTools";
const router=Router(), service=new NativeOrgAgentTools();
router.use(authMiddleware,requireBrandContext);
async function run(req:BrandRequest,res:Response,save:boolean){
 res.setHeader("Cache-Control","no-store");
 try{
  const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(a.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.agent_workspace!==true||access.features.agent_workspace!==true)return res.status(403).json({error:"module_unavailable"});
  const scope={userId:a.ownerUserId,brandId:brand};
  if(save){const draft=await service.save(scope,req.body);return res.json({success:true,brand_id:brand,mode:"private_draft",execution_enabled:false,draft});}
  return res.json({success:true,...await service.snapshot(scope)});
 }catch(e){return e instanceof OrgAgentToolsError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"agent_tools_unavailable"});}
}
router.get("/",(r,s)=>run(r,s,false));
router.put("/draft",(r,s)=>run(r,s,true));
export default router;
