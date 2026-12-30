import {Router,Request,Response} from "express";
import {randomBytes} from "crypto";
import {logger} from "../utils/logger";
import {authMiddleware} from "../middleware/auth";
import {attachBrandContext,BrandRequest} from "../middleware/brandContext";
import {settingsService} from "../services/settings";
import {getPool} from "../config/database";
import {InstagramOAuthIntentStore,InstagramOAuthError} from "../services/instagramOAuthIntent";
import {exchangeInstagramOAuth} from "../services/instagramOAuthExchange";

const router=Router();
const enabled=()=>process.env.LEADCAPTURE_INSTAGRAM_OAUTH_ENABLED==="true";
const store=()=>new InstagramOAuthIntentStore(getPool());
const COOKIE="__Host-lc_ig_oauth";
const cookieOptions={httpOnly:true,secure:true,sameSite:"lax" as const,path:"/"};
const scopes=["instagram_business_basic","instagram_business_manage_messages","instagram_business_manage_comments","instagram_business_content_publish","instagram_business_manage_insights"].join(",");
async function config(){
 const appId=(await settingsService.getSetting("meta_app_id"))||process.env.META_APP_ID||"";
 const appSecret=(await settingsService.getSetting("meta_app_secret"))||process.env.META_APP_SECRET||"";
 const redirectUri=process.env.META_OAUTH_REDIRECT_URI||"";
 if(!appId||!appSecret||!redirectUri)throw new InstagramOAuthError("oauth_config_invalid");
 return {appId,appSecret,redirectUri};
}
const cookie=(req:Request)=>{
 const values=String(req.headers.cookie||"").split(";").map(s=>s.trim()).filter(s=>s.startsWith(COOKIE+"="));
 return values.length===1?values[0].slice(COOKIE.length+1):"";
};
const errorText:Record<string,string>={
 oauth_session_invalid:"Sessão inválida ou expirada. Inicie a conexão novamente.",
 oauth_scope_unavailable:"Organização sem conexão habilitada ou acesso inválido.",
 oauth_scope_invalid:"Selecione sua organização.",
 oauth_config_invalid:"Configuração Meta ainda não habilitada.",
 oauth_account_conflict:"A conta já está vinculada ou requer revisão do vínculo existente.",
 oauth_code_invalid:"Autorização não recebida.",
 oauth_denied:"Conexão cancelada.",
 oauth_exchange_failed:"Não foi possível confirmar a autorização do Instagram.",
 oauth_long_token_failed:"Não foi possível confirmar a validade da sessão Instagram.",
 oauth_profile_failed:"Não foi possível confirmar o perfil Instagram.",
 oauth_profile_invalid:"Identidade Instagram não confirmada.",
};
const message=(e:unknown)=>e instanceof InstagramOAuthError&&Object.hasOwn(errorText,e.code)?errorText[e.code]:"Não foi possível concluir a conexão. Tente novamente.";
const redirectFailure=(res:Response,e:unknown)=>res.redirect("/instagram?oauth_error="+encodeURIComponent(message(e)));
router.use((_req,res,next)=>{res.setHeader("Cache-Control","no-store");res.setHeader("Referrer-Policy","no-referrer");next();});

router.get("/start",authMiddleware,attachBrandContext,async(req:BrandRequest,res:Response)=>{
 if(!enabled())return res.status(503).json({error:"Conexão Instagram em homologação."});
 const brandId=String(req.brandId||""),userId=String(req.user?.userId||req.userId||"");
 if(req.headers["x-brand-id"]!==brandId||!brandId||!userId||req.user?.credential_type)return res.status(403).json({error:"Selecione sua organização com a conta proprietária."});
 try{
  const cfg=await config(),intent=await store().issue({brandId,userId,appId:cfg.appId,redirectUri:cfg.redirectUri});
  res.cookie(COOKIE,intent.browser,{...cookieOptions,maxAge:600000});
  const url=new URL("https://www.instagram.com/oauth/authorize");
  url.search=new URLSearchParams({enable_fb_login:"0",force_authentication:"1",client_id:cfg.appId,redirect_uri:cfg.redirectUri,response_type:"code",scope:scopes,state:intent.state}).toString();
  return res.json({success:true,url:url.toString()});
 }catch(e){logger.warn("[IG OAuth] start refused");return res.status(e instanceof InstagramOAuthError?403:503).json({error:message(e)});}
});


