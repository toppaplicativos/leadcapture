import { randomUUID } from "crypto";
import type { InventoryMovement } from "./inventory";

// This function MUST run in one PostgreSQL transaction on one connection.
// No schema setup, inventory creation, stock deduction or external actions.
type Db = { query<T = any>(sql:string,args?:any[]):Promise<[T,any]> };
type Scope = { userId:string; brandId:string; orderId:string; actorId?:string };
const validId=(value:unknown):value is string=>typeof value==="string"&&/^[A-Za-z0-9_-]{1,64}$/.test(value);
const fail=(code:string):never=>{throw new Error(code);};
const paidStages=new Set(["pago","em_preparacao","em_entrega"]);
const rows=async(db:Db,sql:string,args:any[]=[]) => (await db.query<any[]>(sql,args))[0];
function response(row:any):InventoryMovement{
 return {id:String(row.id),product_id:String(row.product_id),user_id:String(row.user_id),brand_id:String(row.brand_id),type:"expedicao",quantity:Number(row.quantity),source:"pedido",reference_id:String(row.reference_id),reason:row.reason??null,created_by:row.created_by??null,created_at:row.created_at instanceof Date?row.created_at.toISOString():String(row.created_at)};
}
export async function registerScopedExpedition(db:Db,s:Scope):Promise<{movements:InventoryMovement[];replayed:boolean}>{
 if(!validId(s.userId)||!validId(s.brandId)||!validId(s.orderId)||s.actorId!==undefined&&!validId(s.actorId))fail("expedition_scope_required");
 const args=[s.orderId,s.userId,s.brandId];
 // The order lock serializes this shared handler across stock and admin routes.
 const order=(await rows(db,"SELECT id,status_pedido,data_pagamento FROM commerce_orders WHERE id=? AND user_id=? AND brand_id=? FOR UPDATE",args))[0];
 if(!order)fail("order_not_found");
 const guard=(await rows(db,"SELECT to_regclass('native_order_control') AS installed"))[0];
 if(guard?.installed&&(await rows(db,"SELECT order_id FROM native_order_control WHERE order_id=? FOR SHARE",[s.orderId])).length)fail("native_order_requires_native_dispatch");
 const meta=(await rows(db,"SELECT user_id,brand_id,business_status,payment_status FROM order_management_meta WHERE order_id=? FOR UPDATE",[s.orderId]))[0];
 if(meta&&(meta.user_id!==s.userId||meta.brand_id!==s.brandId))fail("expedition_scope_conflict");
 const items=await rows(db,"SELECT product_id,quantidade FROM commerce_order_items WHERE order_id=? ORDER BY id FOR SHARE",[s.orderId]);
 const totals=new Map<string,number>();
 for(const item of items){
  if(item.product_id===null||item.product_id===undefined||item.product_id==="")continue;
  const quantity=Number(item.quantidade),pid=item.product_id;
  if(!validId(pid)||!Number.isSafeInteger(quantity)||quantity<=0)fail("invalid_order_items");
  const total=(totals.get(pid)||0)+quantity;
  if(total>2147483647)fail("invalid_order_items");
  totals.set(pid,total);
 }
 if(!totals.size)fail("no_inventory_items");
 const foreign=(await rows(db,"SELECT 1 AS conflict FROM inventory_movements WHERE type='expedicao' AND reference_id=? AND (user_id IS DISTINCT FROM ? OR brand_id IS DISTINCT FROM ?) LIMIT 1",args))[0];
 if(foreign)fail("expedition_scope_conflict");
 const journalSql="SELECT id,product_id,user_id,brand_id,type,quantity,stock_before,stock_after,source,reference_id,reason,created_by,created_at FROM inventory_movements WHERE reference_id=? AND user_id=? AND brand_id=? AND type='expedicao' AND source='pedido' ORDER BY product_id,id";
 if((await rows(db,"SELECT 1 AS conflict FROM inventory_movements WHERE reference_id=? AND user_id=? AND brand_id=? AND type='expedicao' AND source IS DISTINCT FROM 'pedido' LIMIT 1",args)).length)fail("expedition_journal_conflict");
 const prior=await rows(db,journalSql,args);
 if(prior.length){
  const seen=new Set<string>();
  if(prior.length!==totals.size||prior.some(x=>{
   const pid=String(x.product_id);if(seen.has(pid))return true;seen.add(pid);
   return Number(x.quantity)!==totals.get(pid)||x.stock_before==null||x.stock_after==null||Number(x.stock_before)!==Number(x.stock_after);
  }))fail("expedition_journal_conflict");
  return {movements:prior.map(response),replayed:true};
 }
 const state=String(meta?.business_status??order.status_pedido??"");
 const paid=meta?meta.payment_status==="paid":!!order.data_pagamento;
 if(!paid||!paidStages.has(state)||["cancelado","entregue"].includes(String(order.status_pedido)))fail("expedition_payment_not_confirmed");
 // Validate ALL items and acquire locks in deterministic product order.
 const planned:{pid:string;quantity:number;stock:number}[]=[];
 for(const [pid,quantity] of [...totals].sort(([a],[b])=>a.localeCompare(b))){
  const product=(await rows(db,"SELECT id FROM products WHERE id=? AND user_id=? AND brand_id=? FOR SHARE",[pid,s.userId,s.brandId]))[0];
  if(!product)fail("expedition_product_scope_conflict");
  const inventory=await rows(db,"SELECT stock_current FROM inventory WHERE product_id=? AND user_id=? AND brand_id=? FOR UPDATE",[pid,s.userId,s.brandId]);
  const stock=Number(inventory[0]?.stock_current);
  if(inventory.length!==1||inventory[0]?.stock_current==null||!Number.isSafeInteger(stock)||stock<0)fail("expedition_inventory_reconciliation_required");
  planned.push({pid,quantity,stock});
 }
 for(const x of planned){
  // Payment already accounts for inventory. This is only an immutable audit
  // journal. Zero delta by construction, even when stock is now zero.
  await db.query("INSERT INTO inventory_movements (id,product_id,user_id,brand_id,type,quantity,stock_before,stock_after,source,reference_id,reason,created_by) VALUES (?,?,?,?,'expedicao',?,?,?,'pedido',?,'Expedição do pedido',?)",
    [randomUUID(),x.pid,s.userId,s.brandId,x.quantity,x.stock,x.stock,s.orderId,s.actorId??null]);
 }
 const saved=await rows(db,journalSql,args);
 if(saved.length!==planned.length)fail("expedition_journal_conflict");
 return {movements:saved.map(response),replayed:false};
}

