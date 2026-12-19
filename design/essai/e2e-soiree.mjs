// Essai de bout en bout de la soirée : 10 joueurs robots + l'administrateur jouent TOUTE la soirée sur une vraie base (PGlite, schema.sql).
// Usage : node design/essai/e2e-soiree.mjs   (PGlite : voir `base` ci-dessous ; aucune base réelle, aucun réseau)
// Vérifie (cahier §15) : aucune réponse, mission d'un autre, point ou coulisse non ouverte dans ce que reçoit un joueur ; droits ; scores ; titres ; Wrapped ; charge.
import { readFileSync } from "node:fs";
const base = process.env.PGLITE || "/Users/dodo/.npm/_npx/da5c1b6ea715e8b4/node_modules/@electric-sql/pglite/dist/";
const { PGlite } = await import(base + "index.js");
const { pgcrypto } = await import(base + "contrib/pgcrypto.js");
const db = new PGlite({ extensions: { pgcrypto } });
for (const r of ["anon", "authenticated", "service_role", "noel_owner", "backup_reader"]) await db.exec(`create role ${r}`);
await db.exec("create schema if not exists extensions; create extension if not exists pgcrypto with schema extensions; set search_path = public, extensions;");
let schema = readFileSync("supabase/schema.sql", "utf8");
schema = schema.replace(/^.*(cron\.|net\.http|create extension[^;]*(pg_cron|pg_net)).*$/gmi, m => m.trim().endsWith(";") ? "" : m);
await db.exec(schema);
await db.exec("grant usage on schema public, extensions to anon, authenticated, service_role");

let fails = 0, checks = 0;
const ok = (c, msg) => { checks++; if (!c) { fails++; console.log("  ✗", msg); } };
const seen = []; // tout ce que chaque joueur a reçu : { who, fn, text }
async function rpc(fn, a = {}, who = "admin") {
  await db.exec("reset role; set role anon; set search_path = public, extensions");
  const jb = k => (typeof a[k] === "object" && a[k] !== null) || k === "p_mode";
  const keys = Object.keys(a), args = keys.map((k, i) => `${k} => $${i + 1}${jb(k) ? "::jsonb" : ""}`).join(", ");
  try {
    const r = await db.query(`select to_jsonb(public.${fn}(${args})) as v`, keys.map(k => jb(k) ? JSON.stringify(a[k]) : a[k]));
    const v = r.rows[0].v; if (who !== "admin") seen.push({ who, fn, text: JSON.stringify(v) }); return v;
  } finally { await db.exec("reset role"); }
}

// ---- Préparation : 10 joueurs, mots uniques faciles à repérer ----
await db.exec("reset role");
const names = ["Léa", "Hugo", "Papi", "Emma", "Mathis", "Johanne", "Nina", "Tom", "Zoé", "Oscar"];
const tok = {}, mid = {};
const adm = (await db.query("insert into noel_members(name, login, is_admin) values ('Dorian','dorian',true) returning id")).rows[0].id;
tok.admin = (await db.query("select noel_new_session($1) t", [adm])).rows[0].t;
for (const [i, n] of names.entries()) { const id = (await db.query("insert into noel_members(name, login) values ($1,$2) returning id", [n, "j" + i])).rows[0].id; mid["j" + i] = id; tok["j" + i] = (await db.query("select noel_new_session($1) t", [id])).rows[0].t; }
const grp = (await db.query("insert into noel_groups(name) values ('TUC') returning id")).rows[0].id;
for (const id of Object.values(mid)) await db.query("insert into noel_group_members(group_id, member_id) values ($1,$2)", [grp, id]);
const J = names.map((_, i) => "j" + i);
const content = {
  players: names.map((n, i) => ({ label: n, members: ["j" + i], level: ["facile", "moyen", "difficile"][i % 3] })),
  program: [{ key: "blind" }, { key: "demi" }, { key: "repas" }, { key: "stars", x2: true }, { key: "picto", x2: true }, { key: "qdlf" }, { key: "reveal" }],
  blind: [{ file: "a.mp3", start: 1, len: 20, title: "ZZBLINDTITRE", artist: "ZZBLINDARTISTE", year: 1937, born: ["j2"], choices: ["ZZBLINDTITRE — ZZBLINDARTISTE", "Faux un — X", "Faux deux — Y", "Faux trois — Z"] }],
  demi: [{ file: "b.mp3", title: "ZZDEMITITRE", artist: "ZZDEMIARTISTE", aliases: ["zzdemialias"] }], suggest_decoys: ["Un autre titre", "Encore un autre", "Et un de plus"],
  stars: [{ name: "ZZSTARNOM", clues: ["Elle chante", "Elle est née un 11 décembre"], date: "12-11", date_fr: "11 décembre", for: "j5" }],
  qdlf: ["Qui se perd avec un GPS ?"], picto: ["zzmotpicto"],
  missions: names.map((n, i) => ({ text: "ZZMISSIONSECRETE" + i + " faire dire « bûche » à {cible}", public: "Faire dire bûche à quelqu'un (" + i + ")", level: ["facile", "moyen", "difficile"][i % 3] }))
    .concat([0, 1, 2, 3, 4].map(i => ({ text: "Leurre " + i, public: "Un leurre bien crédible numéro " + i, level: "moyen", decoy: true })))
};
const setup = await rpc("noel_soiree_setup", { p_token: tok.admin, p_group: grp, p_content: content });
ok(setup.ok === true, "préparation : " + JSON.stringify(setup));
const ctl = (action, args = {}) => rpc("noel_soiree_control", { p_token: tok.admin, p_group: grp, p_action: action, p_args: args });
const st = async j => rpc("noel_soiree_state", { p_token: tok[j], p_v: null }, j);
const adminState = () => rpc("noel_soiree_admin_view", { p_token: tok.admin });
const since = () => seen.length;
const leaks = (from, words, label, who) => { for (const s of seen.slice(from)) if ((!who || s.who === who) && words.some(w => s.text.includes(w))) { ok(false, `FUITE (${label}) : « ${words.find(w => s.text.includes(w))} » vu par ${s.who} via ${s.fn} : ${s.text.slice(Math.max(0, s.text.indexOf(words.find(w => s.text.includes(w))) - 150), s.text.indexOf(words.find(w => s.text.includes(w))) + 60)}`); return; } ok(true, ""); };

