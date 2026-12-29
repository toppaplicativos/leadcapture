import {Router,raw} from "express";
import {NativeCheckout} from "../services/nativeCheckout";
import {OrderOperationError} from "../services/nativeOrderOperations";
const router=Router(),checkout=new NativeCheckout();
// This isolated test webhook is mounted before global JSON parsing. Do not
// route test events through SaaS subscription or legacy payment webhooks.
router.post("/",raw({type:"application/json",limit:"256kb"}),async(req,res)=>{
 res.set("Cache-Control","no-store");
 try{return res.json(await checkout.gatewayWebhook(req.body,req.headers["stripe-signature"]));}
 catch(e){if(e instanceof OrderOperationError)return res.status(e.status).json({received:false,error:e.code});return res.status(503).json({received:false,error:"gateway_webhook_unconfirmed"});}
});
export default router;
