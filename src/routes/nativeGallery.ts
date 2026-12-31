import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {isPlatformPrincipal} from "../config/identity";
import {NativeGallery,GalleryScope} from "../services/nativeGallery";
import {OrderOperationError} from "../services/nativeOrderOperations";
const router=Router(),store=new NativeGallery();
router.use((_r,res,next)=>{res.setHeader("Cache-Control","no-store");res.setHeader("X-Content-Type-Options","nosniff");next();},authMiddleware,requireBrandContext);
async function scope(req:BrandRequest):Promise<GalleryScope>{
 const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
 if(!a||a.isAffiliate||a.actorUserId!==a.ownerUserId||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{}))throw new OrderOperationError("brand_scope_required",403);
 const access=await getEntitlements(a.ownerUserId,brand);
 if(!access.brand.active||access.maintenance_mode||access.modules.ai_creatives!==true||access.features.creative_ai!==true)throw new OrderOperationError("module_unavailable",403);
 return {userId:a.ownerUserId,brandId:brand};
}
function endpoint(fn:(req:BrandRequest,s:GalleryScope)=>Promise<any>){return async(req:BrandRequest,res:Response)=>{
 try{const s=await scope(req);return res.json({success:true,brand_id:s.brandId,...await fn(req,s)});}catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"gallery_unavailable"});}
};}
router.post("/list",endpoint((r,s)=>store.listing(s,r.body)));
router.post("/upload",endpoint((r,s)=>store.upload(s,r.body)));
router.post("/edit",endpoint((r,s)=>store.edit(s,r.body)));
router.post("/receipt",endpoint((r,s)=>store.receipt(s,r.body)));
router.get("/preview/:id",async(req:BrandRequest,res:Response)=>{
 try{const s=await scope(req);if(req.query.full!==undefined&&req.query.full!=="1")return res.status(400).end();const bytes=await store.preview(s,String(req.params.id),req.query.full==="1");return res.type("webp").send(bytes);}
 catch(e){return res.status(e instanceof OrderOperationError?e.status:404).end();}
});
export default router;
