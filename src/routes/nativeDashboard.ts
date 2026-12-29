import {Router} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeDashboardStore,reportPeriod,ReportingZone} from "../services/nativeDashboard";
const router=Router(),store=new NativeDashboardStore();
router.use(authMiddleware,requireBrandContext);
router.get("/",async(req:BrandRequest,res)=>{
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
  let period;
  try{period=reportPeriod(Number(req.query.days??30),String(req.query.zone??"America/Sao_Paulo") as ReportingZone);}catch{return res.status(400).json({error:"invalid_period"});}
  const e=await getEntitlements(actor.ownerUserId,brand);
  if(!e.brand.active||e.maintenance_mode)return res.status(403).json({error:"module_unavailable"});
  const allowed={radar:e.modules.prospect_radar===true,crm:e.features.crm===true,
    whatsapp:e.modules.whatsapp===true,commerce:e.modules.catalog===true,
    campaigns:e.modules.campaigns===true,affiliates:e.modules.affiliates===true};
  return res.json({success:true,...await store.snapshot({userId:actor.ownerUserId,brandId:brand},period,allowed)});
 }catch{return res.status(500).json({error:"dashboard_unavailable"});}
});
export default router;
