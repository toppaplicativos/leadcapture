import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeGeneratorStudio,GeneratorStudioError,GeneratorKind} from "../services/nativeGeneratorStudio";

const router=Router(),studio=new NativeGeneratorStudio();
router.use(authMiddleware,requireBrandContext);
async function run(req:BrandRequest,res:Response,action:"list"|"reference"|"save"){
 res.setHeader("Cache-Control","no-store");
 try{
  const kind=req.params.kind as GeneratorKind;
  if(kind!=="image"&&kind!=="video")return res.status(404).json({error:"unknown_studio"});
  const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(a.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules[kind==="image"?"ai_creatives":"video_studio"]!==true)return res.status(403).json({error:"module_unavailable"});
  if(kind==="image"&&action!=="list"&&access.features.creative_ai!==true)return res.status(403).json({error:"module_unavailable"});
  const s={userId:a.ownerUserId,brandId:brand};
  const data=action==="list"?await studio.list(s,kind):action==="reference"?await studio.reference(s,req.body):await studio.save(s,kind,req.body);
  return res.json({success:true,brand_id:brand,mode:"manual",charged_credits:0,...data});
 }catch(e){return e instanceof GeneratorStudioError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"studio_unavailable"});}
}
router.get("/:kind",(r,s)=>run(r,s,"list"));
router.post("/:kind/reference",(r,s)=>run(r,s,"reference"));
router.post("/:kind/save",(r,s)=>run(r,s,"save"));
export default router;
