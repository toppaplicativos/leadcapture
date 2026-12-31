import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,readFile,writeFile,mkdir,rm,symlink} from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import {validateRecoveryAssets} from './validate-recovery-web-assets.mjs';
import {stageRecoveryAssets} from './stage-recovery-web-assets.mjs';
async function fixture(t){
 const dir=await mkdtemp(path.join(os.tmpdir(),'lc-web-assets-'));t.after(()=>rm(dir,{recursive:true,force:true}));
 for(const file of ['index.html','main.dart.js','flutter_bootstrap.js','favicon.png','lc-install.js','lc-entry.css'])await writeFile(path.join(dir,file),'synthetic fixture');
 await writeFile(path.join(dir,'manifest.json'),JSON.stringify({scope:'./',start_url:'./',id:'./',display:'standalone'}));
 await writeFile(path.join(dir,'lc-shell-worker.js'),"if(request.headers.has('Authorization')) return; const staticFiles = new Set()");
 await mkdir(path.join(dir,'assets'));await writeFile(path.join(dir,'assets','dummy.txt'),'fixture');
 return dir;
}
test('allow expected static Flutter assets, report count',async t=>{
 const dir=await fixture(t);const result=await validateRecoveryAssets(dir);assert.equal(result.files,9);
});
test('reject private files, source map, API route collision and symlink',async t=>{
 const dir=await fixture(t);
 for(const name of ['.env','main.dart.js.map','secret.key','api']){
  await writeFile(path.join(dir,name),'dummy only');await assert.rejects(validateRecoveryAssets(dir));await rm(path.join(dir,name));
 }
 await symlink('/tmp',path.join(dir,'assets','linked'));await assert.rejects(validateRecoveryAssets(dir),/symlink/);
});
test('reject missing manifest/legacy cache worker/incorrect PWA identity',async t=>{
 const dir=await fixture(t);await writeFile(path.join(dir,'flutter_service_worker.js'),"self.addEventListener('fetch',()=>caches.open('old'))");
 await assert.rejects(validateRecoveryAssets(dir),/legacy_service_worker/);
 await rm(path.join(dir,'flutter_service_worker.js'));
 await writeFile(path.join(dir,'manifest.json'),'{"scope":"/elsewhere"}');
 await assert.rejects(validateRecoveryAssets(dir),/invalid_pwa_manifest/);
});

test('stage strips only known obsolete generated assets and never modifies build',async t=>{
 const dir=await fixture(t);const target=dir+'-stage';t.after(()=>rm(target,{recursive:true,force:true}));
 await writeFile(path.join(dir,'flutter_bootstrap.js'),"navigator.serviceWorker.register('lc-shell-worker.js?v='+version);\n_flutter.loader.load();");
 await writeFile(path.join(dir,'flutter_service_worker.js'),'old caches worker');
 await writeFile(path.join(dir,'.last_build_id'),'synthetic');
 await mkdir(path.join(dir,'canvaskit'));await writeFile(path.join(dir,'canvaskit','engine.js.symbols'),'debug');
 const r=await stageRecoveryAssets(dir,target);assert.equal(r.excluded,3);
 await assert.rejects(validateRecoveryAssets(dir));assert.equal((await validateRecoveryAssets(target)).files,9);
 await assert.rejects(stageRecoveryAssets(dir,target));
});
test('reject legacy bootstrap or unexpected file and clean just new staging',async t=>{
 const dir=await fixture(t);const target=dir+'-stage';t.after(()=>rm(target,{recursive:true,force:true}));
 await assert.rejects(stageRecoveryAssets(dir,target),/unknown_service_worker_bootstrap/);
 await writeFile(path.join(dir,'flutter_bootstrap.js'),"navigator.serviceWorker.register('lc-shell-worker.js?v='+version);\n_flutter.loader.load();");
 await writeFile(path.join(dir,'.env'),'synthetic only');
 await assert.rejects(stageRecoveryAssets(dir,target));await assert.rejects(validateRecoveryAssets(target));
});

 test('current same-origin CanvasKit loader stages but unknown remote override is rejected',async t=>{
 const dir=await fixture(t);const target=dir+'-stage';t.after(()=>rm(target,{recursive:true,force:true}));
 const prefix="navigator.serviceWorker.register('lc-shell-worker.js?v='+version);\n";
 await writeFile(path.join(dir,'flutter_bootstrap.js'),prefix+'_flutter.loader.load({config: {canvasKitBaseUrl: "https://unapproved.invalid/"}});');
 await assert.rejects(stageRecoveryAssets(dir,target),/unknown_service_worker_bootstrap/);
 await writeFile(path.join(dir,'flutter_bootstrap.js'),prefix+'_flutter.loader.load({config: {canvasKitBaseUrl: new URL("canvaskit/", document.baseURI).href}});');
 assert.equal((await stageRecoveryAssets(dir,target)).files,9);
 });


