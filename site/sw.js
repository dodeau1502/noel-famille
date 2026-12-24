// Service worker de la liste de Noël (enregistré par la page, portée « / »).
// 1. Sans réseau ou pendant une maintenance du serveur : la page, ses polices et ses icônes restent disponibles. Page et scripts : réseau d'abord (une mise en ligne se voit
//    tout de suite), copie seulement si le réseau ne répond pas. Polices et photos envoyées (/photo/…, jamais modifiées) : copie d'abord.
//    Les données (listes) ne passent PAS par ici : la page garde ses dernières réponses elle-même (voir « Sans réseau » dans index.html).
// 2. Notifications : affiche ce que le serveur envoie (titre, texte, écran à ouvrir), ouvre le site au toucher.
// Servi en « no-cache » par le serveur (.js) : le navigateur voit vite une nouvelle version.
const CACHE = "noel-1";
const PHOTOS = "noel-photos-1", PHOTOS_MAX = 300;
const SHELL = ["/", "manifest.webmanifest", "icon-192.png", "fonts/figtree-latin.woff2", "fonts/fraunces-latin.woff2"];

self.addEventListener("install", (e) => {
  // Une ressource qui manque (dev protégé par mot de passe…) ne doit pas empêcher l'installation
  e.waitUntil(caches.open(CACHE).then((c) => Promise.all(SHELL.map((u) => c.add(u).catch(() => {})))).then(() => self.skipWaiting()));
});
self.addEventListener("activate", (e) => {
  e.waitUntil(caches.keys().then((ks) => Promise.all(ks.filter((k) => k !== CACHE && k !== PHOTOS).map((k) => caches.delete(k))))
    .then(() => self.clients.claim()));
});

const keep = (r) => r && r.ok && r.status === 200 && r.type === "basic" && !r.redirected;

// Pause du serveur (page d'attente de maintenance en 503, Traefik en 502/504 pendant un redémarrage, ou son « 404 page not found »
// en texte quand aucune route ne répond) : on rend la dernière copie de la page, qui s'affiche avec ses données gardées et un bandeau
// « petite pause » (index.html). Sans copie (toute première visite), la page d'attente reste visible.
const pause = (req, r) => r.status === 502 || r.status === 503 || r.status === 504 ||
  (req.mode === "navigate" && r.status === 404 && !(r.headers.get("content-type") || "").includes("html"));

// Réseau très lent (une barre, train) : après WAIT ms, la copie gardée s'affiche ; la réponse du réseau, quand elle arrive, remplace
// la copie pour la prochaine ouverture. La copie n'est réécrite que si la version a changé (ETag du serveur).
const WAIT = 5000;
async function networkFirst(req, key, e) {
  const c = await caches.open(CACHE);
  const net = fetch(req).then(async (r) => {
    if (keep(r)) {
      const old = await c.match(key);
      const tag = r.headers.get("etag");
      if (!old || !tag || old.headers.get("etag") !== tag) await c.put(key, r.clone());
    } else if (pause(req, r)) return (await c.match(key)) || r;
    return r;
  });
  if (e) e.waitUntil(net.catch(() => {}));
  let timer;
  const slow = new Promise((ok) => { timer = setTimeout(ok, WAIT); }).then(() => c.match(key)).then((old) => old || net);
  try {
    return await Promise.race([net, slow]);
  } catch (err) {
    const old = await c.match(key);
    if (old) return old;
    throw err;
  } finally {
    clearTimeout(timer);
  }
}
async function cacheFirst(req, name, max) {
  const c = await caches.open(name);
  const old = await c.match(req);
  if (old) return old;
  const r = await fetch(req);
  if (keep(r)) {
    await c.put(req, r.clone());
    if (max) { const ks = await c.keys(); for (const k of ks.slice(0, Math.max(0, ks.length - max))) await c.delete(k); }
  }
  return r;
}

self.addEventListener("fetch", (e) => {
  const req = e.request, u = new URL(req.url);
  if (req.method !== "GET" || u.origin !== location.origin) return;
  if (u.pathname.startsWith("/rest/") || u.pathname.startsWith("/functions/") || u.pathname === "/healthz") return;
  // Autres pages du site (a-propos.html, confidentialite.html, gestion.html) : réseau seul. Sinon leur réponse serait gardée sous « / »
  // et remplacerait la copie de la page (14 décembre 2026 : liens en bas de l'écran d'entrée).
  if (req.mode === "navigate" && u.pathname !== "/" && u.pathname !== "/index.html") return;
  if (req.mode === "navigate" || u.pathname === "/" || u.pathname === "/index.html") return e.respondWith(networkFirst(req, "/", e));
  if (u.pathname.startsWith("/fonts/")) return e.respondWith(cacheFirst(req, CACHE));
  if (u.pathname.startsWith("/photo/")) return e.respondWith(cacheFirst(req, PHOTOS, PHOTOS_MAX));
  if (/\.(js|png|webmanifest|txt)$/.test(u.pathname)) return e.respondWith(networkFirst(req, u.pathname, e));
});

// --- Notifications ---------------------------------------------------------
// Charge envoyée par le serveur (server/push.ts) : {title, body, url, tag}. Seul « url » commençant par « /# » est suivi.
self.addEventListener("push", (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = {}; }
  const title = typeof d.title === "string" && d.title ? d.title.slice(0, 120) : "Listes de la famille";
  const url = typeof d.url === "string" && /^\/#[\w/=-]*$/.test(d.url) ? d.url : "/";
  e.waitUntil(self.registration.showNotification(title, {
    body: typeof d.body === "string" ? d.body.slice(0, 240) : "",
    icon: "icon-192.png", badge: "icon-192.png", lang: "fr",
    tag: typeof d.tag === "string" ? d.tag.slice(0, 64) : undefined,
    data: { url },
  }));
});
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  const url = (e.notification.data && e.notification.data.url) || "/";
  e.waitUntil((async () => {
    const all = await self.clients.matchAll({ type: "window", includeUncontrolled: true });
    const w = all.find((c) => new URL(c.url).origin === location.origin);
    if (w) { await w.focus(); return w.navigate(url).catch(() => {}); }
    return self.clients.openWindow(url);
  })());
});
