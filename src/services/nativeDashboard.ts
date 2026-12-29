import { queryOne } from "../config/database";
export type DashboardScope={userId:string;brandId:string};
export type ReportingZone="America/Sao_Paulo"|"UTC";
export function reportPeriod(days:number,zone:ReportingZone,now=new Date()){
  if(![7,30,90].includes(days)||!["America/Sao_Paulo","UTC"].includes(zone))throw new Error("invalid_period");
  const fmt=new Intl.DateTimeFormat("en-CA",{timeZone:zone,year:"numeric",month:"2-digit",day:"2-digit",hour:"2-digit",minute:"2-digit",second:"2-digit",hourCycle:"h23"});
  const local=(d:Date)=>Object.fromEntries(fmt.formatToParts(d).map(x=>[x.type,x.value]));
  const date=(d:Date)=>d.toISOString().slice(0,10);
  const n=local(now),today=new Date(Date.UTC(+n.year,+n.month-1,+n.day));
  const start=new Date(+today-(days-1)*86400000),end=new Date(+today+86400000);
  function instant(d:Date){let guess=+d;for(let i=0;i<4;i++){const p=local(new Date(guess));const raw=Date.UTC(+p.year,+p.month-1,+p.day,+p.hour,+p.minute,+p.second);guess+=+d-raw;}return new Date(guess).toISOString();}
  return {days,zone,start:date(start),end:date(today),start_utc:instant(start),end_exclusive_utc:instant(end)};
}
type Period=ReturnType<typeof reportPeriod>;
type ModuleFlags={radar:boolean;crm:boolean;whatsapp:boolean;commerce:boolean;campaigns:boolean;affiliates:boolean};
type Atom={state:"available";data:any}|{state:"unavailable"|"disabled"};
const norm=(field:string)=>`LOWER(TRIM(COALESCE(${field}::text,'')))`;
const currentStatus=(field:string,values:string[])=>`${norm(field)} IN (${values.map(v=>"'"+v+"'").join(",")})`;
const isConverted=currentStatus("status",["converted","convertido","cliente","won","fechado"]);
const isEngaged=currentStatus("status",["contacted","contatado","contatados","contato iniciado","em contato","qualified","qualificado","interested","interessado","replied","respondeu","respondido","engajado","negotiating","negociando","em negociacao"]);
const dateBounds=(column:string)=>`${column} >= ? AND ${column} < ?`;
// The repository writes UTC timestamps; the CASE handles timestamp-with/without-time-zone explicitly.
const localDay=(column:string)=>`((CASE WHEN pg_typeof(${column})::text='timestamp without time zone'
  THEN ${column}::timestamp AT TIME ZONE 'UTC' ELSE ${column}::timestamptz END) AT TIME ZONE ?)::date`;
