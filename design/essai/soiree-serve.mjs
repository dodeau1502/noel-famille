// Banc d'essai de la soirée : sert site/ avec une VRAIE base (PGlite, schema.sql) derrière /rest/v1/rpc/*, une soirée déjà préparée
// (6 joueurs, jeux, missions) et des jetons de session. Usage : node design/essai/soiree-serve.mjs  puis http://127.0.0.1:8790/_tokens
import { readFileSync } from "node:fs";
import http from "node:http";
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
const names = ["Léa", "Hugo", "Papi", "Emma", "Mathis", "Johanne"];
const toks = {};
await db.exec("reset role");
const adm = (await db.query("insert into noel_members(name, login, is_admin) values ('Dorian','dorian',true) returning id")).rows[0].id;
toks.admin = (await db.query("select noel_new_session($1) t", [adm])).rows[0].t;
const ms = [];
for (const [i, n] of names.entries()) { const id = (await db.query("insert into noel_members(name, login) values ($1,$2) returning id", [n, "j" + i])).rows[0].id; ms.push(id); toks["j" + i] = (await db.query("select noel_new_session($1) t", [id])).rows[0].t; }
const grp = (await db.query("insert into noel_groups(name) values ('TUC') returning id")).rows[0].id;
for (const id of ms) await db.query("insert into noel_group_members(group_id, member_id) values ($1,$2)", [grp, id]);
const content = { opens_at: "2026-12-25T00:00:00+01:00",
  players: names.map((n, i) => ({ label: n, members: ["j" + i] })),
  program: [{ key: "blind", at: "20:00" }, { key: "demi", at: "20:30" }, { key: "repas" }, { key: "stars", at: "22:15", x2: true }, { key: "picto", x2: true }, { key: "reveal", at: "23:30" }],
  blind: [{ file: "a.mp3", start: 1, len: 20, title: "Le pénitencier", artist: "Johnny Hallyday", year: 1964, born: ["j2"], choices: ["Le pénitencier — Johnny Hallyday", "Alexandrie Alexandra — Claude François", "Je t'attends — Mylène", "Salut — Joe Dassin"] }],
  demi: [{ file: "b.mp3", title: "Alexandrie Alexandra", artist: "Claude François", aliases: ["cloclo"] }], suggest_decoys: ["Le Lac du Connemara"],
  stars: [{ name: "Une star", clues: ["Elle chante", "Elle est née un 11 décembre"], date: "12-11", date_fr: "11 décembre", for: "j5" }],
  qdlf: ["Qui se perd avec un GPS ?"], picto: ["renne"],
  missions: names.map((n, i) => ({ text: "Faire dire « bûche » à {cible} (" + i + ")", public: "Faire dire « bûche » à quelqu'un (" + i + ")", level: "moyen" })).concat([{ text: "Leurre", public: "Un leurre", level: "facile", decoy: true }]) };
await db.query("select noel_soiree_setup($1,$2,$3::jsonb)", [toks.admin, grp, JSON.stringify(content)]);
await db.query("select noel_soiree_phase($1,$2,'soiree')", [toks.admin, grp]);
await db.query("select noel_soiree_assign_missions($1,'\"hasard\"')", [toks.admin]);
const types = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".woff2": "font/woff2", ".json": "application/json", ".webmanifest": "application/json", ".svg": "image/svg+xml" };
http.createServer(async (req, res) => {
  const u = new URL(req.url, "http://x");
  if (u.pathname === "/_tokens") { res.setHeader("content-type", "application/json"); return res.end(JSON.stringify({ ...toks, group: grp })); }
  if (u.pathname.startsWith("/rest/v1/rpc/")) {
    let b = ""; for await (const c of req) b += c;
    const fn = u.pathname.split("/").pop(), a = b ? JSON.parse(b) : {};
    try {
      await db.exec("reset role; set role anon; set search_path = public, extensions");
      const keys = Object.keys(a), args = keys.map((k, i) => `${k} => $${i + 1}${typeof a[k] === "object" && a[k] !== null ? "::jsonb" : ""}`).join(", ");
      const r = await db.query(`select to_jsonb(public.${fn}(${args})) as v`, keys.map(k => typeof a[k] === "object" && a[k] !== null ? JSON.stringify(a[k]) : a[k]));
      res.setHeader("content-type", "application/json"); res.end(JSON.stringify(r.rows[0].v));
    } catch (e) { res.statusCode = 404; res.end(JSON.stringify({ message: e.message })); } finally { await db.exec("reset role"); }
    return;
  }
  let p = u.pathname === "/" ? "/index.html" : u.pathname;
  try { let d = readFileSync(join("site", p)); if (extname(p) === ".html") d = Buffer.from(d.toString().replaceAll("__SUPABASE_ANON_KEY__", "ANON").replaceAll("__VAPID_PUBLIC_KEY__", "")); res.setHeader("content-type", types[extname(p)] || "application/octet-stream"); res.end(d); }
  catch { res.statusCode = 404; res.end("non"); }
}).listen(8790, "127.0.0.1", () => console.log("prêt http://127.0.0.1:8790"));
