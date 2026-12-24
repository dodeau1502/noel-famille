// Contrôles automatiques de la refonte, sur le banc d'essai (données simulées, aucune base réelle) :
// 1. Géométrie des listes décorées : position et taille de chaque accroche ([data-anc]) et de chaque sticker, par rapport au cadre .pal,
//    pour les 25 thèmes (stickers anciens sans accroche, puis accrochés), sur téléphone et ordinateur, sur la liste d'un autre et sur la sienne.
//    Tolérance 0,5 px. Un écart = des stickers qui bougent chez la famille.
// 2. Règle de la surprise : sur SA liste (et l'accueil, et « Ce que voit ma famille »), la page doit être identique, que des cadeaux soient pris ou non.
// node design/essai/controles.mjs --ref   → écrit la référence (design/essai/geometrie-ref.json), à faire sur la version d'avant
// node design/essai/controles.mjs         → compare à la référence et vérifie la règle 1 ; code de sortie 1 en cas d'écart
import fs from "node:fs"; import path from "node:path"; import {start, HERE, sleep} from "./chrome.mjs";
const REF = path.join(HERE, "geometrie-ref.json"), TOL = 0.5, ANC_MAX = {cv:4};
const r1only = process.argv.includes("--regle1");   // seulement la règle de la surprise (rapide)
const writeRef = process.argv.includes("--ref"), only = process.argv.find(a => a.startsWith("--seul="))?.slice(7);
const [part, parts] = (process.argv.find(a => a.startsWith("--part="))?.slice(7) || "0/1").split("/").map(Number);   // --part=0/4 … 3/4 : quatre lots en même temps
let nCas = 0;
const C = await start({port:8891 + part * 10, dbg:9334 + part * 10});
const fails = [];

/* ---------- 1. Géométrie ---------- */
if(!r1only) await C.open({route:"style", settle:2500});
const THEMES = r1only ? {} : JSON.parse(await C.evaluate("JSON.stringify(THEMES)"));
const MESURE = `(() => { const pal = document.querySelector(".pal.styled") || document.querySelector(".pal"); if(!pal) return null; const P = pal.getBoundingClientRect();
  const r = e => { const b = e.getBoundingClientRect(); return [b.left - P.left, b.top - P.top, b.width, b.height].map(v => Math.round(v * 10) / 10); };
  return {pal:[P.width, P.height].map(v => Math.round(v * 10) / 10), anc:[...pal.querySelectorAll("[data-anc]")].map(e => [e.dataset.anc, ...r(e)]),
    stk:[...document.querySelectorAll(".pal .sp, .stz .sp")].map(e => [e.className.replace(/\\s+/g, " ").trim(), ...r(e)]),
    gifts:[...pal.querySelectorAll(".gift")].map(e => [e.dataset.id || e.id || "", ...r(e)])}; })()`;
// Les cas : liste de Maman vue par Dorian (boutons « Je l'offre »), et la liste de Dorian vue par lui-même (boutons « Modifier »)
const LISTES = [{nom:"autre", id:2, route:"liste/2"}, {nom:"sienne", id:1, route:"liste/1"}];
const cas = [];
for(const [t, st] of Object.entries(THEMES)) cas.push({nom:t, st});
cas.push({nom:"banc-1", st:{c:"rouge", f:"etoiles", s:[{e:"⭐", x:90, y:5, z:2, r:10}, {e:"🎅", x:10, y:40, z:3, r:-10}, {k:"b", t:"J'adore !", x:70, y:75, z:2, r:0}]}});
cas.push({nom:"banc-avec-texte", st:{c:"vert", f:"flocons", ti:"Ma super liste", m:"Merci à tous, je vous aime fort !", ca:1, cd:1, s:[{e:"🎄", x:8, y:3, z:2, r:0}, {k:"p", t:"Pas de chaussettes svp", x:80, y:30, z:2, r:5}]}});
async function measure(L, w, st, essai = 1){
  try{ await C.open({styles:{[L.id]:st}, route:L.route, w, settle:1800}); await C.closeWindows(); await sleep(300); return await C.evaluate(MESURE); }
  catch(e){ if(essai < 3){ await sleep(1000); return measure(L, w, st, essai + 1); } throw e; }   // Chrome qui décroche : on recommence
}
const res = {};
if(!r1only) for(const L of LISTES) for(const w of ["tel", "pc"]) for(const c of cas){
  if(only && !c.nom.includes(only) || nCas++ % parts !== part) continue;
  const k1 = `${L.nom}|${w}|${c.nom}|anciens`; res[k1] = await measure(L, w, c.st);
  // Variante accrochée : chaque sticker reçoit une accroche présente dans la page (couverture, sections, cartes), au plus 2 par accroche (4 sur la couverture)
  const ancs = (res[k1]?.anc || []).map(a => a[0]), used = {};
  const s = (c.st.s || []).map((x, i) => { const a = ancs.find((n, j) => j >= i % Math.max(1, ancs.length) && (used[n] || 0) < (ANC_MAX[n] || 2)) || ancs.find(n => (used[n] || 0) < (ANC_MAX[n] || 2));
    if(!a) return x; used[a] = (used[a] || 0) + 1; return {...x, a, y:(x.y || 0) % 20}; });
  res[`${L.nom}|${w}|${c.nom}|accroches`] = await measure(L, w, {...c.st, s});
  process.stdout.write(".");
}
if(writeRef){ fs.writeFileSync(REF, JSON.stringify(res)); console.log(`\nréférence écrite : ${Object.keys(res).length} cas → ${REF}`); }
else{
  const ref = JSON.parse(fs.readFileSync(REF, "utf8"));
  const diff = (a, b, where) => { if(!a || !b){ if(a !== b) fails.push(`${where} : cadre absent`); return; }
    for(const part of ["anc", "stk"]){ if(a[part].length !== b[part].length){ fails.push(`${where} : ${part} ${a[part].length} → ${b[part].length}`); continue; }
      a[part].forEach((x, i) => { const y = b[part][i]; const d = [1, 2, 3, 4].map(j => Math.abs(x[j] - y[j])); if(Math.max(...d) > TOL) fails.push(`${where} : ${part} ${x[0]} [${x.slice(1)}] → [${y.slice(1)}]`); }); } };
  for(const k of Object.keys(ref)) if(k in res) diff(ref[k], res[k], k);
}

