import {queryOne} from "../config/database";
import {reportPeriod, ReportingZone} from "./nativeDashboard";

export type OrderScope={userId:string;brandId:string};
export const orderStatuses=["criado","novo","aguardando_pagamento","pago","em_preparacao","em_entrega","entregue","cancelado","estornado","abandonado"];
export const methods=["pix","cartao","boleto","desconhecido"];
export type OrderFilters={days:number;zone:ReportingZone;status:string;search:string;payment:string;paymentState:string;page:number};
export function parseOrderFilters(q:Record<string,unknown>):OrderFilters{
 const s=(k:string,f:string)=>{const v=q[k]??f;if(typeof v!=="string")throw Error("invalid_filter");return v.trim();};
 const days=Number(s("days","30")),zone=s("zone","America/Sao_Paulo") as ReportingZone;
 reportPeriod(days,zone);
 const status=s("status",""),payment=s("payment",""),paymentState=s("payment_state",""),search=s("search",""),page=Number(s("page","1"));
 if((status&&!orderStatuses.includes(status))||(payment&&!methods.includes(payment))||(paymentState&&!["pending","marked_paid","review","refund_recorded","closed"].includes(paymentState))||search.length>100||!Number.isInteger(page)||page<1||page>10000)throw Error("invalid_filter");
 return {days,zone,status,payment,paymentState,search,page};
}
const orderFields=`o.id,o.customer_name,o.created_at,o.status_pedido::text AS canonical_status,
  CASE WHEN o.status_pedido IN ('cancelado','estornado','abandonado') THEN o.status_pedido::text
       WHEN COALESCE(m.business_status::text,o.status_pedido::text) IN ('criado','novo') THEN 'novo'
       ELSE COALESCE(m.business_status::text,o.status_pedido::text,'desconhecido') END AS business_status,
  m.payment_status AS metadata_payment_status,m.delivery_status,
  o.data_pagamento, o.forma_pagamento::text AS payment_method,
  COALESCE(NULLIF(m.channel,''),o.origem::text,'não informado') AS channel,
  ROUND(o.valor_total*100)::bigint AS total_cents,
  CASE WHEN o.status_pedido='estornado' THEN 'refund_recorded'
       WHEN o.status_pedido IN ('cancelado','abandonado') AND (m.payment_status='paid' OR o.data_pagamento IS NOT NULL) THEN 'review'
       WHEN o.status_pedido='pago' AND o.data_pagamento IS NOT NULL
        AND (m.order_id IS NULL OR (m.payment_status='paid' AND m.business_status<>'cancelado')) THEN 'marked_paid'
       WHEN o.status_pedido IN ('criado','aguardando_pagamento') AND o.data_pagamento IS NULL AND m.payment_status IS DISTINCT FROM 'paid' AND m.business_status IS DISTINCT FROM 'cancelado' THEN 'pending'
       WHEN o.status_pedido IN ('cancelado','abandonado') THEN 'closed'
       ELSE 'review' END AS payment_state`;
const from=`FROM commerce_orders o LEFT JOIN order_management_meta m ON m.order_id=o.id
 AND m.user_id=o.user_id AND m.brand_id=o.brand_id WHERE o.user_id=? AND o.brand_id=?`;
