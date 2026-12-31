(() => {
  const marker = document.querySelector('meta[name="lc-pwa-store"]');
  const affiliateMarker = document.querySelector('meta[name="lc-pwa-affiliate"]');
  const slug = marker?.content || '';
  const validStore = /^[a-z0-9](?:[a-z0-9-]{0,138}[a-z0-9])?$/.test(slug);
  let pendingPrompt = null;
  const currentPath=()=>window.location?.pathname||'/';
  let installed = window.matchMedia('(display-mode: standalone)').matches ||
    window.navigator.standalone === true;

  function activeStore(expected) {
    return validStore && slug === expected &&
      !!document.querySelector('link[rel="manifest"][href="/pwa-native/store/' + slug + '/manifest.webmanifest"]');
  }
  function activeApp() {
    // Never control the installation prompt of a storefront, even if its
    // metadata is incomplete. Main app uses only its own same-origin manifest.
    if (marker || affiliateMarker || !window.isSecureContext || (currentPath().startsWith('/central-afiliado')||currentPath().startsWith('/parceiros'))) return false;
    try {
      const link = document.querySelector('link[rel="manifest"]');
      if (!link) return false;
      const expected = new URL('manifest.json', document.baseURI);
      const actual = new URL(link.href, document.baseURI);
      return actual.href === expected.href && actual.origin === window.location.origin;
    } catch (_) { return false; }
  }
  function activeAffiliate(expected) {
    if(!affiliateMarker || affiliateMarker.content!==expected || !window.isSecureContext) return false;
    const base=expected==='~partners'?'/parceiros':expected==='~portal'?'/central-afiliado':'/central-afiliado/'+expected;
    if(!(currentPath()===base||currentPath().startsWith(base+'/'))) return false;
    if(expected==='~portal' && currentPath().replace(/\/$/,'')!==base) return false;
    return !!document.querySelector('link[rel="manifest"][href="/pwa-native/affiliate/'+expected+'/manifest.webmanifest"]');
  }
  function relevant() { return activeApp() || activeStore(slug) || activeAffiliate(affiliateMarker?.content); }
  if (relevant()) {
    window.addEventListener('beforeinstallprompt', event => {
      if (!relevant() || installed) return;
      // Defer the prompt only for the confirmed surface; never auto-install.
      event.preventDefault();
      pendingPrompt = event;
    });
    window.addEventListener('appinstalled', () => {
      installed = true;
      pendingPrompt = null;
    });
  }
  function state(active) {
    if (!active) return 'hidden';
    if (installed || window.matchMedia('(display-mode: standalone)').matches) return 'installed';
    return pendingPrompt ? 'prompt' : /iPad|iPhone|iPod/.test(navigator.userAgent) ||
      (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1) ? 'ios' : 'manual';
  }
  async function prompt(active) {
    if (!active || installed || !pendingPrompt || navigator.onLine === false) return 'unavailable';
    const event = pendingPrompt;
    pendingPrompt = null;
    try {
      // Called directly by the user's button gesture, with no pre-await.
      await event.prompt();
      const choice = await event.userChoice;
      return choice?.outcome === 'accepted' ? 'accepted' : 'dismissed';
    } catch (_) { return 'unavailable'; }
  }
  window.leadCaptureInstallState = expected => state(activeStore(expected));
  window.leadCaptureInstallPrompt = expected => prompt(activeStore(expected));
  window.leadCaptureAffiliateInstallState = expected => state(activeAffiliate(expected));
  window.leadCaptureAffiliateInstallPrompt = expected => prompt(activeAffiliate(expected));
  window.leadCaptureAppInstallState = () => state(activeApp());
  window.leadCaptureAppInstallPrompt = () => prompt(activeApp());

  window.addEventListener('flutter-first-frame', () => {
    document.getElementById('lc-entry-preview')?.remove();
  }, {once:true});
})();
