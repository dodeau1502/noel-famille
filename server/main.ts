// Serveur unique : page (site/), fonction noel-link et relais vers PostgREST.
// Public (port PORT, 8000) : GET fichiers de site/, POST /rest/v1/rpc/noel_*, POST /functions/v1/noel-link, noel-capture, noel-image.
// Interne (127.0.0.1:INTERNAL_PORT, 8001, non publié) : relais complet /rest/v1/* utilisé par les fonctions (SUPABASE_URL).
import { handler as link } from "../supabase/functions/noel-link/index.ts";
import { handler as capture } from "../supabase/functions/noel-capture/index.ts";
import { handler as image } from "../supabase/functions/noel-link/image.ts";
import { startPush, VAPID_PUBLIC } from "./push.ts";
import { startTrack, trackOn } from "./track.ts";
import { handler as music } from "./music.ts";
import { handler as gifs } from "./gifs.ts";
import { handler as sounds } from "./sounds.ts";
import { handler as diag } from "./diag.ts";
import { handler as mail, startMail } from "./mail.ts";
import zlib, { brotliCompressSync, gzipSync } from "node:zlib";
// Recherche, relecture et radar des prix : retirés le 29 novembre, code supprimé le 2 décembre (historique git).

const PORT = Number(Deno.env.get("PORT") ?? 8000);
const INTERNAL_PORT = Number(Deno.env.get("INTERNAL_PORT") ?? 8001);
const POSTGREST = (Deno.env.get("POSTGREST_URL") ?? "http://postgrest:3000").replace(/\/$/, "");
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const SITE = new URL("../site/", import.meta.url);
const MAX_BODY = 1_000_000;

