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
  program: [{ key: "blind" }, { key: "demi" }, { key: "proche" }, { key: "pareil" }, { key: "paroles" }, { key: "repas" }, { key: "stars", x2: true }, { key: "qdlf" }, { key: "reveal" }],
  blind: [{ file: "a.mp3", start: 1, len: 20, title: "ZZBLINDTITRE", artist: "ZZBLINDARTISTE", year: 1937, born: ["j2"], bips: [[3.21, 4.56]] }],
  demi: [{ file: "b.mp3", title: "ZZDEMITITRE", artist: "ZZDEMIARTISTE", artists: ["zzdemialias"] }], suggest_decoys: ["Un autre titre", "Encore un autre", "Et un de plus"],
  stars: [{ name: "ZZSTARNOM", clues: ["Elle chante", "Elle est née un 11 décembre"], date: "12-11", date_fr: "11 décembre", for: "j5" }],
  proche: [{ q: "Combien de marches ?", answer: 76543, unit: "marches", fact: "ZZFAITSECRET" }], pareil: [{ q: "Un plat", groups: [["ZZGROUPESECRET", "zzsynonyme", "zzjamaistape"], ["Dinde"]] }],
  paroles: [{ file: "c.mp3", title: "Une chanson", artist: "Quelqu'un", start: 1, end: 20, hide: 1, mode: "sans", lines: [{ t: 2, text: "Le hibou attend" }, { t: 6, text: "ZZPAROLEUN ZZPAROLEDEUX dort" }, { t: 11, text: "Il neige" }] }],
  qdlf: ["Qui se perd avec un GPS ?"],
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
for (const [i, j] of J.entries()) { await st(j); ok((await rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids.blind, p_step: "main", p_value: { text: i < 6 ? "zzblindtitre" : "aucune idee" } }, j)).title === i < 6, `${j} répond au blind`); }
ok((await rpc("noel_soiree_answer", { p_token: tok.j0, p_item: ids.blind, p_step: "main", p_value: { text: "zzblindartiste" } }, "j0")).artist === true, "l'artiste s'ajoute au titre");
ok((await rpc("noel_soiree_answer", { p_token: tok.j0, p_item: ids.blind, p_step: "main", p_value: { text: "encore" } }, "j0")).error === "taken", "tout trouvé : plus rien à envoyer");
for (const j of J) await st(j);
leaks(a0, ["1937", "ZZBLINDTITRE", "ZZBLINDARTISTE", '"titles"', '"solution"'], "blind : ni année ni solution avant la fin");
leaks(a0, ['"bips"', "[3.21", "3.21,", "4.56]"], "blind : les moments du titre chanté ne vont jamais aux téléphones");
ok(JSON.stringify(((await rpc("noel_soiree_state", { p_token: tok.admin })).state.game.media || {}).bips) === "[[3.21,4.56]]", "la télé reçoit les moments où couper le titre");
await ctl("next"); await ctl("next");               // bonus
a0 = since();
for (const [i, j] of J.entries()) { await st(j); await rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids.blind, p_step: "bonus", p_value: { member: mid[i % 2 ? "j2" : "j1"] } }, j); }
leaks(a0, ["1937"], "blind bonus : année cachée");
await ctl("next");
const rv = await st("j3"); ok(String(rv.state?.game?.solution?.year) === "1937", "année révélée à la fin du bonus");
await ctl("next");

