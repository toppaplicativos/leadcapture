// Fixed public postal endpoints. Neither provider is authoritative for house
// number, route distance or building position. No geocoding/paid fallback.
export type PostalProvider = "brasilapi" | "viacep";
export type PostalReference = {cep:string;city:string;state:string;street:string;district:string};
export type PostalResult =
 | {status:"found";reference:PostalReference}
 | {status:"not_found"|"unavailable";reference:null};
export type PostalLookup = (provider:PostalProvider,cep:string)=>Promise<PostalResult>;
const states=new Set("AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PE PI RJ RN RS RO RR SC SP SE TO".split(" "));
const unavailable:PostalResult={status:"unavailable",reference:null};
const notFound:PostalResult={status:"not_found",reference:null};
function safe(v:unknown,max:number,required=false):string|null{
 if(typeof v!=="string")return required?null:"";
 const result=v.trim();
 return result.length>max||/[\x00-\x1f\x7f]/.test(result)||required&&!result?null:result;
}
export function parsePostal(provider:PostalProvider,cep:string,raw:any):PostalResult{
 if(!/^\d{8}$/.test(cep)||!raw||typeof raw!=="object"||Array.isArray(raw))return unavailable;
 if(provider==="viacep"&&(raw.erro===true||raw.erro==="true"))return notFound;
 const returned=typeof raw.cep==="string"?raw.cep.replace("-",""):"";
 if(returned!==cep)return unavailable;
 const city=safe(provider==="brasilapi"?raw.city:raw.localidade,100,true);
 const state=safe(provider==="brasilapi"?raw.state:raw.uf,2,true);
 const street=safe(provider==="brasilapi"?raw.street:raw.logradouro,140);
 const district=safe(provider==="brasilapi"?raw.neighborhood:raw.bairro,100);
 if(!city||!state||!states.has(state)||street===null||district===null)return unavailable;
 return {status:"found",reference:{cep,city,state,street,district}};
}
export async function fetchPostal(provider:PostalProvider,cep:string,fetcher=fetch):Promise<PostalResult>{
 if(!/^\d{8}$/.test(cep)||!(provider==="brasilapi"||provider==="viacep"))return unavailable;
 try{
  const r=await fetcher(provider==="brasilapi"?"https://brasilapi.com.br/api/cep/v2/"+cep:"https://viacep.com.br/ws/"+cep+"/json/",{
   method:"GET",redirect:"error",signal:AbortSignal.timeout(6000),headers:{Accept:"application/json"}});
  // BrasilAPI v2 404 indicates no result. 400/429/5xx are not proof of absence.
  if(r.status===404&&provider==="brasilapi")return notFound;
  if(!r.ok||!r.body)return unavailable;
  const reader=r.body.getReader();let size=0,body="";
  const decoder=new TextDecoder();try{for(;;){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>16384){await reader.cancel();return unavailable;}body+=decoder.decode(value,{stream:true});}body+=decoder.decode();}finally{reader.releaseLock();}
  return parsePostal(provider,cep,JSON.parse(body));
 }catch{return unavailable;}
}
const normalized=(v:string)=>v.normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase().replace(/[^a-z0-9]+/g," ").trim();
export function comparePostal(reference:PostalReference,address:Record<string,string>):"matched"|"partial"|"mismatch"{
 if(reference.cep!==address.cep||normalized(reference.city)!==normalized(address.city)||reference.state!==address.state)return "mismatch";
 for(const k of ["street","district"] as const){if(reference[k]&&normalized(reference[k])!==normalized(address[k]))return "mismatch";}
 return reference.street&&reference.district?"matched":"partial";
}
