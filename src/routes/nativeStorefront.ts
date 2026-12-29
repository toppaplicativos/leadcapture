import {Router} from "express";
import {rateLimit} from "../middleware/rateLimit";
import {NativeStorefront,validSlug} from "../services/nativeStorefront";
const router=Router();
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
export default router;