export class NativeDashboardStore{
  constructor(private one:typeof queryOne=queryOne){}
  private async safe(enabled:boolean,fn:()=>Promise<any>):Promise<Atom>{
    if(!enabled)return {state:"disabled"};
    try{const data=await fn();return data&&typeof data==="object"?{state:"available",data}:{state:"unavailable"};}catch{return {state:"unavailable"};}
  }
  async snapshot(s:DashboardScope,p:Period,allowed:ModuleFlags){
    if(!s.userId||!s.brandId)throw new Error("scope_required");
    const scope=[s.userId,s.brandId],period=[p.start_utc,p.end_exclusive_utc];
    // Separate cohorts, no cross-table conversion claim. Missing tables/columns fail closed.
    const [leads,clients,whatsapp,orders,campaigns,stock,catalog,affiliates]=await Promise.all([
      this.safe(allowed.radar,()=>this.one(`SELECT COUNT(*)::int AS captured,
        COUNT(*) FILTER(WHERE ${isEngaged})::int AS engaged,
        COUNT(*) FILTER(WHERE ${isConverted})::int AS converted
        FROM customers WHERE owner_user_id=? AND brand_id=? AND ${dateBounds("created_at")}`,[...scope,...period])),
      this.safe(allowed.crm,()=>this.one(`SELECT COUNT(*) FILTER(WHERE is_active=TRUE)::int AS active_now,
        COUNT(*) FILTER(WHERE ${dateBounds("created_at")})::int AS registered,
        COUNT(*) FILTER(WHERE is_active=TRUE AND status='converted')::int AS converted_now
        FROM clients WHERE user_id=? AND brand_id=?`,[...period,...scope])),
      this.safe(allowed.whatsapp,()=>this.one(`WITH owned AS (
        SELECT c.id,c.instance_id,c.remote_jid,c.unread_count FROM whatsapp_conversations c
        JOIN whatsapp_instances i ON i.id=c.instance_id
        WHERE i.created_by=? AND i.brand_id=? AND i.owner_type='admin' AND c.is_group=FALSE
        AND (c.remote_jid LIKE '%@s.whatsapp.net' OR c.remote_jid LIKE '%@lid')
      ), activity AS (
        SELECT m.conversation_id,m.from_me FROM whatsapp_messages m JOIN owned c
        ON c.id=m.conversation_id AND c.instance_id=m.instance_id AND c.remote_jid=m.remote_jid
        WHERE ${dateBounds("COALESCE(m.message_timestamp,m.created_at)")}
      ) SELECT
        (SELECT COUNT(*)::int FROM owned WHERE unread_count>0) AS unread_now,
        COUNT(DISTINCT conversation_id) FILTER(WHERE from_me=FALSE)::int AS inbound_conversations,
        COUNT(*) FILTER(WHERE from_me=FALSE)::int AS inbound_messages,
        COUNT(*) FILTER(WHERE from_me=TRUE)::int AS recorded_outbound FROM activity`,[...scope,...period])),
      this.safe(allowed.commerce,()=>this.one(`WITH scoped AS (
        SELECT o.id,o.valor_total,${localDay("o.created_at")} AS day,o.status_pedido::text AS status,
          COALESCE(NULLIF(m.channel,''),o.origem::text,'não informado') AS channel,
          CASE WHEN m.business_status='entregue' THEN TRUE ELSE FALSE END AS delivered,
          CASE WHEN o.status_pedido='pago' AND o.data_pagamento IS NOT NULL
            AND (m.order_id IS NULL OR (m.payment_status='paid' AND m.business_status<>'cancelado')) THEN TRUE ELSE FALSE END AS paid,
          CASE WHEN (o.status_pedido='pago' AND (o.data_pagamento IS NULL OR
            (m.order_id IS NOT NULL AND (m.payment_status IS DISTINCT FROM 'paid' OR m.business_status='cancelado'))))
            OR (o.status_pedido NOT IN ('pago','cancelado','estornado','abandonado') AND m.payment_status='paid')
            OR o.status_pedido IS NULL OR o.status_pedido NOT IN ('criado','aguardando_pagamento','pago','cancelado','estornado','abandonado')
            THEN TRUE ELSE FALSE END AS payment_uncertain
        FROM commerce_orders o LEFT JOIN order_management_meta m ON m.order_id=o.id
          AND m.user_id=o.user_id AND m.brand_id=o.brand_id
        WHERE o.user_id=? AND o.brand_id=? AND ${dateBounds("o.created_at")}
      ), daily AS (
        SELECT day::text AS date,COUNT(*)::int AS orders,COALESCE(ROUND(SUM(valor_total)*100),0)::bigint AS placed_cents,
          CASE WHEN BOOL_OR(payment_uncertain) THEN NULL ELSE COALESCE(ROUND(SUM(valor_total) FILTER(WHERE paid)*100),0)::bigint END AS marked_paid_cents
        FROM scoped GROUP BY day
      ), status_counts AS (
        SELECT COALESCE(status,'não informado') AS key,COUNT(*)::int AS count FROM scoped GROUP BY status
      ), channel_counts AS (
        SELECT channel AS key,COUNT(*)::int AS count FROM scoped GROUP BY channel
      ) SELECT COUNT(*)::int AS orders,
        COALESCE(ROUND(SUM(valor_total)*100),0)::bigint AS placed_cents,
        CASE WHEN COALESCE(BOOL_OR(payment_uncertain),FALSE) THEN NULL ELSE COALESCE(ROUND(SUM(valor_total) FILTER(WHERE paid)*100),0)::bigint END AS marked_paid_cents,
        COUNT(*) FILTER(WHERE paid)::int AS paid_orders,
        COUNT(*) FILTER(WHERE payment_uncertain)::int AS uncertain_payments,
        COUNT(*) FILTER(WHERE status IN ('criado','aguardando_pagamento'))::int AS pending,
        COUNT(*) FILTER(WHERE status IN ('cancelado','estornado','abandonado'))::int AS cancelled,
        COUNT(*) FILTER(WHERE delivered)::int AS delivered,
        COALESCE((SELECT jsonb_agg(d ORDER BY d.date) FROM daily d),'[]'::jsonb) AS daily,
        COALESCE((SELECT jsonb_agg(d ORDER BY d.count DESC,d.key) FROM status_counts d),'[]'::jsonb) AS statuses,
        COALESCE((SELECT jsonb_agg(d ORDER BY d.count DESC,d.key) FROM channel_counts d),'[]'::jsonb) AS channels
      FROM scoped`,[p.zone,...scope,...period])),
      this.safe(allowed.campaigns,()=>this.one(`SELECT COUNT(*) FILTER(WHERE status IN ('active','running'))::int AS active_now,
        COUNT(*) FILTER(WHERE ${dateBounds("created_at")})::int AS created FROM campaign_history WHERE user_id=? AND brand_id=?`,[...period,...scope])),
      this.safe(allowed.commerce,()=>this.one(`SELECT COUNT(*)::int AS tracked,COALESCE(SUM(stock_current),0)::bigint AS units,
        COUNT(*) FILTER(WHERE stock_available<=0)::int AS empty,
        COUNT(*) FILTER(WHERE stock_available>0 AND stock_available<=stock_min)::int AS low
        FROM inventory WHERE user_id=? AND brand_id=?`,scope)),
      this.safe(allowed.commerce,()=>this.one(`SELECT COUNT(*)::int AS products FROM products WHERE user_id=? AND brand_id=? AND active=TRUE`,scope)),
      this.safe(allowed.affiliates,()=>this.one(`SELECT COUNT(*)::int AS total,COUNT(*) FILTER(WHERE status='active')::int AS active_now
        FROM affiliates WHERE owner_user_id=? AND brand_id=?`,scope)),
    ]);
    return {brand_id:s.brandId,period:p,as_of:new Date().toISOString(),modules:{leads,clients,whatsapp,orders,campaigns,stock,catalog,affiliates},conversion:null,confirmed_net_cents:null};
  }
}
