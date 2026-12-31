import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeOrgInfra,InfraError,InfraScope} from "../services/nativeOrgInfra";
const router=Router(),service=new NativeOrgInfra();
router.use((_req,res,next)=>{res.setHeader("Cache-Control","no-store");next();},authMiddleware,requireBrandContext);
function run(which:"domain"|"provider"|"draft",fn:(req:BrandRequest,s:InfraScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{
  try{
   const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
   const access=await getEntitlements(a.ownerUserId,brand);
   if(!access.brand.active||access.maintenance_mode||((which==="domain"||(which==="draft"&&req.body?.draft?.kind==="domain"))&&access.modules.catalog!==true))return res.status(403).json({error:"module_unavailable"});
   return res.json({success:true,brand_id:brand,...await fn(req,{userId:a.ownerUserId,brandId:brand})});
  }catch(e){return e instanceof InfraError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"infra_unavailable"});}
 };
}
router.get("/domains",run("domain",(_,s)=>service.domains(s)));
router.get("/providers",run("provider",(_,s)=>service.providers(s)));
router.post("/domains/diagnostic",run("domain",(r,s)=>service.diagnoseDomain(s,r.body)));
router.post("/drafts",run("draft",(r,s)=>service.saveDraft(s,r.body)));
router.post("/drafts/:id/cancel",run("draft",(r,s)=>service.cancelDraft(s,String(r.params.id),r.body)));
export default router;
