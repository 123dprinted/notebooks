// Offline support: serve from the network when it answers quickly, and from
// the saved copy when offline or the network is slow. Every successful
// response refreshes the saved copy, so updates arrive on the next launch.
const CACHE = 'notebooks-v1';
const NETWORK_TIMEOUT_MS = 3000;

self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (event) => event.waitUntil((async () => {
  // Drop saved copies under older names (such as 'class-notes-v1').
  for (const name of await caches.keys()) {
    if (name !== CACHE) await caches.delete(name);
  }
  await self.clients.claim();
})()));

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET' || !request.url.startsWith('http')) return;
  // Sync requests always go to the server, never to the saved copy.
  if (new URL(request.url).pathname.startsWith('/api/')) return;

  event.respondWith((async () => {
    const cache = await caches.open(CACHE);
    const network = fetch(request).then((response) => {
      if (response.ok || response.type === 'opaque') {
        cache.put(request, response.clone());
      }
      return response;
    });
    const cached = await cache.match(request, { ignoreSearch: true });
    if (!cached) return network;
    const timeout = new Promise((resolve) =>
      setTimeout(() => resolve(cached), NETWORK_TIMEOUT_MS));
    try {
      return await Promise.race([network, timeout]);
    } catch (_) {
      return cached;
    }
  })());
});
