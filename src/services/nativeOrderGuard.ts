import {queryOne} from "../config/database";
// Missing relation is expected before the opt-in migration. Other failures must
// not permit legacy mutation against an order we could not classify.
export async function isNativeManagedOrder(orderId:string,userId?:string,brandId?:string){
 try{return !!await queryOne("SELECT 1 FROM native_order_control WHERE order_id=?"+(userId&&brandId?" AND user_id=? AND brand_id=?":""),userId&&brandId?[orderId,userId,brandId]:[orderId]);}
 catch(e:any){if(e?.code==="42P01")return false;throw e;}
}
