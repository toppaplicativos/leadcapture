// Intentionally local-only QA runner. No DATABASE_URL, no production bootstrap.
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url),ts=require('typescript');
const schema=process.env.LC_QA_SCHEMA,scope={userId:process.env.LC_QA_USER,brandId:process.env.LC_QA_BRAND};
if(process.env.NATIVE_QA_LOCAL_PG!=='1'||!/^lc_r46_[a-f0-9]{12}$/.test(schema||'')||!Object.values(scope).every(x=>/^[A-Za-z0-9_-]{1,80}$/.test(x||'')))throw Error('isolated explicit QA scope required');
const {Pool}=require('pg'),pool=new Pool({host:'127.0.0.1',port:55445,database:'postgres',user:'qa',password:readFileSync('/tmp/lc-r45-pg/pw','utf8').trim(),max:4,connectionTimeoutMillis:3000});
const crash=process.send&&['claim','reserve','accept'].includes(process.env.LC_QA_TEST_HOLD)?process.env.LC_QA_TEST_HOLD:null;
let hookDone=false;
const db={getPool:()=>({getConnection:async()=>{
 const c=await pool.connect();await c.query('SET search_path TO '+schema);let stage='';
 return {query:async(sql,args=[])=>{
  let n=0;const r=await c.query(sql.replace(/\?/g,()=>'$'+(++n)),args);
  if(sql.startsWith("UPDATE native_qa_worker_jobs SET state='claimed'"))stage='claim';
  if(sql.startsWith('INSERT INTO native_campaign_sandbox_commands')&&args[5]==='process')stage='reserve';
  if(sql.startsWith('INSERT INTO native_campaign_sandbox_provider_events'))stage='accept';
  if(sql==='COMMIT'&&crash===stage&&!hookDone){
   hookDone=true;process.send({stage,pid:process.pid});
   // Test-only IPC gate after real COMMIT. Parent SIGKILLs or releases child.
   await new Promise(resolve=>process.once('message',resolve));
  }
  return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.rowCount}];
 },release:()=>c.release()};
}})};
function load(f,mods={}){const exports={};vm.runInNewContext(ts.transpileModule(readFileSync(new URL('../src/services/'+f+'.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText,{exports,Date,Buffer,process,Intl,setTimeout,clearTimeout,require:p=>Object.hasOwn(mods,p)?mods[p]:require(p)});return exports;}
const err=load('nativeOrderOperations',{'../config/database':db,'./productVolumePricing':{}}),base={'../config/database':db,'./nativeOrderOperations':err},quota=load('nativeSharedQuota',base),planning=load('nativeCampaignPlanning',base),status=load('nativeCampaignSandboxStatus'),sandbox=load('nativeCampaignSandbox',{...base,'./nativeSharedQuota':quota,'./nativeCampaignPlanning':planning,'./nativeCampaignSandboxStatus':status}),worker=load('nativeQaWorker',{...base,'./nativeSharedQuota':quota,'./nativeCampaignSandbox':sandbox}),supervisor=load('nativeQaSupervisor',{...base,'./nativeSharedQuota':quota,'./nativeQaWorker':worker});
const c=await pool.connect();try{
 const r=await c.query("SELECT current_user,current_database(),to_regnamespace($1) AS schema",[schema]);
 if(r.rows[0].current_user!=='qa'||r.rows[0].current_database!=='postgres'||!r.rows[0].schema)throw Error('required isolated database absent');
}finally{c.release();}
const controller=new AbortController();process.once('SIGTERM',()=>controller.abort());process.once('SIGINT',()=>controller.abort());
if(process.send)process.send({stage:'ready',pid:process.pid});
try{await new supervisor.NativeQaSupervisor().loop(scope,controller.signal,500);}finally{await pool.end();if(process.connected)process.disconnect();}
