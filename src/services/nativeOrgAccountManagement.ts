import {createHash,randomBytes,randomUUID} from "node:crypto";
import {getPool} from "../config/database";
export class OrgAccountManagementError extends Error {
 constructor(public status:number,public code:string){super(code);}
}
const fail=(status:number,code:string):never=>{throw new OrgAccountManagementError(status,code);};
export type OrgManagementScope={userId:string;brandId:string};
export type OrgPlanSummary={limit:number|null;used:number|null;multi_brand:boolean|null};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
type Raw=Record<string,unknown>;
const ownKinds=["brand_create","brand_rename","brand_archive","type_create","type_edit","type_archive","role_create","role_edit"] as const;
type Kind=typeof ownKinds[number];
const isKind=(x:unknown):x is Kind=>typeof x==="string"&&(ownKinds as readonly string[]).includes(x);
const id=(x:unknown):x is string=>typeof x==="string"&&/^[A-Za-z0-9_-]{1,100}$/.test(x);
const hex=(x:unknown):x is string=>typeof x==="string"&&/^[a-f0-9]{64}$/.test(x);
const obj=(x:unknown):Raw=>x&&typeof x==="object"&&!Array.isArray(x)?x as Raw:{};
const parse=(x:unknown):Raw=>{try{return obj(typeof x==="string"?JSON.parse(x):x);}catch{return {};}};
const hash=(x:unknown)=>createHash("sha256").update(JSON.stringify(x)).digest("hex");
const txt=(x:unknown,max:number)=>typeof x==="string"?x.slice(0,max):"";
const date=(x:unknown)=>x instanceof Date?x.toISOString():typeof x==="string"?x.slice(0,50):null;
const slug=(s:string)=>s.normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase().replace(/[^a-z0-9]+/g,"-").replace(/^-+|-+$/g,"").slice(0,120);
function fields(x:Raw,expected:string[]){if(Object.keys(x).length!==expected.length||Object.keys(x).some(k=>!expected.includes(k)))fail(400,"invalid_fields");}
function name(x:unknown,max:number):string{
 if(typeof x!=="string"||!/\S/.test(x)||x.trim().length>max||/[\x00-\x1f\x7f]/.test(x))fail(400,"invalid_name");
 return (x as string).trim();
}
function optional(x:unknown,max:number):string{
 if(typeof x!=="string"||x.length>max||/[\x00\x7f]/.test(x))fail(400,"invalid_text");
 return (x as string).trim();
}
async function rows(db:Db,sql:string,args:any[]=[]){return (await db.query<any[]>(sql,args))[0];}
async function table(db:Db,t:string){return (await rows(db,"SELECT to_regclass(?) IS NOT NULL AS exists",[t]))[0]?.exists===true;}
function brandRow(r:any){
 const v={id:txt(r.id,100),name:txt(r.name,120),slug:txt(r.slug,140),
 status:["active","archived","suspended"].includes(r.status)?r.status:"unknown",is_default:r.is_default===true,
 created_at:date(r.created_at),updated_at:date(r.updated_at)};
 return {...v,revision:hash(v)};
}
function typeRow(r:any){
 const color=typeof r.color==="string"&&/^#[0-9a-fA-F]{6}$/.test(r.color)?r.color.toLowerCase():null;
 const v={id:txt(r.id,100),name:txt(r.name,100),color,description:txt(r.description,1000),updated_at:date(r.updated_at)};
 return {...v,revision:hash(v)};
}
function roleRow(r:any,permissionIds:string[],activeMembers:number|null,blockedMembers:number|null){
 const v={id:txt(r.id,100),name:txt(r.name,120),slug:txt(r.slug,80),description:txt(r.description,1000),
 is_system:r.is_system===true,is_active:r.is_active===true,updated_at:date(r.updated_at),permission_ids:[...permissionIds].sort()};
 return {...v,revision:hash(v),active_members:activeMembers,blocked_members:blockedMembers};
}
function propView(r:any){return {id:r.proposal_id,scope_brand_id:r.scope_brand_id,kind:r.kind,target_id:r.target_id??null,
 base_revision:r.base_revision??null,revision:Number(r.revision),document:parse(r.document),...(r.kind==="brand_create"?{suggested_slug:slug(String(parse(r.document).name||""))}:{}),receipt:r.receipt,updated_at:date(r.updated_at)};}
