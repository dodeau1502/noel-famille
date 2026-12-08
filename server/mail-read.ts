// Lecture d'un e-mail de commande ou de livraison (partie pure, testée par mail-read.test.ts, sans clé ni réseau).
// Ce qui est gardé d'un e-mail : magasin, commande, articles, mode (maison, point relais, magasin, consigne), état, lieu de retrait, code,
// date limite, date prévue, transporteur, numéro et lien de suivi. L'e-mail lui-même n'est jamais gardé ni écrit dans les journaux.
// Règle 1 : un colis qui ressemble à un cadeau de SA propre liste (le transporteur prévient aussi le destinataire) est marqué « own » :
// la base le range de côté sans détail, jamais montré (migration 2027-01-22-noel-colis).

export type Ctx = {
  offering: { id: number; title: string; url?: string | null; price?: number | null; for?: string }[];
  lists: { id: number; title: string; url?: string | null; price?: number | null; for?: string }[];
  own: string[];
};
export type Mail = { from: string; subject: string; date: string; text: string };
export type Parcel = {
  store?: string; order?: string; items?: string; mode?: string; status?: string; place?: string; addr?: string; code?: string;
  until?: string; eta?: string; carrier?: string; number?: string; url?: string; at?: string; gift?: number; suggest?: number[]; own?: boolean;
};

// --- Chiffrement des clés d'accès (AES-GCM 256, clé MAIL_KEY = 32 octets en base64, posée dans Coolify par Dorian) -----------------
const b64 = (u: Uint8Array) => btoa(String.fromCharCode(...u));
const unb64 = (s: string) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
export function keyOk(k: string): boolean {
  try { return unb64(k.trim()).byteLength === 32; } catch (_) { return false; }
}
async function aes(k: string) {
  return await crypto.subtle.importKey("raw", unb64(k.trim()), "AES-GCM", false, ["encrypt", "decrypt"]);
}
export async function seal(plain: string, k: string): Promise<string> {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await aes(k), new TextEncoder().encode(plain)));
  const all = new Uint8Array(12 + ct.byteLength);
  all.set(iv); all.set(ct, 12);
  return "v1:" + b64(all);
}
export async function unseal(sealed: string, k: string): Promise<string> {
  if (!sealed.startsWith("v1:")) throw new Error("format");
  const all = unb64(sealed.slice(3));
  return new TextDecoder().decode(await crypto.subtle.decrypt({ name: "AES-GCM", iv: all.slice(0, 12) }, await aes(k), all.slice(12)));
}
export async function hexHash(s: string, n = 32): Promise<string> {
  const h = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)));
  return Array.from(h, (x) => x.toString(16).padStart(2, "0")).join("").slice(0, n);
}

// --- Messageries IMAP permises (jamais un serveur choisi par la page : liste fermée) --------------------------------------------
export const IMAP_HOSTS: Record<string, string> = {
  "yahoo.fr": "imap.mail.yahoo.com", "yahoo.com": "imap.mail.yahoo.com", "ymail.com": "imap.mail.yahoo.com", "rocketmail.com": "imap.mail.yahoo.com",
  "aol.com": "imap.aol.com", "aol.fr": "imap.aol.com",
  "orange.fr": "imap.orange.fr", "wanadoo.fr": "imap.orange.fr",
  "free.fr": "imap.free.fr", "sfr.fr": "imap.sfr.fr", "neuf.fr": "imap.sfr.fr",
  "laposte.net": "imap.laposte.net", "gmx.fr": "imap.gmx.net", "gmx.com": "imap.gmx.net",
  "icloud.com": "imap.mail.me.com", "me.com": "imap.mail.me.com", "mac.com": "imap.mail.me.com",
  "gmail.com": "imap.gmail.com", "googlemail.com": "imap.gmail.com",
};
export function imapHost(address: string): string {
  const d = String(address).trim().toLowerCase().split("@")[1] ?? "";
  if (/^yahoo\.[a-z.]+$/.test(d)) return "imap.mail.yahoo.com";
  return IMAP_HOSTS[d] ?? "";
}
export const validAddress = (a: string) => /^[^\s@]{1,100}@[a-z0-9.-]{3,100}\.[a-z]{2,}$/i.test(String(a).trim());

