import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={},extra={}){
 const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
 vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,JSON,URL,fetch,AbortSignal,...extra,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;
}
const composer=load('../src/services/nativeInstagramComposer.ts',{'../config/database':{getPool(){throw Error('test pool expected')}}});
const scope={userId:'owner-a',brandId:'brand-a'},asset='a'.repeat(40),asset2='b'.repeat(40),other='c'.repeat(40);
function data(over={}){return {type:'CAROUSEL',caption:'Legenda',media:['private:'+asset2,'private:'+asset],alt_text:'Descrição acessível',location:'Fortaleza',tags:['aurora'],collaborators:['brisa'],share_to_feed:true,audio_name:'',proposed_wall:'2027-01-02T00:05',...over};}
function payload(d=data(),over={}){return {operation_id:'1'.repeat(32),id:null,revision:0,draft:d,...over};}
async function fixture(t){const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec("CREATE ROLE anon; CREATE ROLE authenticated; CREATE TABLE brand_units(id text primary key,user_id text,status text);INSERT INTO brand_units VALUES('brand-a','owner-a','active'),('brand-b','owner-b','active'),('brand-c','owner-a','active');CREATE TABLE native_gallery_private_assets(user_id text,brand_id text,id text,archived boolean);CREATE TABLE instagram_posts(id text,status text,scheduled_at timestamptz);CREATE TABLE instagram_caption_templates(id text primary key,brand_id text not null,label text,body text,created_at timestamptz default now());");
 await pg.query("INSERT INTO native_gallery_private_assets VALUES('owner-a','brand-a',$1,false),('owner-a','brand-a',$2,false),('owner-b','brand-b',$3,false)",[asset,asset2,other]);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-instagram-composer.sql',import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_instagram_composer_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true),('owner-a','brand-c',true)");
 const db={query:async(sql,args=[])=>{let k=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++k)),args);return [r.rows,{affectedRows:r.affectedRows}]},release(){}};const pool=()=>({getConnection:async()=>db});
 return {pg,store:new composer.NativeInstagramComposer(pool),pool};
}
test('wall clock explicit Fortaleza, rejects impossible date',()=>{assert.equal(composer.proposedUtc('2027-01-02T00:05'),'2027-01-02T03:05:00.000Z');assert.throws(()=>composer.proposedUtc('2027-02-30T00:00'),/invalid_proposal_date/);assert.throws(()=>composer.proposedUtc('2027-01-02T24:00'),/invalid_proposal_date/);});
test('save private ordered carousel, retry lost response, reopen independent service, revise, no legacy post',async t=>{const {pg,store,pool}=await fixture(t);process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED);
 const p=payload(),first=await store.save(scope,p),otherStore=new composer.NativeInstagramComposer(pool),second=await otherStore.save(scope,p);
 assert.deepEqual(JSON.parse(JSON.stringify(first)),JSON.parse(JSON.stringify(second)));assert.deepEqual(Array.from(second.draft.media),p.draft.media);assert.equal(second.draft.proposed_utc,'2027-01-02T03:05:00.000Z');
 const list=await otherStore.list(scope);assert.equal(list.length,1);assert.equal(list[0].id,first.draft.id);await assert.rejects(otherStore.save(scope,payload(data({caption:'Different'}))),/operation_conflict/);
 const revised=await otherStore.save(scope,payload(data({media:['private:'+asset,'private:'+asset2]}),{operation_id:'2'.repeat(32),id:first.draft.id,revision:1}));
 assert.equal(revised.draft.revision,2);await assert.rejects(otherStore.save(scope,payload(data(),{operation_id:'3'.repeat(32),id:first.draft.id,revision:1})),/revision_conflict/);
 assert.equal((await pg.query("SELECT count(*)::int n FROM instagram_posts")).rows[0].n,0);
 assert.equal((await pg.query("SELECT count(*)::int n FROM native_instagram_draft_receipts")).rows[0].n,2);
});
test('disabled, cross-brand asset, forbidden status, cross-brand draft and archived image',async t=>{const {pg,store}=await fixture(t);delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED;await assert.rejects(store.save(scope,payload()),/composer_disabled/);
 process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED);
 await assert.rejects(store.save(scope,payload(data({media:['private:'+other]}))),/media_unavailable/);
 await assert.rejects(store.save(scope,payload(data({status:'scheduled'}))),/invalid_input/);
 const first=await store.save(scope,payload());await assert.rejects(store.save({...scope,brandId:'brand-c'},payload(data({media:[]}),{id:first.draft.id,revision:1,operation_id:'3'.repeat(32)})),/draft_unavailable/);
 await pg.query("UPDATE native_gallery_private_assets SET archived=true WHERE id=$1",[asset]);await assert.rejects(store.save(scope,payload(data(),{operation_id:'4'.repeat(32)})),/media_unavailable/);
 assert.equal((await store.list({userId:'owner-b',brandId:'brand-b'})).length,0);
});
test('actual Express routes require exact owner and brand, module gate and no-store',async t=>{
 const {pool}=await fixture(t);process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED);
 const express=require('express');
 const router=load('../src/routes/nativeInstagramStudio.ts',{
  '../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer qa')return res.sendStatus(401);req.user={id:'owner-a'};next();}},
  '../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId='brand-a';next();}},
  '../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:req.headers['x-actor']||'owner-a',ownerUserId:'owner-a',isAffiliate:false})},
  '../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{instagram:true}})},
  '../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeInstagramStudio':{NativeInstagramStudio:class{}},'../services/nativeInstagramPerformance':{NativeInstagramPerformance:class{}},'../services/nativeInstagramInbox':{NativeInstagramInbox:class{},InboxError:class extends Error{}},'../services/nativeInstagramAssistant':{NativeInstagramAssistant:class{},AssistantError:class extends Error{}},'../services/nativeInstagramVideo':{NativeInstagramVideo:class{},VideoError:class extends Error{}},'../services/nativeInstagramPublishLab':{NativeInstagramPublishLab:class{},PublishLabError:class extends Error{}},
  '../services/nativeInstagramComposer':{...composer,NativeInstagramComposer:class extends composer.NativeInstagramComposer{constructor(){super(pool);}}}
 }).default;
 const app=express();app.use(express.json());app.use('/api/instagram-studio-native',router);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.on('listening',r));t.after(()=>server.close());
 const url='http://127.0.0.1:'+server.address().port+'/api/instagram-studio-native/drafts';
 const headers={Authorization:'Bearer qa','X-Brand-Id':'brand-a','Content-Type':'application/json'};
 assert.equal((await fetch(url)).status,401);assert.equal((await fetch(url,{headers:{...headers,'X-Brand-Id':'brand-b'}})).status,403);
 assert.equal((await fetch(url,{headers:{...headers,'X-Actor':'intruder'}})).status,403);
 const saved=await fetch(url+'/save',{method:'POST',headers,body:JSON.stringify(payload())});assert.equal(saved.status,200);assert.equal(saved.headers.get('cache-control'),'no-store');
 const result=await saved.json();assert.equal(result.brand_id,'brand-a');const list=await (await fetch(url,{headers})).json();assert.equal(list.drafts[0].id,result.draft.id);
});