// ---- 0,1 seconde ----
a0 = since();
await ctl("open", { item: ids.demi });
const dAns = (j, step, v) => rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids.demi, p_step: step, p_value: v }, j);
for (let p = 0; p < 3; p++) {
  for (const j of J) await st(j);
  if (p === 2) { ok((await dAns("j1", "p2", { text: "zzdemititr" })).title === true, "0,1 s : trouvé, faute tolérée"); await dAns("j4", "p2", { text: "faux" }); }
  else { await dAns("j4", "p" + p, { text: "rien du tout" }); await dAns("j5", "p" + p, { pass: true }); }
  leaks(a0, ["ZZDEMITITRE", "ZZDEMIARTISTE", "zzdemialias", "\"titles\"", "\"artists\""], "0,1 s : rien avant la révélation", null);
  { const o = JSON.stringify((await st("j6")).state.game); ok(!o.includes("rien du tout") && o.includes('"grid"'), "0,1 s : les cases, jamais ce que les autres ont tapé"); }
  if (p < 2) { const r = await ctl("next", { step: "p" + p, item: ids.demi }); ok(r.step === "p" + (p + 1), "0,1 s : extrait suivant " + JSON.stringify(r)); ok((await ctl("next", { step: "p" + p, item: ids.demi })).error === "closed", "0,1 s : jamais deux fois"); }
}
const cat = await rpc("noel_soiree_catalogue", { p_token: tok.j1 }, "j1");
ok((cat.list || []).length >= 4 && cat.list.some(t => t.startsWith("ZZDEMITITRE")), "0,1 s : catalogue avec leurres");
ok((await ctl("reveal_song")).step === "answer", "0,1 s : révéler");
ok(String((await st("j1")).state?.game?.solution?.title) === "ZZDEMITITRE", "titre révélé après les paliers");
await ctl("next");

// ---- Le plus proche ----
a0 = since();
await ctl("open", { item: ids.proche });
const qAns = (g, j, v) => rpc("noel_soiree_answer", { p_token: tok[j], p_item: ids[g], p_step: "main", p_value: v }, j);
for (const [i, j] of J.entries()) if (i < 9) ok(JSON.stringify(await qAns("proche", j, { n: 40001 + i * 1000 })) === '{"ok":true}', `${j} donne un nombre, réponse muette`);
await qAns("proche", "j0", { n: 76543 });   // changer d'avis
ok(!!(await qAns("proche", "j9", { n: "abc" })).error, "le plus proche : un texte est refusé");
for (const j of J) await st(j);
leaks(a0, ["76543"], "le plus proche : ni réponse ni nombre des autres", "j3");
leaks(a0, ["ZZFAITSECRET"], "le plus proche : le fait reste caché");
for (const j of J) for (const s of seen.slice(a0).filter(s => s.who === j)) for (const [i, k] of J.entries()) if (i && k !== j && s.text.includes(String(40001 + i * 1000))) ok(false, `FUITE : le nombre de ${k} vu par ${j}`);
ok((await st("j3")).state.game.in.length === 9, "le plus proche : qui a répondu, sans le nombre");
await ctl("next");
{ const g = (await st("j0")).state.game; ok(Number(g.solution.answer) === 76543 && g.solution.rows.length === 9, "le plus proche : tout s'affiche à la réponse"); ok(Number(g.my_points) >= 15, "le plus proche : pile = 10 + 5, reçu " + g.my_points); ok(Object.keys(g.pts).length === 4, "le plus proche : quatre joueurs marquent"); }
ok((await qAns("proche", "j2", { n: 76543 })).error === "closed", "le plus proche : fermé après la réponse");
await ctl("next");

// ---- Les paroles ----
a0 = since();
await ctl("open", { item: ids.paroles });
for (const [i, j] of J.entries()) if (i < 9) ok(JSON.stringify(await qAns("paroles", j, { text: i ? "zzfaux" + i + " dort" : "zzbrouillon" })) === '{"ok":true}', `${j} écrit la phrase, réponse muette`);
await qAns("paroles", "j0", { text: "zzparoleun zzparoledeux dort" });   // changer d'avis
for (const j of J) await st(j);
leaks(a0, ["ZZPAROLEUN", "ZZPAROLEDEUX", '"cut"', '"media"', "c.mp3"], "les paroles : ni la phrase ni le morceau avant la réponse");
{ const t = JSON.stringify((await rpc("noel_soiree_state", { p_token: tok.admin })).state.game); ok(!t.includes("ZZPAROLE") && t.includes('"cut"'), "les paroles : la télé a les moments, pas la phrase"); }
await ctl("next");
for (const j of J) await st(j);
for (const j of J) for (const s of seen.slice(a0).filter(s => s.who === j)) for (const [i, k] of J.entries()) if (i && k !== j && s.text.includes("zzfaux" + i)) ok(false, `FUITE : la phrase de ${k} vue par ${j}`);
{ const g = (await st("j0")).state.game; ok(Number(g.my_points) >= 15 && g.solution.rows.length === 9, "les paroles : phrase juste = 10 + 5, reçu " + g.my_points); }
ok((await qAns("paroles", "j9", { text: "dort" })).error === "closed", "les paroles : fermé après la réponse");
await ctl("next");