// --- Tri : seulement les e-mails qui parlent d'une commande ou d'un colis (les autres ne sont jamais lus en entier) ---------------
const KEYS = /commande|order|colis|parcel|package|livr|deliver|exp[ée]di|shipp|relais|retrait|retirer|r[ée]cup[ée]r|suivi|track|click|consigne|locker|pick.?up|dispatch|envoi/i;
const NOT = /newsletter|webinar|facture de votre abonnement|mot de passe|password|connexion|sign.?in|code de v[ée]rification|verification code|unsubscribe-only/i;
export const looksRelevant = (m: { from: string; subject: string }) => KEYS.test(m.subject) && !NOT.test(m.subject);

// Gmail : la même idée, côté Google (seuls les e-mails trouvés sont ouverts)
export const GMAIL_Q = '{commande order colis livraison livré expédié expédition relais retrait retirer suivi tracking shipped delivered package parcel consigne "click and collect" "click & collect"} -category:social -category:forums';

// Texte d'un e-mail qui n'a qu'une version HTML (Colissimo, beaucoup de transporteurs : sans elle, Gemini recevait un texte vide).
// Simple et sans bibliothèque : blocs → lignes, liens → « texte [adresse] » (comme mailparser), entités décodées.
const ENT: Record<string, string> = { nbsp: " ", amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", eacute: "é", egrave: "è", ecirc: "ê", agrave: "à", acirc: "â",
  ccedil: "ç", ocirc: "ô", ucirc: "û", ugrave: "ù", icirc: "î", iuml: "ï", euml: "ë", Eacute: "É", rsquo: "’", lsquo: "‘", laquo: "«", raquo: "»", euro: "€", hellip: "…", ndash: "–", mdash: "—", deg: "°" };
const fromCode = (e: string) => { const n = /^#x/i.test(e) ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10); return n > 0 && n < 0x110000 ? String.fromCodePoint(n) : " "; };
export function htmlText(html: string): string {
  return String(html || "")
    .replace(/<!--[\s\S]*?-->/g, " ")
    .replace(/<(head|style|script|title)\b[\s\S]*?<\/\1\s*>/gi, " ")
    .replace(/<a\b[^>]*?href\s*=\s*["']([^"']+)["'][^>]*>([\s\S]*?)<\/a\s*>/gi, (_, u, t) => `${t} [${u}]`)
    .replace(/<(br|\/p|\/div|\/tr|\/li|\/h[1-6]|\/table|hr)\b[^>]*>/gi, "\n")
    .replace(/<\/t[dh]\s*>/gi, " ")
    .replace(/<[^>]+>/g, "")
    .replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (m, e) => e[0] === "#" ? fromCode(e) : ENT[e] ?? m);
}
// Le texte à lire : la version texte de l'e-mail, sinon (absente ou presque vide) sa version HTML
export const bodyText = (text: unknown, html: unknown) => {
  const t = String(text ?? "");
  return t.replace(/\s+/g, "").length >= 80 || typeof html !== "string" || !html ? t : htmlText(html);
};

// Texte de l'e-mail : espaces réduits, liens gardés seulement s'ils servent au suivi (les autres coûtent cher et ne servent à rien)
export function cleanText(t: string, max = 9000): string {
  return String(t || "")
    .replace(/\[(https?:\/\/[^\]\s]+)\]/g, (_, u) => (/track|suiv|colis|parcel|shipment|livraison|delivery|relais|retrait|commande|order|envoi/i.test(u) ? `[${u}]` : ""))
    .replace(/https?:\/\/\S{200,}/g, "")
    .replace(/[\u200b-\u200d\ufeff\u034f]/g, "")
    .replace(/^[\s|]*$/gm, "")
    .replace(/[ \t ]+/g, " ").replace(/\n\s*\n+/g, "\n").trim().slice(0, max);
}

// Mots qui comptent d'un titre (sans accents, 3 lettres et plus, sans les mots vides)
const STOP = new Set(["les", "des", "une", "pour", "avec", "sans", "the", "and", "for", "with", "de", "du", "la", "le", "et", "en", "par", "sur", "aux", "dans", "plus", "taille", "couleur", "noir", "blanc"]);
export const wordsOf = (s: string) => new Set(String(s || "").toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "")
  .split(/[^a-z0-9]+/).filter((w) => w.length >= 3 && !STOP.has(w)));