test('canonical brand caption templates survive retries and cannot delete sibling records',async t=>{
 const {pg,store}=await fixture(t);process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED);
 const body={operation_id:'9'.repeat(32),label:'Minha legenda',body:'Olá {marca}'};
 const a=await store.saveTemplate(scope,body),b=await store.saveTemplate(scope,body);assert.equal(a.id,b.id);
 assert.equal((await store.templates(scope)).length,1);assert.equal((await pg.query('SELECT count(*)::int n FROM instagram_caption_templates')).rows[0].n,1);
 await assert.rejects(store.saveTemplate(scope,{...body,body:'diferente'}),/operation_conflict/);
 const other=await store.deleteTemplate({userId:'owner-b',brandId:'brand-b'},{id:a.id,label:a.label,body:a.body,confirm:true});assert.equal(other.removed,false);
 await assert.rejects(store.deleteTemplate(scope,{id:a.id,label:a.label,body:'corpo alterado',confirm:true}),/revision_conflict/);
 const removed=await store.deleteTemplate(scope,{id:a.id,label:a.label,body:a.body,confirm:true});assert.equal(removed.removed,true);assert.equal((await store.templates(scope)).length,0);await store.saveTemplate(scope,body);assert.equal((await store.templates(scope)).length,0);
});
test('performance reads exact period only, ignores other brands and drafts, preserves missing metrics',async t=>{
 const {pg,pool}=await fixture(t);
 await pg.exec(`ALTER TABLE instagram_posts ADD COLUMN brand_id text,ADD COLUMN published_at timestamp,ADD COLUMN caption text,ADD COLUMN media_type text,ADD COLUMN likes_count int,ADD COLUMN comments_count int,ADD COLUMN saved int,ADD COLUMN reach_count int,ADD COLUMN impressions int;
 CREATE TABLE instagram_metrics(brand_id text,date date,followers_count int,media_count int,impressions int,reach_count int,profile_views int,accounts_engaged int);
 INSERT INTO instagram_metrics VALUES('brand-a',(now() AT TIME ZONE 'America/Fortaleza')::date-2,100,5,400,300,null,7),('brand-a',(now() AT TIME ZONE 'America/Fortaleza')::date,110,6,500,350,10,null),('brand-a',(now() AT TIME ZONE 'America/Fortaleza')::date-10,80,4,200,100,3,2),('brand-b',current_date,999,999,999,999,999,999);
 INSERT INTO instagram_posts(id,brand_id,status,published_at,caption,media_type,likes_count,comments_count,saved,reach_count,impressions) VALUES('post-a','brand-a','published',(now() AT TIME ZONE 'UTC')-interval '1 day','A','IMAGE',20,3,2,80,100),('post-old','brand-a','published',(now() AT TIME ZONE 'UTC')-interval '10 day','B','IMAGE',90,4,0,200,250),('post-other','brand-b','published',(now() AT TIME ZONE 'UTC')-interval '1 day','Other','IMAGE',999,999,999,999,999),('draft','brand-a','draft',(now() AT TIME ZONE 'UTC')-interval '1 day','draft','IMAGE',999,999,999,999,999);`);
 const m=load('../src/services/nativeInstagramPerformance.ts',{'../config/database':{getPool:pool}}),store=new m.NativeInstagramPerformance(pool);
 const r=await store.read(scope,7);assert.equal(r.metrics.length,2);assert.equal(r.metrics[0].profile_views,null);assert.equal(r.metrics[1].accounts_engaged,null);assert.equal(r.published_count,1);assert.equal(r.ranking[0].id,'post-a');
 const longer=await store.read(scope,30);assert.equal(longer.metrics.length,3);assert.equal(longer.published_count,2);assert.equal(longer.ranking[0].id,'post-old');await assert.rejects(store.read({userId:'owner-a',brandId:'brand-b'},7),/scope_required/);
});
test('inbox exact active connection, private response receipt, stale revision and connection replacement',async t=>{
 const {pg,pool}=await fixture(t);
 await pg.exec(`CREATE TABLE instagram_connections(id text primary key,brand_id text,user_id text,is_active boolean,ig_user_id text,account_id text);
 CREATE TABLE instagram_messages(id text primary key,connection_id text,brand_id text,sender_id text,direction text,message_text text,created_at timestamp);
 INSERT INTO instagram_connections VALUES('current-a','brand-a','owner-a',true,'ig-a','acc-a'),('current-b','brand-b','owner-b',true,'ig-b','acc-b');
 INSERT INTO instagram_messages VALUES('m1','current-a','brand-a','sender-1234','incoming','Pedido de orçamento',now()-interval '1 hour'),('m2','current-a','brand-a','sender-1234','outgoing','Olá, como podemos ajudar?',now()),('old','old-a','brand-a','sender-1234','incoming','wrong old identity',now()),('sibling','current-b','brand-b','sender-1234','incoming','other organization',now());
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-instagram-inbox.sql',import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_instagram_inbox_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true)");
 const x=load('../src/services/nativeInstagramInbox.ts',{'../config/database':{getPool:pool}}),store=new x.NativeInstagramInbox(pool);
 delete process.env.NATIVE_INSTAGRAM_INBOX_ENABLED;await assert.rejects(store.list(scope),/inbox_disabled/);
 process.env.NATIVE_INSTAGRAM_INBOX_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_INBOX_ENABLED);
 const a=await store.list(scope);assert.equal(a.threads.length,1);const id=a.threads[0].id;assert.equal(a.threads[0].count,2);
 const thread=await store.thread(scope,id);assert.equal(thread.messages.length,2);assert.ok(!JSON.stringify(thread).includes('wrong old identity')&&!JSON.stringify(thread).includes('other organization'));
 await assert.rejects(store.thread({userId:'owner-b',brandId:'brand-b'},id),/thread_unavailable/);
 const raw={thread_id:id,operation_id:'f'.repeat(32),revision:0,body:'Resposta privada'};
 const r=await store.save(scope,raw),retry=await store.save(scope,raw);assert.deepEqual(JSON.parse(JSON.stringify(r)),JSON.parse(JSON.stringify(retry)));
 assert.equal((await store.thread(scope,id)).reply.body,'Resposta privada');await assert.rejects(store.save(scope,{...raw,operation_id:'e'.repeat(32),body:'versão antiga'}),/revision_conflict/);
 assert.equal((await pg.query("SELECT count(*)::int n FROM instagram_messages")).rows[0].n,4);
 await pg.exec("DELETE FROM instagram_connections WHERE brand_id='brand-a';INSERT INTO instagram_connections VALUES('next-a','brand-a','owner-a',true,'ig-next','acc-next')");
 assert.equal((await store.list(scope)).threads.length,0);await assert.rejects(store.save(scope,raw),/thread_unavailable/);
});
test('assistant proposals and synthetic gate never activate legacy rules; matching FAQ and consent',async t=>{
 const {pg,pool}=await fixture(t);
 await pg.exec(`CREATE TABLE instagram_ai_settings(brand_id text,persona text,tone text,guidelines text,max_chars int,faq_json jsonb,rules_json jsonb,auto_reply_dm bool,auto_reply_comments bool,notify_whatsapp bool);
 CREATE TABLE brand_automations(user_id text,brand_id text,catalog_slug text,status text,frequency text,run_count int,success_count int);
 INSERT INTO instagram_ai_settings VALUES('brand-a','Atendimento Aurora','Direto','Não inventar preços',500,'[{"q":"Qual o horário?","a":"Atendemos das 9 às 18."}]','["Verifique disponibilidade"]',false,false,false);
 INSERT INTO brand_automations VALUES('owner-a','brand-a','ig-webhook-dm-reply','paused','event',2,1),('owner-b','brand-b','ig-webhook-comment-keyword','active','event',999,999);
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-instagram-assistant.sql',import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_instagram_assistant_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true)");
 const x=load('../src/services/nativeInstagramAssistant.ts',{'../config/database':{getPool:pool}}),store=new x.NativeInstagramAssistant(pool);
 process.env.NATIVE_INSTAGRAM_ASSISTANT_ENABLED='true';t.after(()=>delete process.env.NATIVE_INSTAGRAM_ASSISTANT_ENABLED);
 const r=await store.read(scope);assert.equal(r.legacy.states.length,1);assert.equal(r.legacy.dm,false);assert.equal(r.live_enabled,false);
 const p=JSON.parse(JSON.stringify(r.proposal));p.automations.find(v=>v.slug==='ig-webhook-comment-keyword').planned=true;p.automations.find(v=>v.slug==='ig-webhook-comment-keyword').keyword='quero';p.automations.find(v=>v.slug==='ig-webhook-comment-keyword').response='Posso ajudar!';
 const payload={operation_id:'a'.repeat(32),revision:0,proposal:p},first=await store.save(scope,payload),retry=await store.save(scope,payload);
 assert.equal(first.revision,1);assert.equal(retry.revision,1);await assert.rejects(store.save(scope,{...payload,operation_id:'b'.repeat(32)}),/revision_conflict/);
 const sim=(kind,text,consent=true,within_window=true,remaining=2)=>store.simulate(scope,{proposal:p,event:{kind,text,consent,within_window,remaining}});
 assert.equal((await sim('faq','Qual o horário?')).response,'Atendemos das 9 às 18.');
 assert.equal((await sim('faq','Pergunta desconhecida')).outcome,'manual_review');
 assert.equal((await sim('comment','quero',false)).reason,'consent_missing');assert.equal((await sim('comment','quero',true,false)).reason,'window_closed');assert.equal((await sim('comment','quero',true,true,0)).reason,'quota_exhausted');
 assert.equal((await sim('comment','não')).reason,'keyword_no_match');assert.equal((await sim('comment','QUERO!')).response,'Posso ajudar!');
 assert.equal((await sim('comment','quero')).external_actions,0);
 assert.equal((await pg.query("SELECT status FROM brand_automations WHERE brand_id='brand-a'")).rows[0].status,'paused');assert.equal((await pg.query("SELECT auto_reply_dm FROM instagram_ai_settings WHERE brand_id='brand-a'")).rows[0].auto_reply_dm,false);
});
test('signed webhook post-share types are recorded once, never story automation; unknown account/mismatched signing key excluded',async t=>{
 const express=require('express'),classifier=load('../src/services/instagramInboundMedia.ts');
 const rows=new Map(),dedup=new Set(),dispatch=[],replies=[];
 const conn={id:'connection-a',brand_id:'brand-a',user_id:'owner-a',ig_user_id:'ig-a',account_id:'acc-a',app_id:'app-a',app_secret:'secret-a'};
 const svc={getConnectionByIgUserId:async id=>id==='ig-a'?conn:null,storeIncomingMessage:async m=>{if(!rows.has(m.messageId))rows.set(m.messageId,m);},recordWebhookEvent:async e=>{if(dedup.has(e.dedupKey))return false;dedup.add(e.dedupKey);return true;}};
 const route=load('../src/routes/metaWebhook.ts',{'../utils/logger':{logger:{info(){},warn(){},error(){}}},'../services/settings':{settingsService:{getSetting:async key=>key==='meta_app_secret'?'secret-a':key==='meta_app_id'?'app-a':''}},'../services/instagram':{instagramService:svc},'../services/instagramInboundMedia':classifier,'../services/instagramEventDispatcher':{dispatchInstagramEvent:async x=>{dispatch.push(x);return {matched:0};}},'../services/instagramDmOrchestrator':{handleIncomingInstagramDm:async x=>{replies.push(x);return {path:'none',results:[]};}},'../config/database':{query:async sql=>sql.includes('SELECT DISTINCT')?[{app_secret:'secret-a'},{app_secret:'secret-b'}]:[],insert:async()=>1}}).default;
 const app=express();app.use('/hook',express.raw({type:'application/json'}),route);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.on('listening',r));t.after(()=>server.close());const url='http://127.0.0.1:'+server.address().port+'/hook';
 const event=(type,id='m1',entry='ig-a',recipient='ig-a')=>({object:'instagram',entry:[{id:entry,messaging:[{sender:{id:'customer'},recipient:{id:recipient},timestamp:1700000000000,message:{mid:id,attachments:[{type,payload:{url:'https://example.invalid/not-fetched'}}]}}]}]});
 const send=async (event,secret)=>{const body=JSON.stringify(event),signature='sha256='+crypto.createHmac('sha256',secret).update(body).digest('hex');const r=await fetch(url,{method:'POST',headers:{'Content-Type':'application/json','X-Hub-Signature-256':signature},body});await new Promise(r=>setTimeout(r,30));return r.status;};
 assert.equal(await send(event('ig_post'),'bad-secret'),401);assert.equal(rows.size,0);
 assert.equal(await send(event('ig_post'),'secret-b'),200);assert.equal(rows.size,0);
 await send(event('ig_post','m2','unknown','unknown'),'secret-a');assert.equal(rows.size,0);
 await send(event('ig_post','m3','ig-a','wrong-recipient'),'secret-a');assert.equal(rows.size,0);
 await send(event('ig_post'),'secret-a');await send(event('ig_post'),'secret-a');assert.equal(rows.size,1);assert.equal(rows.get('m1').messageText,'Publicação compartilhada');assert.equal(dispatch.length,0);assert.equal(replies.length,0);
 await send(event('share','m4'),'secret-a');await send(event('image','m5'),'secret-a');assert.equal(rows.get('m4').messageText,'Publicação compartilhada');assert.equal(rows.get('m5').messageText,'Imagem recebida');assert.equal(dispatch.length,0);
 await send(event('story_mention','m6'),'secret-a');assert.equal(rows.get('m6').messageText,'Menção no Story');assert.equal(dispatch.length,1);assert.equal(dispatch[0].evento,'mencao_story');
});
test('legacy inbound SQL exact provider identity and immutable duplicate message',async t=>{
 const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());
 await pg.exec(`CREATE TABLE brand_units(id text,user_id text,status text);CREATE TABLE instagram_connections(id text,brand_id text,user_id text,is_active bool,ig_user_id text,account_id text,app_id text);
 INSERT INTO brand_units VALUES('a','owner-a','active'),('b','owner-b','active'),('c','owner-c','archived');
 INSERT INTO instagram_connections VALUES('a-id','a','owner-a',true,'ig-a','acc-a','shared-app'),('b-id','b','owner-b',true,'ig-b','acc-b','shared-app'),('c-id','c','owner-c',true,'ig-c','acc-c','shared-app');
 CREATE TABLE instagram_messages(id text primary key,connection_id text,brand_id text,sender_id text,message_id text unique,message_text text,direction text,created_at timestamptz);`);
 const src=readFileSync(new URL('../src/services/instagram.ts',import.meta.url),'utf8');
 const lookup=src.match(/SELECT c\.\* FROM instagram_connections c JOIN brand_units b[\s\S]*?LIMIT 2/)[0].replace(/\?/g,(()=>{let n=0;return()=>'$'+(++n)})());
 assert.equal((await pg.query(lookup,['ig-a','ig-a'])).rows[0].id,'a-id');assert.equal((await pg.query(lookup,['shared-app','shared-app'])).rows.length,0);assert.equal((await pg.query(lookup,['ig-c','ig-c'])).rows.length,0);
 await pg.exec("UPDATE instagram_connections SET account_id='ig-a' WHERE id='b-id'");assert.equal((await pg.query(lookup,['ig-a','ig-a'])).rows.length,2);
 const insert=src.match(/INSERT INTO instagram_messages \(id, connection_id, brand_id, sender_id, message_id, message_text, direction, created_at\)[\s\S]*?ON CONFLICT \(message_id\) DO NOTHING/)[0].replace(/\?/g,(()=>{let n=0;return()=>'$'+(++n)})());
 await pg.query(insert,['m1','a-id','a','sender','provider-mid','Original','incoming','2027-01-01T00:00Z']);
 await pg.query(insert,['m2','b-id','b','sender','provider-mid','Incorrect','outgoing','2027-01-01T00:01Z']);
 assert.deepEqual((await pg.query('SELECT brand_id,message_text,direction FROM instagram_messages')).rows,[{brand_id:'a',message_text:'Original',direction:'incoming'}]);
});

