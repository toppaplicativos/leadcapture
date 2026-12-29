import {createHmac,timingSafeEqual} from "crypto";

/** Stripe hosted Checkout, deliberately TEST-mode-only. No production adapter. */
export type GatewayIntentIdentity = {
 id:string;order_id:string;store_id:string;user_id:string;brand_id:string;
 provider_account:string;amount_cents:number;currency:string;method:string;
 expires_at:string|Date;return_url:string;
};
export type GatewaySnapshot = Record<string,any>;
export interface NativeTestGateway {
 configuredAccount():string|null;
 returnOrigin():string|null;
 create(intent:GatewayIntentIdentity):Promise<GatewaySnapshot>;
 retrieve(intent:GatewayIntentIdentity,sessionId:string):Promise<GatewaySnapshot>;
 expire(intent:GatewayIntentIdentity,sessionId:string):Promise<void>;
}
export class GatewayError extends Error{
 constructor(public code:string){super(code);}
}
const reject=(code:string):never=>{throw new GatewayError(code);};
export const validTestSessionId=(v:unknown):v is string=>typeof v==="string"&&/^cs_test_[A-Za-z0-9]{10,256}$/.test(v);
export function hostedTestUrl(v:unknown,sessionId:string):string|null{
 if(typeof v!=="string"||v.length>3000||!validTestSessionId(sessionId))return null;
 try{
  const u=new URL(v);
  if(u.origin!=="https://checkout.stripe.com"||u.username||u.password||!["/c/pay/"+sessionId,"/pay/"+sessionId].includes(u.pathname))return null;
  return u.toString();
 }catch{return null;}
}
export function gatewayMetadata(i:GatewayIntentIdentity){
 return {leadcapture_intent:i.id,leadcapture_order:i.order_id,leadcapture_store:i.store_id};
}
function matchesMetadata(v:any,i:GatewayIntentIdentity){
 return v&&Object.entries(gatewayMetadata(i)).every(([k,x])=>v[k]===x);
}
export function verifiedGatewayState(i:GatewayIntentIdentity,raw:GatewaySnapshot){
 const expiry=Math.floor(new Date(i.expires_at).getTime()/1000);
 if(!raw||raw.object!=="checkout.session"||!validTestSessionId(raw.id)||raw.livemode!==false||raw.mode!=="payment"||
    raw.currency!=="brl"||raw.amount_total!==i.amount_cents||raw.expires_at!==expiry||raw.client_reference_id!==i.id||raw.success_url!==i.return_url||raw.cancel_url!==i.return_url||
    !matchesMetadata(raw.metadata,i)||!Array.isArray(raw.payment_method_types)||raw.payment_method_types.length!==1||raw.payment_method_types[0]!=="card")
  reject("gateway_snapshot_mismatch");
 const url=hostedTestUrl(raw.url,raw.id);
 if(raw.status==="open"&&raw.payment_status==="unpaid"){
  if(!url)reject("gateway_snapshot_mismatch");
  return {state:"open" as const,sessionId:raw.id,url,paymentId:null};
 }
 if(raw.status==="complete"&&raw.payment_status==="paid"){
  const p=raw.payment_intent;
  if(!p||typeof p!=="object"||p.object!=="payment_intent"||typeof p.id!=="string"||!/^pi_[A-Za-z0-9]{6,256}$/.test(p.id)||
     p.livemode!==false||p.status!=="succeeded"||p.currency!=="brl"||p.amount!==i.amount_cents||p.amount_received!==i.amount_cents||!matchesMetadata(p.metadata,i))
   reject("gateway_payment_unconfirmed");
  return {state:"paid_test" as const,sessionId:raw.id,url:null,paymentId:p.id as string};
 }
 if(raw.status==="expired"&&raw.payment_status==="unpaid"){
  // A pending or ambiguous PaymentIntent is deliberately not proof of expiry.
  const p=raw.payment_intent;
  if(p!=null&&(!p||typeof p!=="object"||p.livemode!==false||p.status!=="canceled"||p.amount_received!==0||!matchesMetadata(p.metadata,i)))
   reject("gateway_payment_unconfirmed");
  return {state:"expired" as const,sessionId:raw.id,url:null,paymentId:null};
 }
 return reject("gateway_payment_unconfirmed");
}
export class StripeTestGateway implements NativeTestGateway {
 constructor(private readonly fetcher=fetch){}
 configuredAccount(){
  const key=process.env.NATIVE_STRIPE_TEST_KEY??"",acct=process.env.NATIVE_STRIPE_TEST_ACCOUNT??"";
  if(process.env.NATIVE_CHECKOUT_GATEWAY_TEST_ENABLED!=="true"||process.env.NATIVE_CHECKOUT_TEST_DB_ACK!=="isolated-test-database"||!/^sk_test_[A-Za-z0-9_]{16,}$/.test(key)||!/^acct_[A-Za-z0-9]+$/.test(acct))return null;
  return acct;
 }
 returnOrigin(){
  const origin=process.env.NATIVE_GATEWAY_TEST_RETURN_ORIGIN??"";
  try{const u=new URL(origin);return u.protocol==="https:"&&!u.username&&!u.password&&!u.search&&!u.hash&&u.pathname==="/"?u.origin:null;}catch{return null;}
 }
 private async call(path:string,method:"GET"|"POST",body?:URLSearchParams,idempotency?:string){
  if(!this.configuredAccount())reject("gateway_disabled");
  const headers:Record<string,string>={Authorization:"Bearer "+process.env.NATIVE_STRIPE_TEST_KEY!,Accept:"application/json"};
  if(body)headers["Content-Type"]="application/x-www-form-urlencoded";
  if(idempotency)headers["Idempotency-Key"]=idempotency;
  // Fixed Stripe API hostname; no redirects, no automatic provider fallback.
  let r:Response;
  try{r=await this.fetcher("https://api.stripe.com"+path,{method,headers,body,redirect:"error",signal:AbortSignal.timeout(12000)});}
  catch{return reject("gateway_unavailable");}
  if(!r.ok)reject("gateway_unavailable");
  try{const raw=await r.json();if(!raw||typeof raw!=="object")reject("gateway_unavailable");return raw as GatewaySnapshot;}
  catch{return reject("gateway_unavailable");}
 }
 private async account(i:GatewayIntentIdentity){
  if(this.configuredAccount()!==i.provider_account)reject("gateway_account_mismatch");
  const acct=await this.call("/v1/account","GET");
  if(acct.id!==i.provider_account||acct.object!=="account")reject("gateway_account_mismatch");
 }
 async create(i:GatewayIntentIdentity){
  await this.account(i);
  const origin=this.returnOrigin();
  if(!origin||new URL(i.return_url).origin!==origin)reject("gateway_return_mismatch");
  const body=new URLSearchParams({
   mode:"payment",success_url:i.return_url,cancel_url:i.return_url,
   client_reference_id:i.id,expires_at:String(Math.floor(new Date(i.expires_at).getTime()/1000)),
   "payment_method_types[0]":"card","line_items[0][price_data][currency]":"brl",
   "line_items[0][price_data][unit_amount]":String(i.amount_cents),
   "line_items[0][price_data][product_data][name]":"LeadCapture — pedido de teste",
   "line_items[0][quantity]":"1","automatic_tax[enabled]":"false","adaptive_pricing[enabled]":"false",
   allow_promotion_codes:"false",
  });
  for(const [k,v] of Object.entries(gatewayMetadata(i))){
   body.set("metadata["+k+"]",v);body.set("payment_intent_data[metadata]["+k+"]",v);
  }
  return this.call("/v1/checkout/sessions","POST",body,"lc-test-session-"+i.id);
 }
 async retrieve(i:GatewayIntentIdentity,sessionId:string){
  if(!validTestSessionId(sessionId))reject("gateway_snapshot_mismatch");
  await this.account(i);
  return this.call("/v1/checkout/sessions/"+encodeURIComponent(sessionId)+"?expand%5B%5D=payment_intent","GET");
 }
 async expire(i:GatewayIntentIdentity,sessionId:string){
  if(!validTestSessionId(sessionId))reject("gateway_snapshot_mismatch");
  await this.account(i);
  await this.call("/v1/checkout/sessions/"+encodeURIComponent(sessionId)+"/expire","POST",new URLSearchParams(),"lc-test-expire-"+i.id);
 }
}

