export type AffiliateCommerceScope = {ownerUserId:string;brandId:string;affiliateUserId:string;credentialId:string};
export type AffiliateCommerceDb = (sql:string, params?:unknown[])=>Promise<Record<string,unknown>[]>;
type Row=Record<string,unknown>;
export class AffiliateCommerceError extends Error{constructor(public status:number,public code:string){super(code);}}
const str=(v:unknown)=>typeof v==="string"?v:"";
const number=(v:unknown)=>{const n=Number(v);return Number.isFinite(n)?n:0;};
const id=(v:unknown)=>typeof v==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(v);
const money=(v:unknown)=>Math.round(number(v)*100)/100;
const inRange=(v:unknown,max:number)=>Number.isInteger(Number(v))&&Number(v)>0&&Number(v)<=max;
const date=(v:unknown)=>v instanceof Date?v.toISOString():typeof v==="string"?v:null;
const status=(v:unknown)=>str(v).slice(0,60);
export class NativeAffiliatePortalCommerce {
 constructor(private db:AffiliateCommerceDb){}
 private async affiliate(s:AffiliateCommerceScope){
  if(![s.ownerUserId,s.brandId,s.affiliateUserId,s.credentialId].every(id))throw new AffiliateCommerceError(403,"affiliate_scope_required");
  const rows=await this.db(`SELECT a.id,a.total_clicks,a.total_commission,a.rank_position,a.commission_pct,
     to_jsonb(a)->>'commission_mode' AS commission_mode,to_jsonb(a)->>'commission_value' AS commission_value,
     (NULLIF(BTRIM(a.pix_key),'') IS NOT NULL) AS has_pix,
     NULLIF(BTRIM(a.coupon_code),'') AS coupon
     FROM affiliates a JOIN brand_units b ON b.id=a.brand_id AND b.user_id=a.owner_user_id AND b.status='active'
     WHERE a.owner_user_id=? AND a.brand_id=? AND a.affiliate_user_id=? AND a.credential_id=? AND a.status='active'`,
     [s.ownerUserId,s.brandId,s.affiliateUserId,s.credentialId]);
  if(rows.length!==1||!id(rows[0].id))throw new AffiliateCommerceError(403,"affiliate_scope_required");
  return rows[0];
 }
 private scope(s:AffiliateCommerceScope,a:Row){return [s.ownerUserId,s.brandId,a.id];}
 private async finance(s:AffiliateCommerceScope,a:Row){
  const scope=this.scope(s,a);
  const [sum]=await this.db(`SELECT
    COALESCE(SUM(commission_amount) FILTER(WHERE commission_status='pending'),0) AS pending,
    COALESCE(SUM(commission_amount) FILTER(WHERE commission_status='approved'),0) AS approved,
    COALESCE(SUM(commission_amount) FILTER(WHERE commission_status='paid'),0) AS sale_paid,
    COUNT(*) AS conversions,
    COUNT(*) FILTER(WHERE order_status IN ('pending','processing')) AS progress,
    COALESCE(SUM(order_total) FILTER(WHERE order_status NOT IN ('cancelled','cancelado','estornado','abandonado')),0) AS attributed_value
    FROM affiliate_sales WHERE owner_user_id=? AND brand_id=? AND affiliate_id=?`,scope);
  const [payments]=await this.db(`SELECT
    COALESCE(SUM(amount) FILTER(WHERE status IN ('requested','processing')),0) AS reserved,
    COALESCE(SUM(amount) FILTER(WHERE status='paid'),0) AS paid,
    COUNT(*) FILTER(WHERE status NOT IN ('requested','processing','paid','rejected','cancelled','canceled','denied','failed')) AS unknown_status
    FROM affiliate_payouts WHERE owner_user_id=? AND brand_id=? AND affiliate_id=?`,scope);
  const config=await this.db(`SELECT min_withdrawal,payment_days,default_commission_pct,
    to_jsonb(c)->>'default_commission_mode' AS commission_mode,
    to_jsonb(c)->>'default_commission_value' AS commission_value
    FROM affiliate_program_config c WHERE owner_user_id=? AND brand_id=?`,[s.ownerUserId,s.brandId]);
  const cfg=config.length===1?config[0]:null;
  const [availability]=await this.db("SELECT to_regclass('affiliate_programs') IS NOT NULL AND to_regclass('affiliate_program_enrollments') IS NOT NULL AS present");
  const programs=availability?.present===true?await this.db(`SELECT p.id,p.name,p.commission_mode,p.commission_value,p.min_withdrawal,p.payment_days,
      LEFT(COALESCE(p.commission_rules,''),1800) AS rules
      FROM affiliate_program_enrollments e JOIN affiliate_programs p ON p.id=e.program_id AND p.owner_user_id=e.owner_user_id AND p.brand_id=e.brand_id
      WHERE e.owner_user_id=? AND e.brand_id=? AND e.affiliate_id=? AND e.affiliate_user_id=? AND e.status='active' AND e.resources_unlocked_at IS NOT NULL AND p.status='active'
      ORDER BY p.name,p.id LIMIT 100`,[...scope,s.affiliateUserId]):[];

  // Conservative legacy formula: approved ledger less paid AND reserved payouts.
  // If sales are already marked paid, avoid pretending these two ledgers reconcile.
  const mismatch=money(sum.sale_paid)>0||number(payments.unknown_status)>0||money(sum.approved)<money(payments.paid)+money(payments.reserved);
  const available=mismatch?null:Math.max(0,money(number(sum.approved)-number(payments.paid)-number(payments.reserved)));
  const payoutRows=await this.db(`SELECT id,amount,status,created_at,paid_at FROM affiliate_payouts
   WHERE owner_user_id=? AND brand_id=? AND affiliate_id=? ORDER BY created_at DESC,id LIMIT 100`,scope);
  const sales=await this.db(`SELECT id,order_id,order_total,commission_amount,order_status,commission_status,created_at,
   to_jsonb(s)->>'program_id' AS program_id FROM affiliate_sales s WHERE owner_user_id=? AND brand_id=? AND affiliate_id=?
   ORDER BY created_at DESC,id LIMIT 100`,scope);
  return {pending:money(sum.pending),approved:money(sum.approved),available,accumulated:money(a.total_commission),
   reserved:money(payments.reserved),paid:money(payments.paid),needs_reconciliation:mismatch,
   has_pix:a.has_pix===true,min_withdrawal:cfg?money(cfg.min_withdrawal):null,payment_days:cfg?number(cfg.payment_days):null,
   config_available:cfg!==null,programs_available:availability?.present===true,
   programs:programs.map(p=>({id:str(p.id),name:str(p.name),mode:str(p.commission_mode),value:number(p.commission_value),min_withdrawal:money(p.min_withdrawal),payment_days:number(p.payment_days),rules:str(p.rules)})),
   conversions:number(sum.conversions),orders_in_progress:number(sum.progress),
   attributed_value:money(sum.attributed_value),clicks:number(a.total_clicks),rank_position:number(a.rank_position)||null,
   commission:{mode:str(a.commission_mode)||str(cfg?.commission_mode)||"percentage",value:a.commission_value!=null?number(a.commission_value):a.commission_pct!=null?number(a.commission_pct):cfg?.commission_value!=null?number(cfg.commission_value):cfg?number(cfg.default_commission_pct):null,source:"legacy_reference_only"},
   payouts:payoutRows.map(p=>({id:str(p.id),amount:money(p.amount),status:status(p.status),created_at:date(p.created_at),paid_at:date(p.paid_at)})),
   sales:sales.map(r=>({id:str(r.id),order_id:str(r.order_id),program_id:str(r.program_id),order_total:money(r.order_total),commission_amount:money(r.commission_amount),order_status:status(r.order_status),commission_status:status(r.commission_status),created_at:date(r.created_at)})),
   payout_execution_enabled:false,pix_write_enabled:false};
 }
 async getFinance(s:AffiliateCommerceScope){return this.finance(s,await this.affiliate(s));}
 async getOverview(s:AffiliateCommerceScope){return this.finance(s,await this.affiliate(s));}
 async getOrders(s:AffiliateCommerceScope,pageRaw:unknown,filterRaw:unknown){
  const a=await this.affiliate(s),page=inRange(pageRaw,10000)?Number(pageRaw):1;
  const filter=["all","open","awaiting","completed","cancelled"].includes(str(filterRaw))?str(filterRaw):"all";
  const scope=this.scope(s,a);
  // Coupon-only attribution is permitted only for a non-empty, unambiguous code in the EXACT org/brand;
  // an explicitly different sales owner always overrides coupon matching. No checkout URLs/tokens.
  const from=`FROM commerce_orders o WHERE o.user_id=? AND o.brand_id=? AND (
    EXISTS(SELECT 1 FROM affiliate_sales x WHERE x.order_id=o.id AND x.owner_user_id=? AND x.brand_id=? AND x.affiliate_id=?)
    OR (NULLIF(BTRIM(o.cupom_codigo),'') IS NOT NULL AND UPPER(BTRIM(o.cupom_codigo))=UPPER(CAST(? AS text))
      AND (SELECT COUNT(*) FROM affiliates p WHERE p.owner_user_id=? AND p.brand_id=? AND UPPER(BTRIM(p.coupon_code))=UPPER(CAST(? AS text)))=1
      AND NOT EXISTS(SELECT 1 FROM affiliate_sales t WHERE t.order_id=o.id AND t.owner_user_id=? AND t.brand_id=? AND t.affiliate_id<>?)
    ))`;
  const p=[s.ownerUserId,s.brandId,...scope,a.coupon||null,s.ownerUserId,s.brandId,a.coupon||null,s.ownerUserId,s.brandId,a.id];
  const [summary]=await this.db(`SELECT COUNT(*) AS total,
   COUNT(*) FILTER(WHERE status_pedido::text NOT IN ('entregue','cancelado','estornado','abandonado')) AS open,
   COUNT(*) FILTER(WHERE status_pedido::text IN ('criado','aguardando_pagamento')) AS awaiting,
   COUNT(*) FILTER(WHERE status_pedido::text='entregue') AS completed,
   COALESCE(SUM(valor_total) FILTER(WHERE status_pedido::text NOT IN ('cancelado','estornado','abandonado')),0) AS order_value ${from}`,p);
  const filterSql:Record<string,string>={all:"",open:" AND o.status_pedido::text NOT IN ('entregue','cancelado','estornado','abandonado')",awaiting:" AND o.status_pedido::text IN ('criado','aguardando_pagamento')",completed:" AND o.status_pedido::text='entregue'",cancelled:" AND o.status_pedido::text IN ('cancelado','estornado','abandonado')"};
  const rows=await this.db(`SELECT o.id,o.valor_total,o.status_pedido,o.forma_pagamento,o.data_criacao,
   (SELECT COUNT(*) FROM commerce_order_items i WHERE i.order_id=o.id) AS items_count,
   COALESCE((SELECT jsonb_agg(to_jsonb(t)) FROM (SELECT nome,quantidade,valor_unitario,valor_total FROM commerce_order_items i WHERE i.order_id=o.id ORDER BY i.id LIMIT 8)t),'[]'::jsonb) AS items
   ${from}${filterSql[filter]} ORDER BY o.data_criacao DESC,o.id LIMIT 26 OFFSET ?`,[...p,(page-1)*25]);
  return {orders:rows.slice(0,25).map(r=>({id:str(r.id),total:money(r.valor_total),status:status(r.status_pedido),payment_method:status(r.forma_pagamento),created_at:date(r.data_criacao),items_count:number(r.items_count),items:r.items})),summary:{total:number(summary.total),open:number(summary.open),awaiting:number(summary.awaiting),completed:number(summary.completed),order_value:money(summary.order_value)},page,more:rows.length>25,filter,execution_enabled:false};
 }
 async getCatalog(s:AffiliateCommerceScope,searchRaw:unknown,pageRaw:unknown){
  await this.affiliate(s);
  const page=inRange(pageRaw,10000)?Number(pageRaw):1,search=str(searchRaw).trim().slice(0,120);
  const rows=await this.db(`SELECT id,name,price,promo_price,unit FROM products WHERE user_id=? AND brand_id=? AND active=TRUE
   AND (?='' OR POSITION(LOWER(?) IN LOWER(name))>0) ORDER BY name,id LIMIT 51 OFFSET ?`,[s.ownerUserId,s.brandId,search,search,(page-1)*50]);
  return {products:rows.slice(0,50).map(r=>({id:str(r.id),name:str(r.name),price:money(r.price),promo_price:r.promo_price==null?null:money(r.promo_price),unit:str(r.unit)})),page,more:rows.length>50,pricing:"catalog_reference_only"};
 }
}
