import {Router} from "express";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {authMiddleware} from "../middleware/auth";
import {requirePermission} from "../middleware/permissions";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {NativeOrdersStore,parseOrderFilters,OrderScope} from "../services/nativeOrders";
const router=Router(),store=new NativeOrdersStore();
router.use(authMiddleware,requireBrandContext,requirePermission("orders:read"));
async function scope(req:BrandRequest):Promise<(OrderScope & {allowInbox:boolean})|null>{
 const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
 if(!actor||actor.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)return null;
 const e=await getEntitlements(actor.ownerUserId,brand);
 return e.brand.active&&!e.maintenance_mode&&e.modules.catalog===true?{userId:actor.ownerUserId,brandId:brand,allowInbox:e.modules.whatsapp===true}:null;
}
router.get("/",async(req:BrandRequest,res)=>{
 res.setHeader("Cache-Control","no-store");
 try{const s=await scope(req);if(!s)return res.status(403).json({error:"brand_scope_required"});
 let f;try{f=parseOrderFilters(req.query);}catch{return res.status(400).json({error:"invalid_filter"});}
 return res.json({success:true,...await store.list(s,f)});
 }catch{return res.status(500).json({error:"orders_unavailable"});}
});
router.get("/:id",async(req:BrandRequest,res)=>{
 res.setHeader("Cache-Control","no-store");
 try{const s=await scope(req);if(!s)return res.status(403).json({error:"brand_scope_required"});
 const id=String(req.params.id||"");if(!/^[a-zA-Z0-9_-]{1,64}$/.test(id))return res.status(400).json({error:"invalid_id"});
 const d=await store.detail(s,id,s.allowInbox);return d?res.json({success:true,...d}):res.status(404).json({error:"order_not_found"});
 }catch{return res.status(500).json({error:"order_unavailable"});}
});
export default router;
