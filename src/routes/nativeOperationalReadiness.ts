import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {OrderOperationError} from "../services/nativeOrderOperations";
import {NativeOperationalReadiness} from "../services/nativeOperationalReadiness";
import {NativeSharedQuota} from "../services/nativeSharedQuota";
import {NativeQaWorker} from "../services/nativeQaWorker";
import {NativeQaSupervisor} from "../services/nativeQaSupervisor";
const router=Router(),store=new NativeOperationalReadiness(),quota=new NativeSharedQuota(),worker=new NativeQaWorker(),supervisor=new NativeQaSupervisor();
router.use(authMiddleware,requireBrandContext);
router.post("/readiness",async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  const campaigns=access.modules.campaigns===true&&access.features.campaigns===true;
  const automations=access.modules.automations===true&&access.features.automations===true;
  if(!access.brand.active||access.maintenance_mode||!campaigns&&!automations)return res.status(403).json({error:"module_unavailable"});
  const result=await store.report({userId:actor.actorUserId,brandId:brand},{campaigns,automations,monthlyLimit:access.limits?.disparos_per_month??null},req.body);
  return res.json({success:true,brand_id:brand,...result});
 }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"operational_readiness_unavailable"});}
});
for(const [path,command] of [["/quota",false],["/quota-automation",true]] as const)router.post(path,async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.campaigns!==true||access.features.campaigns!==true||access.modules.automations!==true||access.features.automations!==true)return res.status(403).json({error:"module_unavailable"});
  const s={userId:actor.actorUserId,brandId:brand};
  return res.json({success:true,brand_id:brand,...await (command?quota.command(s,req.body):quota.report(s,req.body))});
 }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"qa_quota_unavailable"});}
});
for(const [path,action] of [["/worker","report"],["/worker-enqueue","enqueue"],["/worker-pulse","pulse"],["/worker-cancel","cancel"],["/worker-supervisor-control","supervisor"]] as const)router.post(path,async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.campaigns!==true||access.features.campaigns!==true||access.modules.automations!==true||access.features.automations!==true)return res.status(403).json({error:"module_unavailable"});
  return res.json({success:true,brand_id:brand,...await (action==="supervisor"?supervisor.control({userId:actor.actorUserId,brandId:brand},req.body):worker[action]({userId:actor.actorUserId,brandId:brand},req.body))});
 }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"qa_worker_unavailable"});}
});
export default router;