async function liveBrand(db:Db,s:OrgManagementScope,write=false){
 if(!id(s.userId)||!id(s.brandId))fail(403,"brand_scope_required");
 const brand=(await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]))[0];
 if(!brand)fail(403,"brand_scope_required");
 const user=(await rows(db,"SELECT id FROM users WHERE id=? AND account_kind='org' AND role IN ('org','admin') AND is_active=TRUE AND COALESCE(is_super_admin,FALSE)=FALSE"+(write?" FOR UPDATE":""),[s.userId]))[0];
 if(!user)fail(403,"owner_required");
}
export class NativeOrgAccountManagement{
 constructor(private pool=getPool){}
 async assertScope(s:OrgManagementScope){const db=await this.pool().getConnection();try{await db.query("BEGIN READ ONLY");await liveBrand(db,s);await db.query("COMMIT");}catch(e){try{await db.query("ROLLBACK");}catch{}throw e;}finally{db.release();}}
 private async tx<T>(s:OrgManagementScope,write:boolean,work:(db:Db)=>Promise<T>):Promise<T>{
  if(process.env.NATIVE_ORG_ACCOUNT_MANAGEMENT_ENABLED!=="true")fail(403,"pilot_disabled");
  const db=await this.pool().getConnection();
  try{
   await db.query(write?"BEGIN":"BEGIN READ ONLY");await liveBrand(db,s,write);
   if(!await table(db,"native_org_management_pilot_users")||!await table(db,"native_org_management_proposals"))fail(503,"pilot_unavailable");
   const enabled=(await rows(db,"SELECT enabled FROM native_org_management_pilot_users WHERE user_id=?",[s.userId]))[0];
   if(enabled?.enabled!==true)fail(403,"pilot_disabled");
   const result=await work(db);await db.query("COMMIT");return result;
  }catch(e){try{await db.query("ROLLBACK");}catch{}throw e;}finally{db.release();}
 }
 private async canApplyTypes(db:Db,s:OrgManagementScope){
  if(process.env.NATIVE_ORG_CLIENT_TYPE_MUTATION_ENABLED!=="true"||process.env.NATIVE_ORG_CLIENT_TYPE_MUTATION_ENV!=="isolated_qa"||process.env.NODE_ENV==="production"||!await table(db,"native_org_management_type_receipts"))return false;
  const p=(await rows(db,"SELECT to_jsonb(p) AS data FROM native_org_management_pilot_users p WHERE user_id=?",[s.userId]))[0];
  return parse(p?.data).type_mutation_enabled===true;
 }
 private async active(db:Db,s:OrgManagementScope):Promise<string|null>{
  if(!await table(db,"user_brand_context"))return null;
  const row=(await rows(db,"SELECT c.active_brand_id FROM user_brand_context c JOIN brand_units b ON b.id=c.active_brand_id AND b.user_id=c.user_id AND b.status='active' WHERE c.user_id=?",[s.userId]))[0];
  return id(row?.active_brand_id)?row.active_brand_id:null;
 }
 private async brandList(db:Db,s:OrgManagementScope){
  const bs=(await rows(db,"SELECT id,name,slug,status,is_default,created_at,updated_at FROM brand_units WHERE user_id=? ORDER BY is_default DESC,name,id LIMIT 101",[s.userId]));
  if(bs.length>100)fail(503,"brand_list_limit");
  const active=await this.active(db,s),number=bs.filter(x=>x.status==="active").length;
  return {active_brand_id:active,brands:bs.map(r=>{const b=brandRow(r);return {...b,can_archive:b.status==="active"&&!b.is_default&&Boolean(active)&&b.id!==s.brandId&&b.id!==active&&number>1};})};
 }
 private async typeList(db:Db,s:OrgManagementScope){
  if(!await table(db,"client_types"))return {available:false,items:[],legacy_unscoped_count:null,truncated:false};
  const args=[s.userId,s.brandId],r=await rows(db,"SELECT id,name,color,description,updated_at FROM client_types WHERE user_id=? AND brand_id=? ORDER BY name,id LIMIT 101",args);
  const count=(await rows(db,"SELECT count(*) AS n FROM client_types WHERE user_id=? AND brand_id IS NULL",[s.userId]))[0];
  return {available:true,items:r.slice(0,100).map(typeRow),legacy_unscoped_count:Number(count?.n??0),truncated:r.length>100};
 }
 private async roleList(db:Db,s:OrgManagementScope){
  if(!await table(db,"roles")||!await table(db,"permissions")||!await table(db,"role_permissions"))return {available:false,roles:[],permissions:[],counts_available:false};
  const roles=await rows(db,"SELECT id,name,slug,description,is_system,is_active,updated_at FROM roles WHERE brand_id=? ORDER BY is_system DESC,name,id LIMIT 101",[s.brandId]);
  if(roles.length>100)fail(503,"role_list_limit");
  const perm=await rows(db,"SELECT id,resource,action,description FROM permissions ORDER BY resource,action,id LIMIT 301");
  if(perm.length>300)fail(503,"permission_list_limit");
  const links=await rows(db,"SELECT rp.role_id,rp.permission_id FROM role_permissions rp JOIN roles r ON r.id=rp.role_id WHERE r.brand_id=?",[s.brandId]);
  const countsAvailable=await table(db,"user_brand_roles"), counts=countsAvailable?await rows(db,"SELECT ubr.role_id,count(*) FILTER (WHERE COALESCE(ubr.is_blocked,FALSE)=FALSE) AS active,count(*) FILTER (WHERE COALESCE(ubr.is_blocked,FALSE)=TRUE) AS blocked FROM user_brand_roles ubr JOIN roles r ON r.id=ubr.role_id AND r.brand_id=ubr.brand_id WHERE ubr.brand_id=? GROUP BY ubr.role_id",[s.brandId]):[];
  return {available:true,counts_available:countsAvailable,permissions:perm.map(x=>({id:txt(x.id,100),resource:txt(x.resource,80),action:txt(x.action,80),description:txt(x.description,300)})),
   roles:roles.map(r=>{const c=counts.find(x=>x.role_id===r.id);return roleRow(r,links.filter(x=>x.role_id===r.id).map(x=>String(x.permission_id)),countsAvailable?Number(c?.active??0):null,countsAvailable?Number(c?.blocked??0):null);})};
 }
 async snapshot(s:OrgManagementScope,plan:OrgPlanSummary){return this.tx(s,false,async db=>{
  const b=await this.brandList(db,s),types=await this.typeList(db,s),team=await this.roleList(db,s);
  const proposals=await rows(db,"SELECT proposal_id,scope_brand_id,kind,target_id,base_revision,revision,document,receipt,updated_at FROM native_org_management_proposals WHERE user_id=? AND (kind IN ('brand_create','brand_rename','brand_archive') OR scope_brand_id=?) ORDER BY updated_at DESC,proposal_id LIMIT 101",[s.userId,s.brandId]);
  const applied=await table(db,"native_org_management_type_receipts")?await rows(db,"SELECT proposal_id,proposal_revision,receipt,result FROM native_org_management_type_receipts WHERE user_id=? AND brand_id=?",[s.userId,s.brandId]):[];
  return {brand_id:s.brandId,mode:"private_proposal",execution_enabled:false,type_mutation_enabled:await this.canApplyTypes(db,s),...b,types,team,plan,
    proposals:proposals.slice(0,100).map(p=>{const r=applied.find(x=>x.proposal_id===p.proposal_id);return {...propView(p),...(r?{applied:{receipt:r.receipt,result:parse(r.result),proposal_revision:Number(r.proposal_revision)}}:{})};}),proposals_truncated:proposals.length>100};
 });}
 async save(s:OrgManagementScope,raw:unknown){
  const x=obj(raw);fields(x,["id","kind","target_id","base_revision","revision","document"]);
  if(!id(x.id)||!isKind(x.kind)||typeof x.revision!=="number"||!Number.isSafeInteger(x.revision)||x.revision<0)fail(400,"invalid_request");
  const kind=x.kind as Kind,proposalId=x.id as string,revision=x.revision as number;
  const creating=kind.endsWith("_create");
  if(creating?(x.target_id!==null||x.base_revision!==null):(!id(x.target_id)||!hex(x.base_revision)))fail(400,"invalid_target");
  const target=x.target_id as string|null,base=x.base_revision as string|null,d=obj(x.document);
  let document:Raw;
  if(kind==="brand_create"||kind==="brand_rename"){fields(d,["name"]);document={name:name(d.name,120)};if(kind==="brand_create"&&!slug(String(document.name)))fail(400,"invalid_slug");}
  else if(kind==="brand_archive"||kind==="type_archive"){fields(d,["reason"]);document={reason:name(d.reason,500)};}
  else if(kind==="type_create"||kind==="type_edit"){fields(d,["name","color","description"]);if(typeof d.color!=="string"||!/^#[0-9a-fA-F]{6}$/.test(d.color))fail(400,"invalid_color");document={name:name(d.name,100),color:(d.color as string).toLowerCase(),description:optional(d.description,1000)};}
  else {fields(d,["name","description","permission_ids"]);if(!Array.isArray(d.permission_ids)||d.permission_ids.length>100||!d.permission_ids.every(id)||new Set(d.permission_ids).size!==d.permission_ids.length)fail(400,"invalid_permissions");
   document={name:name(d.name,120),description:optional(d.description,1000),permission_ids:[...(d.permission_ids as string[])].sort()};}
  const fingerprint=hash({kind,target,base,document});
  return this.tx(s,true,async db=>{
   const own=kind.startsWith("brand_"),existing=(await rows(db,"SELECT proposal_id,scope_brand_id,kind,target_id,base_revision,revision,document,fingerprint,receipt,updated_at FROM native_org_management_proposals WHERE user_id=? AND proposal_id=? FOR UPDATE",[s.userId,proposalId]))[0];
   if(existing&&(!own&&existing.scope_brand_id!==s.brandId||existing.kind!==kind||(existing.target_id??null)!==target))fail(409,"proposal_conflict");
   if(existing&&Number(existing.revision)===revision+1&&existing.fingerprint===fingerprint)return propView(existing);
   if(Number(existing?.revision??0)!==revision)fail(409,"revision_conflict");
   if(existing&&await table(db,"native_org_management_type_receipts")&&(await rows(db,"SELECT 1 FROM native_org_management_type_receipts WHERE user_id=? AND brand_id=? AND proposal_id=?",[s.userId,s.brandId,proposalId]))[0])fail(409,"already_applied");
   // Compare *canonical* source revision separately from the private draft revision.
   if(kind==="brand_create"){
    const candidate=slug(String(document.name));
    const duplicate=(await rows(db,"SELECT 1 FROM brand_units WHERE lower(slug)=? LIMIT 1",[candidate]))[0];
    const storeKnown=await table(db,"storefront_stores");
    if(duplicate||(storeKnown&&(await rows(db,"SELECT 1 FROM storefront_stores WHERE lower(slug)=? LIMIT 1",[candidate]))[0]))fail(409,"slug_in_use");
   }else if(kind==="brand_rename"||kind==="brand_archive"){
    const b=await this.brandList(db,s),item=b.brands.find(x=>x.id===target);
    if(!item||item.status!=="active")throw new OrgAccountManagementError(404,"target_unavailable");
    if(item.revision!==base)fail(409,"source_changed");
    if(kind==="brand_archive"&&!item.can_archive)fail(409,"archive_protected");
   }else if(kind.startsWith("type_")){
    const t=await this.typeList(db,s);if(!t.available)fail(503,"types_unavailable");
    if(kind!=="type_create"){const current=t.items.find(x=>x.id===target);if(!current)throw new OrgAccountManagementError(404,"target_unavailable");if(current.revision!==base)fail(409,"source_changed");}
    if(kind!=="type_archive"){
     const duplicate=(await rows(db,"SELECT 1 FROM client_types WHERE user_id=? AND brand_id=? AND lower(name)=lower(?) AND id<>? LIMIT 1",[s.userId,s.brandId,document.name,target??""]))[0];
     if(duplicate)fail(409,"name_in_use");
    }
   }else{
    const t=await this.roleList(db,s);if(!t.available)fail(503,"roles_unavailable");
    if(kind==="role_edit"){const current=t.roles.find(x=>x.id===target);if(!current||current.is_system)throw new OrgAccountManagementError(404,"target_unavailable");if(current.revision!==base)fail(409,"source_changed");}
    if((document.permission_ids as string[]).some(x=>!t.permissions.some(p=>p.id===x)))fail(400,"invalid_permissions");
    if(t.roles.some(r=>r.id!==target&&r.name.toLowerCase()===String(document.name).toLowerCase()))fail(409,"name_in_use");
   }
   if(!existing){const n=(await rows(db,"SELECT count(*) AS n FROM native_org_management_proposals WHERE user_id=?",[s.userId]))[0];if(Number(n?.n)>=100)fail(409,"proposal_limit");}
   const receipt=randomBytes(16).toString("hex");
   await db.query("INSERT INTO native_org_management_proposals(user_id,proposal_id,scope_brand_id,kind,target_id,base_revision,revision,document,fingerprint,receipt) VALUES(?,?,?,?,?,?,?,?::jsonb,?,?) ON CONFLICT(user_id,proposal_id) DO UPDATE SET base_revision=excluded.base_revision,revision=excluded.revision,document=excluded.document,fingerprint=excluded.fingerprint,receipt=excluded.receipt,updated_at=now()",[s.userId,proposalId,existing?.scope_brand_id??s.brandId,kind,target,base,revision+1,JSON.stringify(document),fingerprint,receipt]);
   const saved=(await rows(db,"SELECT proposal_id,scope_brand_id,kind,target_id,base_revision,revision,document,receipt,updated_at FROM native_org_management_proposals WHERE user_id=? AND proposal_id=?",[s.userId,proposalId]))[0];return propView(saved);
  });
 }
 async applyType(s:OrgManagementScope,raw:unknown){
  const x=obj(raw);fields(x,["proposal_id","revision","proposal_receipt","confirm_qa"]);
  if(!id(x.proposal_id)||typeof x.revision!=="number"||!Number.isSafeInteger(x.revision)||x.revision<1||
      typeof x.proposal_receipt!=="string"||!(/^[a-f0-9]{32}$/).test(x.proposal_receipt)||x.confirm_qa!==true)fail(400,"invalid_request");
  return this.tx(s,true,async db=>{
   if(!await this.canApplyTypes(db,s))fail(403,"type_mutation_disabled");
   const args=[s.userId,s.brandId,x.proposal_id];
   const old=(await rows(db,"SELECT proposal_revision,proposal_receipt,receipt,result FROM native_org_management_type_receipts WHERE user_id=? AND brand_id=? AND proposal_id=?",args))[0];
   if(old){
    if(Number(old.proposal_revision)!==x.revision||old.proposal_receipt!==x.proposal_receipt)fail(409,"already_applied");
    return {receipt:old.receipt,proposal_id:x.proposal_id,proposal_revision:Number(old.proposal_revision),result:parse(old.result),type_mutation:"qa_only"};
   }
   const p=(await rows(db,"SELECT kind,target_id,base_revision,revision,document,receipt FROM native_org_management_proposals WHERE user_id=? AND scope_brand_id=? AND proposal_id=? FOR UPDATE",args))[0];
   if(!p||!["type_create","type_edit"].includes(p.kind))fail(404,"proposal_unavailable");
   if(Number(p.revision)!==x.revision||p.receipt!==x.proposal_receipt)fail(409,"revision_conflict");
   if(!await table(db,"client_types"))fail(503,"types_unavailable");
   const d=parse(p.document);fields(d,["name","color","description"]);
   const label=name(d.name,100),description=optional(d.description,1000);
   if(typeof d.color!=="string"||!/^#[0-9a-fA-F]{6}$/.test(d.color))fail(400,"invalid_color");
   const color=String(d.color).toLowerCase(),target=p.kind==="type_edit"?String(p.target_id??""):randomUUID();
   if(!id(target))fail(400,"invalid_target");
   if(p.kind==="type_edit"){
    const current=(await rows(db,"SELECT id,name,color,description,updated_at FROM client_types WHERE id=? AND user_id=? AND brand_id=? FOR UPDATE",[target,s.userId,s.brandId]))[0];
    if(!current)fail(404,"target_unavailable");
    if(typeRow(current).revision!==p.base_revision)fail(409,"source_changed");
   }
   // Old account-wide client types may appear in the legacy UI; do not
   // create a second option with the same name even though its data is hidden.
   if((await rows(db,"SELECT 1 FROM client_types WHERE user_id=? AND (brand_id=? OR brand_id IS NULL) AND lower(name)=lower(?) AND id<>? LIMIT 1",[s.userId,s.brandId,label,target]))[0])fail(409,"name_in_use");
   if(p.kind==="type_create"){
    await db.query("INSERT INTO client_types(id,user_id,brand_id,name,color,description) VALUES(?,?,?,?,?,?)",[target,s.userId,s.brandId,label,color,description||null]);
   }else{
    await db.query("UPDATE client_types SET name=?,color=?,description=?,updated_at=now() WHERE id=? AND user_id=? AND brand_id=?",[label,color,description||null,target,s.userId,s.brandId]);
   }
   const row=(await rows(db,"SELECT id,name,color,description,updated_at FROM client_types WHERE id=? AND user_id=? AND brand_id=?",[target,s.userId,s.brandId]))[0];
   if(!row)fail(503,"type_mutation_unconfirmed");
   const result=typeRow(row),receipt=randomBytes(16).toString("hex");
   await db.query("INSERT INTO native_org_management_type_receipts(user_id,brand_id,proposal_id,proposal_revision,proposal_receipt,receipt,result) VALUES(?,?,?,?,?,?,?::jsonb)",[...args,x.revision,x.proposal_receipt,receipt,JSON.stringify(result)]);
   return {receipt,proposal_id:x.proposal_id,proposal_revision:x.revision,result,type_mutation:"qa_only"};
  });
 }

}
