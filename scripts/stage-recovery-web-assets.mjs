// Copy a Flutter build into a new staging directory; never publish or change
// the source build. Remove generated legacy worker and engine debug symbols
// only after checking the actual bootstrap uses the custom shell worker.
import {readdir,lstat,readFile,realpath,mkdir,copyFile,writeFile,rm} from 'node:fs/promises';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {validateRecoveryAssets} from './validate-recovery-web-assets.mjs';
// Keep production web assets untouched. Only the explicitly selected CRM
// recovery preview gets a distinct install label and first-use route.
const previewHead={
 '<meta name="description" content="LeadCapture: captação inteligente, CRM, WhatsApp, vendas e automações para sua operação.">':'<meta name="description" content="LeadCapture Teste: homologação restrita de login e consulta de CRM.">',
 '<meta name="apple-mobile-web-app-title" content="LeadCapture">':'<meta name="apple-mobile-web-app-title" content="LC Teste">',
 '<title>LeadCapture · Sistema operacional de crescimento</title>':'<title>LeadCapture Teste · Homologação CRM</title>',
 '<meta property="og:title" content="LeadCapture · Sistema operacional de crescimento">':'<meta property="og:title" content="LeadCapture Teste · Homologação CRM">',
 '<meta property="og:description" content="Captação, CRM, WhatsApp, campanhas e vendas em uma única operação.">':'<meta property="og:description" content="Homologação restrita de login e consulta de CRM.">',
 '<p class="lc-entry-eyebrow">LEADCAPTURE</p>':'<p class="lc-entry-eyebrow">LEADCAPTURE TESTE</p>',
 '<h1>Seu ambiente de crescimento.</h1>':'<h1>Homologação do CRM.</h1>'
};
async function configureCrmPreview(out){
 const mf=path.join(out,'manifest.json'),idx=path.join(out,'index.html');
 const manifest=JSON.parse(await readFile(mf,'utf8'));
 if(manifest.id!=='./'||manifest.scope!=='./'||manifest.start_url!=='./'||manifest.name!=='LeadCapture'||manifest.short_name!=='LeadCapture')throw Error('unexpected_original_manifest');
 let html=await readFile(idx,'utf8');
 for(const [from,to] of Object.entries(previewHead)){
  if(html.split(from).length!==2)throw Error('unexpected_original_preview_head');
  html=html.replace(from,to);
 }
 Object.assign(manifest,{name:'LeadCapture Teste',short_name:'LC Teste',start_url:'./leads',description:'Homologação restrita de login e consulta de CRM.'});
 await writeFile(mf,JSON.stringify(manifest,null,2)+'\n');
 await writeFile(idx,html);
}
export async function stageRecoveryAssets(input,output,{crmPreview=false}={}){
 const s=await lstat(input);if(!s.isDirectory()||s.isSymbolicLink())throw Error('invalid_build_directory');
 const src=await realpath(input),out=path.resolve(output);
 if(out===src||out.startsWith(src+path.sep)||src.startsWith(out+path.sep))throw Error('staging_must_be_separate');
 const bootstrap=await readFile(path.join(src,'flutter_bootstrap.js'),'utf8');
 if(!bootstrap.includes("navigator.serviceWorker.register('lc-shell-worker.js?v=")||!(/_flutter\.loader\.load\(\s*\)\s*;?\s*$/.test(bootstrap)||bootstrap.trimEnd().endsWith('_flutter.loader.load({config: {canvasKitBaseUrl: new URL("canvaskit/", document.baseURI).href}});')))
   throw Error('unknown_service_worker_bootstrap');
 // Exclusive creation; don't recursively remove an existing target.
 await mkdir(out,{recursive:false});let excluded=0;
 try{
  const visit=async(base,rel='')=>{
   for(const name of await readdir(base)){
    const r=rel?rel+'/'+name:name,from=path.join(base,name),dest=path.join(out,r),info=await lstat(from);
    if(info.isSymbolicLink())throw Error('symlink_not_allowed');
    if(info.isDirectory()){await mkdir(dest);await visit(from,r);continue;}
    if(!info.isFile())throw Error('non_regular_asset');
    if(r==='.last_build_id'||r==='flutter_service_worker.js'||(/^canvaskit\//.test(r)&&r.endsWith('.symbols'))){excluded++;continue;}
    await copyFile(from,dest);
   }
  };
  await visit(src);
  if(crmPreview)await configureCrmPreview(out);
  const result=await validateRecoveryAssets(out,{crmPreview});
  return {...result,excluded};
 }catch(e){await rm(out,{recursive:true,force:true});throw e;}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 try{console.log(JSON.stringify(await stageRecoveryAssets(process.argv[2],process.argv[3],{crmPreview:process.argv[4]==='--crm-preview'})));}
 catch(e){console.error('Staging blocked:',e.message);process.exitCode=1;}
}
