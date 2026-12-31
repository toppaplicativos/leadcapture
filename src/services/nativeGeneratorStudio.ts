import {createHash} from "crypto";
import {getPool} from "../config/database";
import {NativeGallery} from "./nativeGallery";
import sharp from "sharp";

export type GeneratorKind = "image"|"video";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class GeneratorStudioError extends Error{
 constructor(readonly code:string,readonly status=400){super(code);}
}
const fail=(c:string,s=400):never=>{throw new GeneratorStudioError(c,s);};
const scope=(s:Scope)=>[s.userId,s.brandId];
const hash=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const exact=(raw:any,keys:string[])=>{
 if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!keys.includes(k))||keys.some(k=>!Object.prototype.hasOwnProperty.call(raw,k)))return fail("invalid_plan");
};
const field=(v:unknown,max:number,empty=false):string=>{
 if(typeof v!=="string"||v.length>max||(!empty&&!v.trim())||/[\x00-\x1f\x7f]/.test(v))return fail("invalid_plan");return v.trim();
};
const enumOf=(v:unknown,values:string[]):string=>typeof v==="string"&&values.includes(v)?v:fail("invalid_plan");
const integer=(v:any,min:number,max:number):number=>Number.isSafeInteger(v)&&v>=min&&v<=max?v:fail("invalid_plan");
const bool=(v:any):boolean=>typeof v==="boolean"?v:fail("invalid_plan");
const hex=(v:any,n:number)=>typeof v==="string"&&new RegExp("^[a-f0-9]{"+n+"}$").test(v);
const color=(v:any)=>typeof v==="string"&&/^#[a-f0-9]{6}$/i.test(v)?v.toLowerCase():fail("invalid_plan");
const formats=["1:1","9:16","4:5","16:9"];
const templates=["BrandPromo","ProductShowcase","StoryReel","CinematicReveal","KineticTypography","NeonGlow"];
const refId=(v:any):string=>typeof v==="string"&&/^(?:catalog:[A-Za-z0-9_-]{1,100}|private:[a-f0-9]{40})$/.test(v)?v:fail("invalid_reference");
async function rows(db:Db,sql:string,args:any[]=[]){const [r]=await db.query<any[]>(sql,args);return r;}
const json=(x:any)=>typeof x==="string"?JSON.parse(x):x;
const draft=(x:any)=>({id:String(x.id),revision:Number(x.revision),kind:String(x.kind),plan:json(x.plan),state:"private_draft",charged_credits:0});
export function normalizeGeneratorPlan(kind:GeneratorKind,raw:any){
 const common=["title","prompt","format","primary","secondary","references"];
 const image=["objective","audience","offer","tone","style","template","headline","subheadline","cta","rules","font","text_color","cta_color","cta_text_color","text_x","text_y","logo_x","logo_y","logo_size","logo_opacity","logo_variant","with_text","overlay","variations"];
 const video=["template","mode","scenes"];
 exact(raw,[...common,...(kind==="image"?image:video)]);
 if(!Array.isArray(raw.references)||raw.references.length>(kind==="image"?5:1))fail("invalid_reference");
 const references=raw.references.map((r:any)=>{
  exact(r,["id","sha256","role"]);if(!hex(r.sha256,64))fail("invalid_reference");
  return {id:refId(r.id),sha256:r.sha256,role:enumOf(r.role,kind==="image"?["product","reference","background","logo"]:["reference"])};
 });
 if(new Set(references.map((x:any)=>x.id)).size!==references.length)fail("invalid_reference");
 if(references.filter((r:any)=>r.role==="background").length>1||references.filter((r:any)=>r.role==="logo").length>1)fail("invalid_reference");
 const base={title:field(raw.title,90),prompt:field(raw.prompt,1200,true),format:enumOf(raw.format,formats),primary:color(raw.primary),secondary:color(raw.secondary),references};
 if(kind==="image")return {...base,objective:enumOf(raw.objective,["sale","launch","brand","desire","discount","ecommerce"]),audience:field(raw.audience,200,true),offer:field(raw.offer,180,true),tone:enumOf(raw.tone,["premium","direct","minimal","popular","technical"]),style:enumOf(raw.style,["luxury","minimal","promo","3d"]),template:enumOf(raw.template,["launch","discount","black-friday","premium"]),headline:field(raw.headline,90,true),subheadline:field(raw.subheadline,160,true),cta:field(raw.cta,40,true),rules:field(raw.rules,240,true),font:enumOf(raw.font,["inter","serif","sans","mono"]),text_color:color(raw.text_color),cta_color:color(raw.cta_color),cta_text_color:color(raw.cta_text_color),text_x:integer(raw.text_x,0,80),text_y:integer(raw.text_y,0,80),logo_x:integer(raw.logo_x,0,80),logo_y:integer(raw.logo_y,0,80),logo_size:integer(raw.logo_size,5,20),logo_opacity:integer(raw.logo_opacity,0,100),logo_variant:enumOf(raw.logo_variant,["original","light","dark"]),with_text:bool(raw.with_text),overlay:bool(raw.overlay),variations:integer(raw.variations,1,4)};
 if(!Array.isArray(raw.scenes)||raw.scenes.length<1||raw.scenes.length>8)fail("invalid_scene");
 const scenes=raw.scenes.map((r:any)=>{exact(r,["title","caption","seconds","transition"]);return {title:field(r.title,60),caption:field(r.caption,120,true),seconds:integer(r.seconds,1,30),transition:enumOf(r.transition,["cut","fade","slide","scale"])};});
 const duration=scenes.reduce((n:number,x:any)=>n+x.seconds,0);if(duration>120)fail("duration_limit");
 return {...base,template:enumOf(raw.template,templates),mode:enumOf(raw.mode,["text-to-video","image-to-video","video-to-video"]),scenes};
}

