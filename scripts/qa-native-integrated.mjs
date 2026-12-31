// Invoked only by the isolated PGlite commerce runner. There is no production
// bootstrap, DB URL, provider connection, real credentials or generic success.
import {randomBytes} from 'node:crypto';
import {readFileSync} from 'node:fs';

export async function mountIntegratedQa({app,pg,db,load,order}){
 if(process.env.LEADCAPTURE_QA_COMMERCE!=='1'||process.env.LEADCAPTURE_QA_INTEGRATED!=='1')throw Error('Explicit isolated QA required');
 const token=randomBytes(32).toString('hex'),scope={userId:'owner',brandId:'a'},
 user={id:'owner',name:'Pessoa QA',email:'qa@example.invalid',role:'org',account_kind:'org',is_active:true},
 brand={id:'a',name:'Aurora Studio · QA',status:'active',secondary_color:'#176347'};
 const modules={catalog:true,campaigns:true,automations:true,agent_workspace:true,whatsapp:false,prospect_radar:false,lead_import:false,flow_builder:false,affiliates:false,instagram:false,facebook:false};
 const access={brand:{id:'a',active:true,status:'active'},subscription:{status:'active',plan_name:'Plano fictício QA'},features:{...modules,crm:false},modules,maintenance_mode:false,is_super_admin:false,limits:{disparos_per_month:200},usage:{}};
 await pg.exec(`
 ALTER TABLE commerce_orders ADD COLUMN IF NOT EXISTS created_at timestamp DEFAULT now();
 ALTER TABLE commerce_order_events ADD COLUMN IF NOT EXISTS created_at timestamp DEFAULT now();
 ALTER TABLE stock_reservations ADD COLUMN IF NOT EXISTS created_at timestamp DEFAULT now();
 ALTER TABLE inventory_movements ADD COLUMN IF NOT EXISTS created_at timestamp DEFAULT now();
 CREATE TABLE automation_definitions(id text primary key,user_id text,brand_id text,nome text,descricao text,ativa boolean,status text,trigger_json jsonb,pipeline_json jsonb,limites_json jsonb,metrics_json jsonb,next_run_at timestamptz,created_at timestamptz default now(),updated_at timestamptz default now(),priority int);
 INSERT INTO automation_definitions(id,user_id,brand_id,nome,descricao,ativa,status,trigger_json,pipeline_json,limites_json,metrics_json,priority) VALUES ('qa-auto','owner','a','Retorno de orçamento QA','Regra fictícia, sem executor',false,'rascunho','{"tipo":"evento","plataforma":"whatsapp","evento":"dm_recebida","palavrasChave":["orçamento"]}','[{"ordem":1,"tipo":"enviar_dm_wa"}]','{}','{}',25);
 CREATE TABLE campaign_history(id text primary key,user_id text,brand_id text,name text,status text,campaign_mode text,use_ai boolean,scheduled_at timestamptz,created_at timestamptz default now(),updated_at timestamptz default now(),target_count integer,sent_count integer,delivered_count integer,read_count integer,replied_count integer,failed_count integer,interested_count integer,neutral_count integer,negative_count integer,opted_out_count integer,settings jsonb,message_template text);
 INSERT INTO campaign_history(id,user_id,brand_id,name,status,campaign_mode,use_ai,target_count,sent_count,delivered_count,read_count,replied_count,failed_count,interested_count,neutral_count,negative_count,opted_out_count,settings,message_template) VALUES('qa-history','owner','a','Coleção de Natal QA','completed','relationship',false,30,28,24,10,5,1,4,2,0,0,'{}','Fictício');
 `);
 for(const f of ['native-campaign-planning','native-campaign-strategy','native-campaign-audience','native-campaign-sandbox','native-campaign-consent-lab','native-campaign-sandbox-status','native-campaign-sandbox-gates','native-automation-drafts','native-shared-quota','native-qa-worker','native-qa-supervisor'])
  await pg.exec(readFileSync(new URL('../docs/migrations/'+f+'.sql',import.meta.url),'utf8'));
 await pg.exec("INSERT INTO native_campaign_plan_pilot_brands VALUES('owner','a',true);INSERT INTO native_automation_draft_pilot_brands VALUES('owner','a',true);INSERT INTO native_qa_quota_pilot VALUES('owner','a',3,true);INSERT INTO native_qa_worker_pilot VALUES('owner','a',true);INSERT INTO native_qa_supervisors(user_id,brand_id,enabled) VALUES('owner','a',true)");
 for(const f of ['NATIVE_QA_SUPERVISOR_ENABLED','NATIVE_QA_WORKER_ENABLED','NATIVE_SHARED_QUOTA_ENABLED','NATIVE_CAMPAIGN_SANDBOX_GATES_ENABLED','NATIVE_AUTOMATION_DRAFTS_ENABLED','NATIVE_CAMPAIGN_PLANNING_ENABLED','NATIVE_CAMPAIGN_SANDBOX_ENABLED','NATIVE_CAMPAIGN_SANDBOX_STATUS_ENABLED'])process.env[f]='true';
 const auth=(req,res,next)=>req.headers.authorization==='Bearer '+token?(req.user={id:'owner',userId:'owner'},next()):res.status(401).json({error:'qa_auth_required'});
 const brandContext=(req,res,next)=>req.headers['x-brand-id']==='a'?(req.brandId='a',next()):res.status(403).json({error:'qa_brand_required'});
 const routeDeps={'../middleware/auth':{authMiddleware:auth},'../middleware/brandContext':{requireBrandContext:brandContext},'../middleware/permissions':{requirePermission:()=> (_req,_res,next)=>next()},'../services/instanceOwnership':{resolveInstanceAuthScope:()=>({ownerUserId:'owner',actorUserId:'owner',isAffiliate:false})},'../services/planEntitlements':{getEntitlements:async()=>access},'../config/identity':{isPlatformPrincipal:()=>false}};
 const base={'../config/database':db,'./nativeOrderOperations':order};
 const dash=load('../src/services/nativeDashboard.ts',base);
 const orders=load('../src/services/nativeOrders.ts',{...base,'./nativeDashboard':dash});
 const inventory=load('../src/services/nativeInventory.ts',base);
 const quota=load('../src/services/nativeSharedQuota.ts',base);
 const planner=load('../src/services/nativeCampaignPlanning.ts',base);
 const match=load('../src/services/automationMatchLogic.ts');
 const auto=load('../src/services/nativeAutomationConsole.ts',{...base,'./automationMatchLogic':match});
 const drafts=load('../src/services/nativeAutomationDrafts.ts',{...base,'./automationMatchLogic':match});
 const draft=new drafts.NativeAutomationDrafts();
 await draft.save(scope,{id:'a'.repeat(32),operation_id:'b'.repeat(32),version:0,confirm:true,definition:{title:'Retorno de orçamento QA',description:'Regra fictícia',trigger:{kind:'event',platform:'whatsapp',event:'dm_recebida',keywords:[],keyword_mode:'any'},conditions:{consent_required:true,exclude_opt_out:true,review_required:true,lead_status:'any',required_tag:''},pipeline:[{id:'c'.repeat(32),type:'enviar_dm_wa',content:'QA',subject:'',delay_seconds:0,target:'event_actor'}],limits:{per_actor:1,cooldown_seconds:3600,per_hour:10,per_day:50,window_seconds:86400,hours:null},priority:25,archived:false}});
 const status=load('../src/services/nativeCampaignSandboxStatus.ts',base);
 const sandbox=load('../src/services/nativeCampaignSandbox.ts',{...base,'./nativeCampaignPlanning':planner,'./nativeCampaignSandboxStatus':status,'./nativeSharedQuota':quota});
 const consent=load('../src/services/nativeCampaignConsentLab.ts',{...base,'./nativeCampaignPlanning':planner});
 const worker=load('../src/services/nativeQaWorker.ts',{...base,'./nativeSharedQuota':quota,'./nativeCampaignSandbox':sandbox});
 const supervisor=load('../src/services/nativeQaSupervisor.ts',{...base,'./nativeSharedQuota':quota,'./nativeQaWorker':worker});
 const readiness=load('../src/services/nativeOperationalReadiness.ts',{...base,'./nativeSharedQuota':quota});
 const plan=new planner.NativeCampaignPlanning();
 await plan.save(scope,{id:'1'.repeat(32),operation_id:'2'.repeat(32),version:0,title:'Coleção de verão QA',goal:'Validar planejamento integrado',audience_note:'Público fictício',archived:false,confirm:true,blocks:[{id:'3'.repeat(32),channel:'whatsapp',actionType:'text',content:'Amostra fictícia',config:{options:[]}}],strategy:{segment:'opted_in_customers',date:'2027-01-05',time:'09:30',timezone:'America/Fortaleza',audience_cap:3,daily_cap:2}});
 app.get('/api/public/plans',(_req,res)=>res.json({plans:[]}));
 app.get('/api/public/platform-status',(_req,res)=>res.json({status:{maintenance_mode:false,signup_enabled:false,public_signup:false,modules}}));
 app.post('/api/auth/login',(req,res)=>req.body.email===user.email&&req.body.password==='fixture-password'?res.json({success:true,token}):res.status(401).json({error:'qa_fixture_only'}));
 app.get('/api/auth/me',auth,(_req,res)=>res.json({success:true,user}));
 app.get('/api/brands',auth,(_req,res)=>res.json({success:true,brands:[brand],active_brand_id:'a'}));
 app.get('/api/entitlements',auth,brandContext,(_req,res)=>res.json({entitlements:access}));
 app.get('/api/admin-agent/sessions/active',auth,brandContext,(_req,res)=>res.json({success:true,session:null,messages:[],memory:{facts:[],preferences:[],last_topics:[],turn_count:0},brandMemory:{facts:[],preferences:[],last_topics:[],turn_count:0}}));
 app.get('/api/admin-agent/sessions',auth,brandContext,(_req,res)=>res.json({success:true,sessions:[]}));
 app.use('/api/automations-native/drafts',load('../src/routes/nativeAutomationDrafts.ts',{...routeDeps,'../services/nativeAutomationDrafts':drafts,'../services/nativeOrderOperations':order}).default);
 for(const [path,file,deps] of [
  ['dashboard','nativeDashboard',{'../services/nativeDashboard':dash}],['orders','nativeOrders',{'../services/nativeOrders':orders}],['inventory','nativeInventory',{'../services/nativeInventory':inventory}],['native-order-ops','nativeOrderOperations',{'../services/nativeOrderOperations':order}],
  ['campaigns','nativeCampaignPlanning',{'../services/nativeCampaignPlanning':planner,'../services/nativeOrderOperations':order,'../services/nativeCampaignSandbox':sandbox,'../services/nativeCampaignConsentLab':consent}],
  ['automations','nativeAutomationConsole',{'../services/nativeAutomationConsole':auto,'../services/nativeOrderOperations':order}],
  ['operations','nativeOperationalReadiness',{'../services/nativeOrderOperations':order,'../services/nativeOperationalReadiness':readiness,'../services/nativeSharedQuota':quota,'../services/nativeQaWorker':worker,'../services/nativeQaSupervisor':supervisor}],
 ])app.use(path==='native-order-ops'?'/api/'+path:'/api/'+path+'-native',load('../src/routes/'+file+'.ts',{...routeDeps,...deps}).default);
 // No worker loop here: the browser run observes readiness and the known
 // synthetic plan. Separate R46 worker tests exercise the supervisor.
}
