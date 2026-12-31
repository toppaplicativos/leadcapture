import { Router,Response } from "express";
import { authMiddleware } from "../middleware/auth";
import { BrandRequest,requireBrandContext } from "../middleware/brandContext";
import { requireModuleAndPlan } from "../middleware/planGuard";
import { assertInstanceLimit } from "../services/planEntitlements";
import { getPlatformTools } from "../services/platformTools";
import { resolveInstanceAuthScope } from "../services/instanceOwnership";
import { logger } from "../utils/logger";
import { NativeConnectionsStore,NativeConnectionError,ConnectionManager,ConnectionScope,parseConnectionCreate,parsePairingPhone,presentConnection,safeQr,assertConnectionAction } from "../services/nativeConnections";

const router=Router(),store=new NativeConnectionsStore();
router.use(authMiddleware,requireBrandContext,requireModuleAndPlan("whatsapp"));
function scope(req:BrandRequest):ConnectionScope {
  const actor=resolveInstanceAuthScope(req),brand=String(req.brandId||"");
  if(!actor||actor.isAffiliate||!brand||req.headers["x-brand-id"]!==brand)throw new NativeConnectionError("brand_scope_required",403);
  return {userId:actor.ownerUserId,brandId:brand};
}
function manager(req:BrandRequest):ConnectionManager {
  const m=req.app.get("instanceManager");
  if(!m)throw new NativeConnectionError("connection_service_unavailable",503);
  return m;
}
function endpoint(fn:(req:BrandRequest,res:Response,s:ConnectionScope)=>Promise<any>){
  return async(req:BrandRequest,res:Response)=>{
    res.setHeader("Cache-Control","no-store");
    try {
      const s=scope(req),tools=await getPlatformTools();
      if(tools.maintenance_mode||tools.modules.whatsapp!==true)throw new NativeConnectionError("module_unavailable",403);
      return await fn(req,res,s);
    }catch(e:any){
      if(e instanceof NativeConnectionError)return res.status(e.status).json({error:e.code});
      if(e?.code==="plan_instance_limit")return res.status(403).json({error:"plan_instance_limit"});
      // Do not log provider errors: pairing details and credentials are sensitive.
      logger.warn("Native connection operation unavailable");
      return res.status(500).json({error:"connection_unavailable"});
    }
  };
}
router.get("/",endpoint(async(req,res,s)=>{
  const m=manager(req),rows=await store.list(s);
  res.json({success:true,brand_id:s.brandId,instances:rows.map(row=>presentConnection(row,m,s.userId,s.brandId))});
}));
router.post("/",endpoint(async(req,res,s)=>{
  const m=manager(req),input=parseConnectionCreate(req.body);
  const row=await store.create(s,input,()=>assertInstanceLimit(s.userId));
  res.json({success:true,brand_id:s.brandId,instance:presentConnection(row,m,s.userId,s.brandId)});
}));
router.get("/:id/qr",endpoint(async(req,res,s)=>{
  const id=String(req.params.id),row=await store.owned(s,id),m=manager(req),instance=presentConnection(row,m,s.userId,s.brandId);
  res.json({success:true,brand_id:s.brandId,instance,qr:instance.status==="qr_ready"?safeQr(m.getInstanceQR(id,s.userId)):null});
}));
router.post("/:id/connect",endpoint(async(req,res,s)=>{
  if(req.body?.confirm!==true)throw new NativeConnectionError("confirmation_required");
  const id=String(req.params.id),m=manager(req);
  const result=await store.action(s,id,async row=>{
    const current=assertConnectionAction(row,m,s.userId,s.brandId,"connect");
    // Reuse an in-progress QR/socket flow, never log out then reconnect.
    if(current.status==="disconnected"||current.status==="error"){
      await m.prepareNativeConnection(id,s.userId,s.brandId);
      await m.connectInstance(id);
    }
    const instance=presentConnection(await store.owned(s,id),m,s.userId,s.brandId);
    return {instance,qr:instance.status==="qr_ready"?safeQr(m.getInstanceQR(id,s.userId)):null};
  });
  res.json({success:true,brand_id:s.brandId,...result});
}));
router.post("/:id/pairing-code",endpoint(async(req,res,s)=>{
  if(req.body?.confirm!==true)throw new NativeConnectionError("confirmation_required");
  const phone=parsePairingPhone(req.body?.phoneNumber),id=String(req.params.id),m=manager(req);
  if(m.normalizePairingPhoneNumber(phone)!==phone)throw new NativeConnectionError("invalid_phone");
  const result=await store.action(s,id,async row=>{
    assertConnectionAction(row,m,s.userId,s.brandId,"pairing");
    await m.prepareNativeConnection(id,s.userId,s.brandId);
    const pairing=await m.connectWithPairingCode(id,phone);
    // Code is returned once and never saved by the native layer.
    const code=String(pairing?.code||"").toUpperCase().replace(/-/g,"");
    if(!/^[A-Z0-9]{8}$/.test(code))throw new NativeConnectionError("pairing_unavailable",409);
    return {instance:presentConnection(await store.owned(s,id),m,s.userId,s.brandId),code};
  });
  res.json({success:true,brand_id:s.brandId,...result});
}));
router.post("/:id/disconnect",endpoint(async(req,res,s)=>{
  if(req.body?.confirm!==true)throw new NativeConnectionError("confirmation_required");
  const id=String(req.params.id),m=manager(req);
  const instance=await store.action(s,id,async row=>{
    assertConnectionAction(row,m,s.userId,s.brandId,"disconnect");
    const result=await m.disconnectNativeConnection(id,s.userId,s.brandId);
    const next=presentConnection(await store.owned(s,id),m,s.userId,s.brandId);
    if(!result.localStopped||next.status!=="disconnected")throw new NativeConnectionError("disconnect_unconfirmed",409);
    return {...next,localStopped:true,remoteLogoutConfirmed:result.remoteLogoutConfirmed};
  });
  res.json({success:true,brand_id:s.brandId,instance});
}));
export default router;
