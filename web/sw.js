// Only cache the application shell. Never intercept GitHub or AI requests.
const version = 'caloriecapture-shell-1';
const assets = ['./','./index.html','./icons.svg','./icon.png','./style.css','./app.mjs','./views.mjs','./data.mjs',
  '../tools/data-sync/github-store.mjs','../tools/data-sync/merge.mjs','../tools/data-sync/synchronize.mjs']
  .map(path => new URL(path, self.location.href).href);
self.addEventListener('install', e => e.waitUntil(caches.open(version).then(cache => cache.addAll(assets))));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(keys =>
  Promise.all(keys.filter(k => k.startsWith('caloriecapture-shell-') && k !== version).map(k => caches.delete(k))))));
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET' || !assets.includes(e.request.url)) return;
  e.respondWith(fetch(e.request).then(async response => {
    if (response.ok) await (await caches.open(version)).put(e.request, response.clone());
    return response;
  }).catch(() => caches.match(e.request)));
});