export class NativeOrdersStore{
 constructor(private one:typeof queryOne=queryOne){}
 private scope(s:OrderScope){if(!s.userId||!s.brandId)throw Error("scope_required");return [s.userId,s.brandId];}
 async list(s:OrderScope,f:OrderFilters,now=new Date()){
  const p=reportPeriod(f.days,f.zone,now),args=[...this.scope(s),p.start_utc,p.end_exclusive_utc];
  const filters:string[]=[];
  if(f.status){filters.push("business_status=?");args.push(f.status==='criado'?'novo':f.status);}
  if(f.payment){filters.push("payment_method=?");args.push(f.payment);}
  if(f.paymentState){filters.push("payment_state=?");args.push(f.paymentState);}
  if(f.search){
    const ref=f.search.replace(/^#/,"").replace(/-/g,"").toLowerCase();
    filters.push("position(lower(?) in lower(COALESCE(customer_name,'')))>0 OR position(lower(?) in lower(id))>0"+(/^[a-z0-9]{1,64}$/.test(ref)?" OR position(? in lower(regexp_replace(id,'[^a-zA-Z0-9]','','g')))=1":""));
    args.push(f.search,f.search);if(/^[a-z0-9]{1,64}$/.test(ref))args.push(ref);
  }
  const where=filters.length?" WHERE "+filters.map(x=>"("+x+")").join(" AND "):"";
  const data=await this.one(`WITH cohort AS (SELECT ${orderFields} ${from} AND o.created_at>=? AND o.created_at<?),
   filtered AS (SELECT * FROM cohort${where}), page AS (SELECT * FROM filtered ORDER BY created_at DESC,id DESC LIMIT 25 OFFSET ?)
   SELECT (SELECT COUNT(*)::int FROM cohort) AS period_count,
   (SELECT COALESCE(SUM(total_cents),0)::bigint FROM cohort) AS placed_cents,
   (SELECT COUNT(*)::int FROM cohort WHERE payment_state='pending') AS pending_count,
   (SELECT COUNT(*)::int FROM cohort WHERE payment_state='review') AS review_count,
   (SELECT COUNT(*)::int FROM filtered) AS total,
   COALESCE((SELECT jsonb_agg(page ORDER BY created_at DESC,id DESC) FROM page),'[]'::jsonb) AS orders`,[...args,String((f.page-1)*25)]);
  return {brand_id:s.brandId,period:p,page:f.page,page_size:25,...data,confirmed_net_cents:null};
 }
 async detail(s:OrderScope,id:string,allowInbox=false){
  const scope=this.scope(s);
  const detail=await this.one(`WITH scoped AS (SELECT ${orderFields},
   o.customer_phone,o.customer_email,ROUND(o.subtotal*100)::bigint AS subtotal_cents,ROUND(o.desconto*100)::bigint AS discount_cents
   ${from} AND o.id=?),
   items AS (SELECT i.id,i.nome AS name,i.quantidade AS quantity,ROUND(i.valor_unitario*100)::bigint AS unit_cents,ROUND(i.valor_total*100)::bigint AS total_cents
     FROM commerce_order_items i JOIN scoped o ON o.id=i.order_id ORDER BY i.id LIMIT 500),
   events AS (SELECT t.status,t.event_key,t.actor_type,t.timestamp FROM order_management_timeline t JOIN scoped o ON o.id=t.order_id
     WHERE t.user_id=? AND t.brand_id=?
     UNION ALL SELECT e.event_type,e.event_type,'system',e.created_at FROM commerce_order_events e JOIN scoped o ON o.id=e.order_id),
   recent AS (SELECT * FROM events ORDER BY timestamp DESC,event_key LIMIT 100)
   SELECT (SELECT to_jsonb(scoped) FROM scoped) AS "order",
     COALESCE((SELECT jsonb_agg(items ORDER BY id) FROM items),'[]'::jsonb) AS items,
     COALESCE((SELECT jsonb_agg(recent ORDER BY timestamp DESC,event_key) FROM recent),'[]'::jsonb) AS timeline`,[...scope,id,...scope]);
  if(!detail?.order)return null;
  // Exact account only. Old owner-wide records may not be assignable to a brand.
  // Never expose provider payloads or claim settled net revenue.
  let payment_records=null;
  let payment_records_state="unavailable";
  try{
   const ledger=await this.one(`SELECT COUNT(*)::int AS records,
     COUNT(*) FILTER(WHERE status='paid')::int AS marked_paid_records,
     COUNT(*) FILTER(WHERE status='pending')::int AS pending_records,
     COUNT(*) FILTER(WHERE currency IS DISTINCT FROM 'BRL')::int AS other_currency_records
     FROM payment_transactions WHERE account_id=? AND order_id=?`,[`${s.userId}::${s.brandId}`,id]);
   if(ledger){payment_records=ledger;payment_records_state="available";}
  }catch{}
  let conversations:any[]=[],conversations_state=allowInbox?"unavailable":"disabled";
  const raw=String(detail.order.customer_phone??"");
  const phone=/^\+?[0-9 ().-]+$/.test(raw)?raw.replace(/\D/g,""):"";
  if(allowInbox&&/^[1-9][0-9]{9,14}$/.test(phone)){
   try {
    const matches=await this.one(`WITH direct AS (SELECT c.id,i.name AS instance_name,c.last_message_at
      FROM whatsapp_conversations c JOIN whatsapp_instances i ON i.id=c.instance_id
      WHERE i.created_by=? AND i.brand_id=? AND i.owner_type='admin' AND c.is_group=FALSE
      AND c.remote_jid=? AND regexp_replace(COALESCE(c.contact_phone,''),'[^0-9]','','g')=?
      AND regexp_replace(COALESCE(to_jsonb(i)->>'phone',''),'[^0-9]','','g')<>?
      ORDER BY c.last_message_at DESC NULLS LAST,c.id LIMIT 20)
      SELECT COALESCE(jsonb_agg(direct ORDER BY last_message_at DESC NULLS LAST,id),'[]'::jsonb) AS matches FROM direct`,[...scope,phone+"@s.whatsapp.net",phone,phone]);
    if(Array.isArray(matches?.matches)){conversations=matches.matches;conversations_state="available";}
   }catch{}
  }else if(allowInbox)conversations_state="no_verified_number";
  return {brand_id:s.brandId,...detail,payment_records,payment_records_state,conversations,conversations_state,conversation_phone:conversations.length?phone:null,confirmed_net_cents:null};
 }
}
