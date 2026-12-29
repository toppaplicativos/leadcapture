import {getPool} from "../config/database";
import {OrderOperationError} from "./nativeOrderOperations";

type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export type NoticeScope={userId:string;brandId:string;includeOrders:boolean};
const fail=(code:string,status=400):never=>{throw new OrderOperationError(code,status);};
const id=(v:any)=>typeof v==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(v);
const dateKey=(v:any)=>typeof v==="string"&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/.test(v)&&Number.isFinite(Date.parse(v));
const filters=["all","unread","critical","action","archived"] as const;
const categories:Record<string,string[]>={leads:["leads"],clients:["clients"],commissions:["commissions"],orders:["orders","sales"],inventory:["inventory","stock"],support:["support"],system:["system"],whatsapp:["whatsapp"],campaigns:["campaigns"],catalog:["catalog","products"],tasks:["tasks"],reports:["reports"],onboarding:["onboarding"]};
type Filter=typeof filters[number];
type Source="legacy"|"order";
const fields=(raw:any,keys:string[])=>{if(!raw||typeof raw!=="object"||Array.isArray(raw)||Object.keys(raw).some(k=>!keys.includes(k)))fail("invalid_input");};
const safe=(v:any,max:number)=>typeof v==="string"?v.replace(/[\x00-\x1f\x7f]/g," ").trim().slice(0,max):"";
const format="YYYY-MM-DD\"T\"HH24:MI:SS.US\"Z\"";
const legacyWhere=`n.user_id=? AND n.brand_id=? AND n.app_target='admin' AND n.id ~ '^[a-zA-Z0-9_-]{1,64}$'
 AND (n.expires_at IS NULL OR n.expires_at>clock_timestamp() AT TIME ZONE 'UTC')
 AND (n.store_id IS NULL OR EXISTS(SELECT 1 FROM storefront_stores s WHERE s.id=n.store_id AND s.owner_user_id=n.user_id AND s.brand_id=n.brand_id))
 AND n.created_at IS NOT NULL`;
const orderWhere=`o.user_id=? AND o.brand_id=? AND o.id ~ '^[a-zA-Z0-9_-]{1,64}$' AND o.created_at IS NOT NULL
 AND o.event IN ('awaiting_payment','paid_manual','paid_gateway_test','preparing','ready','in_transit','delivered','cancelled')
 AND EXISTS(SELECT 1 FROM native_order_control c WHERE c.order_id=o.order_id AND c.user_id=o.user_id AND c.brand_id=o.brand_id)`;
const legacySelect=`SELECT 'legacy'::text AS source,n.id::text AS id,to_char(n.created_at,'${format}') AS created_key,
  LEFT(n.title,190) AS title,LEFT(n.message,2000) AS message,
  CASE WHEN n.priority IN ('low','medium','high','critical') THEN n.priority ELSE 'medium' END AS priority,
  COALESCE(n.category,'system') AS category,LEFT(n.event,120) AS event,
  n.is_read AS is_read,n.is_archived AS is_archived,n.action_required AS action_required
  FROM notifications n WHERE ${legacyWhere}`;
const orderSelect=`SELECT 'order'::text AS source,o.id::text AS id,to_char(o.created_at AT TIME ZONE 'UTC','${format}') AS created_key,
 CASE o.event WHEN 'awaiting_payment' THEN 'Pedido recebido' WHEN 'paid_manual' THEN 'Recebimento registrado' WHEN 'paid_gateway_test' THEN 'Pagamento de teste confirmado'
 WHEN 'preparing' THEN 'Pedido em separação' WHEN 'ready' THEN 'Pedido pronto' WHEN 'in_transit' THEN 'Pedido em rota' WHEN 'delivered' THEN 'Pedido entregue' ELSE 'Pedido cancelado' END AS title,
 'Pedido '||LEFT(o.order_id,12)||' • Consulte a operação para conferir o andamento.' AS message,
 CASE WHEN o.event IN ('awaiting_payment','cancelled') THEN 'high' ELSE 'medium' END AS priority,
 'orders' AS category,o.event AS event,COALESCE(st.is_read,FALSE) AS is_read,COALESCE(st.is_archived,FALSE) AS is_archived,
 o.event='awaiting_payment' AND c.stage='awaiting_payment' AS action_required
 FROM native_order_notices o JOIN native_order_control c ON c.order_id=o.order_id AND c.user_id=o.user_id AND c.brand_id=o.brand_id LEFT JOIN native_notification_order_state st ON st.notice_id=o.id AND st.user_id=o.user_id AND st.brand_id=o.brand_id
 WHERE ${orderWhere}`;

