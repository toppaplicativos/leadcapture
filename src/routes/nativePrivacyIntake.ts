import {Router,Response} from "express";
import {AuthRequest,authMiddleware} from "../middleware/auth";
import {isPlatformPrincipal} from "../config/identity";
import {NativePrivacyIntake} from "../services/nativePrivacyIntake";
import {OrderOperationError} from "../services/nativeOrderOperations";
const router=Router(),store=new NativePrivacyIntake();
router.use((_r,res,next)=>{res.setHeader("Cache-Control","no-store");next();},authMiddleware);
function endpoint(fn:(r:AuthRequest,user:string)=>Promise<any>,admin=false){
 return async(req:AuthRequest,res:Response)=>{try{
  const user=String(req.userId||""),principal=req.user||{};
  if(!user||principal.credential_type||principal.owner_user_id||principal.radar_only===true||admin&&!isPlatformPrincipal(principal)||!admin&&(isPlatformPrincipal(principal)||!["org","admin"].includes(principal.role)||principal.account_kind&&principal.account_kind!=="org"))return res.status(403).json({error:"account_required"});
  const result=await fn(req,user);if(result.outcome==="password_invalid")return res.status(409).json({error:"password_invalid"});if(result.outcome==="rate_limited")return res.status(429).json({error:"password_rate"});
  return res.json({success:true,subject_user_id:user,...result});
 }catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"privacy_intake_unavailable"});}};
}
router.post("/read",endpoint((r,u)=>store.read(u,r.body)));
router.post("/create",endpoint((r,u)=>store.create(u,r.body)));
router.post("/receipt",endpoint((r,u)=>store.receipt(u,r.body)));
router.post("/withdraw",endpoint((r,u)=>store.withdraw(u,r.body)));
router.post("/admin/queue",endpoint((r,u)=>store.queue(u,r.body),true));
router.post("/admin/acknowledge",endpoint((r,u)=>store.acknowledge(u,r.body),true));
export default router;