// Environnement dev uniquement : barre d'outils de retours (voir vps-infra/dev-feedback). En production, APP_ENV n'est pas « dev »
// et rien n'est injecté. La décision est prise ICI, côté serveur : le navigateur ne peut pas l'activer.
const APP_ENV = Deno.env.get("APP_ENV") ?? "production";
const TOOLBAR_SRC = Deno.env.get("DEV_TOOLBAR_SRC") ?? "";
const TOOLBAR_TOKEN = Deno.env.get("DEV_TOOLBAR_TOKEN") ?? "";
const APP_COMMIT = Deno.env.get("APP_COMMIT") ?? "";
const attr = (s: string) => s.replace(/[&"'<>]/g, (c) => `&#${c.charCodeAt(0)};`);
const DEV_TAG = APP_ENV === "dev" && TOOLBAR_TOKEN && /^(https:\/\/[a-z0-9.-]+|http:\/\/localhost:\d+)\/toolbar\.js$/.test(TOOLBAR_SRC)
  ? `<script src="${attr(TOOLBAR_SRC)}" data-token="${attr(TOOLBAR_TOKEN)}" data-commit="${attr(APP_COMMIT)}" data-env="dev"></script>`
  : "";

// Dev : accès aux PAGES protégé par authentification basique (DEV_BASIC_AUTH="utilisateur:motdepasse", ASCII). Pas au niveau du proxy :
// la page envoie « Authorization: Bearer … » à ses propres appels d'API, ce qui entrerait en conflit avec une authentification basique
// posée sur tout le domaine. /healthz, /rest/ et /functions/ gardent leur propre contrôle. Sans identifiants en dev : tout est refusé.
const BASIC_EXPECTED = /^[\x20-\x7e]+:[\x20-\x7e]+$/.test(Deno.env.get("DEV_BASIC_AUTH") ?? "")
  ? "Basic " + btoa(Deno.env.get("DEV_BASIC_AUTH")!)
  : "";
async function sha256(s: string): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
}
// DEV_OPEN=1 (8 décembre 2026, demande de Dorian, qui n'avait plus les identifiants) : pas d'authentification basique sur le dev,
// seule l'entrée du site (prénom ou identifiant, puis code) protège. Variable non secrète, posée dans Coolify.
const DEV_OPEN = Deno.env.get("DEV_OPEN") === "1";
async function devAccessDenied(req: Request): Promise<Response | null> {
  if (APP_ENV !== "dev" || DEV_OPEN) return null;
  const deny = (status: number, msg: string) =>
    new Response(msg, { status, headers: { "Content-Type": "text/plain; charset=utf-8", "WWW-Authenticate": 'Basic realm="dev", charset="UTF-8"', "X-Robots-Tag": "noindex, nofollow", ...SEC } });
  if (!BASIC_EXPECTED) return deny(503, "Dev : identifiants non configurés (DEV_BASIC_AUTH), accès fermé");
  const [a, b] = await Promise.all([sha256(req.headers.get("authorization") ?? ""), sha256(BASIC_EXPECTED)]);
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a[i] ^ b[i];
  return d === 0 ? null : deny(401, "Authentification requise");
}

const MIME: Record<string, string> = {
  html: "text/html; charset=utf-8", png: "image/png", ico: "image/x-icon", svg: "image/svg+xml",
  json: "application/json", woff2: "font/woff2", js: "text/javascript; charset=utf-8", css: "text/css; charset=utf-8", webmanifest: "application/manifest+json", txt: "text/plain; charset=utf-8",
};
const SEC = {
  "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer", "X-Frame-Options": "DENY",
};

// Page seulement (pas le service worker, qui garde en copie les polices de Google) : scripts et styles de la page (en ligne),
// polices décoratives chez Google, photos des magasins en https, requêtes vers notre serveur seulement.
const CSP = "default-src 'self'; script-src 'self' 'unsafe-inline' https://www.youtube.com; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; " +
  "font-src 'self' https://fonts.gstatic.com; img-src 'self' https: data: blob:; media-src 'self' blob:; connect-src 'self' https://audio-ssl.itunes.apple.com; worker-src 'self'; manifest-src 'self'; frame-src https://www.youtube-nocookie.com https://www.youtube.com; " +
  "object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'";
const withSec = (r: Response) => {
  const h = new Headers(r.headers);
  for (const [k, v] of Object.entries(SEC)) h.set(k, v);
  return new Response(r.body, { status: r.status, statusText: r.statusText, headers: h });
};
// Corps lu avec une limite AVANT d'être confié à la fonction (noel-link : quelques Ko ; noel-capture : l'image réduite)
async function capped(req: Request, max: number): Promise<Request | null> {
  if (Number(req.headers.get("content-length") || 0) > max) return null;
  if (!req.body) return req;
  const reader = req.body.getReader(), parts: Uint8Array[] = [];
  let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    n += value.byteLength;
    if (n > max) { await reader.cancel().catch(() => {}); return null; }
    parts.push(value);
  }
  const all = new Uint8Array(n);
  let o = 0;
  for (const x of parts) { all.set(x, o); o += x.byteLength; }
  return new Request(req.url, { method: req.method, headers: req.headers, body: all });
}

const STARTED = new Date().toISOString();   // heure du démarrage : la dernière mise en ligne (/healthz, en-tête X-Started)
const text = (s: string, status: number) =>
  new Response(s, { status, headers: { "Content-Type": "text/plain; charset=utf-8", ...SEC } });

