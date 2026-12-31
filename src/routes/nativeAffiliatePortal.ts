import {Router,Request,Response} from "express";
import bcrypt from "bcryptjs";
import jwt from "jsonwebtoken";
import {config} from "../config";
import {AuthRequest,authMiddleware} from "../middleware/auth";
import {AffiliatePortalScope,AffiliatePortalDrafts,portalDb,scopeProfile,publicProfile,publicBrand,loginCandidate,resolveReferral,PortalError,PortalStore} from "../services/nativeAffiliatePortal";

const fail=(res:Response,e:unknown)=>res.status(e instanceof PortalError?e.status:503).json({error:e instanceof PortalError?e.code:"portal_unavailable"});
const noStore=(req:Request,res:Response,next:()=>void)=>{res.setHeader("Cache-Control","no-store, private");next();};
const emptyHash="$2b$12$hAc5XsSgNVAlvUGcpLe9heQHjLvG13O0yZbB5LiBP9N/wZVJ7Euy6";
export function createAffiliatePortalPublicRouter(db:PortalStore=portalDb){
 const router=Router();router.use(noStore);
 router.get("/brand",async(req,res)=>{try{return res.json(await publicBrand(db,req.query.slug))}catch(e){return fail(res,e)}});
 router.get("/referral",async(req,res)=>{try{return res.json(await resolveReferral(db,req.query.code))}catch(e){return fail(res,e)}});
 router.post("/login",async(req,res)=>{
  try{
   const {slug,email,password}=req.body||{};
   if(typeof password!=="string"||password.length<1||password.length>256)throw new PortalError(401,"invalid_credentials");
   const candidate=await loginCandidate(db,slug,typeof email==="string"?email.trim():email);
   const valid=await bcrypt.compare(password,candidate?.password_hash||emptyHash);
   if(!candidate||!valid)throw new PortalError(401,"invalid_credentials");
   const token=jwt.sign({userId:candidate.affiliate_user_id,role:"affiliate",account_kind:"affiliate",credential_type:"afiliado",owner_user_id:candidate.owner_user_id,brand_id:candidate.brand_id,credential_id:candidate.credential_id},config.jwtSecret,{expiresIn:config.jwtExpiresIn as any});
   return res.json({...publicProfile(candidate),token});
  }catch(e){return fail(res,e)}
 });
 return router;
}
export function createAffiliatePortalResolver(db:PortalStore=portalDb){
 return async(req:Request,res:Response):Promise<AffiliatePortalScope|null>=>{
  res.setHeader("Cache-Control","no-store, private");
  try{
   const user=(req as AuthRequest).user;
   if(!user||user.role!=="affiliate"||user.credential_type!=="afiliado"||user.account_kind!=="affiliate"){
    res.status(403).json({error:"affiliate_credential_required"});return null;
   }
   const s:AffiliatePortalScope={ownerUserId:String(user.owner_user_id||""),brandId:String(user.brand_id||""),affiliateUserId:String(user.userId||""),credentialId:String(user.credential_id||"")};
   if(req.headers["x-brand-id"]!==s.brandId||!await scopeProfile(db,s)){
     res.status(403).json({error:"affiliate_scope_required"});return null;
   }
   return s;
  }catch(e){fail(res,e);return null;}
 }
}
export function createAffiliatePortalSessionRouter(db:PortalStore=portalDb){
 const router=Router(),resolve=createAffiliatePortalResolver(db),drafts=new AffiliatePortalDrafts(db);
 router.use(noStore);
 router.get("/native-session",authMiddleware,async(req,res)=>{
  const s=await resolve(req,res);if(!s)return;
  try{const r=await scopeProfile(db,s);if(!r)throw new PortalError(403,"affiliate_scope_required");return res.json(publicProfile(r));}catch(e){return fail(res,e)}
 });
 router.get("/native-drafts",authMiddleware,async(req,res)=>{
  const s=await resolve(req,res);if(!s)return;
  try{return res.json(await drafts.list(s,req.query.kind))}catch(e){return fail(res,e)}
 });
 router.get("/native-drafts/receipt/:operationId",authMiddleware,async(req,res)=>{
  const s=await resolve(req,res);if(!s)return;
  try{return res.json(await drafts.receipt(s,req.params.operationId))}catch(e){return fail(res,e)}
 });
 router.post("/native-drafts",authMiddleware,async(req,res)=>{
  const s=await resolve(req,res);if(!s)return;
  try{return res.json(await drafts.save(s,req.body))}catch(e){return fail(res,e)}
 });
 return router;
}
