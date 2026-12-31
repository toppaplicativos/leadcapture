import {Router,Response,Request} from "express";
import {query} from "../config/database";
import {NativeAffiliateIdentity,AffiliateIdentityError,IdentityScope,IdentityRows} from "../services/nativeAffiliateIdentity";
type AffiliatePortalScope={ownerUserId:string,brandId:string,affiliateUserId:string,credentialId:string};
export function createAffiliatePortalIdentityRouter(resolve:(req:Request,res:Response)=>Promise<AffiliatePortalScope|null>,db:IdentityRows=(sql,params)=>query<any[]>(sql,params)){
  const router=Router(),store=new NativeAffiliateIdentity(db);
  const endpoint=(fn:(req:Request,scope:IdentityScope)=>Promise<any>)=>async(req:Request,res:Response)=>{
    res.setHeader("Cache-Control","no-store");
    try{
      const verified=await resolve(req,res);if(!verified)return;
      const scope={owner:verified.ownerUserId,brand:verified.brandId,actor:verified.affiliateUserId,credential:verified.credentialId};
      if(Object.values(scope).some(v=>!v)||req.headers["x-brand-id"]!==scope.brand)return res.status(403).json({error:"affiliate_scope_required"});
      return res.json({success:true,brand_id:scope.brand,...await fn(req,scope)});
    }catch(e){if(e instanceof AffiliateIdentityError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"affiliate_identity_unavailable"});}
  };
  router.get("/profile",endpoint((_r,s)=>store.profile(s)));
  router.get("/connections",endpoint((_r,s)=>store.connections(s)));
  router.get("/conversations",endpoint((r,s)=>store.conversations(s,r.query)));
  router.get("/conversations/:id",endpoint((r,s)=>store.conversation(s,String(r.params.id),r.query.offset)));
  router.get("/alerts",endpoint((r,s)=>store.alerts(s,r.query.archived==="true")));
  router.get("/preferences",endpoint((_r,s)=>store.preferences(s)));
  return router;
}
