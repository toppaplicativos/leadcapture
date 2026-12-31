import { Router,Response } from "express";
import { BrandRequest,requireBrandContext } from "../middleware/brandContext";
import { authMiddleware } from "../middleware/auth";
import { getPlatformTools } from "../services/platformTools";
import { resolveInstanceAuthScope } from "../services/instanceOwnership";
import { requireModuleAndPlan } from "../middleware/planGuard";
import { lgpdOptoutService } from "../services/lgpdOptout";
import { NativeInboxError,InboxScope } from "../services/nativeInbox";
import { NativeClientsStore } from "../services/nativeClients";
const router=Router(),store=new NativeClientsStore((p,e)=>lgpdOptoutService.isOptedOut(p,e,true));
router.use(authMiddleware,requireBrandContext);
function endpoint(fn:(req:BrandRequest,res:Response,s:InboxScope)=>Promise<void>){
 return async(req:BrandRequest,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{
   const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   if(!actor||actor.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)throw new NativeInboxError("brand_scope_required",403);
   const tools=await getPlatformTools();
   if(tools.maintenance_mode)throw new NativeInboxError("module_unavailable",403);
   await fn(req,res,{userId:actor.ownerUserId,brandId:brand});
  }catch(e){if(e instanceof NativeInboxError){res.status(e.status).json({success:false,error:e.code});return;}res.status(500).json({success:false,error:"clients_unavailable"});}
 };
}
router.get("/",endpoint(async(req,res,s)=>{
 const offset=Number(req.query.offset??0);
 if(!Number.isInteger(offset)||offset<0||offset>100000)throw new NativeInboxError("invalid_offset");
 const q=(k:string)=>String(req.query[k]??"").slice(0,100);
 res.json({success:true,brand_id:s.brandId,...await store.list(s,{search:q("search"),status:q("status"),type:q("type"),city:q("city"),tag:q("tag"),offset})});
}));
router.post("/",endpoint(async(req,res,s)=>{res.json({success:true,brand_id:s.brandId,client:await store.save(s,null,req.body?.client,null,req.body?.operationId)});}));
router.post("/types",endpoint(async(req,res,s)=>{res.json({success:true,brand_id:s.brandId,type:await store.saveType(s,null,req.body?.type,req.body?.operationId,null)});}));
router.patch("/types/:id",endpoint(async(req,res,s)=>{res.json({success:true,brand_id:s.brandId,type:await store.saveType(s,String(req.params.id),req.body?.type,null,req.body?.revision)});}));
router.get("/:id",endpoint(async(req,res,s)=>{res.json({success:true,brand_id:s.brandId,client:await store.detail(s,String(req.params.id))});}));
router.patch("/:id",endpoint(async(req,res,s)=>{res.json({success:true,brand_id:s.brandId,client:await store.save(s,String(req.params.id),req.body?.client,req.body?.revision,null)});}));
router.post("/:id/archive",endpoint(async(req,res,s)=>{if(req.body?.acknowledge!==true)throw new NativeInboxError("review_required");await store.archive(s,String(req.params.id),req.body?.revision);res.json({success:true,brand_id:s.brandId});}));
router.get("/:id/conversations",requireModuleAndPlan("whatsapp"),endpoint(async(req,res,s)=>{const tools=await getPlatformTools();if(tools.modules.whatsapp!==true)throw new NativeInboxError("module_unavailable",403);res.json({success:true,brand_id:s.brandId,conversations:await store.conversations(s,String(req.params.id))});}));
export default router;
