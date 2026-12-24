// Banc d'essai de la soirée : sert site/ avec une VRAIE base (PGlite, schema.sql) derrière /rest/v1/rpc/*, une soirée déjà préparée
// (6 joueurs, jeux, missions) et des jetons de session. Usage : node design/essai/soiree-serve.mjs  puis http://127.0.0.1:8790/_tokens
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { vieillir, vieuxJs } from "./vieux.mjs";
import http from "node:http";
import { execFileSync } from "node:child_process";
import { extname, join } from "node:path";
const base = "/Users/dodo/.npm/_npx/da5c1b6ea715e8b4/node_modules/@electric-sql/pglite/dist/";
const { PGlite } = await import(base + "index.js");
const { pgcrypto } = await import(base + "contrib/pgcrypto.js");
const db = new PGlite({ extensions: { pgcrypto } });
for (const r of ["anon", "authenticated", "service_role", "noel_owner", "backup_reader"]) await db.exec(`create role ${r}`);
await db.exec("create schema if not exists extensions; create extension if not exists pgcrypto with schema extensions; set search_path = public, extensions;");
let schema = readFileSync("supabase/schema.sql", "utf8");
schema = schema.replace(/^.*(cron\.|net\.http|create extension[^;]*(pg_cron|pg_net)).*$/gmi, m => m.trim().endsWith(";") ? "" : m);
await db.exec(schema);
await db.exec("grant usage on schema public, extensions to anon, authenticated, service_role");
const REAL = process.env.WRAPPED_JSON ? (JSON.parse(readFileSync(process.env.WRAPPED_JSON, "utf8")).table || []).filter(x => x.id !== 1) : null;
const names = REAL && REAL.length > 5 ? REAL.map(x => x.name) : ["Léa", "Hugo", "Papi", "Emma", "Mathis", "Johanne"];
const HORS_JEU = ["Daphné"], joue = n => !HORS_JEU.includes(n);   // dans le Wrapped, mais pas parmi les joueurs (choix de Dorian, 24 décembre)
const toks = {};
await db.exec("reset role");
const adm = (await db.query("insert into noel_members(name, login, is_admin) values ('Dorian','dorian',true) returning id")).rows[0].id;
toks.admin = (await db.query("select noel_new_session($1) t", [adm])).rows[0].t;
const ms = [];
// Avec WRAPPED_JSON : les joueurs du banc portent les vrais numéros des personnes du Wrapped (sinon on ne pourrait pas voter pour elles)
for (const [i, n] of names.entries()) { const want = REAL && REAL[i] ? REAL[i].id : null, id = (await db.query(want ? "insert into noel_members(id, name, login) overriding system value values ($3,$1,$2) returning id" : "insert into noel_members(name, login) values ($1,$2) returning id", want ? [n, "j" + i, want] : [n, "j" + i])).rows[0].id; ms.push(id); toks["j" + i] = (await db.query("select noel_new_session($1) t", [id])).rows[0].t; }
const grp = (await db.query("insert into noel_groups(name) values ('TUC') returning id")).rows[0].id;
for (const id of ms) await db.query("insert into noel_group_members(group_id, member_id) values ($1,$2)", [grp, id]);
const BLIND = "design/soiree/contenu/blind.json", plain = s => s.normalize("NFD").replace(/[^a-zA-Z ]/g, "").trim().toLowerCase();
const DEMI = "design/soiree/contenu/demi.json";
const ALLC = existsSync("design/soiree/contenu/contenu.json") ? JSON.parse(readFileSync("design/soiree/contenu/contenu.json", "utf8")) : {};
const loginOf = who => { const i = names.findIndex(n => plain(n).split(" ")[0] === who || (who === "johanne" && plain(n) === "jojo")); return i < 0 || !joue(names[i]) ? null : "j" + i; };
const content = { opens_at: "2026-12-25T00:00:00+01:00",
  players: names.map((n, i) => ({ label: n, members: ["j" + i] })).filter(p => joue(p.label)),
  program: [{ key: "blind", at: "20:00" }, { key: "demi", at: "20:30" }, { key: "proche", at: "21:00" }, { key: "repas" }, { key: "pareil", at: "22:00", x2: true }, { key: "stars", at: "22:15", x2: true }, { key: "reveal", at: "23:30" }],
  // Les vrais morceaux s'ils sont prêts (node design/soiree/morceaux.mjs) ; « born » donne des prénoms, ici ramenés aux joueurs du banc
  blind: existsSync(BLIND) ? JSON.parse(readFileSync(BLIND, "utf8")).map(m => ({ ...m, born: m.born.map(loginOf).filter(Boolean) })) : [
    { file: "t1.mp3", title: "Le pénitencier", artist: "Johnny Hallyday", year: 1964, born: ["j2"] },
    { file: "t2.mp3", title: "Dernière danse", artist: "Indila" }],
  demi: existsSync(DEMI) ? JSON.parse(readFileSync(DEMI, "utf8")) : [
    { file: "t4.mp3", title: "Alexandrie Alexandra", artist: "Claude François", artists: ["cloclo"] },
    { file: "t5.mp3", title: "Alors on danse", artist: "Stromae" }],
  suggest_decoys: ["Santa Maria — Dionysos", "Le Sud — Nino Ferrer", "Yesterday — The Beatles", "Cendrillon — Téléphone"],
  stars: [{ name: "Une star", clues: ["Elle chante", "Elle est née un 11 décembre"], date: "12-11", date_fr: "11 décembre", for: "j5" }],
  qdlf: ["Qui se perd avec un GPS ?", "Qui s'endormira le premier ce soir ?", "Qui mange le plus de bûche ?"],
  proche: ALLC.proche || [{ q: "Combien de marches a la tour Eiffel ?", answer: 1665, unit: "marches" }, { q: "Combien d'os a un adulte ?", answer: 206, unit: "os" }],
  pareil: ALLC.pareil || [{ q: "Un plat de Noël", groups: [["Dinde"], ["Bûche"]] }, { q: "Un parfum de glace", groups: [["Vanille"], ["Chocolat"]] }],
  ambiance: ["t6.mp3"],
  missions: names.filter(joue).map((n, i) => ({ text: "Faire dire « bûche » à {cible} (" + i + ")", public: "Faire dire « bûche » à quelqu'un (" + i + ")", level: "moyen" })).concat([{ text: "Leurre", public: "Un leurre", level: "facile", decoy: true }]) };