function overlap(a: Set<string>, title: string): number {
  const t = wordsOf(title);
  let n = 0;
  for (const w of t) if (a.has(w)) n++;
  return t.size ? n / t.size + n * 0.01 : 0;
}
// Les idées des listes qui ressemblent le plus à l'e-mail (pour ne pas envoyer 400 titres à Gemini)
export function shortlist<T extends { title: string }>(text: string, items: T[], n = 25): T[] {
  const w = wordsOf(text);
  return items.map((x) => ({ x, s: overlap(w, x.title) })).filter((o) => o.s >= 0.34).sort((a, b) => b.s - a.s).slice(0, n).map((o) => o.x);
}
// Ressemble à un cadeau de MA liste (la moitié de ses mots, au moins deux)
export function looksOwn(items: string, own: string[]): boolean {
  const w = wordsOf(items);
  return own.some((t) => { const tw = wordsOf(t); let n = 0; for (const x of tw) if (w.has(x)) n++; return n >= 2 && n / tw.size >= 0.5; });
}
const hostOf = (u?: string | null) => { try { return new URL(String(u)).hostname.replace(/^www\./, ""); } catch (_) { return ""; } };

// --- Demande à Gemini -----------------------------------------------------------------------------------------------------
const PROMPT = `Tu lis UN e-mail reçu par une personne qui achète des cadeaux de Noël. Dis s'il parle d'une commande ou d'un colis qu'elle a
achetés, et lis ce qui l'aidera à savoir où en est le colis et ce qu'elle doit faire. Règles :
- relevant : true seulement pour une confirmation de commande, une expédition, un suivi de livraison, une arrivée en point relais, en consigne
  ou en magasin, une livraison faite, un retard ou un souci, une annulation. false pour une publicité, une newsletter, une offre, un avis à
  donner, un e-mail de compte, une facture d'abonnement.
- status : ordered (commande confirmée, pas encore partie), shipped (expédiée, en route), out (en cours de livraison aujourd'hui),
  ready (à retirer : arrivé en point relais, en consigne, ou prêt en magasin), delivered (livré à l'adresse), picked (déjà retiré),
  problem (retard, livraison manquée, souci), cancelled (annulée).
- mode : home (livraison à une adresse), relay (point relais, bureau de poste), locker (consigne automatique), store (retrait en magasin).
  Vide si l'e-mail ne le dit pas.
- store : le magasin où elle a acheté (pas le transporteur). order : le numéro de commande tel qu'il est écrit.
- items : les articles commandés, courts, séparés par « ; » (200 caractères au plus).
- place, addr : nom et adresse du point relais, de la consigne ou du magasin où retirer le colis. Vides sinon.
- code : code de retrait (code PIN, code de la consigne) seulement s'il est écrit dans l'e-mail. Jamais un numéro de commande.
- until : date limite de retrait (AAAA-MM-JJ). eta : date de livraison prévue (AAAA-MM-JJ, la plus tardive si c'est un créneau). Vides si absentes.
  L'e-mail est daté du {DATE} : une date sans année est la prochaine qui suit cette date.
- carrier : le transporteur (Colissimo, Mondial Relay, Chronopost, UPS, DPD, GLS, DHL, Relais Colis, Amazon…).
- number : le numéro de suivi du colis tel qu'il est écrit. Jamais un numéro de commande. url : le lien de suivi s'il apparaît tel quel. Vides sinon.
- gift : si l'article commandé est clairement UN des cadeaux de la liste « J'OFFRE », son id ; sinon 0.
- suggest : les id (3 au plus) des idées de la liste « IDÉES » qui sont clairement l'article commandé ; sinon [].
N'invente rien : un champ que l'e-mail ne dit pas reste vide.`;

const SCHEMA = {
  type: "OBJECT",
  properties: {
    relevant: { type: "BOOLEAN" }, status: { type: "STRING" }, mode: { type: "STRING" }, store: { type: "STRING" }, order: { type: "STRING" },
    items: { type: "STRING" }, place: { type: "STRING" }, addr: { type: "STRING" }, code: { type: "STRING" }, until: { type: "STRING" },
    eta: { type: "STRING" }, carrier: { type: "STRING" }, number: { type: "STRING" }, url: { type: "STRING" },
    gift: { type: "INTEGER" }, suggest: { type: "ARRAY", items: { type: "INTEGER" } },
  },
  required: ["relevant", "status", "mode", "store", "order", "items", "place", "addr", "code", "until", "eta", "carrier", "number", "url", "gift", "suggest"],
};

