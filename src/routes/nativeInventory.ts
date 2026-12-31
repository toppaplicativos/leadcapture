import {Router,Response} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeInventory,InventoryError,inventoryFilters} from "../services/nativeInventory";
import type {OrderScope} from "../services/nativeOrders";
const router=Router(),store=new NativeInventory();
router.use((_req,res,next)=>{res.setHeader("Cache-Control","no-store");next();},authMiddleware,requireBrandContext,requirePermission("inventory:read"));
function endpoint(fn:(req:BrandRequest,s:OrderScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{try{
  const a=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!a||a.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
  const e=await getEntitlements(a.ownerUserId,brand);if(!e.brand.active||e.maintenance_mode||e.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});
  const d=await fn(req,{userId:a.ownerUserId,brandId:brand});if(d===null)return res.status(404).json({error:"product_not_found"});return res.json({success:true,brand_id:brand,...d});
 }catch(e){if(e instanceof InventoryError)return res.status(e.status).json({error:e.code});return res.status(500).json({error:"inventory_unavailable"});}};
}
const page=(req:BrandRequest)=>{const p=req.query.page??"1";if(typeof p!=="string")throw new InventoryError("invalid_filter");return Number(p);};
router.get("/",endpoint((req,s)=>store.list(s,inventoryFilters(req.query))));
router.get("/movements",endpoint((req,s)=>store.history(s,null,page(req))));
router.get("/expeditions",requirePermission("orders:read"),endpoint((req,s)=>store.expeditions(s,page(req))));
router.get("/receipts/:operation",requirePermission("inventory:write"),endpoint(async(req,s)=>({receipt:await store.receipt(s,String(req.params.operation))})));
router.post("/receipts/:operation/retire",requirePermission("inventory:write"),endpoint(async(req,s)=>({receipt:await store.retire(s,String(req.params.operation),req.body?.confirm===true)})));
router.get("/products/:id",endpoint((req,s)=>store.detail(s,String(req.params.id))));
router.post("/products/:id/quote",requirePermission("inventory:write"),endpoint(async(req,s)=>({quote:await store.quote(s,String(req.params.id),req.body)})));
router.post("/products/:id/move",requirePermission("inventory:write"),endpoint(async(req,s)=>({receipt:await store.move(s,String(req.params.id),req.body)})));
export default router;
