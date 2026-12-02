// Copie locale d'une photo de magasin (2 décembre 2026, demande de Dorian) : les boutiques changent ou effacent leurs images au bout de
// quelques mois, et les listes restent ouvertes toute l'année (« Déjà reçus »). À l'enregistrement d'un cadeau, la page envoie ici
// l'adresse https de la photo ; notre serveur la télécharge (protégé contre les adresses internes, comme noel-link) et la renvoie telle
// quelle à la page, qui la réduit (shrink) et la range dans noel_photos (noel_photo_add, 40 par heure). Rien n'est gardé ici.
// Réservé aux membres connectés, 40 par heure et par membre (en mémoire) : ce n'est pas un relais ouvert.
// Images seulement (JPEG, PNG, WebP, AVIF, GIF ; jamais SVG), 6 Mo au plus, 10 s au plus. Un refus du site (403, 429…) n'est pas contourné.
import { assertPublic } from "../shared/net.ts";
import { memberOf } from "./index.ts";

const UA = "Mozilla/5.0 (compatible; NoelFamille/1.0; +https://noel.dorianlab.fr)";
export const IMAGE_TYPES = /^image\/(jpeg|png|webp|avif|gif)$/i;
export const MAX_IMAGE = 6_000_000;

const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json" } });

const copies = new Map<number, number[]>();
export function tooManyCopies(id: number, now = Date.now()): boolean {
  const recent = (copies.get(id) ?? []).filter((t) => now - t < 3600_000);
  if (recent.length >= 40) return true;
  recent.push(now);
  copies.set(id, recent);
  return false;
}

// Télécharge l'image (redirections suivies à la main, chaque étape contrôlée). null si ce n'est pas une image publique lisible.
export async function fetchImage(raw: string, timeoutMs = 10_000): Promise<{ type: string; bytes: Uint8Array<ArrayBuffer> } | null> {
  try {
    let url = new URL(raw);
    const signal = AbortSignal.timeout(timeoutMs);
    for (let hop = 0; hop < 4; hop++) {
      await assertPublic(url);
      const r = await fetch(url, { redirect: "manual", signal, headers: { "User-Agent": UA, "Accept": "image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8" } });
      const loc = r.headers.get("location");
      if (r.status >= 300 && r.status < 400 && loc) { await r.body?.cancel(); url = new URL(loc, url); continue; }
      const type = (r.headers.get("content-type") || "").split(";")[0].trim().toLowerCase();
      if (r.status !== 200 || !IMAGE_TYPES.test(type) || Number(r.headers.get("content-length") || 0) > MAX_IMAGE || !r.body) {
        await r.body?.cancel();
        return null;
      }
      const reader = r.body.getReader(), parts: Uint8Array[] = [];
      let n = 0;
      for (;;) {
        const { done, value } = await reader.read();
        if (done) break;
        n += value.byteLength;
        if (n > MAX_IMAGE) { await reader.cancel().catch(() => {}); return null; }
        parts.push(value);
      }
      if (n < 100) return null;
      const bytes = new Uint8Array(new ArrayBuffer(n));
      let o = 0;
      for (const p of parts) { bytes.set(p, o); o += p.byteLength; }
      return { type, bytes };
    }
  } catch (_) { /* adresse refusée, injoignable ou trop lente */ }
  return null;
}

export async function handler(req: Request): Promise<Response> {
  if (req.method !== "POST") return json({ error: "méthode" }, 405);
  let body: { token?: string; url?: string };
  try { body = await req.json(); } catch (_) { return json({ error: "invalid" }, 400); }
  const token = String(body?.token ?? ""), link = String(body?.url ?? "").trim();
  if (!token || token.length > 100 || !/^https:\/\//i.test(link) || link.length > 2000) return json({ error: "invalid" }, 400);
  const id = await memberOf(token);
  if (id == null) return json({ error: "session" }, 403);
  if (tooManyCopies(id)) return json({ error: "throttled" }, 429);
  const img = await fetchImage(link);
  if (!img) return json({ error: "unreadable" }, 422);
  // Jamais affichée comme une page : type d'image vérifié, nosniff (SEC du serveur), aucune exécution possible
  return new Response(img.bytes, {
    headers: { "Content-Type": img.type, "Cache-Control": "no-store", "Content-Security-Policy": "default-src 'none'; sandbox", "Content-Disposition": "attachment" },
  });
}