/* ---------- 2. Règle de la surprise ---------- */
const NORM = `(() => { const a = document.getElementById("app").cloneNode(true); a.querySelectorAll("[data-autofocus]").forEach(e => e.removeAttribute("data-autofocus")); return a.innerHTML; })()`;
const R1 = [
  {nom:"Dorian, sa liste", sc:{who:"dorian"}, route:"liste/1"},
  {nom:"Dorian, accueil", sc:{who:"dorian"}, route:""},
  {nom:"Dorian, ce que voit ma famille", sc:{who:"dorian"}, route:"liste/1", act:`(document.querySelector("[data-famview]") || (document.querySelector("[data-more]")?.click(), document.querySelector('[data-wn-act="famview"]')))?.click()`},
  {nom:"Maman, sa liste", sc:{who:"maman", beta:"0", feats:"all"}, route:"liste/2"},
  {nom:"Léa, sa liste", sc:{who:"lea", beta:"0", feats:"all"}, route:"liste/3"},
  {nom:"Mamie (simple), sa liste", sc:{who:"mamie", beta:"0", feats:"all"}, route:"liste/4"},
];
if(!writeRef && !only) for(const t of R1){
  // Deux essais : un écart dû au chargement (une ligne arrivée un peu tard) ne se reproduit pas ; une vraie fuite, si
  let html = [];
  for(let essai = 0; essai < 2 && (essai === 0 || html[0] !== html[1]); essai++){
    html = [];
    for(const pris of ["1", "0"]){
      await C.open({sc:{...t.sc, pris}, route:t.route, settle:3000}); await C.closeWindows();
      if(t.act){ await C.evaluate(t.act + "; true"); await sleep(800); }
      html.push(await C.evaluate(NORM));
    }
  }
  if(html[0] !== html[1]){ let i = 0; while(html[0][i] === html[1][i]) i++;
    fails.push(`règle 1 — ${t.nom} : la page change selon ce qui est pris, vers « …${html[0].slice(Math.max(0, i - 80), i + 80)}… »`); }
  else process.stdout.write("✓");
}
// Témoin : sur la liste gérée (Jules, gérée par Dorian), ce qui est pris DOIT se voir (sinon le contrôle ne prouverait rien)
if(!writeRef && !only){
  const h = [];
  for(const pris of ["1", "0"]){ await C.open({sc:{who:"dorian", pris}, route:"liste/7", settle:3000}); h.push(await C.evaluate(NORM)); }
  if(h[0] === h[1]) fails.push("témoin : la liste gérée de Jules ne change pas selon ce qui est pris (le banc ne simule plus les prises)");
}
console.log("");
if(fails.length){ console.log(`${fails.length} écart(s) :\n` + fails.slice(0, 80).map(f => "  ✗ " + f).join("\n")); C.stop(); process.exit(1); }
console.log(writeRef ? "ok" : "Tout est conforme : géométrie identique à la référence, règle de la surprise respectée.");
C.stop(); process.exit(0);
