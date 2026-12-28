import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url);
let ts;try{ts=require('typescript');}catch{ts=require('../frontend/node_modules/typescript');}
function load(file,modules={}) {
  const source=readFileSync(new URL(file,import.meta.url),'utf8');
  const out=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});
  assert.deepEqual(out.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error),[]);
  const exports={};
  vm.runInNewContext(out.outputText,{exports,Date,Buffer,setTimeout,clearTimeout,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});
  return exports;
}
class NativeInboxError extends Error {constructor(code,status=400){super(code);this.code=code;this.status=status;}}
const nativeError={NativeInboxError};
const ai=load('../src/services/nativeInboxAi.ts',{'../config/database':{},'./nativeInbox':nativeError});
const guard=load('../src/services/legacyAiDispatchGuard.ts');
const rev='a'.repeat(64);
const target={userId:'owner',brandId:'a',conversationId:'ca',instanceId:'ia',remoteJid:'5585000000000@s.whatsapp.net',mode:'autonomous'};
test('legacy supervised is accurately identified as unsafe; manual review is never legacy supervised',()=>{
  assert.equal(ai.readNativeMode({legacy_mode:'supervised'}),'supervised_legacy');
  assert.equal(ai.readNativeMode({legacy_mode:'autonomous',last_decision:JSON.stringify({event:'native_review_enabled',native_mode:'supervised_review'})}),'autonomous_legacy');
  assert.equal(ai.readNativeMode({legacy_mode:'manual',last_decision:{event:'native_review_enabled',native_mode:'supervised_review'}}),'supervised_review');
  assert.equal(ai.readNativeMode({legacy_mode:'manual',last_decision:{event:'mode_update'}}),'manual');
  assert.equal(ai.readNativeMode({legacy_mode:null}),'unknown');
  for(const mode of ['autonomous','supervised','autonomous_legacy','supervised_legacy','unknown'])
    assert.throws(()=>ai.parseNativeAiChange({mode,expected_mode:'manual',expected_revision:rev,acknowledge:true}),e=>e.code==='unsafe_ai_mode');
  for(const body of [{}, {mode:'manual',expected_mode:'manual',expected_revision:rev}, {mode:'manual',expected_mode:'manual',expected_revision:'bad',acknowledge:true}])
    assert.throws(()=>ai.parseNativeAiChange(body));
});
test('guard refuses missing context, query failure, mode or revision change',async()=>{
  let calls=0;
  const p={execute:async(sql,args)=>{calls++;assert.match(sql,/i.created_by=\? AND i.brand_id=\?/);assert.match(sql,/c.remote_jid=\?/);assert.match(sql,/g.auto_reply_enabled=TRUE/);assert.equal(args.join('|'),Object.values(target).join('|'));return [[{revision:'t'}]];}};
  assert.equal(await guard.legacyAiDispatchRevision(p,target),'t');
  assert.equal(await guard.legacyAiMayDispatch(p,target,'changed'),false);
  assert.equal(await guard.legacyAiMayDispatch(p,{...target,brandId:''},'t'),false);
  assert.equal(calls,2);
  assert.equal(await guard.legacyAiMayDispatch({execute:async()=>{throw Error('offline');}},target,'t'),false);
});
function runtimeFixture({delayed=false,stopAfterOne=false}={}){
  let mode='autonomous',revision='r1',sends=[],writes=[],generationStarted;
  const started=new Promise(r=>generationStarted=r);
  let finish;
  const model=delayed?new Promise(r=>finish=r):Promise.resolve({text:'Primeira resposta\n---\nSegunda resposta'});
  const pool={
    execute:async(sql,args)=>{
      if(sql.includes('SELECT ai_mode, ai_lock_human'))return [[{ai_mode:mode,ai_last_incoming_message_id:null}]];
      if(sql.includes('SELECT created_by, brand_id'))return [[{created_by:'owner',brand_id:'a'}]];
      if(sql.includes('SELECT assistant_enabled'))return [[]];
      if(sql.includes('AS revision')&&sql.includes('g.auto_reply_enabled'))return [args[5]===mode&&args[0]==='owner'&&args[1]==='a'&&args[2]==='ca'&&args[3]==='ia'&&args[4]===target.remoteJid?[{revision}]:[]];
      if(sql.includes('INSERT INTO whatsapp_messages')){writes.push(args);return [{affectedRows:1}];}
      if(sql.includes('UPDATE whatsapp_conversations')){writes.push(['update']);return [{affectedRows:1}];}
      if(sql.includes('INSERT INTO ai_conversation_decisions'))return [{affectedRows:1}];
      throw Error('unexpected query '+sql);
    },
    query:async()=>[[{body:'Tenho interesse em conhecer.',from_me:false,message_timestamp:10}]],
  };
  const logger={info:()=>{},warn:()=>{},error:()=>{},debug:()=>{}};
  const {InboxService}=load('../src/services/inbox.ts',{
    '../config/database':{},'../utils/logger':{logger},
    '../utils/whatsappMessage':{extractIncomingMessageData:()=>{}},
    './whatsappAgent':{WhatsAppAgentService:class{async generateReply(){generationStarted();return model;}}},
    './inboxReplyGuard':{validateReplyCandidate:()=>({ok:true})},
    './legacyAiDispatchGuard':guard,
  });
  const inst=new InboxService();
  inst.isGlobalAIEnabled=async()=>true;
  const takeover=()=>{mode='manual';revision='r2';};
  inst.setMessageSender(async(i,j,part)=>{
    assert.equal(i,'ia');assert.equal(j,target.remoteJid);sends.push(part);
    if(stopAfterOne)takeover();
    return true;
  });
  const run=()=>inst.tryAutonomousReply({pool,instanceId:'ia',conversationId:'ca',remoteJid:target.remoteJid,incomingMessageId:'in1',incomingBody:'Tenho interesse em conhecer.',aiMode:'autonomous'});
  return {run,started,finish,takeover,sends,writes};
}
test('actual legacy inbox stops delayed generation after manual takeover, zero dispatch and no writes',async()=>{
  const f=runtimeFixture({delayed:true});const run=f.run();await f.started;f.takeover();f.finish({text:'Resposta tardia'});
  await run;assert.equal(f.sends.length,0);assert.equal(f.writes.length,0);
});
test('actual legacy inbox stops between split bubbles and preserves newer operator state',async()=>{
  const f=runtimeFixture({stopAfterOne:true});await f.run();
  assert.deepEqual(f.sends,['Primeira resposta']);assert.equal(f.writes.length,1);assert.equal(f.writes[0][4],'Primeira resposta');
});
test('legacy explicit response rechecks exact scope before model and after generation before send',()=>{
  const src=readFileSync(new URL('../src/routes/inbox.ts',import.meta.url),'utf8').split('router.post("/conversations/:id/ai-respond"')[1];
  assert.ok(src.indexOf('legacyAiDispatchRevision')<src.indexOf('generateReply'));
  assert.ok(src.indexOf('legacyAiMayDispatch')>src.indexOf('generateReply'));
  assert.ok(src.indexOf('legacyAiMayDispatch')<src.indexOf('sendMessageByJid'));
  assert.match(src,/m.instance_id=c.instance_id AND m.remote_jid=c.remote_jid/);
});
if(process.env.RADAR_PGLITE_MODULE){
  const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);
  const pg=new PGlite();await pg.waitReady;
  const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);const meta={affectedRows:r.affectedRows};return [/^\s*SELECT/i.test(sql)?r.rows:meta,meta];};
  const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null};
  const service=load('../src/services/nativeInboxAi.ts',{'../config/database':db,'./nativeInbox':nativeError});
  const store=new service.NativeInboxAiStore(),scope={userId:'owner',brandId:'a'};
  await pg.exec(`
    CREATE TABLE whatsapp_instances(id TEXT PRIMARY KEY,created_by TEXT,brand_id TEXT,owner_type TEXT);
    CREATE TABLE whatsapp_conversations(id TEXT PRIMARY KEY,instance_id TEXT,remote_jid TEXT,ai_mode TEXT,ai_lock_human BOOLEAN,ai_last_decision_json JSONB,ai_updated_at TIMESTAMP,ai_updated_by TEXT,updated_at TIMESTAMP);
    CREATE TABLE ai_global_settings(brand_id TEXT PRIMARY KEY,auto_reply_enabled BOOLEAN);
    CREATE TABLE ai_conversation_decisions(id TEXT PRIMARY KEY,conversation_id TEXT,user_id TEXT,brand_id TEXT,decision_type TEXT,mode TEXT,summary TEXT,payload_json JSONB,created_at TIMESTAMP DEFAULT NOW());
    INSERT INTO whatsapp_instances VALUES('ia','owner','a','admin'),('ib','owner','b','admin'),('ic','other','a','admin'),('iu','owner',NULL,'admin'),('if','owner','a','affiliate');
    INSERT INTO whatsapp_conversations VALUES('ca','ia','5585000000000@s.whatsapp.net','supervised',TRUE,NULL,NOW(),'owner',NOW()),
      ('cb','ib','other','manual',FALSE,NULL,NOW(),'owner',NOW()),('cc','ic','other','manual',FALSE,NULL,NOW(),'other',NOW()),
      ('cu','iu','other','autonomous',TRUE,NULL,NOW(),'owner',NOW()),('cf','if','other','manual',FALSE,NULL,NOW(),'owner',NOW());
    INSERT INTO ai_global_settings VALUES('a',TRUE),('b',FALSE);
    INSERT INTO ai_conversation_decisions(id,conversation_id,user_id,brand_id,decision_type,mode,summary,payload_json)
      VALUES('d1','ca','owner','a','autonomous_reply','supervised','secret summary','{"text":"secret raw"}'),
      ('d2','ca','owner','b','autonomous_reply','autonomous','wrong brand','{}'),
      ('d3','ca','other','a','mode_update','manual','wrong owner','{}');
  `);
  const change=(before,mode)=>service.parseNativeAiChange({mode,expected_mode:before.mode,expected_revision:before.revision,acknowledge:true});
  test('real PostgreSQL read exact brand+owner+admin and strips raw legacy decision data',async()=>{
    const st=await store.read(scope,'ca');assert.equal(st.mode,'supervised_legacy');assert.equal(st.global_enabled,true);
    assert.equal(st.capabilities.autonomous,false);assert.equal(st.capabilities.generation,false);assert.equal(st.decisions.length,1);
    assert.doesNotMatch(JSON.stringify(st),/secret|wrong brand|wrong owner/);
    for(const c of ['cb','cc','cu','cf'])await assert.rejects(store.read(scope,c),e=>e.status===404);
  });
  test('real PostgreSQL native review always commits legacy manual; audit atomic, stale update rejected',async()=>{
    const before=await store.read(scope,'ca');const old=await guard.legacyAiDispatchRevision({execute:run},{...target,mode:'supervised'});assert.notEqual(old,null);
    const next=await store.change(scope,'ca',change(before,'supervised_review'));
    assert.equal(next.mode,'supervised_review');assert.equal(next.legacy_mode,'manual');assert.equal(next.global_enabled,true);
    assert.equal(next.decisions.filter(d=>d.type==='review_enabled').length,1);
    assert.equal(await guard.legacyAiMayDispatch({execute:run},{...target,mode:'supervised'},old),false);
    const row=(await pg.query("SELECT ai_mode,ai_lock_human FROM whatsapp_conversations WHERE id='ca'")).rows[0];
    assert.equal(row.ai_mode,'manual');assert.equal(row.ai_lock_human,false);
    await assert.rejects(store.change(scope,'ca',change(before,'manual')),e=>e.status===409);
    const repeated=await store.change(scope,'ca',change(next,'supervised_review'));assert.equal(repeated.decisions.filter(d=>d.type==='review_enabled').length,1);
    const manual=await store.change(scope,'ca',change(next,'manual'));assert.equal(manual.mode,'manual');
    assert.ok(manual.decisions.some(d=>d.type==='human_takeover'));
    await assert.rejects(store.change(scope,'cb',change(manual,'supervised_review')),e=>e.status===404);
  });
  test('HTTP route denies unauthenticated/affiliate/brand mismatch/unsafe mode; only exact safe PATCH',async()=>{
    const express=require('express'),app=express();app.use(express.json());
    const route=load('../src/routes/nativeInboxAi.ts',{
      express,
      '../middleware/auth':{authMiddleware:(r,s,n)=>{if(r.headers.authorization!=='Bearer fixture')return s.sendStatus(401);r.user={userId:'owner'};n();}},
      '../middleware/brandContext':{requireBrandContext:(r,s,n)=>{r.brandId='a';n();}},
      '../middleware/planGuard':{requireModuleAndPlan:m=>(r,s,n)=>{assert.equal(m,'whatsapp');n();}},
      '../services/platformTools':{getPlatformTools:async()=>({maintenance_mode:false,modules:{whatsapp:true}})},
      '../services/instanceOwnership':{resolveInstanceAuthScope:r=>({ownerUserId:'owner',isAffiliate:r.headers['x-affiliate']==='yes'})},
      '../services/nativeInbox':nativeError,'../services/nativeInboxAi':service,'../utils/logger':{logger:{error:()=>{}}},
    });
    app.use('/api/inbox-native-ai',route.default);
    const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
    try{
      const url='http://127.0.0.1:'+server.address().port+'/api/inbox-native-ai/conversations/ca';
      const call=(headers={},body)=>fetch(url,{method:body?'PATCH':'GET',headers:{Authorization:'Bearer fixture','x-brand-id':'a','Content-Type':'application/json',...headers},body:body?JSON.stringify(body):undefined});
      assert.equal((await call({Authorization:'x'})).status,401);
      assert.equal((await call({'x-affiliate':'yes'})).status,403);
      assert.equal((await call({'x-brand-id':'b'})).status,403);
      const good=await call();assert.equal(good.headers.get('cache-control'),'no-store');const data=(await good.json()).ai;
      assert.equal((await call({}, {mode:'autonomous',acknowledge:true,expected_mode:data.mode,expected_revision:data.revision})).status,409);
      const next=await call({}, {mode:'supervised_review',acknowledge:true,expected_mode:data.mode,expected_revision:data.revision});
      assert.equal(next.status,200);assert.equal((await next.json()).ai.legacy_mode,'manual');
    }finally{await new Promise(r=>server.close(r));}
  });
  test.after(()=>pg.close());
}else test('PostgreSQL and Express scope fixture',{skip:'Set RADAR_PGLITE_MODULE'},()=>{});
