import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync,writeFileSync,mkdirSync} from 'node:fs';import {createRequire} from 'node:module';import vm from 'node:vm';import crypto from 'node:crypto';import {PGlite} from '@electric-sql/pglite';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true},reportDiagnostics:true});assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);vm.runInNewContext(r.outputText,{exports,Date,Buffer,process,JSON,URL,fetch,AbortSignal,require:p=>p==='crypto'?crypto:Object.hasOwn(modules,p)?modules[p]:require(p)});return exports;}
const a={userId:'owner-a',brandId:'brand-a'},b={userId:'owner-b',brandId:'brand-b'};
const ddl="CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,status text,name text,primary_color text,secondary_color text); INSERT INTO brand_units VALUES('brand-a','owner-a','active','Aurora','#153d30','#f0c780'),('brand-b','owner-b','active','Brisa',null,null); CREATE TABLE products(id text PRIMARY KEY,user_id text,brand_id text,active boolean,name text,description text,price numeric,promo_price numeric,updated_at timestamptz DEFAULT now()); INSERT INTO products VALUES('p1','owner-a','brand-a',true,'Kit ritual','Coleção',129.90,99.90,now()),('p2','owner-a','brand-a',true,'Vela','',89,null,now()),('foreign','owner-b','brand-b',true,'Outro','',599,null,now()); CREATE TABLE ai_algorithms(function_key text PRIMARY KEY,provider text,model text,is_enabled boolean,coming_soon boolean,temperature numeric,max_tokens int,updated_at timestamptz DEFAULT now()); INSERT INTO ai_algorithms(function_key,provider,model,is_enabled,coming_soon) VALUES('image.product.studio','atlas','google/gemini-3.1-flash-image',true,false),('text.composition.director','atlas','google/gemini-2.5-flash-lite',true,false); CREATE TABLE creative_account_credits(account_id text,credits_remaining int); INSERT INTO creative_account_credits VALUES('legacy-fixture',1);";
const mig=x=>readFileSync(new URL('../docs/migrations/'+x,import.meta.url),'utf8');
function bind(sql){let n=0;return sql.replace(/\?/g,()=>'$'+(++n));}
function adapter(query,release){return {query:async(sql,args=[])=>{const r=await query(bind(sql),args);const meta={affectedRows:Number(r.rowCount??r.affectedRows??0),rowCount:Number(r.rowCount??r.affectedRows??0),command:r.command??(/^[\s]*SELECT/i.test(sql)?'SELECT':'UPDATE')};return [meta.command==='SELECT'?r.rows:meta,meta]},release};}
function services(pool,clock){
 const prev=load('../src/services/nativeCreativePreview.ts',{'../config/database':{getPool:pool},'./nativeGallery':{NativeGallery:class {}}});
 const preview=new prev.NativeCreativePreview(pool);
 const mod=load('../src/services/nativeCreativeLab.ts',{'../config/database':{getPool:pool},'./nativeCreativePreview':prev});
 return {prev,preview,mod,lab:new mod.NativeCreativeLab(pool,preview,clock)};
}
async function fixture(t,limit=12){
 const pg=new PGlite();await pg.waitReady;t.after(()=>pg.close());await pg.exec("CREATE ROLE anon; CREATE ROLE authenticated;"+ddl);
 await pg.exec(mig('native-creative-preview.sql'));await pg.exec(mig('native-creative-generation-lab.sql'));await pg.exec(mig('native-creative-lab-results.sql'));
 await pg.query("INSERT INTO native_creative_preview_brands VALUES('owner-a','brand-a',true),('owner-b','brand-b',true)");
 await pg.query("INSERT INTO native_creative_lab_brands VALUES('owner-a','brand-a',true,$1),('owner-b','brand-b',true,12)",[limit]);
 const pool=()=>({getConnection:async()=>adapter(pg.query.bind(pg),()=>{})});let now=new Date("2026-12-31T23:59:50Z");const clock=()=>now;process.env.NATIVE_CREATIVE_PREVIEW_ENABLED='true';process.env.NATIVE_CREATIVE_LAB_ENABLED='true';t.after(()=>{delete process.env.NATIVE_CREATIVE_PREVIEW_ENABLED;delete process.env.NATIVE_CREATIVE_LAB_ENABLED;});
 return {pg,pool,clock,advance:v=>now=new Date(v),...services(pool,clock)};
}
async function draft(preview,scope=a,pid='p1',n='1',extra={}){const p=await preview.preview(scope,{product_id:pid,section:'promo'});const r=await preview.save(scope,{operation_id:n.repeat(32),id:null,revision:0,product_id:pid,product_revision:p.product.revision,brief:{...p.brief,formats:['1:1'],variations:1,with_without_text:false,...extra}});return r.draft;}
const quote=(lab,d,s=a)=>lab.quote(s,{draft_id:d.id,draft_revision:d.revision});
const prep=(lab,q,n='a',s=a)=>lab.prepare(s,{operation_id:n.repeat(32),draft_id:q.draft_id,draft_revision:q.draft_revision,fingerprint:q.fingerprint,confirm_synthetic:true});
test('format × variations × with/without exact planned count; global Atlas configured, no actual charges',async t=>{
 const{pg,preview,lab}=await fixture(t,24),d=await draft(preview,a,'p1','1',{formats:['1:1','4:5','9:16','16:9'],variations:2,with_without_text:true}),q=await quote(lab,d);
 assert.equal(q.units,16);assert.equal(q.outputs.length,16);assert.equal(q.models.length,2);assert.ok(q.models.every(x=>x.provider==='atlas'));assert.equal(q.charged_credits,0);
 const j=await prep(lab,q);assert.equal(j.status,'queued');assert.equal(j.outputs.length,16);assert.equal((await lab.list(a)).balance.reserved,16);
 assert.equal((await prep(lab,q,'b')).id,j.id);assert.equal((await prep(lab,q)).id,j.id);assert.equal((await lab.list(a)).balance.reserved,16);
 const different=await draft(preview,a,'p2','2');await assert.rejects(prep(lab,await quote(lab,different),'b'),/operation_conflict/);
 const done=await lab.run(a,{id:j.id,scenario:'normal'});assert.equal(done.status,'completed');assert.ok(done.outputs.every(x=>x.attempts===1&&x.receipt.startsWith('qa-')));assert.equal((await lab.list(a)).balance.used,16);assert.equal((await lab.list(a)).balance.reserved,0);
 assert.equal((await lab.run(a,{id:j.id,scenario:'normal'})).outputs[0].receipt,done.outputs[0].receipt);
 assert.equal((await pg.query('SELECT credits_remaining FROM creative_account_credits')).rows[0].credits_remaining,1);
});
test('lost acknowledgement preserves reserved accepted receipts across independent service and UTC rollover',async t=>{
 const{pg,pool,clock,advance,preview,lab}=await fixture(t,6),d=await draft(preview,a,'p1','1',{formats:['1:1','9:16'],variations:2}),q=await quote(lab,d),j=await prep(lab,q);
 const accepted=await lab.run(a,{id:j.id,scenario:'lost_ack'});assert.equal(accepted.status,'accepted');assert.equal((await lab.list(a)).balance.reserved,4);assert.equal((await lab.list(a)).balance.used,0);
 advance('2027-01-01T00:00:05Z');const independent=services(pool,clock).lab;
 const current=await independent.list(a);assert.equal(current.balance.period,'2027-01');assert.equal(current.balance.used,0);assert.equal(current.balance.available,6);
 const same=await independent.run(a,{id:j.id,scenario:'normal'});assert.equal(same.status,'accepted');
 const recovered=await independent.run(a,{id:j.id,scenario:'recover'});assert.equal(recovered.status,'completed');assert.deepEqual(Array.from(recovered.outputs,x=>x.receipt),Array.from(accepted.outputs,x=>x.receipt));assert.ok(recovered.outputs.every(x=>x.attempts===1));
 assert.deepEqual((await pg.query("SELECT period,reserved,used FROM native_creative_lab_balances")).rows,[{period:'2026-12',reserved:0,used:4}]);
});
test('partial settles only known successes; uncertain never repeats or releases; cancellation only before attempt',async t=>{
 const{lab,preview}=await fixture(t,8),d=await draft(preview,a,'p1','1',{variations:3}),q=await quote(lab,d),j=await prep(lab,q);
 const partial=await lab.run(a,{id:j.id,scenario:'partial'});assert.equal(partial.status,'partial');assert.deepEqual(Array.from(partial.outputs,x=>x.status),['completed','rejected','rejected']);assert.equal((await lab.list(a)).balance.used,1);assert.equal((await lab.list(a)).balance.reserved,0);
 const d2=await draft(preview,a,'p2','2',{variations:3}),j2=await prep(lab,await quote(lab,d2),'b');
 const unknown=await lab.run(a,{id:j2.id,scenario:'unknown'});assert.equal(unknown.status,'uncertain');assert.equal((await lab.list(a)).balance.reserved,1);
 for(const scenario of ['recover','normal','cancel'])assert.equal((await lab.run(a,{id:j2.id,scenario})).status,'uncertain');
 const d3=await draft(preview,a,'p2','3',{variations:3}),j3=await prep(lab,await quote(lab,d3),'c'); // different saved draft
 const cancel=await lab.run(a,{id:j3.id,scenario:'cancel'});assert.equal(cancel.status,'cancelled');assert.ok(cancel.outputs.every(x=>x.attempts===0));assert.equal((await lab.list(a)).balance.reserved,1);
});
test('stale draft, changed model, old quote period, wrong owner, explicit confirmation and cap fail closed',async t=>{
 const{pg,preview,lab,advance}=await fixture(t,3),d=await draft(preview,a,'p1','1',{variations:2}),q=await quote(lab,d),j=await prep(lab,q);
 await assert.rejects(lab.run(b,{id:j.id,scenario:'normal'}),/job_unavailable/);
 await assert.rejects(lab.quote(b,{draft_id:d.id,draft_revision:1}),/draft_unavailable/);
 const d2=await draft(preview,a,'p2','2',{variations:2}),q2=await quote(lab,d2);await assert.rejects(prep(lab,q2,'b'),/lab_quota/);
 await pg.exec("UPDATE ai_algorithms SET model='new-model' WHERE function_key='image.product.studio'");
 const stale=await lab.run(a,{id:j.id,scenario:'normal'});assert.equal(stale.status,'stale');assert.equal((await lab.list(a)).balance.reserved,0);assert.ok(stale.outputs.every(x=>x.attempts===0));
 await assert.rejects(prep(lab,q2,'b'),/quote_changed/);
 const fresh=await quote(lab,d2);await pg.exec("UPDATE brand_units SET name='Nova identidade' WHERE id='brand-a'");await assert.rejects(prep(lab,fresh,'b'),/quote_changed/);advance('2027-01-01T00:00:01Z');await assert.rejects(prep(lab,fresh,'b'),/quote_changed/);
 await assert.rejects(lab.prepare(a,{operation_id:'b'.repeat(32),draft_id:d2.id,draft_revision:1,fingerprint:fresh.fingerprint,confirm_synthetic:false}),/invalid_lab_request/);
 await pg.exec("UPDATE ai_algorithms SET provider='other' WHERE function_key='text.composition.director'");await assert.rejects(quote(lab,d2),/model_unavailable/);
});
test('changed saved draft revision releases only an unattempted reservation',async t=>{
 const{pg,preview,lab}=await fixture(t,4),d=await draft(preview,a,'p1','1',{variations:2}),j=await prep(lab,await quote(lab,d));
 await preview.save(a,{operation_id:'2'.repeat(32),id:d.id,revision:d.revision,product_id:d.product.id,product_revision:d.product.revision,brief:{...d.brief,headline:'Nova revisão'}});
 const stale=await lab.run(a,{id:j.id,scenario:'normal'});assert.equal(stale.status,'stale');assert.equal((await lab.list(a)).balance.reserved,0);assert.equal((await lab.list(a)).balance.used,0);assert.ok(stale.outputs.every(x=>x.attempts===0));
});
test('private byte artifacts materialize only for completed receipts; recover exact bytes and reject corruption',async t=>{
 const{pg,pool,clock,preview,lab}=await fixture(t,12);
 const d=await draft(preview,a,'p1','1',{formats:['1:1','4:5','9:16','16:9'],variations:1,with_without_text:true}),j=await prep(lab,await quote(lab,d));
 await assert.rejects(lab.result(a,{id:j.id,ordinal:1}),/result_unavailable/);
 await lab.run(a,{id:j.id,scenario:'lost_ack'});await assert.rejects(lab.result(a,{id:j.id,ordinal:1}),/result_unavailable/);
 const done=await lab.run(a,{id:j.id,scenario:'recover'});const saved=[];
 for(const o of done.outputs){
  const r=await lab.result(a,{id:j.id,ordinal:o.ordinal});const bytes=Buffer.from(r.base64,'base64');
  assert.equal(r.receipt,o.receipt);assert.equal(r.source,'local_qa_fixture');assert.equal(r.charged_credits,0);
  assert.equal(crypto.createHash('sha256').update(bytes).digest('hex'),r.sha256);
  const meta=await require('sharp')(bytes).metadata();assert.equal(meta.format,'webp');assert.equal(meta.width,r.width);assert.equal(meta.height,r.height);
  assert.equal(r.format,o.format);saved.push(r);
 }
 const independent=services(pool,clock).lab;
 assert.equal(JSON.stringify(await independent.result(a,{id:j.id,ordinal:1})),JSON.stringify(saved[0]));
 assert.equal((await pg.query('SELECT count(*)::int AS n FROM native_creative_lab_results')).rows[0].n,8);
 assert.equal((await pg.query("SELECT relrowsecurity FROM pg_class WHERE relname='native_creative_lab_results'")).rows[0].relrowsecurity,true);
 assert.equal((await pg.query("SELECT has_table_privilege('anon','native_creative_lab_results','SELECT') AS allowed")).rows[0].allowed,false);
 assert.equal((await independent.list(a)).balance.used,8);assert.equal((await independent.list(a)).balance.reserved,0);
 await assert.rejects(independent.result(b,{id:j.id,ordinal:1}),/result_unavailable/);
 await assert.rejects(independent.result(a,{id:j.id,ordinal:1,url:'https://example.invalid'}),/invalid_lab_request/);
 assert.notEqual(saved[0].sha256,saved[1].sha256);
 if(process.env.LC_RESULT_FIXTURES){mkdirSync(process.env.LC_RESULT_FIXTURES,{recursive:true});for(const [i,r] of saved.entries())writeFileSync(process.env.LC_RESULT_FIXTURES+'/qa-result-'+(i+1)+'.webp',Buffer.from(r.base64,'base64'));}
 await pg.query("UPDATE native_creative_lab_results SET bytes=decode(repeat('ab',32),'hex') WHERE ordinal=1");
 await assert.rejects(independent.result(a,{id:j.id,ordinal:1}),/result_integrity/);
 assert.equal((await pg.query('SELECT credits_remaining FROM creative_account_credits')).rows[0].credits_remaining,1);
});
test('partial and uncertain receipts cannot become images; missing migration fails closed',async t=>{
 const{pg,lab,preview}=await fixture(t,8);
 const d=await draft(preview,a,'p1','1',{variations:2}),j=await prep(lab,await quote(lab,d));
 await lab.run(a,{id:j.id,scenario:'partial'});
 assert.equal((await lab.result(a,{id:j.id,ordinal:1})).ordinal,1);
 await assert.rejects(lab.result(a,{id:j.id,ordinal:2}),/result_unavailable/);
 const d2=await draft(preview,a,'p2','2'),j2=await prep(lab,await quote(lab,d2),'b');await lab.run(a,{id:j2.id,scenario:'unknown'});
 await assert.rejects(lab.result(a,{id:j2.id,ordinal:1}),/result_unavailable/);
 await pg.exec("DROP TABLE native_creative_lab_results");
 await assert.rejects(lab.result(a,{id:j.id,ordinal:1}),/result_storage_unavailable/);
});
test('actual HTTP lab scope and feature disabled, explicit synthetic consent, no paid endpoint',async t=>{
 const{pool,preview,lab,prev,mod}=await fixture(t),d=await draft(preview);const express=require('express');let feature=true;
 const route=load('../src/routes/nativeCreativeLab.ts',{'../middleware/auth':{authMiddleware:(req,res,next)=>{if(req.headers.authorization!=='Bearer qa')return res.sendStatus(401);req.user={id:'qa'};next();}},'../middleware/brandContext':{requireBrandContext:(req,res,next)=>{req.brandId=a.brandId;next();}},'../services/instanceOwnership':{resolveInstanceAuthScope:req=>({actorUserId:a.userId,ownerUserId:a.userId,isAffiliate:req.headers['x-affiliate']==='yes'})},'../services/planEntitlements':{getEntitlements:async()=>({brand:{active:true},maintenance_mode:false,modules:{ai_creatives:true},features:{creative_ai:feature}})},'../config/identity':{isPlatformPrincipal:()=>false},'../services/nativeCreativePreview':prev,'../services/nativeCreativeLab':{...mod,NativeCreativeLab:class{constructor(){return lab}}}}).default;
 const app=express();app.use(express.json());app.use('/lab',route);const server=app.listen(0,'127.0.0.1');await new Promise(r=>server.on('listening',r));t.after(()=>server.close());const url='http://127.0.0.1:'+server.address().port+'/lab',headers={Authorization:'Bearer qa','X-Brand-Id':a.brandId,'Content-Type':'application/json'};
 assert.equal((await fetch(url)).status,401);assert.equal((await fetch(url,{headers:{...headers,'X-Brand-Id':b.brandId}})).status,403);assert.equal((await fetch(url,{headers:{...headers,'X-Affiliate':'yes'}})).status,403);
 feature=false;assert.equal((await fetch(url,{headers})).status,403);feature=true;const list=await fetch(url,{headers});assert.equal(list.status,200);assert.equal(list.headers.get('cache-control'),'no-store');assert.equal((await list.json()).charged_credits,0);
 const q=await fetch(url+'/quote',{method:'POST',headers,body:JSON.stringify({draft_id:d.id,draft_revision:d.revision})});assert.equal(q.status,200);assert.equal((await q.json()).quote.units,1);
 const jj=await prep(lab,await quote(lab,d));await lab.run(a,{id:jj.id,scenario:'normal'});
 const res=await fetch(url+'/result',{method:'POST',headers,body:JSON.stringify({id:jj.id,ordinal:1})});
 assert.equal(res.status,200);assert.equal(res.headers.get('cache-control'),'no-store');assert.equal((await res.json()).result.source,'local_qa_fixture');
 assert.equal((await fetch(url+'/result',{method:'POST',headers:{...headers,'X-Brand-Id':b.brandId},body:JSON.stringify({id:jj.id,ordinal:1})})).status,403);
 assert.equal((await fetch(url+'/generate' ,{method:'POST',headers,body:'{}'})).status,404);
});
if(process.env.LC_CREATIVE_PG_PORT){
 test('real PostgreSQL independent connections contend for final unit; only one reserves and rollover isolated',async t=>{
  const {Pool}=require('pg'),port=Number(process.env.LC_CREATIVE_PG_PORT),cfg={host:'127.0.0.1',port,user:'qa',database:'postgres',max:5};
  const one=new Pool(cfg),two=new Pool(cfg),schema='qa_creative_'+crypto.randomBytes(5).toString('hex');
  const client=await one.connect();await client.query("DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF; IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; END $$;");
  await client.query('CREATE SCHEMA '+schema);await client.query('SET search_path TO '+schema);await client.query(ddl);await client.query(mig('native-creative-preview.sql'));await client.query(mig('native-creative-generation-lab.sql'));await client.query(mig('native-creative-lab-results.sql'));await client.query("INSERT INTO native_creative_preview_brands VALUES('owner-a','brand-a',true)");await client.query("INSERT INTO native_creative_lab_brands VALUES('owner-a','brand-a',true,1)");
  client.release();t.after(async()=>{await one.query('DROP SCHEMA '+schema+' CASCADE');await one.end();await two.end();});
  const factory=p=>()=>({getConnection:async()=>{const c=await p.connect();await c.query('SET search_path TO '+schema);return adapter(c.query.bind(c),()=>c.release())}});
  process.env.NATIVE_CREATIVE_PREVIEW_ENABLED='true';process.env.NATIVE_CREATIVE_LAB_ENABLED='true';t.after(()=>{delete process.env.NATIVE_CREATIVE_PREVIEW_ENABLED;delete process.env.NATIVE_CREATIVE_LAB_ENABLED});
  let now=new Date('2026-12-31T23:59:59Z');const f=services(factory(one),()=>now),g=services(factory(two),()=>now);
  const d=await draft(f.preview,a,'p1','1'),e=await draft(g.preview,a,'p2','2');
  const [q1,q2]=await Promise.all([quote(f.lab,d),quote(g.lab,e)]);
  const res=await Promise.allSettled([prep(f.lab,q1,'a'),prep(g.lab,q2,'b')]);assert.equal(res.filter(x=>x.status==='fulfilled').length,1);assert.equal(res.filter(x=>x.status==='rejected'&&/lab_quota/.test(x.reason.message)).length,1);
  const winner=res.find(x=>x.status==='fulfilled').value;assert.equal((await g.lab.list(a)).balance.reserved,1);
  const accepts=await Promise.all([f.lab.run(a,{id:winner.id,scenario:'lost_ack'}),g.lab.run(a,{id:winner.id,scenario:'normal'})]);assert.ok(accepts.every(x=>x.outputs[0].attempts===1));
  now=new Date('2027-01-01T00:00:00Z');assert.equal((await f.lab.list(a)).balance.available,1);
  const recover=await Promise.all([f.lab.run(a,{id:winner.id,scenario:'recover'}),g.lab.run(a,{id:winner.id,scenario:'recover'})]);assert.equal(recover[0].outputs[0].receipt,recover[1].outputs[0].receipt);assert.equal(recover[0].status,'completed');
  const results=await Promise.all([f.lab.result(a,{id:winner.id,ordinal:1}),g.lab.result(a,{id:winner.id,ordinal:1})]);assert.equal(results[0].sha256,results[1].sha256);assert.equal(results[0].base64,results[1].base64);
  assert.equal((await one.query('SELECT count(*)::int AS n FROM '+schema+'.native_creative_lab_results')).rows[0].n,1);
  const x=await one.query('SELECT period,reserved,used FROM '+schema+'.native_creative_lab_balances');assert.deepEqual(x.rows,[{period:'2026-12',reserved:0,used:1}]);
 });
}