// External browser handoff for Flutter: no app bearer or provider token crosses the URL.
router.post("/launch/prepare",authMiddleware,attachBrandContext,async(req:BrandRequest,res:Response)=>{
 if(!enabled())return res.status(503).json({error:"Conexão Instagram em homologação."});
 const brandId=String(req.brandId||""),userId=String(req.user?.userId||req.userId||"");
 if(req.headers["x-brand-id"]!==brandId||!brandId||!userId||req.user?.credential_type)return res.status(403).json({error:"Selecione sua organização com a conta proprietária."});
 try{
  const cfg=await config(),ticket=await store().issueLaunch({brandId,userId,appId:cfg.appId,redirectUri:cfg.redirectUri});
  const url=new URL("/api/meta/oauth/launch",cfg.redirectUri);url.hash=ticket;
  return res.json({success:true,brand_id:brandId,launch_url:url.toString(),expires_in:120});
 }catch(e){return res.status(e instanceof InstagramOAuthError?403:503).json({error:message(e)});}
});
router.get("/launch",(_req:Request,res:Response)=>{
 if(!enabled())return res.status(503).type("text").send("Conexão Instagram em homologação.");
 const nonce=randomBytes(18).toString("base64");
 res.setHeader("Content-Security-Policy",`default-src 'none'; script-src 'nonce-${nonce}'; style-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'`);
 return res.type("html").send(`<!doctype html><html lang="pt-BR"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Conectar Instagram</title><style>body{background:#f4f7f4;color:#153d30;font:16px system-ui;margin:0;padding:24px;display:grid;min-height:85vh;place-items:center}main{background:white;border-radius:20px;padding:24px;max-width:440px}button{background:#153d30;color:white;padding:14px;border:0;border-radius:10px;width:100%;font-weight:bold}p{color:#486455;line-height:1.5}</style><main><h1>Conectar Instagram</h1><p>Você será levado ao Instagram para revisar a autorização da sua organização. Volte ao LeadCapture e atualize o Studio quando terminar.</p><button id="go">Continuar para Instagram</button><p id="status" role="status"></p></main><script nonce="${nonce}">const token=location.hash.slice(1);history.replaceState(null,'',location.pathname);const button=document.getElementById('go'),status=document.getElementById('status');if(!/^[a-f0-9]{64}$/.test(token)){button.disabled=true;status.textContent='Sessão inválida. Volte ao LeadCapture.';}button.addEventListener('click',async()=>{button.disabled=true;try{const response=await fetch('/api/meta/oauth/launch/consume',{method:'POST',credentials:'same-origin',headers:{'Content-Type':'application/json'},body:JSON.stringify({ticket:token})});const j=await response.json();if(!response.ok||!j.success)throw Error('refused');const u=new URL(j.url);if(u.origin!=='https://www.instagram.com'||u.pathname!=='/oauth/authorize')throw Error('invalid');location.replace(u.href);}catch(e){status.textContent='Sessão expirada ou indisponível. Volte ao LeadCapture e inicie novamente.';}});</script></html>`);
});
router.post("/launch/consume",async(req:Request,res:Response)=>{
 if(!enabled())return res.status(503).json({error:"Conexão Instagram em homologação."});
 try{
  const cfg=await config(),intent=await store().consumeLaunch(req.body?.ticket,cfg.appId,cfg.redirectUri);
  res.cookie(COOKIE,intent.browser,{...cookieOptions,maxAge:600000});
  const url=new URL("https://www.instagram.com/oauth/authorize");
  url.search=new URLSearchParams({enable_fb_login:"0",force_authentication:"1",client_id:cfg.appId,redirect_uri:cfg.redirectUri,response_type:"code",scope:scopes,state:intent.state}).toString();
  return res.json({success:true,url:url.toString()});
 }catch(e){return res.status(403).json({error:message(e)});}
});

router.get("/callback",async(req:Request,res:Response)=>{
 if(!enabled())return redirectFailure(res,new InstagramOAuthError("oauth_config_invalid"));
 const intentStore=store();let claimed:Awaited<ReturnType<InstagramOAuthIntentStore["claim"]>>|null=null;
 try{
  const cfg=await config();
  claimed=await intentStore.claim(req.query.state,cookie(req),cfg.appId,cfg.redirectUri);
  res.clearCookie(COOKIE,cookieOptions);
  if(req.query.error)throw new InstagramOAuthError("oauth_denied");
  if(typeof req.query.code!=="string"||!req.query.code)throw new InstagramOAuthError("oauth_code_invalid");
  const profile=await exchangeInstagramOAuth({...cfg,code:req.query.code});
  // Both profile and connection are persisted in one transaction only while
  // the exact state remains claimed and owner/brand/pilot are still valid.
  await intentStore.complete(claimed,profile,cfg.appSecret);
  return res.redirect("/instagram?oauth_success=true&username="+encodeURIComponent(profile.username));
 }catch(e){
  if(claimed)await intentStore.fail(claimed).catch(()=>undefined);
  // Never log the callback URL, provider error body, code or token.
  logger.warn("[IG OAuth] callback refused");
  return redirectFailure(res,e);
 }
});
export default router;