test('CRM preview is explicit, keeps root identity, separate install label and CRM start; source stays untouched',async t=>{
 const dir=await fixture(t),target=dir+'-crm';t.after(()=>rm(target,{recursive:true,force:true}));
 await writeFile(path.join(dir,'flutter_bootstrap.js'),"navigator.serviceWorker.register('lc-shell-worker.js?v='+version);\n_flutter.loader.load();");
 const original=JSON.stringify({scope:'./',start_url:'./',id:'./',display:'standalone',name:'LeadCapture',short_name:'LeadCapture'});
 const html=await readFile(new URL('../apps/leadcapture_flutter/web/index.html',import.meta.url),'utf8');
 await writeFile(path.join(dir,'manifest.json'),original);await writeFile(path.join(dir,'index.html'),html);
 assert.equal((await stageRecoveryAssets(dir,target,{crmPreview:true})).manifest,'crm_preview_root_scoped');
 const manifest=JSON.parse(await readFile(path.join(target,'manifest.json'),'utf8'));
 assert.deepEqual([manifest.scope,manifest.id,manifest.start_url,manifest.name,manifest.short_name],['./','./','./leads','LeadCapture Teste','LC Teste']);
 assert.equal(await readFile(path.join(dir,'manifest.json'),'utf8'),original);
 assert.equal(await readFile(path.join(dir,'index.html'),'utf8'),html);
 await assert.rejects(validateRecoveryAssets(target),/invalid_pwa_manifest/);
 await assert.rejects(validateRecoveryAssets(dir,{crmPreview:true}),/invalid_pwa_manifest/);
 await writeFile(path.join(target,'manifest.json'),JSON.stringify({...manifest,start_url:'https://unsafe.invalid/leads'}));
 await assert.rejects(validateRecoveryAssets(target,{crmPreview:true}),/invalid_pwa_manifest/);
 await writeFile(path.join(target,'manifest.json'),JSON.stringify({...manifest,short_name:'LeadCapture'}));
 await assert.rejects(validateRecoveryAssets(target,{crmPreview:true}),/invalid_crm_preview_identity/);
});

test('CRM preview staging refuses unknown original head and removes only its new staging',async t=>{
 const dir=await fixture(t),target=dir+'-crm';t.after(()=>rm(target,{recursive:true,force:true}));
 await writeFile(path.join(dir,'flutter_bootstrap.js'),"navigator.serviceWorker.register('lc-shell-worker.js?v='+version);\n_flutter.loader.load();");
 await writeFile(path.join(dir,'manifest.json'),JSON.stringify({scope:'./',start_url:'./',id:'./',display:'standalone',name:'LeadCapture',short_name:'LeadCapture'}));
 await assert.rejects(stageRecoveryAssets(dir,target,{crmPreview:true}),/unexpected_original_preview_head/);
 await assert.rejects(validateRecoveryAssets(target,{crmPreview:true}));
 assert.equal((await validateRecoveryAssets(dir)).files,9);
});
