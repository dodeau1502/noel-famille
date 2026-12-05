// Suivi de colis automatique (migration 2027-01-02-noel-suivi). Toutes les 15 minutes, de 9 h à 21 h (heure de Paris), le serveur demande
// à la base les numéros à relire (noel_track_due, clé de service), les annonce à 17TRACK (/register, une fois par numéro : c'est ce que
// compte l'offre gratuite), relit leur état (/gettrackinfo) et l'écrit (noel_track_result). Quand un colis part en livraison, arrive en
// point relais, est livré ou a un souci, noel_track_result renvoie les appareils de celui qui offre : notification (server/push.ts).
// Clé dans Coolify, posée par Dorian (jamais dans le dépôt) : TRACK17_API_KEY. Sans elle : rien ne tourne, la page garde le lien de suivi.
// 17TRACK : API v2.4, en-tête « 17token », 40 numéros par demande au plus, 3 demandes par seconde au plus.
import { awake, sendOne, VAPID_PUBLIC, type Item } from "./push.ts";

const API = "https://api.17track.net/track/v2.4";
const EVERY = 15 * 60_000;
export const TRACK_KEY = Deno.env.get("TRACK17_API_KEY") ?? "";
export const trackOn = () => !!TRACK_KEY;

const STATUSES = new Set(["NotFound", "InfoReceived", "InTransit", "Expired", "AvailableForPickup", "OutForDelivery", "DeliveryFailure", "Delivered", "Exception"]);
export type Due = { gift: number; member: number; number: string; registered: boolean };
export type Read = { status: string | null; event: string | null; place: string | null; at: string | null };

// Une réponse de /gettrackinfo (data.accepted[i].track_info) → ce qu'on garde
export function readInfo(info: unknown): Read {
  const ti = (info && typeof info === "object" ? info : {}) as Record<string, any>;
  const st = ti.latest_status?.status, ev = ti.latest_event && typeof ti.latest_event === "object" ? ti.latest_event : {};
  const txt = (v: unknown, n: number) => typeof v === "string" && v.trim() ? v.trim().slice(0, n) : null;
  const tr = ev.description_translation && typeof ev.description_translation === "object" ? ev.description_translation.description : null;
  const at = typeof ev.time_utc === "string" && !isNaN(Date.parse(ev.time_utc)) ? new Date(ev.time_utc).toISOString()
    : typeof ev.time_iso === "string" && !isNaN(Date.parse(ev.time_iso)) ? new Date(ev.time_iso).toISOString() : null;
  return { status: STATUSES.has(st) ? st : null, event: txt(tr, 300) ?? txt(ev.description, 300), place: txt(ev.location, 120), at };
}

const chunks = <T>(a: T[], n: number) => Array.from({ length: Math.ceil(a.length / n) }, (_, i) => a.slice(i * n, i * n + n));
const pause = (ms: number) => new Promise((r) => setTimeout(r, ms));

