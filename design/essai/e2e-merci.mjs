// Essai de bout en bout de « Mon merci » : VRAI serveur Deno (server/main.ts) + VRAIE base (PGlite, schema.sql) reliés par un faux PostgREST
// qui exécute chaque /rpc/<fonction> avec le rôle de la clé reçue (service_role ou anon), donc les droits sont réellement éprouvés.
//   node design/essai/e2e-merci.mjs [sans-droits]      (sans-droits : retire la migration 2027-01-09 pour reproduire la panne)
import { readFileSync } from "node:fs";
import http from "node:http";
import { spawn } from "node:child_process";
const base = "/Users/dodo/.npm/_npx/da5c1b6ea715e8b4/node_modules/@electric-sql/pglite/dist/";
const { PGlite } = await import(base + "index.js");
const { pgcrypto } = await import(base + "contrib/pgcrypto.js");
const db = new PGlite({ extensions: { pgcrypto } });
for (const r of ["anon", "authenticated", "service_role", "noel_owner", "backup_reader"]) await db.exec(`create role ${r}`);
await db.exec("create schema if not exists extensions; create extension if not exists pgcrypto with schema extensions; set search_path = public, extensions;");
let schema = readFileSync("supabase/schema.sql", "utf8");
if (process.argv[2] === "sans-droits") schema = schema.slice(0, schema.indexOf("-- ===== 2027-01-09-noel-merci-droits"));
schema = schema.replace(/^.*(cron\.|net\.http|create extension[^;]*(pg_cron|pg_net)).*$/gmi, m => m.trim().endsWith(";") ? "" : m);
await db.exec(schema);
await db.exec("grant usage on schema public, extensions to anon, authenticated, service_role");
const fail = m => { console.log("ÉCHEC :", m); cleanup(); process.exit(1); };
const ok = m => console.log("ok  ", m);

// Faux PostgREST
const shim = http.createServer((req, res) => {
  let b = ""; req.on("data", c => b += c); req.on("end", async () => {
    const fn = req.url.split("/").pop(), a = b ? JSON.parse(b) : {};
    const role = (req.headers.authorization || "").includes("SERVICE") ? "service_role" : "anon";
    try {
      await db.exec(`reset role; set role ${role}; set search_path = public, extensions`);
      const keys = Object.keys(a), args = keys.map((k, i) => `${k} => $${i + 1}`).join(", ");
      const r = await db.query(`select to_jsonb(public.${fn}(${args})) as v`, keys.map(k => a[k]));
      res.setHeader("content-type", "application/json"); res.end(JSON.stringify(r.rows[0].v));
    } catch (e) { res.statusCode = /permission denied/.test(e.message) ? 403 : 404; res.end(JSON.stringify({ message: e.message })); }
    finally { await db.exec("reset role"); }
  });
});
await new Promise(r => shim.listen(8791, "127.0.0.1", r));
const srv = spawn("deno", ["run", "--allow-all", "server/main.ts"], { env: { ...process.env, PORT: "8792", INTERNAL_PORT: "8793", POSTGREST_URL: "http://127.0.0.1:8791",
  SUPABASE_URL: "http://127.0.0.1:8791", SUPABASE_ANON_KEY: "ANON", SUPABASE_SERVICE_ROLE_KEY: "SERVICE", APP_ENV: "production" }, stdio: ["ignore", "ignore", "inherit"] });
function cleanup() { srv.kill(); shim.close(); }
for (let i = 0; i < 40; i++) { try { if ((await fetch("http://127.0.0.1:8792/healthz")).ok) break; } catch (_) {} await new Promise(r => setTimeout(r, 250)); }

// Comptes et session (comme la page : via le relais public, avec la clé anon)
await db.exec("insert into noel_members(name, login) values ('Essai Merci', 'essai-merci'), ('Essai Donneur', 'essai-donneur')");
const tok = (await db.query("select noel_new_session(id) as t from noel_members where login = 'essai-merci'")).rows[0].t;
const rpc = async (fn, body) => { const r = await fetch("http://127.0.0.1:8792/rest/v1/rpc/" + fn, { method: "POST", headers: { "content-type": "application/json", apikey: "ANON", authorization: "Bearer ANON" }, body: JSON.stringify(body) }); return { status: r.status, j: await r.json().catch(() => null) }; };
const gif = Buffer.concat([Buffer.from("GIF89a"), Buffer.alloc(80_000, 7)]);                  // ~80 Ko
const aud = Buffer.concat([Buffer.from([0x1a, 0x45, 0xdf, 0xa3]), Buffer.alloc(60_000, 9)]);   // ~60 Ko

