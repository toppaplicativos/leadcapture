import {Router,Request,Response} from "express";
import {query} from "../config/database";
import {AffiliateCommerceDb,AffiliateCommerceScope,AffiliateCommerceError,NativeAffiliatePortalCommerce} from "../services/nativeAffiliatePortalCommerce";
export function createAffiliatePortalCommerceRouter(resolve:(req:Request,res:Response)=>Promise<AffiliateCommerceScope|null>,db:AffiliateCommerceDb=(sql,params)=>query(sql,params)){
 const router=Router(),svc=new NativeAffiliatePortalCommerce(db);
 const get=(fn:(s:AffiliateCommerceScope,req:Request)=>Promise<object>)=>async(req:Request,res:Response)=>{
  res.setHeader("Cache-Control","no-store");
  try{const s=await resolve(req,res);if(!s){if(!res.headersSent)res.status(403).json({error:"affiliate_scope_required"});return;}
   return res.json({success:true,brand_id:s.brandId,...await fn(s,req)});
  }catch(e){if(e instanceof AffiliateCommerceError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"commerce_unavailable"});}
 };
 router.get("/overview",get(s=>svc.getOverview(s)));
 router.get("/finance",get(s=>svc.getFinance(s)));
 router.get("/orders",get((s,r)=>svc.getOrders(s,r.query.page,r.query.filter)));
 router.get("/catalog",get((s,r)=>svc.getCatalog(s,r.query.search,r.query.page)));
 return router;
}
