import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url);
let ts;try{ts=require('typescript');}catch{ts=require('../frontend/node_modules/typescript');}
const source=readFileSync(new URL('../src/services/nativeInbox.ts',import.meta.url),'utf8');
function load(db={}){
 const out=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
 assert.deepEqual(out.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error),[]);
 const exports={};vm.runInNewContext(out.outputText,{exports,Date,require:p=>p==='crypto'?crypto:db});return exports;
}
const id=n=>n.toString(16).padStart(32,'0'),s={userId:'owner',brandId:'a'};
const {parseReply,directReplyPhone}=load();
test('reply accepts one exact scoped text, not group/LID or unverified number',()=>{
 assert.equal(parseReply({operationId:id(1),message:' ola '}).text,'ola');
 for(const body of [{operationId:'bad',message:'x'},{operationId:id(1),message:''},{operationId:id(1),message:'x'.repeat(4097)}])assert.throws(()=>parseReply(body));
 assert.equal(directReplyPhone({remote_jid:'5585000000000@s.whatsapp.net',contact_phone:'+55 85 00000-0000'}),'5585000000000');
 for(const c of [{remote_jid:'5585000000000@lid'},{remote_jid:'123@g.us'},{remote_jid:'5585000000000@s.whatsapp.net',contact_phone:'5585111111111'},{remote_jid:'5585000000000@s.whatsapp.net',is_group:true}])assert.equal(directReplyPhone(c),null);
});
test('route requires exact brand, paid WA plan, strict block and previous inbound, no rotation',()=>{
 const route=readFileSync(new URL('../src/routes/nativeInbox.ts',import.meta.url),'utf8');
 assert.match(route,/requireModuleAndPlan\("whatsapp"\)/);assert.match(route,/req.headers\["x-brand-id"\]!==brand/);
 assert.match(route,/actor.isAffiliate/);assert.match(route,/isOptedOut\(phone,null,true\)/);assert.match(route,/store.inbound\(s,id\)/);
 assert.doesNotMatch(route,/rotation|resolveConnectedInstance|sendMessageByJid/);
 const manager=readFileSync(new URL('../src/core/instanceManager.ts',import.meta.url),'utf8');
 const strict=manager.slice(manager.indexOf('async sendNativeInboxReply'),manager.indexOf('// Send message by JID (for inbox replies)'));
 assert.match(strict,/created_by=\? AND brand_id=\?/);assert.match(strict,/await this.applySendEligibility/);
 assert.ok(strict.indexOf('this.waitForAck(id, instanceId, undefined, jid)') < strict.indexOf('sock.sendMessage(jid'));
 assert.match(strict,/result\?\.key\?\.id !== id/);
 assert.doesNotMatch(strict,/resolveSendTargetJid|sendMessageByJid|retry/i);
});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE);
 const pg=new PGlite();await pg.waitReady;
 let tail=Promise.resolve();
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);const meta={affectedRows:r.affectedRows};return [r.rows.length||/^\s*SELECT/i.test(sql)?r.rows:meta,meta];};
 const db={
  getPool:()=>({getConnection:async()=>{const prev=tail;let release;tail=new Promise(r=>release=r);await prev;return {query:run,release};}}),
  query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null,update:async(s,a)=>(await run(s,a))[1].affectedRows
 };
 await pg.exec(`
 CREATE TABLE whatsapp_instances(id TEXT PRIMARY KEY,created_by TEXT,brand_id TEXT,owner_type TEXT,name TEXT,status TEXT);
 CREATE TABLE whatsapp_conversations(id TEXT PRIMARY KEY,instance_id TEXT,remote_jid TEXT,contact_phone TEXT,contact_name TEXT,status TEXT,is_group BOOLEAN,notes TEXT,tags TEXT,pipeline_stage TEXT,ai_mode TEXT,last_message_text TEXT,last_message_at TIMESTAMP,last_message_from_me BOOLEAN,unread_count INT,created_at TIMESTAMP DEFAULT NOW(),updated_at TIMESTAMP DEFAULT NOW());
 CREATE TABLE whatsapp_messages(id TEXT PRIMARY KEY,instance_id TEXT,conversation_id TEXT,remote_jid TEXT,from_me BOOLEAN,message_type TEXT,body TEXT,message_timestamp BIGINT,status TEXT,created_at TIMESTAMP);
 INSERT INTO whatsapp_instances VALUES('ia','owner','a','admin','A','connected'),('ib','owner','b','admin','B','connected'),('inull','owner',NULL,'admin','Legacy','connected'),('iforeign','other','a','admin','Other','connected'),('iaff','owner','a','affiliate','Affiliate','connected');
 INSERT INTO whatsapp_conversations(id,instance_id,remote_jid,contact_phone,contact_name,status,is_group,notes,unread_count,last_message_at) VALUES
 ('ca','ia','5585000000000@s.whatsapp.net','5585000000000','Café Aurora','open',false,'',2,NOW()),
 ('cb','ib','5585000000000@s.whatsapp.net','5585000000000','Brisa','open',false,'',1,NOW()),
 ('cl','inull','5585000000000@s.whatsapp.net','5585000000000','Legacy','open',false,'',1,NOW()),
 ('cf','iforeign','5585000000000@s.whatsapp.net','5585000000000','Other','open',false,'',1,NOW()),
 ('caf','iaff','5585000000000@s.whatsapp.net','5585000000000','Affiliate','open',false,'',1,NOW()),
 ('cg','ia','123@g.us','','Grupo','open',true,'',0,NOW());
 INSERT INTO whatsapp_messages SELECT 'm'||lpad(n::text,3,'0'),'ia','ca','5585000000000@s.whatsapp.net',false,'text','Mensagem '||n,1700000000+n,'delivered',TIMESTAMP '2026-01-01 00:00:00' + (floor(n/3)*INTERVAL '1 sec') FROM generate_series(1,61) n;
 INSERT INTO whatsapp_messages VALUES('bad','ib','ca','5585000000000@s.whatsapp.net',false,'text','should not leak',1700000000,'received',NOW());
 `);
 const service=load(db),store=new service.NativeInboxStore();
 test('real PG exact owner / brand / admin excludes legacy, other org, affiliate and corrupt cross-instance message',async()=>{
  const r=await store.list(s,{filter:'all',search:'',offset:0,limit:40});assert.deepEqual(r.conversations.map(x=>x.id).sort(),['ca','cg']);assert.equal(r.counts.total,2);
  const unread=await store.list(s,{filter:'unread',search:'aurora',offset:0,limit:40});assert.equal(unread.conversations[0].id,'ca');
  for(const denied of ['cb','cl','cf','caf'])await assert.rejects(store.owned(s,denied),e=>e.status===404);
  const h=await store.history(s,'ca');assert.equal(h.messages.length,50);assert.ok(h.cursor);assert.ok(!h.messages.some(x=>x.id==='bad'));assert.equal(h.can_reply,true);
  const old=await store.history(s,'ca',h.cursor);assert.equal(old.messages.length,11);assert.equal(new Set([...h.messages,...old.messages].map(x=>x.id)).size,61);
  assert.equal((await store.history(s,'cg')).can_reply,false);
 });
 test('real PG status/note/read patch scoped, no cross-brand update',async()=>{
  await store.patch(s,'ca',{status:'closed',notes:'Retornar amanhã',markRead:true,stage:'negotiating',tags:['retorno','prioridade']});
  assert.equal((await store.history(s,'ca')).can_reply,false);
  const r=await store.list(s,{filter:'closed',search:'',offset:0,limit:40});assert.equal(r.conversations[0].notes,'Retornar amanhã');assert.equal(r.conversations[0].unread_count,0);assert.equal(r.conversations[0].pipeline_stage,'negotiating');assert.equal(JSON.parse(r.conversations[0].tags).length,2);
  await assert.rejects(store.patch(s,'cb',{status:'closed'}),e=>e.status===404);await store.patch(s,'ca',{status:'open'});
 });
 let sends=0;const deps=(extra={})=>({claim:store.claim.bind(store),finish:store.finish.bind(store),recordConfirmed:store.recordConfirmed.bind(store),authorize:async()=>({instanceId:'ia',jid:'5585000000000@s.whatsapp.net'}),send:async()=>{sends++;return 'ack-'+sends;},...extra});
 const send=(n,text='Olá',d=deps())=>service.performNativeReply(s,'ca',service.parseReply({operationId:id(n),message:text}),d);
 test('real PG successful ACK and replay use one dispatch; lost HTTP response receipt reopens',async()=>{
  const r=await send(1);assert.equal(r.state,'confirmed');assert.equal(sends,1);
  assert.equal((await send(1)).remote_id,r.remote_id);assert.equal(sends,1);
  assert.equal((await store.receipt(s,'ca',id(1))).state,'confirmed');
  assert.equal((await store.history(s,'ca')).messages.filter(x=>x.id===r.remote_id).length,1);
  await assert.rejects(send(1,'different'),e=>e.code==='reply_payload_mismatch');
  await assert.rejects(store.receipt({userId:'owner',brandId:'b'},'ca',id(1)),e=>e.status===404);
 });
 test('real PG uncertain never retries; no new send before explicit historical review',async()=>{
  const r=await send(2,'reply',deps({send:async()=>{sends++;return null;}}));assert.equal(r.state,'uncertain');assert.equal(sends,2);
  assert.equal((await send(2,'reply')).state,'uncertain');assert.equal(sends,2);
  await assert.rejects(send(3),e=>e.code==='reply_unresolved');
  assert.equal((await store.close(s,'ca',id(2),false)).state,'uncertain');
  assert.equal((await store.close(s,'ca',id(2),true)).state,'reviewed');
  assert.equal((await send(2,'reply')).state,'reviewed');assert.equal(sends,2);
 });
 test('real PG missing marker tombstone cancels late packet, running cannot be closed, blocked before send',async()=>{
  assert.equal((await store.close(s,'ca',id(4),true)).state,'cancelled');assert.equal((await send(4)).state,'cancelled');assert.equal(sends,2);
  const c=await store.claim(s,'ca',parseReply({operationId:id(5),message:'pending'}));assert.equal(c.owned,true);
  assert.equal((await store.close(s,'ca',id(5),true)).state,'pending');
  await assert.rejects(send(6),e=>e.code==='reply_unresolved');
  await store.finish(s,'ca',id(5),'blocked',null,'test');
  const blocked=await send(6,'x',deps({authorize:async()=>{throw new service.NativeInboxError('recipient_blocked');}}));
  assert.equal(blocked.state,'blocked');assert.equal(blocked.reason,'recipient_blocked');assert.equal(sends,2);
  const rls=await pg.query("SELECT relrowsecurity FROM pg_class WHERE relname='native_inbox_replies'");assert.equal(rls.rows[0].relrowsecurity,true);
 });
 test('HTTP router: authenticated fixture, exact brand, plan, opt-out, successful ACK and safe replay',async()=>{
  const express=require('express'),app=express();app.use(express.json());
  let localDispatches=0,optedOut=false,enabled=true;
  const routeSrc=readFileSync(new URL('../src/routes/nativeInbox.ts',import.meta.url),'utf8');
  const out=ts.transpileModule(routeSrc,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});
  assert.deepEqual(out.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error),[]);
  const modules={
    express,
    "../middleware/auth":{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer fixture')return res.status(401).json({error:'unauthorized'});req.user={userId:'owner'};next();}},
    "../middleware/brandContext":{requireBrandContext:(req,res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
    "../middleware/planGuard":{requireModuleAndPlan:(m)=>(req,res,next)=>m==='whatsapp'&&enabled?next():res.status(403).json({error:'plan'})},
    "../services/platformTools":{getPlatformTools:async()=>({maintenance_mode:false,modules:{whatsapp:true}})},
    "../services/instanceOwnership":{resolveInstanceAuthScope:()=>({ownerUserId:'owner',isAffiliate:false})},
    "../services/lgpdOptout":{lgpdOptoutService:{isOptedOut:async(_p,_e,strict)=>{assert.equal(strict,true);return optedOut;}}},
    "../services/whatsappSendEligibility":{runWithWaSendContext:async(ctx,fn)=>{assert.equal(ctx.brandId,'a');assert.equal(ctx.purpose,'human_reply');return fn();},whatsappSendEligibility:{isBlocked:async()=>({blocked:false})}},
    "../services/nativeInbox":service,"../utils/logger":{logger:{error:()=>{}}},
  };
  const exports={};vm.runInNewContext(out.outputText,{exports,require:n=>{if(n in modules)return modules[n];throw Error(n);}});
  app.set('instanceManager',{sendNativeInboxReply:async(i,j,text,owner,brand)=>{assert.equal(i,'ia');assert.equal(j,'5585000000000@s.whatsapp.net');assert.equal(owner,'owner');assert.equal(brand,'a');localDispatches++;return 'http-ack-'+localDispatches;}});
  app.use('/api/inbox-native',exports.default);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  try{
    const root='http://127.0.0.1:'+server.address().port+'/api/inbox-native';
    async function call(path,{brand='a',token='fixture',body,method=body?'POST':'GET'}={}){
      const r=await fetch(root+path,{method,headers:{Authorization:'Bearer '+token,...(brand?{'x-brand-id':brand}:{}),'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});return {status:r.status,data:await r.json()};
    }
    assert.equal((await call('/conversations',{token:'wrong'})).status,401);
    assert.equal((await call('/conversations',{brand:''})).status,403);
    assert.equal((await call('/conversations/ca/messages',{brand:'b'})).status,404);
    enabled=false;assert.equal((await call('/conversations')).status,403);enabled=true;
    optedOut=true;
    const blocked=await call('/conversations/ca/reply',{body:{operationId:id(10),message:'não enviar'}});assert.equal(blocked.data.receipt.state,'blocked');assert.equal(localDispatches,0);optedOut=false;
    const group=await call('/conversations/cg/reply',{body:{operationId:id(11),message:'não enviar'}});assert.equal(group.data.receipt.state,'blocked');assert.equal(localDispatches,0);
    const payload={operationId:id(12),message:'Resposta individual QA'};
    const first=await call('/conversations/ca/reply',{body:payload});assert.equal(first.data.receipt.state,'confirmed');
    assert.equal((await call('/conversations/ca/reply',{body:payload})).data.receipt.state,'confirmed');assert.equal(localDispatches,1);
    const recovered=await call('/conversations/ca/replies/'+id(12));assert.equal(recovered.data.receipt.remote_id,'http-ack-1');
    const history=await call('/conversations/ca/messages');assert.equal(history.data.messages.filter(m=>m.id==='http-ack-1').length,1);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>pg.close());
}else test('PostgreSQL fixture integration',{skip:'Set RADAR_PGLITE_MODULE'},()=>{});
