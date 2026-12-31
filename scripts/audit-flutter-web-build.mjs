#!/usr/bin/env node
// Read-only build audit; does not serve, upload or deploy the artifact.
import {readFileSync,readdirSync,statSync,existsSync} from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {gzipSync,brotliCompressSync,constants} from 'node:zlib';
const root=path.resolve(process.argv[2]||'apps/leadcapture_flutter/build/web');
const read=p=>readFileSync(path.join(root,p)),issues=[];
const manifest=JSON.parse(read('manifest.json'));
if(manifest.name!=='LeadCapture'||manifest.display!=='standalone'||manifest.scope!=='./'||manifest.start_url!=='./')issues.push('Main manifest identity/scope mismatch');
for(const size of [192,512])for(const purpose of ['any','maskable']){
 const i=manifest.icons.find(x=>x.sizes===size+'x'+size&&(x.purpose||'any')===purpose);
 if(!i||!/^icons\/[a-zA-Z0-9_.-]+\.png$/.test(i.src)){issues.push('Missing local icon '+size+' '+purpose);continue;}
 const png=read(i.src);if(png.readUInt32BE(16)!==size||png.readUInt32BE(20)!==size)issues.push('Wrong icon dimensions '+i.src);
}
const html=read('index.html').toString('utf8'),worker=read('lc-shell-worker.js').toString('utf8'),bootstrap=read('flutter_bootstrap.js').toString('utf8'),main=read('main.dart.js');
if(!html.includes('lc-install.js')||!html.includes('lc-entry-preview')||!bootstrap.includes('lc-shell-worker.js'))issues.push('Missing shell, registration or install bridge');
if(!worker.includes("request.headers.has('Authorization')")||!worker.includes("request.method !== 'GET'")||worker.includes("cache.put(request,response.clone())")&&!worker.includes('staticFiles.has(path)'))issues.push('Missing expected shell cache gates');
const js=main.toString('utf8');for(const marker of ['127.0.0.1:8782','127.0.0.1:8783','127.0.0.1:8784','127.0.0.1:8797','HOMOLOGAÇÃO LOCAL','qa.example.invalid','fixture-password','fixture-token'])if(js.includes(marker))issues.push('Fixture marker in compiled app: '+marker);
// Actual release audit must also inspect Dart defines and approved origin in
// CI/native guards; a string scan alone is not a security guarantee.
if(!js.includes('https://app.leadcapture.online'))issues.push('Expected production API origin absent');
const all=[];
function walk(dir=''){for(const entry of readdirSync(path.join(root,dir),{withFileTypes:true})){const p=path.join(dir,entry.name);if(entry.isDirectory())walk(p);else if(entry.isFile())all.push({path:p,bytes:statSync(path.join(root,p)).size});}}
walk();
if(all.some(x=>x.path.endsWith('.map')))issues.push('Source map present in release build');
const critical=['main.dart.js','flutter_bootstrap.js','canvaskit/chromium/canvaskit.wasm','assets/assets/fonts/Inter.ttf','assets/assets/fonts/Roboto-Regular.ttf'].filter(p=>existsSync(path.join(root,p))).map(p=>{
 const b=read(p);return {path:p,bytes:b.length,gzip_bytes:gzipSync(b,{level:9}).length,brotli_bytes:brotliCompressSync(b,{params:{[constants.BROTLI_PARAM_QUALITY]:6}}).length,sha256:createHash('sha256').update(b).digest('hex')};
});
const out={manifest:{name:manifest.name,scope:manifest.scope,icons:manifest.icons.length},total_files:all.length,total_bytes:all.reduce((a,b)=>a+b.bytes,0),critical,issues,compression:'estimates only; validate actual HTTP Content-Encoding in staging',deployment:false};
console.log(JSON.stringify(out,null,2));if(issues.length)process.exitCode=1;
