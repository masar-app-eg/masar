/* مسار — Service Worker
   الهدف: التطبيق يفتح من غير إنترنت، والتثبيت على أندرويد يشتغل.
   مهم للمطور: كل ما تنشر تعديل، غيّر رقم VERSION تحت (مثال masar-v2) عشان
   الكاش القديم يتمسح والناس تشوف النسخة الجديدة. */

const VERSION = 'masar-v1';

// ملفات التطبيق نفسها — بتتحفظ أول مرة وبعد كده التطبيق بيفتح أوفلاين
const SHELL = [
  './',
  './index.html',
  './terms.html',
  './manifest.json',
  './tailwind.css',
  './icon-192.png',
  './icon-512.png',
  './icon-maskable-512.png',
  './apple-touch-icon.png'
];

self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(VERSION);
    await Promise.all(SHELL.map((url) => cache.add(new Request(url, { cache: 'reload' })).catch(() => null)));
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.filter((k) => k !== VERSION).map((k) => caches.delete(k)));
    await self.clients.claim();
  })());
});

// مصادر مش بنخزنها في الكاش: قاعدة البيانات، الخرائط، والجيو-كودينج
function isLiveOnly(url) {
  return /supabase\.co$/.test(url.hostname)
    || /tile\.openstreetmap\.org$/.test(url.hostname)
    || /nominatim\.openstreetmap\.org$/.test(url.hostname);
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;

  let url;
  try { url = new URL(req.url); } catch (e) { return; }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') return;
  if (isLiveOnly(url)) return; // سيبها على الشبكة زي ما هي

  // صفحات التطبيق: الشبكة الأول (عشان أي تحديث يبان فورًا)، والكاش لو مفيش نت
  if (req.mode === 'navigate') {
    event.respondWith((async () => {
      try {
        const res = await fetch(req);
        if (res && res.ok) {
          const cache = await caches.open(VERSION);
          cache.put('./index.html', res.clone());
        }
        return res;
      } catch (e) {
        return (await caches.match('./index.html')) || (await caches.match('./')) || Response.error();
      }
    })());
    return;
  }

  // باقي الملفات والمكتبات: الكاش الأول وبعدها تحديث في الخلفية
  event.respondWith((async () => {
    const cached = await caches.match(req);
    const network = fetch(req).then(async (res) => {
      if (res && (res.ok || res.type === 'opaque')) {
        const cache = await caches.open(VERSION);
        cache.put(req, res.clone()).catch(() => {});
      }
      return res;
    }).catch(() => cached);
    return cached || network;
  })());
});
