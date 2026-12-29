// Durable one-off Radar jobs. No browser token is persisted. A job can only be
// created by an authenticated owner and is checked again at execution.
const fields='job_id,query,location_label,latitude,longitude,radius,max_results,run_at,status,result,error_code,created_at,updated_at';
const row=async(db,sql,args=[]) => (await db.query(sql,args)).rows[0]??null;
const jobPublic=j=>j?Object.fromEntries(fields.split(',').map(k=>[k,j[k]])):null;
const safe=(v,n)=>typeof v==='string'?v.trim().slice(0,n):'';
const within=(v,min,max)=>typeof v==='number'&&Number.isFinite(v)&&v>=min&&v<=max;
const id=v=>typeof v==='string'&&/^[a-f0-9]{32}$/.test(v);
const hash=async v=>Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify(v))))).map(x=>x.toString(16).padStart(2,'0')).join('');
export async function listJobs(db,u,b) {
  const result=await db.query(`SELECT ${fields} FROM public.radar_pilot_jobs WHERE user_id=$1 AND brand_id=$2 ORDER BY created_at DESC LIMIT 30`,[u,b]);
  return result.rows.map(jobPublic);
}
export async function createJob(db,u,b,body,now,fail) {
  if(Object.keys(body).some(k=>!['jobId','query','location','latitude','longitude','radius','maxResults','runAt','confirm','validateWhatsApp'].includes(k)))fail('invalid_job');
  const jobId=body.jobId,q=safe(body.query,120),label=safe(body.location,200),lat=body.latitude,lng=body.longitude,r=body.radius,max=body.maxResults;
  const runAt=typeof body.runAt==='string'&&/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?Z$/.test(body.runAt)?Date.parse(body.runAt):NaN;
  if(!id(jobId)||q.length<2||!label||!within(lat,-90,90)||!within(lng,-180,180)||!Number.isInteger(r)||r<100||r>50000||
      !Number.isInteger(max)||max<1||max>20||body.confirm!==true||!Number.isFinite(runAt)||body.validateWhatsApp===true||
      body.distribute===true||body.executeAutomation===true)fail('invalid_job');
  const fingerprint=await hash([q,label,lat,lng,r,max,runAt]);
  const old=await row(db,'SELECT * FROM public.radar_pilot_jobs WHERE user_id=$1 AND brand_id=$2 AND job_id=$3',[u,b,jobId]);
  if(old){if(old.fingerprint!==fingerprint)fail('job_payload_mismatch',409);return jobPublic(old);}
  if(await row(db,'SELECT 1 FROM public.radar_pilot_jobs WHERE user_id=$1 AND brand_id=$2 AND fingerprint=$3',[u,b,fingerprint]))fail('job_duplicate',409);
  if(runAt<now+30000||runAt>now+24*3600000)fail('invalid_job_time');
  const active=await row(db,`SELECT count(*)::int n FROM public.radar_pilot_jobs WHERE user_id=$1 AND brand_id=$2
      AND status IN ('scheduled','running')`,[u,b]);
  if(active.n>=3)fail('job_limit',429);
  return jobPublic(await row(db,`INSERT INTO public.radar_pilot_jobs(user_id,brand_id,job_id,fingerprint,query,location_label,latitude,longitude,radius,max_results,run_at)
      VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) RETURNING *`,
    [u,b,jobId,fingerprint,q,label,lat,lng,r,max,new Date(runAt).toISOString()]));
}
export async function cancelJob(db,u,b,body,fail) {
  if(Object.keys(body).some(k=>!['jobId','confirm'].includes(k))||!id(body.jobId)||body.confirm!==true)fail('invalid_job');
  const j=await row(db,'SELECT * FROM public.radar_pilot_jobs WHERE user_id=$1 AND brand_id=$2 AND job_id=$3',[u,b,body.jobId]);
  if(!j)fail('job_not_found',404);
  if(j.status==='cancelled')return jobPublic(j);
  if(j.status!=='scheduled')fail('job_not_cancellable',409);
  const cancelled=await row(db,`UPDATE public.radar_pilot_jobs SET status='cancelled',updated_at=now()
    WHERE user_id=$1 AND brand_id=$2 AND job_id=$3 AND status='scheduled' RETURNING *`,[u,b,body.jobId]);
  if(!cancelled)fail('job_not_cancellable',409);
  return jobPublic(cancelled);
}
export const claimJob=db=>row(db,'SELECT * FROM radar_pilot_private.claim_due_job()');
export async function checkLease(db,j,fail) {
  const job=await row(db,`SELECT * FROM public.radar_pilot_jobs WHERE user_id=$1 AND brand_id=$2 AND job_id=$3
     AND lease_token=$4 AND status='running' AND lease_until>now() FOR UPDATE`,[j.user_id,j.brand_id,j.job_id,j.lease_token]);
  if(!job)fail('job_lease_lost',409);
  return job;
}
export async function finishJob(db,j,status,result,error,fail) {
  const finished=await row(db,`UPDATE public.radar_pilot_jobs SET status=$5,result=$6::jsonb,error_code=$7,updated_at=now()
    WHERE user_id=$1 AND brand_id=$2 AND job_id=$3 AND lease_token=$4 AND status='running' AND lease_until>now()
    RETURNING *`,[j.user_id,j.brand_id,j.job_id,j.lease_token,status,result?JSON.stringify(result):null,error]);
  if(!finished)fail('job_lease_lost',409);
  return jobPublic(finished);
}
