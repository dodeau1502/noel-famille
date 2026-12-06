// Recherche de GIF pour « Mon merci » (6 décembre 2026, demande de Dorian : choisir un GIF DEPUIS le site, sans passer par la galerie).
// API officielle Giphy (clé GIPHY_API_KEY posée dans Coolify par Dorian) : sans elle, la recherche est éteinte (GET renvoie {"on":false})
// et la page ne propose que la galerie du téléphone. Contenu « g » seulement. La page n'envoie JAMAIS d'adresse : elle envoie l'identifiant
// d'un résultat de la recherche ; c'est le serveur qui télécharge le GIF (chez media*.giphy.com seulement, GIF8, 700 Ko au plus) et le renvoie.
// Réservé aux membres connectés. La clé bêta de Giphy est limitée à 100 appels par heure pour tout le site : plafonds en conséquence.
import { memberOf } from "../supabase/functions/noel-link/index.ts";

const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
export const gifsOn = () => !!Deno.env.get("GIPHY_API_KEY");
export const GIF_MAX = 700_000;

const perMember = new Map<number, number[]>();
export function tooMany(id: number, max = 30, now = Date.now()): boolean {
  const recent = (perMember.get(id) ?? []).filter((t) => now - t < 3600_000);
  if (recent.length >= max) return true;
  recent.push(now);
  perMember.set(id, recent);
  return false;
}
let hour: number[] = [];
export const HOUR_MAX = 80;
export function hourFull(now = Date.now()): boolean {
  hour = hour.filter((t) => now - t < 3600_000);
  if (hour.length >= HOUR_MAX) return true;
  hour.push(now);
  return false;
}

export type Item = { id: string; title: string; thumb: string };
const HOST = /^https:\/\/media\d*\.giphy\.com\//;
const BEST = ["downsized", "fixed_height", "fixed_width", "downsized_small", "fixed_width_small"];
type Rend = { url?: unknown; size?: unknown };
const picks = new Map<string, { at: number; url: string }>();   // identifiant du résultat → adresse du GIF à télécharger (jamais donnée par la page)

// Ce que renvoie /v1/gifs/search, réduit à ce que la page affiche ; le GIF gardé est le plus grand qui tient sous la limite
export function toItems(data: unknown, now = Date.now()): Item[] {
  const raw = (data as { data?: unknown[] })?.data;
  if (!Array.isArray(raw)) return [];
  const out: Item[] = [];
  for (const it of raw as Array<{ id?: unknown; title?: unknown; images?: Record<string, Rend> }>) {
    const id = it?.id;
    if (typeof id !== "string" || !/^[A-Za-z0-9]{5,30}$/.test(id) || !it.images) continue;
    const ok = (n: string) => {
      const r = it.images![n];
      return r && typeof r.url === "string" && HOST.test(r.url) && Number(r.size) > 500 && Number(r.size) <= GIF_MAX - 10_000 ? r.url : "";
    };
    const url = BEST.map(ok).find((u) => u), th = ok("fixed_width_small") || url;
    if (!url || !th) continue;
    picks.set(id, { at: now, url });
    out.push({ id, title: String(it.title ?? "").replace(/[\u0000-\u001f]/g, " ").slice(0, 80), thumb: th });
  }
  if (picks.size > 500) for (const k of picks.keys()) { picks.delete(k); if (picks.size <= 400) break; }
  return out.slice(0, 12);
}

const cache = new Map<string, { at: number; items: Item[] }>();

export async function handler(req: Request): Promise<Response> {
  if (req.method === "GET") return json({ on: gifsOn() });
  if (req.method !== "POST") return json({ error: "méthode" }, 405);
  const key = Deno.env.get("GIPHY_API_KEY");
  if (!key) return json({ error: "off" }, 503);
  let body: { token?: string; q?: string; pick?: string };
  try { body = await req.json(); } catch (_) { return json({ error: "invalid" }, 400); }
  const token = String(body?.token ?? "");
  if (!token || token.length > 100) return json({ error: "invalid" }, 400);
  const me = await memberOf(token);
  if (me == null) return json({ error: "session" }, 403);
  // Choix d'un résultat : le serveur télécharge lui-même le GIF
  if (body.pick != null) {
    const id = String(body.pick), p = picks.get(id);
    if (!/^[A-Za-z0-9]{5,30}$/.test(id) || !p || Date.now() - p.at > 3600_000 || !HOST.test(p.url)) return json({ error: "gone" }, 404);
    if (tooMany(me, 20)) return json({ error: "throttled" }, 429);
    try {
      const r = await fetch(p.url, { redirect: "error", signal: AbortSignal.timeout(10_000) });
      if (!r.ok) { await r.body?.cancel(); return json({ error: "unreadable" }, 502); }
      const b = new Uint8Array(await r.arrayBuffer());
      if (b.length < 500 || b.length > GIF_MAX || String.fromCharCode(...b.slice(0, 4)) !== "GIF8") return json({ error: "unreadable" }, 502);
      return new Response(b, { headers: { "Content-Type": "image/gif", "Cache-Control": "no-store" } });
    } catch (_) { return json({ error: "unreadable" }, 502); }
  }
  const q = String(body?.q ?? "").replace(/\s+/g, " ").trim();
  if (q.length < 2 || q.length > 60 || /[\u0000-\u001f]/.test(q)) return json({ error: "invalid" }, 400);
  if (tooMany(me, 30)) return json({ error: "throttled" }, 429);
  const ck = q.toLowerCase(), hit = cache.get(ck);
  if (hit && Date.now() - hit.at < 3600_000) { for (const i of hit.items) if (picks.has(i.id)) picks.get(i.id)!.at = Date.now(); return json({ items: hit.items }); }
  if (hourFull()) return json({ error: "busy" }, 429);
  try {
    const u = new URL("https://api.giphy.com/v1/gifs/search");
    u.search = new URLSearchParams({ api_key: key, q, limit: "24", rating: "g", lang: "fr", bundle: "messaging_non_clips" }).toString();
    const r = await fetch(u, { signal: AbortSignal.timeout(8000) });
    if (!r.ok) { await r.body?.cancel(); return json({ error: r.status === 403 || r.status === 429 ? "busy" : "unreadable" }, 502); }
    const items = toItems(await r.json());
    if (cache.size > 100) cache.delete(cache.keys().next().value!);
    cache.set(ck, { at: Date.now(), items });
    return json({ items });
  } catch (_) {
    return json({ error: "unreadable" }, 502);
  }
}