test('video private upload confirmation actual MP4 probe and poster, scoped reference and digest',async t=>{
 const {pg,pool,store}=await fixture(t);await pg.exec(readFileSync(new URL('../docs/migrations/native-instagram-video.sql',import.meta.url),'utf8'));await pg.exec("INSERT INTO native_instagram_video_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true)");
 const fs=require('node:fs/promises'),os=require('node:os'),path=require('node:path'),cp=require('node:child_process');
 const dir=await fs.mkdtemp(path.join(os.tmpdir(),'lc-video-test-'));t.after(()=>fs.rm(dir,{recursive:true,force:true}));
 const file=path.join(dir,'sample.mp4');
 cp.execFileSync('ffmpeg',['-v','error','-y','-f','lavfi','-i','color=c=0x153d30:s=320x568:r=25:d=4','-c:v','libx264','-pix_fmt','yuv420p','-movflags','+faststart','-an',file]);
 const bytes=await fs.readFile(file),objects=new Map(),storage={signUpload:async key=>'https://qa.invalid/upload/'+key,signPreview:async key=>'https://qa.invalid/preview/'+key,get:async key=>{const f=objects.get(key);if(!f)throw Error('not uploaded');return fs.readFile(f);}};
 const x=load('../src/services/nativeInstagramVideo.ts',{'../config/database':{getPool:pool}}),video=new x.NativeInstagramVideo(pool,()=>storage);
 process.env.NATIVE_INSTAGRAM_VIDEO_ENABLED='true';process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>{delete process.env.NATIVE_INSTAGRAM_VIDEO_ENABLED;delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED;});
 const dat={operation_id:'d'.repeat(32),name:'Reel QA.mp4',kind:'REELS',size:bytes.length,sha256:crypto.createHash('sha256').update(bytes).digest('hex')};
 const first=await video.prepare(scope,dat),retry=await video.prepare(scope,dat);assert.equal(first.id,retry.id);assert.equal(first.status,'pending');
 const id=first.id.slice(6),key=first.upload_url.replace('https://qa.invalid/upload/','');
 await assert.rejects(video.finalize(scope,id),/not uploaded/);
 const wrong=path.join(dir,'wrong.mp4');await fs.writeFile(wrong,Buffer.from('incorrect'));objects.set(key,wrong);
 await assert.rejects(video.finalize(scope,id),/video_digest_mismatch/);objects.set(key,file);
 const independent=new x.NativeInstagramVideo(pool,()=>storage),ready=await independent.finalize(scope,id);assert.equal(ready.status,'ready');assert.equal(ready.width,320);assert.equal(ready.height,568);assert.equal(ready.duration_ms,4000);
 assert.equal((await independent.finalize(scope,id)).id,ready.id);assert.equal((await independent.list(scope)).length,1);
 const poster=await independent.poster(scope,id);assert.equal(Buffer.from(poster.poster_base64,'base64').subarray(8,12).toString(),'WEBP');
 await assert.rejects(independent.preview({userId:'owner-b',brandId:'brand-b'},id),/video_unavailable/);
 const d=await store.save(scope,payload(data({type:'REELS',media:[ready.id]}),{operation_id:'8'.repeat(32)}));assert.equal(d.draft.media[0],ready.id);
 await assert.rejects(store.save(scope,payload(data({type:'VIDEO',media:[ready.id]}),{operation_id:'7'.repeat(32)})),/media_unavailable/);
 assert.equal((await pg.query('SELECT count(*)::int n FROM instagram_posts')).rows[0].n,0);
});
test('Supabase storage adapter exact signed path, scoped key, no redirect or credential to external origin',async()=>{
 const calls=[],mock=async(url,options)=>{calls.push({url:String(url),options});return {ok:true,json:async()=>({url:'/object/upload/sign/ig-private-qa/'+ 'a'.repeat(64)+'/'+'b'.repeat(40)+'.mp4?token=fixture'})};};
 const x=load('../src/services/nativeInstagramVideo.ts',{'../config/database':{getPool(){}}},{fetch:mock});
 const jwt='x.'+Buffer.from(JSON.stringify({role:'authenticated',sub:'dedicated-user'})).toString('base64url')+'.fixture';
 const adapter=new x.SupabasePrivateVideoStorage('https://example-project.supabase.co','ig-private-qa','sb_publishable_fixture',jwt);
 const key='a'.repeat(64)+'/'+'b'.repeat(40)+'.mp4',u=await adapter.signUpload(key);
 assert.ok(u.startsWith('https://example-project.supabase.co/storage/v1/object/upload/sign/ig-private-qa/'));assert.equal(calls[0].options.redirect,'error');assert.equal(calls[0].options.headers['x-upsert'],'false');
 assert.throws(()=>new x.SupabasePrivateVideoStorage('https://example-project.supabase.co','ig-private-qa','sb_secret_invalid',jwt),/video_storage_unconfigured/);
});
test('synthetic publication lab validates exact revision, media and recoverable receipt; unknown never repeats',async t=>{
 const {pg,pool,store}=await fixture(t);await pg.exec(readFileSync(new URL('../docs/migrations/native-instagram-publish-lab.sql',import.meta.url),'utf8'));await pg.exec("INSERT INTO native_instagram_publish_lab_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true)");
 process.env.NATIVE_INSTAGRAM_PUBLISH_LAB_ENABLED='true';process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED='true';t.after(()=>{delete process.env.NATIVE_INSTAGRAM_PUBLISH_LAB_ENABLED;delete process.env.NATIVE_INSTAGRAM_COMPOSER_ENABLED;});
 const x=load('../src/services/nativeInstagramPublishLab.ts',{'../config/database':{getPool:pool}}),lab=new x.NativeInstagramPublishLab(pool);
 const d=await store.save(scope,payload()),p={draft_id:d.draft.id,revision:1,confirm_synthetic:true};
 const a=await lab.prepare(scope,p),b=await lab.prepare(scope,p);assert.equal(a.id,b.id);assert.equal(a.status,'queued');
 const accepted=await lab.run(scope,{id:a.id,scenario:'lost_ack'});assert.equal(accepted.status,'accepted');assert.equal(accepted.receipt,null);
 const independent=new x.NativeInstagramPublishLab(pool),confirmed=await independent.run(scope,{id:a.id,scenario:'recover'});assert.equal(confirmed.status,'confirmed');assert.equal(confirmed.attempts,1);assert.ok(confirmed.receipt.startsWith('qa-'));
 assert.equal((await independent.run(scope,{id:a.id,scenario:'normal'})).receipt,confirmed.receipt);
 const draft2=await store.save(scope,payload(data(),{operation_id:'2'.repeat(32)})),j2=await lab.prepare(scope,{draft_id:draft2.draft.id,revision:1,confirm_synthetic:true});
 assert.equal((await lab.run(scope,{id:j2.id,scenario:'unknown'})).status,'uncertain');
 assert.equal((await lab.run(scope,{id:j2.id,scenario:'normal'})).status,'uncertain');
 const draft3=await store.save(scope,payload(data(),{operation_id:'3'.repeat(32)})),j3=await lab.prepare(scope,{draft_id:draft3.draft.id,revision:1,confirm_synthetic:true});
 await store.save(scope,payload(data({caption:'nova revisão'}),{id:draft3.draft.id,revision:1,operation_id:'4'.repeat(32)}));
 assert.equal((await lab.run(scope,{id:j3.id,scenario:'normal'})).status,'stale');
 await assert.rejects(lab.run({userId:'owner-b',brandId:'brand-b'},{id:j3.id,scenario:'normal'}),/job_unavailable/);
 assert.equal((await pg.query('SELECT count(*)::int n FROM native_instagram_publish_lab_receipts')).rows[0].n,1);
 assert.equal((await pg.query('SELECT count(*)::int n FROM instagram_posts')).rows[0].n,0);
});
