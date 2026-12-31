{{flutter_js}}
{{flutter_build_config}}
// The app shell has its own versioned worker. APIs, authentication requests,
// and public tenant/store data are not cached by this worker. Only the generic shell is available offline.
if ('serviceWorker' in navigator && window.isSecureContext) {
  const prime = () => navigator.serviceWorker.ready.then(registration => {
    const urls = performance.getEntriesByType('resource').map(r => r.name).slice(0, 80);
    registration.active?.postMessage({type: 'lc-prime-shell', urls});
  }).catch(() => {});
  window.addEventListener('flutter-first-frame', prime, {once:true});
  navigator.serviceWorker.register('lc-shell-worker.js?v=' + encodeURIComponent({{flutter_service_worker_version}}), {scope: './'}).catch(() => {});
}
// Always use the compiled same-origin renderer assets. No CDN dependency for an installed/offline shell.
_flutter.loader.load({config: {canvasKitBaseUrl: new URL("canvaskit/", document.baseURI).href}});
