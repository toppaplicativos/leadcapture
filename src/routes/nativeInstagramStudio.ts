import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeInstagramStudio} from "../services/nativeInstagramStudio";
import {NativeInstagramComposer,ComposerError} from "../services/nativeInstagramComposer";
import {NativeInstagramPerformance} from "../services/nativeInstagramPerformance";
import {NativeInstagramInbox,InboxError} from "../services/nativeInstagramInbox";
import {NativeInstagramAssistant,AssistantError} from "../services/nativeInstagramAssistant";
import {NativeInstagramVideo,VideoError} from "../services/nativeInstagramVideo";
import {NativeInstagramPublishLab,PublishLabError} from "../services/nativeInstagramPublishLab";
const router=Router(),store=new NativeInstagramStudio(),composer=new NativeInstagramComposer(),performance=new NativeInstagramPerformance(),inbox=new NativeInstagramInbox(),assistant=new NativeInstagramAssistant(),videos=new NativeInstagramVideo(),publishLab=new NativeInstagramPublishLab();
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
router.get("/inbox",async(req:BrandRequest,res:Response)=>{await inboxRequest(req,res,"list");});
router.post("/inbox/thread",async(req:BrandRequest,res:Response)=>{await inboxRequest(req,res,"thread");});
router.post("/inbox/reply-draft",async(req:BrandRequest,res:Response)=>{await inboxRequest(req,res,"save");});
async function inboxRequest(req:BrandRequest,res:Response,action:"list"|"thread"|"save"){
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.instagram!==true)return res.status(403).json({error:"module_unavailable"});
  const scope={userId:actor.ownerUserId,brandId:brand};
  return res.json({success:true,brand_id:brand,...(action==="list"?await inbox.list(scope):action==="thread"?{thread:await inbox.thread(scope,req.body?.id)}:await inbox.save(scope,req.body))});
 }catch(e){return e instanceof InboxError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"inbox_unavailable"});}
}
router.get("/assistant",async(req:BrandRequest,res:Response)=>{await assistantRequest(req,res,"read");});
router.post("/assistant/save",async(req:BrandRequest,res:Response)=>{await assistantRequest(req,res,"save");});
router.post("/assistant/simulate",async(req:BrandRequest,res:Response)=>{await assistantRequest(req,res,"simulate");});
async function assistantRequest(req:BrandRequest,res:Response,action:"read"|"save"|"simulate"){
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.instagram!==true)return res.status(403).json({error:"module_unavailable"});
  const scope={userId:actor.ownerUserId,brandId:brand};
  return res.json({success:true,brand_id:brand,...(action==="read"?await assistant.read(scope):action==="save"?await assistant.save(scope,req.body):await assistant.simulate(scope,req.body))});
 }catch(e){return e instanceof AssistantError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"assistant_unavailable"});}
}
router.get("/videos",async(req:BrandRequest,res:Response)=>{await videoRequest(req,res,"list");});
router.post("/videos/prepare",async(req:BrandRequest,res:Response)=>{await videoRequest(req,res,"prepare");});
router.post("/videos/finalize",async(req:BrandRequest,res:Response)=>{await videoRequest(req,res,"finalize");});
router.post("/videos/poster",async(req:BrandRequest,res:Response)=>{await videoRequest(req,res,"poster");});
router.post("/videos/preview",async(req:BrandRequest,res:Response)=>{await videoRequest(req,res,"preview");});
async function videoRequest(req:BrandRequest,res:Response,action:"list"|"prepare"|"finalize"|"poster"|"preview"){
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.instagram!==true)return res.status(403).json({error:"module_unavailable"});
  const scope={userId:actor.ownerUserId,brandId:brand};
  return res.json({success:true,brand_id:brand,...(action==="list"?{videos:await videos.list(scope)}:action==="prepare"?await videos.prepare(scope,req.body):action==="finalize"?{video:await videos.finalize(scope,req.body?.id)}:action==="poster"?await videos.poster(scope,req.body?.id):await videos.preview(scope,req.body?.id))});
 }catch(e){return e instanceof VideoError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"video_unavailable"});}
}
router.get("/publish-lab",async(req:BrandRequest,res:Response)=>{await publishLabRequest(req,res,"list");});
router.post("/publish-lab/prepare",async(req:BrandRequest,res:Response)=>{await publishLabRequest(req,res,"prepare");});
router.post("/publish-lab/run",async(req:BrandRequest,res:Response)=>{await publishLabRequest(req,res,"run");});
async function publishLabRequest(req:BrandRequest,res:Response,action:"list"|"prepare"|"run"){
 res.setHeader("Cache-Control","no-store");
 try{
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||actor.actorUserId!==actor.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))return res.status(403).json({error:"brand_scope_required"});
  const access=await getEntitlements(actor.ownerUserId,brand);
  if(!access.brand.active||access.maintenance_mode||access.modules.instagram!==true)return res.status(403).json({error:"module_unavailable"});
  const scope={userId:actor.ownerUserId,brandId:brand};
  return res.json({success:true,brand_id:brand,...(action==="list"?{jobs:await publishLab.list(scope)}:action==="prepare"?{job:await publishLab.prepare(scope,req.body)}:{job:await publishLab.run(scope,req.body)})});
 }catch(e){return e instanceof PublishLabError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"publish_lab_unavailable"});}
}
export default router;