// Le vrai fichier de la soirée (celui que Dorian importe) s'il est prêt : ses « #numéro » deviennent les joueurs du banc
const PRET = "design/soiree/contenu/soiree-24.json";
if (REAL && existsSync(PRET)) {   // sans WRAPPED_JSON, le banc a des prénoms inventés : contenu d'essai
  const V = JSON.parse(readFileSync(PRET, "utf8")), of = {};
  for (const p of V.players) { const i = names.findIndex(n => plain(n) === plain(p.label)); if (i < 0) console.log("joueur absent du banc :", p.label); else of[p.members[0]] = "j" + i; }
  Object.assign(content, V, { stars: [], players: V.players.map(p => ({ ...p, members: p.members.map(m => of[m]).filter(Boolean) })), blind: V.blind.map(m => ({ ...m, born: m.born.map(b => of[b]).filter(Boolean) })),
    levels: Object.fromEntries(V.players.filter(p => /^bouba/i.test(p.label)).map(p => [of[p.members[0]], "facile"])) });
}
console.log("préparation :", JSON.stringify((await db.query("select noel_soiree_setup($1,$2,$3::jsonb) r", [toks.admin, grp, JSON.stringify(content)])).rows[0].r.problems));
await db.query("select noel_soiree_phase($1,$2,'soiree')", [toks.admin, grp]);
await db.query("select noel_soiree_assign_missions($1,'\"hasard\"')", [toks.admin]);

