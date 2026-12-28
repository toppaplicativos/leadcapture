import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {createRequire} from 'node:module';
import vm from 'node:vm';
const require=createRequire(import.meta.url);
let ts;
try{ts=require('typescript');}catch{ts=require('../frontend/node_modules/typescript');}
const source=readFileSync(new URL('../src/index.ts',import.meta.url),'utf8');
const customer=readFileSync(new URL('../src/services/customers.ts',import.meta.url),'utf8');
const places=readFileSync(new URL('../src/services/googlePlaces.ts',import.meta.url),'utf8');
const optout=readFileSync(new URL('../src/services/lgpdOptout.ts',import.meta.url),'utf8');
const capture=source.slice(source.indexOf('app.post(["/api/leads/capture-batch"'),source.indexOf('// Radar mode search'));
const explore=source.slice(source.indexOf('app.post(["/api/leads/radar-search"'),source.indexOf('radarInFlight.set(cacheKey, workPromise)')+0); // source assertions only
const scope=source.slice(source.indexOf('async function resolveRadarBrand('),source.indexOf('// Place/location autocomplete'));
function compile(s){return ts.transpileModule(s,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022},reportDiagnostics:true});}
function res(){return {code:200,value:null,status(n){this.code=n;return this;},json(v){this.value=v;return this;}};}
function captureHarness(){
 let route;const effects={globalRule:0,write:0,validation:0,distribution:0,outbound:0,options:null};
 const context={
  app:{post(_paths,_auth,fn){route=fn;}},authMiddleware(){}, resolveRadarBrand:async(req,res)=>req.headers['x-brand-id']==='A'?'A':(res.status(403).json({error:'brand_context_mismatch'}),null),
  brandUnitsService:{resolveActiveBrandId:async()=>'A'},getRequestedBrandId:()=> 'A',
  resolvePrimaryOutboundAutomationState:async()=>{effects.globalRule++;return {enabled:true};},
  require:(p)=>p.includes('planEntitlements')?{getEntitlements:async()=>({limits:{leads_per_day:50,leads_per_month:100},usage:{leads_today:0,leads_month:0},modules:{whatsapp:true}})}:{affiliateDistributionService:{getOrCreateRules:async()=>{effects.distribution++;return {auto_enqueue_capture:true};},enqueueProspect:async()=>{}}},
  customersService:{bulkCreateFromPlaces:async(places,user,ctx,brand,opts)=>{effects.write++;effects.options=opts;assert.equal(brand,'A');return {created:1,skipped:1,createdLeadIds:['one'],existingLeadIds:[],createdPlaceIds:[places[0].id],existingPlaceIds:[]};}},
  automationRuntime:{triggerLeadCreatedForRule:async()=>{effects.outbound++;}},PANFLETEIRO_AUTOMATION_CODE:'test',
  enqueueWhatsAppValidation:()=>{effects.validation++;return 1;},logger:{info(){},warn(){},error(){}}
 };
 const out=compile(capture);assert.equal(out.diagnostics?.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);vm.runInNewContext(out.outputText,context);
 const body={mode:'crm_only',validateWhatsApp:false,leads:[{id:'place-1',name:'Empresa QA'},{id:'place-2',name:'Empresa QA 2'}],executeAutomation:true};
 return {effects,request:async(path='/api/leads/radar-capture',override={},brand='A')=>{const r=res();await route({path,headers:{'x-brand-id':brand},user:{userId:'owner'},body:{...body,...override}},r);return r;}};
}
test('native capture is isolated even with a legacy outbound toggle, casing and trailing slash',async()=>{
 const {effects,request}=captureHarness();const r=await request('/API/LEADS/RADAR-CAPTURE/');
 assert.equal(r.code,200);assert.equal(r.value.mode,'crm_only');assert.equal(r.value.results[1].status,'unconfirmed');assert.equal(r.value.automation.enabled,false);assert.equal(r.value.distribution_queued,0);
 assert.equal(effects.globalRule,0);assert.equal(effects.validation,0);assert.equal(effects.outbound,0);assert.equal(effects.distribution,0);assert.equal(effects.write,1);assert.equal(effects.options.crmOnly,true);
});
test('validation only if explicitly enabled, does not enable outreach',async()=>{
 const {effects,request}=captureHarness();const r=await request(undefined,{validateWhatsApp:true});assert.equal(r.code,200);assert.equal(effects.validation,1);assert.equal(effects.outbound,0);assert.equal(effects.globalRule,0);
});
test('wrong brand, missing contract, duplicate selections cannot write',async()=>{
 const {effects,request}=captureHarness();assert.equal((await request(undefined,{},'B')).code,403);assert.equal((await request(undefined,{mode:'legacy'})).code,400);assert.equal((await request(undefined,{leads:[{id:'x',name:'X'},{id:'x',name:'X'}]})).code,400);assert.equal(effects.write,0);assert.equal(effects.globalRule,0);
});
test('Radar scope reads active brand, guards membership and plan without activating brand',()=>{
 assert.match(scope,/getActiveBrandId\(userId\)/);assert.match(scope,/getById\(userId, requested\)/);assert.match(scope,/COALESCE\(is_blocked, FALSE\) = FALSE/);assert.match(scope,/ent.modules.prospect_radar !== true/);assert.match(scope,/writing \? "leads:write" : "leads:read"/);assert.doesNotMatch(scope,/setActiveBrand|resolveActiveBrandId/);
 assert.match(explore,/nativeRadar && \(typeof latitude !== "number"/);assert.match(explore,/\$\{requested\}:\$\{JSON.stringify/);assert.match(explore,/cached && !nativeRadar/);assert.doesNotMatch(explore,/bulkCreateFromPlaces|enqueueWhatsAppValidation|updateRule/);assert.match(explore,/providerPlaces.filter/);assert.match(explore,/<= searchRadius/);const fallback=source.slice(source.indexOf('logger.error(`Radar search error:'),source.indexOf('// Última chance: cache stale da mesma key'));assert.match(fallback,/if \(nativeRadar\) return res.status/);assert.match(places,/if \(!opts\?\.skipPublicNominatim\)/);
});
test('CRM-only service scope, opt-out strict and campaign auto-feed suppression',()=>{
 const batch=customer.slice(customer.indexOf('  async bulkCreateFromPlaces('),customer.indexOf('  async ensureValidatedTag',customer.indexOf('  async bulkCreateFromPlaces('))===-1?customer.length:customer.indexOf('  async ensureValidatedTag',customer.indexOf('  async bulkCreateFromPlaces(')));
 assert.match(batch,/options\?\.crmOnly && \(!brandId \|\| !brandColumn\)/);assert.match(batch,/isOptedOut\(phone, undefined, true\)/);assert.match(batch,/uniqueCreated.length && !options\?\.crmOnly/);assert.match(optout,/if \(failClosed\) throw new Error/);
});
test('changed server source transpiles',()=>{
 for(const s of [source,customer,optout,places])assert.equal(compile(s).diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
});
