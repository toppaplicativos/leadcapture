import { NativeCheckout } from "../services/nativeCheckout";
import { getPool } from "../config/database";

/** Bounded one-shot worker. No timer/side effect on import or without explicit flag. */
async function main(){
 if(process.env.NATIVE_CHECKOUT_HOLD_WORKER_ENABLED!=="true"&&process.env.NATIVE_CHECKOUT_GATEWAY_TEST_WORKER_ENABLED!=="true"){
  console.log("Checkout hold worker disabled.");
  return;
 }
 // Operator supplies an isolated QA database URL or separately authorized
 // production configuration. No credentials/fallback database created here.
 if(!process.env.DATABASE_URL&&!process.env.SUPABASE_DB_URL&&!process.env.SUPABASE_DATABASE_URL){
  throw new Error("Explicit database URL required");
 }
 try{
  const service=new NativeCheckout();
  const manual=process.env.NATIVE_CHECKOUT_HOLD_WORKER_ENABLED==="true"?await service.expireDue(10):null;
  const gateway=process.env.NATIVE_CHECKOUT_GATEWAY_TEST_WORKER_ENABLED==="true"?await service.gatewaySweep(10):null;
  console.log(JSON.stringify({manual,gateway})); // counts only, no customer data
  if((manual?.review??0)>0||(gateway?.review??0)>0)process.exitCode=2;
 }finally{await getPool().end();}
}
if(require.main===module){
 void main().catch(()=>{console.error("Checkout expiry worker unavailable.");process.exitCode=1;});
}
