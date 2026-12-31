import {createHash} from "crypto";
import sharp from "sharp";
import {getPool} from "../config/database";
import {NativeCreativePreview,CreativePreviewError} from "./nativeCreativePreview";
type Scope={userId:string;brandId:string};
type Db=Awaited<ReturnType<ReturnType<typeof getPool>["getConnection"]>>;
export class CreativeLabError extends Error{constructor(readonly code:string,readonly status=400){super(code);}}
const fail=(c:string,s=400):never=>{throw new CreativeLabError(c,s);};
const digest=(v:unknown)=>createHash("sha256").update(JSON.stringify(v)).digest("hex");
const key=(s:Scope)=>[s.userId,s.brandId];
const hex=(v:unknown,n:number)=>typeof v==="string"&&new RegExp("^[a-f0-9]{"+n+"}$").test(v);
const only=(v:any,k:string[])=>{if(!v||typeof v!=="object"||Array.isArray(v)||Object.keys(v).some(x=>!k.includes(x)))fail("invalid_lab_request");};
const json=(x:any)=>typeof x==="string"?JSON.parse(x):x;
async function rows(db:Db,q:string,a:any[]=[]){const[r]=await db.query<any[]>(q,a);return r;}
const outputs=(b:any)=>b.formats.flatMap((format:string)=>Array.from({length:b.variations},(_,i)=>i+1).flatMap(variation=>(b.with_without_text?[true,false]:[true]).map(with_text=>({format,variation,with_text})))).map((x:any,i:number)=>({...x,ordinal:i+1}));
const balanceView=(x:any,period:string,limit:number)=>({period,quota:Number(x?.quota??limit),reserved:Number(x?.reserved??0),used:Number(x?.used??0),available:Number(x?.quota??limit)-Number(x?.reserved??0)-Number(x?.used??0),mode:"synthetic",charged_credits:0});
export class NativeCreativeLab{
 constructor(private pool=getPool,private preview=new NativeCreativePreview(pool),private clock=()=>new Date()){}
 private period(){return this.clock().toISOString().slice(0,7);}
 private async tx<T>(s:Scope,write:boolean,work:(db:Db,limit:number)=>Promise<T>){
  if(process.env.NATIVE_CREATIVE_LAB_ENABLED!=="true"||process.env.NATIVE_CREATIVE_PREVIEW_ENABLED!=="true")fail("lab_disabled",403);
  const db=await this.pool().getConnection();try{
   await db.query(write?"BEGIN":"BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY");
   const [brand]=await rows(db,"SELECT id FROM brand_units WHERE id=? AND user_id=? AND status='active'"+(write?" FOR UPDATE":""),[s.brandId,s.userId]);if(!brand)fail("scope_required",403);
   const [tables]=await rows(db,"SELECT to_regclass('native_creative_lab_brands') AS b,to_regclass('native_creative_lab_balances') AS q,to_regclass('native_creative_lab_jobs') AS j,to_regclass('native_creative_lab_outputs') AS o,to_regclass('native_creative_lab_operations') AS op");if(!tables?.b||!tables.q||!tables.j||!tables.o||!tables.op)fail("lab_disabled",403);
   const [p]=await rows(db,"SELECT enabled,monthly_limit FROM native_creative_lab_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),key(s));if(p?.enabled!==true)fail("lab_disabled",403);
   const [previewPilot]=await rows(db,"SELECT enabled FROM native_creative_preview_brands WHERE user_id=? AND brand_id=?"+(write?" FOR SHARE":""),key(s));if(previewPilot?.enabled!==true)fail("lab_disabled",403);
   const r=await work(db,Number(p.monthly_limit));await db.query("COMMIT");return r;
  }catch(e){await db.query("ROLLBACK").catch(()=>{});throw e;}finally{db.release();}
 }
 private async models(db:Db,write:boolean){
  const result=await rows(db,"SELECT function_key,provider,model,is_enabled,coming_soon,temperature,max_tokens,extract(epoch from updated_at)::text AS updated_at FROM ai_algorithms WHERE function_key IN ('image.product.studio','text.composition.director') ORDER BY function_key"+(write?" FOR SHARE":""));
  if(result.length!==2||result.some(x=>x.provider!=="atlas"||x.is_enabled!==true||x.coming_soon!==false||typeof x.model!=="string"||!x.model||x.model.length>120))fail("model_unavailable",409);
  return result.map(x=>({function_key:String(x.function_key),provider:"atlas",model:String(x.model),config_revision:digest([x.function_key,x.provider,x.model,x.temperature,x.max_tokens,x.updated_at])}));
 }
 private async plan(db:Db,s:Scope,did:string,revision:number,period:string,write:boolean){
  const d=await this.preview.generationSnapshotInTransaction(db,s,did,revision,write);
  const model=await this.models(db,write),pieces=outputs(d.brief);if(pieces.length<1||pieces.length>32)fail("invalid_plan");
  const snapshot={draft:d,models:model,outputs:pieces,period,mode:"synthetic",units_per_image:1};
  return {snapshot,fingerprint:digest(snapshot),units:pieces.length};
 }
 private async balance(db:Db,s:Scope,period:string,limit:number){const [r]=await rows(db,"SELECT quota,reserved,used FROM native_creative_lab_balances WHERE user_id=? AND brand_id=? AND period=?",[...key(s),period]);return balanceView(r,period,limit);}
 private async view(db:Db,s:Scope,j:any){
  const snap=json(j.snapshot),pieces=await rows(db,"SELECT ordinal,format,variation,with_text,status,receipt,reason,attempts FROM native_creative_lab_outputs WHERE user_id=? AND brand_id=? AND job_id=? ORDER BY ordinal",[...key(s),j.id]);
  return {id:j.id,operation_id:j.operation_id,fingerprint:j.fingerprint,draft_id:j.draft_id,draft_revision:Number(j.draft_revision),title:snap.draft.brief.headline,period:j.period,models:snap.models,status:j.status,outputs:pieces.map(x=>({...x,ordinal:Number(x.ordinal),variation:Number(x.variation),attempts:Number(x.attempts)})),mode:"synthetic",charged_credits:0};
 }
 async list(s:Scope){return this.tx(s,false,async(db,limit)=>{
  const period=this.period(),r=await rows(db,"SELECT * FROM native_creative_lab_jobs WHERE user_id=? AND brand_id=? ORDER BY created_at DESC,id LIMIT 51",key(s));
  const jobs=[];for(const j of r.slice(0,50))jobs.push(await this.view(db,s,j));
  return {balance:await this.balance(db,s,period,limit),jobs,more:r.length>50,mode:"synthetic",charged_credits:0};
 });}
 async quote(s:Scope,raw:any){
  only(raw,["draft_id","draft_revision"]);if(!hex(raw.draft_id,40)||!Number.isSafeInteger(raw.draft_revision)||raw.draft_revision<1)fail("invalid_lab_request");
  return this.tx(s,false,async(db,limit)=>{
   const period=this.period(),p=await this.plan(db,s,raw.draft_id,raw.draft_revision,period,false);
   return {fingerprint:p.fingerprint,draft_id:raw.draft_id,draft_revision:raw.draft_revision,title:p.snapshot.draft.brief.headline,period,models:p.snapshot.models,outputs:p.snapshot.outputs,units:p.units,balance:await this.balance(db,s,period,limit),mode:"synthetic",charged_credits:0};
  });
 }
 async prepare(s:Scope,raw:any){
  only(raw,["operation_id","draft_id","draft_revision","fingerprint","confirm_synthetic"]);
  if(!hex(raw.operation_id,32)||!hex(raw.draft_id,40)||!hex(raw.fingerprint,64)||!Number.isSafeInteger(raw.draft_revision)||raw.draft_revision<1||raw.confirm_synthetic!==true)fail("invalid_lab_request");
  return this.tx(s,true,async(db,limit)=>{
   const [old]=await rows(db,"SELECT j.* FROM native_creative_lab_operations o JOIN native_creative_lab_jobs j ON j.user_id=o.user_id AND j.brand_id=o.brand_id AND j.id=o.job_id WHERE o.user_id=? AND o.brand_id=? AND o.operation_id=?",[...key(s),raw.operation_id]);
   if(old){if(old.fingerprint!==raw.fingerprint||old.draft_id!==raw.draft_id||Number(old.draft_revision)!==raw.draft_revision)fail("operation_conflict",409);return await this.view(db,s,old);}
   const period=this.period(),p=await this.plan(db,s,raw.draft_id,raw.draft_revision,period,true);if(p.fingerprint!==raw.fingerprint)fail("quote_changed",409);
   const [same]=await rows(db,"SELECT * FROM native_creative_lab_jobs WHERE user_id=? AND brand_id=? AND fingerprint=?",[...key(s),p.fingerprint]);const [ops]=await rows(db,"SELECT count(*)::int AS n FROM native_creative_lab_operations WHERE user_id=? AND brand_id=?",key(s));if(Number(ops.n)>=500)fail("lab_operation_limit",409);
   if(same){await db.query("INSERT INTO native_creative_lab_operations(user_id,brand_id,operation_id,fingerprint,job_id) VALUES(?,?,?,?,?)",[...key(s),raw.operation_id,p.fingerprint,same.id]);return this.view(db,s,same);}
   const [q]=await rows(db,"SELECT count(*)::int AS n FROM native_creative_lab_jobs WHERE user_id=? AND brand_id=?",key(s));if(Number(q.n)>=100)fail("lab_job_limit",409);
   await db.query("INSERT INTO native_creative_lab_balances(user_id,brand_id,period,quota) VALUES(?,?,?,?) ON CONFLICT DO NOTHING",[...key(s),period,limit]);
   const [,reserved]=await db.query("UPDATE native_creative_lab_balances SET reserved=reserved+? WHERE user_id=? AND brand_id=? AND period=? AND reserved+used+?<=quota",[p.units,...key(s),period,p.units]);if(Number(reserved.affectedRows)!==1)fail("lab_quota",409);
   const jid=digest(["creative-lab",...key(s),raw.operation_id]).slice(0,40);
   await db.query("INSERT INTO native_creative_lab_jobs(user_id,brand_id,id,operation_id,fingerprint,draft_id,draft_revision,period,snapshot,status) VALUES(?,?,?,?,?,?,?,?,?::jsonb,'queued')",[...key(s),jid,raw.operation_id,p.fingerprint,raw.draft_id,raw.draft_revision,period,JSON.stringify(p.snapshot)]);
   await db.query("INSERT INTO native_creative_lab_operations(user_id,brand_id,operation_id,fingerprint,job_id) VALUES(?,?,?,?,?)",[...key(s),raw.operation_id,p.fingerprint,jid]);
   for(const x of p.snapshot.outputs)await db.query("INSERT INTO native_creative_lab_outputs(user_id,brand_id,job_id,ordinal,format,variation,with_text,status) VALUES(?,?,?,?,?,?,?,'reserved')",[...key(s),jid,x.ordinal,x.format,x.variation,x.with_text]);
   return this.view(db,s,{id:jid,operation_id:raw.operation_id,draft_id:raw.draft_id,draft_revision:raw.draft_revision,period,snapshot:p.snapshot,fingerprint:p.fingerprint,status:"queued"});
  });
 }
 // Materialize one synthetic QA image from a completed, immutable receipt.
 // Never accepts a URL, customer photo, prompt, or supplied image payload.
 async result(s:Scope,raw:any){
  only(raw,["id","ordinal"]);
  if(!hex(raw.id,40)||!Number.isSafeInteger(raw.ordinal)||raw.ordinal<1||raw.ordinal>32)fail("invalid_lab_request");
  return this.tx(s,true,async db=>{
   const [table]=await rows(db,"SELECT to_regclass('native_creative_lab_results') AS r");
   if(!table?.r)fail("result_storage_unavailable",503);
   const [o]=await rows(db,"SELECT ordinal,format,variation,with_text,status,receipt FROM native_creative_lab_outputs WHERE user_id=? AND brand_id=? AND job_id=? AND ordinal=? FOR SHARE",[...key(s),raw.id,raw.ordinal]);
   if(!o||o.status!=="completed"||!/^qa-[a-f0-9]{24}$/.test(o.receipt||""))fail("result_unavailable",404);
   let [r]=await rows(db,"SELECT receipt,sha256,width,height,bytes FROM native_creative_lab_results WHERE user_id=? AND brand_id=? AND job_id=? AND ordinal=?",[...key(s),raw.id,raw.ordinal]);
   const dimensions:Record<string,[number,number]>={"1:1":[960,960],"4:5":[768,960],"9:16":[540,960],"16:9":[960,540]};
   const [width,height]=dimensions[o.format]||[0,0];
   if(!width||!height)fail("result_invalid",409);
   if(!r){
    const [q]=await rows(db,"SELECT count(*)::int AS n,COALESCE(sum(octet_length(bytes)),0)::bigint AS bytes FROM native_creative_lab_results WHERE user_id=? AND brand_id=?",key(s));
    if(Number(q.n)>=320||Number(q.bytes)+262144>24*1024*1024)fail("result_storage_limit",409);
    const palettes=[["#163c31","#d7b98a","#e6d4af"],["#392e46","#c5a8d1","#ebe0ed"],["#24465b","#c4d9d5","#edf1dc"],["#693d31","#e8b186","#f0ddbc"]];
    const [dark,gold,pale]=palettes[Number(o.variation)-1]||palettes[0];
    const m=Math.min(width,height),x=width/2,y=height/2;
    // Fixed QA artwork, not an Atlas result. Visible mark remains even for "sem texto".
    const svg='<svg xmlns="http://www.w3.org/2000/svg" width="'+width+'" height="'+height+'" viewBox="0 0 '+width+' '+height+'"><rect width="100%" height="100%" fill="'+dark+'"/><circle cx="'+x+'" cy="'+y+'" r="'+m*.37+'" fill="'+gold+'" opacity=".9"/><circle cx="'+x+'" cy="'+y+'" r="'+m*.31+'" fill="'+dark+'"/><path d="M '+(x-m*.12)+' '+(y+m*.16)+' Q '+(x-m*.31)+' '+(y-m*.26)+' '+x+' '+(y-m*.24)+' Q '+(x+m*.28)+' '+(y-m*.17)+' '+(x+m*.12)+' '+(y+m*.16)+' Z" fill="'+pale+'"/><rect x="'+(x-m*.20)+'" y="'+(y+m*.16)+'" width="'+m*.4+'" height="'+m*.035+'" rx="8" fill="'+gold+'"/><text x="'+x+'" y="'+m*.07+'" font-family="sans-serif" font-size="'+m*.032+'" text-anchor="middle" fill="'+pale+'">ESTUDO VISUAL · QA</text>'+(o.with_text?'<text x="'+x+'" y="'+(height-m*.09)+'" font-family="sans-serif" font-size="'+m*.047+'" text-anchor="middle" font-weight="bold" fill="'+pale+'">COLEÇÃO CONCEITO</text>':'')+'</svg>';
    const bytes=await sharp(Buffer.from(svg)).webp({quality:82}).toBuffer();
    if(bytes.length<16||bytes.length>262144)fail("result_invalid",409);
    const sha256=createHash("sha256").update(bytes).digest("hex");
    await db.query("INSERT INTO native_creative_lab_results(user_id,brand_id,job_id,ordinal,receipt,sha256,width,height,bytes) VALUES(?,?,?,?,?,?,?,?,?)",[...key(s),raw.id,raw.ordinal,o.receipt,sha256,width,height,bytes]);
    r={receipt:o.receipt,sha256,width,height,bytes};
   }
   const bytes=Buffer.from(r.bytes);
   if(r.receipt!==o.receipt||Number(r.width)!==width||Number(r.height)!==height||bytes.length<16||bytes.length>262144||createHash("sha256").update(bytes).digest("hex")!==r.sha256)fail("result_integrity",409);
   return {job_id:raw.id,ordinal:raw.ordinal,receipt:r.receipt,sha256:r.sha256,width,height,format:o.format,mime:"image/webp",size:bytes.length,base64:bytes.toString("base64"),mode:"synthetic",charged_credits:0,source:"local_qa_fixture"};
  });
 }
 private async settle(db:Db,s:Scope,period:string,release:number,consume:number){
  const amount=release+consume;if(!amount)return;
  const [,r]=await db.query("UPDATE native_creative_lab_balances SET reserved=reserved-?,used=used+? WHERE user_id=? AND brand_id=? AND period=? AND reserved>=?",[amount,consume,...key(s),period,amount]);if(Number(r.affectedRows)!==1)fail("ledger_conflict",409);
 }
 async run(s:Scope,raw:any){
  only(raw,["id","scenario"]);if(!hex(raw.id,40)||!["normal","partial","lost_ack","unknown","recover","cancel"].includes(raw.scenario))fail("invalid_lab_request");
  return this.tx(s,true,async db=>{
   const [j]=await rows(db,"SELECT * FROM native_creative_lab_jobs WHERE user_id=? AND brand_id=? AND id=? FOR UPDATE",[...key(s),raw.id]);if(!j)fail("job_unavailable",404);
   const pieces=await rows(db,"SELECT ordinal,status,receipt,attempts FROM native_creative_lab_outputs WHERE user_id=? AND brand_id=? AND job_id=? ORDER BY ordinal FOR UPDATE",[...key(s),j.id]);
   const pending=pieces.filter(x=>x.status==="reserved"),accepted=pieces.filter(x=>x.status==="accepted");
   const setStatus=async(status:string)=>{await db.query("UPDATE native_creative_lab_jobs SET status=?,updated_at=now() WHERE user_id=? AND brand_id=? AND id=?",[status,...key(s),j.id]);j.status=status;return this.view(db,s,j);};
   const update=async(x:any,status:string,reason:string|null,receipt:string|null,attempts:number)=>db.query("UPDATE native_creative_lab_outputs SET status=?,reason=?,receipt=?,attempts=? WHERE user_id=? AND brand_id=? AND job_id=? AND ordinal=?",[status,reason,receipt,attempts,...key(s),j.id,Number(x.ordinal)]);
   if(["completed","partial","cancelled","stale","uncertain"].includes(j.status))return this.view(db,s,j);
   if(j.status==="accepted"){
    if(raw.scenario!=="recover")return this.view(db,s,j);
    for(const x of accepted)await update(x,"completed",null,x.receipt,1);
    await this.settle(db,s,j.period,0,accepted.length);return setStatus("completed");
   }
   if(j.status!=="queued")fail("invalid_job_state",409);
   if(raw.scenario==="recover")return this.view(db,s,j);
   if(raw.scenario==="cancel"){
    for(const x of pending)await update(x,"rejected","cancelled_before_attempt",null,0);
    await this.settle(db,s,j.period,pending.length,0);return setStatus("cancelled");
   }
   let stillValid=false;
   try{const p=await this.plan(db,s,j.draft_id,Number(j.draft_revision),this.period(),true);stillValid=p.fingerprint===j.fingerprint;}
   catch(e){if(!((e instanceof CreativePreviewError||e instanceof CreativeLabError)&&[403,404,409].includes(e.status)))throw e;}
   if(!stillValid){for(const x of pending)await update(x,"rejected","stale_plan",null,0);await this.settle(db,s,j.period,pending.length,0);return setStatus("stale");}
   if(raw.scenario==="unknown"){
    const [first,...rest]=pending;await update(first,"uncertain","acceptance_unknown",null,1);
    for(const x of rest)await update(x,"rejected","not_attempted",null,0);
    await this.settle(db,s,j.period,rest.length,0);return setStatus("uncertain");
   }
   let done=0,released=0;
   for(const [n,x] of pending.entries()){
    const receipt="qa-"+digest([j.id,Number(x.ordinal),"fixture"]).slice(0,24);
    if(raw.scenario==="partial"&&n>0){await update(x,"rejected","known_rejection",null,1);released++;}
    else if(raw.scenario==="lost_ack"){await update(x,"accepted",null,receipt,1);}
    else{await update(x,"completed",null,receipt,1);done++;}
   }
   await this.settle(db,s,j.period,released,done);
   return setStatus(raw.scenario==="lost_ack"?"accepted":released?"partial":"completed");
  });
 }
}