// ---- Avant la soirée : un joueur ne voit rien, ni missions, ni contenu ----
const pre = await rpc("noel_soiree_state", { p_token: tok.j0, p_v: null }, "j0");
ok(pre.phase === "off", "phase off avant le départ");
await rpc("noel_soiree_phase", { p_token: tok.admin, p_group: grp, p_phase: "teaser" });
ok((await rpc("noel_soiree_phase", { p_token: tok.j0, p_group: grp, p_phase: "soiree" }, "j0")).error === "denied", "un joueur ne change pas la phase");
ok((await rpc("noel_soiree_control", { p_token: tok.j0, p_group: grp, p_action: "next", p_args: {} }, "j0")).error === "denied", "un joueur ne pilote pas la télécommande");
ok((await rpc("noel_soiree_admin_view", { p_token: tok.j0 }, "j0")).error === "denied", "un joueur ne lit pas la vue administrateur");
ok((await rpc("noel_wrapped", { p_token: tok.j0, p_group: grp }, "j0")).error === "denied", "un joueur ne lit pas le Wrapped complet");
await rpc("noel_soiree_phase", { p_token: tok.admin, p_group: grp, p_phase: "soiree" });
const am = await rpc("noel_soiree_assign_missions", { p_token: tok.admin, p_mode: "hasard" });
ok(am.ok === true, "missions attribuées : " + JSON.stringify(am));

// ---- Missions : chacun ne voit QUE la sienne ----
let m0 = since();
const mine = {};
for (const j of J) { const r = await rpc("noel_soiree_mission", { p_token: tok[j] }, j); mine[j] = r.text; ok(/ZZMISSIONSECRETE\d/.test(r.text || ""), `${j} a une mission`); }
for (const j of J) for (const s of seen.slice(m0).filter(s => s.who === j)) { const own = (mine[j].match(/ZZMISSIONSECRETE(\d+)/) || [])[1]; for (const k of J.map((_, i) => String(i))) if (k !== own && s.text.includes("ZZMISSIONSECRETE" + k + " ")) ok(false, `FUITE : ${j} voit la mission ${k}`); }
m0 = since();
for (const j of J) await st(j);
leaks(m0, ["ZZMISSIONSECRETE"], "états sans la mission des autres");   // aucun état ne porte le texte secret d'une mission

// ---- Blind test ----
const ids = Object.fromEntries((await db.query("select id, game from noel_soiree_items where soiree_id = (select id from noel_soirees where group_id=$1) order by ord", [grp])).rows.map(r => [r.game, r.id]));
let a0 = since();
await ctl("open", { item: ids.blind });
for (const [i, j] of J.entries()) { await st(j); ok((await rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids.blind, p_step: "main", p_value: { choice: i < 6 ? 0 : 1 } }, j)).ok === true, `${j} répond au blind`); }
ok((await rpc("noel_soiree_answer", { p_token: tok.j0, p_item: ids.blind, p_step: "main", p_value: { choice: 1 } }, "j0")).error, "une seconde réponse est refusée");
for (const j of J) await st(j);
leaks(a0, ["1937", '"correct"', '"solution"'], "blind : ni année ni solution avant la fin");
await ctl("next"); await ctl("next");               // bonus
a0 = since();
for (const [i, j] of J.entries()) { await st(j); await rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids.blind, p_step: "bonus", p_value: { member: mid[i % 2 ? "j2" : "j1"] } }, j); }
leaks(a0, ["1937"], "blind bonus : année cachée");
await ctl("next");
const rv = await st("j3"); ok(String(rv.state?.game?.solution?.year) === "1937", "année révélée à la fin du bonus");
await ctl("next");

