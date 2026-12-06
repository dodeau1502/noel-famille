// Recherche de musique sur YouTube pour « Musique de ma liste » (6 décembre 2026, demande de Dorian : « n'importe quoi depuis YouTube »).
// API officielle YouTube Data v3 (search.list), clé YOUTUBE_API_KEY posée dans Coolify par Dorian : sans elle, la recherche est éteinte
// (GET /functions/v1/noel-music répond {"on":false}) et la page ne propose que « coller un lien ». Aucun contournement, aucune lecture
// des pages YouTube : seulement l'API, vidéos « intégrables » seulement (videoEmbeddable) pour qu'elles se lisent sur notre site.
// Réservé aux membres connectés : 30 recherches par heure et par membre, 90 par jour pour tout le site (le quota gratuit de Google est de
// 10 000 unités par jour et une recherche en coûte 100), résultats gardés 24 h en mémoire (même recherche = pas de nouveau coût).
import { memberOf } from "../supabase/functions/noel-link/index.ts";

const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });

export const musicOn = () => !!Deno.env.get("YOUTUBE_API_KEY");

const perMember = new Map<number, number[]>();
export function tooManySearches(id: number, now = Date.now()): boolean {
  const recent = (perMember.get(id) ?? []).filter((t) => now - t < 3600_000);
  if (recent.length >= 30) return true;
  recent.push(now);
  perMember.set(id, recent);
  return false;
}
let day: number[] = [];
export const DAY_MAX = 90;
export function dayFull(now = Date.now()): boolean {
  day = day.filter((t) => now - t < 86_400_000);
  return day.length >= DAY_MAX;
}
const cache = new Map<string, { at: number; items: Item[] }>();

export type Item = { id: string; title: string; channel: string; thumb: string };
const ENT: Record<string, string> = { "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"', "&#39;": "'", "&apos;": "'" };
export const unescapeHtml = (s: string) => s.replace(/&(amp|lt|gt|quot|apos|#39);/g, (m) => ENT[m] ?? m);

// Ce que renvoie search.list, réduit à ce que la page affiche (le reste est ignoré) : identifiant à 11 caractères, titres sans balises
export function toItems(data: unknown): Item[] {
  const raw = (data as { items?: unknown[] })?.items;
  if (!Array.isArray(raw)) return [];
  const out: Item[] = [];
  for (const it of raw as Array<{ id?: { videoId?: unknown }; snippet?: { title?: unknown; channelTitle?: unknown; thumbnails?: { default?: { url?: unknown }; medium?: { url?: unknown } } } }>) {
    const id = it?.id?.videoId;
    if (typeof id !== "string" || !/^[A-Za-z0-9_-]{11}$/.test(id)) continue;
    const t = it.snippet?.thumbnails?.medium?.url ?? it.snippet?.thumbnails?.default?.url;
    out.push({
      id,
      title: unescapeHtml(String(it.snippet?.title ?? "")).slice(0, 100),
      channel: unescapeHtml(String(it.snippet?.channelTitle ?? "")).slice(0, 60),
      thumb: typeof t === "string" && t.startsWith("https://i.ytimg.com/") ? t : "",
    });
  }
  return out.slice(0, 8);
}

export async function handler(req: Request): Promise<Response> {
  if (req.method === "GET") return json({ on: musicOn() });
  if (req.method !== "POST") return json({ error: "méthode" }, 405);
  const key = Deno.env.get("YOUTUBE_API_KEY");
  if (!key) return json({ error: "off" }, 503);
  let body: { token?: string; q?: string };
  try { body = await req.json(); } catch (_) { return json({ error: "invalid" }, 400); }
  const token = String(body?.token ?? ""), q = String(body?.q ?? "").replace(/\s+/g, " ").trim();
  if (!token || token.length > 100 || q.length < 2 || q.length > 80 || /[\u0000-\u001f]/.test(q)) return json({ error: "invalid" }, 400);
  const me = await memberOf(token);
  if (me == null) return json({ error: "session" }, 403);
  if (tooManySearches(me)) return json({ error: "throttled" }, 429);
  const ck = q.toLowerCase(), hit = cache.get(ck);
  if (hit && Date.now() - hit.at < 86_400_000) return json({ items: hit.items });
  if (dayFull()) return json({ error: "busy" }, 429);
  day.push(Date.now());
  try {
    const u = new URL("https://www.googleapis.com/youtube/v3/search");
    u.search = new URLSearchParams({ part: "snippet", type: "video", videoEmbeddable: "true", videoSyndicated: "true", safeSearch: "moderate",
      maxResults: "8", q, key }).toString();
    const r = await fetch(u, { signal: AbortSignal.timeout(8000) });
    if (!r.ok) { await r.body?.cancel(); return json({ error: r.status === 403 || r.status === 429 ? "busy" : "unreadable" }, 502); }
    const items = toItems(await r.json());
    if (cache.size > 200) cache.delete(cache.keys().next().value!);
    cache.set(ck, { at: Date.now(), items });
    return json({ items });
  } catch (_) {
    return json({ error: "unreadable" }, 502);
  }
}
