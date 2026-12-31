import {Router} from "express";
import {NativeBrandOnboarding,OnboardingError} from "../services/nativeBrandOnboarding";
const router=Router(),service=new NativeBrandOnboarding();
router.get("/availability",(_req,res)=>{res.setHeader("Cache-Control","no-store");return res.json({enabled:process.env.NATIVE_BRAND_ONBOARDING_ENABLED==="true"});});
router.post("/",async(req,res)=>{
 res.setHeader("Cache-Control","no-store");
 try{return res.status(201).json(await service.submit(req.body));}
 catch(e){return e instanceof OnboardingError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"intake_unavailable"});}
});
router.post("/receipt",async(req,res)=>{res.setHeader("Cache-Control","no-store");try{return res.json(await service.receipt(req.body));}catch(e){return e instanceof OnboardingError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"intake_unavailable"});}});
export default router;
