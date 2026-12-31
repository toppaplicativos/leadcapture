import {createHash} from "crypto";
import {getPool} from "../config/database";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
type Obj=Record<string,any>;
export class OrgStoreExperienceError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(c:string,s=400):never=>{throw new OrgStoreExperienceError(c,s);};
const ident=(v:any)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,80}$/.test(v);
const revision=(v:any)=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const op=(v:any)=>typeof v==="string"&&/^[a-f0-9]{32}$/.test(v);
const args=(s:Scope)=>[s.userId,s.brandId];
const hash=(v:any)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const obj=(v:any):Obj=>{if(typeof v==="string")try{v=JSON.parse(v)}catch{return {};}return v&&typeof v==="object"&&!Array.isArray(v)?v:{};};
const clip=(v:any,n:number,d="")=>typeof v==="string"?v.trim().slice(0,n):d;
const hex=(v:any,d:string)=>typeof v==="string"&&/^#(?:[a-fA-F0-9]{3}|[a-fA-F0-9]{6}|[a-fA-F0-9]{8})$/.test(v)?v.toUpperCase():d;
const iso=(v:any)=>v!=null&&Number.isFinite(new Date(v).getTime())?new Date(v).toISOString():null;
const choice=(v:any,values:string[],d:string)=>values.includes(v)?v:d;
const boolDefault=(v:any,d=true)=>v===true||v===false?v:d;
const safeUrl=(v:any,max=1000)=>{
 if(typeof v!=="string"||v.length>max)return "";
 const s=v.trim();if(!s)return "";
 // Public-looking references only; never fetched. No credentials or query/hash (avoid signed URLs).
 if(/^\/api\/storefront-native\/public\/brand-assets\/[a-f0-9-]{36}$/.test(s))return s;
 try{const u=new URL(s);return u.protocol==="https:"&&!u.username&&!u.password&&!u.search&&!u.hash&&u.hostname?s:"";}catch{return "";}
};
function keys(v:any,names:string[]){if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).length!==names.length||Object.keys(v).some(k=>!names.includes(k)))fail("invalid_document");}
function text(v:any,n:number,min=0){if(typeof v!=="string"||v.trim().length<min||v.length>n||/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(v))fail("invalid_field");return v.trim();}
function flag(v:any){if(typeof v!=="boolean")fail("invalid_field");return v as boolean;}
function enumV(v:any,opts:string[]){if(typeof v!=="string"||!opts.includes(v))fail("invalid_option");return v as string;}
function color(v:any){if(!hex(v,""))fail("invalid_color");return hex(v,"");}
function url(v:any,max=1000){const s=text(v,max);if(s&&!safeUrl(s,max))fail("invalid_url");return s;}
function timestamp(v:any){
 if(v===null)return null;
 if(typeof v!=="string"||!/^20\d\d-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d{3})?Z$/.test(v))fail("invalid_promo_date");
 const d=iso(v);if(!d||d.slice(0,19)!==v.slice(0,19))fail("invalid_promo_date");return d;
}
const waDefault={shape:"circle",size:"md",color_preset:"whatsapp",bg_color:"#25D366",text_color:"#FFFFFF",border_color:"#25D366",effect:"shadow",content:"icon",label:"Chamar no WhatsApp"};
const waMessage="Olá! Vim pelo catálogo e gostaria de mais informações.";
const pwaDefault={enabled:true,title:"",subtitle:"Peça e acompanhe na tela inicial — mais rápido, sem abrir o navegador.",benefit_1:"Abre mais rápido que pelo navegador",benefit_2:"Atalho fixo na tela inicial do celular",benefit_3:"Receba avisos importantes do pedido",benefit_4:"Experiência de app, com a cara da loja",cta_label:"Instalar app",dismiss_label:"Agora não"};
const boolKeys=["show_best_sellers","show_product_badges","sticky_atc","show_pdp_trust","cart_drawer","cart_upsell","urgency_low_stock"];
const waShapes=["circle","rounded","pill"],waSizes=["sm","md","lg"],waColors=["whatsapp","brand","dark","soft","outline","custom"],waEffects=["none","shadow","pulse","glow"],waContents=["icon","icon_text","text"],waPositions=["bottom-right","bottom-left"],waScopes=["all","home_only","product_only"];
function waLegacy(w:Obj):Obj{
 const old=clip(w.button_style,32),size=choice(w.fab_size,waSizes,"md");
 if(!old)return {size,content:w.fab_show_label===true?"icon_text":"icon"};
 const shell={size,content:w.fab_show_label===false?"icon":"icon_text",shape:w.fab_show_label===false?"circle":"pill"};
 if(old==="pulse")return {...shell,shape:"circle",content:"icon",color_preset:"whatsapp",effect:"pulse"};
 if(old==="gradient")return {...shell,color_preset:"whatsapp",effect:"glow"};
 return {...shell,color_preset:choice(old,waColors,"whatsapp"),effect:"shadow"};
}
function normalized(row:any){
 const settings=obj(row.settings_json),m=obj(settings.marketing),a=obj(m.announcement_bar),t=obj(m.trust_strip),c=obj(m.conversion),w=obj(m.whatsapp),b={...waLegacy(w),...obj(w.button)},cs=obj(m.catalog_share||settings.catalog_share),p=obj(m.pwa_install||settings.pwa_install),d=obj(obj(settings.design).categories_carousel),seo=obj(settings.seo);
 const shape=choice(b.shape,waShapes,waDefault.shape),content=shape==="circle"?"icon":choice(b.content,waContents,waDefault.content);
 const trust=Array.isArray(t.items)?t.items.map((i:any)=>clip(i?.label,48)).filter((s:string)=>s&&!/whatsapp|whats\s*app|atendimento/i.test(s)).slice(0,3):[];
 const limit=Math.trunc(Number(c.best_sellers_limit)||8),best=Math.min(12,Math.max(4,limit));
 return {
  announcement:{enabled:boolDefault(a.enabled),text:clip(a.text,160),link_url:safeUrl(a.link_url),dismissible:boolDefault(a.dismissible)},
  trust:{enabled:boolDefault(t.enabled),items:trust},
  conversion:{...Object.fromEntries(boolKeys.map(k=>[k,boolDefault(c[k])])),best_sellers_title:clip(c.best_sellers_title,60)||"Mais vendidos",best_sellers_limit:best,promo_ends_at:iso(c.promo_ends_at),promo_label:clip(c.promo_label,80)||"Oferta por tempo limitado"},
  whatsapp:{enabled:w.enabled===true,show_fab:boolDefault(w.show_fab),show_in_hero:w.show_in_hero===true,position:choice(w.fab_position,waPositions,"bottom-right"),scope:choice(w.show_on_pages,waScopes,"all"),message:clip(w.prefilled_message,1000)||waMessage,
   button:{shape,size:choice(b.size,waSizes,waDefault.size),color_preset:choice(b.color_preset,waColors,waDefault.color_preset),bg_color:hex(b.bg_color,waDefault.bg_color),text_color:hex(b.text_color,waDefault.text_color),border_color:hex(b.border_color,waDefault.border_color),effect:choice(b.effect,waEffects,waDefault.effect),content,label:clip(b.label,40)||waDefault.label}},
  share:{title:clip(cs.title,120),description:clip(cs.description,160),image_url:safeUrl(cs.image_url||cs.image,2048)},
  pwa:{enabled:boolDefault(p.enabled),title:clip(p.title,80),subtitle:clip(p.subtitle,180)||pwaDefault.subtitle,benefit_1:clip(p.benefit_1,90)||pwaDefault.benefit_1,benefit_2:clip(p.benefit_2,90)||pwaDefault.benefit_2,benefit_3:clip(p.benefit_3,90)||pwaDefault.benefit_3,benefit_4:clip(p.benefit_4,90)||pwaDefault.benefit_4,cta_label:clip(p.cta_label,40)||pwaDefault.cta_label,dismiss_label:clip(p.dismiss_label,40)||pwaDefault.dismiss_label},
  design:{category_carousel:boolDefault(d.enabled),category_shape:d.shape==="round"?"round":"rounded",template_id:clip(row.template_id,80)},
  seo:{auto_index:boolDefault(seo.auto_index)},
  client_changes:[] as any[],
 };
}
function validate(v:any,base:any,types:any[],templates:any[],clientAvailable:boolean){
 keys(v,["announcement","trust","conversion","whatsapp","share","pwa","design","seo","client_changes"]);
 const a=v.announcement,t=v.trust,c=v.conversion,w=v.whatsapp,b=w?.button,s=v.share,p=v.pwa,d=v.design,se=v.seo;
 keys(a,["enabled","text","link_url","dismissible"]);keys(t,["enabled","items"]);
 keys(c,[...boolKeys,"best_sellers_title","best_sellers_limit","promo_ends_at","promo_label"]);
 keys(w,["enabled","show_fab","show_in_hero","position","scope","message","button"]);keys(b,["shape","size","color_preset","bg_color","text_color","border_color","effect","content","label"]);
 keys(s,["title","description","image_url"]);keys(p,Object.keys(pwaDefault));keys(d,["category_carousel","category_shape","template_id"]);keys(se,["auto_index"]);
 if(!Array.isArray(t.items)||t.items.length>3)fail("invalid_trust_items");
 const items=t.items.map((x:any)=>{const label=text(x,48,1);if(/whatsapp|whats\s*app|atendimento/i.test(label))fail("invalid_trust_items");return label;});
 if(new Set(items.map((x:string)=>x.toLowerCase())).size!==items.length)fail("invalid_trust_items");
 const limit=c.best_sellers_limit;if(!Number.isInteger(limit)||limit<4||limit>12)fail("invalid_option");
 const promotion=timestamp(c.promo_ends_at);if(promotion&&promotion!==base.conversion.promo_ends_at&&Date.parse(promotion)<=Date.now())fail("invalid_promo_date");
 const shape=enumV(b.shape,waShapes),content=enumV(b.content,waContents);if(shape==="circle"&&content!=="icon")fail("invalid_button_shape");
 const template=text(d.template_id,80);
 if(template!==base.design.template_id&&!templates.some(x=>x.id===template))fail("invalid_template");
 if(!Array.isArray(v.client_changes)||v.client_changes.length>30||(!clientAvailable&&v.client_changes.length))fail("invalid_client_changes");
 const finalTypes=new Map(types.map(x=>[x.id,x.name as string])),seen=new Set<string>();
 const clientChanges=v.client_changes.map((x:any,i:number)=>{
  if(!x||typeof x!=="object"||Array.isArray(x))fail("invalid_client_changes");
  const action=enumV(x.action,["create","update","archive"]);
  keys(x,action==="archive"?["action","id"]:["action","id","name","description","color"]);
  if(action==="create"){
   if(x.id!==null)fail("invalid_client_changes");const name=text(x.name,100,1);finalTypes.set("proposal-"+i,name);
   return {action,id:null,name,description:text(x.description,500),color:color(x.color)};
  }
  if(!ident(x.id)||seen.has(x.id)||!finalTypes.has(x.id))fail("invalid_client_changes");seen.add(x.id);
  if(action==="archive"){finalTypes.delete(x.id);return {action,id:x.id};}
  const name=text(x.name,100,1);finalTypes.set(x.id,name);
  return {action,id:x.id,name,description:text(x.description,500),color:color(x.color)};
 });
 if(clientChanges.length&&new Set([...finalTypes.values()].map(x=>x.toLowerCase().trim())).size!==finalTypes.size)fail("client_name_conflict",409);
 return {
  announcement:{enabled:flag(a.enabled),text:text(a.text,160),link_url:url(a.link_url),dismissible:flag(a.dismissible)},
  trust:{enabled:flag(t.enabled),items},
  conversion:{...Object.fromEntries(boolKeys.map(k=>[k,flag(c[k])])),best_sellers_title:text(c.best_sellers_title,60,1),best_sellers_limit:limit,promo_ends_at:promotion,promo_label:text(c.promo_label,80,1)},
  whatsapp:{enabled:flag(w.enabled),show_fab:flag(w.show_fab),show_in_hero:flag(w.show_in_hero),position:enumV(w.position,waPositions),scope:enumV(w.scope,waScopes),message:text(w.message,1000),button:{shape,size:enumV(b.size,waSizes),color_preset:enumV(b.color_preset,waColors),bg_color:color(b.bg_color),text_color:color(b.text_color),border_color:color(b.border_color),effect:enumV(b.effect,waEffects),content,label:text(b.label,40,1)}},
  share:{title:text(s.title,120),description:text(s.description,160),image_url:url(s.image_url,2048)},
  pwa:{enabled:flag(p.enabled),title:text(p.title,80),subtitle:text(p.subtitle,180,1),benefit_1:text(p.benefit_1,90,1),benefit_2:text(p.benefit_2,90,1),benefit_3:text(p.benefit_3,90,1),benefit_4:text(p.benefit_4,90,1),cta_label:text(p.cta_label,40,1),dismiss_label:text(p.dismiss_label,40,1)},
  design:{category_carousel:flag(d.category_carousel),category_shape:enumV(d.category_shape,["round","rounded"]),template_id:template},
  seo:{auto_index:flag(se.auto_index)},client_changes:clientChanges,
 };
}
function strictObject(v:any):Obj{
 if(v==null)return {};
 if(typeof v==="string")try{v=JSON.parse(v);}catch{fail("legacy_settings_reconciliation_required",409);}
 if(!v||typeof v!=="object"||Array.isArray(v))fail("legacy_settings_reconciliation_required",409);
 return v;
}
function mergeAllowed(raw:any,source:any,proposal:any){
 const settings={...strictObject(raw)},marketing={...strictObject(settings.marketing)},applied:string[]=[],deferred:string[]=[];
 const diff=(a:any,b:any)=>JSON.stringify(a)!==JSON.stringify(b);
 function block(container:Obj,name:string,from:Obj,to:Obj,fields:string[],mapping:Obj={},fallback:Obj={}){
  const next={...strictObject(container[name]??fallback)};let changed=false;
  for(const k of fields)if(diff(from[k],to[k])){const dst=mapping[k]||k;next[dst]=k==="link_url"&&!to[k]?null:k==="title"&&name==="catalog_share"&&!to[k]?null:k==="description"&&name==="catalog_share"&&!to[k]?null:to[k];applied.push(name+"."+dst);changed=true;}
  if(changed)container[name]=next;
 }
 block(marketing,"announcement_bar",source.announcement,proposal.announcement,["enabled","text","link_url","dismissible"]);
 block(marketing,"trust_strip",source.trust,proposal.trust,["enabled"]);
 if(diff(source.trust.items,proposal.trust.items))deferred.push("trust_strip.items");
 block(marketing,"conversion",source.conversion,proposal.conversion,[...boolKeys,"best_sellers_title","best_sellers_limit","promo_ends_at","promo_label"]);
 const waFields=["enabled","show_fab","show_in_hero","position","scope","message"],buttonFields=Object.keys(waDefault),from=source.whatsapp,to=proposal.whatsapp;
 // A missing block enables public FAB fallback in the legacy resolver. Do not introduce
 // it on visual-only edits, because default admin enabled=false would disable contact.
 const waChanged=[...waFields.filter(k=>diff(from[k],to[k])),...buttonFields.filter(k=>diff(from.button[k],to.button[k])).map(k=>"button."+k)];
 if(waChanged.length){
  if(!marketing.whatsapp&&!diff(from.enabled,to.enabled)){deferred.push(...waChanged.map(k=>"whatsapp."+k));}
  else{
   block(marketing,"whatsapp",from,to,waFields,{position:"fab_position",scope:"show_on_pages",message:"prefilled_message"});
   const next={...obj(marketing.whatsapp)};
   block(next,"button",from.button,to.button,buttonFields);
   marketing.whatsapp=next;
  }
 }
 block(marketing,"catalog_share",source.share,proposal.share,["title","description"],{},strictObject(settings.catalog_share));
 if(diff(source.share.image_url,proposal.share.image_url))deferred.push("catalog_share.image_url");
 block(marketing,"pwa_install",source.pwa,proposal.pwa,Object.keys(pwaDefault),{},strictObject(settings.pwa_install));
 if(Object.keys(marketing).length||settings.marketing!==undefined)settings.marketing=marketing;
 const design={...strictObject(settings.design)};
 block(design,"categories_carousel",source.design,proposal.design,["category_carousel","category_shape"],{category_carousel:"enabled",category_shape:"shape"});
 if(Object.keys(design).length||settings.design!==undefined)settings.design=design;
 block(settings,"seo",source.seo,proposal.seo,["auto_index"]);
 if(diff(source.design.template_id,proposal.design.template_id))deferred.push("template_id");
 if(proposal.client_changes.length)deferred.push("client_types");
 return {settings,applied,deferred};
}
async function rows(db:Db,q:string,a:any[]=[]){const [r]=await db.query<any[]>(q,a);return r;}
const storeQuery="SELECT s.id,s.name,s.slug,s.status,s.template_id,s.brand_json,s.theme_json,s.settings_json,s.updated_at,b.name AS brand_name,b.slogan,b.primary_color,b.secondary_color,b.whatsapp_phone,b.updated_at AS brand_updated_at FROM storefront_stores s JOIN brand_units b ON b.id=s.brand_id AND b.user_id=s.owner_user_id WHERE s.owner_user_id=? AND s.brand_id=? AND b.status='active' AND s.status IN ('active','draft')";
export class NativeOrgStoreExperience{
 constructor(private pool=getPool){}
 private async tx<T>(s:Scope,write:boolean,fn:(db:Db,t:any,enabled:boolean,applyEnabled:boolean)=>Promise<T>){
  if(!ident(s.userId)||!ident(s.brandId))fail("brand_scope_required",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN READ ONLY");
   const b=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(b.length!==1)fail("brand_scope_required",403);
   const [t]=await rows(db,"SELECT to_regclass('storefront_stores') AS stores,to_regclass('storefront_templates') AS templates,to_regclass('client_types') AS client_types,to_regclass('native_org_store_experience_brands') AS pilot,to_regclass('native_org_store_experience_drafts') AS drafts,to_regclass('native_org_store_experience_receipts') AS receipts");
   let enabled=false,applyEnabled=false;if(process.env.NATIVE_ORG_STORE_EXPERIENCE_ENABLED==="true"&&t.pilot&&t.drafts&&t.receipts){const p=await rows(db,"SELECT enabled,apply_enabled FROM native_org_store_experience_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),args(s));enabled=p.length===1&&p[0].enabled===true;applyEnabled=enabled&&p[0].apply_enabled===true&&process.env.NATIVE_ORG_STORE_EXPERIENCE_APPLY_ENABLED==="true";}
   if(write&&!enabled)fail("private_studio_disabled",403);
   if(!t.stores)fail("stores_unavailable",503);
   const result=await fn(db,t,enabled,applyEnabled);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 async list(s:Scope){return this.tx(s,false,async(db,_t,enabled)=>{
  const stores=await rows(db,"SELECT id,name,slug,status FROM storefront_stores WHERE owner_user_id=? AND brand_id=? AND status IN ('active','draft') ORDER BY name,id LIMIT 101",args(s));
  if(stores.length>100)fail("store_limit",409);return {stores:stores.map(r=>({id:r.id,name:clip(r.name,180),slug:clip(r.slug,140),status:r.status})),private_enabled:enabled};
 });}
 private async current(db:Db,s:Scope,id:string,t:any,write=false){
  if(!ident(id))fail("invalid_store");
  const r=await rows(db,storeQuery+" AND s.id=?"+(write?" FOR UPDATE OF s,b":""),[...args(s),id]);if(r.length!==1)fail("store_not_found",404);
  const row=r[0],brand=obj(row.brand_json),theme=obj(row.theme_json),settings=obj(row.settings_json),marketing=obj(settings.marketing);
  if(brand.id!=null&&brand.id!==s.brandId)fail("brand_reconciliation_required",409);
  const source=normalized(row);
  const clients=t.client_types?await rows(db,"SELECT id,name,description,color,updated_at FROM client_types WHERE user_id=? AND brand_id=? ORDER BY name,id LIMIT 101",args(s)):[];
  if(clients.length>100)fail("client_limit",409);
  const types=clients.map(c=>({id:c.id,name:clip(c.name,100),description:clip(c.description,500),color:hex(c.color,"#94A3B8")}));
  const general=t.client_types?await rows(db,"SELECT count(*)::int AS n FROM client_types WHERE user_id=? AND brand_id IS NULL",[s.userId]):[];
  const templates=t.templates?await rows(db,"SELECT template_id,name,description FROM storefront_templates ORDER BY template_id LIMIT 100"):[];
  const tpl=templates.filter(x=>ident(x.template_id)).map(x=>({id:x.template_id,name:clip(x.name,120),description:clip(x.description,240)}));
  const identity={brand_name:clip(brand.name||row.brand_name,120),store_name:clip(row.name,180),slogan:clip(brand.slogan||row.slogan,255),slug:clip(row.slug,140),status:row.status,primary_color:hex(brand.primary_color||row.primary_color||theme.primary_color,"#111827"),secondary_color:hex(brand.secondary_color||row.secondary_color||theme.secondary_color,"#3B82F6"),phone_configured:/^\d{10,15}$/.test(String(row.whatsapp_phone||brand.whatsapp_phone||"").replace(/\D/g,"")),catalog_image_recorded:!!(obj(marketing.catalog_share||settings.catalog_share).image_url||obj(marketing.catalog_share||settings.catalog_share).image)};
  return {store_id:id,identity,source,source_revision:hash([id,identity,source,types,clients.map(c=>String(c.updated_at??"")),String(row.updated_at??""),String(row.brand_updated_at??"")]),client_types:types,client_types_available:!!t.client_types,general_types_excluded:Number(general[0]?.n??0),templates:tpl};
 }
 async detail(s:Scope,id:string){return this.tx(s,false,async(db,t,enabled,applyEnabled)=>{
  const cur=await this.current(db,s,id,t),d=enabled?await rows(db,"SELECT revision,source_revision,document,updated_at FROM native_org_store_experience_drafts WHERE user_id=? AND brand_id=? AND store_id=?",[...args(s),id]):[];
  const draft=d.length===1?{revision:Number(d[0].revision),source_revision:d[0].source_revision,document:obj(d[0].document),updated_at:iso(d[0].updated_at)}:null;
  return {...cur,draft,private_enabled:enabled,apply_enabled:applyEnabled,publication_enabled:false};
 });}
 async save(s:Scope,id:string,raw:any){
  keys(raw,["operation_id","revision","source_revision","document"]);if(!ident(id)||!op(raw.operation_id)||!revision(raw.source_revision)||!Number.isInteger(raw.revision)||raw.revision<0)fail("invalid_input");
  return this.tx(s,true,async(db,t)=>{
   // A repeated identical request returns its prior receipt, even when canonical source changed meanwhile.
   const fingerprint=hash(["draft",id,raw.revision,raw.source_revision,raw.document]);
   const old=await rows(db,"SELECT fingerprint,result FROM native_org_store_experience_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...args(s),raw.operation_id]);
   if(old.length){if(old[0].fingerprint!==fingerprint)fail("operation_conflict",409);return obj(old[0].result);}
   const current=await this.current(db,s,id,t,true);if(current.source_revision!==raw.source_revision)fail("source_revision_conflict",409);
   const clean=validate(raw.document,current.source,current.client_types,current.templates,current.client_types_available);
   const d=await rows(db,"SELECT revision FROM native_org_store_experience_drafts WHERE user_id=? AND brand_id=? AND store_id=? FOR UPDATE",[...args(s),id]);if((d.length?Number(d[0].revision):0)!==raw.revision)fail("revision_conflict",409);
   const [n]=await rows(db,"SELECT count(*)::int AS n FROM native_org_store_experience_receipts WHERE user_id=? AND brand_id=?",args(s));if(Number(n.n)>=500)fail("receipt_limit",409);
   const rev=raw.revision+1;
   if(d.length)await db.query("UPDATE native_org_store_experience_drafts SET revision=?,source_revision=?,document=?,updated_at=NOW() WHERE user_id=? AND brand_id=? AND store_id=?",[rev,raw.source_revision,JSON.stringify(clean),...args(s),id]);
   else await db.query("INSERT INTO native_org_store_experience_drafts(user_id,brand_id,store_id,revision,source_revision,document) VALUES(?,?,?,?,?,?)",[...args(s),id,rev,raw.source_revision,JSON.stringify(clean)]);
   const result={store_id:id,operation_id:raw.operation_id,draft:{revision:rev,source_revision:raw.source_revision,document:clean,updated_at:new Date().toISOString()},publication_enabled:false};
   await db.query("INSERT INTO native_org_store_experience_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES(?,?,?,?,?)",[...args(s),raw.operation_id,fingerprint,JSON.stringify(result)]);return result;
  });
 }
 async apply(s:Scope,id:string,raw:any){
  keys(raw,["operation_id","revision","source_revision","confirm"]);
  if(!ident(id)||!op(raw.operation_id)||!revision(raw.source_revision)||!Number.isInteger(raw.revision)||raw.revision<1||raw.confirm!==true)fail("confirmation_required");
  return this.tx(s,true,async(db,t,_enabled,applyEnabled)=>{
   if(!applyEnabled)fail("apply_disabled",403);
   const fp=hash(["apply",id,raw.revision,raw.source_revision]);
   const receipt=await rows(db,"SELECT fingerprint,result FROM native_org_store_experience_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...args(s),raw.operation_id]);
   if(receipt.length){if(receipt[0].fingerprint!==fp)fail("operation_conflict",409);return obj(receipt[0].result);}
   const cur=await this.current(db,s,id,t,true);if(cur.source_revision!==raw.source_revision)fail("source_revision_conflict",409);
   const d=await rows(db,"SELECT revision,source_revision,document,updated_at FROM native_org_store_experience_drafts WHERE user_id=? AND brand_id=? AND store_id=? FOR UPDATE",[...args(s),id]);
   if(d.length!==1||Number(d[0].revision)!==raw.revision||d[0].source_revision!==cur.source_revision)fail("revision_conflict",409);
   const clean=validate(obj(d[0].document),cur.source,cur.client_types,cur.templates,cur.client_types_available);
   const r=await rows(db,"SELECT settings_json FROM storefront_stores WHERE owner_user_id=? AND brand_id=? AND id=? AND status IN ('active','draft') FOR UPDATE",[...args(s),id]);
   if(r.length!==1)fail("store_not_found",404);
   const plan=mergeAllowed(r[0].settings_json,cur.source,clean);
   const [n]=await rows(db,"SELECT count(*)::int AS n FROM native_org_store_experience_receipts WHERE user_id=? AND brand_id=?",args(s));if(Number(n.n)>=500)fail("receipt_limit",409);
   let nextRevision=raw.revision,sourceRev=cur.source_revision;
   if(plan.applied.length){
    await db.query("UPDATE storefront_stores SET settings_json=?,updated_at=NOW() WHERE owner_user_id=? AND brand_id=? AND id=?",[JSON.stringify(plan.settings),...args(s),id]);
    const updated=await this.current(db,s,id,t);sourceRev=updated.source_revision;nextRevision++;
    // The applied canonical baseline is refreshed; all deferred private fields stay in the proposal.
    // For any normalized value not explicitly changed, use updated source to avoid false differences.
    await db.query("UPDATE native_org_store_experience_drafts SET revision=?,source_revision=?,document=?,updated_at=NOW() WHERE user_id=? AND brand_id=? AND store_id=?",[nextRevision,sourceRev,JSON.stringify(clean),...args(s),id]);
   }
   const result={store_id:id,operation_id:raw.operation_id,applied_fields:plan.applied,deferred_fields:plan.deferred,draft:{revision:nextRevision,source_revision:sourceRev,document:clean},publication_enabled:false};
   await db.query("INSERT INTO native_org_store_experience_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES(?,?,?,?,?)",[...args(s),raw.operation_id,fp,JSON.stringify(result)]);return result;
  });
 }

}