// Client-safe failure mapping. Unknown SQL/provider errors are never exposed.
export function expeditionJournalFailure(error:unknown):{status:number;code:string;error:string}{
 const code=error&&typeof error==="object"&&"message" in error&&typeof error.message==="string"?error.message:"";
 const map:Record<string,[number,string]>={
  expedition_scope_required:[400,"Selecione a organização e o pedido."],
  order_not_found:[404,"Pedido não encontrado nesta organização."],
  native_order_requires_native_dispatch:[409,"Este pedido precisa ser expedido pelo fluxo nativo."],
  expedition_scope_conflict:[409,"O pedido precisa de revisão de organização antes da expedição."],
  invalid_order_items:[409,"Revise os itens do pedido antes de expedir."],
  no_inventory_items:[409,"Não há itens de estoque para expedir."],
  expedition_journal_conflict:[409,"O histórico de expedição precisa ser reconciliado."],
  expedition_payment_not_confirmed:[409,"Confirme o pagamento e a situação do pedido antes de expedir."],
  expedition_product_scope_conflict:[409,"Revise os produtos vinculados ao pedido."],
  expedition_inventory_reconciliation_required:[409,"Concilie o estoque antes de registrar a expedição."],
 };
 const result=Object.hasOwn(map,code)?map[code]:null;
 return result?{status:result[0],code,error:result[1]}:{status:500,code:"expedition_failed",error:"Não foi possível registrar a expedição. Tente novamente."};
}
