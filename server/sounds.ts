// Sons pour « Mon merci » (7 décembre 2026, demande de Dorian : de vrais effets sonores, comme sur les sites de boutons à sons).
// Source : myinstants.com. PAS d'API officielle : on lit sa page de recherche publique (robots.txt ne l'interdit pas), avec un en-tête honnête.
// S'il refuse (403, 429, mur anti-robots), on n'insiste pas et on ne contourne pas. La page ne contacte jamais ce site et n'envoie JAMAIS
// d'adresse : elle envoie le nom d'un résultat de la recherche ; le serveur télécharge le MP3 (ce site seulement, 1,5 Mo au plus).
// Réservé aux membres connectés. Les sons sont ajoutés par des internautes : usage privé en famille.
import { memberOf } from "../supabase/functions/noel-link/index.ts";

const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
const SITE = "https://www.myinstants.com";
const UA = "NoelFamille/1.0 (+https://noel.dorianlab.fr)";
export const SOUND_MAX = 1_500_000;
const NAME = /^[^\/\\?#'"<>\s]{1,150}\.mp3$/i;

const perMember = new Map<string, number[]>();
export function tooMany(key: string, max: number, now = Date.now()): boolean {
  const recent = (perMember.get(key) ?? []).filter((t) => now - t < 3600_000);
  if (recent.length >= max) return true;
  recent.push(now);
  perMember.set(key, recent);
  return false;
}

const ENT: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " " };
const text = (s: string) =>
  s.replace(/&(#x?[0-9a-f]+|[a-z]+);/gi, (m, e: string) => {
    if (e[0] !== "#") return ENT[e.toLowerCase()] ?? m;
    const n = e[1] === "x" || e[1] === "X" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
    return n > 31 && n < 0x110000 ? String.fromCodePoint(n) : " ";
  }).replace(/\s+/g, " ").trim().slice(0, 60);

export type Item = { id: string; title: string };
const picks = new Map<string, number>();   // noms rendus par une recherche récente : les seuls qu'on accepte de télécharger

// La page de résultats, réduite à (nom du fichier, titre)
export function toItems(html: string, now = Date.now()): Item[] {
  const out: Item[] = [], seen = new Set<string>();
  const re = /play\('\/media\/sounds\/([^']+)'[\s\S]{0,600}?class="instant-link[^"]*"[^>]*>([^<]*)<\/a>/g;
  for (const m of html.matchAll(re)) {
    const id = m[1], title = text(m[2]);
    if (!NAME.test(id) || id.includes("..") || !title || seen.has(id)) continue;
    seen.add(id);
    picks.set(id, now);
    out.push({ id, title });
    if (out.length >= 24) break;
  }
  if (picks.size > 2000) for (const k of picks.keys()) { picks.delete(k); if (picks.size <= 1500) break; }
  return out;
}

const isMp3 = (b: Uint8Array) => (b[0] === 0x49 && b[1] === 0x44 && b[2] === 0x33) || (b[0] === 0xff && (b[1] & 0xe0) === 0xe0);

const cache = new Map<string, { at: number; items: Item[] }>();

export async function handler(req: Request): Promise<Response> {
  if (req.method === "GET") return json({ on: true });
  if (req.method !== "POST") return json({ error: "méthode" }, 405);
  let body: { token?: string; q?: string; pick?: string };
  try { body = await req.json(); } catch (_) { return json({ error: "invalid" }, 400); }
  const token = String(body?.token ?? "");
  if (!token || token.length > 100) return json({ error: "invalid" }, 400);
  const me = await memberOf(token);
  if (me == null) return json({ error: "session" }, 403);
  if (body.pick != null) {
    const id = String(body.pick), at = picks.get(id);
    if (!NAME.test(id) || id.includes("..") || !at || Date.now() - at > 6 * 3600_000) return json({ error: "gone" }, 404);
    if (tooMany("p" + me, 80)) return json({ error: "throttled" }, 429);
    try {
      const r = await fetch(`${SITE}/media/sounds/${encodeURI(id)}`, { redirect: "error", headers: { "User-Agent": UA }, signal: AbortSignal.timeout(10_000) });
      if (!r.ok || Number(r.headers.get("content-length") ?? 0) > SOUND_MAX) { await r.body?.cancel(); return json({ error: "unreadable" }, 502); }
      const b = new Uint8Array(await r.arrayBuffer());
      if (b.length < 500 || b.length > SOUND_MAX || !isMp3(b)) return json({ error: "unreadable" }, 502);
      return new Response(b, { headers: { "Content-Type": "audio/mpeg", "Cache-Control": "no-store" } });
    } catch (_) { return json({ error: "unreadable" }, 502); }
  }
  // q vide : les sons du moment en France
  const q = String(body?.q ?? "").replace(/\s+/g, " ").trim();
  if (q.length === 1 || q.length > 60 || /[\u0000-\u001f]/.test(q)) return json({ error: "invalid" }, 400);
  const ck = q.toLowerCase(), hit = cache.get(ck);
  if (hit && Date.now() - hit.at < 3600_000) { for (const i of hit.items) picks.set(i.id, Date.now()); return json({ items: hit.items }); }
  if (tooMany("s" + me, 40)) return json({ error: "throttled" }, 429);
  if (tooMany("site", 300)) return json({ error: "busy" }, 429);
  try {
    const url = q ? `${SITE}/en/search/?name=${encodeURIComponent(q)}` : `${SITE}/en/index/fr/`;
    const r = await fetch(url, { headers: { "User-Agent": UA }, signal: AbortSignal.timeout(8000) });
    if (r.status === 404 && q) { await r.body?.cancel(); return json({ items: [] }); }   // ce site répond 404 quand la recherche ne trouve rien
    if (!r.ok || (r.url && !r.url.startsWith(SITE + "/"))) { await r.body?.cancel(); return json({ error: r.status === 403 || r.status === 429 ? "busy" : "unreadable" }, 502); }
    const items = toItems((await r.text()).slice(0, 600_000));
    if (cache.size > 100) cache.delete(cache.keys().next().value!);
    if (items.length) cache.set(ck, { at: Date.now(), items });
    return json({ items });
  } catch (_) {
    return json({ error: "unreadable" }, 502);
  }
}