// ---- Tous pareil ----
a0 = since();
await ctl("open", { item: ids.pareil });
const mots = ["zzsynonyme", "Dinde", "la dinde", "dindes", "zzrepunique", "Dinde", "chapon", "chapons", "zzautre"];
for (const [i, j] of J.entries()) if (mots[i]) ok(JSON.stringify(await qAns("pareil", j, { text: mots[i] })) === '{"ok":true}', `${j} écrit sa réponse, réponse muette`);
for (const j of J) await st(j);
leaks(a0, ["zzjamaistape"], "tous pareil : les synonymes prévus restent cachés (les réponses à toucher sont publiques)");
for (const s of seen.slice(a0)) { if (s.who !== "j4" && s.text.includes("zzrepunique")) ok(false, `FUITE : la réponse de j4 vue par ${s.who}`); if (s.who !== J[0] && s.text.includes("zzsynonyme")) ok(false, `FUITE : la réponse de ${J[0]} vue par ${s.who}`); }
await ctl("next");
{ const G = () => st("j1").then(r => r.state.game); let g = await G(); const d = g.groups.find(x => x.label === "Dinde");
  ok(d && d.players.length === 4 && Number(g.my_points) >= 8, "tous pareil : quatre « dinde » ensemble, " + JSON.stringify(g.groups));
  ok(!JSON.stringify(g.groups).includes('"k"'), "tous pareil : pas de clé interne chez un joueur");
  ok((await rpc("noel_soiree_control", { p_token: tok.j0, p_group: grp, p_action: "merge", p_args: { from: "a", to: "b" } }, "j0")).error === "denied", "tous pareil : un joueur ne réunit rien");
  const k = async t => (await adminState()).state.game.groups.find(x => x.label.toLowerCase().includes(t)).k, sum = async () => Number((await db.query("select coalesce(sum(delta),0) s from noel_soiree_points where item_id = $1", [ids.pareil])).rows[0].s);
  const avant = await sum(); await ctl("merge", { from: await k("chapon"), to: await k("dinde") }); g = await G();
  ok(g.groups[0].players.length === 6 && await sum() > avant, "tous pareil : réunir recompte les points");
  await ctl("regroup"); g = await G(); ok(g.groups[0].players.length === 4 && await sum() === avant, "tous pareil : regrouper revient en arrière, points compris");
  await ctl("hide_group", { k: await k("zzautre"), on: true }); a0 = since(); await st("j2"); leaks(a0, ["zzautre"], "tous pareil : réponse cachée"); }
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

