import {Router} from "express";
import {NativeStoreSettings} from "../services/nativeStoreSettings";
const router=Router(),service=new NativeStoreSettings();
router.get("/:id",async(req,res)=>{
 res.setHeader("Cache-Control","no-store");res.setHeader("X-Content-Type-Options","nosniff");
 try{const asset=await service.publicAsset(String(req.params.id));return res.type("webp").send(Buffer.from(asset.bytes));}
 catch{return res.status(404).end();}
});
export default router;
