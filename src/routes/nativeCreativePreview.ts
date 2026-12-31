import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeCreativePreview,CreativePreviewError} from "../services/nativeCreativePreview";
import nativeCreativeLab from "./nativeCreativeLab";
const router=Router(),store=new NativeCreativePreview();
router.use("/lab",nativeCreativeLab);
router.use(authMiddleware,requireBrandContext);
async function request(req:BrandRequest,res:Response,action:"list"|"preview"|"save"|"references"|"reference"){
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.ai_creatives!==true)return res.status(403).json({error:"module_unavailable"});
  if((action==="references"||action==="reference"||action==="save"&&Array.isArray(req.body?.brief?.references)&&req.body.brief.references.length>0)&&access.features.creative_ai!==true)return res.status(403).json({error:"module_unavailable"});
  const s={userId:actor.ownerUserId,brandId:brand};
  const data=action==="list"?await store.list(s):action==="preview"?await store.preview(s,req.body):action==="references"?await store.references(s,req.body):action==="reference"?await store.reference(s,req.body):await store.save(s,req.body);
  return res.json({success:true,brand_id:brand,...data});
 }catch(e){return e instanceof CreativePreviewError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"preview_unavailable"});}
}
router.get("/",(req,res)=>request(req,res,"list"));
router.post("/preview",(req,res)=>request(req,res,"preview"));
router.post("/references",(req,res)=>request(req,res,"references"));
router.post("/reference",(req,res)=>request(req,res,"reference"));
router.post("/save",(req,res)=>request(req,res,"save"));
export default router;