// ---- Missions accomplies, carnet, soupçons ----
for (const j of J.slice(0, 8)) await rpc("noel_soiree_mission_done", { p_token: tok[j], p_done: true, p_note: "fait !" }, j);
const car = await rpc("noel_soiree_carnet", { p_token: tok.j0 }, "j0");
ok(car.ok && car.players.length === 9 && !("missions" in car), "le carnet : les neuf autres, aucune mission");
const pid = Object.fromEntries((await db.query("select id, label from noel_soiree_players where soiree_id=(select id from noel_soirees where group_id=$1)", [grp])).rows.map(r => [r.label, r.id]));
for (const j of J) { const c = await rpc("noel_soiree_carnet", { p_token: tok[j] }, j); for (const p of c.players.slice(0, 2)) ok((await rpc("noel_soiree_note", { p_token: tok[j], p_target: p.id, p_text: "ZZNOTE" + j + "." }, j)).ok, "texte libre enregistré"); }
a0 = since(); for (const j of J) { await st(j); await rpc("noel_soiree_carnet", { p_token: tok[j] }, j); }
for (const s of seen.slice(a0)) for (const x of s.text.match(/ZZNOTE\w+/g) || []) if (x !== "ZZNOTE" + s.who) ok(false, `FUITE : ${x} lu par ${s.who}`);
ok((await adminState()).notes.length === 20, "l'animateur lit les vingt textes");
ok((await rpc("noel_soiree_judge", { p_token: tok.j0, p_guesser: pid["Léa"], p_target: pid.Hugo, p_found: true }, "j0")).error === "denied", "un joueur ne valide rien");
ok((await rpc("noel_soiree_react", { p_token: tok.j1, p_emoji: "🔥" }, "j1")).ok === true, "réaction envoyée");

// ---- Clôture du carnet, révélations, classement, podium ----
await ctl("close_carnet");
ok((await rpc("noel_soiree_mission_done", { p_token: tok.j9, p_done: true, p_note: "x" }, "j9")).error === "closed", "carnet fermé : plus de mission accomplie");
ok((await rpc("noel_soiree_note", { p_token: tok.j0, p_target: pid.Hugo, p_text: "x" }, "j0")).error === "closed", "carnet fermé : plus de texte");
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
ok((await rpc("noel_wrapped_me", { p_token: tok.j0 }, "j0")).error === "wait", "cartes : fermées tant que la télécommande ne les a pas envoyées (après la soirée)");
ok((await rpc("noel_soiree_control", { p_token: tok.j0, p_group: grp, p_action: "cards", p_args: {} }, "j0")).error === "denied", "cartes : l'envoi est réservé à l'administrateur");
ok((await ctl("cards", { on: true })).ok === true, "cartes : envoyées");
for (const j of J) { const w = await rpc("noel_wrapped_me", { p_token: tok[j] }, j); ok(w.ok === true && !("backstage" in w), `${j} : carte perso sans coulisse`); }
ok(!seen.some(s => s.fn === "noel_wrapped_me" && /"price"|"paid"/.test(s.text)), "aucun montant dans les cartes");
const W = await rpc("noel_wrapped", { p_token: tok.admin, p_group: grp });
ok(W.ok === true, "Wrapped administrateur");
ok(!("backstage" in W.wrapped), "coulisses fermées avant l'ouverture des listes (règle 1)");
ok(W.wrapped.soiree?.champion === pod[0].title ? true : typeof W.wrapped.soiree?.champion === "string", "champion dans le Wrapped");


