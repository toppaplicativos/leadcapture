import {createHash} from "crypto";
import {getPool} from "../config/database";
export class SignupTestError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(c:string,s=400):never=>{throw new SignupTestError(c,s)};
const sha=(x:unknown)=>createHash("sha256").update(JSON.stringify(x)).digest("hex");
const id=(v:unknown)=>typeof v==="string"&&/^cs_test_[A-Za-z0-9_]{10,240}$/.test(v);
const checkout=(v:unknown)=>{try{const u=new URL(String(v));return u.protocol==="https:"&&u.hostname==="checkout.stripe.com"&&!u.username&&!u.password&&!u.port&&u.pathname.startsWith("/c/pay/");}catch{return false;}};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
async function rows(db:Db,q:string,a:any[]=[]){const [r]=await db.query<any[]>(q,a);return r;}
export type TestPlan={id:string;slug:string;price_cents:number;billing_type:string;interval:string};
export interface SignupTestProvider {
 create(plan:TestPlan,operation:string,email:string):Promise<{id:string;url:string}>;
 status(id:string):Promise<{id:string;operation:string;payment_status:string;livemode:boolean}>;
}
export class NativeSignupTest{
 constructor(private provider:SignupTestProvider,private pool=getPool,private now=()=>new Date()){}
 async start(raw:any){
  if(process.env.NATIVE_SIGNUP_TEST_ENABLED!=="true"||process.env.NATIVE_SIGNUP_TEST_ACK!=="isolated-checkout")fail("signup_test_disabled",403);
  if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!["operation_id","name","email","brand_name","plan_slug","price_cents","billing_type","confirm_test"].includes(k))||raw.confirm_test!==true)fail("invalid_signup");
  const {operation_id:op,name,email,brand_name:brand,plan_slug:slug,price_cents:price,billing_type:billing}=raw;
  if(typeof op!=="string"||!/^[a-f0-9]{32}$/.test(op)||typeof slug!=="string"||!/^[a-z0-9_-]{1,100}$/.test(slug)||typeof name!=="string"||!name.trim()||name.length>160||typeof brand!=="string"||!brand.trim()||brand.length>160||typeof email!=="string"||email.length>160||!/^[^\s@]+@example\.(invalid|com|org|net)$/.test(email)||!Number.isSafeInteger(price)||price<=0||!["subscription","one_time"].includes(billing))fail("invalid_signup");
  // A test checkout must never transmit a real user's password or create a live user.
  const fingerprint=sha([name.trim(),email.toLowerCase(),brand.trim(),slug,price,billing]);
  let p:TestPlan,old:any;
  const db=await this.pool().getConnection();
  try{
   await db.query("BEGIN");
   const [table]=await rows(db,"SELECT to_regclass('native_signup_test_intents') AS t");if(!table?.t)fail("signup_test_disabled",403);
   const [plan]=await rows(db,"SELECT id,slug,price_cents,billing_type,interval FROM plans WHERE slug=? AND is_active=TRUE FOR SHARE",[slug]);
   if(!plan||Number(plan.price_cents)!==price||plan.billing_type!==billing)fail("quote_changed",409);
   p={id:String(plan.id),slug,price_cents:price,billing_type:billing,interval:String(plan.interval)};
   await db.query("INSERT INTO native_signup_test_intents(operation_id,fingerprint,plan_id,plan_slug,price_cents,billing_type,attempted_at) VALUES(?,?,?,?,?,?,?) ON CONFLICT DO NOTHING",[op,fingerprint,p.id,slug,price,billing,this.now()]);
   [old]=await rows(db,"SELECT * FROM native_signup_test_intents WHERE operation_id=? FOR UPDATE",[op]);
   if(!old||old.fingerprint!==fingerprint||old.plan_id!==p.id)fail("operation_conflict",409);
   if(!old.session_id&&this.now().getTime()-new Date(old.attempted_at).getTime()>3600000)fail("attempt_expired",409);
   await db.query("COMMIT");
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
  if(old.session_id){
   if(!id(old.session_id)||!checkout(old.checkout_url))fail("checkout_unavailable",503);
   return {mode:"test",operation_id:op,checkout_url:old.checkout_url};
  }
  // Same immutable key on ambiguous receipt recovery. Never create a different key automatically.
  let out:{id:string;url:string};try{out=await this.provider.create(p!,op,email);}catch{return fail("checkout_unconfirmed",503);}
  if(!id(out.id)||!checkout(out.url))fail("checkout_unconfirmed",503);
  const persist=await this.pool().getConnection();
  try{await persist.query("BEGIN");
   const [locked]=await rows(persist,"SELECT fingerprint,session_id,checkout_url FROM native_signup_test_intents WHERE operation_id=? FOR UPDATE",[op]);
   if(!locked||locked.fingerprint!==fingerprint||locked.session_id&&(locked.session_id!==out.id||locked.checkout_url!==out.url))fail("checkout_conflict",409);
   if(!locked.session_id)await persist.query("UPDATE native_signup_test_intents SET session_id=?,checkout_url=? WHERE operation_id=?",[out.id,out.url,op]);
   await persist.query("COMMIT");return {mode:"test",operation_id:op,checkout_url:out.url};
  }catch(e){await persist.query("ROLLBACK").catch(()=>{});throw e;}finally{persist.release();}
 }
 async status(sessionId:unknown){
  if(process.env.NATIVE_SIGNUP_TEST_ENABLED!=="true"||process.env.NATIVE_SIGNUP_TEST_ACK!=="isolated-checkout")fail("signup_test_disabled",403);
  if(!id(sessionId))fail("invalid_session");
  const db=await this.pool().getConnection();let op:string;
  try{const [r]=await rows(db,"SELECT operation_id FROM native_signup_test_intents WHERE session_id=?",[sessionId]);if(!r)fail("session_unavailable",404);op=String(r.operation_id);}finally{db.release();}
  let x;try{x=await this.provider.status(String(sessionId));}catch{return fail("checkout_unconfirmed",503);}
  if(x.id!==sessionId||x.operation!==op!||x.livemode!==false)fail("checkout_unconfirmed",503);
  // The isolated test never signs a JWT, provisions an organization, or implies a live account.
  return {mode:"test",paid:x.payment_status==="paid",ready:false};
 }
}
