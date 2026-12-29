import { NativeCheckout } from "../services/nativeCheckout";
import { getPool } from "../config/database";

/** Bounded one-shot worker. No timer/side effect on import or without explicit flag. */
async function main(){
 if(process.env.NATIVE_CHECKOUT_HOLD_WORKER_ENABLED!=="true"){
  console.log("Checkout hold worker disabled.");
  return;
 }
 // Operator supplies an isolated QA database URL or separately authorized
 // production configuration. No credentials/fallback database created here.
 if(!process.env.DATABASE_URL&&!process.env.SUPABASE_DB_URL&&!process.env.SUPABASE_DATABASE_URL){
  throw new Error("Explicit database URL required");
 }
 try{
  const result=await new NativeCheckout().expireDue(10);
  console.log(JSON.stringify(result)); // counts only, no customer data
  if(result.review>0)process.exitCode=2;
 }finally{await getPool().end();}
}
if(require.main===module){
 void main().catch(()=>{console.error("Checkout expiry worker unavailable.");process.exitCode=1;});
}