// --- Fichiers statiques -------------------------------------------------
// Les fichiers de site/ ne changent pas tant que le serveur tourne (une mise en ligne = un nouveau conteneur) : chacun est lu, préparé
// (clés injectées dans la page) et compressé UNE fois (Brotli et gzip), puis servi depuis la mémoire. ETag : un appareil qui a déjà la
// bonne version reçoit « 304 » (quelques octets) au lieu de la page entière à chaque ouverture (la page et les scripts sont en no-cache).
type Bytes = Uint8Array<ArrayBuffer>;
type Entry = { raw: Bytes; br?: Bytes; gz?: Bytes; etag: string; type: string; cache: string; html: boolean };
const files = new Map<string, Promise<Entry | null>>();
const COMPRESS = new Set(["html", "js", "json", "webmanifest", "txt", "svg"]);
async function prepare(rel: string, ext: string): Promise<Entry | null> {
  const file = new URL(rel, SITE);
  if (!file.pathname.startsWith(SITE.pathname)) return null;
  let raw: Bytes;
  try {
    if (ext === "html") {
      // La clé « anon » est publique par conception : elle est injectée à la volée, jamais écrite dans le dépôt.
      // Clé publique des notifications (VAPID) : publique elle aussi ; vide = notifications non proposées.
      let html = (await Deno.readTextFile(file)).replaceAll("__SUPABASE_ANON_KEY__", ANON_KEY).replaceAll("__VAPID_PUBLIC_KEY__", VAPID_PUBLIC);
      // Script synchrone en tête de page : il installe ses journaux (erreurs, requêtes en échec) avant le code de la page.
      if (DEV_TAG) html = html.replace("<head>", "<head>" + DEV_TAG);
      raw = new TextEncoder().encode(html);
    } else raw = await Deno.readFile(file);
  } catch (_) {
    return null;
  }
  const hash = new Uint8Array(await crypto.subtle.digest("SHA-256", raw));
  const etag = 'W/"' + Array.from(hash.slice(0, 12), (x) => x.toString(16).padStart(2, "0")).join("") + '"';
  // Scripts (editeur.js, sw.js) et page : toujours revalidés (304 si rien n'a changé), sinon un appareil garderait un éditeur plus vieux que la page.
  // Polices (site/fonts) : ne changent jamais de contenu sous le même nom, gardées 30 jours.
  const cache = ext === "html" || ext === "js" ? "no-cache" : ext === "woff2" ? "public, max-age=2592000" : "public, max-age=3600";
  const e: Entry = { raw, etag, type: MIME[ext], cache, html: ext === "html" };
  if (COMPRESS.has(ext) && raw.byteLength > 1024) {
    const Z = zlib.constants;
    e.br = new Uint8Array(brotliCompressSync(raw, { params: { [Z.BROTLI_PARAM_QUALITY]: 11, [Z.BROTLI_PARAM_SIZE_HINT]: raw.byteLength } }));
    e.gz = new Uint8Array(gzipSync(raw, { level: 9 }));
  }
  return e;
}
// Encodage préféré par le navigateur (br, sinon gzip), sans tenir compte des poids « q » sauf q=0
function accepts(req: Request, enc: string): boolean {
  return (req.headers.get("accept-encoding") ?? "").split(",").some((x) => {
    const [name, ...ps] = x.trim().split(";");
    return name.trim().toLowerCase() === enc && !ps.some((q) => /^\s*q=0(\.0*)?\s*$/.test(q));
  });
}
async function serveStatic(req: Request, pathname: string): Promise<Response> {
  let p: string;
  try { p = decodeURIComponent(pathname); } catch (_) { return text("Requête invalide", 400); }
  if (p.includes("\0") || p.split("/").some((s) => s === "..")) return text("Introuvable", 404);
  if (p.endsWith("/")) p += "index.html";
  if (p === "/gestion") p = "/gestion.html"; // adresse courte de la page de gestion (redirige vers ./#gestion)
  const rel = p.replace(/^\/+/, "");
  const ext = rel.split(".").pop()?.toLowerCase() ?? "";
  if (!MIME[ext]) return text("Introuvable", 404);
  let job = files.get(rel);
  if (!job) {
    job = prepare(rel, ext);
    files.set(rel, job);
    // Fichier absent : on ne le garde pas en mémoire (une adresse inventée ne doit pas remplir la table)
    job.then((e) => { if (!e) files.delete(rel); });
  }
  const e = await job;
  if (!e) return text("Introuvable", 404);
  const h: Record<string, string> = { "Content-Type": e.type, "Cache-Control": e.cache, ETag: e.etag, ...SEC };
  if (e.br) h["Vary"] = "Accept-Encoding";
  if (e.html) {
    if (APP_ENV === "dev") h["X-Robots-Tag"] = "noindex, nofollow";
    h["Content-Security-Policy"] = CSP;
  }
  const inm = req.headers.get("if-none-match");
  if (inm && inm.split(",").some((x) => x.trim().replace(/^W\//, "") === e.etag.slice(2))) return new Response(null, { status: 304, headers: h });
  let body = e.raw;
  if (e.br && accepts(req, "br")) { body = e.br; h["Content-Encoding"] = "br"; }
  else if (e.gz && accepts(req, "gzip")) { body = e.gz; h["Content-Encoding"] = "gzip"; }
  h["Content-Length"] = String(body.byteLength);
  return new Response(req.method === "HEAD" ? null : body, { headers: h });
}

// --- Photos envoyées depuis le téléphone (table noel_photos, jamais modifiées : mises en cache un an) -----
// Les plus demandées restent en mémoire (24 Mo au plus, les plus anciennes sortent d'abord) : une liste ouverte par toute la famille
// ne relit pas chaque photo dans la base.
const photos = new Map<string, Uint8Array<ArrayBuffer>>();
let photoBytes = 0;
const PHOTO_MEM = 24_000_000;
const photoRes = (bytes: Uint8Array<ArrayBuffer>) =>
  new Response(bytes, { headers: { "Content-Type": "image/jpeg", "Cache-Control": "public, max-age=31536000, immutable", "Content-Length": String(bytes.byteLength), ...SEC } });
async function servePhoto(id: string): Promise<Response> {
  const hit = photos.get(id);
  if (hit) { photos.delete(id); photos.set(id, hit); return photoRes(hit); }   // remise en fin de file : récemment servie
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  try {
    const r = await fetch(POSTGREST + "/rpc/noel_photo_get", {
      method: "POST", headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ p_id: id }), signal: AbortSignal.timeout(5000),
    });
    const b64 = r.ok ? await r.json() : null;
    if (typeof b64 !== "string" || !b64) return text("Introuvable", 404);
    const bytes = Uint8Array.from(atob(b64.replace(/\s/g, "")), (c) => c.charCodeAt(0));
    if (bytes.byteLength < 1_000_000 && !photos.has(id)) {
      photos.set(id, bytes); photoBytes += bytes.byteLength;
      for (const [k, v] of photos) { if (photoBytes <= PHOTO_MEM) break; photos.delete(k); photoBytes -= v.byteLength; }
    }
    return photoRes(bytes);
  } catch (_) {
    return text("Indisponible", 503);
  }
}

// --- « Mon merci » : audio et GIF d'une liste (noel_thanks), adresse /merci/<id> (identifiant au hasard, versions jamais modifiées) -----
async function serveThanks(id: string): Promise<Response> {
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
  try {
    const r = await fetch(POSTGREST + "/rpc/noel_thanks_get", {
      method: "POST", headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ p_id: id }), signal: AbortSignal.timeout(5000),
    });
    const j = r.ok ? await r.json() : null;
    if (!j || typeof j.data !== "string" || !j.data) return text("Introuvable", 404);
    const bytes = Uint8Array.from(atob(j.data.replace(/\s/g, "")), (c) => c.charCodeAt(0));
    return new Response(bytes, { headers: { "Content-Type": String(j.mime), "Cache-Control": "private, max-age=31536000, immutable", "Content-Length": String(bytes.byteLength), ...SEC } });
  } catch (_) {
    return text("Indisponible", 503);
  }
}

