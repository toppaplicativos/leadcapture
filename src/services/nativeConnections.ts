import { createHash, randomUUID } from "crypto";
import { getPool, query, queryOne, update } from "../config/database";

export type ConnectionScope = { userId: string; brandId: string };
export class NativeConnectionError extends Error {
  constructor(public code: string, public status = 400) { super(code); }
}
export type ConnectionStatus = "connected" | "disconnected" | "connecting" | "pairing" | "qr_ready" | "error";
export type ConnectionRow = { id: string; name: string; phone?: string | null; status: string; created_at?: unknown; last_connected_at?: unknown; manually_stopped?: boolean };
export type ConnectionManager = {
  getInstance(id:string, owner:string): { status?:string; phone?:string } | undefined;
  nativeConnectionScopeMatches(id:string,owner:string,brand:string):boolean;
  getRuntimeStatus(id:string): string;
  getInstanceQR(id:string, owner:string): string | undefined;
  connectInstance(id:string): Promise<string|null>;
  normalizePairingPhoneNumber(phone:string):string;
  connectWithPairingCode(id:string, phone:string): Promise<{code:string;phone:string}>;
  prepareNativeConnection(id:string,owner:string,brand:string):Promise<void>;
  disconnectNativeConnection(id:string,owner:string,brand:string):Promise<{localStopped:boolean;remoteLogoutConfirmed:boolean}>;
};
const filter = "created_by = ? AND brand_id = ? AND owner_type = 'admin'";
const select = "SELECT id, name, phone, status, created_at, last_connected_at, COALESCE((to_jsonb(whatsapp_instances)->>'native_manually_stopped')::boolean,false) AS manually_stopped FROM whatsapp_instances";
const args = (s:ConnectionScope) => [s.userId,s.brandId];
const validId = (v:unknown):v is string => typeof v==="string" && /^[0-9a-zA-Z:_-]{1,120}$/.test(v);
const validOperation = (v:unknown):v is string => typeof v==="string" && /^[0-9a-f]{32}$/.test(v);
export function parseConnectionCreate(body:any) {
  const name=typeof body?.name==="string"?body.name.trim().replace(/\s+/g," "):"";
  if(!validOperation(body?.operationId)||name.length<2||name.length>80||/[\x00-\x1f\x7f]/.test(name))throw new NativeConnectionError("invalid_connection");
  return {name, operationId:body.operationId};
}
export function deterministicConnectionId(s:ConnectionScope,operation:string):string {
  const hex=createHash("sha256").update(JSON.stringify([s.userId,s.brandId,operation])).digest("hex").slice(0,32);
  return hex.slice(0,8)+"-"+hex.slice(8,12)+"-4"+hex.slice(13,16)+"-a"+hex.slice(17,20)+"-"+hex.slice(20);
}
export function parsePairingPhone(raw:unknown):string {
  // Require explicit country code; do not use manager's heuristic to guess one.
  if(typeof raw!=="string"||!/^\+[1-9][0-9 ()-]{9,24}$/.test(raw))throw new NativeConnectionError("invalid_phone");
  const digits=raw.replace(/\D/g,"");
  if(!/^[1-9][0-9]{9,14}$/.test(digits))throw new NativeConnectionError("invalid_phone");
  return digits;
}
export function safeQr(qr:unknown):string|null {
  return typeof qr==="string" && qr.length<=250000 && /^data:image\/png;base64,[A-Za-z0-9+/]+={0,2}$/.test(qr)?qr:null;
}
export function presentConnection(row:ConnectionRow,manager?:ConnectionManager|null,owner?:string,brand?:string) {
  // Runtime values only from the exact scoped DB row and owner-checked manager lookup.
  const cached=manager&&owner?manager.getInstance(row.id,owner):undefined;
  const cacheMatches=!!(manager&&owner&&brand&&manager.nativeConnectionScopeMatches(row.id,owner,brand));
  const live=cacheMatches?cached:undefined;
  const runtime=live&&!row.manually_stopped?manager!.getRuntimeStatus(row.id):"disconnected";
  const qr=live&&runtime==="connecting"?safeQr(manager!.getInstanceQR(row.id,owner!)):null;
  const status:ConnectionStatus=qr?"qr_ready":runtime==="connected"?"connected":runtime==="pairing"?"pairing":
    runtime==="connecting"?"connecting":!row.manually_stopped&&(row.status==="error"||!!cached&&!cacheMatches)?"error":"disconnected";
  return {id:String(row.id),name:String(row.name),phone:status==="connected"?(live?.phone||row.phone||null):null,
    status,hasQr:!!qr,manuallyStopped:row.manually_stopped===true,createdAt:row.created_at??null,lastConnectedAt:row.last_connected_at??null};
}
let actionInit:Promise<void>|undefined;
async function actionSchema(){
  if(!actionInit)actionInit=(async()=>{
    await query(`CREATE TABLE IF NOT EXISTS native_connection_action_locks (
      instance_id TEXT PRIMARY KEY,user_id TEXT NOT NULL,brand_id TEXT NOT NULL,token TEXT NOT NULL,
      started_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
    )`);
    await query("ALTER TABLE native_connection_action_locks ENABLE ROW LEVEL SECURITY");
  })().catch(e=>{actionInit=undefined;throw e;});
  await actionInit;
}
export class NativeConnectionsStore {
  async list(s:ConnectionScope) {
    return query<ConnectionRow[]>(`${select} WHERE ${filter} ORDER BY created_at DESC,id DESC`,args(s));
  }
  async owned(s:ConnectionScope,id:string) {
    if(!validId(id))throw new NativeConnectionError("invalid_connection");
    const row=await queryOne<ConnectionRow>(`${select} WHERE ${filter} AND id = ? LIMIT 1`,[...args(s),id]);
    if(!row)throw new NativeConnectionError("connection_not_found",404);
    return row;
  }
  async create(s:ConnectionScope,input:ReturnType<typeof parseConnectionCreate>,checkLimit:()=>Promise<void>) {
    const id=deterministicConnectionId(s,input.operationId);
    const db=await getPool().getConnection();
    try {
      await db.query("BEGIN");
      // Serialize native creation per account (the plan limit counts all its brands).
      // No socket/external call while transaction is held.
      await db.query("SELECT pg_advisory_xact_lock(hashtextextended(?,0))",["native-wa-create:"+s.userId]);
      const [same]=await db.query<ConnectionRow[]>(`${select} WHERE ${filter} AND id=?`,[...args(s),id]);
      if(same[0]) {
        if(same[0].name!==input.name)throw new NativeConnectionError("creation_conflict",409);
        await db.query("COMMIT");
        return same[0];
      }
      const [duplicate]=await db.query<ConnectionRow[]>(`${select} WHERE ${filter} AND LOWER(name)=LOWER(?) LIMIT 1`,[...args(s),input.name]);
      if(duplicate.length)throw new NativeConnectionError("name_exists",409);
      await checkLimit();
      await db.query(`INSERT INTO whatsapp_instances
        (id,name,status,created_by,brand_id,owner_type,owner_actor_id,created_at,updated_at)
        VALUES (?,?,'disconnected',?,?,'admin',?,NOW(),NOW())`,
        [id,input.name,s.userId,s.brandId,s.userId]);
      const [created]=await db.query<ConnectionRow[]>(`${select} WHERE ${filter} AND id=?`,[...args(s),id]);
      if(!created[0])throw new NativeConnectionError("connection_not_created",503);
      await db.query("COMMIT");
      return created[0];
    } catch(e) {
      await db.query("ROLLBACK").catch(()=>{});
      throw e;
    } finally { db.release(); }
  }
  async action<T>(s:ConnectionScope,id:string,fn:(row:ConnectionRow)=>Promise<T>):Promise<T> {
    await this.owned(s,id);
    await actionSchema();
    const token=randomUUID();
    // Durable reservation works with PostgreSQL transaction-mode poolers;
    // no connection or transaction is held while waiting on the provider.
    const claimed=await update(`INSERT INTO native_connection_action_locks(instance_id,user_id,brand_id,token)
      SELECT id,created_by,brand_id,? FROM whatsapp_instances WHERE ${filter} AND id=?
      ON CONFLICT (instance_id) DO NOTHING`,[token,...args(s),id]);
    if(claimed!==1)throw new NativeConnectionError("connection_busy",409);
    try {
      return await fn(await this.owned(s,id));
    } finally {
      await update("DELETE FROM native_connection_action_locks WHERE instance_id=? AND user_id=? AND brand_id=? AND token=?",[id,...args(s),token]);
    }
  }
}
// Both QR and phone-code are credential-linking actions. Never generate fresh
// codes on connected or already pairing sections. The provider pairing method
// resets local auth; allow it only for never-connected sections.
export function assertConnectionAction(row:ConnectionRow,manager:ConnectionManager,owner:string,brand:string,kind:"connect"|"pairing"|"disconnect") {
  if(manager.getInstance(row.id,owner)&&!manager.nativeConnectionScopeMatches(row.id,owner,brand))throw new NativeConnectionError("connection_scope_mismatch",409);
  const current=presentConnection(row,manager,owner,brand);
  if(kind==="disconnect"){
    if(!["connected","connecting","qr_ready","pairing"].includes(current.status))throw new NativeConnectionError("not_connected",409);
  } else if(kind==="pairing") {
    if(row.last_connected_at||!["disconnected","error"].includes(current.status))throw new NativeConnectionError("pairing_unavailable",409);
  } else if(!["disconnected","error","connecting","qr_ready"].includes(current.status)) {
    throw new NativeConnectionError("connection_busy",409);
  }
  return current;
}
