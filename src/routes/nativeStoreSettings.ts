import {Router,Response} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeStoreSettings,StoreSettingsError} from "../services/nativeStoreSettings";
import {invalidateCatalogCacheByBrand,invalidateCatalogCacheBySlug} from "../services/storefrontCache";
import type {OrderScope} from "../services/nativeOrders";
const router=Router(),service=new NativeStoreSettings();
router.use((_req,res,next)=>{res.setHeader("Cache-Control","no-store");next();},authMiddleware,requireBrandContext);
function endpoint(fn:(req:BrandRequest,s:OrderScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{res.setHeader("Cache-Control","no-store");
 try{const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");if(!a||a.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
 const e=await getEntitlements(a.ownerUserId,brand);if(!e.brand.active||e.maintenance_mode||e.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});
 return res.json({success:true,brand_id:brand,...await fn(req,{userId:a.ownerUserId,brandId:brand})});
 }catch(e){if(e instanceof StoreSettingsError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"settings_unavailable"});}};
}
router.get("/assets/:id",requirePermission("storefront:read"),async(req:BrandRequest,res:Response)=>{
 res.setHeader("Cache-Control","no-store");res.setHeader("X-Content-Type-Options","nosniff");
 try{const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");if(!a||a.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).end();
 const e=await getEntitlements(a.ownerUserId,brand);if(!e.brand.active||e.maintenance_mode||e.modules.catalog!==true)return res.status(403).end();
 const asset=await service.asset({userId:a.ownerUserId,brandId:brand},String(req.params.id));return res.type("webp").send(Buffer.from(asset.bytes));}catch{return res.status(404).end();}
});
router.get("/stores",requirePermission("storefront:read"),endpoint((_,s)=>service.list(s)));
router.get("/stores/:id",requirePermission("storefront:read"),endpoint((r,s)=>service.detail(s,String(r.params.id))));
router.post("/stores/:id/identity",requirePermission("storefront:write"),requirePermission("settings:write"),endpoint(async(r,s)=>{const result=await service.saveStore(s,String(r.params.id),"identity",r.body);await invalidateCatalogCacheByBrand(s.brandId).catch(()=>{});return result;}));
router.post("/stores/:id/preferences",requirePermission("storefront:write"),endpoint(async(r,s)=>{const result=await service.saveStore(s,String(r.params.id),"preferences",r.body);invalidateCatalogCacheBySlug(result.slug);return result;}));
router.get("/payments",requirePermission("payments:read"),endpoint((_,s)=>service.payments(s)));
router.post("/payments",requirePermission("payments:write"),endpoint(async(r,s)=>{const result=await service.savePayments(s,r.body);await invalidateCatalogCacheByBrand(s.brandId).catch(()=>{});return result;}));
export default router;
