import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeInstagramStudio} from "../services/nativeInstagramStudio";
import {NativeInstagramComposer,ComposerError} from "../services/nativeInstagramComposer";
import {NativeInstagramPerformance} from "../services/nativeInstagramPerformance";
const router=Router(),store=new NativeInstagramStudio(),composer=new NativeInstagramComposer(),performance=new NativeInstagramPerformance();
router.use(authMiddleware,requireBrandContext);
router.get("/summary",async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.instagram!==true)return res.status(403).json({error:"module_unavailable"});
  return res.json({success:true,brand_id:brand,...await store.summary({userId:actor.ownerUserId,brandId:brand})});
 }catch{return res.status(503).json({error:"instagram_studio_unavailable"});}
});
// Private drafts are deliberately separate from scheduled/publishable legacy posts.
router.get("/drafts",async(req:BrandRequest,res:Response)=>{await composerRequest(req,res,"list");});
router.post("/drafts/save",async(req:BrandRequest,res:Response)=>{await composerRequest(req,res,"save");});
router.get("/drafts/templates",async(req:BrandRequest,res:Response)=>{await composerRequest(req,res,"templates");});
router.post("/drafts/templates/save",async(req:BrandRequest,res:Response)=>{await composerRequest(req,res,"save_template");});
router.post("/drafts/templates/delete",async(req:BrandRequest,res:Response)=>{await composerRequest(req,res,"delete_template");});
async function composerRequest(req:BrandRequest,res:Response,action:"list"|"save"|"templates"|"save_template"|"delete_template"){
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.instagram!==true)return res.status(403).json({error:"module_unavailable"});
  const scope={userId:actor.ownerUserId,brandId:brand};
  return res.json({success:true,brand_id:brand,...(action==="save"?await composer.save(scope,req.body):action==="templates"?{templates:await composer.templates(scope)}:action==="save_template"?{template:await composer.saveTemplate(scope,req.body)}:action==="delete_template"?await composer.deleteTemplate(scope,req.body):{drafts:await composer.list(scope)})});
 }catch(e){return e instanceof ComposerError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"composer_unavailable"});}
}
router.get("/performance",async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||""),days=Number(req.query.days??30);
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  if(![7,30,90].includes(days))return res.status(400).json({error:"invalid_period"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.instagram!==true)return res.status(403).json({error:"module_unavailable"});
  return res.json({success:true,brand_id:brand,...await performance.read({userId:actor.ownerUserId,brandId:brand},days)});
 }catch{return res.status(503).json({error:"performance_unavailable"});}
});
export default router;

