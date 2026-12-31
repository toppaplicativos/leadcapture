import test from "node:test";
import assert from "node:assert/strict";
import {readFileSync} from "node:fs";
import {createRequire} from "node:module";
import vm from "node:vm";
import crypto from "node:crypto";
import {PGlite} from "@electric-sql/pglite";
const require=createRequire(import.meta.url),ts=require("typescript");
const compiler=src=>ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});
const exports={};
const r=compiler(readFileSync(new URL("../src/services/nativeOrgStoreExperience.ts",import.meta.url),"utf8"));
assert.equal(r.diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
vm.runInNewContext(r.outputText,{exports,process,Date,URL,JSON,require:p=>p==="crypto"?crypto:p==="../config/database"?{getPool(){throw Error("unbound")}}:require(p)});
const migration=readFileSync(new URL("../docs/migrations/native-org-store-experience.sql",import.meta.url),"utf8");
const a={userId:"owner-a",brandId:"brand-a"},b={userId:"owner-b",brandId:"brand-b"},s="store-a";
const operation=n=>n.toString(16).padStart(32,"0");
const copy=v=>JSON.parse(JSON.stringify(v));
const rawSettings={
 checkout:{collect_email:true,custom_payment:"preserve"},
 logistics:{gateway_secret:"DO NOT EXPOSE"},
 unknown_root:{a:"keep"},
 seo:{auto_index:true,unknown_seo:"keep"},
 design:{categories_carousel:{enabled:true,shape:"rounded",unknown_category:"keep"},custom_design:"keep"},
 marketing:{conversion:{show_best_sellers:true,best_sellers_title:"Destaques",unknown_conversion:"keep"},announcement_bar:{enabled:true,text:"Loja Aurora",dismissible:true,unknown_announcement:"keep"},trust_strip:{enabled:true,items:[{id:"x",label:"Pagamento seguro",icon:"keep"}]},whatsapp:{enabled:true,show_fab:true,button:{shape:"pill",size:"md",content:"icon_text",label:"Contato",unknown_button:"keep"},unknown_whatsapp:"keep"},catalog_share:{title:"Aurora",description:"Coleção",image_url:"https://example.invalid/private.png?key=PRIVATE",unknown_share:"keep"},pwa_install:{title:"App Aurora",unknown_pwa:"keep"},unknown_marketing:"keep"}
};
async function fixture(t,{apply=false,legacy=true}={}){
 process.env.NATIVE_ORG_STORE_EXPERIENCE_ENABLED="true";if(apply)process.env.NATIVE_ORG_STORE_EXPERIENCE_APPLY_ENABLED="true";
 const pg=new PGlite();await pg.waitReady;t.after(async()=>{delete process.env.NATIVE_ORG_STORE_EXPERIENCE_ENABLED;delete process.env.NATIVE_ORG_STORE_EXPERIENCE_APPLY_ENABLED;await pg.close()});
 await pg.exec(`CREATE ROLE anon;CREATE ROLE authenticated;
 CREATE TABLE brand_units(id text PRIMARY KEY,user_id text,status text,name text,slogan text,primary_color text,secondary_color text,whatsapp_phone text,updated_at timestamptz);
 INSERT INTO brand_units VALUES('brand-a','owner-a','active','Aurora','Coleção','#115540','#654321','5511999999999',now()),('brand-b','owner-b','active','FOREIGN BRAND','Other','#111111','#222222',NULL,now());
 CREATE TABLE storefront_stores(id text PRIMARY KEY,owner_user_id text,brand_id text,name text,slug text,status text,template_id text,brand_json jsonb,theme_json jsonb,settings_json jsonb,updated_at timestamptz);
 CREATE TABLE storefront_templates(template_id text,name text,description text,sections_json jsonb,style_json jsonb);
 INSERT INTO storefront_templates VALUES('modern_minimal','Minimal','Limpo','{}','{}'),('dark_premium','Premium','Escuro','{}','{}');
 CREATE TABLE client_types(id text PRIMARY KEY,user_id text,brand_id text,name text,description text,color text,updated_at timestamptz);
 INSERT INTO client_types VALUES('type-a','owner-a','brand-a','Varejo','Individual','#25D366',now()),('type-b','owner-b','brand-b','FOREIGN TYPE','Other','#ffffff',now()),('type-general','owner-a',NULL,'GENERAL PRIVATE','General','#000000',now());`);
 await pg.query("INSERT INTO storefront_stores VALUES('store-a','owner-a','brand-a','Aurora Loja','aurora','active','modern_minimal',$1,'{}',$2,now()),('store-b','owner-b','brand-b','FOREIGN STORE','foreign','active','modern_minimal','{}','{}','{}',now())",[JSON.stringify({id:"brand-a"}),JSON.stringify(legacy?rawSettings:{checkout:{keep:true},catalog_share:{image_url:"https://example.invalid/brand.png",unknown:"keep"},pwa_install:{title:"Legacy",unknown:"keep"}})]);
 await pg.exec(migration);await pg.query("INSERT INTO native_org_store_experience_brands(user_id,brand_id,enabled,apply_enabled) VALUES('owner-a','brand-a',true,$1),('owner-b','brand-b',true,false)",[apply]);
 const pool=()=>({getConnection:async()=>({query:async(sql,params=[])=>{let n=0;const q=await pg.query(sql.replace(/\?/g,()=>"$"+(++n)),params);const meta={rowCount:q.affectedRows??q.rows.length,affectedRows:q.affectedRows??q.rows.length};return [/^\s*SELECT/i.test(sql)?q.rows:meta,meta]},release(){}})});
 return{pg,svc:new exports.NativeOrgStoreExperience(pool)};
}
const save=(svc,base,doc,revision=0,n=1)=>svc.save(a,s,{operation_id:operation(n),revision,source_revision:base.source_revision,document:doc});
test("real store settings projection, exact store and brand, shared types excluded, no secrets",async t=>{
 const {svc}=await fixture(t);
 const list=await svc.list(a);assert.equal(list.stores.length,1);assert.equal(list.stores[0].id,s);
 const d=await svc.detail(a,s);
 assert.equal(d.source.conversion.best_sellers_title,"Destaques");assert.equal(d.source.whatsapp.button.content,"icon_text");assert.equal(d.source.share.title,"Aurora");assert.equal(d.source.share.image_url,"");assert.equal(d.identity.phone_configured,true);assert.equal(d.identity.catalog_image_recorded,true);
 assert.equal(d.client_types.length,1);assert.equal(d.general_types_excluded,1);assert.equal(d.templates.length,2);assert.equal(d.apply_enabled,false);assert.equal(d.publication_enabled,false);
 assert.doesNotMatch(JSON.stringify(d),/DO NOT EXPOSE|FOREIGN|GENERAL PRIVATE|5511999999999|unknown_|PRIVATE/);
 await assert.rejects(svc.detail(a,"store-b"),/store_not_found/);
 await assert.rejects(svc.detail({userId:"owner-a",brandId:"brand-b"},"store-b"),/brand_scope_required/);
});
test("private versioned draft replays receipt and leaves canonical data unchanged; stale source guards",async t=>{
 const {svc,pg}=await fixture(t);const d=await svc.detail(a,s),doc=copy(d.source);
 doc.whatsapp.button={...doc.whatsapp.button,shape:"rounded",label:"Converse"};
 doc.client_changes=[{action:"create",id:null,name:"Revenda",description:"Vendas em volume",color:"#123456"}];
 const result=await save(svc,d,doc);assert.equal(result.draft.revision,1);
 const replay=await save(svc,d,doc);assert.deepEqual(copy(replay),copy(result));
 assert.equal((await svc.detail(a,s)).draft.document.whatsapp.button.label,"Converse");
 assert.deepEqual((await pg.query("SELECT settings_json FROM storefront_stores WHERE id='store-a'")).rows[0].settings_json,rawSettings);
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM client_types")).rows[0].n,3);
 await assert.rejects(save(svc,d,{...doc,seo:{auto_index:false}}),/operation_conflict/);
 await pg.exec("UPDATE storefront_stores SET updated_at=now()+interval '1 hour' WHERE id='store-a'");
 await assert.rejects(save(svc,d,doc,1,2),/source_revision_conflict/);
 assert.equal((await pg.query("SELECT has_table_privilege('anon','native_org_store_experience_drafts','SELECT') AS allowed")).rows[0].allowed,false);
});
test("separate explicit apply opt-in merges only known deltas, preserves unknown keys and deferred fields",async t=>{
 const {svc,pg}=await fixture(t,{apply:true});
 const d=await svc.detail(a,s),doc=copy(d.source);
 doc.announcement.text="Festival";doc.announcement.dismissible=false;doc.conversion.best_sellers_title="Destaques de janeiro";doc.trust.items=["Nova faixa"];doc.trust.enabled=false;doc.whatsapp.button.label="Fale com a loja";doc.share.title="Novo catálogo";doc.share.image_url="https://example.invalid/new.png";doc.pwa.cta_label="Baixar atalho";doc.seo.auto_index=false;doc.design.category_shape="round";doc.design.template_id="dark_premium";doc.client_changes=[{action:"archive",id:"type-a"}];
 const saved=await save(svc,d,doc);assert.equal(saved.draft.revision,1);
 const raw={operation_id:operation(2),revision:1,source_revision:d.source_revision,confirm:true};
 const result=await svc.apply(a,s,raw);
 assert.equal(result.draft.revision,2);assert.ok(result.applied_fields.includes("conversion.best_sellers_title"));assert.ok(result.applied_fields.includes("catalog_share.title"));assert.ok(result.applied_fields.includes("button.label"));
 assert.deepEqual(copy(result.deferred_fields).sort(),["catalog_share.image_url","client_types","template_id","trust_strip.items"].sort());
 const applied=(await pg.query("SELECT status,slug,template_id,settings_json FROM storefront_stores WHERE id='store-a'")).rows[0],n=applied.settings_json;
 assert.equal(applied.status,"active");assert.equal(applied.slug,"aurora");assert.equal(applied.template_id,"modern_minimal");
 assert.deepEqual(n.checkout,rawSettings.checkout);assert.deepEqual(n.logistics,rawSettings.logistics);assert.deepEqual(n.unknown_root,rawSettings.unknown_root);
 assert.equal(n.marketing.conversion.unknown_conversion,"keep");assert.equal(n.marketing.conversion.best_sellers_title,"Destaques de janeiro");
 assert.equal(n.marketing.announcement_bar.text,"Festival");assert.equal(n.marketing.announcement_bar.unknown_announcement,"keep");
 assert.deepEqual(n.marketing.trust_strip.items,rawSettings.marketing.trust_strip.items);assert.equal(n.marketing.trust_strip.enabled,false);
 assert.equal(n.marketing.whatsapp.button.label,"Fale com a loja");assert.equal(n.marketing.whatsapp.button.unknown_button,"keep");assert.equal(n.marketing.whatsapp.unknown_whatsapp,"keep");
 assert.equal(n.marketing.catalog_share.image_url,rawSettings.marketing.catalog_share.image_url);assert.equal(n.marketing.catalog_share.title,"Novo catálogo");
 assert.equal(n.marketing.pwa_install.unknown_pwa,"keep");assert.equal(n.marketing.pwa_install.cta_label,"Baixar atalho");
 assert.equal(n.seo.unknown_seo,"keep");assert.equal(n.seo.auto_index,false);assert.equal(n.design.custom_design,"keep");assert.equal(n.design.categories_carousel.unknown_category,"keep");
 assert.equal((await pg.query("SELECT count(*)::int AS n FROM client_types WHERE id='type-a'")).rows[0].n,1);
 assert.deepEqual(copy(await svc.apply(a,s,raw)),copy(result));
 const refreshed=await svc.detail(a,s);assert.equal(refreshed.source_revision,result.draft.source_revision);
 const noOp=await svc.apply(a,s,{operation_id:operation(3),revision:2,source_revision:refreshed.source_revision,confirm:true});assert.equal(noOp.applied_fields.length,0);assert.equal(noOp.draft.revision,2);
});
test("missing legacy contact block stays absent during visual-only apply and old share/PWA fallback values preserved",async t=>{
 const {svc,pg}=await fixture(t,{apply:true,legacy:false});const d=await svc.detail(a,s),doc=copy(d.source);
 doc.whatsapp.button.color_preset="brand";doc.share.title="Título";doc.pwa.cta_label="Atalho";
 await save(svc,d,doc);
 const r=await svc.apply(a,s,{operation_id:operation(2),revision:1,source_revision:d.source_revision,confirm:true});
 assert.ok(r.deferred_fields.includes("whatsapp.button.color_preset"));
 const n=(await pg.query("SELECT settings_json FROM storefront_stores WHERE id='store-a'")).rows[0].settings_json;
 assert.equal(n.marketing.whatsapp,undefined);assert.equal(n.marketing.catalog_share.unknown,"keep");assert.equal(n.marketing.catalog_share.image_url,"https://example.invalid/brand.png");assert.equal(n.marketing.pwa_install.title,"Legacy");assert.equal(n.marketing.pwa_install.unknown,"keep");
});
test("reject invalid URL/color/date/shape/client edits; apply disabled until explicitly enabled",async t=>{
 const {svc}=await fixture(t);const d=await svc.detail(a,s);
 for(const [n,mut,error] of [
  [3,x=>x.announcement.link_url="javascript:alert(1)",/invalid_url/],
  [4,x=>x.whatsapp.button.bg_color="red",/invalid_color/],
  [5,x=>x.conversion.promo_ends_at="2027-02-31T00:00:00Z",/invalid_promo_date/],
  [6,x=>{x.whatsapp.button.shape="circle";x.whatsapp.button.content="text";},/invalid_button_shape/],
  [7,x=>x.client_changes=[{action:"archive",id:"type-b"}],/invalid_client_changes/],
  [8,x=>x.client_changes=[{action:"create",id:null,name:"Varejo",description:"",color:"#123456"}],/client_name_conflict/],
 ]){const x=copy(d.source);mut(x);await assert.rejects(save(svc,d,x,0,n),error);}
 await save(svc,d,copy(d.source));
 await assert.rejects(svc.apply(a,s,{operation_id:operation(9),revision:1,source_revision:d.source_revision,confirm:true}),/apply_disabled/);
 await assert.rejects(svc.apply(a,s,{operation_id:operation(9),revision:1,source_revision:d.source_revision,confirm:false}),/confirmation_required/);
});
