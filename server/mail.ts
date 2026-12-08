// Colis lus dans la boîte mail (8 décembre 2026, demande de Dorian ; migration 2027-01-22-noel-colis).
// Deux façons de connecter sa boîte :
// - Gmail : « Se connecter avec Google » (OAuth, droit gmail.readonly seulement). Le serveur garde le jeton de renouvellement, CHIFFRÉ.
//   Appli Google « en production » non vérifiée : avertissement de Google à la connexion, 100 personnes au plus (assez pour la famille).
// - Yahoo, Orange, Free, iCloud… : IMAP avec un MOT DE PASSE D'APPLICATION (jamais le vrai mot de passe), chiffré lui aussi.
//   Serveurs IMAP : liste fermée (mail-read.ts, IMAP_HOSTS) ; la page ne choisit jamais le serveur.
// Toutes les 10 minutes (7 h à 23 h, heure de Paris), le serveur relit les boîtes : seuls les e-mails qui parlent de commande ou de colis
// sont ouverts, lus par Gemini (mail-read.ts), rapprochés des cadeaux que la personne offre, puis rangés (noel_parcel_ingest). Les e-mails
// ne sont jamais gardés ni écrits dans les journaux. Notifications (prêt à retirer, en livraison, livré, souci, « C'est pour quel
// cadeau ? ») à celui qui offre, de 8 h à 22 h.
// Variables Coolify (posées par Dorian, jamais dans le dépôt) : MAIL_KEY (32 octets en base64 : clé de chiffrement), GOOGLE_CLIENT_ID,
// GOOGLE_CLIENT_SECRET (Gmail), GEMINI_API_KEY (déjà posée). Sans MAIL_KEY ou sans GEMINI_API_KEY : rien ne tourne,
// GET /functions/v1/noel-mail répond {"gmail":false,"imap":false}. PUBLIC_ORIGIN facultatif (sinon l'adresse de la requête).
// Page : POST /functions/v1/noel-mail {token, action: "google" | "imap" | "paste" | "sync" | "unlink", …}.
// Retour de Google : GET /functions/v1/noel-mail/google?code=…&state=… → redirige vers /?mail=ok#offre (ou mail=scope, cancel, err).
import { gemini } from "../supabase/functions/noel-capture/index.ts";
import { sendOne, VAPID_PUBLIC, parisHour, type Item } from "./push.ts";
import { type Ctx, type Mail, type Parcel, GMAIL_Q, bodyText, hexHash, imapHost, keyOk, looksRelevant, mailRequest, parseMail, seal, shortlist, unseal, validAddress } from "./mail-read.ts";
import { Buffer } from "node:buffer";

const KEY = Deno.env.get("MAIL_KEY") ?? "";
const CID = Deno.env.get("GOOGLE_CLIENT_ID") ?? "";
const CSECRET = Deno.env.get("GOOGLE_CLIENT_SECRET") ?? "";
const POSTGREST = (Deno.env.get("POSTGREST_URL") ?? "http://postgrest:3000").replace(/\/$/, "");
const SERVICE = () => Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const ANON = () => Deno.env.get("SUPABASE_ANON_KEY") ?? "";
const base = () => keyOk(KEY) && !!Deno.env.get("GEMINI_API_KEY") && !!SERVICE();
export const mailOn = () => ({ gmail: base() && !!CID && !!CSECRET, imap: base(), paste: !!Deno.env.get("GEMINI_API_KEY") });
const SCOPE = "https://www.googleapis.com/auth/gmail.readonly";
const FIRST_DAYS = 45;          // premier passage : les commandes des 45 derniers jours
const PER_ROUND = 40;           // e-mails lus par Gemini par boîte et par passage
const UA = "NoelFamille/1.0";

