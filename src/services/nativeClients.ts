import { createHash } from "crypto";
import { query, queryOne, getPool } from "../config/database";
import { NativeInboxError, InboxScope, directReplyPhone } from "./nativeInbox";

const scope = "user_id=? AND brand_id=?";
const args = (s:InboxScope)=>[s.userId,s.brandId];
const statuses = ["new","contacted","replied","negotiating","converted","lost","inactive"];
const fields = ["name","phone","email","address","city","state","zip_code","notes","status","client_type","tags"] as const;
const projection = "id,name,phone,email,address,city,state,zip_code,notes,status,client_type,tags,source,created_at,updated_at,is_active";
const hash = (v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const revision = (row:any)=>hash(fields.map(k=>row[k]).concat([row.is_active,row.updated_at]));
const output = (row:any)=>({...row,revision:revision(row)});
const digits=(v:unknown)=>String(v??"").replace(/\D/g,"");
function validId(v:unknown){return typeof v==="string"&&/^[a-zA-Z0-9_-]{1,100}$/.test(v);}
function fail(code:string,status=400):never{throw new NativeInboxError(code,status);}
const text=(v:unknown,max:number,required=false)=>{
  if(v==null&&!required)return null;
  if(typeof v!=="string"||v.length>max||required&&!v.trim())fail("invalid_client");
  return v.trim()||null;
};
export function parseClient(raw:any){
  if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!fields.includes(k as any)))fail("invalid_client");
  const name=text(raw.name,255,true),phone=text(raw.phone,20),email=text(raw.email,255);
  if(phone&&(!/^\+?[0-9 ().-]+$/.test(phone)||digits(phone).length<8||digits(phone).length>15))fail("invalid_phone");
  if(email&&!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))fail("invalid_email");
  const status=raw.status;
  if(!statuses.includes(status))fail("invalid_status");
  if(!Array.isArray(raw.tags)||raw.tags.length>25)fail("invalid_tags");
  const tags=[...new Set(raw.tags.map((v:unknown)=>text(v,60,true)))];
  return {name,phone,email,address:text(raw.address,500),city:text(raw.city,100),state:text(raw.state,50),zip_code:text(raw.zip_code,10),notes:text(raw.notes,6000),status,client_type:text(raw.client_type,100),tags};
}
const typeProjection="id,name,description,color,icon,updated_at";
const typeOutput=(row:any)=>({...row,revision:hash(row)});
const scopedId=(s:InboxScope,op:unknown,kind:string)=>{
  if(typeof op!=="string"||!/^[0-9a-f]{32}$/.test(op))fail("invalid_operation");
  const h=hash([s.userId,s.brandId,kind,op]);return h.slice(0,8)+"-"+h.slice(8,12)+"-"+h.slice(12,16)+"-"+h.slice(16,20)+"-"+h.slice(20,32);
};
export function parseClientType(raw:any){
  if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!["name","description","color"].includes(k)))fail("invalid_type");
  const name=text(raw.name,100,true),description=text(raw.description,500),color=text(raw.color,7);
  if(color&&!/^#[0-9a-f]{6}$/i.test(color))fail("invalid_color");
  return {name,description,color};
}
export class NativeClientsStore {
  constructor(private blocked:(phone:unknown,email:unknown)=>Promise<boolean>){}
  async types(s:InboxScope){
    const rows=await query<any[]>(`SELECT ${typeProjection} FROM client_types WHERE ${scope} ORDER BY name,id LIMIT 500`,args(s));
    return rows.map(typeOutput);
  }
  async list(s:InboxScope,o:{search:string,status:string,type:string,city:string,tag:string,offset:number}){
    let where=scope+" AND is_active=TRUE";const a:any[]=args(s);
    if(o.search){const t="%"+o.search+"%";where+=" AND (name ILIKE ? OR phone ILIKE ? OR email ILIKE ? OR city ILIKE ?)";a.push(t,t,t,t);}
    if(o.status){where+=" AND status=?";a.push(o.status);}
    if(o.type){where+=" AND client_type=?";a.push(o.type);}
    if(o.city){where+=" AND city=?";a.push(o.city);}
    if(o.tag){where+=" AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(to_jsonb(tags))='array' THEN to_jsonb(tags) ELSE '[]'::jsonb END) AS tag(value) WHERE LOWER(tag.value)=LOWER(?))";a.push(o.tag);}
    const [rows,counts,filtered,types,cities]=await Promise.all([
      query<any[]>(`SELECT ${projection} FROM clients WHERE ${where} ORDER BY created_at DESC,id DESC LIMIT 41 OFFSET ?`,[...a,o.offset]),
      queryOne<any>(`SELECT COUNT(*)::int total,COUNT(*) FILTER(WHERE status='converted')::int converted,COUNT(*) FILTER(WHERE status IN ('contacted','replied','negotiating'))::int active,COUNT(*) FILTER(WHERE phone IS NOT NULL AND phone<>'')::int with_phone FROM clients WHERE ${scope} AND is_active=TRUE`,args(s)),
      queryOne<any>(`SELECT COUNT(*)::int total FROM clients WHERE ${where}`,a),
      this.types(s),
      query<any[]>(`SELECT city AS value,COUNT(*)::int count FROM clients WHERE ${scope} AND is_active=TRUE AND city IS NOT NULL AND city<>'' GROUP BY city ORDER BY count DESC,city LIMIT 80`,args(s)),
    ]);
    return {clients:rows.slice(0,40).map(output),more:rows.length>40,counts,filtered:filtered?.total??0,types,cities};
  }
  async detail(s:InboxScope,id:string){
    if(!validId(id))fail("invalid_id");
    const row=await queryOne<any>(`SELECT ${projection} FROM clients WHERE ${scope} AND id=? AND is_active=TRUE`,[...args(s),id]);
    if(!row)fail("client_not_found",404);
    return output(row);
  }
  async conversations(s:InboxScope,id:string){
    const row=await this.detail(s,id),phone=digits(row.phone);
    // An exact stored number only; never infer country/area code or match by suffix.
    if(!/^[1-9][0-9]{9,14}$/.test(phone))return [];
    const rows=await query<any[]>(`SELECT c.id,c.contact_name,c.contact_phone,c.remote_jid,c.status,c.is_group,c.last_message_at,c.unread_count,i.name AS instance_name,i.status AS instance_status,to_jsonb(i)->>'phone' AS instance_phone
      FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id
      WHERE i.created_by=? AND i.brand_id=? AND i.owner_type='admin' AND c.remote_jid=? AND regexp_replace(COALESCE(c.contact_phone,''),'[^0-9]','','g')=?
      ORDER BY c.last_message_at DESC NULLS LAST,c.id LIMIT 20`,[...args(s),phone+"@s.whatsapp.net",phone]);
    return rows.filter(c=>directReplyPhone(c)===phone).map(({instance_phone,remote_jid,is_group,...c})=>c);
  }
  async save(s:InboxScope,id:string|null,raw:any,expected:unknown,op:unknown){
    const data=parseClient(raw),create=!id,target=id??scopedId(s,op,"client");
    if(!validId(target))fail("invalid_id");
    if(!create&&typeof expected!=="string")fail("revision_required");
    if(await this.blocked(data.phone,data.email))fail("recipient_blocked",409);
    const db=await getPool().getConnection();
    try{
      await db.query("BEGIN");
      await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native-clients"]);
      const [found]=await db.query<any[]>(`SELECT ${projection} FROM clients WHERE ${scope} AND id=? FOR UPDATE`,[...args(s),target]);
      const old=found[0];
      if(create&&old){
        if(old.is_active!==true||fields.some(k=>k==="tags"?JSON.stringify(old.tags??[])!==JSON.stringify(data.tags):String(old[k]??"")!==String(data[k]??"")))fail("operation_conflict",409);
        await db.query("COMMIT");return output(old);
      }
      if(!create){
        if(!old||old.is_active!==true)fail("client_not_found",404);
        if(revision(old)!==expected)fail("revision_conflict",409);
      }
      if(data.client_type&&data.client_type!==old?.client_type){
        const [types]=await db.query<any[]>(`SELECT id FROM client_types WHERE ${scope} AND name=?`,[...args(s),data.client_type]);
        if(!types.length)fail("type_not_found",409);
      }
      if(create||digits(old?.phone)!==digits(data.phone)||String(old?.email??"").toLowerCase()!==String(data.email??"").toLowerCase()){
        const [duplicates]=await db.query<any[]>(`SELECT id FROM clients WHERE ${scope} AND is_active=TRUE AND id<>? AND ((?<>'' AND regexp_replace(COALESCE(phone,''),'[^0-9]','','g')=?) OR (?<>'' AND LOWER(COALESCE(email,''))=?)) LIMIT 1`,
          [...args(s),target,digits(data.phone),digits(data.phone),String(data.email??"").toLowerCase(),String(data.email??"").toLowerCase()]);
        if(duplicates.length)fail("duplicate_client",409);
      }
      const values=fields.map(k=>k==="tags"?JSON.stringify(data.tags):data[k]);
      if(create)await db.query(`INSERT INTO clients (id,user_id,brand_id,${fields.join(",")},source,is_active) VALUES (?,?,?,${fields.map(()=>"?").join(",")},'manual',TRUE)`,[target,...args(s),...values]);
      else await db.query(`UPDATE clients SET ${fields.map(k=>k+"=?").join(",")},updated_at=NOW() WHERE ${scope} AND id=?`,[...values,...args(s),target]);
      const [rows]=await db.query<any[]>(`SELECT ${projection} FROM clients WHERE ${scope} AND id=?`,[...args(s),target]);
      await db.query("COMMIT");return output(rows[0]);
    }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
  }
  async archive(s:InboxScope,id:string,expected:unknown){
    if(!validId(id)||typeof expected!=="string")fail("invalid_id");
    const db=await getPool().getConnection();
    try{
      await db.query("BEGIN");
      const [rows]=await db.query<any[]>(`SELECT ${projection} FROM clients WHERE ${scope} AND id=? AND is_active=TRUE FOR UPDATE`,[...args(s),id]);
      if(!rows[0])fail("client_not_found",404);
      if(revision(rows[0])!==expected)fail("revision_conflict",409);
      await db.query(`UPDATE clients SET is_active=FALSE,updated_at=NOW() WHERE ${scope} AND id=?`,[...args(s),id]);
      await db.query("COMMIT");
    }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
  }
  async saveType(s:InboxScope,id:string|null,raw:any,op:unknown,expected:unknown){
    const input=parseClientType(raw),target=id??scopedId(s,op,"type");
    if(!validId(target))fail("invalid_id");
    const db=await getPool().getConnection();
    try{
      await db.query("BEGIN");
      await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native-clients"]);
      const [found]=await db.query<any[]>(`SELECT ${typeProjection} FROM client_types WHERE ${scope} AND id=? FOR UPDATE`,[...args(s),target]);
      const old=found[0];
      if(id){
        if(!old)fail("type_not_found",404);
        if(typeOutput(old).revision!==expected)fail("revision_conflict",409);
        // Type names are referenced by legacy customer/order/store records; keep stable.
        if(old.name!==input.name)fail("type_name_locked",409);
        await db.query(`UPDATE client_types SET description=?,color=?,updated_at=NOW() WHERE ${scope} AND id=?`,[input.description,input.color,...args(s),target]);
      }else if(old){
        if(old.name!==input.name||old.description!==input.description||old.color!==input.color)fail("operation_conflict",409);
      }else{
        const [dups]=await db.query<any[]>(`SELECT id FROM client_types WHERE ${scope} AND LOWER(name)=LOWER(?)`,[...args(s),input.name]);
        if(dups.length)fail("type_exists",409);
        await db.query(`INSERT INTO client_types (id,user_id,brand_id,name,description,color) VALUES (?,?,?,?,?,?)`,[target,...args(s),input.name,input.description,input.color]);
      }
      const [rows]=await db.query<any[]>(`SELECT ${typeProjection} FROM client_types WHERE ${scope} AND id=?`,[...args(s),target]);
      await db.query("COMMIT");return typeOutput(rows[0]);
    }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
  }
}
