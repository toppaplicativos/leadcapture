// Local synthetic Flutter build server for the commerce QA journey only.
// SPA fallback, strict local directory and MIME allowlist; no proxy/deploy.
import http from 'node:http';
import {createReadStream,realpathSync,statSync} from 'node:fs';
import path from 'node:path';
if(process.env.LEADCAPTURE_QA_COMMERCE!=='1'||!process.env.LC_QA_WEB_ROOT)throw Error('Explicit isolated QA mode and build directory required');
const root=realpathSync(process.env.LC_QA_WEB_ROOT),index=path.join(root,'index.html');
if(!statSync(index).isFile())throw Error('Flutter QA build index missing');
const types={'.html':'text/html; charset=utf-8','.js':'application/javascript','.wasm':'application/wasm','.json':'application/json','.css':'text/css','.png':'image/png','.jpg':'image/jpeg','.webp':'image/webp','.ico':'image/x-icon','.ttf':'font/ttf','.otf':'font/otf','.svg':'image/svg+xml','.bin':'application/octet-stream'};
http.createServer((req,res)=>{
 if(req.method!=='GET'&&req.method!=='HEAD'){res.writeHead(405);return res.end();}
 try{
  const u=new URL(req.url,'http://127.0.0.1:8796'),name=decodeURIComponent(u.pathname);
  if(name.includes('\0')||name.includes('\\')||name.split('/').some(x=>x==='..'||x==='.')){res.writeHead(400);return res.end();}
  let file=path.join(root,name==='/'?'index.html':name.slice(1));
  let stat;
  try{file=realpathSync(file);stat=statSync(file);}catch(_){if(path.extname(name)||name.startsWith('/api/')||name.startsWith('/functions/')){res.writeHead(404);return res.end();}file=index;stat=statSync(index);}
  if(!file.startsWith(root+path.sep)||!stat.isFile()){res.writeHead(404);return res.end();}
  const type=types[path.extname(file)]||'application/octet-stream';
  res.writeHead(200,{'Content-Type':type,'Content-Length':stat.size,'Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});
  if(req.method==='HEAD')res.end();else createReadStream(file).pipe(res);
 }catch(_){res.writeHead(400);res.end();}
}).listen(8796,'127.0.0.1',()=>console.log('QA Flutter static server on 127.0.0.1:8796'));
