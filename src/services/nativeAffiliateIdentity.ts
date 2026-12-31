import {PUSH_EVENT_SEED} from "../config/push-events";
export type IdentityScope={owner:string,brand:string,actor:string,credential:string};
export type IdentityRows=(sql:string,params:unknown[])=>Promise<Record<string,any>[]>;
export class AffiliateIdentityError extends Error{
  constructor(public status:number, public code:string){super(code);}
}
const fail=(status:number,code:string):never=>{throw new AffiliateIdentityError(status,code);};
const text=(v:unknown,cap=200):string=>typeof v==="string"?v.slice(0,cap):"";
const flag=(v:unknown)=>v===true||v===1||v==="1";
const integer=(v:unknown,def=0,cap=1000)=>{const n=Number(v);return Number.isInteger(n)&&n>=0?Math.min(n,cap):def;};
const date=(v:unknown)=>v instanceof Date?v.toISOString():text(v,64)||null;
const mask=(v:unknown)=>{const d=text(v,80).replace(/\D/g,"");return d.length>=4?"•••• "+d.slice(-4):null;};
const safeStatus=(v:unknown)=>["connected","disconnected","connecting","error","qr"].includes(text(v))?text(v):"unknown";
const ids=(s:IdentityScope)=>[s.owner,s.brand,s.actor,s.credential];
const sessionWhere="w.created_by=? AND w.brand_id=? AND w.owner_actor_id=? AND w.owner_type='affiliate'";
const sessionParams=(s:IdentityScope)=>[s.owner,s.brand,s.actor];
export function identityScope(user:any,header:unknown):IdentityScope{
  if(user?.credential_type!=="afiliado")fail(403,"affiliate_scope_required");
  const s={owner:text(user.owner_user_id,128),brand:text(user.brand_id,128),actor:text(user.userId,128),credential:text(user.credential_id,128)};
  if(Object.values(s).some(v=>!v)||typeof header!=="string"||header!==s.brand)fail(403,"affiliate_scope_required");
  return s;
}
export class NativeAffiliateIdentity{
  constructor(private db:IdentityRows){}
  private async actor(s:IdentityScope){
    const result=await this.db(`SELECT a.id AS affiliate_id,a.display_name,a.phone,a.document,a.city,a.region,a.bio,a.social_instagram,a.social_whatsapp,a.avatar_url,a.status,c.email,b.name AS brand_name
      FROM affiliate_app_credentials c JOIN affiliates a ON a.credential_id=c.id AND a.owner_user_id=c.owner_user_id AND a.brand_id=c.brand_id AND a.affiliate_user_id=c.affiliate_user_id
      JOIN brand_units b ON b.id=c.brand_id AND b.user_id=c.owner_user_id
      JOIN users u ON u.id=c.affiliate_user_id AND u.is_active=TRUE
      JOIN affiliate_program_config p ON p.owner_user_id=c.owner_user_id AND p.brand_id=c.brand_id AND p.is_enabled=TRUE
      WHERE c.owner_user_id=? AND c.brand_id=? AND c.affiliate_user_id=? AND c.id=? AND c.is_active=TRUE AND c.credential_type='afiliado' AND b.status='active' AND a.status='active' LIMIT 2`,ids(s));
    if(result.length!==1)fail(403,"affiliate_scope_required");
    return result[0];
  }
  async profile(s:IdentityScope){
    const a=await this.actor(s);
    return {profile:{display_name:text(a.display_name,120),email:text(a.email,190),phone:text(a.phone,30),document:mask(a.document),city:text(a.city,120),region:text(a.region,120),bio:text(a.bio,400),
      social_instagram:text(a.social_instagram,120),social_whatsapp:text(a.social_whatsapp,30),avatar_registered:!!text(a.avatar_url,500),status:text(a.status,32),brand_name:text(a.brand_name,120)}};
  }
  async connections(s:IdentityScope){
    const a=await this.actor(s);
    const result=await this.db(`SELECT w.id,w.name,w.phone,w.status,w.created_at,w.last_connected_at FROM whatsapp_instances w WHERE ${sessionWhere} ORDER BY w.created_at DESC,w.id DESC LIMIT 100`,sessionParams(s));
    const phone=text(a.social_whatsapp||a.phone,30).replace(/\D/g,"");
    return {registered_number:mask(phone),number_registered:phone.length>=10&&phone.length<=15,source:"database_snapshot",instances:result.map(w=>({id:text(w.id,128),name:text(w.name,120),phone:mask(w.phone),status:safeStatus(w.status),created_at:date(w.created_at),last_connected_at:date(w.last_connected_at)}))};
  }
  async conversations(s:IdentityScope,opts:any){
    await this.actor(s);
    const offset=integer(opts?.offset,0,10000),limit=integer(opts?.limit,40,50)||40;
    const instance=text(opts?.instance_id,128);
    const filter=instance?" AND w.id=?":"";
    const rs=await this.db(`SELECT c.id,c.contact_name,c.contact_phone,c.status,c.last_message_text,c.last_message_at,c.last_message_from_me,c.unread_count,c.is_group,w.id AS instance_id,w.name AS instance_name
      FROM whatsapp_conversations c JOIN whatsapp_instances w ON w.id=c.instance_id
      WHERE ${sessionWhere}${filter} ORDER BY c.last_message_at DESC NULLS LAST,c.id DESC LIMIT ? OFFSET ?`,
      [...sessionParams(s),...(instance?[instance]:[]),limit+1,offset]);
    return {offset,has_more:rs.length>limit,conversations:rs.slice(0,limit).map(c=>({id:text(c.id,128),contact_name:text(c.contact_name,120)||"Contato",phone:mask(c.contact_phone),status:text(c.status,32),last_message:text(c.last_message_text,300),last_message_at:date(c.last_message_at),last_from_me:flag(c.last_message_from_me),unread_count:integer(c.unread_count,0,100000),is_group:flag(c.is_group),instance_id:text(c.instance_id,128),instance_name:text(c.instance_name,120)}))};
  }
  async conversation(s:IdentityScope,id:string,offsetRaw:unknown){
    await this.actor(s);
    if(!id||id.length>128)fail(404,"conversation_unavailable");
    const rs=await this.db(`SELECT c.id,c.contact_name,c.contact_phone,c.status,c.unread_count,c.is_group,w.id AS instance_id,w.name AS instance_name FROM whatsapp_conversations c JOIN whatsapp_instances w ON w.id=c.instance_id WHERE ${sessionWhere} AND c.id=? LIMIT 2`,[...sessionParams(s),id]);
    if(rs.length!==1)fail(404,"conversation_unavailable");
    const c=rs[0],offset=integer(offsetRaw,0,10000);
    const messages=await this.db(`SELECT m.id,m.from_me,m.message_type,m.message_text,m.status,m.message_timestamp,m.created_at
      FROM whatsapp_messages m JOIN whatsapp_conversations c ON c.id=m.conversation_id AND c.instance_id=m.instance_id AND c.remote_jid=m.remote_jid
      JOIN whatsapp_instances w ON w.id=c.instance_id WHERE ${sessionWhere} AND c.id=? ORDER BY COALESCE(m.message_timestamp,m.created_at) DESC,m.id DESC LIMIT 51 OFFSET ?`,[...sessionParams(s),id,offset]);
    return {conversation:{id:text(c.id,128),contact_name:text(c.contact_name,120)||"Contato",phone:mask(c.contact_phone),status:text(c.status,32),unread_count:integer(c.unread_count,0,100000),is_group:flag(c.is_group),instance_id:text(c.instance_id,128),instance_name:text(c.instance_name,120)},
      offset,has_more:messages.length>50,messages:messages.slice(0,50).reverse().map(m=>({id:text(m.id,128),from_me:flag(m.from_me),type:text(m.message_type,32),text:text(m.message_text,4000),status:text(m.status,32),timestamp:date(m.message_timestamp||m.created_at)}))};
  }
  async alerts(s:IdentityScope,archived:boolean){
    const a=await this.actor(s);
    // No null-brand records, raw metadata or untrusted deep links.
    const [app,distribution]=await Promise.all([
      this.db(`SELECT id,event,title,message,priority,category,is_read,is_archived,action_required,created_at FROM notifications WHERE user_id=? AND brand_id=? AND app_target='affiliate' AND is_archived=? ORDER BY created_at DESC,id DESC LIMIT 101`,[s.actor,s.brand,archived]).catch(()=>null),
      archived?Promise.resolve([]):this.db(`SELECT id,alert_type,title,body,severity,is_read,created_at FROM affiliate_alerts WHERE owner_user_id=? AND brand_id=? AND affiliate_user_id=? AND affiliate_id=? ORDER BY created_at DESC,id DESC LIMIT 101`,[s.owner,s.brand,s.actor,a.affiliate_id]).catch(()=>null)
    ]);
    const alerts=[...(app||[]).map(r=>({id:text(r.id,128),source:"app",category:text(r.category,64),title:text(r.title,190),body:text(r.message,2000),priority:text(r.priority,32),is_read:flag(r.is_read),is_archived:flag(r.is_archived),action_required:flag(r.action_required),created_at:date(r.created_at)})),...(distribution||[]).map(r=>({id:text(r.id,128),source:"distribution",category:text(r.alert_type,64),title:text(r.title,190),body:text(r.body,500),priority:text(r.severity,32),is_read:flag(r.is_read),is_archived:false,action_required:false,created_at:date(r.created_at)}))].sort((l,r)=>String(r.created_at||"").localeCompare(String(l.created_at||"")));
    return {alerts:alerts.slice(0,100),has_more:alerts.length>100,sources:{app:app!==null,distribution:distribution!==null}};
  }
  async preferences(s:IdentityScope){
    await this.actor(s);
    // Existing event-level preferences belong to this account across brands, not to a specific brand.
    // Read-only exact account context; no device tokens or raw settings. Drafts are brand-scoped.
    const stored=await this.db(`SELECT event_key,push_enabled,in_app_enabled,sound_enabled,silent_hours_enabled FROM notification_user_preferences WHERE user_id=? AND app_context='affiliate' LIMIT 250`,[s.actor]).catch(()=>null);
    const catalog=await this.db(`SELECT event_key,name,category,default_priority,can_push,can_sound,can_be_disabled_by_user,is_active FROM notification_event_types WHERE app_target='affiliate' AND is_active=TRUE LIMIT 250`,[]).catch(()=>null);
    const rows=new Map((stored||[]).map(r=>[String(r.event_key),r]));
    const configured=new Map((catalog||[]).map(r=>[String(r.event_key),r]));
    const defs=PUSH_EVENT_SEED.filter(d=>d.app_context==="affiliate").map(d=>{
      const r=rows.get(d.event_key),g=configured.get(d.event_key),mandatory=d.mandatory||g?.can_be_disabled_by_user===false;
      return {key:d.event_key,label:text(g?.name,190)||d.label,category:text(g?.category,64)||d.category,priority:text(g?.default_priority,32)||d.default_priority,mandatory,
        push_allowed:!g||flag(g.can_push),sound_allowed:!g||flag(g.can_sound),
        push:mandatory||((!g||flag(g.can_push))&&(r?flag(r.push_enabled):d.default_enabled)),
        in_app:mandatory||(r?flag(r.in_app_enabled):d.default_enabled),sound:(!g||flag(g.can_sound))&&(r?flag(r.sound_enabled):d.default_enabled),quiet:r?flag(r.silent_hours_enabled):true,stored:!!r};
    });
    return {events:defs,account_preferences_available:stored!==null,catalog_available:catalog!==null,scope:"account_affiliate_read_only",push_permission:"not_checked"};
  }
}