/** Verify the exact raw request before parsing. Only test events are accepted;
 * the event's monetary fields are never used for fulfillment.
 */
export function verifyGatewayTestWebhook(body:Buffer,signature:unknown,secret:string,now=Date.now()){
 if(!Buffer.isBuffer(body)||body.length===0||body.length>262144||typeof signature!=="string"||signature.length>2048||
    !/^whsec_[A-Za-z0-9]{16,}$/.test(secret))return reject("gateway_webhook_invalid");
 const fields=signature.split(","),timestamps=fields.filter(x=>x.startsWith("t=")).map(x=>x.slice(2));
 const signatures=fields.filter(x=>x.startsWith("v1=")).map(x=>x.slice(3));
 if(timestamps.length!==1||!/^\d{10}$/.test(timestamps[0])||Math.abs(now/1000-Number(timestamps[0]))>300||
   !signatures.length||signatures.length>8)return reject("gateway_webhook_invalid");
 const expected=createHmac("sha256",secret).update(timestamps[0]+".").update(body).digest();
 if(!signatures.some(x=>/^[a-f0-9]{64}$/.test(x)&&timingSafeEqual(Buffer.from(x,"hex"),expected)))return reject("gateway_webhook_invalid");
 let event:any;try{event=JSON.parse(body.toString("utf8"));}catch{return reject("gateway_webhook_invalid");}
 if(event?.object!=="event"||event.livemode!==false||typeof event.id!=="string"||!/^evt_[A-Za-z0-9]{6,256}$/.test(event.id))return reject("gateway_webhook_invalid");
 if(!["checkout.session.completed","checkout.session.expired"].includes(event.type))return null;
 const obj=event.data?.object;
 if(obj?.object!=="checkout.session"||!validTestSessionId(obj.id)||typeof obj.metadata?.leadcapture_intent!=="string")
  return reject("gateway_webhook_invalid");
 return {eventId:event.id as string,sessionId:obj.id as string,intentId:obj.metadata.leadcapture_intent as string,
  account:typeof event.account==="string"?event.account:null};
}