// ---- Wrapped plus : exclus, trophées, chiffres d'ensemble, cartes (migration 2027-02-01) ----
{
  await db.exec("reset role");
  await db.query("insert into noel_group_members(group_id, member_id) values ($1,$2)", [grp, adm]);
  await db.query("insert into noel_wrapped_skip(member_id, scope) values ($1,'all'), ($2,'usage')", [mid.j8, adm]);
  await db.query("update noel_groups set opens_at = now() - interval '1 hour' where id = $1", [grp]);
  const gift = async (who, title, price, store) => (await db.query("insert into noel_gifts(owner_id, title, price, image_url, store) values ($1,$2,$3,$4,$5) returning id", [who, title, price, "https://img.test/" + title.replace(/\W/g, "") + ".jpg", store])).rows[0].id;
  const g = {};
  for (let i = 0; i < 12; i++) await gift(mid.j0, "Idee zero " + i, 20 + i, i % 2 ? "amazon.fr" : "autre.fr");
  g.top0 = await gift(mid.j0, "Grosse idee zero", 625, "autre.fr");
  for (let i = 0; i < 3; i++) await gift(mid.j1, "Idee un " + i, 10, "amazon.fr");
  g.one = await gift(mid.j2, "Seule idee deux", 40, "x.fr");
  for (let i = 0; i < 5; i++) await gift(mid.j8, "Idee EXCLUE " + i, 999, "amazon.fr");   // liste d'une personne exclue : ne compte nulle part
  await db.query("insert into noel_list_reactions(owner_id, member_id, emoji, reacted_at) values ($1,$2,'🎉',now()), ($1,$3,'🔥',now()), ($1,$4,'🎉',now())", [mid.j0, mid.j1, mid.j2, mid.j8]);
  await db.query("insert into noel_claims(gift_id, claimed_by, member_id, claimed_at) values ($1,'Hugo',$2, now()), ($3,'Zoé',$4, now() - interval '1 day')", [g.top0, mid.j1, g.one, mid.j8]);
  for (const [who, n] of [[mid.j0, 5], [mid.j1, 3], [adm, 40]]) for (let i = 0; i < n; i++) await db.query("insert into noel_usage(member_id, sess, kind, name, n, info) values ($1,'s','visit',null,null,'{\"os\":\"ios\"}'::jsonb)", [who]);
  await db.query("insert into noel_usage(member_id, sess, kind, name, n) values ($1,'s','screen','liste:autre',600), ($1,'s','screen','liste:moi',300), ($2,'s','screen','liste:autre',80000)", [mid.j0, adm]);
  await db.query("insert into noel_usage(member_id, sess, at, kind, info) values ($1,'n', date_trunc('day', now()) + interval '3 hours', 'visit', '{}'::jsonb), ($1,'n', date_trunc('day', now()) + interval '4 hours', 'visit', '{}'::jsonb), ($1,'n', date_trunc('day', now()) + interval '2 hours', 'visit', '{}'::jsonb)", [mid.j3]);

  await db.query("insert into noel_gifts(owner_id, title, created_at) values ($1, 'UN CASQUE DONT JE DONNERAI LE LIEN DEMAIN', now() - interval '17 days')", [mid.j1]);
  await db.query("update noel_members set created_at = now() - interval '30 days' where id = $1", [mid.j1]);

  const WP = (await rpc("noel_wrapped", { p_token: tok.admin, p_group: grp })).wrapped, T = WP.trophies;
  const txt = JSON.stringify(WP);
  ok(!txt.includes("Zoé") && !txt.includes("EXCLUE") && !txt.includes("999"), "exclus : ni leur prénom, ni leurs idées, ni leurs prix dans le Wrapped");
  ok(WP.plus.ideas === 18 && WP.rewind.ideas === 18, "exclus : leurs idées ne sont pas comptées (" + WP.plus.ideas + ")");
  ok(!WP.plus.faces.some(f => f.name === "Zoé"), "exclus : pas dans les visages");
  ok(T.length === 10 && new Set(T.map(x => x.id)).size === 10 && !T.some(x => x.id === mid.j8), "trophées : un par personne présente, aucun pour un exclu");
  ok(new Set(T.filter(x => x.key !== "honor").map(x => x.key)).size === T.filter(x => x.key !== "honor").length, "trophées : jamais deux fois le même " + JSON.stringify(T.map(x => x.key)));
  ok(T.find(x => x.id === mid.j0)?.key === "luxury", "trophée : 71 € l'idée en moyenne " + JSON.stringify(T.find(x => x.id === mid.j0)));
  const late = T.find(x => x.id === mid.j1);
  ok(late?.key === "promise" && late.days === 17 && late.gift.includes("CASQUE") && late.fact.includes("17 jours"), "trophée : la plus longue attente " + JSON.stringify(late));
  ok(T.find(x => x.id === mid.j2)?.key === "minimal", "trophée : une seule idée = minimaliste");
  ok((await db.query("select noel_wrapped_hm(93) a, noel_wrapped_hm(60) b, noel_wrapped_hm(119) c, noel_wrapped_hm(59) d")).rows.map(r => [r.a, r.b, r.c, r.d].join("|"))[0] === "1 h 33|1 h 00|1 h 59|59 min", "durées : 93 min = 1 h 33");
  const row = WP.table.find(x => x.id === mid.j0), rk = WP.ranks;
  ok(row.ideas === rk.ideas.rows[0].n && row.sum === rk.sum.rows[0].n && WP.table.reduce((a, x) => a + x.ideas, 0) === WP.rewind.ideas && WP.table.reduce((a, x) => a + x.sum, 0) === WP.plus.sum, "chiffres : tableau, concours et totaux disent la même chose");
  ok(!rk.photos && !rk.stickers, "concours : ni photos (copies automatiques comptées), ni stickers (plafond de 12)");
  ok(T.every(x => x.title && x.fact && x.emoji), "trophées : chacun a un titre, un fait et un emoji");
  ok(WP.plus.devices.visits === 8 + 3, "usage : sans l'administrateur (" + WP.plus.devices.visits + " visites)");
  ok(WP.plus.screens.other === 10 && WP.plus.screens.mine === 5, "usage : les écrans de l'administrateur ne comptent pas");
  ok(WP.plus.sum === (12 * 20 + 66) + 625 + 30 + 40, "total des souhaits : sans les exclus (" + WP.plus.sum + ")");
  ok(WP.plus.amazon === 6 + 3, "magasins : Amazon compté (" + WP.plus.amazon + ")");
  ok(WP.plus.mosaic.length > 0 && WP.plus.mosaic.every(u => u.startsWith("https://")), "mosaïque : images https seulement");
  ok(WP.rewind.reactions === 2, "réactions : celle d'un exclu n'est pas comptée (" + WP.rewind.reactions + ")");
  ok(WP.backstage && WP.backstage.first.by === "Hugo", "coulisses : la prise d'un exclu n'apparaît pas (" + JSON.stringify(WP.backstage && WP.backstage.first) + ")");
  ok(WP.backstage.top && typeof WP.backstage.top.of === "number", "coulisses : ★ très envie en nombres");
  ok(!/"paid"|"price_paid"/.test(txt), "Wrapped : aucun prix payé");
  ok(JSON.stringify(await rpc("noel_wrapped_me", { p_token: tok.j8 }, "j8")).includes("excluded"), "carte : un exclu n'en a pas");
  const c0 = await rpc("noel_wrapped_me", { p_token: tok.j0 }, "j0");
  ok(c0.ok === true && c0.trophy && c0.trophy.key === "luxury", "carte : mon trophée " + JSON.stringify(c0.trophy));
  let closed = false; try { await rpc("noel_wrapped_skips", { p_id: mid.j8, p_scope: "all" }, "j0"); } catch (e) { closed = true; }
  ok(closed, "la liste des exclus n'est pas lisible par la page");
  let closed2 = false; try { await db.exec("reset role; set role anon"); await db.query("select * from noel_wrapped_skip"); } catch (e) { closed2 = true; } finally { await db.exec("reset role"); }
  ok(closed2, "table des exclus fermée");
  await db.query("delete from noel_group_members where group_id = $1 and member_id = $2", [grp, adm]);
}

