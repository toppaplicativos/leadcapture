import {createHash,randomUUID} from "crypto";
import {getPool,query,queryOne} from "../config/database";
import {NativeOrderOperations} from "./nativeOrderOperations";
import type {OrderScope} from "./nativeOrders";
export class InventoryError extends Error{constructor(public code:string,public status=400){super(code);}}
const fail=(c:string,status=400):never=>{throw new InventoryError(c,status);};
const id=(x:unknown):x is string=>typeof x==="string"&&/^[a-zA-Z0-9_-]{1,64}$/.test(x);
const op=(x:unknown):x is string=>typeof x==="string"&&/^[a-f0-9]{32}$/.test(x);
const hash=(x:any)=>createHash("sha256").update(JSON.stringify(x)).digest("hex");
const scope=(s:OrderScope)=>{if(!s.userId||!s.brandId)fail("scope_required",403);return [s.userId,s.brandId];};
const integer=(x:any)=>x!==null&&x!==undefined&&x!==""&&Number.isSafeInteger(Number(x))&&Number(x)>=0&&Number(x)<=2147483647;
export function inventoryFilters(q:Record<string,unknown>){
 const search=q.q??"",status=q.status??"",page=Number(q.page??"1");
 if(typeof search!=="string"||search.length>100||typeof status!=="string"||!["","normal","low","empty","review","untracked","specialized","legacy"].includes(status)||!Number.isInteger(page)||page<1||page>10000||q.page!==undefined&&typeof q.page!=="string")fail("invalid_filter");
 return {search:String(search).trim(),status:String(status),page};
}
export const stockGuardCheck=`SELECT COUNT(*)::int AS installed FROM pg_trigger t WHERE t.tgname='native_stock_guard' AND t.tgenabled IN ('O','A') AND NOT t.tgisinternal AND t.tgrelid IN(to_regclass('products'),to_regclass('commerce_products'),to_regclass('inventory'),to_regclass('stock_reservations'),to_regclass('stock_movements'),to_regclass('inventory_movements'))`;
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
const stats=`WITH own_products AS (
 SELECT p.id,p.name,p.unit,p.type,p.active,p.stock_quantity AS catalog_available,p.stock_threshold_low AS catalog_min,p.stock_status AS catalog_status,
 p.user_id,p.brand_id,COALESCE(p.metadata_json->>'availability_mode','') AS availability_mode,
 EXISTS(SELECT 1 FROM product_variants v WHERE v.product_id=p.id AND v.is_active=TRUE) AS variants,FALSE AS legacy
 FROM products p WHERE p.user_id=? AND p.brand_id=? AND (p.type IN ('physical','physical_product') OR p.stock_quantity IS NOT NULL OR EXISTS(SELECT 1 FROM inventory i WHERE i.product_id=p.id AND i.user_id=p.user_id AND i.brand_id=p.brand_id))
 UNION ALL
 SELECT i.product_id,COALESCE(MAX(c.nome),'Registro de estoque sem produto'), 'unidade','legacy',COALESCE(BOOL_OR(c.ativo::text IN ('true','1')),FALSE),NULL::integer,NULL::integer,NULL::text,i.user_id,i.brand_id,'',FALSE,TRUE
 FROM inventory i LEFT JOIN commerce_products c ON c.id=i.product_id AND c.user_id=i.user_id AND c.brand_id=i.brand_id
 WHERE i.user_id=? AND i.brand_id=? AND NOT EXISTS(SELECT 1 FROM products p WHERE p.id=i.product_id AND p.user_id=i.user_id AND p.brand_id=i.brand_id)
 GROUP BY i.product_id,i.user_id,i.brand_id
), joined AS (
 SELECT p.*,i.inv_count,i.foreign_inventory,i.stock_current,i.stock_reserved,i.stock_available,i.stock_min,
 r.reserved_sum,r.reservation_count,r.foreign_reservations,r.unlinked_reservations,r.invalid_reservations,
 m.mirror_count,m.foreign_mirror,m.mirror_available
 FROM own_products p
 LEFT JOIN LATERAL (SELECT COUNT(*) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id)::int AS inv_count,
 COUNT(*) FILTER(WHERE i.user_id IS DISTINCT FROM p.user_id OR i.brand_id IS DISTINCT FROM p.brand_id)::int AS foreign_inventory,
 MIN(i.stock_current) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS stock_current,
 MIN(i.stock_reserved) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS stock_reserved,
 MIN(i.stock_available) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS stock_available,
 MIN(i.stock_min) FILTER(WHERE i.user_id=p.user_id AND i.brand_id=p.brand_id) AS stock_min
 FROM inventory i WHERE i.product_id=p.id) i ON TRUE
 LEFT JOIN LATERAL (SELECT COALESCE(SUM(r.quantity) FILTER(WHERE r.user_id=p.user_id AND r.brand_id=p.brand_id),0)::bigint AS reserved_sum,
 COUNT(*) FILTER(WHERE r.user_id=p.user_id AND r.brand_id=p.brand_id)::int AS reservation_count,
 COUNT(*) FILTER(WHERE r.user_id IS DISTINCT FROM p.user_id OR r.brand_id IS DISTINCT FROM p.brand_id)::int AS foreign_reservations,
 COUNT(*) FILTER(WHERE r.user_id=p.user_id AND r.brand_id=p.brand_id AND o.id IS NULL)::int AS unlinked_reservations,
 COUNT(*) FILTER(WHERE r.user_id=p.user_id AND r.brand_id=p.brand_id AND (r.quantity IS NULL OR r.quantity<=0))::int AS invalid_reservations
 FROM stock_reservations r LEFT JOIN commerce_orders o ON o.id=r.order_id AND o.user_id=r.user_id AND o.brand_id=r.brand_id WHERE r.product_id=p.id AND r.status='active') r ON TRUE
 LEFT JOIN LATERAL (SELECT COUNT(*) FILTER(WHERE m.user_id=p.user_id AND m.brand_id=p.brand_id)::int AS mirror_count,
 COUNT(*) FILTER(WHERE m.user_id IS DISTINCT FROM p.user_id OR m.brand_id IS DISTINCT FROM p.brand_id)::int AS foreign_mirror,
 MIN(m.estoque) FILTER(WHERE m.user_id=p.user_id AND m.brand_id=p.brand_id) AS mirror_available
 FROM commerce_products m WHERE m.id=p.id) m ON TRUE
), classified AS (
 SELECT *,CASE
 WHEN legacy THEN 'legacy'
 WHEN foreign_inventory>0 OR foreign_reservations>0 OR foreign_mirror>0 OR unlinked_reservations>0 OR invalid_reservations>0 THEN 'review'
 WHEN inv_count=0 AND catalog_available IS NULL AND reservation_count=0 AND (mirror_count=0 OR mirror_available IS NULL) THEN CASE WHEN variants OR availability_mode='preorder' THEN 'specialized' ELSE 'untracked' END
 WHEN inv_count<>1 OR catalog_available IS NULL OR stock_current IS NULL OR stock_reserved IS NULL OR stock_available IS NULL OR stock_min IS NULL
 OR LEAST(stock_current,stock_reserved,stock_available,stock_min,catalog_available)<0
 OR stock_current-stock_reserved<>stock_available OR stock_available<>catalog_available OR stock_min IS DISTINCT FROM catalog_min
 OR reserved_sum<>stock_reserved OR (mirror_count>0 AND mirror_available IS DISTINCT FROM stock_available) THEN 'review'
 WHEN variants OR availability_mode='preorder' OR type NOT IN ('physical','physical_product') THEN 'specialized'
 WHEN stock_available=0 THEN 'empty' WHEN stock_available<=stock_min THEN 'low' ELSE 'normal' END AS status
 FROM joined)
`;
type Filter=ReturnType<typeof inventoryFilters>;
const stateFields="id,name,unit,type,active,legacy,status,catalog_available,catalog_min,stock_current,stock_reserved,stock_available,stock_min,reserved_sum,reservation_count,inv_count,mirror_count,mirror_available,variants,availability_mode";
export function parseMovement(body:any){
 if(!body||typeof body!=="object"||Array.isArray(body)||Object.keys(body).some(k=>!["action","quantity","reason"].includes(k))||!["entry","exit","count"].includes(body.action)||!Number.isInteger(body.quantity)||!integer(body.quantity)||body.quantity>1000000||body.action!=="count"&&body.quantity===0||typeof body.reason!=="string"||!body.reason.trim()||body.reason.trim().length>180)fail("invalid_movement");
 return {action:body.action as "entry"|"exit"|"count",quantity:body.quantity as number,reason:body.reason.trim() as string};
}
export class NativeInventory{
 constructor(private pool=getPool,private one=queryOne,private many=query){}
 async capability(){try{return Number((await this.one<any>(stockGuardCheck))?.installed)===6;}catch{return false;}}
 private async enrolled(s:OrderScope,pid:string){if(!await this.capability())return false;try{return (await this.one<any>("SELECT enabled FROM native_inventory_pilot_products WHERE product_id=? AND user_id=? AND brand_id=?",[pid,...scope(s)]))?.enabled===true;}catch{return false;}}
 async list(s:OrderScope,f:Filter){
  const clauses:string[]=[],args:any[]=[...scope(s),...scope(s)];
  if(f.search){clauses.push("(position(lower(?) in lower(name))>0 OR position(lower(?) in lower(id))>0)");args.push(f.search,f.search);}
  if(f.status){clauses.push("status=?");args.push(f.status);}
  const where=clauses.length?" WHERE "+clauses.join(" AND "):"";
  const r=await this.one<any>(`${stats},filtered AS(SELECT * FROM classified${where}),page AS(SELECT ${stateFields} FROM filtered ORDER BY CASE status WHEN 'review' THEN 0 WHEN 'empty' THEN 1 WHEN 'low' THEN 2 ELSE 3 END,name,id LIMIT 24 OFFSET ?)
 SELECT (SELECT COUNT(*)::int FROM classified) AS total_products,
 (SELECT COUNT(*)::int FROM classified WHERE status IN ('normal','low','empty')) AS reconciled,
 (SELECT COUNT(*)::int FROM classified WHERE status IN ('low','empty')) AS alerts,
 (SELECT COUNT(*)::int FROM classified WHERE status IN ('review','specialized','legacy')) AS review,
 (SELECT COUNT(*)::int FROM classified WHERE status='untracked') AS untracked,
 (SELECT COALESCE(SUM(stock_current),0)::bigint FROM classified WHERE status IN ('normal','low','empty')) AS current,
 (SELECT COALESCE(SUM(stock_reserved),0)::bigint FROM classified WHERE status IN ('normal','low','empty')) AS reserved,
 (SELECT COALESCE(SUM(stock_available),0)::bigint FROM classified WHERE status IN ('normal','low','empty')) AS available,
 (SELECT COUNT(*)::int FROM filtered) AS total,
 COALESCE((SELECT jsonb_agg(page ORDER BY CASE status WHEN 'review' THEN 0 WHEN 'empty' THEN 1 WHEN 'low' THEN 2 ELSE 3 END,name,id) FROM page),'[]'::jsonb) AS items`,[...args,(f.page-1)*24]);
  return {...r,page:f.page,page_size:24};
 }
 async detail(s:OrderScope,pid:string){
  if(!id(pid))fail("invalid_id");const product=await this.one<any>(`${stats} SELECT ${stateFields} FROM classified WHERE id=?`,[...scope(s),...scope(s),pid]);
  if(!product)return null;
  const movements=await this.history(s,pid,1);
  const reservations=await this.many<any[]>(`SELECT r.id,r.order_id,r.quantity,r.status,r.created_at,o.status_pedido FROM stock_reservations r
  LEFT JOIN commerce_orders o ON o.id=r.order_id AND o.user_id=r.user_id AND o.brand_id=r.brand_id
  WHERE r.user_id=? AND r.brand_id=? AND r.product_id=? AND r.status='active' ORDER BY r.created_at DESC,r.id LIMIT 100`,[...scope(s),pid]);
  return {product,movements:movements.items,reservations,editable:product.active===true&&["normal","low","empty"].includes(product.status)&&await this.enrolled(s,pid)};
 }
 async history(s:OrderScope,pid:string|null,page:number){
  if(pid!==null&&!id(pid)||!Number.isInteger(page)||page<1||page>10000)fail("invalid_filter");
  const params:any[]=[...scope(s)];const where=pid?" AND m.product_id=?":"";if(pid)params.push(pid);
  const row=await this.one<any>(`WITH scoped AS (SELECT m.id,m.product_id,COALESCE(p.name,c.nome,'Registro de estoque') AS product_name,m.type,m.quantity,m.stock_before,m.stock_after,m.source,m.reference_id,m.reason,m.created_at
  FROM inventory_movements m LEFT JOIN products p ON p.id=m.product_id AND p.user_id=m.user_id AND p.brand_id=m.brand_id LEFT JOIN commerce_products c ON c.id=m.product_id AND c.user_id=m.user_id AND c.brand_id=m.brand_id WHERE m.user_id=? AND m.brand_id=?${where}),page AS(SELECT * FROM scoped ORDER BY created_at DESC,id DESC LIMIT 30 OFFSET ?) SELECT (SELECT COUNT(*)::int FROM scoped) AS total,COALESCE((SELECT jsonb_agg(page ORDER BY created_at DESC,id DESC) FROM page),'[]'::jsonb) AS items`,[...params,(page-1)*30]);
  return {...row,page,page_size:30};
 }
 async expeditions(s:OrderScope,page:number){
  if(!Number.isInteger(page)||page<1||page>10000)fail("invalid_filter");
  try{
   const row=await this.one<any>(`WITH scoped AS(SELECT c.order_id,c.stage,c.revision,o.data_criacao AS created_at,
   (SELECT COUNT(*)::int FROM native_order_allocations a WHERE a.order_id=c.order_id AND a.user_id=c.user_id AND a.brand_id=c.brand_id) AS items_count,
   (SELECT COALESCE(SUM(a.quantity),0)::bigint FROM native_order_allocations a WHERE a.order_id=c.order_id AND a.user_id=c.user_id AND a.brand_id=c.brand_id) AS total_units
   FROM native_order_control c JOIN commerce_orders o ON o.id=c.order_id AND o.user_id=c.user_id AND o.brand_id=c.brand_id
   WHERE c.user_id=? AND c.brand_id=? AND c.stage IN ('paid_manual','paid_gateway_test','preparing','ready','in_transit','delivered')),page AS(SELECT * FROM scoped ORDER BY CASE stage WHEN 'ready' THEN 0 WHEN 'preparing' THEN 1 WHEN 'paid_manual' THEN 2 WHEN 'paid_gateway_test' THEN 2 WHEN 'in_transit' THEN 3 ELSE 4 END,created_at DESC,order_id LIMIT 30 OFFSET ?)
   SELECT (SELECT COUNT(*)::int FROM scoped) AS total, (SELECT COUNT(*)::int FROM scoped WHERE stage='ready') AS ready, (SELECT COUNT(*)::int FROM scoped WHERE stage IN ('preparing','paid_manual','paid_gateway_test')) AS preparing,(SELECT COUNT(*)::int FROM scoped WHERE stage='in_transit') AS in_transit,(SELECT COUNT(*)::int FROM scoped WHERE stage='delivered') AS delivered,COALESCE((SELECT jsonb_agg(page ORDER BY CASE stage WHEN 'ready' THEN 0 WHEN 'preparing' THEN 1 WHEN 'paid_manual' THEN 2 WHEN 'paid_gateway_test' THEN 2 WHEN 'in_transit' THEN 3 ELSE 4 END,created_at DESC,order_id) FROM page),'[]'::jsonb) AS items`,[...scope(s),(page-1)*30]);
   return {...row,page,page_size:30,available:true,operations_enabled:await new NativeOrderOperations(this.pool,this.one,this.many).capability(s)};
  }catch{return {available:false,operations_enabled:false,items:[],total:null,page,page_size:30};}
 }
 private async tx<T>(s:OrderScope,pid:string|null,fn:(db:Db)=>Promise<T>){
  const db=await this.pool().getConnection();
  try{await db.query("BEGIN");if(pid){
   const [g]=await db.query<any[]>(stockGuardCheck);const [p]=await db.query<any[]>("SELECT enabled FROM native_inventory_pilot_products WHERE product_id=? AND user_id=? AND brand_id=? FOR SHARE",[pid,...scope(s)]);
   if(Number(g[0]?.installed)!==6||p[0]?.enabled!==true)fail("pilot_disabled",403);
  }const r=await fn(db);await db.query("COMMIT");return r;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async quoteTx(db:Db,s:OrderScope,pid:string,m:ReturnType<typeof parseMovement>){
  // Same row-lock order as PDV: canonical product, mirror, inventory, reservations.
  const [ps]=await db.query<any[]>("SELECT id,name,type,active,stock_quantity,stock_threshold_low,metadata_json,price,promo_price FROM products WHERE id=? AND user_id=? AND brand_id=? FOR UPDATE",[pid,...scope(s)]);const p=ps[0];
  if(!p||p.active!==true||!["physical","physical_product"].includes(p.type)||p.metadata_json?.availability_mode==="preorder")fail("specialized_product",409);
  const [vs]=await db.query<any[]>("SELECT id FROM product_variants WHERE product_id=? AND is_active=TRUE LIMIT 1",[pid]);if(vs.length)fail("specialized_product",409);
  const [ms]=await db.query<any[]>("SELECT id,user_id,brand_id,nome,tipo,ativo,estoque,preco,preco_promocional FROM commerce_products WHERE id=? FOR UPDATE",[pid]);
  const mirror=ms[0];if(ms.length>1||mirror&&(mirror.user_id!==s.userId||mirror.brand_id!==s.brandId||mirror.nome!==p.name||mirror.tipo!=="fisico"||![true,1,"1","true"].includes(mirror.ativo)||Number(mirror.preco)!==Number(p.price)||Number(mirror.preco_promocional??0)!==Number(p.promo_price??0)||!integer(mirror.estoque)||Number(mirror.estoque)!==Number(p.stock_quantity)))fail("reconciliation_required",409);
  const [is]=await db.query<any[]>("SELECT id,user_id,brand_id,stock_current,stock_reserved,stock_available,stock_min FROM inventory WHERE product_id=? FOR UPDATE",[pid]);
  const inv=is[0];if(is.length!==1||inv.user_id!==s.userId||inv.brand_id!==s.brandId||![p.stock_quantity,p.stock_threshold_low,inv.stock_current,inv.stock_reserved,inv.stock_available,inv.stock_min].every(integer))fail("reconciliation_required",409);
  const [rs]=await db.query<any[]>("SELECT r.id,r.user_id,r.brand_id,r.order_id,r.quantity,o.id AS verified_order FROM stock_reservations r LEFT JOIN commerce_orders o ON o.id=r.order_id AND o.user_id=r.user_id AND o.brand_id=r.brand_id WHERE r.product_id=? AND r.status='active' ORDER BY r.id FOR UPDATE OF r",[pid]);
  if(rs.some(r=>r.user_id!==s.userId||r.brand_id!==s.brandId||r.verified_order!==r.order_id||!integer(r.quantity)||Number(r.quantity)<=0))fail("reconciliation_required",409);
  const cur=Number(inv.stock_current),res=Number(inv.stock_reserved),av=Number(inv.stock_available),min=Number(inv.stock_min);
  if(cur-res!==av||Number(p.stock_quantity)!==av||Number(p.stock_threshold_low)!==min||rs.reduce((a,r)=>a+Number(r.quantity),0)!==res)fail("reconciliation_required",409);
  const next=m.action==="entry"?cur+m.quantity:m.action==="exit"?cur-m.quantity:m.quantity;
  if(!integer(next)||next<res||next===cur)fail("reserved_or_unchanged",409);
  return {product_id:pid,name:p.name,action:m.action,quantity:m.quantity,reason:m.reason,before:{current:cur,reserved:res,available:av},after:{current:next,reserved:res,available:next-res},revision:hash([s.userId,s.brandId,p,mirror??null,inv,rs,m]),invId:inv.id,min,mirror:!!mirror};
 }
 async quote(s:OrderScope,pid:string,body:any){if(!id(pid))fail("invalid_id");const m=parseMovement(body);return this.tx(s,pid,async db=>{const {invId,min,mirror,...q}=await this.quoteTx(db,s,pid,m);return q;});}
 async receipt(s:OrderScope,operation:string){if(!op(operation))fail("invalid_operation");return (await this.one<any>("SELECT result FROM native_inventory_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scope(s),operation]))?.result??null;}
 async retire(s:OrderScope,operation:string,confirm:boolean){if(!op(operation)||!confirm)fail("confirmation_required");return this.tx(s,null,async db=>{
  await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native-stock:"+operation]);
  const [old]=await db.query<any[]>("SELECT result FROM native_inventory_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scope(s),operation]);if(old.length)return old[0].result;
  const result={operation_id:operation,state:"retired",product_id:null};await db.query("INSERT INTO native_inventory_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES(?,?,?,?,?::jsonb)",[...scope(s),operation,"retired",JSON.stringify(result)]);return result;
 });}
 async move(s:OrderScope,pid:string,body:any){
  if(!id(pid)||!body||typeof body!=="object"||Object.keys(body).some(k=>!["operation_id","revision","movement","confirm"].includes(k))||!op(body.operation_id)||body.confirm!==true||typeof body.revision!=="string"||!/^[a-f0-9]{64}$/.test(body.revision))fail("confirmation_required");
  const m=parseMovement(body.movement),operation=body.operation_id,fingerprint=hash([pid,m,body.revision]);
  return this.tx(s,pid,async db=>{
   await db.query("SELECT pg_advisory_xact_lock(hashtext(?),hashtext(?))",[s.userId,s.brandId+":native-stock:"+operation]);const [old]=await db.query<any[]>("SELECT fingerprint,result FROM native_inventory_receipts WHERE user_id=? AND brand_id=? AND operation_id=?",[...scope(s),operation]);if(old.length){if(old[0].fingerprint!==fingerprint)fail("operation_conflict",409);return old[0].result;}
   const q=await this.quoteTx(db,s,pid,m);if(q.revision!==body.revision)fail("revision_conflict",409);
   await db.query("SELECT set_config('leadcapture.native_inventory_product_id',?,true)",[pid]);
   await db.query("UPDATE inventory SET stock_current=?,stock_available=?,updated_at=now() WHERE id=? AND user_id=? AND brand_id=? AND product_id=?",[q.after.current,q.after.available,q.invId,...scope(s),pid]);
   await db.query("UPDATE products SET stock_quantity=?,stock_status=?,updated_at=now() WHERE id=? AND user_id=? AND brand_id=?",[q.after.available,q.after.available===0?"out_of_stock":q.after.available<=q.min?"low_stock":"in_stock",pid,...scope(s)]);
   if(q.mirror)await db.query("UPDATE commerce_products SET estoque=?,updated_at=now() WHERE id=? AND user_id=? AND brand_id=?",[q.after.available,pid,...scope(s)]);
   const delta=q.after.current-q.before.current,mid=randomUUID(),type=m.action==="entry"?"entrada":m.action==="exit"?"saida":"ajuste";
   await db.query("INSERT INTO inventory_movements(id,product_id,user_id,brand_id,type,quantity,stock_before,stock_after,source,reference_id,reason,created_by) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)",[mid,pid,...scope(s),type,Math.abs(delta),q.before.current,q.after.current,m.action==="count"?"inventario":"manual",operation,m.reason,s.userId]);
   await db.query("INSERT INTO stock_movements(product_id,delta,reason,balance_after,order_id,user_id,meta_json) VALUES(?,?,?,?,NULL,?,?::jsonb)",[pid,delta,"native:inventory:"+m.action,q.after.available,s.userId,JSON.stringify({brand_id:s.brandId,source:"native_inventory",operation_id:operation,movement_id:mid})]);
   const result={operation_id:operation,state:"confirmed",product_id:pid,movement_id:mid,before:q.before,after:q.after};
   await db.query("INSERT INTO native_inventory_receipts(user_id,brand_id,operation_id,fingerprint,result) VALUES(?,?,?,?,?::jsonb)",[...scope(s),operation,fingerprint,JSON.stringify(result)]);return result;
  });
 }
}