export class NativeGeneratorStudio{
 constructor(private pool=getPool,private gallery=new NativeGallery(pool)){}
 private async tx<T>(s:Scope,write:boolean,fn:(db:Db,b:any)=>Promise<T>){
  if(process.env.NATIVE_GENERATOR_STUDIO_ENABLED!=="true")fail("studio_disabled",403);
  const db=await this.pool().getConnection();
  try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const b=await rows(db,"SELECT id,name,primary_color,secondary_color FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(b.length!==1)fail("scope_required",403);
   const [t]=await rows(db,"SELECT to_regclass('native_generator_brands') AS pilot,to_regclass('native_generator_drafts') AS drafts,to_regclass('native_generator_receipts') AS receipts");if(!t?.pilot||!t.drafts||!t.receipts)fail("studio_disabled",403);
   const [p]=await rows(db,"SELECT enabled FROM native_generator_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),scope(s));if(p?.enabled!==true)fail("studio_disabled",403);
   const result=await fn(db,b[0]);await db.query("COMMIT");return result;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async resolve(db:Db,s:Scope,id:string){
  try{
   const bytes=await this.gallery.readImageInTransaction(db,s,refId(id),true,true);
   if(bytes.length<12||bytes.length>3*1024*1024)fail("reference_unavailable",404);
   return {bytes,sha256:createHash("sha256").update(bytes).digest("hex")};
  }catch{return fail("reference_unavailable",404);}
 }
 async list(s:Scope,kind:GeneratorKind){
  return this.tx(s,false,async(db,b)=>{
   const ds=await rows(db,"SELECT id,kind,revision,plan FROM native_generator_drafts WHERE user_id=? AND brand_id=? AND kind=? ORDER BY updated_at DESC,id LIMIT 50",[...scope(s),kind]);
   const [exists]=await rows(db,"SELECT to_regclass('ai_algorithms') AS algorithms,to_regclass('integrations') AS integrations,to_regclass('native_gallery_private_assets') AS assets,to_regclass('products') AS catalog");
   const [model]=exists?.algorithms?await rows(db,"SELECT provider,model,is_enabled,coming_soon FROM ai_algorithms WHERE function_key=?",[kind==="image"?"image.product.studio":"video.generate.atlas"]):[];
   // Metadata only, never select key material or contact the provider.
   const [global]=exists?.integrations?await rows(db,"SELECT EXISTS(SELECT 1 FROM integrations WHERE account_id='__global__' AND provider='atlas' AND is_active=TRUE AND key_encrypted IS NOT NULL AND key_encrypted<>'') AS configured"):[];
   const provider={name:"atlas",global_configured:global?.configured===true,algorithm:model&&model.provider==="atlas"&&model.is_enabled===true&&model.coming_soon===false?String(model.model):null,execution:"blocked",price:"unconfirmed"};
   const gallery=exists?.assets?await rows(db,"SELECT id,left(name,120) AS name FROM native_gallery_private_assets WHERE user_id=? AND brand_id=? AND archived=FALSE ORDER BY created_at DESC,id LIMIT 50",scope(s)):[];
   const catalog=exists?.catalog?await rows(db,"SELECT id,left(name,120) AS name FROM products WHERE user_id=? AND brand_id=? AND active=TRUE AND image_url IS NOT NULL AND image_url<>'' ORDER BY updated_at DESC,id LIMIT 50",scope(s)):[];
   const references=[...gallery.map(x=>({id:"private:"+x.id,name:x.name,source:"private"})),...catalog.map(x=>({id:"catalog:"+x.id,name:x.name,source:"catalog"}))].filter(x=>/^(?:catalog:[A-Za-z0-9_-]{1,100}|private:[a-f0-9]{40})$/.test(x.id));
   const safe=(v:any)=>typeof v==="string"&&/^#[0-9a-f]{6}$/i.test(v)?v:null;
   return {brand:{name:String(b.name),primary:safe(b.primary_color),secondary:safe(b.secondary_color)},drafts:ds.map(draft),provider,references,charged_credits:0,mode:"manual"};
  });
 }
 async reference(s:Scope,raw:any){
  exact(raw,["id"]);const id=refId(raw.id);
  return this.tx(s,false,async db=>{
   const m=await this.resolve(db,s,id);
   const thumb=await sharp(m.bytes,{limitInputPixels:16*1024*1024,failOn:"error"}).resize({width:640,height:640,fit:"inside",withoutEnlargement:true}).webp({quality:78}).toBuffer();
   if(thumb.length<12||thumb.length>300000)fail("reference_unavailable",404);
   return {reference:{id,sha256:m.sha256,base64:thumb.toString("base64")},charged_credits:0};
  });
 }
 async save(s:Scope,kind:GeneratorKind,raw:any){
  exact(raw,["id","revision","operation_id","plan"]);
  if(!hex(raw.operation_id,32)||(raw.id!==null&&!hex(raw.id,40))||!Number.isSafeInteger(raw.revision)||raw.revision<0||((raw.id===null)!==(raw.revision===0)))fail("invalid_plan");
  const p=normalizeGeneratorPlan(kind,raw.plan),f=hash([kind,raw.id,raw.revision,p]);
  return this.tx(s,true,async db=>{
   const [receipt]=await rows(db,"SELECT fingerprint,result FROM native_generator_receipts WHERE user_id=? AND brand_id=? AND kind=? AND operation_id=?",[...scope(s),kind,raw.operation_id]);
   if(receipt){if(receipt.fingerprint!==f)fail("operation_conflict",409);return json(receipt.result);}
   const [n]=await rows(db,"SELECT count(*)::int AS n FROM native_generator_receipts WHERE user_id=? AND brand_id=? AND kind=?",[...scope(s),kind]);if(Number(n.n)>=2000)fail("receipt_limit",409);
   for(const ref of p.references){const b=await this.resolve(db,s,ref.id);if(b.sha256!==ref.sha256)fail("reference_changed",409);}
   let did=raw.id,revision=raw.revision+1;
   if(did===null){
    const [q]=await rows(db,"SELECT count(*)::int AS n FROM native_generator_drafts WHERE user_id=? AND brand_id=? AND kind=?",[...scope(s),kind]);if(Number(q.n)>=50)fail("draft_limit",409);
    did=hash(["native-generator",...scope(s),kind,raw.operation_id]).slice(0,40);
    await db.query("INSERT INTO native_generator_drafts(user_id,brand_id,kind,id,revision,plan) VALUES(?,?,?,?,?,?::jsonb)",[...scope(s),kind,did,revision,JSON.stringify(p)]);
   }else{
    const [old]=await rows(db,"SELECT revision FROM native_generator_drafts WHERE user_id=? AND brand_id=? AND kind=? AND id=? FOR UPDATE",[...scope(s),kind,did]);if(!old)fail("draft_unavailable",404);if(Number(old.revision)!==raw.revision)fail("revision_conflict",409);
    await db.query("UPDATE native_generator_drafts SET revision=?,plan=?::jsonb,updated_at=now() WHERE user_id=? AND brand_id=? AND kind=? AND id=?",[revision,JSON.stringify(p),...scope(s),kind,did]);
   }
   const result={draft:{id:did,revision,kind,plan:p,state:"private_draft",charged_credits:0},operation_id:raw.operation_id};
   await db.query("INSERT INTO native_generator_receipts(user_id,brand_id,kind,operation_id,fingerprint,result) VALUES(?,?,?,?,?,?::jsonb)",[...scope(s),kind,raw.operation_id,f,JSON.stringify(result)]);
   return result;
  });
 }
}