// ---- Wrapped : deviner avant la révélation ----
{
  const quiz = (q, who = "admin") => rpc("noel_wrapped_quiz", { p_token: tok[who], p_group: grp, p_quiz: q }, who), vote = (j, id, key = "ideas") => rpc("noel_wrapped_vote", { p_token: tok[j], p_key: key, p_member: id }, j);
  const opts = J.slice(0, 5).map(j => ({ id: mid[j], name: j }));
  await ctl("screen", { screen: "wrapped" });
  ok((await quiz({ key: "ideas", text: "Qui ?", options: opts }, "j0")).error === "denied", "question : un joueur ne la pose pas");
  ok((await vote("j0", mid.j1)).error === "closed", "vote : fermé tant que la question n'est pas posée");
  ok((await quiz({ key: "ideas", text: "Qui ?", options: opts })).ok === true, "question posée");
  const from = since();
  for (const j of J.slice(0, 4)) ok((await vote(j, mid[j === "j3" ? "j1" : "j0"])).ok === true, j + " vote");
  ok((await vote("j3", mid.j2)).ok === true, "vote : on peut changer");
  ok((await vote("j4", mid.j9)).error === "invalid", "vote : seulement un nom proposé");
  ok((await quiz({ key: "ideas", text: "Qui ?", options: opts })).same === true, "question reposée : les votes restent");
  const q1 = (await st("j5")).state.quiz; ok(q1.n === 4 && q1.of === 10 && !q1.closed, "compteur : 4 sur 10 " + JSON.stringify(q1));
  for (const j of J) await st(j);
  leaks(from, ['"answer"', '"tally"', '"found"'], "question ouverte : ni réponse ni décompte sur les téléphones");
  ok((await quiz({ key: "ideas", answer: [mid.j0] })).ok === true, "révélation");
  const s2 = (await st("j5")).state; ok(s2.quiz.closed && s2.quiz.found.length === 3 && s2.quiz.tally[0].n === 3 && s2.quiz_scores[mid.j0] === 1 && !s2.quiz_scores[mid.j3], "3 ont trouvé, scores des devins " + JSON.stringify(s2.quiz_scores));
  ok((await quiz({ key: "ideas", answer: [mid.j0] })).same === true && (await st("j5")).state.quiz_scores[mid.j0] === 1, "révélation répétée : comptée une fois");
  ok((await vote("j6", mid.j0)).error === "closed", "vote : trop tard après la révélation");
  await quiz({}); ok(!(await st("j5")).state.quiz, "question refermée");
  ok((await quiz({ key: "ideas", text: "Qui ?", options: opts })).same === true && !(await st("j5")).state.quiz, "retour en arrière : pas de seconde chance");
  await quiz({ restart: true }); ok(!(await st("j5")).state.quiz_scores && (await db.query("select count(*)::int n from noel_wrapped_votes")).rows[0].n === 0, "reprendre au début : tout est effacé");
  let shut = false; try { await db.exec("reset role; set role anon"); await db.query("select * from noel_wrapped_votes"); } catch (e) { shut = true; } finally { await db.exec("reset role"); } ok(shut, "table des votes fermée");
}

