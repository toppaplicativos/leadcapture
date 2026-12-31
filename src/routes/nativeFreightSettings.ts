import {Router,Response} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeFreightSettings,FreightSettingsError} from "../services/nativeFreightSettings";
import {invalidateCatalogCacheBySlug} from "../services/storefrontCache";
import type {OrderScope} from "../services/nativeOrders";
const router=Router(),service=new NativeFreightSettings();
router.use((_req,res,next)=>{res.setHeader("Cache-Control","no-store");next();},authMiddleware,requireBrandContext,requirePermission("storefront:read"));
function endpoint(fn:(req:BrandRequest,s:OrderScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{try{
  const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!a||a.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
  const e=await getEntitlements(a.ownerUserId,brand);
  if(!e.brand.active||e.maintenance_mode||e.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});
  return res.json({success:true,brand_id:brand,...await fn(req,{userId:a.ownerUserId,brandId:brand})});
 }catch(e){if(e instanceof FreightSettingsError)return res.status(e.status).json({error:e.code});return res.status(500).json({error:"freight_unavailable"});}};
}
router.get("/",endpoint((req,s)=>service.list(s)));
router.get("/:id",endpoint((req,s)=>service.detail(s,String(req.params.id))));
router.patch("/:id",requirePermission("storefront:write"),endpoint(async(req,s)=>{const result=await service.save(s,String(req.params.id),req.body);invalidateCatalogCacheBySlug(result.store.slug);return result;}));
router.post("/:id/preview",endpoint((req,s)=>service.preview(s,String(req.params.id),req.body)));
export default router;
