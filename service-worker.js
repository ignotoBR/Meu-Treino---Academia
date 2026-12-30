const CACHE_NAME = 'treinelo-v1.10.4';
// Armazenar apenas a biblioteca pública, sem incluir consultas ou sessões.
const SDK = 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2';
const ASSETS = [
  './',
  './index.html',
  './manifest.json',
  './personal.html',
  './icon.svg',
  './treinelo-192.png',
  './treinelo-512.png',
  './treinelo-maskable-512.png',
  './treinelo-180.png'
];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches.open(CACHE_NAME).then(async cache => {
      await cache.addAll(ASSETS);
      try { await cache.add(new Request(SDK, {mode: 'cors', credentials: 'omit'})); }
      catch (_) { /* A próxima abertura com internet tentará de novo. */ }
    })
  );
  // A nova versão assume depois que as abas anteriores forem fechadas.
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => ['meu-treino-v1.4.2','meu-treino-v1.4.3-teste','meu-treino-v1.5.0','meu-treino-v1.5.1','meu-treino-v1.5.2','meu-treino-v1.5.3','meu-treino-v1.5.4','meu-treino-v1.6.0','meu-treino-v1.6.1','meu-treino-v1.7.0','meu-treino-v1.8.0','meu-treino-v1.9.0','meu-treino-v1.9.1','meu-treino-v1.9.2','meu-treino-v1.9.3','meu-treino-v1.9.4','treinelo-v1.9.5'].includes(k)).map((k) => caches.delete(k)))
    )
  );
  self.clients.claim();
});

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);

  if (event.request.method === 'GET' && url.href === SDK) {
    event.respondWith((async () => {
      const cache = await caches.open(CACHE_NAME);
      const hit = await cache.match(SDK);
      if (hit) return hit;
      const res = await fetch(event.request);
      if (res.ok) await cache.put(SDK, res.clone()).catch(() => {});
      return res;
    })());
    return;
  }

  // Não faz cache de chamadas de API (Supabase / Groq)
  const allowed = ASSETS.some(path => new URL(path, self.registration.scope).href === url.href);
  if (event.request.method !== 'GET' || url.origin !== self.location.origin || !allowed) {
    return;
  }

  // Rede primeiro; se estiver sem internet na academia, usa o cache
  event.respondWith(
    fetch(event.request)
      .then((res) => {
        if (res && res.ok) {
          const clone = res.clone();
          caches.open(CACHE_NAME).then((cache) => cache.put(event.request, clone));
        }
        return res;
      })
      .catch(async () => {
        const cache = await caches.open(CACHE_NAME);
        return await cache.match(event.request) ||
          (event.request.mode === 'navigate' && await cache.match('./index.html')) ||
          Response.error();
      })
  );
});

self.addEventListener('notificationclick', (event) => {
  const data = event.notification.data || {};
  event.notification.close();

  if (event.action === 'complete_set' && data.exId !== undefined) {
    event.waitUntil((async () => {
      // Only an opaque acknowledgement is shared. The target belongs to the
      // signed-in account's local storage, never to the notification URL.
      const id = data.commandId;
      if (id) {
        try {
          const cache = await caches.open('treinelo-watch-v1');
          await cache.put('./watch-' + id, new Response(String(Date.now())));
          for (const key of await cache.keys()) {
            const entry = await cache.match(key);
            if (entry && Date.now() - Number(await entry.text()) > 6 * 3600000) await cache.delete(key);
          }
        } catch (_) { /* An open window can still handle the click. */ }
      }
      const windows = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
      if (!windows.length) return self.clients.openWindow('./');
      const message = { type: 'COMPLETE_NEXT_SET', exId: data.exId, setIdx: data.setIdx };
      if (id) {
        for (const client of windows) client.postMessage({...message, commandId: id});
      } else windows[0].postMessage(message);
    })());
    return;
  }

  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((clients) => {
      if (clients.length > 0) return clients[0].focus();
      return self.clients.openWindow('./');
    })
  );
});