// ---- Remise à zéro ----
await rpc("noel_soiree_phase", { p_token: tok.admin, p_group: grp, p_phase: "soiree" });
const rs = await rpc("noel_soiree_reset", { p_token: tok.admin, p_group: grp, p_force: true });
ok(rs.ok === true, "remise à zéro : " + JSON.stringify(rs));
ok((await db.query("select count(*)::int n from noel_soiree_points")).rows[0].n === 0, "remise à zéro : registre vide");

// ---- Soirée plus : annuler, équipes, vote du public (migration 2027-01-31) ----
await rpc("noel_soiree_phase", { p_token: tok.admin, p_group: grp, p_phase: "soiree" });
ok((await ctl("undo")).error === "nothing", "annuler : rien à annuler au départ");
await ctl("screen", { screen: "antenne" });
const sc0 = JSON.stringify((await rpc("noel_soiree_state", { p_token: tok.admin, p_v: null })).board.map(b => b.score));
await ctl("undo");
const o1 = await ctl("open", { game: "blind" });
ok(o1.ok === true, "plus : ouverture d'un blind " + JSON.stringify(o1));
let sx = (await rpc("noel_soiree_state", { p_token: tok.admin, p_v: null }));
const itemB = sx.state.game.item;
await rpc("noel_soiree_answer", { p_token: tok.j0, p_item: itemB, p_step: "main", p_value: { text: "zzblindtitre" } }, "j0");
await ctl("next");
const und = await ctl("undo");
ok(und.ok === true && und.undone === "next", "annuler : le « Suivant » est défait " + JSON.stringify(und));
sx = await rpc("noel_soiree_state", { p_token: tok.admin, p_v: null });
ok(sx.state.game && sx.state.game.step === "main" && JSON.stringify(sx.board.map(b => b.score)) === sc0, "annuler : retour à la question, points retirés");
ok((await ctl("undo")).ok === true, "annuler : l'ouverture elle-même s'annule");
sx = await rpc("noel_soiree_state", { p_token: tok.admin, p_v: null });
ok(!sx.state.game && (await db.query("select count(*)::int n from noel_soiree_answers where item_id = $1", [itemB])).rows[0].n === 0, "annuler une ouverture : réponses effacées");
ok((await rpc("noel_soiree_control", { p_token: tok.j0, p_group: grp, p_action: "undo", p_args: {} }, "j0")).error === "denied", "annuler : réservé à l'administrateur");

