// Notifications sur le téléphone (Web Push). Toutes les 10 minutes, de 9 h à 21 h (heure de Paris), le serveur demande à la base ce
// qu'il faut annoncer (noel_push_due, clé de service : elle note aussi ce qui est annoncé) et l'envoie à chaque appareil abonné.
// Ce que la base annonce, et pourquoi rien ne parle jamais de sa propre liste (règle 1) : migrations 2026-12-18-noel-notifications
// (nouvelles idées, anniversaires) et 2026-12-24-noel-simple (un cadeau que j'offre a changé, rappel avant Noël).
// Clés VAPID dans Coolify (posées par Dorian, jamais dans le dépôt) : VAPID_PUBLIC_KEY (aussi injectée dans la page), VAPID_PRIVATE_KEY.
// Sans elles : rien ne tourne, et la page ne propose pas les notifications.
import webpush from "npm:web-push@3.6.7";

export const VAPID_PUBLIC = /^[A-Za-z0-9_-]{80,100}$/.test(Deno.env.get("VAPID_PUBLIC_KEY") ?? "") ? Deno.env.get("VAPID_PUBLIC_KEY")! : "";
const VAPID_PRIVATE = Deno.env.get("VAPID_PRIVATE_KEY") ?? "";
const SUBJECT = Deno.env.get("VAPID_SUBJECT") || "https://noel.dorianlab.fr";
const EVERY = 10 * 60_000;

export type Item = { endpoint: string; p256dh: string; auth: string; title: string; body: string; url: string; tag: string };

// Heure de Paris : on ne réveille personne la nuit
export function parisHour(d = new Date()): number {
  const h = new Intl.DateTimeFormat("en-GB", { timeZone: "Europe/Paris", hour: "numeric", hourCycle: "h23" }).formatToParts(d).find((p) => p.type === "hour");
  return Number(h?.value ?? 0);
}
export const awake = (d = new Date()) => { const h = parisHour(d); return h >= 9 && h < 21; };

// Un envoi : 201 = remis ; 404 / 410 = appareil disparu (désabonné) ; le reste = échec compté
export async function sendOne(it: Item, send: typeof fetch = fetch): Promise<"ok" | "gone" | "fail"> {
  try {
    const req = webpush.generateRequestDetails(
      { endpoint: it.endpoint, keys: { p256dh: it.p256dh, auth: it.auth } },
      JSON.stringify({ title: it.title, body: it.body, url: it.url, tag: it.tag }),
      { vapidDetails: { subject: SUBJECT, publicKey: VAPID_PUBLIC, privateKey: VAPID_PRIVATE }, TTL: 12 * 3600, contentEncoding: "aes128gcm" },
    );
    const r = await send(req.endpoint, { method: "POST", headers: req.headers as Record<string, string>, body: req.body, signal: AbortSignal.timeout(10_000) });
    await r.body?.cancel();
    return r.ok ? "ok" : r.status === 404 || r.status === 410 ? "gone" : "fail";
  } catch (_) {
    return "fail";
  }
}

export function startPush(postgrest: string, serviceKey: string) {
  if (!VAPID_PUBLIC || !VAPID_PRIVATE || !serviceKey) { console.log("notifications : clés VAPID absentes, désactivées"); return; }
  const rpc = async (fn: string, body: unknown) => {
    const r = await fetch(postgrest + "/rpc/" + fn, {
      method: "POST", body: JSON.stringify(body), signal: AbortSignal.timeout(15_000),
      headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" },
    });
    if (!r.ok) throw new Error(fn + " " + r.status);
    return r.status === 204 ? null : await r.json();
  };
  let running = false;
  const run = async () => {
    if (running || !awake()) return;
    running = true;
    try {
      const due = await rpc("noel_push_due", {});
      const items: Item[] = Array.isArray(due?.items) ? due.items : [];
      for (const it of items) {
        const res = await sendOne(it);
        await rpc("noel_push_result", { p_endpoint: it.endpoint, p_ok: res === "ok", p_gone: res === "gone" }).catch(() => {});
      }
      if (items.length) console.log(`notifications : ${items.length} envoi(s)`);
    } catch (e) {
      console.log("notifications : " + (e instanceof Error ? e.message : "erreur"));
    } finally {
      running = false;
    }
  };
  setTimeout(run, 60_000);
  setInterval(run, EVERY);
}
