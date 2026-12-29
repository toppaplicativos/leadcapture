{{flutter_js}}
{{flutter_build_config}}
// The app shell has its own versioned worker. APIs, authentication requests,
// and public tenant/store routes are not cached or rewritten by this worker.
if ('serviceWorker' in navigator && window.isSecureContext) {
  const prime = () => navigator.serviceWorker.ready.then(registration => {
    const urls = performance.getEntriesByType('resource').map(r => r.name).slice(0, 80);
    registration.active?.postMessage({type: 'lc-prime-shell', urls});
  }).catch(() => {});
  window.addEventListener('flutter-first-frame', prime, {once:true});
  navigator.serviceWorker.register('lc-shell-worker.js?v=' + encodeURIComponent({{flutter_service_worker_version}}), {scope: './'}).catch(() => {});
}
_flutter.loader.load();