// --- Relais PostgREST ---------------------------------------------------
async function relay(req: Request, info: Deno.ServeHandlerInfo, publicFacing: boolean): Promise<Response> {
  const u = new URL(req.url);
  const headers = new Headers();
  for (const k of ["authorization", "apikey", "content-type", "prefer", "accept", "accept-profile", "content-profile"]) {
    const v = req.headers.get(k);
    if (v) headers.set(k, v);
  }
  if (publicFacing) {
    // Un visiteur ne doit jamais pouvoir choisir l'adresse qui sert à limiter les essais de code :
    // cf-connecting-ip est supprimé (il n'y a pas de Cloudflare devant), x-forwarded-for vient de Traefik.
    const xff = req.headers.get("x-forwarded-for");
    const addr = info.remoteAddr as Deno.NetAddr;
    headers.set("x-forwarded-for", xff && xff.length < 500 ? xff : (addr?.hostname ?? ""));
  }
  const hasBody = req.method !== "GET" && req.method !== "HEAD";
  let body: ArrayBuffer | undefined;
  if (hasBody) {
    body = await req.arrayBuffer();
    if (body.byteLength > MAX_BODY) return text("Trop volumineux", 413);
  }
  try {
    const r = await fetch(POSTGREST + u.pathname.replace(/^\/rest\/v1/, "") + u.search, { method: req.method, headers, body });
    const out = new Headers(SEC);
    out.set("Content-Type", r.headers.get("content-type") ?? "application/json");
    if (!publicFacing) { const cr = r.headers.get("content-range"); if (cr) out.set("content-range", cr); }
    return new Response(r.body, { status: r.status, headers: out });
  } catch (_) {
    return text("Service indisponible", 502);
  }
}

