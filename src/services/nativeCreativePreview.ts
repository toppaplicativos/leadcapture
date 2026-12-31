import {createHash} from "crypto";
import {getPool} from "../config/database";
import {NativeGallery} from "./nativeGallery";
import sharp from "sharp";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class CreativePreviewError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(c:string,s=400):never=>{throw new CreativePreviewError(c,s);};
const hash=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const scope=(s:Scope)=>[s.userId,s.brandId];
const sections:Record<string,{label:string,cta:string,formats:string[]}> = {
 promo:{label:"Promoção",cta:"Conhecer oferta",formats:["1:1","9:16"]},
 launch:{label:"Lançamento",cta:"Conhecer agora",formats:["1:1","9:16","4:5"]},
 "social-proof":{label:"Prova social",cta:"Ver detalhes",formats:["1:1","9:16"]},
 educational:{label:"Educacional",cta:"Saiba mais",formats:["1:1","4:5"]},
 date:{label:"Datas comemorativas",cta:"Ver opções",formats:["1:1","9:16"]},
 winback:{label:"Recuperação",cta:"Retomar pedido",formats:["1:1","9:16"]},
 featured:{label:"Destaque",cta:"Ver no catálogo",formats:["1:1","4:5","9:16"]},
};
const field=(v:unknown,max:number,allowEmpty=false):string=>{
 if(typeof v!=="string"||v.length>max||(!allowEmpty&&!v.trim())||/[\x00-\x1f\x7f]/.test(v))return fail("invalid_brief");
 return v.trim();
};
const id=(v:unknown):string=>field(v,120);
const hex=(v:unknown,n:number)=>typeof v==="string"&&new RegExp("^"+"[a-f0-9]{"+n+"}$").test(v);
const only=(x:any,keys:string[])=>{if(!x||typeof x!=="object"||Array.isArray(x)||Object.keys(x).some(k=>!keys.includes(k)))fail("invalid_brief");};
async function rows(db:Db,sql:string,a:any[]=[]){const[r]=await db.query<any[]>(sql,a);return r;}
const cents=(v:any)=>v!==null&&v!==undefined&&Number.isSafeInteger(Number(v))&&Number(v)>=0?Number(v):null;
const selectProduct="SELECT id,left(name,180) AS name,left(COALESCE(description,''),500) AS description,ROUND(price*100)::bigint AS price_cents,ROUND(promo_price*100)::bigint AS promo_cents,extract(epoch from updated_at)::text AS updated_at FROM products WHERE user_id=? AND brand_id=? AND active=TRUE";
function product(r:any){
 const price=cents(r.price_cents),promo=cents(r.promo_cents);
 const p={id:String(r.id),name:String(r.name),description:String(r.description),price_cents:price,promo_cents:price!==null&&promo!==null&&promo<price?promo:null};
 return {...p,revision:hash([p,r.updated_at])};
}
function brief(raw:any){
 only(raw,["section","headline","subheadline","cta","formats","variations","with_without_text","style","show_price","references"]);
 const section=field(raw.section,32);if(!Object.prototype.hasOwnProperty.call(sections,section))fail("invalid_section");
 if(!Array.isArray(raw.formats)||raw.formats.length<1||raw.formats.length>4||new Set(raw.formats).size!==raw.formats.length||raw.formats.some((x:any)=>!["1:1","9:16","4:5","16:9"].includes(x)))fail("invalid_format");
 if(!Number.isInteger(raw.variations)||raw.variations<1||raw.variations>4||typeof raw.with_without_text!=="boolean"||typeof raw.show_price!=="boolean"||!["editorial","bold","minimal","warm"].includes(raw.style))fail("invalid_brief");
 let refs:{id:string;sha256:string}[]|undefined;
 if(raw.references!==undefined){
  if(!Array.isArray(raw.references)||raw.references.length>3)fail("invalid_reference");
  refs=raw.references.map((r:any)=>{only(r,["id","sha256"]);if(typeof r.id!=="string"||!(/^(?:catalog:[A-Za-z0-9_-]{1,100}|private:[a-f0-9]{40})$/.test(r.id))||!hex(r.sha256,64))fail("invalid_reference");return {id:r.id,sha256:r.sha256};});
  if(new Set(refs!.map(r=>r.id)).size!==refs!.length)fail("invalid_reference");
 }
 return {section,headline:field(raw.headline,90),subheadline:field(raw.subheadline,160,true),cta:field(raw.cta,40),formats:[...raw.formats],variations:raw.variations,with_without_text:raw.with_without_text,style:raw.style,show_price:raw.show_price,...(refs===undefined?{}:{references:refs})};
}
const asJson=(x:any)=>typeof x==="string"?JSON.parse(x):x;
const draft=(x:any)=>({id:x.id,revision:Number(x.revision),product:asJson(x.product_snapshot),brief:asJson(x.brief),state:"private_draft",charged_credits:0});
export class NativeCreativePreview{
 constructor(private pool=getPool,private gallery=new NativeGallery(pool)){}
 private async tx<T>(s:Scope,w:boolean,fn:(db:Db,b:any)=>Promise<T>){
  if(process.env.NATIVE_CREATIVE_PREVIEW_ENABLED!=="true")fail("preview_disabled",403);
  const db=await this.pool().getConnection();
  try{
   await db.query(w?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const b=await rows(db,"SELECT id,name,primary_color,secondary_color FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(w?" FOR UPDATE":""),[s.brandId,s.userId]);if(b.length!==1)fail("scope_required",403);
   const [t]=await rows(db,"SELECT to_regclass('native_creative_preview_brands') AS pilot,to_regclass('native_creative_preview_drafts') AS drafts,to_regclass('native_creative_preview_receipts') AS receipts");if(!t?.pilot||!t.drafts||!t.receipts)fail("preview_disabled",403);
   const [p]=await rows(db,"SELECT enabled FROM native_creative_preview_brands WHERE user_id=? AND brand_id=?"+(w?" FOR SHARE":""),scope(s));if(p?.enabled!==true)fail("preview_disabled",403);
   const result=await fn(db,b[0]);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async lookup(db:Db,s:Scope,pid:string,w=false){
  const [r]=await rows(db,selectProduct+" AND id=? LIMIT 1"+(w?" FOR SHARE":""),[...scope(s),pid]);if(!r)fail("product_unavailable",404);return product(r);
 }
 async list(s:Scope){
  return this.tx(s,false,async(db,b)=>{
   const available=(await rows(db,selectProduct+" ORDER BY products.updated_at DESC NULLS LAST,id LIMIT 81",scope(s))).map(product);
   const ds=await rows(db,"SELECT * FROM native_creative_preview_drafts WHERE user_id=? AND brand_id=? ORDER BY updated_at DESC,id LIMIT 50",scope(s));
   const [exists]=await rows(db,"SELECT to_regclass('ai_algorithms') AS algorithms");
   const [model]=exists?.algorithms?await rows(db,"SELECT provider,model,is_enabled,coming_soon FROM ai_algorithms WHERE function_key='image.product.studio'"):[];
   const algorithm=model?{provider:String(model.provider),model:String(model.model),configured:model.is_enabled===true&&model.coming_soon===false}:null;
   const color=(x:any)=>typeof x==="string"&&/^#[0-9a-f]{6}$/i.test(x)?x:null;
   return {brand:{name:String(b.name),primary:color(b.primary_color),secondary:color(b.secondary_color)},products:available.slice(0,80),more_products:available.length>80,drafts:ds.map(draft),algorithm,charged_credits:0};
  });
 }
 async preview(s:Scope,raw:any){
  only(raw,["product_id","section"]);const pid=id(raw.product_id),section=field(raw.section,32);
  if(!Object.prototype.hasOwnProperty.call(sections,section))fail("invalid_section");
  return this.tx(s,false,async db=>{
   const p=await this.lookup(db,s,pid),sec=sections[section];
   // Neutral suggestions never invent a discount, testimonial, launch date or coupon.
   const b=brief({section,headline:p.name.slice(0,90),subheadline:"",cta:sec.cta,formats:[...sec.formats],variations:1,with_without_text:false,style:section==="promo"?"bold":section==="date"?"warm":"editorial",show_price:section==="promo"&&p.price_cents!==null});
   return {product:p,brief:b,charged_credits:0};
  });
 }
 // Only the selected active product cover and active private assets may be references.
 private async media(db:Db,s:Scope,pid:string,encoded:string){
  if(encoded.startsWith("catalog:")&&encoded!=="catalog:"+pid)fail("reference_unavailable",404);
  if(!/^(?:catalog:[A-Za-z0-9_-]{1,100}|private:[a-f0-9]{40})$/.test(encoded))fail("reference_unavailable",404);
  try{
   const bytes=await this.gallery.readImageInTransaction(db,s,encoded,true,true);
   if(!bytes.length||bytes.length>3*1024*1024)fail("reference_unavailable",404);
   return {bytes,sha256:createHash("sha256").update(bytes).digest("hex")};
  }catch{return fail("reference_unavailable",404);}
 }
 private async mediaList(db:Db,s:Scope,pid:string){
  const [cover]=await rows(db,"SELECT id,left(name,120) AS name FROM products WHERE id=? AND user_id=? AND brand_id=? AND active=TRUE AND image_url IS NOT NULL AND image_url<>''",[pid,...scope(s)]);
  const [t]=await rows(db,"SELECT to_regclass('native_gallery_private_assets') AS assets");
  const gallery=t?.assets?await rows(db,"SELECT id,name,width,height FROM native_gallery_private_assets WHERE user_id=? AND brand_id=? AND archived=FALSE ORDER BY created_at DESC,id LIMIT 101",scope(s)):[];
  return {items:[...(cover?[{id:"catalog:"+cover.id,name:cover.name,source:"catalog",width:null,height:null}]:[]),...gallery.slice(0,100).map(r=>({id:"private:"+r.id,name:r.name,source:"private",width:Number(r.width),height:Number(r.height)}))],more:gallery.length>100,private_available:!!t?.assets};
 }
 async references(s:Scope,raw:any){
  only(raw,["product_id","product_revision"]);const pid=id(raw.product_id);if(!hex(raw.product_revision,64))fail("invalid_reference");
  return this.tx(s,false,async db=>{const p=await this.lookup(db,s,pid);if(p.revision!==raw.product_revision)fail("product_changed",409);return {...await this.mediaList(db,s,pid),product_id:pid,product_revision:p.revision,charged_credits:0};});
 }
 async reference(s:Scope,raw:any){
  only(raw,["product_id","product_revision","reference_id"]);const pid=id(raw.product_id),ref=field(raw.reference_id,120);if(!hex(raw.product_revision,64))fail("invalid_reference");
  return this.tx(s,false,async db=>{
   const p=await this.lookup(db,s,pid);if(p.revision!==raw.product_revision)fail("product_changed",409);
   const m=await this.media(db,s,pid,ref);
   // Normalize an authenticated byte stream only. No client-provided URL or external fetch.
   const thumb=await sharp(m.bytes,{limitInputPixels:16*1024*1024,failOn:"error"}).resize({width:640,height:640,fit:"inside",withoutEnlargement:true}).webp({quality:78}).toBuffer();
   if(!thumb.length||thumb.length>300000)fail("reference_unavailable",404);
   return {product_id:pid,product_revision:p.revision,reference:{id:ref,sha256:m.sha256,base64:thumb.toString("base64")},charged_credits:0};
  });
 }
 // A lab caller has already locked the exact brand and opened a transaction.
 // Reuse the same authoritative product/reference validation, not client data.
 async generationSnapshotInTransaction(db:Db,s:Scope,did:string,revision:number,write=false){
  if(process.env.NATIVE_CREATIVE_PREVIEW_ENABLED!=="true")fail("preview_disabled",403);
  const [pilot]=await rows(db,"SELECT enabled FROM native_creative_preview_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),scope(s));
  if(pilot?.enabled!==true)fail("preview_disabled",403);
  const [d]=await rows(db,"SELECT revision,product_id,product_revision,brief FROM native_creative_preview_drafts WHERE user_id=? AND brand_id=? AND id=?"+(write?" FOR SHARE":""),[...scope(s),did]);
  if(!d)fail("draft_unavailable",404);if(Number(d.revision)!==revision)fail("revision_conflict",409);
  const p=await this.lookup(db,s,d.product_id,write);if(p.revision!==d.product_revision)fail("product_changed",409);
  const b=brief(asJson(d.brief));
  for(const ref of b.references??[]){const m=await this.media(db,s,p.id,ref.id);if(m.sha256!==ref.sha256)fail("reference_changed",409);}
  const [brand]=await rows(db,"SELECT name,primary_color,secondary_color FROM brand_units WHERE id=? AND user_id=? AND status='active'",[s.brandId,s.userId]);if(!brand)fail("scope_required",403);
  return {id:did,revision,product:p,brief:b,brand:{name:String(brand.name),primary:brand.primary_color??null,secondary:brand.secondary_color??null}};
 }
 async save(s:Scope,raw:any){
  only(raw,["operation_id","id","revision","product_id","product_revision","brief"]);
  if(!hex(raw.operation_id,32)||!hex(raw.product_revision,64)||(raw.id!==null&&!hex(raw.id,40))||!Number.isSafeInteger(raw.revision)||raw.revision<0||((raw.id===null)!==(raw.revision===0)))fail("invalid_brief");
  const pid=id(raw.product_id),b=brief(raw.brief),f=hash([raw.id,raw.revision,pid,raw.product_revision,b]);
  return this.tx(s,true,async db=>{
   const [receipt]=await rows(db,"SELECT fingerprint,result FROM native_creative_preview_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scope(s),raw.operation_id]);
   if(receipt){if(receipt.fingerprint!==f)fail("operation_conflict",409);return asJson(receipt.result);}
   const p=await this.lookup(db,s,pid,true);if(p.revision!==raw.product_revision)fail("product_changed",409);
   if(b.show_price&&p.price_cents===null)fail("price_unavailable",409);
   for(const ref of b.references??[]){const m=await this.media(db,s,pid,ref.id);if(m.sha256!==ref.sha256)fail("reference_changed",409);}
   let did=raw.id,revision=raw.revision+1;
   if(did===null){
    const [q]=await rows(db,"SELECT count(*)::int AS n FROM native_creative_preview_drafts WHERE user_id=? AND brand_id=?",scope(s));if(Number(q.n)>=50)fail("draft_limit",409);
    did=hash(["creative-preview",...scope(s),raw.operation_id]).slice(0,40);
    await db.query("INSERT INTO native_creative_preview_drafts(user_id,brand_id,id,revision,product_id,product_revision,product_snapshot,brief) VALUES(?,?,?,?,?,?,?::jsonb,?::jsonb)",[...scope(s),did,revision,pid,p.revision,JSON.stringify(p),JSON.stringify(b)]);
   }else{
    const [old]=await rows(db,"SELECT revision,product_id FROM native_creative_preview_drafts WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[...scope(s),did]);
    if(!old)fail("draft_unavailable",404);if(Number(old.revision)!==raw.revision||old.product_id!==pid)fail("revision_conflict",409);
    await db.query("UPDATE native_creative_preview_drafts SET revision=?,product_revision=?,product_snapshot=?::jsonb,brief=?::jsonb,updated_at=now() WHERE user_id=? AND brand_id=? AND id=?",[revision,p.revision,JSON.stringify(p),JSON.stringify(b),...scope(s),did]);
   }
   const result={draft:{id:did,revision,product:p,brief:b,state:"private_draft",charged_credits:0},operation_id:raw.operation_id};
   await db.query("INSERT INTO native_creative_preview_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES(?,?,?,?,?::jsonb)",[...scope(s),raw.operation_id,f,JSON.stringify(result)]);
   return result;
  });
 }
}
