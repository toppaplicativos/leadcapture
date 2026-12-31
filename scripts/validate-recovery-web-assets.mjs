// A deployment preflight, never a deployment or upload.
import {readdir,lstat,readFile,realpath} from 'node:fs/promises';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
const ROOT_FILES=new Set(['index.html','main.dart.js','flutter_bootstrap.js','flutter.js','manifest.json','favicon.png','version.json','lc-install.js','lc-entry.css','lc-shell-worker.js','flutter_service_worker.js']);
const REQUIRED=['index.html','main.dart.js','flutter_bootstrap.js','manifest.json','favicon.png','lc-install.js','lc-entry.css','lc-shell-worker.js'];
const TOP_DIRS=new Set(['assets','canvaskit','icons']);
const SECRET_NAME=/(?:^|\/)(?:\.[^/]+|[^/]+\.(?:pem|key|p12|jks|keystore|map)|credentials[^/]*|secrets?[^/]*)$/i;
const MAX_FILE=25*1024*1024,MAX_COUNT=20000;
export async function validateRecoveryAssets(directory,{crmPreview=false}={}){
 const st=await lstat(directory);if(!st.isDirectory()||st.isSymbolicLink())throw Error('invalid_build_directory');
 const root=await realpath(directory);const seen=new Set();let total=0,largest=0;
 const walk=async(dir,relative='')=>{
  for(const name of await readdir(dir)){
   const rel=relative?relative+'/'+name:name;
   if(SECRET_NAME.test(rel)||!(/^[A-Za-z0-9_.%+@/ -]+$/.test(rel)))throw Error('unapproved_asset_path');
   const item=path.join(dir,name),info=await lstat(item);
   if(info.isSymbolicLink())throw Error('symlink_not_allowed');
   const top=rel.split('/')[0];
   if(info.isDirectory()){if(!TOP_DIRS.has(top))throw Error('unexpected_asset_directory');await walk(item,rel);continue;}
   if(!info.isFile()||(!relative&&!ROOT_FILES.has(rel))||(relative&&!TOP_DIRS.has(top)))throw Error('unexpected_asset_file');
   if(info.size>MAX_FILE)throw Error('asset_exceeds_free_limit');
   seen.add(rel);total+=info.size;largest=Math.max(largest,info.size);
   if(seen.size>MAX_COUNT)throw Error('too_many_assets');
  }
 };
 await walk(root);
 if(REQUIRED.some(name=>!seen.has(name)))throw Error('incomplete_flutter_build');
 // Accept only Flutter's no-op compatibility worker, never its old
 // independent cache implementation. The custom shell worker is authoritative.
 if(seen.has('flutter_service_worker.js')){
  const old=await readFile(path.join(root,'flutter_service_worker.js'),'utf8');
  if(old.length>4096||/\b(fetch|caches|cacheStorage|respondWith)\b/i.test(old))throw Error('legacy_service_worker_not_disabled');
 }
 const manifest=JSON.parse(await readFile(path.join(root,'manifest.json'),'utf8'));
 if(manifest.scope!=='./'||manifest.start_url!==(crmPreview?'./leads':'./')||manifest.id!=='./'||manifest.display!=='standalone')throw Error('invalid_pwa_manifest');
 if(crmPreview){
  if(manifest.name!=='LeadCapture Teste'||manifest.short_name!=='LC Teste'||manifest.description!=='Homologação restrita de login e consulta de CRM.')throw Error('invalid_crm_preview_identity');
  const html=await readFile(path.join(root,'index.html'),'utf8');
  if(!html.includes('<meta name="apple-mobile-web-app-title" content="LC Teste">')||!html.includes('<title>LeadCapture Teste · Homologação CRM</title>'))throw Error('invalid_crm_preview_identity');
 }
 const worker=await readFile(path.join(root,'lc-shell-worker.js'),'utf8');
 if(!worker.includes("request.headers.has('Authorization')")||!worker.includes("staticFiles"))throw Error('unexpected_shell_worker');
 return {files:seen.size,totalBytes:total,largestFileBytes:largest,manifest:crmPreview?'crm_preview_root_scoped':'root_scoped',warning:'Static inventory only; not a secret scan or physical PWA proof.'};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 try{console.log(JSON.stringify(await validateRecoveryAssets(process.argv[2],{crmPreview:process.argv[3]==='--crm-preview'})));}
 catch(e){console.error('Preflight blocked:',e.message);process.exitCode=1;}
}
