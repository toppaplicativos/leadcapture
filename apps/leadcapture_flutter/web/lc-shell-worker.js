const version = new URL(self.location.href).searchParams.get('v') || 'dev';
const cacheName = 'leadcapture-entry-shell-' + version;
const scope = new URL(self.registration.scope);
const shell = new URL('index.html', scope).href;
const core = ['index.html', 'main.dart.js', 'flutter_bootstrap.js', 'manifest.json', 'favicon.png', 'lc-install.js', 'lc-entry.css'].map(p => new URL(p, scope).href);
self.addEventListener('install', event => {
  event.waitUntil(caches.open(cacheName).then(cache => cache.addAll(core)));
});
self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    await Promise.all((await caches.keys()).filter(name => name.startsWith('leadcapture-entry-shell-') && name !== cacheName).map(name => caches.delete(name)));
    await self.clients.claim();
  })());
});
const entryRoutes = new Set(["","inicio","lp","login","planos","cadastro","cadastro/sucesso","brand-onboarding","assistente","admin","leads","busca","radar-login","mensagens","whatsapp","clientes","dashboard","pedidos","produtos","estoque","estoque/acessos","afiliados/gestao","loja/experiencia","configuracoes/organizacao","tirar-pedido","loja","pagamentos","frete","cupons","notificacoes","campanhas","campanha","automacoes","fluxos","afiliados","instagram","criativos","creative","criativos/avancado","video-studio","configuracoes","galeria","privacidade","privacidade/solicitacoes","privacy","privacy/policy","agente","habilidades","skills","atendente","facebook","emails","clube","avaliacoes","administrativo","contabilidade","entregas","mob","dominio","provedores-ia","design"]);
const staticFiles = new Set(['index.html','main.dart.js','flutter_bootstrap.js','flutter.js','manifest.json','favicon.png','version.json','lc-install.js','lc-entry.css']);
self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET' || request.headers.has('Authorization')) return;
  const url = new URL(request.url);
  if (url.origin !== scope.origin || !url.pathname.startsWith(scope.pathname)) return;
  const path = url.pathname.slice(scope.pathname.length).replace(/\/$/, '');
  const affiliateRoute = /^(?:central-afiliado(?:\/[a-z0-9_-]{1,100}(?:\/painel(?:\/(?:resumo|oportunidades|atendimento|suporte|copiloto|ao-vivo|vendas|financeiro|comissoes|saques|pagamentos|divulgacao|materiais|materials|links|contatos|leads|mercado|notificacoes|alertas|preferencias|notificacoes-prefs|push|clientes|aprendizado|produtos|perfil|conexoes|mensagens|ranking|premios|premiacoes|onboarding)(?:\/[A-Za-z0-9_-]{1,80})?)?)?)?|afiliado\/[A-Za-z0-9_-]{1,80})$/.test(path);
  const partnerWorkspace=/^parceiros\/painel\/programa\/([a-z0-9_-]{1,100})(?:\/painel(?:\/(?:resumo|oportunidades|atendimento|suporte|copiloto|ao-vivo|vendas|financeiro|comissoes|saques|pagamentos|divulgacao|materiais|materials|links|contatos|leads|mercado|notificacoes|alertas|preferencias|notificacoes-prefs|push|clientes|aprendizado|produtos|perfil|conexoes|mensagens|ranking|premios|premiacoes|onboarding)(?:\/[A-Za-z0-9_-]{1,80})?)?)?$/.test(path);
  const partnerRoute=partnerWorkspace || /^parceiros(?:\/entrar|\/painel(?:\/(?:resumo|mercado|programas|alertas|perfil)|\/(?:mercado|onboarding)\/[A-Za-z0-9_-]{1,100})?)?$/.test(path);
  const safeAffiliateQuery = (affiliateRoute || partnerRoute) && [...url.searchParams].every(([k,v])=>['tab','task','task_id','focus','ref','ref_id','program','onboarding','challenge','source'].includes(k) && /^[A-Za-z0-9_-]{1,100}$/.test(v));
  if(url.search && !safeAffiliateQuery) return;
  if (request.mode === 'navigate' && (affiliateRoute || partnerRoute || entryRoutes.has(path) || /^(?:vitrine|loja|catalogo)\/[a-z0-9-]{1,140}(?:\/produto\/[a-z0-9-]{1,140}|\/(?:pedido|historico|sacola|cart|checkout|clube))?$/.test(path))) {
    event.respondWith(fetch(request).catch(async () => (await (await caches.open(cacheName)).match(shell)) || Response.error()));
    return;
  }
  if (url.search || !staticFiles.has(path) && !/^(assets|canvaskit|icons)\//.test(path)) return;
  event.respondWith((async () => {
    const cache = await caches.open(cacheName);
    try {
      const response = await fetch(request);
      if (response.ok && response.type === 'basic') await cache.put(request, response.clone());
      return response;
    } catch (_) {
      return (await cache.match(request)) || Response.error();
    }
  })());
});

self.addEventListener('message', event => {
  if (event.data?.type !== 'lc-prime-shell' || !Array.isArray(event.data.urls) || event.data.urls.length > 80) return;
  event.waitUntil((async () => {
    const cache = await caches.open(cacheName);
    for (const value of event.data.urls) {
      if (typeof value !== 'string' || value.length > 2048) continue;
      try {
        const url = new URL(value);
        if (url.origin !== scope.origin || !url.pathname.startsWith(scope.pathname) || url.search || url.hash) continue;
        const name = url.pathname.slice(scope.pathname.length);
        if (!staticFiles.has(name) && !/^(assets|canvaskit|icons)\//.test(name)) continue;
        if (await cache.match(url.href)) continue;
        const response = await fetch(url.href, {credentials:'omit'});
        if (response.ok && response.type === 'basic') await cache.put(url.href, response);
      } catch (_) {}
    }
  })());
});

