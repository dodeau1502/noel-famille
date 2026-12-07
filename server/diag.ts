// Récolte de diagnostics (6 décembre 2026, demande de Dorian : « une récolte de données si nécessaire », pour que la musique, les GIF et les mercis
// marchent à coup sûr). La page signale seulement qu'une chose a échoué (type fixe, code court, navigateur abrégé) : aucun texte libre, aucune
// donnée de liste, rien sur les réservations (règle 1). Membres connectés seulement, 30 signalements par heure et par membre, une ligne de
// journal du serveur chacun (« [diag] … », lisible dans les journaux de Coolify) ; les 200 derniers sont aussi gardés en mémoire (GET /functions/v1/noel-diag
// ne les rend à personne : réservé à un futur écran de l'administrateur).
import { memberOf } from "../supabase/functions/noel-link/index.ts";

const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
export const KINDS = new Set(["music-error", "music-muted", "music-state", "music-blocked", "music-search", "gif-search", "snd-search", "snd-pick", "gif-pick", "gif-img", "thx-save", "thx-audio", "thx-img", "rec-format", "rec-mic"]);
const perMember = new Map<number, number[]>();
export function tooMany(id: number, now = Date.now()): boolean {
  const recent = (perMember.get(id) ?? []).filter((t) => now - t < 3600_000);
  if (recent.length >= 30) return true;
  recent.push(now);
  perMember.set(id, recent);
  return false;
}
export const recent: string[] = [];
// Navigateur abrégé : « iPhone Safari », « Android Chrome »… (jamais l'en-tête complet)
export function shortUa(ua: string): string {
  const os = /iPhone|iPad/.test(ua) ? "iOS" : /Android/.test(ua) ? "Android" : /Mac OS X/.test(ua) ? "Mac" : /Windows/.test(ua) ? "Windows" : "autre";
  const nav = /CriOS|Chrome\//.test(ua) ? "Chrome" : /FxiOS|Firefox\//.test(ua) ? "Firefox" : /Safari\//.test(ua) ? "Safari" : "autre";
  return os + " " + nav;
}
export const cleanInfo = (s: unknown) => String(s ?? "").replace(/[^\p{L}\p{N} _.:/=,+-]/gu, "").slice(0, 120);

export async function handler(req: Request): Promise<Response> {
  if (req.method !== "POST") return json({ error: "méthode" }, 405);
  let b: { token?: string; kind?: string; info?: string };
  try { b = await req.json(); } catch (_) { return json({ error: "invalid" }, 400); }
  const token = String(b?.token ?? ""), kind = String(b?.kind ?? "");
  if (!token || token.length > 100 || !KINDS.has(kind)) return json({ error: "invalid" }, 400);
  const me = await memberOf(token);
  if (me == null) return json({ error: "session" }, 403);
  if (tooMany(me)) return json({ error: "throttled" }, 429);
  const line = `${kind} | membre ${me} | ${shortUa(req.headers.get("user-agent") ?? "")} | ${cleanInfo(b.info)}`;
  console.log("[diag]", line);
  recent.push(new Date().toISOString() + " " + line);
  if (recent.length > 200) recent.shift();
  return json({ ok: true });
}