export function mailRequest(m: Mail, offering: Ctx["offering"], ideas: Ctx["lists"]) {
  const line = (x: Ctx["offering"][number]) => `${x.id} · ${x.title.slice(0, 100)}${hostOf(x.url) ? " · " + hostOf(x.url) : ""}${x.price ? " · " + x.price + " €" : ""}`;
  const date = (m.date && !isNaN(Date.parse(m.date)) ? new Date(m.date) : new Date()).toISOString().slice(0, 10);
  const text = `${PROMPT.replace("{DATE}", date)}

J'OFFRE (cadeaux qu'elle offre) :
${offering.map(line).join("\n") || "(aucun)"}

IDÉES (idées des listes de sa famille) :
${ideas.map(line).join("\n") || "(aucune)"}

E-MAIL
De : ${m.from.slice(0, 200)}
Objet : ${m.subject.slice(0, 300)}
Date : ${date}
${cleanText(m.text)}`;
  return { contents: [{ role: "user", parts: [{ text }] }], generationConfig: { responseMimeType: "application/json", responseSchema: SCHEMA, temperature: 0 } };
}

const str = (v: unknown, n: number) => (typeof v === "string" ? v.replace(/\s+/g, " ").trim().slice(0, n) : "");
const squash = (s: string) => s.replace(/[\s.#\u200b-\u200d\ufeff-]/g, "").toUpperCase();   // « #9L37… » : le « # » n'en fait pas partie
function dateIn(v: unknown, from: Date, back: number, ahead: number): string {
  const s = str(v, 10);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(s) || isNaN(Date.parse(s))) return "";
  const d = Date.parse(s), t = from.getTime();
  return d >= t - back * 864e5 && d <= t + ahead * 864e5 ? s : "";
}
const STATUSES = ["ordered", "shipped", "out", "ready", "delivered", "picked", "problem", "cancelled"];
const MODES = ["home", "relay", "store", "locker"];

// Réponse de Gemini → colis propre. Tout ce qui n'est pas vérifiable dans l'e-mail est vidé : le numéro, le code et le lien doivent y
// figurer tels quels (Gemini ne doit pas en inventer) ; le cadeau doit être l'un de ceux que j'offre ; les suggestions, des idées proposées.
export function parseMail(res: any, m: Mail, offering: Ctx["offering"], ideas: Ctx["lists"], own: string[]): Parcel | null {
  const parts = res?.candidates?.[0]?.content?.parts;
  const raw = Array.isArray(parts) ? parts.map((p: any) => (typeof p?.text === "string" && !p.thought ? p.text : "")).join("") : "";
  let o: any;
  try { o = JSON.parse(raw.replace(/^\s*```(?:json)?\s*|\s*```\s*$/g, "")); } catch (_) { return null; }
  if (!o || typeof o !== "object" || o.relevant !== true) return null;
  const body = `${m.subject}\n${m.text}`, flat = squash(body);
  const at = m.date && !isNaN(Date.parse(m.date)) ? new Date(m.date) : new Date();
  const p: Parcel = { at: at.toISOString() };
  const status = str(o.status, 12), mode = str(o.mode, 8);
  p.status = STATUSES.includes(status) ? status : "ordered";
  if (MODES.includes(mode)) p.mode = mode;
  for (const [k, n] of [["store", 80], ["order", 60], ["items", 300], ["place", 120], ["addr", 200], ["carrier", 40]] as const) {
    const v = str(o[k], n); if (v) (p as any)[k] = v;
  }
  const num = squash(str(o.number, 60));
  if (/^[A-Z0-9]{8,40}$/.test(num) && /\d/.test(num) && flat.includes(num) && num !== squash(p.order || "")) p.number = num;
  const code = str(o.code, 40);
  if (code && flat.includes(squash(code)) && squash(code) !== squash(p.order || "") && squash(code) !== p.number) p.code = code;
  const url = str(o.url, 1000);
  if (/^https:\/\/[^\s]+$/i.test(url) && body.includes(url)) p.url = url;
  const until = dateIn(o.until, at, 2, 40), eta = dateIn(o.eta, at, 7, 90);
  if (until) p.until = until;
  if (eta) p.eta = eta;
  const gid = Number(o.gift);
  if (gid > 0 && offering.some((x) => x.id === gid)) p.gift = gid;
  const sug = Array.isArray(o.suggest) ? o.suggest.map(Number).filter((id: number) => ideas.some((x) => x.id === id) || offering.some((x) => x.id === id)) : [];
  if (!p.gift && sug.length) p.suggest = [...new Set<number>(sug)].slice(0, 3);
  // Règle 1 : ressemble à un cadeau de ma liste, et rien de ce que j'offre ne correspond
  if (!p.gift && !p.suggest && looksOwn(`${p.items ?? ""} ${m.subject}`, own)) return { own: true, store: p.store, order: p.order, number: p.number, at: p.at };
  return p;
}