// --- Serveur public -----------------------------------------------------
Deno.serve({ port: PORT }, async (req, info) => {
  const u = new URL(req.url);
  const p = u.pathname;
  // Réponse inchangée (« ok ») ; l'en-tête X-Started (démarrage du serveur, donc la dernière mise en ligne) sert à la « Salle des machines »
  if (p === "/healthz") {
    const r = text("ok", 200);
    r.headers.set("X-Started", STARTED);
    r.headers.set("Cache-Control", "no-store");
    return r;
  }

  if (p.startsWith("/rest/v1/")) {
    // Seules les fonctions noel_* sont joignables de l'extérieur (les tables sont de toute façon fermées).
    // noel_job_lease, noel_radar_purge, noel_serp_bump, noel_photo_get, noel_thanks_get, noel_push_due, noel_push_due_on, noel_push_result, noel_guest_push, noel_received_push, noel_track_due, noel_track_result et celles des colis lus dans les e-mails (noel_mail_link_save, noel_mail_due, noel_mail_result,
    // noel_mail_context, noel_parcel_ingest, noel_parcel_seen) sont réservées à la clé de service
    // (le serveur interne) : jamais relayées de l'extérieur.
    if (req.method === "POST" && /^\/rest\/v1\/rpc\/noel_(?!job_lease$|radar_purge$|serp_bump$|photo_get$|thanks_get$|push_due$|push_due_on$|push_result$|guest_push$|received_push$|track_due$|track_result$|mail_link_save$|mail_due$|mail_result$|mail_context$|parcel_ingest$|parcel_seen$)[a-z_]+$/.test(p) && !u.search) return relay(req, info, true);
    return text("Interdit", 403);
  }
  if (p === "/functions/v1/noel-link" || p === "/functions/v1/noel-capture") {
    const isLink = p === "/functions/v1/noel-link";
    const r = req.method === "POST" ? await capped(req, isLink ? 16_000 : 2_600_000) : req;
    if (!r) return new Response(JSON.stringify({ error: "big" }), { status: 413, headers: { "Content-Type": "application/json", ...SEC } });
    return withSec(await (isLink ? link : capture)(r));
  }
  // Copie d'une photo de magasin, que la page range ensuite dans noel_photos (corps : jeton et adresse, quelques Ko)
  if (p === "/functions/v1/noel-image") {
    const r = req.method === "POST" ? await capped(req, 16_000) : req;
    if (!r) return new Response(JSON.stringify({ error: "big" }), { status: 413, headers: { "Content-Type": "application/json", ...SEC } });
    return withSec(await image(r));
  }
  // Musique de la liste : recherche YouTube (API officielle, clé YOUTUBE_API_KEY) ; GET : la page demande seulement si elle est en marche
  if (p === "/functions/v1/noel-music") {
    const r = req.method === "POST" ? await capped(req, 2_000) : req;
    if (!r) return new Response(JSON.stringify({ error: "big" }), { status: 413, headers: { "Content-Type": "application/json", ...SEC } });
    return withSec(await music(r));
  }
  // GIF de « Mon merci » : recherche Giphy (clé GIPHY_API_KEY) et téléchargement du GIF choisi par le serveur ; GET : la page demande seulement si c'est en marche
  if (p === "/functions/v1/noel-gif") {
    const r = req.method === "POST" ? await capped(req, 2_000) : req;
    if (!r) return new Response(JSON.stringify({ error: "big" }), { status: 413, headers: { "Content-Type": "application/json", ...SEC } });
    return withSec(await gifs(r));
  }
  // Sons de « Mon merci » : recherche et téléchargement par le serveur (myinstants.com) ; la page ne contacte jamais ce site
  if (p === "/functions/v1/noel-sound") {
    const r = req.method === "POST" ? await capped(req, 2_000) : req;
    if (!r) return new Response(JSON.stringify({ error: "big" }), { status: 413, headers: { "Content-Type": "application/json", ...SEC } });
    return withSec(await sounds(r));
  }
  // Diagnostics (échecs de la musique, des GIF et des mercis signalés par la page : type fixe, code court, aucune donnée de liste)
  if (p === "/functions/v1/noel-diag") {
    const r = req.method === "POST" ? await capped(req, 1_000) : req;
    if (!r) return new Response(JSON.stringify({ error: "big" }), { status: 413, headers: { "Content-Type": "application/json", ...SEC } });
    return withSec(await diag(r));
  }
  // Colis lus dans la boîte mail (server/mail.ts) : connexion Gmail ou IMAP, e-mail collé, retour de Google (GET …/google)
  if (p === "/functions/v1/noel-mail" || p === "/functions/v1/noel-mail/google") {
    const r = req.method === "POST" ? await capped(req, 40_000) : req;
    if (!r) return new Response(JSON.stringify({ error: "big" }), { status: 413, headers: { "Content-Type": "application/json", ...SEC } });
    return withSec(await mail(r));
  }
  // Suivi de colis automatique : la page demande seulement s'il est en marche (clé 17TRACK posée)
  if (p === "/functions/v1/noel-track") return withSec(new Response(JSON.stringify({ on: trackOn() }), { headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } }));
  // La tâche planifiée Coolify « price-refresh » appelle encore cette adresse : on répond sans rien faire.
  if (p === "/functions/v1/noel-refresh") return text("désactivé", 200);
  if (p.startsWith("/functions/")) return text("Introuvable", 404);

  if (req.method !== "GET" && req.method !== "HEAD") return text("Méthode non autorisée", 405);
  const photo = p.match(/^\/photo\/([a-f0-9]{24})\.jpg$/);
  if (photo) return servePhoto(photo[1]);
  const thanks = p.match(/^\/merci\/([a-f0-9]{24})$/);
  if (thanks) return serveThanks(thanks[1]);
  const denied = await devAccessDenied(req);
  if (denied) return denied;
  return serveStatic(req, p);
});

// --- Serveur interne (loopback seulement) ----------------------------------
Deno.serve({ port: INTERNAL_PORT, hostname: "127.0.0.1" }, (req, info) => {
  if (!new URL(req.url).pathname.startsWith("/rest/v1/")) return text("Introuvable", 404);
  return relay(req, info, false);
});

// --- Notifications (server/push.ts) : toutes les 10 minutes, de 9 h à 21 h, si les clés VAPID sont posées -----
startPush(POSTGREST, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
// --- Suivi de colis (server/track.ts) : toutes les 15 minutes, de 9 h à 21 h, si la clé 17TRACK est posée -----
startTrack(POSTGREST, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
// --- Colis lus dans la boîte mail (server/mail.ts) : toutes les 10 minutes, de 7 h à 23 h, si MAIL_KEY et GEMINI_API_KEY sont posées -----
startMail();
