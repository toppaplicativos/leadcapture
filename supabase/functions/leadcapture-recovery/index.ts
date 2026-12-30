// Not deployed. Configure Edge gateway to validate the app's own opaque
// session at this handler, rather than treating it as a Supabase Auth JWT.
import { Pool } from 'npm:pg@8.20.0';
import bcrypt from 'npm:bcryptjs@3.0.3';
import { createWorkspaceRecovery } from './core.mjs';

const enabled = Deno.env.get('LC_RECOVERY_ENABLED') === 'true';
const url = Deno.env.get('LC_RECOVERY_DB_URL') || '';
const role = 'leadcapture_recovery_runtime';
const ca = Deno.env.get('LC_RECOVERY_DB_CA') || '';
// Don't start with a Supabase-provided admin connection or disabled TLS.
const parsed = url ? new URL(url) : null;
const user = parsed ? decodeURIComponent(parsed.username) : '';
const valid = enabled && !!ca && parsed?.protocol === 'postgresql:' &&
  (user === role || /^leadcapture_recovery_runtime\.[a-z]{20}$/.test(user)) &&
  !!parsed.password && !parsed.search && !parsed.hash;
const pool = valid ? new Pool({connectionString:url,ssl:{rejectUnauthorized:true,ca},max:2,connectionTimeoutMillis:5000,statement_timeout:5000,query_timeout:7000,idleTimeoutMillis:5000}) : null;
async function transaction(fn: (client: any)=>Promise<any>, readOnly: boolean) {
  if(!pool) throw Error('disabled');
  const client=await pool.connect();
  try {
    await client.query(readOnly?'BEGIN READ ONLY ISOLATION LEVEL REPEATABLE READ':'BEGIN');
    const result=await client.query('SELECT current_user AS role');
    if(result.rows[0]?.role!==role) throw Error('unexpected_database_role');
    const answer=await fn(client);
    await client.query('COMMIT');
    return answer;
  } catch(error) { await client.query('ROLLBACK').catch(()=>{}); throw error; }
  finally{client.release();}
}
const db={read:(fn:any)=>transaction(fn,true),tx:(fn:any)=>transaction(fn,false)};
Deno.serve(createWorkspaceRecovery({db,bcrypt,enabled:!!valid}));
