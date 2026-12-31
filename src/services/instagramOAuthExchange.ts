import {instagramGraphRoot} from "./metaGraphVersion";
import {InstagramOAuthError,type VerifiedInstagramProfile} from "./instagramOAuthIntent";
const fail=(code:string):never=>{throw new InstagramOAuthError(code);};
function account(v:any):string {
 if(typeof v==="number"&&Number.isSafeInteger(v))v=String(v);
 if(typeof v!=="string"||!/^\d{5,32}$/.test(v))fail("oauth_profile_invalid");
 return v;
}
const str=(v:any,max:number)=>typeof v==="string"?v.slice(0,max):"";
const count=(v:any)=>Number.isSafeInteger(v)&&v>=0&&v<=2147483647?v:0;
const token=(v:any)=>typeof v==="string"&&v.length>0&&v.length<=4096&&!/[\x00-\x20\x7f]/.test(v);
async function trustedJson(resp:Response,code:string){
 if(!resp.ok)fail(code);
 // Limit JSON and preserve numeric IDs exactly on Node versions with a
 // JSON.parse reviver source. Older runtimes fail closed on unsafe IDs.
 const body=await resp.text();if(body.length>128*1024)fail(code);
 let value:any;
 try{
  value=JSON.parse(body,((key:string,v:any,ctx?:{source?:string})=>{
   if((key==="user_id"||key==="id")&&typeof v==="number"&&!Number.isSafeInteger(v))return ctx?.source??null;
   return v;
  }) as any);
 }catch{fail(code);}
 if(!value||typeof value!=="object"||Array.isArray(value)||value.error||value.error_type||value.error_message)fail(code);
 return value;
}
export async function exchangeInstagramOAuth(input:{appId:string;appSecret:string;redirectUri:string;code:string},request:typeof fetch=fetch):Promise<VerifiedInstagramProfile>{
 if(typeof input.code!=="string"||!input.code||input.code.length>4096||/[\x00-\x20\x7f]/.test(input.code))fail("oauth_code_invalid");
 const short=await trustedJson(await request("https://api.instagram.com/oauth/access_token",{
  method:"POST",headers:{"Content-Type":"application/x-www-form-urlencoded"},body:new URLSearchParams({client_id:input.appId,client_secret:input.appSecret,grant_type:"authorization_code",redirect_uri:input.redirectUri,code:input.code}),redirect:"error",signal:AbortSignal.timeout(12000)
 }),"oauth_exchange_failed");
 if(!token(short.access_token))fail("oauth_exchange_failed");
 const shortId=account(short.user_id);
 const exchange=new URL("https://graph.instagram.com/access_token");exchange.search=new URLSearchParams({grant_type:"ig_exchange_token",client_secret:input.appSecret,access_token:short.access_token}).toString();
 const long=await trustedJson(await request(exchange,{redirect:"error",signal:AbortSignal.timeout(12000)}),"oauth_long_token_failed");
 if(!token(long.access_token)||!Number.isSafeInteger(long.expires_in)||long.expires_in<60||long.expires_in>7776000)fail("oauth_long_token_failed");
 const url=new URL(instagramGraphRoot()+"/me");url.searchParams.set("fields","user_id,username,name,profile_picture_url,followers_count,follows_count,media_count,biography,website");
 const p=await trustedJson(await request(url,{headers:{Authorization:"Bearer "+long.access_token},redirect:"error",signal:AbortSignal.timeout(12000)}),"oauth_profile_failed");
 const profileId=account(p.user_id);
 if(profileId!==shortId||typeof p.username!=="string"||!/^[A-Za-z0-9_.]{1,30}$/.test(p.username))fail("oauth_profile_invalid");
 const picture=str(p.profile_picture_url,2048);
 return {accountId:profileId,username:p.username,name:str(p.name,255),picture:picture.startsWith("https://")?picture:"",followers:count(p.followers_count),follows:count(p.follows_count),media:count(p.media_count),biography:str(p.biography,2000),website:str(p.website,500),accessToken:long.access_token,expiresIn:long.expires_in};
}
