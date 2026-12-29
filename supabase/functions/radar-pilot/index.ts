// Edge runtime entry point. Connect using a dedicated, audited database role,
// not SUPABASE_SERVICE_ROLE_KEY or the default project administrator URL.
import pg from 'npm:pg@8.20.0';
import { createHandler, Failure } from './core.mjs';
const env=(name:string)=>Deno.env.get(name)||'';
const connectionString=env('RADAR_DATABASE_URL');
const pool=connectionString?new pg.Pool({connectionString,max:1,connectionTimeoutMillis:5000,idleTimeoutMillis:10000,
  ssl:{rejectUnauthorized:true},statement_timeout:8000,query_timeout:10000}):null;
Deno.serve(createHandler({
  enabled:env('RADAR_PILOT_ENABLED')==='true'&&!!pool,
  // HARD STOP: no approved live provider for permanent CRM + non-Google maps,
  // and no verified shared billing ceiling. Do not override with an env flag.
  captureEnabled:false,
  jobsEnabled:env('RADAR_JOBS_ENABLED')==='true',workerSecret:env('RADAR_WORKER_SECRET'),
  authEnabled:env('RADAR_AUTH_ENABLED')==='true',sessionSecret:env('RADAR_SESSION_SECRET'),
  jwtSecret:env('RADAR_LEADCAPTURE_JWT_SECRET'),ticketSecret:env('RADAR_TICKET_SECRET'),
  origins:env('RADAR_ALLOWED_ORIGINS').split(',').map(x=>x.trim()).filter(Boolean),
  provider:async()=>{throw new Failure('provider_rights_unverified',503);},
  transaction:async (work:(db:pg.PoolClient)=>Promise<unknown>)=>{
    if(!pool)throw new Error('db_not_configured');
    const db=await pool.connect();
    try{
      await db.query('BEGIN');
      await db.query("SET LOCAL statement_timeout = '8s'");
      await db.query("SET LOCAL lock_timeout = '3s'");
      const result=await work(db);
      await db.query('COMMIT');
      return result;
    }catch(e){
      await db.query('ROLLBACK').catch(()=>undefined);
      throw e;
    }finally{db.release();}
  }
}));