// Jeu d'essai du Wrapped (la vraie base n'a presque rien sur le banc) : toutes les scènes possibles.
const SAMPLE_WRAPPED = {
  rewind: { ideas: 187, photos: 94, stickers: 412, reactions: 63, people: 14, first: { name: "Papi", title: "Un bon livre" }, word: { word: "lego", n: 17 },
    prolific: { name: "Léa", n: 31 }, priciest: { name: "Hugo", title: "Casque de réalité virtuelle", price: 449 }, cheapest: { name: "Emma", title: "Un stylo à paillettes", price: 2 } },
  usage: { hours: [1,0,0,0,0,1,3,6,9,7,5,8,11,6,5,7,9,12,16,21,18,9,4,2], from: "2026-11-02T10:00:00Z", owl: { name: "Mathis", at: "02 h 14" }, lark: { name: "Papi", at: "05 h 52" }, marathon: { name: "Léa", minutes: 94 } },
  habits: { undecided: { name: "Hugo", n: 23 }, cleaner: { name: "Emma", n: 12 } },
  artists: { decorated: { name: "Johanne" }, sticker: { emoji: "🎄", n: 58 }, reaction: { emoji: "😍", n: 21 }, music: [{ name: "Léa" }, { name: "Papi" }, { name: "Mathis" }] },
  jukebox: [{ year: 1962, born: ["Papi"], title: "Le twist", artist: "Chubby Checker" }, { year: 2011, born: ["Mathis", "Emma"], title: "Rolling in the Deep", artist: "Adele" }],
  soiree: { champion: "Léa", qdlf: [{ text: "Qui ronfle le plus fort ?", name: "Papi", n: 5 }, { text: "Qui ferait le meilleur président ?", name: "Léa", n: 4 }], zero1: { who: "Hugo", title: "Le pénitencier" } },
  backstage: { lists: 6, race: [{ name: "Léa", total: 14 }, { name: "Hugo", total: 11 }, { name: "Papi", total: 9 }, { name: "Emma", total: 6 }, { name: "Mathis", total: 4 }],
    first: { title: "Un gros pull", list: "Papi", by: "Léa" }, fastest: { title: "Un puzzle", list: "Emma", by: "Hugo", seconds: 47 }, latest: { title: "Des chaussettes", list: "Mathis", by: "Papi", at: "23:58" }, shared: 5,
    top: { n: 16, of: 21 }, full: ["Jojo"], delay_h: 49, mind: 48 },
  plus: { ideas: 100, sum: 5000, amazon: 30, sent: 150,
    mosaic: Array.from({ length: 24 }, (_, i) => "data:image/svg+xml," + encodeURIComponent(`<svg xmlns='http://www.w3.org/2000/svg' width='200' height='200'><rect width='200' height='200' fill='hsl(${i * 37 % 360},70%,60%)'/><text x='100' y='130' font-size='90' text-anchor='middle'>${["🎁","🎧","👟","📚","🧸","🎮"][i % 6]}</text></svg>`)),
    screens: { other: 200, mine: 100 }, devices: { visits: 300, ios: 70, android: 20, dark: 60, app: 60 },
    comments: { n: 9, answered: 6 }, wishes: { name: "Jojo", n: 6 }, suggestions: { n: 20, top: { name: "Emma", n: 9 } }, faces: [] },
  trophies: [   // tout est inventé : le dépôt est public
    { id: 1, name: "Hugo", key: "night", emoji: "🦉", title: "Oiseau de nuit", fact: "3 connexions entre minuit et 6 h" },
    { id: 2, name: "Léa", key: "ideas", emoji: "💡", title: "Machine à idées", fact: "12 idées, toutes avec photo" },
    { id: 3, name: "Emma", key: "photos", emoji: "📸", title: "Objectif photo", fact: "20 photos envoyées" },
    { id: 4, name: "Papi", key: "mods", emoji: "🌀", title: "Esprit changeant", fact: "15 modifications" },
    { id: 5, name: "Mamie", key: "loved", emoji: "💚", title: "Liste adorée", fact: "4 réactions reçues" },
    { id: 6, name: "Johanne", key: "replier", emoji: "💬", title: "Réponse garantie", fact: "3 commentaires reçus, 3 réponses" },
    { id: 7, name: "Tata", key: "luxury", emoji: "💎", title: "Goût de luxe", fact: "50 € l'idée en moyenne" },
    { id: 8, name: "Tonton", key: "minimal", emoji: "🎯", title: "Minimaliste", fact: "Une seule idée : « Un bon livre »" },
    { id: 9, name: "Dorian", key: "fan", emoji: "🙌", title: "Premier supporter", fact: "8 réactions données" },
    { id: 10, name: "Mathis", key: "dream", emoji: "🌠", title: "Grand rêveur", fact: "« Une fusée à pédales, édition collect… », 100 €" },
    { id: 11, name: "Cousine", key: "loyal", emoji: "🛋️", title: "Pilier du site", fact: "1 h sur le site" },
    { id: 12, name: "Cousin", key: "late", emoji: "🛬", title: "Dernier arrivé", fact: "10 jours entre l'inscription et la première visite" }] ,
};
// La même politique de sécurité que le vrai serveur (lue dans server/main.ts), pour que les extraits en ligne soient essayés dans les mêmes conditions
const CSP = [...readFileSync("server/main.ts", "utf8").match(/const CSP = ([\s\S]*?);\n/)[1].matchAll(/"([^"]*)"/g)].map(m => m[1]).join("");
const types = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".woff2": "font/woff2", ".json": "application/json", ".webmanifest": "application/json", ".svg": "image/svg+xml", ".css": "text/css; charset=utf-8" };
const PAROLES = "design/soiree/contenu/paroles.json";
// Les chansons prêtes rejoignent la partie en cours, sans la remettre à zéro (celles déjà jouées restent faites)
async function parolesEnJeu() {
  const L = JSON.parse(readFileSync(PRET, "utf8")).paroles || [], sid = (await db.query("select id from noel_soirees where group_id = $1", [grp])).rows[0].id;
  await db.query("delete from noel_soiree_items i where soiree_id = $1 and game = 'paroles' and done_at is null and i.id is distinct from (select (state #>> '{game,item}')::bigint from noel_soirees where id = $1)", [sid]);
  for (const [i, x] of L.entries()) await db.query("insert into noel_soiree_items(soiree_id, game, ord, payload, secret) select $1, 'paroles', $2, y -> 'payload', y -> 'secret' from noel_soiree_par_item($3::jsonb) y where y is not null and not exists (select 1 from noel_soiree_items where soiree_id = $1 and game = 'paroles' and secret ->> 'title' = $4)", [sid, i + 1, JSON.stringify(x), x.title]);
  await db.query("update noel_soirees set v = v + 1 where id = $1", [sid]);
}
let panne = "";   // /_panne?m=coupe|fige|perdu|lent|1sur3 : réseau qui coupe, qui ne répond plus, réponse perdue après enregistrement, 3 s de retard, une demande sur trois ratée ; m= pour arrêter
http.createServer(async (req, res) => {
  const u = new URL(req.url, "http://x");
  if (u.pathname.startsWith("/photo/") && process.env.WRAPPED_JSON) { res.statusCode = 302; res.setHeader("location", "https://noel.dorianlab.fr" + u.pathname); return res.end(); }
  if (u.pathname === "/_audit.js") { res.setHeader("content-type", "text/javascript"); return res.end(readFileSync("design/essai/tv-audit.js")); }
  // Écoute des titres chantés (design/essai/ecoute.html) : lit et corrige « bips » dans contenu/blind.json, contenu/contenu.json et la partie en cours
  if (u.pathname === "/_telecommande") { res.setHeader("content-type", "text/javascript; charset=utf-8"); return res.end(readFileSync("design/essai/telecommande.js")); }
  if (u.pathname === "/_ecoute") { res.setHeader("content-type", "text/html; charset=utf-8"); return res.end(readFileSync("design/essai/ecoute.html")); }
  if (u.pathname === "/_bips" && existsSync(BLIND)) {
    res.setHeader("content-type", "application/json"); const B = JSON.parse(readFileSync(BLIND, "utf8"));
    if (req.method !== "POST") return res.end(JSON.stringify(B.map(({ title, artist, file, start, len, bips, ear }) => ({ title, artist, file, start, len, bips, ear }))));
    let t = ""; for await (const c of req) { t += c; if (t.length > 5000) break; }
    try {
      const { i, title, bips } = JSON.parse(t), C = "design/soiree/contenu/contenu.json", A = JSON.parse(readFileSync(C, "utf8"));
      if (!B[i] || B[i].title !== title || (A.blind[i] || {}).title !== title || !Array.isArray(bips) || bips.length > 30 || !bips.every(b => Array.isArray(b) && b.length === 2 && b.every(Number.isFinite) && b[0] >= 0 && b[1] <= 30 && b[0] < b[1])) return res.end('{"error":"invalid"}');
      for (const x of [B[i], A.blind[i]]) { x.bips = bips; delete x.ear; }
      writeFileSync(BLIND, JSON.stringify(B, null, 1)); writeFileSync(C, JSON.stringify(A, null, 1));
      await db.query("update noel_soiree_items set secret = jsonb_set(secret, '{bips}', $1::jsonb) where game = 'blind' and secret ->> 'title' = $2", [JSON.stringify(bips), title]);
      return res.end('{"ok":true}');
    } catch { return res.end('{"error":"invalid"}'); }
  }
  // Préparer « Les paroles » (design/essai/paroles.html) : écrit contenu/paroles.json, refait soiree-24.json (pret.py) et met la chanson dans la partie en cours
  if (u.pathname === "/_paroles") { res.setHeader("content-type", "text/html; charset=utf-8"); return res.end(readFileSync("design/essai/paroles.html")); }
  if (u.pathname === "/_paroles.json" && existsSync(PAROLES)) {
    res.setHeader("content-type", "application/json"); const P = JSON.parse(readFileSync(PAROLES, "utf8")); if (req.method !== "POST") return res.end(JSON.stringify(P));
    let t = ""; for await (const c of req) { t += c; if (t.length > 20000) break; }
    try {
      const b = JSON.parse(t), x = P.find(y => y.title === b.title), num = v => Number.isFinite(v) && v >= 0 && v <= 30; if (!x) return res.end('{"error":"invalid"}');
      if (b.ok && !(Array.isArray(b.lines) && b.lines.length && b.lines.length <= 10 && b.lines.every((l, i) => typeof l.text === "string" && l.text.trim() && num(l.t) && (!i || l.t > b.lines[i - 1].t)) && Number.isInteger(b.hide) && b.lines[b.hide])) return res.end('{"error":"invalid"}');
      x.ok = !!b.ok; x.lines = (b.lines || []).map(l => ({ t: l.t, text: String(l.text).slice(0, 140) })); x.hide = b.hide; x.mode = ["sans", "etouffe", "silence"].includes(b.mode) ? b.mode : "sans"; x.fin = num(b.fin) ? b.fin : null;
      writeFileSync(PAROLES, JSON.stringify(P, null, 1)); execFileSync("python3", ["design/soiree/contenu/pret.py"]); await parolesEnJeu(); return res.end('{"ok":true}');
    } catch (e) { console.log("paroles :", e.message); return res.end('{"error":"invalid"}'); }
  }
  if (u.pathname === "/_panne") { panne = u.searchParams.get("m") || ""; return res.end("panne : " + (panne || "aucune")); }
  if (u.pathname === "/_go") {
    res.setHeader("set-cookie", "vieux=" + (u.searchParams.get("vieux") ? 1 : 0) + "; path=/"); // pose la session d'un joueur puis ouvre la page demandée
    const who = u.searchParams.get("u") || "j0", to = u.searchParams.get("to") || "/#soiree";
    res.setHeader("content-type", "text/html; charset=utf-8");
    return res.end(`<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><script>try{localStorage.clear();localStorage.setItem("session",${JSON.stringify(toks[who] || "")});}catch(e){}location.replace(${JSON.stringify(to)})</script>`);
  }
  if (u.pathname === "/_start") {
    const host = req.headers.host;
    const btn = (href, t) => `<a href="${href}" style="display:block;margin:10px 0;padding:16px;background:#1f6b4a;color:#fff;border-radius:12px;text-decoration:none;font:600 18px system-ui">${t}</a>`;
    res.setHeader("content-type", "text/html; charset=utf-8");
    return res.end(`<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1"><body style="font:16px system-ui;max-width:480px;margin:20px auto;padding:0 14px"><h2>Banc d'essai de la soirée</h2>
<p><b>Sur le PC (télé)</b> : ${btn("/_go?u=admin&to=/tv.html", "📺 Ouvrir la télé (administrateur)")}${btn("/_go?u=admin&to=/%23soiree", "🎛️ Télécommande (administrateur)")}${btn("/_paroles", "🎤 Préparer « Les paroles »")}${btn("/_ecoute", "👂 Écouter où le titre est chanté")}</p>
<p><b>Sur le téléphone</b> : ouvre <code>http://${host}/_start</code> puis choisis un joueur :</p>
${names.map((n, i) => !joue(n) ? "" : btn(`/_go?u=j${i}`, "📱 Joueur : " + n)).join("")}
<p style="color:#666">Attention : une seule session par navigateur. Le PC peut garder la télé ET la télécommande (même administrateur) dans deux onglets.</p>`);
  }
  if (u.pathname === "/_tokens") { res.setHeader("content-type", "application/json"); return res.end(JSON.stringify({ ...toks, group: grp })); }
  if (u.pathname.startsWith("/rest/v1/rpc/")) {
    let b = ""; for await (const c of req) b += c;
    const fn = u.pathname.split("/").pop(), pz = /_admin_|_control|_login/.test(fn) ? "" : panne;
    if (pz === "coupe" || pz === "1sur3" && Math.random() < .34) return req.socket.destroy();
    if (pz === "fige") return;
    if (pz === "lent") await new Promise(ok => setTimeout(ok, 3000));
    try {
      const a = b ? JSON.parse(b) : {};
      await db.exec("reset role; set role anon; set search_path = public, extensions");
      const keys = Object.keys(a), args = keys.map((k, i) => `${k} => $${i + 1}${typeof a[k] === "object" && a[k] !== null ? "::jsonb" : ""}`).join(", ");
      const r = await db.query(`select to_jsonb(public.${fn}(${args})) as v`, keys.map(k => typeof a[k] === "object" && a[k] !== null ? JSON.stringify(a[k]) : a[k]));
      let v = r.rows[0].v;
      if (fn === "noel_wrapped" && v && v.ok && process.env.WRAPPED_JSON) v = { ok: true, wrapped: JSON.parse(readFileSync(process.env.WRAPPED_JSON, "utf8")) };   // Wrapped calculé sur une copie de la vraie base
      else if (fn === "noel_wrapped" && v && v.ok) v = { ok: true, wrapped: { ...SAMPLE_WRAPPED, soiree: { ...(v.wrapped.soiree || {}), qdlf: SAMPLE_WRAPPED.soiree.qdlf, zero1: SAMPLE_WRAPPED.soiree.zero1, champion: (v.wrapped.soiree || {}).champion || SAMPLE_WRAPPED.soiree.champion } } };
      if (pz === "perdu") { req.socket.destroy(); return; }
      res.setHeader("content-type", "application/json"); res.end(JSON.stringify(v));
    } catch (e) { res.statusCode = 404; res.end(JSON.stringify({ message: e.message })); } finally { await db.exec("reset role"); }
    return;
  }
  let p = u.pathname === "/" ? "/index.html" : u.pathname;
  try { let d = readFileSync(join("site", p)); if (/vieux=1/.test(req.headers.cookie || "") && /index\.html$|soiree\.js$/.test(p)) d = Buffer.from(p.endsWith("html") ? vieillir(d.toString()) : vieuxJs(d.toString())); if (extname(p) === ".html") res.setHeader("content-security-policy", CSP); if (extname(p) === ".html") d = Buffer.from(d.toString().replaceAll("__SUPABASE_ANON_KEY__", "ANON").replaceAll("__VAPID_PUBLIC_KEY__", "")); res.setHeader("content-type", types[extname(p)] || "application/octet-stream"); res.end(d); }
  catch { res.statusCode = 404; res.end("non"); }
}).listen(+process.env.PORT || 8790, "0.0.0.0", () => console.log("prêt : PC http://localhost:8790/_start · téléphone http://" + (process.env.LAN_IP || "IP-du-mac") + ":8790/_start"));
