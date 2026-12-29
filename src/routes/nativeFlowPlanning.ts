import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeFlowPlanning,FlowPlanningScope} from "../services/nativeFlowPlanning";
import {OrderOperationError} from "../services/nativeOrderOperations";
const router=Router(),store=new NativeFlowPlanning();
router.use(authMiddleware,requireBrandContext);
function endpoint(fn:(req:BrandRequest,s:FlowPlanningScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{
   const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
   const access=await getEntitlements(actor.ownerUserId,brand);
   if(!access.brand.active||access.maintenance_mode||access.modules.flow_builder!==true||access.features.flow_builder!==true||access.modules.automations!==true||access.features.automations!==true)return res.status(403).json({error:"module_unavailable"});
   return res.json({success:true,brand_id:brand,...await fn(req,{userId:actor.actorUserId,brandId:brand})});
  }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"flow_planning_unavailable"});}
 };
}
router.post("/list",endpoint((req,s)=>store.list(s,req.body)));
router.post("/detail",endpoint((req,s)=>store.detail(s,req.body)));
router.post("/plan",endpoint((req,s)=>store.plan(s,req.body)));
router.post("/validate",endpoint((req,s)=>store.validate(s,req.body)));
router.post("/simulate",endpoint((req,s)=>store.simulate(s,req.body)));
router.post("/save",endpoint((req,s)=>store.save(s,req.body)));
router.post("/receipt",endpoint((req,s)=>store.receipt(s,req.body)));
export default router;
