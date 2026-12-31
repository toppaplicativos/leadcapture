import {Router,Response} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeOrderOperations,OrderOperationError} from "../services/nativeOrderOperations";
import type {OrderScope} from "../services/nativeOrders";
const router=Router(),store=new NativeOrderOperations();
router.use(authMiddleware,requireBrandContext,requirePermission("orders:read"),requirePermission("orders:write"));
function endpoint(fn:(req:BrandRequest,res:Response,s:OrderScope)=>Promise<any>){
 return async(req:BrandRequest,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{
   const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
   if(!actor||actor.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return res.status(403).json({error:"brand_scope_required"});
   const e=await getEntitlements(actor.ownerUserId,brand);
   if(!e.brand.active||e.maintenance_mode||e.modules.catalog!==true)return res.status(403).json({error:"module_unavailable"});
   await fn(req,res,{userId:actor.ownerUserId,brandId:brand});
  }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(500).json({error:"operation_unavailable"});}
 };
}
const reply=(res:Response,s:OrderScope,data:any)=>res.json({success:true,brand_id:s.brandId,...data});
router.get("/capability",endpoint(async(_req,res,s)=>reply(res,s,{enabled:await store.capability(s)})));
router.get("/catalog",endpoint(async(req,res,s)=>{
 const q=req.query.q??"";if(typeof q!=="string"||q.length>100)throw new OrderOperationError("invalid_filter");
 return reply(res,s,{products:await store.catalog(s,q)});
}));
router.get("/customers",endpoint(async(req,res,s)=>{const phone=req.query.phone;if(typeof phone!=="string")throw new OrderOperationError("invalid_phone");return reply(res,s,{customers:await store.customers(s,phone)});}));
router.post("/quote",endpoint(async(req,res,s)=>reply(res,s,await store.quote(s,req.body))));
router.post("/create",endpoint(async(req,res,s)=>reply(res,s,{receipt:await store.create(s,req.body)})));
router.get("/receipts/:operation",endpoint(async(req,res,s)=>reply(res,s,{receipt:await store.receipt(s,String(req.params.operation))})));
router.post("/receipts/:operation/retire",endpoint(async(req,res,s)=>reply(res,s,{receipt:await store.retire(s,String(req.params.operation),req.body?.confirm===true)})));
router.get("/notices",endpoint(async(_req,res,s)=>reply(res,s,{notices:await store.notices(s)})));
router.get("/orders/:id",endpoint(async(req,res,s)=>reply(res,s,{operation:await store.state(s,String(req.params.id))})));
router.post("/orders/:id/transition",endpoint(async(req,res,s)=>reply(res,s,{receipt:await store.transition(s,String(req.params.id),req.body)})));
export default router;