let r = await rpc("noel_thanks_save", { p_token: tok, p_member: null, p_kind: "gif", p_data: gif.toString("base64"), p_mime: "" });
r.j && r.j.ok ? ok("enregistrement du GIF par le relais public") : fail("save gif " + JSON.stringify(r));
const gid = r.j.id;
r = await rpc("noel_thanks_save", { p_token: tok, p_member: null, p_kind: "audio", p_data: aud.toString("base64"), p_mime: "audio/mp4" });
r.j && r.j.ok ? ok("enregistrement du vocal (audio/mp4, comme l'iPhone)") : fail("save audio " + JSON.stringify(r));
const aid = r.j.id;
r = await rpc("noel_thanks_mine", { p_token: tok, p_member: null });
r.j.gif === gid && r.j.audio === aid && r.j.mime === "audio/mp4" ? ok("noel_thanks_mine rend les identifiants") : fail("mine " + JSON.stringify(r));

for (const [nom, id, type, buf] of [["GIF", gid, "image/gif", gif], ["vocal", aid, "audio/mp4", aud]]) {
  const x = await fetch("http://127.0.0.1:8792/merci/" + id);
  const body = Buffer.from(await x.arrayBuffer());
  if (x.status !== 200) fail(`/merci/<${nom}> répond ${x.status} (attendu 200)`);
  if (x.headers.get("content-type") !== type) fail(`${nom} : type ${x.headers.get("content-type")}`);
  if (!body.equals(buf)) fail(`${nom} : octets différents (${body.length} au lieu de ${buf.length})`);
  ok(`/merci/<${nom}> sert exactement les mêmes octets (${body.length}) en ${type}`);
}
// Vocal WAV de 20 s (441 Ko, ce que enregistre la page) : passe le relais (1 Mo au plus) et la base, revient octet pour octet
const wavb = Buffer.concat([Buffer.from("RIFF"), Buffer.alloc(4), Buffer.from("WAVE"), Buffer.alloc(441_000 - 12, 3)]);
r = await rpc("noel_thanks_save", { p_token: tok, p_member: null, p_kind: "audio", p_data: wavb.toString("base64"), p_mime: "audio/wav" });
r.status === 200 && r.j && r.j.ok ? ok("vocal WAV de 441 Ko enregistré par le relais public") : fail("save wav " + r.status + " " + JSON.stringify(r.j));
{ const x = await fetch("http://127.0.0.1:8792/merci/" + r.j.id); const body = Buffer.from(await x.arrayBuffer());
  x.status === 200 && x.headers.get("content-type") === "audio/wav" && body.equals(wavb) ? ok("/merci/<wav> sert les 441 Ko exacts en audio/wav") : fail("wav servi : " + x.status + " " + x.headers.get("content-type") + " " + body.length); }
// Jamais lisible par l'API publique, jamais relayé
r = await rpc("noel_thanks_get", { p_id: gid }); r.status === 403 ? ok("noel_thanks_get refusé par le relais public (403)") : fail("noel_thanks_get exposé : " + r.status);
const direct = await fetch("http://127.0.0.1:8791/rpc/noel_thanks_get", { method: "POST", headers: { authorization: "Bearer ANON" }, body: JSON.stringify({ p_id: gid }) });
direct.status === 403 ? ok("anon n'a pas le droit d'exécuter noel_thanks_get en base") : fail("anon peut lire noel_thanks_get : " + direct.status);
(await fetch("http://127.0.0.1:8792/merci/" + "0".repeat(24))).status === 404 ? ok("identifiant inconnu : 404") : fail("inconnu");
// Diagnostics : le vrai serveur vérifie la session par noel_home (base réelle), refuse un type inconnu, accepte un signalement valide
const dg = (b) => fetch("http://127.0.0.1:8792/functions/v1/noel-diag", { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify(b) });
(await dg({ token: tok, kind: "thx-img", info: "abc123" })).status === 200 ? ok("noel-diag accepte un signalement d'un membre connecté") : fail("diag valide refusé");
(await dg({ token: "faux", kind: "thx-img" })).status === 403 ? ok("noel-diag refuse une session inconnue (403)") : fail("diag sans session accepté");
(await dg({ token: tok, kind: "nimporte-quoi" })).status === 400 ? ok("noel-diag refuse un type inconnu (400)") : fail("diag type libre accepté");
for (const f of ["noel-music", "noel-gif"]) { const j = await (await fetch("http://127.0.0.1:8792/functions/v1/" + f)).json(); j.on === false ? ok(f + " : éteint sans clé, la page le sait") : fail(f); }
console.log("TOUT PASSE"); cleanup(); process.exit(0);
