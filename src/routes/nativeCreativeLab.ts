import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeCreativeLab,CreativeLabError} from "../services/nativeCreativeLab";
import {CreativePreviewError} from "../services/nativeCreativePreview";
const router=Router(),lab=new NativeCreativeLab();
router.use(authMiddleware,requireBrandContext);
async function run(req:BrandRequest,res:Response,action:"list"|"quote"|"prepare"|"run"|"result"){
 res.setHeader("Cache-Control","no-store");
 try{
  const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(a.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.ai_creatives!==true||access.features.creative_ai!==true)return res.status(403).json({error:"module_unavailable"});
  const s={userId:a.ownerUserId,brandId:brand};
  const r=action==="list"?await lab.list(s):action==="quote"?{quote:await lab.quote(s,req.body)}:action==="prepare"?{job:await lab.prepare(s,req.body)}:action==="result"?{result:await lab.result(s,req.body)}:{job:await lab.run(s,req.body)};
  return res.json({success:true,brand_id:brand,mode:"synthetic",charged_credits:0,...r});
 }catch(e){return e instanceof CreativeLabError||e instanceof CreativePreviewError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"lab_unavailable"});}
}
router.get("/",(r,s)=>run(r,s,"list"));
router.post("/quote",(r,s)=>run(r,s,"quote"));
router.post("/prepare",(r,s)=>run(r,s,"prepare"));
router.post("/run",(r,s)=>run(r,s,"run"));
router.post("/result",(r,s)=>run(r,s,"result"));
export default router;
