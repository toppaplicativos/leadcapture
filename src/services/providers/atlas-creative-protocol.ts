// Strict server-only interface to the documented Atlas quote and prediction protocol.
// Deliberately no generate/charge method and no production route. A paid executor
// must persist its budget and single submission attempt before adding that method.
import {createHash} from "crypto";
const root="https://api.atlascloud.ai";
const idPattern=/^[A-Za-z0-9._:-]{1,128}$/;
const validId=(v:unknown):v is string=>typeof v==="string"&&idPattern.test(v)&&v!=="."&&v!=="..";
type Credential={provider:"atlas";account_id:"__global__";source:"database";key:string};
type Transport=typeof fetch;
type Price={state:"confirmed";microusd:number;request_hash:string}|{state:"unknown";reason:string};
const unknown=(reason:string):Price=>({state:"unknown",reason});
const hash=(s:string)=>createHash("sha256").update(s).digest("hex");
function micros(v:unknown):number|null{
 if(typeof v!=="number"&&typeof v!=="string")return null;
 const s=String(v);if(!/^(0|[1-9][0-9]{0,5})(\.[0-9]{1,6})?$/.test(s))return null;
 const [whole,fraction=""]=s.split(".");
 const n=Number(whole)*1000000+Number(fraction.padEnd(6,"0"));
 return Number.isSafeInteger(n)?n:null;
}
function stable(value:any):string{
 if(value===null||typeof value==="boolean"||typeof value==="string"||typeof value==="number"&&Number.isFinite(value))return JSON.stringify(value);
 if(Array.isArray(value))return "["+value.map(stable).join(",")+"]";
 if(value&&typeof value==="object"&&Object.prototype.toString.call(value)==="[object Object]")return "{"+Object.keys(value).sort().map(k=>JSON.stringify(k)+":"+stable(value[k])).join(",")+"}";
 throw new Error("invalid_atlas_parameters");
}
export function atlasAccepted(payload:any):string|null{
 const id=payload?.data?.id;
 return validId(id)?id:null;
}
export function atlasPrediction(payload:any,expected:string):{state:"waiting"|"failed"|"unknown"|"awaiting_storage";locator?:string}{
 if(!validId(expected)||atlasAccepted(payload)!==expected)return {state:"unknown"};
 const data=payload.data;
 if(["processing","pending","queued"].includes(data.status))return {state:"waiting"};
 if(data.status==="failed")return {state:"failed"};
 if(data.status!=="completed")return {state:"unknown"};
 // "Completed" alone does not establish delivery. One image per approved piece.
 if(!Array.isArray(data.outputs)||data.outputs.length!==1||typeof data.outputs[0]!=="string"||data.outputs[0].length>2048)return {state:"unknown"};
 try{const u=new URL(data.outputs[0]);if(u.protocol!=="https:"||u.username||u.password||u.port||u.hash)return {state:"unknown"};
 // Only pass the locator to a future server-only allowlisted binary storage worker.
 // Never send this object to a client or automatically fetch a provider-supplied URL.
 return {state:"awaiting_storage",locator:u.href};}catch{return {state:"unknown"};}
}
export class AtlasCreativeProtocol{
 constructor(private credential:Credential,private transport:Transport=fetch){
  if(credential.provider!=="atlas"||credential.source!=="database"||credential.account_id!=="__global__"||!/^apikey-[A-Za-z0-9_-]{8,256}$/.test(credential.key))throw new Error("global_atlas_credential_required");
 }
 private async request(path:string,body?:string){
  const r=await this.transport(root+path,{method:body===undefined?"GET":"POST",headers:{Authorization:"Bearer "+this.credential.key,"Content-Type":"application/json",Accept:"application/json","Cache-Control":"no-store"},body,redirect:"error",signal:AbortSignal.timeout(12000)});
  if(!r.ok||!r.body)return null;
  const reader=r.body.getReader();let total=0;const buffers:Uint8Array[]=[];
  try{for(;;){const x=await reader.read();if(x.done)break;total+=x.value.length;if(total>65536){await reader.cancel();return null;}buffers.push(x.value);}return JSON.parse(Buffer.concat(buffers).toString("utf8"));}catch{return null;}finally{reader.releaseLock();}
 }
 async quote(model:string,params:Record<string,unknown>):Promise<Price>{
  // Model ID from exact global algorithm and parameters frozen server-side;
  // no implicit alias, no model fallback and no charge for unknown estimate.
  try{
   if(typeof model!=="string"||!model||model.length>256||params.model!==model||typeof params.prompt!=="string"||!params.prompt.trim())return unknown("model_or_parameters_unconfirmed");
   const body=stable(params);if(Buffer.byteLength(body)>32768)return unknown("request_too_large");
   const r=await this.request("/api/v1/model/calculate",body);
   const n=micros(r?.data?.price);
   if(n===null||r?.data?.estimated===true||(r?.data?.estimated!==undefined&&r?.data?.estimated!==false))return unknown("price_unconfirmed");
   return {state:"confirmed",microusd:n,request_hash:hash(body)};
  }catch{return unknown("quote_unavailable");}
 }
 async poll(predictionId:string){
  if(!validId(predictionId))return {state:"unknown"} as const;
  try{return atlasPrediction(await this.request("/api/v1/model/prediction/"+encodeURIComponent(predictionId)),predictionId);}catch{return {state:"unknown"} as const;}
 }
}