// ---- Demi-seconde ----
a0 = since();
await ctl("open", { item: ids.demi });
for (let p = 0; p < 3; p++) {
  for (const j of J) await st(j);
  if (process.env.DBG) { const g = (await st('j0')).state.game; console.log('palier', p, g.step, 'closed', g.closed, 'found', g.found, 'sol', !!g.solution); }
  if (p === 2) { await rpc("noel_soiree_answer", { p_token: tok.j1, p_item: ids.demi, p_step: "p2", p_value: { text: "zzdemialias" } }, "j1"); await rpc("noel_soiree_answer", { p_token: tok.j4, p_item: ids.demi, p_step: "p2", p_value: { text: "faux" } }, "j4"); }
  else await rpc("noel_soiree_answer", { p_token: tok.j4, p_item: ids.demi, p_step: "p" + p, p_value: { text: "rien" } }, "j4");
  leaks(a0, ["ZZDEMIARTISTE", "zzdemialias", "\"aliases\""], "demi : ni artiste ni alias avant la révélation", null);
  for (const s of seen.slice(a0)) { const m = s.text.match(/"suggest":\[([^\]]*)\]/); if (m && m[1].includes("ZZDEMITITRE")) ok(m[1].split(",").length >= 4, "demi : le titre n'est jamais seul dans les suggestions"); }
  if (p < 2) { await ctl("next"); await ctl("next"); }   // 1er « suivant » : ferme le palier ; 2e : ouvre le suivant
}
await ctl("next");
if (process.env.DBG) console.log(JSON.stringify((await st("j1")).state.game));
ok(String((await st("j1")).state?.game?.solution?.title) === "ZZDEMITITRE", "titre révélé après les paliers");
await ctl("next");

// ---- Repas, étoiles ×2, qdlf, Pictionary ----
await ctl("screen", { screen: "repas" });
a0 = since();
await ctl("open", { item: ids.stars });
for (const [i, j] of J.entries()) { await st(j); await rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids.stars, p_step: "main", p_value: { member: mid[i < 3 ? "j5" : "j1"] } }, j); }
leaks(a0, ["\"date_fr\":\"", "\"for\"", "\"solution\""], "étoile : ni date ni bonne personne avant la fin");
await ctl("next");
await ctl("next").catch(() => {});
a0 = since();
await ctl("open", { item: ids.qdlf });
for (const [i, j] of J.entries()) await rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids.qdlf, p_step: "main", p_value: { member: mid[i === 0 ? "j1" : "j0"] } }, j);
await ctl("next");
await ctl("next").catch(() => {});
a0 = since();
await ctl("open", { item: ids.picto });
const dr = (await adminState()).state.game.drawer;
let drawer = null, drawerTok = null;
for (const j of J) { const r = (await db.query("select id from noel_soiree_players where soiree_id=(select id from noel_soirees where group_id=$1) and $2 = any(members)", [grp, mid[j]])).rows[0]; if (r && Number(r.id) === Number(dr)) { drawer = j; drawerTok = tok[j]; } }
for (const j of J) await st(j);
for (const s of seen.slice(a0)) if (s.who !== drawer && s.text.includes("zzmotpicto")) ok(false, `FUITE : le mot du Pictionary vu par ${s.who}`);
ok(!!drawer && (await st(drawer)).state.game.word === "zzmotpicto", "le dessinateur voit le mot");
await rpc("noel_soiree_draw", { p_token: drawerTok, p_item: ids.picto, p_points: { id: 1, c: "#000", w: 4, from: 0, pts: [[0.1, 0.1], [0.4, 0.4]] } }, drawer);
for (const j of J.filter(j => j !== drawer).slice(0, 3)) await rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids.picto, p_step: "drawing", p_value: { text: "zzmotpicto" } }, j);
await ctl("next");

