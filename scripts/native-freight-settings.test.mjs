import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
import crypto from 'node:crypto';
const require=createRequire(import.meta.url),ts=require('typescript');
function load(file,modules={}){
 const exports={},r=ts.transpileModule(readFileSync(new URL(file,import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}});
 vm.runInNewContext(r.outputText,{exports,Date,process,require:p=>p==='node:crypto'?crypto:Object.prototype.hasOwnProperty.call(modules,p)?modules[p]:require(p)});return exports;
}
const basic=load('../src/services/nativeFreightSettings.ts',{'../config/database':{}});
const plain=x=>JSON.parse(JSON.stringify(x));
const lg=()=>({
 shipping_mode:'both',delivery_fee:20,delivery_radius_km:20,free_shipping_above:100,free_shipping_min_weight_kg:5,free_shipping_max_distance_km:6,default_eta_minutes:100,delivery_time_text:'Hoje',frete_texto:'Seleção de CEP',expedition_phone:'85900000000',cep_provider:'auto',origin:{cep:'60123456',address:'Rua QA, 10',city:'Fortaleza',state:'CE'},tiers:[
 {id:'fixed',label:'Local',mode:'fixed',from_km:0,to_km:5,fixed_fee:12,base_fee:null,price_per_km:null,eta_minutes:60},
 {id:'km',label:'Distância',mode:'per_km',from_km:5,to_km:20,fixed_fee:null,base_fee:10,price_per_km:2,eta_minutes:90}
 ]
});
const sim=(d,cart=0,weight=0,method='delivery',logistics=lg())=>basic.simulateFreight(logistics,{distance_km:d,cart_total:cart,weight_kg:weight,method});
test('fronteiras, tarifa por km, gratuidade por valor/peso e fallback',()=>{
 assert.equal(sim(5).fee,12);assert.equal(sim(5.1).fee,20.2);assert.equal(sim(8,100).fee,0);
 assert.equal(sim(6,0,5).fee,0);assert.equal(sim(6.1,0,5).fee,22.2);assert.equal(sim(22).reason,'outside_radius');
 assert.equal(sim(null).fee,20);assert.equal(sim(null,100).fee,0);assert.equal(sim(0,0,0,'pickup').fee,0);
 assert.equal(sim(2,0,0,'delivery',{...lg(),shipping_mode:'pickup'}).reason,'delivery_unavailable');
});
test('rejeita escopo injetado, dados inválidos, sobreposição, raio e as taxas não finitas',()=>{
 for(const invalid of [
  {...lg(),brand_id:'outra'}, {...lg(),shipping_mode:'other'}, {...lg(),delivery_fee:-1},
  {...lg(),default_eta_minutes:1.2}, {...lg(),delivery_radius_km:4}, {...lg(),expedition_phone:'bad'},
  {...lg(),origin:{...lg().origin,lat:5}}, {...lg(),origin:{...lg().origin,cep:'abc'}},
  {...lg(),tiers:[lg().tiers[0],{...lg().tiers[1],from_km:4}]}, {...lg(),tiers:[lg().tiers[0],{...lg().tiers[1],id:'fixed'}]},
 ])assert.throws(()=>basic.parseFreightLogistics(invalid));
});
if(process.env.RADAR_PGLITE_MODULE){
 const {PGlite}=await import(process.env.RADAR_PGLITE_MODULE),pg=new PGlite();await pg.waitReady;
 const run=async(sql,args=[])=>{let n=0;const r=await pg.query(sql.replace(/\?/g,()=>'$'+(++n)),args);return [/^\s*SELECT/i.test(sql)?r.rows:{affectedRows:r.affectedRows}];};
 const db={getPool:()=>({getConnection:async()=>({query:run,release:()=>{}})}),query:async(s,a)=>(await run(s,a))[0]};
 const {NativeFreightSettings}=load('../src/services/nativeFreightSettings.ts',{'../config/database':db});
 const svc=new NativeFreightSettings(),scope={userId:'owner',brandId:'a'};
 await pg.exec(`
 CREATE TABLE brand_units(id text primary key,user_id text,status text);
 CREATE TABLE storefront_stores(id text primary key,name text,slug text,status text,brand_id text,owner_user_id text,settings_json jsonb,updated_at timestamp);
 CREATE TABLE native_store_settings_pilot_brands(user_id text,brand_id text,enabled boolean,primary key(user_id,brand_id));
 INSERT INTO brand_units VALUES ('a','owner','active'),('b','owner','active'),('c','stranger','active'),('d','owner','archived');
 INSERT INTO storefront_stores VALUES ('sa','Aurora QA','aurora','active','a','owner','{}',now()),('sb','Outra QA','outra','active','b','owner','{}',now()),('sc','Outra pessoa','sc','active','c','stranger','{}',now()),('sd','Marca arquivada','sd','active','d','owner','{}',now()),('s2','Segunda loja','segunda','active','a','owner','{}',now());
 `);
 await pg.exec(readFileSync(new URL('../docs/migrations/native-public-checkout.sql',import.meta.url),'utf8'));
 await pg.query("UPDATE storefront_stores SET settings_json=$1::jsonb WHERE id='sa'",[JSON.stringify({theme:{untouched:true},checkout:{collect_email:false},logistics:{...lg(),private_rule:{keep:true},origin:{...lg().origin,lat:-3,lng:-38,secret:'preserve'},tiers:lg().tiers.map(t=>({...t,custom_tag:'preserve'}))}})]);
 await pg.exec(`INSERT INTO native_checkout_pilot_stores(store_id,user_id,brand_id,enabled,pickup_address,payment_methods,delivery_prefixes,delivery_cents,pending_limit) VALUES ('sa','owner','a',false,'QA','["pix"]','["60123"]',1200,6);`);
 const detail=()=>svc.detail(scope,'sa');
 const raw=async()=>(await pg.query("SELECT settings_json FROM storefront_stores WHERE id='sa'")).rows[0].settings_json;
 test('listagem e detalhe somente escopo exato; leitura não ativa edição nem expõe campos internos',async()=>{
  delete process.env.NATIVE_STORE_SETTINGS_ENABLED;
  assert.deepEqual(plain((await svc.list(scope)).stores).map(s=>s.id).sort(),['s2','sa']);
  const d=await detail();assert.equal(d.mutation_enabled,false);assert.equal(d.pilot.enabled,false);assert.equal(d.pilot.delivery_cents,1200);
  assert.ok(!JSON.stringify(d).includes('private_rule'));assert.ok(!JSON.stringify(d).includes('secret'));
  await assert.rejects(svc.detail(scope,'sb'),e=>e.code==='store_not_found');
  await assert.rejects(svc.detail(scope,'sc'),e=>e.code==='store_not_found');
  assert.deepEqual(plain((await svc.list({userId:'owner',brandId:'d'})).stores),[]);
  await assert.rejects(svc.save(scope,'sa',{revision:d.revision,logistics:lg()}),e=>e.code==='pilot_disabled');
 });
 test('gravação atômica sob opt-in, mantém desconhecidos e não altera coordenadas sem editar origem',async()=>{
  process.env.NATIVE_STORE_SETTINGS_ENABLED='true';
  const a=await detail();assert.equal(a.mutation_enabled,false);
  await pg.exec("INSERT INTO native_store_settings_pilot_brands VALUES ('owner','a',true)");
  const d=await detail(),r=await svc.save(scope,'sa',{revision:d.revision,logistics:{...lg(),delivery_fee:25}});
  assert.equal(r.mutation_enabled,true);assert.equal(r.logistics.delivery_fee,25);
  const saved=await raw();assert.equal(saved.checkout.collect_email,false);assert.equal(saved.theme.untouched,true);assert.equal(saved.logistics.private_rule.keep,true);
  assert.equal(saved.logistics.origin.lat,-3);assert.equal(saved.logistics.origin.secret,'preserve');assert.equal(saved.logistics.tiers[0].custom_tag,'preserve');
  await assert.rejects(svc.save(scope,'sa',{revision:d.revision,logistics:lg()}),e=>e.code==='revision_conflict');
  const next=await detail();await svc.save(scope,'sa',{revision:next.revision,logistics:{...lg(),origin:{...lg().origin,address:'Rua nova QA'}}});assert.equal((await raw()).logistics.origin.lat,null);
 });
 test('configuração do piloto existente sem ativar, sem alterar pagamentos, rejeita outra loja e não cria piloto',async()=>{
  const d=await detail();
  const out=await svc.save(scope,'sa',{revision:d.revision,logistics:lg(),pilot:{pickup_address:'Retirada QA',delivery_prefixes:['60124','60123'],delivery_cents:1500}});
  assert.equal(out.pilot.enabled,false);assert.deepEqual(plain(out.pilot.delivery_prefixes),['60123','60124']);
  const row=(await pg.query("SELECT * FROM native_checkout_pilot_stores WHERE store_id='sa'")).rows[0];assert.equal(row.enabled,false);assert.equal(row.pending_limit,6);assert.deepEqual(row.payment_methods,['pix']);
  const second=await svc.detail(scope,'s2'),before=(await pg.query("SELECT settings_json FROM storefront_stores WHERE id='s2'")).rows[0];
  await assert.rejects(svc.save(scope,'s2',{revision:second.revision,logistics:lg(),pilot:{pickup_address:'QA',delivery_prefixes:[],delivery_cents:null}}),e=>e.code==='checkout_pilot_not_registered');
  assert.deepEqual((await pg.query("SELECT settings_json FROM storefront_stores WHERE id='s2'")).rows[0],before);
  await assert.rejects(svc.save({userId:'owner',brandId:'b'},'sa',{revision:out.revision,logistics:lg()}),e=>e.code==='pilot_disabled');
 });
 test('simulação consulta escopo e não grava nem consulta geocodificação',async()=>{
  const before=await raw();
  const p=await svc.preview(scope,'sa',{logistics:lg(),simulation:{distance_km:8,cart_total:20,weight_kg:1,method:'delivery'}});
  assert.equal(p.preview.fee,26);assert.deepEqual(await raw(),before);
  await assert.rejects(svc.preview(scope,'sb',{logistics:lg(),simulation:{distance_km:8,cart_total:20,weight_kg:1,method:'delivery'}}),e=>e.code==='store_not_found');
 });
 test('rollback real caso a atualização de loja falhe depois da configuração de piloto',async()=>{
  const d=await detail();
  await pg.exec("ALTER TABLE storefront_stores ADD CONSTRAINT reject_qa CHECK ((settings_json->'logistics'->>'delivery_fee')::numeric IS DISTINCT FROM 99)");
  await assert.rejects(svc.save(scope,'sa',{revision:d.revision,logistics:{...lg(),delivery_fee:99},pilot:{pickup_address:'Outro',delivery_prefixes:['60125'],delivery_cents:800}}));
  const after=await detail();assert.equal(after.pilot.delivery_cents,1500);assert.equal(after.revision,d.revision);
  delete process.env.NATIVE_STORE_SETTINGS_ENABLED;
 });
 test.after(async()=>pg.close());
}
