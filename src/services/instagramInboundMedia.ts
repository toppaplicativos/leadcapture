// Provider attachment types are untrusted; never fetch attachment URLs here.
export function classifyInstagramAttachments(raw:unknown){
 const attachments=Array.isArray(raw)?raw.slice(0,20):[];
 const types=attachments.map(a=>typeof a?.type==="string"?a.type.toLowerCase():"unknown");
 const mention=types.includes("story_mention");
 const share=types.some(t=>["share","ig_post"].includes(t));
 const reel=types.some(t=>["ig_reel","reel"].includes(t));
 let label:string|null=null;
 if(mention)label="Menção no Story";
 else if(share)label="Publicação compartilhada";
 else if(reel)label="Reel compartilhado";
 else if(types.includes("image"))label="Imagem recebida";
 else if(types.includes("video"))label="Vídeo recebido";
 else if(types.includes("audio"))label="Áudio recebido";
 else if(attachments.length)label="Anexo recebido (visualização indisponível)";
 return {mention,share,reel,label,hasAttachment:attachments.length>0};
}