function routeFor(category:string,event:string){
 // Never forward legacy raw deep_link, CTA URL, metadata or arbitrary entity IDs.
 if(category==="orders"||category==="sales")return "/pedidos";
 if(category==="whatsapp")return "/whatsapp";
 if(category==="leads")return ["client_replied","new_conversation"].includes(event)?"/mensagens":"/leads";
 if(category==="clients")return "/clientes";
 if(["stock","inventory"].includes(category))return "/estoque";
 if(["catalog","products"].includes(category))return "/produtos";
 return null;
}
function view(r:any){
 const category=safe(r.category,64),event=safe(r.event,120);
 return {source:r.source,id:r.id,created_at:r.created_key,title:safe(r.title,190)||"Notificação",message:safe(r.message,2000),category:category||"system",event,
  priority:r.priority,read:r.is_read===true,archived:r.is_archived===true,action_required:r.action_required===true,
  route:routeFor(category,event)};
}
function decodeCursor(value:any){
 if(value==null||value==="")return null;
 if(typeof value!=="string"||value.length>300||!/^[a-zA-Z0-9_-]+$/.test(value))fail("invalid_cursor");
 try{
  const [at,source,key,...rest]=JSON.parse(Buffer.from(value,"base64url").toString("utf8"));
  if(rest.length||!dateKey(at)||!["legacy","order"].includes(source)||!id(key))fail("invalid_cursor");
  return {at,source,key};
 }catch{fail("invalid_cursor");}
}
const cursor=(r:any)=>Buffer.from(JSON.stringify([r.created_key,r.source,r.id])).toString("base64url");
export class NativeNotifications{
 constructor(private pool=getPool){}
 private async transaction<T>(fn:(db:Db)=>Promise<T>,write=false){
  const db=await this.pool().getConnection();
  try{await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");const result=await fn(db);await db.query("COMMIT");return result;}
  catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async context(db:Db,s:NoticeScope,write=false){
  if(!id(s.userId)||!id(s.brandId))fail("brand_scope_required",403);
  const [brand]=await db.query<any[]>("SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR SHARE":""),[s.brandId,s.userId]);
  if(brand.length!==1)fail("brand_scope_required",403);
  const [tables]=await db.query<any[]>(`SELECT to_regclass('notifications') AS legacy,to_regclass('native_order_notices') AS orders,
   to_regclass('native_order_control') AS control,to_regclass('native_notification_order_state') AS state,to_regclass('native_notifications_pilot_brands') AS pilot`);
  const t=tables[0]??{};
  let legacy=false;
  if(t.legacy){
   const [columns]=await db.query<any[]>(`SELECT COUNT(*)::int AS count FROM pg_attribute WHERE attrelid=to_regclass('notifications') AND attnum>0 AND NOT attisdropped
    AND attname IN ('id','user_id','brand_id','app_target','store_id','expires_at','created_at','updated_at','read_at','title','message','priority','category','event','is_read','is_archived','action_required')`);
   const [storeTable]=await db.query<any[]>("SELECT to_regclass('storefront_stores') AS present");
   legacy=Number(columns[0]?.count)===17&&!!storeTable[0]?.present;
  }
  const orders=s.includeOrders&&!!t.orders&&!!t.control&&!!t.state;
  let mutation=false;
  if(t.pilot&&process.env.NATIVE_NOTIFICATIONS_ENABLED==="true"){
   const [pilot]=await db.query<any[]>("SELECT enabled FROM native_notifications_pilot_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),[s.userId,s.brandId]);
   mutation=pilot.length===1&&pilot[0].enabled===true;
  }
  return {legacy,orders,mutation,sources:{legacy:legacy?"available":"unavailable",order:s.includeOrders?(orders?"available":"unavailable"):"module_disabled"}};
 }
 async list(s:NoticeScope,raw:any){
  fields(raw,["filter","search","cursor","category"]);
  const filter=(raw.filter??"all") as Filter,query=raw.search??"",category=raw.category??"";
  if(typeof category!=="string"||category&&!Object.prototype.hasOwnProperty.call(categories,category)||!filters.includes(filter)||typeof query!=="string"||query.length>120||/[\x00-\x1f\x7f]/.test(query))fail("invalid_filter");
  const after=decodeCursor(raw.cursor);
  return this.transaction(async db=>{
   const ctx=await this.context(db,s),sources=ctx.sources;
   if(!ctx.legacy&&!ctx.orders)fail("notifications_unavailable",503);
   const segments=[],args=[];
   if(ctx.legacy){segments.push(legacySelect);args.push(s.userId,s.brandId);}
   if(ctx.orders){segments.push(orderSelect);args.push(s.userId,s.brandId);}
   const base=" FROM ("+segments.join(" UNION ALL ")+") notices ";
   const [now]=await db.query<any[]>(`SELECT to_char(clock_timestamp() AT TIME ZONE 'UTC','${format}') AS as_of`);
   const [counts]=await db.query<any[]>(`SELECT COUNT(*) FILTER(WHERE NOT is_archived)::int AS all_count,
      COUNT(*) FILTER(WHERE NOT is_archived AND NOT is_read)::int AS unread,
      COUNT(*) FILTER(WHERE NOT is_archived AND priority='critical')::int AS critical,
      COUNT(*) FILTER(WHERE NOT is_archived AND action_required)::int AS action,
      COUNT(*) FILTER(WHERE is_archived)::int AS archived`+base,args);
   let where=filter==="archived"?"is_archived":"NOT is_archived";
   if(filter==="unread")where+=" AND NOT is_read";
   if(filter==="critical")where+=" AND priority='critical'";
   if(filter==="action")where+=" AND action_required";
   const find=query.trim();
   const params=[...args] as any[];
   if(category){const valid=categories[category];where+=" AND category IN ("+valid.map(()=>"?").join(",")+")";params.push(...valid);}
   if(find){where+=" AND position(lower(?) in lower(title||' '||message))>0";params.push(find);}
   if(after){where+=" AND (created_key,source,id)<(?,?,?)";params.push(after.at,after.source,after.key);}
   const [rows]=await db.query<any[]>("SELECT *"+base+"WHERE "+where+" ORDER BY created_key DESC,source DESC,id DESC LIMIT 26",params);
   const page=rows.slice(0,25),c=counts[0];
   return {filter,category,as_of:now[0].as_of,sources,mutation_enabled:ctx.mutation,
    counts:{all:Number(c.all_count),unread:Number(c.unread),critical:Number(c.critical),action:Number(c.action),archived:Number(c.archived)},
    items:page.map(view),next_cursor:rows.length>25?cursor(page.at(-1)):null};
  });
 }
 async summary(s:NoticeScope,raw:any){
  fields(raw,[]);
  return this.transaction(async db=>{
   const ctx=await this.context(db,s);if(!ctx.legacy&&!ctx.orders)fail("notifications_unavailable",503);
   let unread=0;
   if(ctx.legacy){
    const [r]=await db.query<any[]>(`SELECT COUNT(*)::int AS count FROM notifications n WHERE ${legacyWhere} AND NOT n.is_read AND NOT n.is_archived`,[s.userId,s.brandId]);
    unread+=Number(r[0]?.count??0);
   }
   if(ctx.orders){
    const [r]=await db.query<any[]>(`SELECT COUNT(*)::int AS count FROM native_order_notices o
     LEFT JOIN native_notification_order_state st ON st.notice_id=o.id AND st.user_id=o.user_id AND st.brand_id=o.brand_id
     WHERE ${orderWhere} AND NOT COALESCE(st.is_read,FALSE) AND NOT COALESCE(st.is_archived,FALSE)`,[s.userId,s.brandId]);
    unread+=Number(r[0]?.count??0);
   }
   return {unread,sources:ctx.sources,partial:Object.values(ctx.sources).includes("unavailable")};
  });
 }
 async change(s:NoticeScope,source:Source,key:string,raw:any){
  fields(raw,["action"]);const action=raw.action;
  if(!["legacy","order"].includes(source)||!id(key)||!["read","unread","archive","restore"].includes(action))fail("invalid_input");
  return this.transaction(async db=>{
   const ctx=await this.context(db,s,true);
   if(!ctx.mutation)fail("pilot_disabled",403);
   if(source==="legacy"){
    if(!ctx.legacy)fail("notifications_unavailable",503);
    const [rows]=await db.query<any[]>(`SELECT n.id FROM notifications n WHERE ${legacyWhere} AND n.id=? FOR UPDATE OF n`,[s.userId,s.brandId,key]);
    if(rows.length!==1)fail("notice_not_found",404);
    const set=action==="read"?"is_read=TRUE,read_at=COALESCE(read_at,NOW())":action==="unread"?"is_read=FALSE,read_at=NULL":action==="archive"?"is_archived=TRUE":"is_archived=FALSE";
    await db.query(`UPDATE notifications SET ${set},updated_at=NOW() WHERE id=? AND user_id=? AND brand_id=? AND app_target='admin'`,[key,s.userId,s.brandId]);
   }else{
    if(!ctx.orders)fail("notifications_unavailable",503);
    const [rows]=await db.query<any[]>(`SELECT o.id FROM native_order_notices o WHERE ${orderWhere} AND o.id=? FOR SHARE OF o`,[s.userId,s.brandId,key]);
    if(rows.length!==1)fail("notice_not_found",404);
    const change=action==="read"?"is_read=TRUE,read_at=COALESCE(native_notification_order_state.read_at,NOW())":action==="unread"?"is_read=FALSE,read_at=NULL":action==="archive"?"is_archived=TRUE":"is_archived=FALSE";
    await db.query(`INSERT INTO native_notification_order_state(user_id,brand_id,notice_id,is_read,is_archived,read_at)
      VALUES (?,?,?,?,?,CASE WHEN ? THEN NOW() ELSE NULL END) ON CONFLICT(user_id,brand_id,notice_id)
      DO UPDATE SET ${change},updated_at=NOW()`,[s.userId,s.brandId,key,action==="read",action==="archive",action==="read"]);
   }
   return {source,id:key,action,updated:true};
  },true);
 }
 async readAll(s:NoticeScope,raw:any){
  fields(raw,["confirm","before"]);
  if(raw.confirm!==true||!dateKey(raw.before)||Date.parse(raw.before)>Date.now()+60000||Date.parse(raw.before)<Date.now()-15*60000)fail("confirmation_required");
  return this.transaction(async db=>{
   const ctx=await this.context(db,s,true);if(!ctx.mutation)fail("pilot_disabled",403);
   let affected=0;
   if(ctx.legacy){
    const [result]=await db.query<{affectedRows:number}>(`UPDATE notifications n SET is_read=TRUE,read_at=COALESCE(read_at,NOW()),updated_at=NOW()
     WHERE ${legacyWhere} AND NOT n.is_archived AND NOT n.is_read AND n.created_at<=?::timestamptz AT TIME ZONE 'UTC'`,[s.userId,s.brandId,raw.before]);
    affected+=result.affectedRows;
   }
   if(ctx.orders){
    const [result]=await db.query<{affectedRows:number}>(`INSERT INTO native_notification_order_state(user_id,brand_id,notice_id,is_read,is_archived,read_at)
     SELECT o.user_id,o.brand_id,o.id,TRUE,FALSE,NOW() FROM native_order_notices o LEFT JOIN native_notification_order_state st ON st.user_id=o.user_id AND st.brand_id=o.brand_id AND st.notice_id=o.id
     WHERE ${orderWhere} AND NOT COALESCE(st.is_read,FALSE) AND NOT COALESCE(st.is_archived,FALSE) AND o.created_at<=?::timestamptz
     ON CONFLICT(user_id,brand_id,notice_id) DO UPDATE SET is_read=TRUE,read_at=COALESCE(native_notification_order_state.read_at,NOW()),updated_at=NOW()
     WHERE NOT native_notification_order_state.is_archived AND NOT native_notification_order_state.is_read`,[s.userId,s.brandId,raw.before]);
    affected+=result.affectedRows;
   }
   if(!ctx.legacy&&!ctx.orders)fail("notifications_unavailable",503);
   return {affected,before:raw.before,sources:ctx.sources};
  },true);
 }
}
