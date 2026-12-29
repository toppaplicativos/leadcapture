(() => {
  const marker = document.querySelector('meta[name="lc-pwa-store"]');
  const slug = marker?.content || '';
  let pendingPrompt = null;
  let installed = window.matchMedia('(display-mode: standalone)').matches ||
    window.navigator.standalone === true;
  if (/^[a-z0-9](?:[a-z0-9-]{0,138}[a-z0-9])?$/.test(slug)) {
    window.addEventListener('beforeinstallprompt', event => {
      // Only defer install prompt for the exact server-confirmed store surface.
      event.preventDefault();
      pendingPrompt = event;
    });
    window.addEventListener('appinstalled', () => {
      installed = true;
      pendingPrompt = null;
    });
  }
  function active(expected) {
    return !!slug && slug === expected &&
      !!document.querySelector('link[rel="manifest"][href="/pwa-native/store/' + slug + '/manifest.webmanifest"]');
  }
  window.leadCaptureInstallState = expected => {
    if (!active(expected)) return 'hidden';
    if (installed || window.matchMedia('(display-mode: standalone)').matches) return 'installed';
    return pendingPrompt ? 'prompt' : /iPad|iPhone|iPod/.test(navigator.userAgent) ||
      (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1) ? 'ios' : 'manual';
  };
  window.leadCaptureInstallPrompt = async expected => {
    if (!active(expected) || installed || !pendingPrompt) return 'unavailable';
    const event = pendingPrompt;
    pendingPrompt = null;
    try {
      // Must be called directly from user's button gesture. Never auto prompt.
      await event.prompt();
      const choice = await event.userChoice;
      return choice?.outcome === 'accepted' ? 'accepted' : 'dismissed';
    } catch { return 'unavailable'; }
  };
  // Flutter removes the public loading shell as soon as it draws its first
  // frame. No blank white first access, and no overlay over the app afterward.
  window.addEventListener('flutter-first-frame', () => {
    document.getElementById('lc-entry-preview')?.remove();
  }, {once:true});
})();
