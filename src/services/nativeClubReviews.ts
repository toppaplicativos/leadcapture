import {createHash,randomUUID} from "crypto";
import {getPool} from "../config/database";
import {defaultClubConfig} from "./subscriberClub";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class ClubReviewsError extends Error{constructor(public code:string,public status=400){super(code);}}
const fail=(code:string,status=400):never=>{throw new ClubReviewsError(code,status);};
const id=(v:unknown):v is string=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const revision=(v:unknown)=>typeof v==="string"&&/^[a-f0-9]{64}$/.test(v);
const hash=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const keys=(v:any,names:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(k=>!names.includes(k)))fail("invalid_input");};
const bool=(v:any)=>typeof v==="boolean"?v:fail("invalid_input");
const txt=(v:any,max:number,required=false)=>{if(typeof v!=="string"||v.trim().length>max||/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(v)||(required&&!v.trim()))fail("invalid_input");return v.trim();};
const choice=(v:any,allowed:any[])=>allowed.includes(v)?v:fail("invalid_input");
const amount=(v:any,max:number,optional=false)=>{if(v===null&&optional)return null;if(typeof v!=="number"||!Number.isFinite(v)||v<0||v>max||Math.abs(v*100-Math.round(v*100))>1e-7)fail("invalid_value");return v;};
const json=(v:any)=>typeof v==="string"?JSON.parse(v):v;
const iso=(v:any)=>v instanceof Date?v.toISOString():v?new Date(v).toISOString():null;
const status=(v:any,all:boolean,typ:"member"|"review")=>choice(v,[...(all?["all"]:[]),...(typ==="member"?["active","paused","cancelled"]:["approved","rejected","pending"])]);
const listInput=(v:any,typ:"member"|"review")=>{keys(v,["status","offset","search"]);const offset=v.offset??0;if(!Number.isInteger(offset)||offset<0||offset>100000)fail("invalid_input");return {status:status(v.status??"all",true,typ),offset,search:txt(v.search??"",100)};};
function itemList(raw:any){
 if(!Array.isArray(raw)||raw.length>30)fail("invalid_input");
 const ids=new Set<string>();
 return raw.map((x:any)=>{keys(x,["id","title","description","icon"]);if(!id(x.id)||ids.has(x.id))fail("invalid_input");ids.add(x.id);return {id:x.id,title:txt(x.title,180,true),description:txt(x.description??"",800),...(x.icon==null?{}:{icon:txt(x.icon,60)})};});
}
export function clubConfigInput(v:any){
 keys(v,["enabled","name","tagline","description","banner","benefits","discount","shipping","frequency","guarantees","special_conditions","affiliate","form_fields"]);
 keys(v.banner,["title","subtitle","cta_label","highlight"]);keys(v.discount,["enabled","type","value","max_cap","min_subtotal"]);keys(v.shipping,["free_shipping","free_shipping_above","discount_type","discount_value","note"]);
 keys(v.frequency,["billing","membership_fee","renewal_reminder_days","label"]);keys(v.affiliate,["track_referral","attribute_lifetime","commission_boost_pct","note"]);
 keys(v.form_fields,["require_email","require_cpf","require_address"]);
 const dt=choice(v.discount.type,["percentage","fixed"]),st=choice(v.shipping.discount_type,[null,"percentage","fixed","free"]),days=v.frequency.renewal_reminder_days;
 if(!Number.isInteger(days)||days<0||days>90)fail("invalid_value");
 const benefits=itemList(v.benefits);if(benefits.length===0)fail("invalid_benefits"); // Legacy public mapping supplies default benefits on empty lists.
 return {enabled:bool(v.enabled),name:txt(v.name,120,true),tagline:txt(v.tagline,255),description:txt(v.description,3000),
 banner:{title:txt(v.banner.title,180,true),subtitle:txt(v.banner.subtitle,300,true),cta_label:txt(v.banner.cta_label,60,true),highlight:txt(v.banner.highlight,60,true)},
 benefits,discount:{enabled:bool(v.discount.enabled),type:dt,value:amount(v.discount.value,dt==="percentage"?100:1000000),max_cap:amount(v.discount.max_cap,1000000,true),min_subtotal:amount(v.discount.min_subtotal,1000000,true)},
 shipping:{free_shipping:bool(v.shipping.free_shipping),free_shipping_above:amount(v.shipping.free_shipping_above,1000000,true),discount_type:st,discount_value:amount(v.shipping.discount_value,st==="percentage"?100:1000000,true),note:txt(v.shipping.note,500)},
 frequency:{billing:choice(v.frequency.billing,["none","monthly","quarterly","yearly"]),membership_fee:amount(v.frequency.membership_fee,1000000,true),renewal_reminder_days:days,label:txt(v.frequency.label,180,true)},
 guarantees:itemList(v.guarantees),special_conditions:itemList(v.special_conditions),
 affiliate:{track_referral:bool(v.affiliate.track_referral),attribute_lifetime:bool(v.affiliate.attribute_lifetime),commission_boost_pct:amount(v.affiliate.commission_boost_pct,50,true),note:txt(v.affiliate.note,500)},
 form_fields:{require_email:bool(v.form_fields.require_email),require_cpf:bool(v.form_fields.require_cpf),require_address:bool(v.form_fields.require_address)}};
}
const cols=["banner","benefits","discount","shipping","frequency","guarantees","special_conditions","affiliate","form_fields"] as const;
const arrayCols=["benefits","guarantees","special_conditions"];
function configView(row:any,brand:string){
 const defaults=defaultClubConfig(brand),{id:_id,brand_id:_brand,created_at:_created,updated_at:_updated,...def}=defaults;
 if(!row)return {config:def,revision:hash(["new",brand]),exists:false,editable:true};
 const out:any={enabled:row.enabled===true,name:String(row.name||def.name),tagline:String(row.tagline??def.tagline),description:String(row.description??def.description)};
 let editable=true;
 for(const k of cols){
  const parsed=json(row[k+"_json"]??(arrayCols.includes(k)?[]:{}));
  if(arrayCols.includes(k)){
   if(!Array.isArray(parsed)){out[k]=[];editable=false;continue;}
   out[k]=k==="benefits"&&!parsed.length?def[k]:parsed.filter(x=>x&&typeof x==="object"&&!Array.isArray(x)).map(x=>{
    if(Object.keys(x).some(y=>!["id","title","description","icon"].includes(y)))editable=false;
    return Object.fromEntries(["id","title","description","icon"].filter(y=>y in x).map(y=>{if(typeof x[y]!=="string"){editable=false;return [y,""];}return [y,x[y]];}));
   });
   if(parsed.length&&out[k].length!==parsed.length)editable=false;
  }else{
   const fallback=def[k] as any;
   if(!parsed||typeof parsed!=="object"||Array.isArray(parsed)){out[k]=fallback;editable=false;continue;}
   if(Object.keys(parsed).some(y=>!(y in fallback)))editable=false;
   out[k]=Object.fromEntries(Object.keys(fallback).map(y=>{
    const v=y in parsed?parsed[y]:fallback[y],f=fallback[y];
    const nullable=["max_cap","min_subtotal","free_shipping_above","discount_value","membership_fee","commission_boost_pct"].includes(y),enumNull=y==="discount_type";
    if(nullable?(v===null||typeof v==="number"):enumNull?(v===null||typeof v==="string"):typeof v===typeof f)return [y,v];
    editable=false;return [y,f];
   }));
  }
 }
 // Preserve known legacy values but never expose extra hidden configuration fields.
 // Unsupported existing shapes are read-only rather than silently normalized.
 try{clubConfigInput(out);}catch{editable=false;}
 return {config:out,revision:hash(row),exists:true,editable};
}
function maskPhone(v:any){const digits=String(v??"").replace(/\D/g,"");return digits.length>=4?"•••• "+digits.slice(-4):null;}
function maskEmail(v:any){const email=String(v??"");const i=email.indexOf("@");return i>0?email.slice(0,1)+"•••"+email.slice(i):null;}
const reviewView=(r:any)=>({id:String(r.id),product_id:String(r.product_id),product_name:String(r.product_name??""),customer_name:String(r.customer_name??""),rating:Number(r.rating),comment:r.comment??null,verified_purchase:r.verified_purchase===true,status:String(r.status),created_at:iso(r.created_at),moderated_at:iso(r.moderated_at),revision:hash(r)});
function memberView(r:any){return {id:String(r.id),name:String(r.name),phone:maskPhone(r.phone),email:maskEmail(r.email),affiliate_name:r.affiliate_name??null,affiliate_recorded:!!r.affiliate_id,status:String(r.status),joined_at:iso(r.joined_at),source:r.source??null,revision:hash(r)};}
const like=(v:string)=>'%'+v.replace(/[\\%_]/g,'\\$&')+'%';
export class NativeClubReviews{
 constructor(private pool=getPool){}
 private async tx<T>(fn:(db:Db)=>Promise<T>){const db=await this.pool().getConnection();try{await db.query("BEGIN");const r=await fn(db);await db.query("COMMIT");return r;}catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}}
 private async brand(db:Db,s:Scope,write=false){if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);const [r]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active' FOR "+(write?"UPDATE":"SHARE"),[s.brandId,s.userId]);if(r.length!==1)fail("brand_scope_required",403);}
 private async tables(db:Db){const [r]=await db.query<any[]>("SELECT to_regclass('subscriber_club_config') AS config,to_regclass('subscriber_club_members') AS members,to_regclass('product_reviews') AS reviews,to_regclass('products') AS products,to_regclass('affiliates') AS affiliate,to_regclass('native_club_reviews_pilot_brands') AS pilot");return r[0]??{};}
 private async pilot(db:Db,s:Scope,t:any){if(process.env.NATIVE_CLUB_REVIEWS_ENABLED!=="true"||!t.pilot)return false;const [r]=await db.query<any[]>("SELECT enabled FROM native_club_reviews_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",[s.userId,s.brandId]);return r.length===1&&r[0].enabled===true;}
 private async write(db:Db,s:Scope,t:any){if(!await this.pilot(db,s,t))fail("pilot_disabled",403);}
 private async config(db:Db,s:Scope,lock=false){const [r]=await db.query<any[]>("SELECT * FROM subscriber_club_config WHERE brand_id=?"+(lock?" FOR UPDATE":""),[s.brandId]);if(r.length>1)fail("data_conflict",409);return configView(r[0],s.brandId);}
 private async stats(db:Db,s:Scope){const [r]=await db.query<any[]>("SELECT COUNT(*)::int total,COUNT(*) FILTER (WHERE status='active')::int active,COUNT(*) FILTER (WHERE affiliate_id IS NOT NULL)::int with_affiliate,COUNT(*) FILTER (WHERE joined_at>=CURRENT_TIMESTAMP-INTERVAL '7 days')::int joined_7d FROM subscriber_club_members WHERE brand_id=?",[s.brandId]);return r[0];}
 async club(s:Scope){return this.tx(async db=>{await this.brand(db,s);const t=await this.tables(db);if(!t.config||!t.members)fail("club_unavailable",503);return {...await this.config(db,s),stats:await this.stats(db,s),mutation_enabled:await this.pilot(db,s,t)};});}
 async saveClub(s:Scope,raw:any){keys(raw,["revision","confirm","config"]);if(!revision(raw.revision)||raw.confirm!==true)fail("confirmation_required");const next=clubConfigInput(raw.config);return this.tx(async db=>{await this.brand(db,s,true);const t=await this.tables(db);if(!t.config||!t.members)fail("club_unavailable",503);await this.write(db,s,t);const current=await this.config(db,s,true);if(current.revision!==raw.revision)fail("revision_conflict",409);if(!current.editable)fail("legacy_config_read_only",409);
 const args=[next.enabled,next.name,next.tagline||null,next.description||null,...cols.map(k=>JSON.stringify(next[k]))];
 if(current.exists)await db.query("UPDATE subscriber_club_config SET enabled=?,name=?,tagline=?,description=?,"+cols.map(k=>k+"_json=?::jsonb").join(",")+",updated_at=CURRENT_TIMESTAMP WHERE brand_id=?",[...args,s.brandId]);
 else await db.query("INSERT INTO subscriber_club_config(id,brand_id,enabled,name,tagline,description,"+cols.map(k=>k+"_json").join(",")+") VALUES (?,?,?,?,?,?,"+cols.map(()=>"?::jsonb").join(",")+")",[randomUUID(),s.brandId,...args]);
 return {...await this.config(db,s),stats:await this.stats(db,s),mutation_enabled:true};
 });}
 private memberSelect(t:any){return "SELECT m.id,m.name,m.phone,m.email,m.affiliate_id,m.status,m.joined_at,m.source,m.updated_at,"+(t.affiliate?"a.display_name":"NULL")+" AS affiliate_name FROM subscriber_club_members m "+(t.affiliate?"LEFT JOIN affiliates a ON a.id=m.affiliate_id AND a.brand_id=m.brand_id ":"")+"WHERE m.brand_id=?";}
 async members(s:Scope,raw:any){const input=listInput(raw,"member");return this.tx(async db=>{await this.brand(db,s);const t=await this.tables(db);if(!t.members)fail("club_unavailable",503);let extra="",args:any[]=[s.brandId];if(input.status!=="all"){extra+=" AND m.status=?";args.push(input.status);}
 if(input.search){extra+=" AND (m.name ILIKE ? OR m.phone ILIKE ? OR m.email ILIKE ?";args.push(like(input.search),like(input.search),like(input.search));const digits=input.search.replace(/\D/g,"");if(digits){extra+=" OR m.phone_digits ILIKE ?";args.push(like(digits));}extra+=")";}
 const [r]=await db.query<any[]>(this.memberSelect(t)+extra+" ORDER BY m.joined_at DESC,m.id LIMIT 51 OFFSET ?",[...args,input.offset]);const [n]=await db.query<any[]>("SELECT COUNT(*)::int total FROM subscriber_club_members m WHERE m.brand_id=?"+extra,args);return {members:r.slice(0,50).map(memberView),total:Number(n[0]?.total??0),more:r.length>50,mutation_enabled:await this.pilot(db,s,t)};});}
 async memberStatus(s:Scope,raw:any){keys(raw,["id","revision","status","confirm"]);if(!id(raw.id)||!revision(raw.revision)||raw.confirm!==true)fail("confirmation_required");const next=status(raw.status,false,"member");return this.tx(async db=>{await this.brand(db,s,true);const t=await this.tables(db);if(!t.members)fail("club_unavailable",503);await this.write(db,s,t);const [r]=await db.query<any[]>(this.memberSelect(t)+" AND m.id=? FOR UPDATE OF m",[s.brandId,raw.id]);if(r.length!==1)fail("not_found",404);if(hash(r[0])!==raw.revision)fail("revision_conflict",409);
 if(r[0].status!==next)await db.query("UPDATE subscriber_club_members SET status=?,cancelled_at=CASE WHEN ?='cancelled' THEN CURRENT_TIMESTAMP ELSE NULL END,updated_at=CURRENT_TIMESTAMP WHERE id=? AND brand_id=?",[next,next,raw.id,s.brandId]);
 const [row]=await db.query<any[]>(this.memberSelect(t)+" AND m.id=?",[s.brandId,raw.id]);return {member:memberView(row[0]),stats:await this.stats(db,s)};});}
 private reviewSelect(){return "SELECT r.id,r.product_id,p.name AS product_name,r.customer_name,r.rating,r.comment,r.verified_purchase,r.status,r.created_at,r.moderated_at FROM product_reviews r JOIN products p ON p.id=r.product_id AND p.brand_id=r.brand_id WHERE p.user_id=? AND p.brand_id=? AND r.brand_id=?";}
 async reviews(s:Scope,raw:any){const input=listInput(raw,"review");return this.tx(async db=>{await this.brand(db,s);const t=await this.tables(db);if(!t.reviews||!t.products)fail("reviews_unavailable",503);const base=[s.userId,s.brandId,s.brandId],args:any[]=[...base];let extra="";if(input.status!=="all"){extra+=" AND r.status=?";args.push(input.status);}if(input.search){extra+=" AND (r.customer_name ILIKE ? OR p.name ILIKE ? OR r.comment ILIKE ?)";args.push(like(input.search),like(input.search),like(input.search));}
 const [r]=await db.query<any[]>(this.reviewSelect()+extra+" ORDER BY r.created_at DESC,r.id LIMIT 51 OFFSET ?",[...args,input.offset]);const [stats]=await db.query<any[]>("SELECT COUNT(*)::int total,COUNT(*) FILTER (WHERE r.status='pending')::int pending,COUNT(*) FILTER (WHERE r.status='approved')::int approved,COUNT(*) FILTER (WHERE r.status='rejected')::int rejected,AVG(r.rating) FILTER (WHERE r.status='approved')::float average FROM product_reviews r JOIN products p ON p.id=r.product_id AND p.brand_id=r.brand_id WHERE p.user_id=? AND p.brand_id=? AND r.brand_id=?",base);return {reviews:r.slice(0,50).map(reviewView),more:r.length>50,stats:stats[0],mutation_enabled:await this.pilot(db,s,t)};});}
 async moderate(s:Scope,raw:any){keys(raw,["id","revision","status","confirm"]);if(!id(raw.id)||!revision(raw.revision)||raw.confirm!==true)fail("confirmation_required");const next=status(raw.status,false,"review");return this.tx(async db=>{await this.brand(db,s,true);const t=await this.tables(db);if(!t.reviews||!t.products)fail("reviews_unavailable",503);await this.write(db,s,t);const args=[s.userId,s.brandId,s.brandId,raw.id];const [r]=await db.query<any[]>(this.reviewSelect()+" AND r.id=? FOR UPDATE OF r,p",args);if(r.length!==1)fail("not_found",404);if(hash(r[0])!==raw.revision)fail("revision_conflict",409);
 if(r[0].status!==next){await db.query("UPDATE product_reviews SET status=?,moderated_at=CURRENT_TIMESTAMP WHERE id=? AND brand_id=? AND product_id=?",[next,raw.id,s.brandId,r[0].product_id]);const [a]=await db.query<any[]>("SELECT COUNT(*)::int n,COALESCE(AVG(rating),0)::float avg FROM product_reviews WHERE product_id=? AND brand_id=? AND status='approved'",[r[0].product_id,s.brandId]);await db.query("UPDATE products SET reviews_count=?,reviews_avg=?,updated_at=CURRENT_TIMESTAMP WHERE id=? AND brand_id=? AND user_id=?",[Number(a[0].n),Math.round(Number(a[0].avg)*100)/100,r[0].product_id,s.brandId,s.userId]);}
 const [row]=await db.query<any[]>(this.reviewSelect()+" AND r.id=?",args);return {review:reviewView(row[0])};});}
}
