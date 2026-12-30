/**
 * Opt-in native checkout → Mob projection. Called only inside the transaction
 * which records an authentic Mob status event. No payment, stock, payouts,
 * notification delivery, or tracking credentials are modified here.
 */
type Db = {query<T = any>(sql:string,args?:any[]):Promise<[T,any]>};
type Snapshot = {id:string;owner_user_id:string;brand_id:string;order_id?:string|null;status:string;courier_id?:string|null};
const rows=async(db:Db,sql:string,args:any[]=[]) => (await db.query<any[]>(sql,args))[0];
const conflict=():never=>{throw Error("mob_order_projection_reconciliation_required");};
const progress=new Set(["picked_up","en_route","near_destination","at_destination"]);
const exceptions=new Set(["delivery_failed","redelivery_needed","returning_to_store","under_review","cancelled"]);
const merchantException:Record<string,string>={delivery_failed:"entrega_falhou",redelivery_needed:"nova_tentativa_necessaria",returning_to_store:"retorno_a_loja",under_review:"entrega_em_revisao",cancelled:"corrida_cancelada_revisar_pedido"};
const relevant=(status:string)=>progress.has(status)||exceptions.has(status)||status==="delivered";
const stages:Record<string,{business:string;delivery:string;logistic:string}>={
  ready:{business:"em_preparacao",delivery:"pronto_para_envio",logistic:"pronto_para_envio"},
  in_transit:{business:"em_entrega",delivery:"saiu_para_entrega",logistic:"em_rota"},
  delivered:{business:"entregue",delivery:"entregue",logistic:"entregue"}
};
type Context={scope:[string,string,string];control:any;order:any;meta:any;dispatch:any};

export async function lockNativeMobProjection(db:Db,s:Snapshot,to:string):Promise<Context|null>{
  if(!s.order_id||!relevant(to))return null;
  const tables=(await rows(db,"SELECT to_regclass('native_mob_projection_pilot_brands') AS pilot,to_regclass('native_mob_projection_receipts') AS receipts"))[0];
  if(!tables?.pilot&&!tables?.receipts)return null;
  if(!tables.pilot||!tables.receipts)conflict();
  const pilot=await rows(db,"SELECT enabled FROM native_mob_projection_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",[s.owner_user_id,s.brand_id]);
  if(pilot[0]?.enabled!==true)return null;
  // Native checkout settlement already locks native_order_control before the order.
  // Forward Mob creation locks the commerce order but never waits on control.
  const scope:[string,string,string]=[s.order_id,s.owner_user_id,s.brand_id];
  const controls=await rows(db,"SELECT * FROM native_order_control WHERE order_id=? FOR UPDATE",[s.order_id]);
  if(!controls.length)return null; // legacy orders require separate reconciliation
  const control=controls[0];
  if(control.user_id!==s.owner_user_id||control.brand_id!==s.brand_id)conflict();
  const order=(await rows(db,"SELECT status_pedido::text AS status,origem,data_pagamento FROM commerce_orders WHERE id=? AND user_id=? AND brand_id=? FOR UPDATE",scope))[0];
  if(!order)conflict();
  if(order.origem!=="checkout_web")return null;
  const fulfillment=await rows(db,"SELECT method,user_id,brand_id FROM native_checkout_fulfillment WHERE order_id=? FOR SHARE",[s.order_id]);
  if(fulfillment.length!==1||fulfillment[0].user_id!==s.owner_user_id||fulfillment[0].brand_id!==s.brand_id)conflict();
  if(fulfillment[0].method!=="delivery")conflict(); // pickup must never be converted to a courier shipment
  const [guard]=await rows(db,"SELECT COUNT(*)::int AS installed FROM pg_trigger t WHERE t.tgname='native_order_guard' AND t.tgenabled IN ('O','A') AND NOT t.tgisinternal AND t.tgrelid IN (to_regclass('commerce_orders'),to_regclass('commerce_order_items'),to_regclass('commerce_order_events'),to_regclass('order_management_meta'),to_regclass('order_management_timeline'),to_regclass('order_dispatch_status'),to_regclass('stock_reservations'),to_regclass('stock_movements'))");
  const [orderPilot]=await rows(db,"SELECT enabled FROM native_order_pilot_brands WHERE user_id=? AND brand_id=? FOR SHARE",[s.owner_user_id,s.brand_id]);
  if(Number(guard?.installed)!==8||orderPilot?.enabled!==true)conflict();
  const meta=(await rows(db,"SELECT user_id,brand_id,business_status::text AS business,payment_status,delivery_status FROM order_management_meta WHERE order_id=? FOR UPDATE",[s.order_id]))[0];
  const dispatch=(await rows(db,"SELECT user_id,brand_id,logistic_status::text AS logistic FROM order_dispatch_status WHERE order_id=? FOR UPDATE",[s.order_id]))[0];
  if(!meta||meta.user_id!==s.owner_user_id||meta.brand_id!==s.brand_id||!dispatch||dispatch.user_id!==s.owner_user_id||dispatch.brand_id!==s.brand_id)conflict();
  return {scope,control,order,meta,dispatch};
}