ok((await ctl("teams_draw", { n: 2 })).ok === true, "équipes : tirage");
sx = await rpc("noel_soiree_state", { p_token: tok.admin, p_v: null });
const tl = sx.state.teams.list;
ok(tl.length === 2 && tl.reduce((a, t) => a + t.players.length, 0) === 10 && tl.every(t => typeof t.score === "number" && t.rank >= 1), "équipes : 2 équipes, 10 joueurs, scores et rangs");
const sj = await rpc("noel_soiree_state", { p_token: tok.j0, p_v: null }, "j0");
ok(sj.me && sj.me.team && typeof sj.me.team.name === "string", "équipes : mon équipe sur mon téléphone");
ok((await ctl("teams_move", { player: tl[0].players[0], team: 1 })).ok === true, "équipes : déplacer un joueur");
ok((await ctl("teams_draw", { n: 9 })).ok === true, "équipes : n borné à 4");
ok((await ctl("teams_off")).ok === true && !((await rpc("noel_soiree_state", { p_token: tok.admin, p_v: null })).state.teams), "équipes : retirées");

ok((await ctl("open", { game: "picto" })).error !== undefined, "Pictionary retiré : rien à ouvrir");
ok(!(await adminState()).items?.some(i => i.game === "picto"), "Pictionary retiré : aucun élément");
for (const f of ["noel_soiree_state_base", "noel_soiree_control_do", "noel_soiree_titles_base", "noel_soiree_reset_base"]) {
  let blocked = false; try { await db.exec("reset role; set role anon"); await db.query(`select public.${f}(${f === "noel_soiree_titles_base" ? "1" : f === "noel_soiree_state_base" ? "'x'" : f === "noel_soiree_reset_base" ? "'x',1" : "'x',1,'next'"})`); } catch (e) { blocked = true; } finally { await db.exec("reset role"); }
  ok(blocked, `droits : ${f} fermée au public`);
}
await rpc("noel_soiree_reset", { p_token: tok.admin, p_group: grp, p_force: true });
ok((await db.query("select (select count(*) from noel_soiree_votes)+(select count(*) from noel_soiree_undo) n")).rows[0].n == 0, "remise à zéro : votes et annulations effacés");
await rpc("noel_soiree_phase", { p_token: tok.admin, p_group: grp, p_phase: "soiree" });

// ---- Charge : 10 téléphones + télé + télécommande, sondage à plein régime pendant 5 s simulées ----
await ctl("screen", { screen: "antenne" });
const t0 = performance.now(); let n = 0, worst = 0;
for (let tour = 0; tour < 10; tour++) { const t1 = performance.now(); for (const j of J) { await rpc("noel_soiree_state", { p_token: tok[j], p_v: null }, j); n++; } await rpc("noel_soiree_state", { p_token: tok.admin, p_v: null }); n++; worst = Math.max(worst, performance.now() - t1); }
const per = (performance.now() - t0) / n;
console.log(`  charge : ${n} lectures, ${per.toFixed(1)} ms chacune en moyenne, pire tour de 11 lectures : ${worst.toFixed(0)} ms (PGlite, un seul processus : très pessimiste)`);
ok(per < 150, "lecture d'état sous 150 ms en moyenne");

console.log(fails ? `\nÉCHEC : ${fails} problème(s) sur ${checks} contrôles` : `\nOK : ${checks} contrôles, aucune fuite`);
process.exit(fails ? 1 : 0);
