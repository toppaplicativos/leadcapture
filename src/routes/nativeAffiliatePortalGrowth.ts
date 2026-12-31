import {Router,Request,Response,NextFunction} from "express";
import {AffiliatePortalGrowthRead,GrowthReadError,GrowthQuery,GrowthScope} from "../services/nativeAffiliatePortalGrowth";
export function createAffiliatePortalGrowthRouter(resolve:(req:Request,res:Response)=>Promise<GrowthScope|null>,db?:GrowthQuery){
 const router=Router(),service=new AffiliatePortalGrowthRead(db);
 router.use((_req:Request,res:Response,next:NextFunction)=>{res.setHeader("Cache-Control","no-store");next();});
 const run=(fn:(s:GrowthScope,req:Request)=>Promise<any>)=>async(req:Request,res:Response)=>{
  try{
   const s=await resolve(req,res);if(!s)return;
   return res.json({success:true,brand_id:s.brandId,...await fn(s,req)});
  }catch(e){return e instanceof GrowthReadError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"growth_unavailable"});}
 };
 router.get("/marketplace",run(s=>service.marketplace(s)));
 router.get("/learning",run(s=>service.learning(s)));
 router.get("/ranking",run((s,r)=>service.ranking(s,String(r.query.period||"month"))));
 router.get("/challenges",run(s=>service.challenges(s)));
 router.get("/onboarding/:id",run((s,r)=>service.onboarding(s,String(r.params.id))));
 return router;
}
