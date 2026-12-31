// Ouvre l'application sans Internet. tool/build_web.py remplit VERSION et FILES.
const VERSION = '__VERSION__';
const FILES = __FILES__;
const SITE = `site-${VERSION}`;
const IMAGES = 'images';
// La réserve « chants » appartient à l'application : ne jamais y toucher ici.

const siteCaches = async () => (await caches.keys()).filter((name) => name.startsWith('site-'));

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(SITE);
    // Ce que ce navigateur utilisait déjà en plus (son moteur d'affichage).
    const wanted = new Set(FILES);
    for (const name of await siteCaches()) {
      for (const { url } of await (await caches.open(name)).keys()) wanted.add(new URL(url).pathname);
    }
    await Promise.all([...wanted].map(async (path) => {
      const answer = await fetch(path, { cache: 'no-cache' });
      if (answer.ok) await cache.put(path, answer);
      else if (FILES.includes(path)) throw new Error(path);
    }));
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const name of await siteCaches()) if (name !== SITE) await caches.delete(name);
    await clients.claim();
  })());
});

self.addEventListener('message', (event) => {
  if (event.data === 'update') self.skipWaiting();
  else event.waitUntil(keep(event.data));
});

async function keep(files) {
  const cache = await caches.open(SITE);
  for (const file of files) {
    const { origin, pathname } = new URL(file);
    if (origin !== location.origin || !pathname.startsWith('/app/canvaskit/')) continue;
    if (!(await cache.match(pathname))) await cache.add(pathname);
  }
}

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== 'GET' || url.origin !== location.origin || url.pathname === '/sw.js') return;
  if (url.pathname.startsWith('/api/')) {
    // L'adresse d'une image change avec elle : la copie reste toujours juste.
    if (/\/cover\/$/.test(url.pathname) && url.search) event.respondWith(image(event.request, url));
    return;
  }
  event.respondWith(file(event.request, url.pathname));
});

async function file(request, path) {
  const cache = await caches.open(SITE);
  const kept = await cache.match(path);
  if (kept) return kept;
  const answer = await fetch(request);
  if (answer.ok && answer.status === 200 && !answer.redirected && path.startsWith('/app/')) {
    await cache.put(path, answer.clone());
  }
  return answer;
}

async function image(request, url) {
  const cache = await caches.open(IMAGES);
  const kept = await cache.match(url.href);
  if (kept) return kept;
  const answer = await fetch(request);
  if (answer.status === 200) {
    for (const old of await cache.keys(url.href, { ignoreSearch: true })) await cache.delete(old);
    await cache.put(url.href, answer.clone());
  }
  return answer;
}
