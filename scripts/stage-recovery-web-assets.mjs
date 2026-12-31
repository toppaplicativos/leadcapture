// Copy a Flutter build into a new staging directory; never publish or change
// the source build. Remove generated legacy worker and engine debug symbols
// only after checking the actual bootstrap uses the custom shell worker.
import {readdir,lstat,readFile,realpath,mkdir,copyFile,rm} from 'node:fs/promises';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import {validateRecoveryAssets} from './validate-recovery-web-assets.mjs';
export async function stageRecoveryAssets(input,output){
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
  const result=await validateRecoveryAssets(out);
  return {...result,excluded};
 }catch(e){await rm(out,{recursive:true,force:true});throw e;}
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){
 try{console.log(JSON.stringify(await stageRecoveryAssets(process.argv[2],process.argv[3])));}
 catch(e){console.error('Staging blocked:',e.message);process.exitCode=1;}
}
