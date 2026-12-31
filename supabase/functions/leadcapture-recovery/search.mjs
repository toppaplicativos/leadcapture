// Read-only CRM search payload. Shared by both ingress layers so neither
// forwards a URL query nor accepts a broader filter or oversized stream.
const FILTERS=new Set(['page','limit','search','status','category','city','tags','source','state','minRating','hasWhatsapp']);
const MAX_BYTES=8192;
export function isSearchJson(request){
 return /^application\/json(?:\s*;\s*charset=utf-8)?$/i.test(request.headers.get('content-type')??'');
}
export async function readSearchFilters(request){
 if(!isSearchJson(request))return null;
 const n=request.headers.get('content-length');
 if(n!==null&&(!/^\d+$/.test(n)||Number(n)>MAX_BYTES))return null;
 const reader=request.body?.getReader();if(!reader)return null;
 let size=0;const parts=[];
 try{
  while(true){
   const {done,value}=await reader.read();if(done)break;
   size+=value.byteLength;if(size>MAX_BYTES){await reader.cancel();return null;}parts.push(value);
  }
  const bytes=new Uint8Array(size);let i=0;
  for(const p of parts){bytes.set(p,i);i+=p.byteLength;}
  const data=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(bytes));
  if(!data||typeof data!=='object'||Array.isArray(data))return null;
  for(const [key,value] of Object.entries(data)){
   if(!FILTERS.has(key)||typeof value!=='string'||value.length>500||/[\u0000-\u001f\u007f]/.test(value))return null;
   if(key==='page'&&(!/^\d{1,5}$/.test(value)||Number(value)<1||Number(value)>10000))return null;
   if(key==='limit'&&value!=='50')return null;
   if(key==='minRating'&&!/^(?:[0-4](?:\.\d+)?|5(?:\.0+)?)$/.test(value))return null;
   if(key==='hasWhatsapp'&&!['true','false'].includes(value))return null;
  }
  if(!Object.hasOwn(data,'page')||!Object.hasOwn(data,'limit'))return null;
  // Preserve the old total encoded filter limit without constructing a URL.
  if(new URLSearchParams(data).toString().length>2047)return null;
  return data;
 }catch{return null;}
 finally{reader.releaseLock();}
}
