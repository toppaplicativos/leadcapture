import {Router} from "express";
import Stripe from "stripe";
import {NativeSignupTest,SignupTestError,SignupTestProvider} from "../services/nativeSignupTest";
import {getPublicPlatformStatus} from "../services/platformTools";
const router=Router();
function config(){
 if(process.env.NATIVE_SIGNUP_TEST_ENABLED!=="true"||process.env.NATIVE_SIGNUP_TEST_ACK!=="isolated-checkout")return null;
 const key=process.env.NATIVE_SIGNUP_STRIPE_TEST_KEY||"";
 if(!/^(sk|rk)_test_[A-Za-z0-9]+$/.test(key))return null;
 let origin:URL,prices:Record<string,string>;
 try{origin=new URL(process.env.NATIVE_SIGNUP_TEST_RETURN_ORIGIN||"");prices=JSON.parse(process.env.NATIVE_SIGNUP_TEST_PRICE_MAP||"{}");}catch{return null;}
 if(origin.protocol!=="https:"||origin.username||origin.password||origin.pathname!=="/"||origin.search||origin.hash||/(^|\.)leadcapture\.online$/i.test(origin.hostname)||!prices||typeof prices!=="object"||Array.isArray(prices))return null;
 return {key,origin,prices};
}
async function service(){
 const c=config();if(!c)throw new SignupTestError("signup_test_disabled",403);
 const platform=await getPublicPlatformStatus();
 if(platform.maintenance_mode||platform.signup_enabled!==true||platform.public_signup!==true)throw new SignupTestError("signup_disabled",403);
 const stripe=new Stripe(c.key,{maxNetworkRetries:0,timeout:12000});
 const provider:SignupTestProvider={
  async create(plan,operation,email){
   const pid=c.prices[plan.slug];if(typeof pid!=="string"||!/^price_[A-Za-z0-9]+$/.test(pid))throw Error("test_price_missing");
   const price=await stripe.prices.retrieve(pid);
   const interval=({monthly:"month",month:"month",yearly:"year",year:"year",annual:"year",weekly:"week",week:"week"} as Record<string,string>)[plan.interval];
   if(price.livemode||!price.active||price.currency!=="brl"||price.unit_amount!==plan.price_cents||plan.billing_type==="subscription"&&(!interval||price.recurring?.interval!==interval||price.recurring.interval_count!==1)||plan.billing_type!=="subscription"&&price.recurring)throw Error("test_price_mismatch");
   const session=await stripe.checkout.sessions.create({mode:plan.billing_type==="subscription"?"subscription":"payment",customer_email:email,line_items:[{price:pid,quantity:1}],metadata:{native_signup_operation:operation,mode:"native_test"},success_url:c.origin.origin+"/cadastro/sucesso?session={CHECKOUT_SESSION_ID}",cancel_url:c.origin.origin+"/cadastro?plano="+encodeURIComponent(plan.slug)+"&canceled=1"},{idempotencyKey:"native-signup-test-"+operation});
   if(session.livemode||!session.url)throw Error("test_checkout_unconfirmed");
   return {id:session.id,url:session.url};
  },
  async status(id){const session=await stripe.checkout.sessions.retrieve(id);return {id:session.id,operation:session.metadata?.native_signup_operation||"",payment_status:session.payment_status,livemode:session.livemode};}
 };
 return new NativeSignupTest(provider);
}
router.use((_req,res,next)=>{res.setHeader("Cache-Control","no-store");next();});
router.get("/availability",(_req,res)=>res.json({enabled:!!config(),mode:"test"}));
router.post("/start",async(req,res)=>{try{return res.json(await(await service()).start(req.body));}catch(e){return e instanceof SignupTestError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"checkout_unconfirmed"});}});
router.get("/status/:id",async(req,res)=>{try{return res.json(await(await service()).status(req.params.id));}catch(e){return e instanceof SignupTestError?res.status(e.status).json({error:e.code}):res.status(503).json({error:"checkout_unconfirmed"});}});
export default router;
