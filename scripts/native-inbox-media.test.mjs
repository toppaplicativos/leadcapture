import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {mkdtemp,writeFile,symlink,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url);
const ts=require('typescript');
function load(relative,modules={}){
 const source=readFileSync(new URL(relative,import.meta.url),'utf8');
 const out=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});
 assert.deepEqual(out.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error),[]);
 const exports={};
 vm.runInNewContext(out.outputText,{exports,Buffer,Date,__dirname:'/tmp/native-inbox-media-test',require:p=>p in modules?modules[p]:require(p)});
 return exports;
}
const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jf6gAAAAASUVORK5CYII=','base64');
const op=n=>n.toString(16).padStart(32,'0');
const scope={userId:'owner',brandId:'a'};
const fields=(n=1,caption='Recibo de exemplo')=>({operationId:op(n),filename:'anexo.png',mime:'image/png',caption});
const file=(bytes=png)=>({buffer:bytes,originalname:'anexo.png',mimetype:'image/png',size:bytes.length});
const inboxSource=load('../src/services/nativeInbox.ts',{'../config/database':{}});
const mediaSource=load('../src/services/nativeInboxMedia.ts',{'../config/database':{},'./nativeInbox':inboxSource});
test('attachment validates byte signature, mime, filename, size and caption; content changes fingerprint',()=>{
 const a=mediaSource.parseNativeAttachment(fields(),file());
 assert.equal(a.kind,'image');assert.equal(a.mime,'image/png');assert.equal(a.filename,'anexo.png');
 assert.notEqual(a.hash,mediaSource.parseNativeAttachment(fields(1,'Outra legenda'),file()).hash);
 for(const bad of [
   {...fields(),filename:'../../anexo.png'},
   {...fields(),mime:'image/jpeg'},
   {...fields(),filename:'x.svg'},
   {...fields(),caption:'x'.repeat(1025)},
   {...fields(),operationId:'bad'},
 ]) assert.throws(()=>mediaSource.parseNativeAttachment(bad,file()));
 assert.throws(()=>mediaSource.parseNativeAttachment(fields(),file(Buffer.from('<html>invalid</html>'))));
 const bomb=Buffer.from(png);bomb.writeUInt32BE(100000,16);
 assert.throws(()=>mediaSource.parseNativeAttachment(fields(),file(bomb)));
 assert.throws(()=>mediaSource.parseNativeAttachment(fields(),file(Buffer.alloc(8*1024*1024+1))),e=>e.status===413);
 const audio=Buffer.from('ID3'+'.'.repeat(20));
 assert.throws(()=>mediaSource.parseNativeAttachment({operationId:op(1),filename:'som.mp3',mime:'audio/mpeg',caption:'not-supported'}, {buffer:audio,originalname:'som.mp3',mimetype:'audio/mpeg',size:audio.length}),e=>e.code==='audio_caption_unavailable');
});
test('legacy inbound resolver only accepts exact generated local filename; never absolute URL/traversal/symlink',async()=>{
 const root=await mkdtemp(path.join(tmpdir(),'media-qa-'));
 try{
  await writeFile(path.join(root,'123_mid1.png'),png);
  await symlink(path.join(root,'123_mid1.png'),path.join(root,'123_mid2.png'));
  const row={message_type:'image',filename:'safe.png',mime:'image/png',media_url:'/uploads/inbox-media/incoming/123_mid1.png'};
  const good=await mediaSource.readLegacyInbound(row,'mid1',root);
  assert.equal(good.legacy,true);assert.equal(good.filename,'safe.png');assert.deepEqual(good.bytes,png);
  for(const [url,mid] of [
   ['https://example.invalid/uploads/inbox-media/incoming/123_mid1.png','mid1'],
   ['/uploads/inbox-media/incoming/../123_mid1.png','mid1'],
   ['/uploads/inbox-media/incoming/%2e%2e/123_mid1.png','mid1'],
   ['/uploads/inbox-media/incoming/123_mid1.png','other'],
   ['/uploads/inbox-media/incoming/123_mid2.png','mid2'],
   ['/uploads/inbox-media/123_mid1.png','mid1'],
  ])await assert.rejects(mediaSource.readLegacyInbound({...row,media_url:url},mid,root),e=>e.status===404);
 }finally{await rm(root,{recursive:true,force:true});}
});