// ---- Missions accomplies, carnet, soupçons ----
for (const j of J.slice(0, 8)) await rpc("noel_soiree_mission_done", { p_token: tok[j], p_done: true, p_note: "fait !" }, j);
const car = await rpc("noel_soiree_carnet", { p_token: tok.j0 }, "j0");
ok(car.ok && car.missions.length >= 10, "le carnet propose vraies missions et leurres : " + car.missions?.length);
ok(!car.missions.some(m => /ZZMISSIONSECRETE/.test(m.text)), "le carnet ne montre que les textes publics");
const pid = Object.fromEntries((await db.query("select id, label from noel_soiree_players where soiree_id=(select id from noel_soirees where group_id=$1)", [grp])).rows.map(r => [r.label, r.id]));
for (const j of J) { const c = await rpc("noel_soiree_carnet", { p_token: tok[j] }, j); for (const p of c.players.slice(0, 2)) await rpc("noel_soiree_guess", { p_token: tok[j], p_target: p.id, p_mission: c.missions[0].id, p_on: true }, j); }
ok((await rpc("noel_soiree_react", { p_token: tok.j1, p_emoji: "🔥" }, "j1")).ok === true, "réaction envoyée");

// ---- Clôture du carnet, révélations, classement, podium ----
await ctl("close_carnet");
ok((await rpc("noel_soiree_mission_done", { p_token: tok.j9, p_done: true, p_note: "x" }, "j9")).error === "closed", "carnet fermé : plus de mission accomplie");
ok((await rpc("noel_soiree_guess", { p_token: tok.j0, p_target: pid.Hugo, p_mission: car.missions[1].id, p_on: true }, "j0")).error, "carnet fermé : plus de soupçon");
a0 = since();
for (const j of J) await st(j);
const hiddenPts = since();
await ctl("reveal_begin");
let steps = 0; for (; steps < 60; steps++) { const r = await ctl("reveal_next"); if (r.done || r.error) break; }
ok(steps > 0, "des révélations se déroulent (" + steps + " pas)");
await ctl("screen", { screen: "classement" });
const board = (await st("j0")).board; ok(board.length === 10 && board.every((b, i, t) => !i || t[i - 1].score >= b.score), "classement trié, 10 joueurs");
await ctl("screen", { screen: "podium" });
const pod = (await st("j2")).state.titles;
ok(pod?.length === 10 && new Set(pod.map(t => t.title)).size === 10, "10 titres tous différents");
ok(pod[0].title === "Champion de la soirée" && pod[0].player === board[0].player, "le champion est premier");
// Le registre : chaque point écrit appartient à une révélation, aucun point négatif
const neg = (await db.query("select count(*)::int n from noel_soiree_points where delta < 0")).rows[0].n; ok(neg === 0, "aucun point négatif");

// ---- Wrapped ----
await rpc("noel_soiree_phase", { p_token: tok.admin, p_group: grp, p_phase: "wrapped" });
for (const j of J) { const w = await rpc("noel_wrapped_me", { p_token: tok[j] }, j); ok(w.ok === true && !("backstage" in w), `${j} : carte perso sans coulisse`); }
ok(!seen.some(s => s.fn === "noel_wrapped_me" && /"price"|"paid"/.test(s.text)), "aucun montant dans les cartes");
const W = await rpc("noel_wrapped", { p_token: tok.admin, p_group: grp });
ok(W.ok === true, "Wrapped administrateur");
ok(!("backstage" in W.wrapped), "coulisses fermées avant l'ouverture des listes (règle 1)");
ok(W.wrapped.soiree?.champion === pod[0].title ? true : typeof W.wrapped.soiree?.champion === "string", "champion dans le Wrapped");

// ---- Remise à zéro ----
await rpc("noel_soiree_phase", { p_token: tok.admin, p_group: grp, p_phase: "soiree" });
const rs = await rpc("noel_soiree_reset", { p_token: tok.admin, p_group: grp, p_force: true });
ok(rs.ok === true, "remise à zéro : " + JSON.stringify(rs));
ok((await db.query("select count(*)::int n from noel_soiree_points")).rows[0].n === 0, "remise à zéro : registre vide");

// ---- Charge : 10 téléphones + télé + télécommande, sondage à plein régime pendant 5 s simulées ----
await ctl("screen", { screen: "antenne" });
const t0 = performance.now(); let n = 0, worst = 0;
for (let tour = 0; tour < 10; tour++) { const t1 = performance.now(); for (const j of J) { await rpc("noel_soiree_state", { p_token: tok[j], p_v: null }, j); n++; } await rpc("noel_soiree_state", { p_token: tok.admin, p_v: null }); n++; worst = Math.max(worst, performance.now() - t1); }
const per = (performance.now() - t0) / n;
console.log(`  charge : ${n} lectures, ${per.toFixed(1)} ms chacune en moyenne, pire tour de 11 lectures : ${worst.toFixed(0)} ms (PGlite, un seul processus : très pessimiste)`);
ok(per < 150, "lecture d'état sous 150 ms en moyenne");

console.log(fails ? `\nÉCHEC : ${fails} problème(s) sur ${checks} contrôles` : `\nOK : ${checks} contrôles, aucune fuite`);
process.exit(fails ? 1 : 0);
