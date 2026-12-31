import {Router,Response} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeCatalog,CatalogError,catalogFilters} from "../services/nativeCatalog";
import type {OrderScope} from "../services/nativeOrders";
const router=Router(),store=new NativeCatalog();
router.use(authMiddleware,requireBrandContext,requirePermission("products:read"));
function endpoint(fn:(req:BrandRequest,s:OrderScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{res.setHeader("Cache-Control","no-store");
  try{const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");if(!a||a.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
  const e=await getEntitlements(a.ownerUserId,brand);if(!e.brand.active||e.maintenance_mode||e.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});
  const d=await fn(req,{userId:a.ownerUserId,brandId:brand});if(d===null)return res.status(404).json({error:"product_not_found"});
  return res.json({success:true,brand_id:brand,...d});
  }catch(e){if(e instanceof CatalogError)return res.status(e.status).json({error:e.code});return res.status(500).json({error:"catalog_unavailable"});}
 };
}
router.get("/",endpoint((req,s)=>store.list(s,catalogFilters(req.query))));
router.get("/receipts/:op",requirePermission("products:write"),endpoint(async(req,s)=>({receipt:await store.receipt(s,String(req.params.op))})));
router.post("/receipts/:op/retire",requirePermission("products:write"),endpoint(async(req,s)=>({receipt:await store.retire(s,String(req.params.op),req.body?.confirm===true)})));
router.post("/drafts",requirePermission("products:write"),endpoint(async(req,s)=>({receipt:await store.save(s,req.body)})));
router.get("/:id",endpoint((req,s)=>store.detail(s,String(req.params.id))));
export default router;
