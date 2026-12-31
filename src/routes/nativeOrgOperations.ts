import {Router,Response} from "express";
import {authMiddleware} from "../middleware/auth";
import {BrandRequest,requireBrandContext} from "../middleware/brandContext";
import {isPlatformPrincipal} from "../config/identity";
import {resolveInstanceAuthScope} from "../services/instanceOwnership";
import {getEntitlements} from "../services/planEntitlements";
import {permissionsService} from "../services/permissions";
import {NativeOrgOperations,OrgOperationsError,OrgScope,AccessArea,MobTab} from "../services/nativeOrgOperations";
const router=Router(), ops=new NativeOrgOperations();
router.use((_req,res,next)=>{res.setHeader("Cache-Control","no-store");next();},authMiddleware,requireBrandContext);
function endpoint(fn:(req:BrandRequest,s:OrgScope)=>Promise<any>,catalog=false){
 return async(req:BrandRequest,res:Response)=>{try{
  const a=resolveInstanceAuthScope(req), brand=String(req.brandId||"");
  const credential=String(req.user?.credential_type||"").trim().toLowerCase();
  if(!a||a.isAffiliate||req.user?.radar_only===true||!brand||req.headers["x-brand-id"]!==brand||isPlatformPrincipal(req.user||{})||["estoque","courier","afiliado"].includes(credential))return res.status(403).json({error:"brand_scope_required"});
  const e=await getEntitlements(a.ownerUserId,brand);if(!e.brand.active||e.maintenance_mode||(catalog&&e.modules.catalog!==true))return res.status(403).json({error:"module_unavailable"});
  // The service independently verifies actual brand ownership; non-owner
  // staff cannot operate these privileged owner dashboards even with a guessed header.
  const data=await fn(req,{userId:a.ownerUserId,brandId:brand});
  return res.json({success:true,brand_id:brand,...data});
 }catch(e){if(e instanceof OrgOperationsError)return res.status(e.status).json({error:e.code});return res.status(503).json({error:"operations_unavailable"});}};
}
const numeric=(v:unknown,d:number)=>v===undefined?d:typeof v==="string"&&/^[0-9]{1,4}$/.test(v)?Number(v):NaN;
router.get("/administrative",endpoint((r,s)=>ops.access(s,"administrative",numeric(r.query.page,1))));
router.get("/stock",endpoint((r,s)=>ops.access(s,"stock",numeric(r.query.page,1)),true));
router.get("/mob/:tab",endpoint((r,s)=>ops.mob(s,r.params.tab as MobTab,numeric(r.query.page,1),numeric(r.query.days,14))));
router.patch("/mob-settings",endpoint(async(r,s)=>({result:await ops.updateSettings(s,r.body)})));
router.post("/mob-quote",endpoint(async(r,s)=>{
 if(!r.body||Object.keys(r.body).some(k=>!["distance_km","products_total"].includes(k)))throw new OrgOperationsError("invalid_quote_inputs");
 return {quote:await ops.quote(s,r.body.distance_km,r.body.products_total)};
}));
for(const area of ["administrative","stock"] as AccessArea[])router.patch("/"+area+"/:id",endpoint(async(r,s)=>{
 const result=await ops.updateAccess(s,area,r.params.id,r.body);
 if(area==="administrative")permissionsService.invalidateUserCache(String(r.params.id),s.brandId);
 return {result};
},area==="stock"));
export default router;