if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE), dbpg=new PGlite();await dbpg.waitReady;
 let tail=Promise.resolve();
 const run=async(sql,params=[])=>{
  let n=0;const r=await dbpg.query(sql.replace(/\?/g,()=>'$'+(++n)),params);
  const meta={affectedRows:r.affectedRows};
  return [r.rows.length||/^\s*SELECT/i.test(sql)?r.rows:meta,meta];
 };
 const db={
  getPool:()=>({getConnection:async()=>{const prev=tail;let release;tail=new Promise(r=>release=r);await prev;return {query:run,release};}}),
  query:async(s,a)=>(await run(s,a))[0],queryOne:async(s,a)=>(await run(s,a))[0][0]||null,update:async(s,a)=>(await run(s,a))[1].affectedRows,
 };
 await dbpg.exec(`
 CREATE TABLE whatsapp_instances(id VARCHAR(36) PRIMARY KEY,created_by TEXT,brand_id TEXT,owner_type TEXT,name TEXT,phone TEXT,status TEXT);
 CREATE TABLE whatsapp_conversations(id VARCHAR(36) PRIMARY KEY,instance_id VARCHAR(36),remote_jid TEXT,contact_phone TEXT,contact_name TEXT,status TEXT,is_group BOOLEAN,notes TEXT,tags TEXT,pipeline_stage TEXT,ai_mode TEXT,last_message_text TEXT,last_message_at TIMESTAMP,last_message_from_me BOOLEAN,unread_count INT,created_at TIMESTAMP DEFAULT NOW(),updated_at TIMESTAMP DEFAULT NOW());
 CREATE TABLE whatsapp_messages(id VARCHAR(36) PRIMARY KEY,instance_id VARCHAR(36),conversation_id VARCHAR(36),remote_jid TEXT,from_me BOOLEAN,message_type TEXT,body TEXT,message_timestamp BIGINT,status TEXT,created_at TIMESTAMP DEFAULT NOW());
 INSERT INTO whatsapp_instances VALUES ('ia','owner','a','admin','A','5585999999999','connected'), ('ib','owner','b','admin','B','5585111111111','connected'), ('ix','other','a','admin','X',NULL,'connected');
 INSERT INTO whatsapp_conversations(id,instance_id,remote_jid,contact_phone,contact_name,status,is_group,unread_count) VALUES
 ('ca','ia','5585000000000@s.whatsapp.net','5585000000000','Café QA','open',FALSE,1),
 ('cb','ib','5585000000000@s.whatsapp.net','5585000000000','Another org','open',FALSE,1),
 ('cx','ix','5585000000000@s.whatsapp.net','5585000000000','Another owner','open',FALSE,1),
 ('cg','ia','123@g.us','123','Group','open',TRUE,1),('cz','ia','5585000000001@s.whatsapp.net','5585000000001','No incoming','open',FALSE,0);
 INSERT INTO whatsapp_messages(id,instance_id,conversation_id,remote_jid,from_me,message_type,body,message_timestamp,status) VALUES
 ('m1','ia','ca','5585000000000@s.whatsapp.net',FALSE,'text','Olá',1700000000,'delivered'),
 ('m2','ib','cb','5585000000000@s.whatsapp.net',FALSE,'text','Another org',1700000000,'delivered'),
 ('conflict','ib','cb','5585000000000@s.whatsapp.net',TRUE,'text','Other event',1700000000,'sent');
 `);
 const inbox=load('../src/services/nativeInbox.ts',{'../config/database':db});
 const media=load('../src/services/nativeInboxMedia.ts',{'../config/database':db,'./nativeInbox':inbox});
 const store=new inbox.NativeInboxStore();
 test('native media router: shared ledger, scoped ACK and private media delivery, replay & opt-out',async()=>{
  const express=require('express'),app=express();app.use(express.json());
  let dispatches=0,optedOut=false,ack='ack-1',enabled=true;
  const router=load('../src/routes/nativeInboxMedia.ts',{
    '../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer fixture')return res.status(401).json({error:'unauthorized'});req.user={userId:'owner'};next();}},
    '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId=req.headers['x-brand-id']||'a';next();}},
    '../middleware/planGuard':{requireModuleAndPlan:()=>(_req,res,next)=>enabled?next():res.status(403).json({error:'plan'})},
    '../services/platformTools':{getPlatformTools:async()=>({maintenance_mode:false,modules:{whatsapp:true}})},
    '../services/instanceOwnership':{resolveInstanceAuthScope:()=>({ownerUserId:'owner',isAffiliate:false})},
    '../services/lgpdOptout':{lgpdOptoutService:{isOptedOut:async(phone,_e,strict)=>{assert.equal(phone,'5585000000000');assert.equal(strict,true);return optedOut;}}},
    '../services/whatsappSendEligibility':{whatsappSendEligibility:{isBlocked:async()=>({blocked:false})},runWithWaSendContext:async(ctx,fn)=>{assert.equal(ctx.brandId,'a');assert.equal(ctx.purpose,'human_reply');return fn();}},
    '../services/nativeInbox':inbox,'../services/nativeInboxMedia':media,'../utils/logger':{logger:{warn:()=>{}}},
  }).default;
  app.set('instanceManager',{sendNativeInboxMedia:async(i,j,payload,owner,brand)=>{
   assert.equal(i,'ia');assert.equal(j,'5585000000000@s.whatsapp.net');assert.equal(owner,'owner');assert.equal(brand,'a');assert.deepEqual(payload.bytes,png);assert.equal(payload.filePath,undefined);dispatches++;return ack;
  }});
  app.use('/api/inbox-native-media',router);
  const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.once('listening',r));
  const root='http://127.0.0.1:'+server.address().port+'/api/inbox-native-media';
  const headers=brand=>({Authorization:'Bearer fixture','x-brand-id':brand});
  async function send(id,n,{brand='a',caption='Recibo de exemplo',mime='image/png'}={}){
    const form=new FormData();const f=fields(n,caption);f.mime=mime;
    for(const [k,v]of Object.entries(f))form.append(k,v);
    form.append('file',new Blob([png],{type:mime}),'anexo.png');
    const r=await fetch(root+'/conversations/'+id+'/send',{method:'POST',headers:headers(brand),body:form});
    return {status:r.status,body:await r.json()};
  }
  try{
    const auth=await fetch(root+'/conversations/ca/send',{method:'POST'});assert.equal(auth.status,401);
    assert.equal((await send('ca',10,{brand:'b'})).status,404);assert.equal((await send('cx',11)).status,404);
    enabled=false;assert.equal((await send('ca',11)).status,403);enabled=true;
    assert.equal((await send('ca',12,{mime:'image/jpeg'})).status,400);
    const blocked=await send('cg',13);assert.equal(blocked.status,200,JSON.stringify(blocked));assert.equal(blocked.body.receipt.state,'blocked');
    const noInbound=await send('cz',14);assert.equal(noInbound.body.receipt.state,'blocked');
    optedOut=true;const opted=await send('ca',15);assert.equal(opted.body.receipt.reason,'recipient_blocked');assert.equal(dispatches,0);optedOut=false;

    const sent=await send('ca',16);
    assert.equal(sent.status,200,JSON.stringify(sent.body));assert.equal(sent.body.receipt.state,'confirmed',JSON.stringify(sent.body));
    assert.equal(sent.body.receipt.remote_id,'ack-1');assert.equal(dispatches,1);
    assert.equal((await send('ca',16)).body.receipt.state,'confirmed');assert.equal(dispatches,1);
    assert.equal((await send('ca',16,{caption:'Changed'})).status,409);
    const history=await store.history(scope,'ca');
    assert.equal(history.messages.filter(x=>x.id==='ack-1').length,1);
    assert.equal(history.messages.find(x=>x.id==='ack-1').media_filename,'anexo.png');
    const dbMessage=await db.queryOne('SELECT media_url,body,media_size FROM whatsapp_messages WHERE id=?',['ack-1']);
    assert.equal(dbMessage.media_url,null);assert.equal(dbMessage.body,'Recibo de exemplo');assert.equal(Number(dbMessage.media_size),png.length);
    const f=await fetch(root+'/conversations/ca/messages/ack-1/file',{headers:headers('a')});
    assert.equal(f.status,200);assert.equal(f.headers.get('x-media-legacy'),'0');assert.equal(f.headers.get('x-brand-id'),'a');
    assert.equal(f.headers.get('cache-control'),'private, no-store, max-age=0');assert.equal(f.headers.get('x-content-type-options'),'nosniff');
    assert.equal(f.headers.get('x-media-id'),'ack-1');assert.deepEqual(Buffer.from(await f.arrayBuffer()),png);
    assert.equal((await fetch(root+'/conversations/cb/messages/ack-1/file',{headers:headers('b')})).status,404);
    assert.equal((await fetch(root+'/conversations/ca/messages/ack-1/file',{headers:headers('b')})).status,404);
    const rls=await dbpg.query("SELECT relrowsecurity FROM pg_class WHERE relname='native_inbox_media'");assert.equal(rls.rows[0].relrowsecurity,true);

    ack=null;const unknown=await send('ca',17);assert.equal(unknown.body.receipt.state,'uncertain');assert.equal(dispatches,2);
    assert.equal((await send('ca',17)).body.receipt.state,'uncertain');assert.equal(dispatches,2);
    await assert.rejects(store.claim(scope,'ca',inbox.parseReply({operationId:op(18),message:'text while media unresolved'})),e=>e.code==='reply_unresolved');
    await store.close(scope,'ca',op(17),true);
    assert.equal((await send('ca',17)).body.receipt.state,'reviewed');assert.equal(dispatches,2);
    ack='conflict';const collision=await send('ca',19);assert.equal(collision.body.receipt.state,'uncertain');assert.equal(dispatches,3);
    const unchanged=await db.queryOne('SELECT body,conversation_id FROM whatsapp_messages WHERE id=?',['conflict']);
    assert.equal(unchanged.body,'Other event');assert.equal(unchanged.conversation_id,'cb');
    const blobs=await dbpg.query('SELECT message_id FROM native_inbox_media');assert.equal(blobs.rows.length,1);
    await dbpg.query("DELETE FROM whatsapp_messages WHERE id='ack-1'");
    assert.equal((await dbpg.query('SELECT message_id FROM native_inbox_media')).rows.length,0);
  }finally{await new Promise(r=>server.close(r));}
 });
 test.after(()=>dbpg.close());
}
