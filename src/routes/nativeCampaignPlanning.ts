import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeCampaignPlanning,CampaignScope} from "../services/nativeCampaignPlanning";
import {OrderOperationError} from "../services/nativeOrderOperations";
import {NativeCampaignSandbox} from "../services/nativeCampaignSandbox";
import {NativeCampaignConsentLab} from "../services/nativeCampaignConsentLab";
const router=Router(),store=new NativeCampaignPlanning(),sandbox=new NativeCampaignSandbox(),consentLab=new NativeCampaignConsentLab();
router.use(authMiddleware,requireBrandContext);
function endpoint(fn:(req:BrandRequest,s:CampaignScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{
   const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
   const access=await getEntitlements(actor.ownerUserId,brand);
   if(!access.brand.active||access.maintenance_mode||access.modules.campaigns!==true||access.features.campaigns!==true)return res.status(403).json({error:"module_unavailable"});
   return res.json({success:true,brand_id:brand,...await fn(req,{userId:actor.actorUserId,brandId:brand})});
  }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"campaign_planning_unavailable"});}
 };
}
router.post("/list",endpoint((req,s)=>store.list(s,req.body)));
router.post("/detail",endpoint((req,s)=>store.detail(s,req.body)));
router.post("/plan",endpoint((req,s)=>store.planDetail(s,req.body)));
router.post("/save",endpoint((req,s)=>store.save(s,req.body)));
router.post("/audience-options",endpoint((req,s)=>store.audienceOptions(s,req.body)));
router.post("/audience-preview",endpoint((req,s)=>store.audiencePreview(s,req.body)));
router.post("/sandbox-list",endpoint((req,s)=>sandbox.list(s,req.body)));
router.post("/sandbox-detail",endpoint((req,s)=>sandbox.detail(s,req.body)));
router.post("/sandbox-create",endpoint((req,s)=>sandbox.create(s,req.body)));
router.post("/sandbox-command",endpoint((req,s)=>sandbox.command(s,req.body)));
router.post("/sandbox-status",endpoint((req,s)=>sandbox.statusDetail(s,req.body)));
router.post("/sandbox-status-command",endpoint((req,s)=>sandbox.statusCommand(s,req.body)));
router.post("/consent-lab-list",endpoint((req,s)=>consentLab.list(s,req.body)));
router.post("/consent-lab-detail",endpoint((req,s)=>consentLab.detail(s,req.body)));
router.post("/consent-lab-create",endpoint((req,s)=>consentLab.create(s,req.body)));
router.post("/consent-lab-command",endpoint((req,s)=>consentLab.command(s,req.body)));
router.post("/receipt",endpoint((req,s)=>store.receipt(s,req.body)));
export default router;