// Un tour complet. rpc = appel à la base (clé de service) ; send = fetch (remplacé dans les essais) ; push = envoi des notifications.
export async function trackRound(rpc: (fn: string, body: unknown) => Promise<any>, key: string, send: typeof fetch = fetch,
                                 push: (it: Item) => Promise<"ok" | "gone" | "fail"> = sendOne, wait = 400) {
  const due = await rpc("noel_track_due", {});
  const items: Due[] = Array.isArray(due?.items) ? due.items.filter((x: Due) => x && typeof x.number === "string") : [];
  if (!items.length) return { checked: 0, pushed: 0 };
  const call = async (path: string, body: unknown) => {
    const r = await send(API + path, { method: "POST", body: JSON.stringify(body), signal: AbortSignal.timeout(20_000),
      headers: { "17token": key, "Content-Type": "application/json", "User-Agent": "NoelFamille/1.0" } });
    if (!r.ok) throw new Error("17TRACK " + path + " " + r.status);
    const d = await r.json();
    if (d?.code !== 0) throw new Error("17TRACK " + path + " code " + d?.code);
    await pause(wait);
    return d.data ?? {};
  };
  const byNum = new Map<string, Due[]>();
  for (const it of items) byNum.set(it.number, [...(byNum.get(it.number) ?? []), it]);
  const results = new Map<string, { registered: boolean; read: Read }>();
  // 1. Annoncer les nouveaux numéros (« déjà annoncé » compte comme annoncé ; format refusé = numéro invalide, on arrête de le relire)
  const fresh = [...new Set(items.filter((x) => !x.registered).map((x) => x.number))];
  const known = new Set(items.filter((x) => x.registered).map((x) => x.number));
  for (const part of chunks(fresh, 40)) {
    const d = await call("/register", part.map((number) => ({ number, auto_detection: true })));
    for (const a of d.accepted ?? []) if (typeof a?.number === "string") known.add(a.number);
    for (const j of d.rejected ?? []) {
      const code = j?.error?.code;
      if (code === -18019901) known.add(j.number);
      else if (code === -18010012) results.set(j.number, { registered: false, read: { status: "Invalid", event: null, place: null, at: null } });
      else if (code === -18019908) throw new Error("17TRACK : plus de crédit (quota)");
    }
  }
  // 2. Relire l'état
  for (const part of chunks([...known], 40)) {
    const d = await call("/gettrackinfo", part.map((number) => ({ number })));
    for (const a of d.accepted ?? []) if (typeof a?.number === "string") results.set(a.number, { registered: true, read: readInfo(a.track_info) });
    // Pas annoncé chez eux (supprimé de leur côté) : on l'annoncera au prochain tour
    for (const j of d.rejected ?? []) if (j?.error?.code === -18019902) results.set(j.number, { registered: false, read: { status: null, event: null, place: null, at: null } });
  }
  // 3. Écrire, et prévenir celui qui offre si besoin
  let checked = 0, pushed = 0;
  for (const [number, res] of results) {
    for (const it of byNum.get(number) ?? []) {
      const out = await rpc("noel_track_result", { p_gift: it.gift, p_member: it.member, p_number: number, p_registered: res.registered,
        p_status: res.read.status, p_event: res.read.event, p_place: res.read.place, p_at: res.read.at });
      checked++;
      for (const p of Array.isArray(out?.items) ? out.items as Item[] : []) {
        const r = await push(p);
        if (r === "ok") pushed++;
        await rpc("noel_push_result", { p_endpoint: p.endpoint, p_ok: r === "ok", p_gone: r === "gone" }).catch(() => {});
      }
    }
  }
  return { checked, pushed };
}

export function startTrack(postgrest: string, serviceKey: string) {
  if (!TRACK_KEY || !serviceKey) { console.log("suivi de colis : clé TRACK17_API_KEY absente, désactivé"); return; }
  const rpc = async (fn: string, body: unknown) => {
    const r = await fetch(postgrest + "/rpc/" + fn, {
      method: "POST", body: JSON.stringify(body), signal: AbortSignal.timeout(15_000),
      headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" },
    });
    if (!r.ok) throw new Error(fn + " " + r.status);
    return r.status === 204 ? null : await r.json();
  };
  // Sans clés VAPID, l'état est relu quand même ; seules les notifications manquent
  const push = VAPID_PUBLIC ? sendOne : () => Promise.resolve("fail" as const);
  let running = false;
  const run = async () => {
    if (running || !awake()) return;
    running = true;
    try {
      const r = await trackRound(rpc, TRACK_KEY, fetch, push);
      if (r.checked) console.log(`suivi de colis : ${r.checked} relu(s), ${r.pushed} notification(s)`);
    } catch (e) {
      console.log("suivi de colis : " + (e instanceof Error ? e.message : "erreur"));
    } finally {
      running = false;
    }
  };
  setTimeout(run, 90_000);
  setInterval(run, EVERY);
}
