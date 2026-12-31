import {Router} from "express";
import {rateLimit} from "../middleware/rateLimit";
import {NativeStorefront,validSlug} from "../services/nativeStorefront";
import {NativeCheckout} from "../services/nativeCheckout";
import {OrderOperationError} from "../services/nativeOrderOperations";
const router=Router();
const checkout=new NativeCheckout();
const storefront=new NativeStorefront();
router.get("/stores/:slug/catalog",rateLimit({name:"native_storefront_public",max:90,windowMs:60000}),async(req,res)=>{
 res.set("Cache-Control","no-store");
 if(!validSlug(req.params.slug))return res.status(400).json({success:false,error:"invalid_store"});
 try{
  const result=await storefront.catalog(req.params.slug);
  if(!result)return res.status(404).json({success:false,error:"store_not_found"});
  return res.json({success:true,...result});
 }catch{return res.status(503).json({success:false,error:"catalog_unavailable"});}
});
// POST avoids putting buyer details or recovery credentials into URLs. No cookies/auth headers required.
for(const [action,fn] of Object.entries({
 options: (slug:string,body:any)=>checkout.options(slug,body?.store_id),
 quote: (slug:string,body:any)=>checkout.publicQuote(slug,body),
 submit: (slug:string,body:any)=>checkout.submit(slug,body),
 recover: (slug:string,body:any)=>checkout.recover(slug,body),
 "gateway-start": (slug:string,body:any)=>checkout.gatewayStart(slug,body),
 "gateway-status": (slug:string,body:any)=>checkout.gatewayStatus(slug,body),
 track: (slug:string,body:any)=>checkout.track(slug,body),
 cep: (slug:string,body:any)=>checkout.postal(slug,body),
})){
 router.post("/stores/:slug/checkout/"+action,rateLimit({name:"native_checkout_"+action,max:action==="submit"||action==="gateway-start"||action==="cep"?8:30,windowMs:60000}),async(req,res)=>{
  res.set("Cache-Control","no-store");
  try{return res.json({success:true,...await fn(String(req.params.slug),req.body)});}
  catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({success:false,error:e.code});return res.status(503).json({success:false,error:"checkout_unavailable"});}
 });
}
export default router;