const json = (o: unknown, status = 200) => new Response(JSON.stringify(o), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
const go = (to: string) => new Response(null, { status: 302, headers: { Location: to, "Cache-Control": "no-store" } });

async function service(fn: string, body: unknown): Promise<any> {
  const r = await fetch(POSTGREST + "/rpc/" + fn, {
    method: "POST", body: JSON.stringify(body), signal: AbortSignal.timeout(20_000),
    headers: { apikey: SERVICE(), Authorization: `Bearer ${SERVICE()}`, "Content-Type": "application/json" },
  });
  if (!r.ok) throw new Error(fn + " " + r.status);
  return r.status === 204 ? null : await r.json();
}
// Comme la page (clé anon + jeton de session) : la base vérifie elle-même à qui c'est
async function asMember(fn: string, body: unknown): Promise<any> {
  const r = await fetch(POSTGREST + "/rpc/" + fn, {
    method: "POST", body: JSON.stringify(body), signal: AbortSignal.timeout(20_000),
    headers: { apikey: ANON(), Authorization: `Bearer ${ANON()}`, "Content-Type": "application/json" },
  });
  return r.ok ? await r.json() : null;
}
async function memberOf(token: string): Promise<number | null> {
  if (!token || token.length > 100) return null;
  const d = await asMember("noel_home", { p_token: token }).catch(() => null);
  return typeof d?.me?.id === "number" ? d.me.id : null;
}

// Limites en mémoire : par membre et par action, sur une heure ; Gemini : MAIL_DAY_MAX lectures par jour pour tout le site (500)
const hits = new Map<string, number[]>();
export function allow(key: string, max: number, windowMs = 3600_000, now = Date.now()): boolean {
  const recent = (hits.get(key) ?? []).filter((t) => now - t < windowMs);
  if (recent.length >= max) { hits.set(key, recent); return false; }
  recent.push(now); hits.set(key, recent);
  return true;
}
let day = "", dayCount = 0;
function geminiBudget(): boolean {
  const d = new Date().toISOString().slice(0, 10);
  if (d !== day) { day = d; dayCount = 0; }
  if (dayCount >= Number(Deno.env.get("MAIL_DAY_MAX") || 500)) return false;
  dayCount++;
  return true;
}

// --- Lire un e-mail → colis --------------------------------------------------------------------------------------------------
export async function readMail(m: Mail, ctx: Ctx, ask: (body: unknown) => Promise<any> = (b) => gemini(b, 30_000, true)): Promise<Parcel | null> {
  const ideas = shortlist(`${m.subject}\n${m.text.slice(0, 4000)}`, ctx.lists);
  const res = await ask(mailRequest(m, ctx.offering, ideas));
  return parseMail(res, m, ctx.offering, ideas, ctx.own);
}

// --- Gmail -------------------------------------------------------------------------------------------------------------------
const states = new Map<string, { member: number; exp: number; origin: string }>();
function originOf(req: Request): string {
  const env = Deno.env.get("PUBLIC_ORIGIN");
  if (env && /^https?:\/\/[a-z0-9.:-]+$/i.test(env)) return env.replace(/\/$/, "");
  const u = new URL(req.url), proto = req.headers.get("x-forwarded-proto") === "https" || !/^(localhost|127\.)/.test(u.hostname) ? "https" : u.protocol.replace(":", "");
  return `${proto}://${req.headers.get("host") ?? u.host}`;
}
export function googleUrl(state: string, redirect: string, hint = ""): string {
  const q = new URLSearchParams({ client_id: CID, redirect_uri: redirect, response_type: "code", scope: SCOPE, access_type: "offline",
    prompt: "consent", include_granted_scopes: "false", state });
  if (hint) q.set("login_hint", hint);
  return "https://accounts.google.com/o/oauth2/v2/auth?" + q;
}
async function googleToken(params: Record<string, string>): Promise<any> {
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST", signal: AbortSignal.timeout(15_000),
    headers: { "Content-Type": "application/x-www-form-urlencoded", "User-Agent": UA },
    body: new URLSearchParams({ client_id: CID, client_secret: CSECRET, ...params }),
  });
  const d = await r.json().catch(() => ({}));
  if (!r.ok) throw Object.assign(new Error("google " + (d?.error ?? r.status)), { revoked: d?.error === "invalid_grant" });
  return d;
}
async function gmailFetch(path: string, access: string): Promise<any> {
  const r = await fetch("https://gmail.googleapis.com/gmail/v1/users/me/" + path, {
    headers: { Authorization: `Bearer ${access}`, "User-Agent": UA }, signal: AbortSignal.timeout(20_000),
  });
  if (r.status === 401 || r.status === 403) { await r.body?.cancel(); throw Object.assign(new Error("gmail " + r.status), { revoked: r.status === 401 }); }
  if (!r.ok) { await r.body?.cancel(); throw new Error("gmail " + r.status); }
  return await r.json();
}
async function googleCallback(req: Request): Promise<Response> {
  const u = new URL(req.url), st = states.get(u.searchParams.get("state") ?? "");
  if (st) states.delete(u.searchParams.get("state")!);
  if (!st || st.exp < Date.now()) return go("/?mail=err#offre");
  if (u.searchParams.get("error") || !u.searchParams.get("code")) return go(st.origin + "/?mail=cancel#offre");
  try {
    const tok = await googleToken({ grant_type: "authorization_code", code: u.searchParams.get("code")!, redirect_uri: st.origin + "/functions/v1/noel-mail/google" });
    if (!String(tok.scope ?? "").split(" ").includes(SCOPE)) return go(st.origin + "/?mail=scope#offre");    // case décochée chez Google
    if (!tok.refresh_token) return go(st.origin + "/?mail=err#offre");
    const prof = await gmailFetch("profile", tok.access_token);
    const r = await service("noel_mail_link_save", { p_member: st.member, p_provider: "gmail", p_address: String(prof.emailAddress ?? ""), p_host: null,
      p_secret: await seal(tok.refresh_token, KEY) });
    if (!r?.ok) return go(st.origin + "/?mail=" + (r?.error === "full" ? "full" : "err") + "#offre");
    syncSoon(st.member);
    return go(st.origin + "/?mail=ok#offre");
  } catch (e) {
    console.log("colis : connexion Gmail refusée (" + (e instanceof Error ? e.message : "erreur") + ")");
    return go(st.origin + "/?mail=err#offre");
  }
}
type Due = { id: number; member: number; provider: "gmail" | "imap"; address: string; host: string | null; secret: string; readUntil: string | null };
type Got = { key: string; mail: Mail; at: number };
// Les e-mails à lire d'une boîte Gmail (du plus ancien au plus récent), et l'accès renouvelé
async function gmailMails(link: Due, since: Date): Promise<{ mails: Got[]; until: Date }> {
  const tok = await googleToken({ grant_type: "refresh_token", refresh_token: await unseal(link.secret, KEY) });
  const q = `${GMAIL_Q} after:${Math.floor(since.getTime() / 1000)}`;
  const ids: string[] = [];
  let page = "";
  for (let i = 0; i < 4 && ids.length < 200; i++) {
    const d = await gmailFetch(`messages?maxResults=100&q=${encodeURIComponent(q)}${page ? "&pageToken=" + page : ""}`, tok.access_token);
    for (const m of d.messages ?? []) ids.push(m.id);
    if (!d.nextPageToken) break;
    page = d.nextPageToken;
  }
  const { simpleParser } = await import("npm:mailparser@3.15.2");
  const out: Got[] = [];
  for (const id of ids.reverse()) {   // Gmail donne les plus récents d'abord
    const key = await hexHash(link.member + ":g:" + id);
    const meta = await gmailFetch(`messages/${id}?format=metadata&metadataHeaders=From&metadataHeaders=Subject&metadataHeaders=Date`, tok.access_token);
    const h = (n: string) => String((meta.payload?.headers ?? []).find((x: any) => x.name?.toLowerCase() === n.toLowerCase())?.value ?? "");
    const at = Number(meta.internalDate) || Date.now();
    if (!looksRelevant({ from: h("From"), subject: h("Subject") })) { out.push({ key, mail: { from: "", subject: "", date: "", text: "" }, at }); continue; }
    const raw = await gmailFetch(`messages/${id}?format=raw`, tok.access_token);
    const bytes = Uint8Array.from(atob(String(raw.raw).replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
    const p = await simpleParser(Buffer.from(bytes) as any);
    out.push({ key, at, mail: { from: h("From"), subject: h("Subject"), date: new Date(at).toISOString(), text: bodyText(p.text, p.html) } });
  }
  return { mails: out, until: new Date() };
}

// --- IMAP (Yahoo, Orange, Free…) ---------------------------------------------------------------------------------------------
async function imapClient(host: string, user: string, pass: string) {
  const { ImapFlow } = await import("npm:imapflow@2.12.2");
  return new ImapFlow({ host, port: 993, secure: true, auth: { user, pass }, logger: false, socketTimeout: 60_000, emitLogs: false } as any);
}
const authFail = (e: any) => /auth|credentials|login|password|LOGIN failed|AUTHENTICATIONFAILED/i.test(String(e?.responseText ?? e?.message ?? "")) || e?.authenticationFailed;
export async function imapTest(host: string, user: string, pass: string): Promise<"ok" | "auth" | "fail"> {
  const c = await imapClient(host, user, pass);
  try { await c.connect(); await c.logout(); return "ok"; }
  catch (e) { return authFail(e) ? "auth" : "fail"; }
  finally { try { c.close(); } catch (_) {} }
}
async function imapMails(link: Due, since: Date): Promise<{ mails: Got[]; until: Date }> {
  const c = await imapClient(link.host!, link.address, await unseal(link.secret, KEY));
  const { simpleParser } = await import("npm:mailparser@3.15.2");
  const out: Got[] = [];
  try {
    await c.connect();
    const lock = await c.getMailboxLock("INBOX");
    try {
      const uids = ((await c.search({ since: new Date(since.getTime() - 864e5) }, { uid: true })) || []) as number[];
      const keep: { uid: number; at: number; from: string; subject: string; key: string }[] = [];
      if (uids.length) {
        for await (const m of c.fetch(uids.slice(-400), { uid: true, envelope: true, internalDate: true }, { uid: true })) {
          const at = new Date((m as any).internalDate ?? (m as any).envelope?.date ?? Date.now()).getTime();
          if (at < since.getTime()) continue;
          const env = (m as any).envelope ?? {};
          const from = (env.from ?? []).map((a: any) => `${a.name ?? ""} <${a.address ?? ""}>`).join(", ");
          keep.push({ uid: m.uid, at, from, subject: String(env.subject ?? ""), key: await hexHash(link.member + ":i:" + link.address + ":" + (env.messageId || m.uid)) });
        }
      }
      keep.sort((a, b) => a.at - b.at);
      for (const k of keep) {
        if (!looksRelevant(k)) { out.push({ key: k.key, at: k.at, mail: { from: "", subject: "", date: "", text: "" } }); continue; }
        const msg = await c.fetchOne(String(k.uid), { source: true }, { uid: true });
        const p = await simpleParser((msg as any).source);
        out.push({ key: k.key, at: k.at, mail: { from: k.from, subject: k.subject, date: new Date(k.at).toISOString(), text: bodyText(p.text, p.html) } });
      }
    } finally { lock.release(); }
    await c.logout();
  } finally { try { c.close(); } catch (_) {} }
  return { mails: out, until: new Date() };
}

// --- Un passage sur une boîte ------------------------------------------------------------------------------------------------
async function pushAll(items: Item[]) {
  if (!VAPID_PUBLIC) return;
  const h = parisHour();
  if (h < 8 || h >= 22) return;
  for (const it of items) {
    const r = await sendOne(it);
    await service("noel_push_result", { p_endpoint: it.endpoint, p_ok: r === "ok", p_gone: r === "gone" }).catch(() => {});
  }
}
export async function ingest(member: number, source: string, key: string, p: Parcel): Promise<any> {
  const r = await service("noel_parcel_ingest", { p_member: member, p_source: source, p_key: key, p_data: p });
  if (Array.isArray(r?.items) && r.items.length) await pushAll(r.items);
  return r;
}
async function syncLink(link: Due): Promise<number> {
  // Les 3 derniers jours sont relus (déjà lus : reconnus par leur empreinte) ; un e-mail pas compris est retenté une fois (noel_mail_skip)
  const since = link.readUntil ? new Date(Date.parse(link.readUntil) - 72 * 3600_000) : new Date(Date.now() - FIRST_DAYS * 864e5);
  let read = 0, until: Date | null = null;
  try {
    const got = link.provider === "gmail" ? await gmailMails(link, since) : await imapMails(link, since);
    until = got.until;
    const ctx = await service("noel_mail_context", { p_member: link.member }) as Ctx;
    // Déjà lus à un passage précédent (les deux heures relues par sécurité) : reconnus par leur empreinte, sans rappeler Gemini
    const wanted = got.mails.filter((g) => g.mail.subject);
    const seen = new Set<string>(wanted.length ? (await service("noel_parcel_seen", { p_member: link.member, p_keys: wanted.map((g) => g.key) }))?.keys ?? [] : []);
    for (const g of wanted) {
      if (seen.has(g.key)) continue;
      if (read >= PER_ROUND || !geminiBudget()) { until = new Date(g.at - 1000); break; }   // la suite au prochain passage
      read++;
      let p: Parcel | null = null;
      try { p = await readMail(g.mail, ctx); } catch (_) { until = new Date(g.at - 1000); break; }   // Gemini indisponible : on reprendra ici
      if (p) await ingest(link.member, link.provider, g.key, p);
      // Pas compris (ou pas un colis) : noté, pour le relire une seule fois au passage suivant et plus ensuite
      else await service("noel_mail_skip", { p_member: link.member, p_key: g.key }).catch(() => {});
    }
    await service("noel_mail_result", { p_id: link.id, p_ok: true, p_error: null, p_read_until: until?.toISOString() ?? null, p_revoked: false });
  } catch (e: any) {
    const revoked = !!e?.revoked || (link.provider === "imap" && authFail(e));
    console.log(`colis : boîte ${link.id} ${revoked ? "accès retiré" : "erreur"} (${e instanceof Error ? e.message.slice(0, 80) : "erreur"})`);
    await service("noel_mail_result", { p_id: link.id, p_ok: false, p_error: revoked ? "accès retiré" : "lecture impossible", p_read_until: null, p_revoked: revoked }).catch(() => {});
  }
  return read;
}

let running = false;
async function round(member?: number) {
  if (running) return;
  running = true;
  try {
    const due = await service("noel_mail_due", { p_member: member ?? null });
    let n = 0;
    for (const l of (Array.isArray(due?.items) ? due.items : []) as Due[]) n += await syncLink(l);
    if (n) console.log(`colis : ${n} e-mail(s) lu(s)`);
  } catch (e) {
    console.log("colis : " + (e instanceof Error ? e.message : "erreur"));
  } finally { running = false; }
}
function syncSoon(member: number) { setTimeout(() => round(member), 1500); }

export function startMail() {
  if (!base()) { console.log("colis : MAIL_KEY ou GEMINI_API_KEY absente, lecture des e-mails désactivée"); return; }
  const tick = () => { const h = parisHour(); if (h >= 7 && h < 23) round(); };
  setTimeout(tick, 120_000);
  setInterval(tick, 10 * 60_000);
}

// --- Page --------------------------------------------------------------------------------------------------------------------
export async function handler(req: Request): Promise<Response> {
  const u = new URL(req.url);
  if (u.pathname === "/functions/v1/noel-mail/google" && req.method === "GET") return mailOn().gmail ? googleCallback(req) : go("/?mail=err#offre");
  if (req.method === "GET") return json(mailOn());
  if (req.method !== "POST") return json({ error: "méthode" }, 405);
  let b: any;
  try { b = await req.json(); } catch (_) { return json({ error: "invalid" }, 400); }
  const id = await memberOf(String(b?.token ?? ""));
  if (id == null) return json({ error: "session" }, 403);
  const on = mailOn();
  const act = String(b?.action ?? "");
  if (act === "google") {
    if (!on.gmail) return json({ error: "off" }, 503);
    if (!allow("g" + id, 10)) return json({ error: "throttled" }, 429);
    const state = crypto.randomUUID().replace(/-/g, ""), origin = originOf(req);
    for (const [k, v] of states) if (v.exp < Date.now()) states.delete(k);
    states.set(state, { member: id, exp: Date.now() + 10 * 60_000, origin });
    return json({ url: googleUrl(state, origin + "/functions/v1/noel-mail/google", validAddress(b?.hint ?? "") ? String(b.hint) : "") });
  }
  if (act === "imap") {
    if (!on.imap) return json({ error: "off" }, 503);
    const address = String(b?.address ?? "").trim().toLowerCase(), pass = String(b?.password ?? "").replace(/\s/g, "");
    if (!validAddress(address) || pass.length < 6 || pass.length > 100) return json({ error: "invalid" }, 400);
    const host = imapHost(address);
    if (!host) return json({ error: "provider" }, 400);
    if (!allow("i" + id, 8)) return json({ error: "throttled" }, 429);
    const t = await imapTest(host, address, pass).catch(() => "fail" as const);
    if (t !== "ok") return json({ error: t === "auth" ? "auth" : "unreachable" }, 400);
    const r = await service("noel_mail_link_save", { p_member: id, p_provider: "imap", p_address: address, p_host: host, p_secret: await seal(pass, KEY) }).catch(() => null);
    if (!r?.ok) return json({ error: r?.error ?? "err" }, 400);
    syncSoon(id);
    return json({ ok: true });
  }
  if (act === "sync") {
    if (!on.imap) return json({ error: "off" }, 503);
    if (!allow("s" + id, 1, 60_000)) return json({ ok: true, later: true });
    syncSoon(id);
    return json({ ok: true });
  }
  if (act === "unlink") {
    // Retirer aussi l'accès chez Google (sinon il resterait dans « Applications tierces » de son compte)
    const lid = Number(b?.id);
    const due = await service("noel_mail_due", { p_member: id }).catch(() => null);
    const l = ((due?.items ?? []) as Due[]).find((x) => x.id === lid);
    if (l?.provider === "gmail" && keyOk(KEY)) {
      try {
        const rt = await unseal(l.secret, KEY);
        await fetch("https://oauth2.googleapis.com/revoke", { method: "POST", body: new URLSearchParams({ token: rt }), signal: AbortSignal.timeout(10_000),
          headers: { "Content-Type": "application/x-www-form-urlencoded", "User-Agent": UA } }).then((r) => r.body?.cancel());
      } catch (_) {}
    }
    const r = await asMember("noel_mail_unlink", { p_token: String(b.token), p_id: lid });
    return json(r ?? { error: "err" }, r?.ok ? 200 : 400);
  }
  if (act === "paste") {
    if (!on.paste) return json({ error: "off" }, 503);
    const text = String(b?.text ?? "");
    if (text.trim().length < 30 || text.length > 30_000) return json({ error: "invalid" }, 400);
    if (!allow("p" + id, 20) || !geminiBudget()) return json({ error: "throttled" }, 429);
    const ctx = await service("noel_mail_context", { p_member: id }) as Ctx;
    let p: Parcel | null;
    try { p = await readMail({ from: "", subject: text.split("\n").find((l) => l.trim())?.slice(0, 200) ?? "", date: new Date().toISOString(), text }, ctx); }
    catch (e) { return json({ error: (e as Error).message === "busy" ? "busy" : "ai" }, 502); }
    if (!p || p.own) return json({ error: "nothing" }, 422);
    const r = await ingest(id, "paste", await hexHash(id + ":p:" + text.trim()), p);
    return json(r?.ok ? { ok: true, id: r.id } : { error: "err" }, r?.ok ? 200 : 400);
  }
  return json({ error: "invalid" }, 400);
}