export async function applyNativeMobProjection(db:Db,ctx:Context,s:Snapshot,eventId:string):Promise<void>{
  const [oid,uid,bid]=ctx.scope;
  const event=(await rows(db,"SELECT e.id,e.to_status,e.actor_type,e.courier_id,e.created_at::text AS event_at_text,d.status,d.modality,d.courier_id AS assigned FROM mob_delivery_events e JOIN mob_deliveries d ON d.id=e.delivery_id WHERE e.id=? AND d.id=? AND d.order_id=? AND d.owner_user_id=? AND d.brand_id=?", [eventId,s.id,oid,uid,bid]))[0];
  if(!event||event.status!==event.to_status||event.modality==="pickup"||!relevant(event.to_status)||!event.event_at_text)conflict();
  const linked=await rows(db,"SELECT id,owner_user_id,brand_id FROM mob_deliveries WHERE order_id=?",[oid]);
  if(linked.length!==1||linked[0].id!==s.id||linked[0].owner_user_id!==uid||linked[0].brand_id!==bid)conflict();
  const already=await rows(db,"SELECT order_id,user_id,brand_id,delivery_id FROM native_mob_projection_receipts WHERE event_id=?",[eventId]);
  if(already.length){const a=already[0];if(a.order_id!==oid||a.user_id!==uid||a.brand_id!==bid||a.delivery_id!==s.id)conflict();return;}
  const stage=String(ctx.control.stage),expected=stages[stage];
  const consistent=!!expected&&ctx.order.status==="pago"&&Boolean(ctx.order.data_pagamento)&&ctx.meta.payment_status==="paid"&&ctx.meta.business===expected.business&&ctx.meta.delivery_status===expected.delivery&&ctx.dispatch.logistic===expected.logistic;
  // Keep pickup/failure/return separate from commercial cancellation.
  // Only courier-authored progress/completion with the current assignment
  // can create a customer tracking milestone. Other events are visible to
  // merchant review; no unsupported public stage is ever emitted.
  const courierProof=event.actor_type==="courier"&&!!event.assigned&&event.courier_id===event.assigned;
  let next:string|null=null,reason:string;
  if(exceptions.has(event.to_status))reason="exception_"+event.to_status;
  else if(!consistent||!courierProof)reason="review_order_or_courier";
  else if(progress.has(event.to_status)&&stage==="ready"){next="in_transit";reason="applied";}
  else if(event.to_status==="delivered"&&stage==="in_transit"){next="delivered";reason="applied";}
  else if((progress.has(event.to_status)&&stage==="in_transit")||(event.to_status==="delivered"&&stage==="delivered"))reason="already_reflected";
  else reason="review_sequence";
  await db.query("SELECT set_config('leadcapture.native_order_id',?,true)",[oid]);
  if(next){
    const target=stages[next];
    // Only operational projections; canonical paid state, amounts,
    // allocations, reservations, receipts, coupons and payment stay intact.
    await db.query("UPDATE order_management_meta SET business_status=?,delivery_status=?,updated_at=NOW() WHERE order_id=? AND user_id=? AND brand_id=?",[target.business,target.delivery,...ctx.scope]);
    await db.query("UPDATE order_dispatch_status SET logistic_status=?,updated_at=NOW() WHERE order_id=? AND user_id=? AND brand_id=?",[target.logistic,...ctx.scope]);
    const revision=Number(ctx.control.revision)+1;
    const [changed]=await db.query<{affectedRows:number}>("UPDATE native_order_control SET stage=?,revision=?,updated_at=NOW() WHERE order_id=? AND user_id=? AND brand_id=? AND revision=?",[next,revision,...ctx.scope,ctx.control.revision]);
    if(changed.affectedRows!==1)conflict();
    await db.query("INSERT INTO order_management_timeline(order_id,user_id,brand_id,status,event_key,actor_type,payload_json,timestamp) VALUES (?,?,?,?,?,'system',?::jsonb,?)",
      [oid,uid,bid,target.business,"native.order."+next,JSON.stringify({source:"mob",event_id:eventId}),event.event_at_text]);
  }else if(reason!=="already_reflected"){
    const label=exceptions.has(event.to_status)?"mob.delivery."+event.to_status:"mob.delivery.review_required";
    await db.query("INSERT INTO order_management_timeline(order_id,user_id,brand_id,status,event_key,actor_type,payload_json,timestamp) VALUES (?,?,?,?,?,'system',?::jsonb,?)",
      [oid,uid,bid,merchantException[event.to_status]??"entrega_em_revisao",label,JSON.stringify({source:"mob",event_id:eventId,reason}),event.event_at_text]);
  }
  await db.query("INSERT INTO native_mob_projection_receipts(event_id,order_id,user_id,brand_id,delivery_id,mob_status,outcome,projected_stage,event_at) VALUES (?,?,?,?,?,?,?,?,?)",
    [eventId,oid,uid,bid,s.id,event.to_status,reason,next,event.event_at_text]);
}
