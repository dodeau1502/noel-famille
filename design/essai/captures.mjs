// Captures de toutes les pages et variantes, sur le banc d'essai (serve.mjs, données simulées, aucune base réelle).
// node design/essai/captures.mjs <étiquette> [filtre]       → design/captures/v4/<étiquette>/ (JPEG, mesures.json, index.html)
// node design/essai/captures.mjs --compare <avant> <après>  → design/captures/v4/compare-<avant>-<après>.html
// Chrome installé sur la machine, piloté par son protocole de débogage (aucun téléchargement). Animations réduites pour des images stables.
import fs from "node:fs"; import path from "node:path"; import {start, HERE, HELPERS, W, sleep} from "./chrome.mjs";
const OUT = path.resolve(HERE, "../captures/v4");
const esc = s => String(s).replace(/[&<>"]/g, c => ({"&":"&amp;", "<":"&lt;", ">":"&gt;", '"':"&quot;"}[c]));

/* ---------- Comparaison ---------- */
if(process.argv[2] === "--compare"){
  const [a, b] = process.argv.slice(3), A = JSON.parse(fs.readFileSync(path.join(OUT, a, "mesures.json"))), B = JSON.parse(fs.readFileSync(path.join(OUT, b, "mesures.json")));
  const rows = Object.keys({...A, ...B}).map(k => { const x = A[k] || {}, y = B[k] || {};
    const d = (f, lab, better) => x[f] == null || y[f] == null || x[f] === y[f] ? "" : `<span class="${(y[f] < x[f]) === better ? "ok" : "ko"}">${lab} ${x[f]} → ${y[f]}</span>`;
    return `<section><h2>${esc(k)}</h2><p>${[d("premier", "1er contenu", true), d("hauteur", "hauteur", true), d("tailles", "tailles de texte", true), d("boutons", "boutons", true)].join(" ")}${y.erreurs && y.erreurs.length ? `<span class="ko">erreurs : ${esc(y.erreurs.join(" | "))}</span>` : ""}${y.debord ? `<span class="ko">déborde</span>` : ""}</p>
      <div class="two"><figure><figcaption>${esc(a)}</figcaption>${x.img ? `<img loading="lazy" src="${a}/${x.img}">` : "—"}</figure><figure><figcaption>${esc(b)}</figcaption>${y.img ? `<img loading="lazy" src="${b}/${y.img}">` : "—"}</figure></div></section>`; });
  fs.writeFileSync(path.join(OUT, `compare-${a}-${b}.html`), page(`${a} → ${b}`, rows.join("")));
  console.log("écrit", path.join(OUT, `compare-${a}-${b}.html`)); process.exit(0);
}
function page(title, body){
  return `<!doctype html><meta charset="utf-8"><title>${esc(title)}</title><style>body{font:14px system-ui;margin:16px;background:#f4f1ea}section{margin:0 0 28px}h2{font-size:15px;margin:0 0 4px}
  .two{display:flex;gap:16px;align-items:flex-start}figure{margin:0;max-width:48%}figure img{max-width:100%;border:1px solid #ccc;background:#fff}figcaption{color:#666}
  .ok{color:#17663f;margin-right:10px}.ko{color:#a3122a;margin-right:10px}.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(220px,1fr));gap:14px}.grid a{color:#222;text-decoration:none}.grid img{width:100%;border:1px solid #ccc;background:#fff}</style><h1>${esc(title)}</h1>${body}`;
}

/* ---------- Plan des captures ---------- */
// Chaque capture : nom, scénario (paramètres de /_s), route, largeur, thème, et éventuellement une action avant la capture.
const shots = [];
const add = (name, o) => shots.push({name, sc:{}, route:"", w:"tel", theme:"light", ...o});
const both = (name, o) => { for(const w of ["tel", "pc"]) for(const theme of ["light", "dark"]) add(`${name}.${w}.${theme === "light" ? "clair" : "sombre"}`, {...o, w, theme}); };
const phone = (name, o) => { for(const theme of ["light", "dark"]) add(`${name}.tel.${theme === "light" ? "clair" : "sombre"}`, {...o, theme}); };
// Avant connexion
for(const [n, act] of [["entree-prenom", ""], ["entree-code", `fill("login","Léa")`], ["entree-premier-code", `fill("login","Mamie")`], ["entree-code-reinitialise", `fill("login","Papi")`],
  ["entree-bloque", `fill("login","Bloqué")`], ["entree-code-faux", `fill("login","Léa"); await wait(600); fill("pin","0000")`]]) phone(n, {out:true, act});
add("entree-installation.tel.clair", {out:true, route:"installation"});
add("entree-installation.pc.clair", {out:true, route:"installation", w:"pc"});
add("entree-prenom.pc.clair", {out:true, w:"pc"});
// Dorian : administrateur, bêta-testeur, gère Jules
both("accueil.dorian", {});
both("ma-liste.dorian", {route:"liste/1"});
both("liste-autre-decoree.dorian", {route:"liste/2"});
// Fond en photo (claire, puis sombre) : le thème suit la photo, plaques en verre dépoli (8 décembre 2026)
for(const [n, id] of [["claire", "aaaaaaaaaaaaaaaaaaaaaaaa"], ["sombre", "bbbbbbbbbbbbbbbbbbbbbbbb"]])
  both("fond-photo-" + n + ".dorian", {route:"liste/2", act:`await fetch("/_deco", {method:"POST", body:JSON.stringify({id:2, style:{c:"rose", p:"elegante", fm:"etiquette", sp:"guirlande", h:"Festive 🎄🎅", m:"Merci la famille", cd:{l:"Mon anniversaire", d:"2027-08-08"}, bg:"${id}", cs:"m", s:[{k:"e", e:"🍓", x:92, y:2, z:2, r:0}]}})}); facesAt = 0; await load(); await wait(1500); render(); await wait(600)`});
both("liste-autre-simple.dorian", {route:"liste/5"});
both("liste-geree.dorian", {route:"liste/7"});
both("joffre.dorian", {route:"offre", act:`document.querySelectorAll("details.fold").forEach(d => d.open = true)`});
phone("joffre-deplie.dorian", {route:"offre", act:`document.querySelectorAll("details.fold, details.ogift").forEach(d => d.open = true)`});
phone("joffre-filtre.dorian", {route:"offre", act:`click('[data-ofilt="0"]')`});
both("profil.dorian", {route:"profil"});
phone("profil-fiche.dorian", {route:"profil/fiche"});
both("gestion.dorian", {route:"gerer"});
both("ajouter-1.dorian", {route:"ajouter"});
both("ajouter-2.dorian", {route:"ajouter", act:`fill("q","Pull en laine vert"); await wait(900)`});
phone("ajouter-lien.dorian", {route:"ajouter", act:`fill("q","https://www.exemple.fr/casque-audio"); await wait(3500)`});
both("modifier.dorian", {route:"modifier/2"});
both("famille.dorian", {route:"famille"});
both("fiche-personne.dorian", {route:"famille/5"});
phone("fiche-enfant.dorian", {route:"famille/7"});
phone("fiche-maman.dorian", {route:"famille/2"});
phone("ajouter-personne.dorian", {route:"famille/ajouter"});
phone("groupes.dorian", {route:"famille/groupes"});
both("beta.dorian", {route:"beta"});
phone("createur.dorian", {route:"createur"});
phone("salle-machines.dorian", {route:"createur/stats"});
phone("privee.dorian", {route:"privee"});
phone("livre.dorian", {route:"livre"});
phone("autre-liste.dorian", {route:"liste/1/12"});
phone("code.dorian", {route:"code"});
phone("idee.dorian", {route:"idee"});
phone("aide.dorian", {route:"aide"});
phone("merci.dorian", {route:"merci"});
phone("ecran.dorian", {route:"ecran"});
add("favori.dorian.pc.clair", {route:"favori", w:"pc"});
both("editeur.dorian", {route:"style", wait:2500});
phone("editeur-photos.dorian", {route:"style", wait:2500, act:`click('[data-tab="ph"]')`});
phone("editeur-ambiance.dorian", {route:"style", wait:2500, act:`click('[data-tab="am"]')`});
phone("code-rempli.dorian", {route:"code", act:`const i = document.querySelector('[name="old"]'); i.focus(); i.value = "12"; i.dispatchEvent(new Event("input", {bubbles:true}))`});
phone("voir-comme-famille.dorian", {route:"liste/1", act:`(document.querySelector("[data-famview]") || (click("[data-more]"), document.querySelector('[data-wn-act="famview"]'))).click()`});
phone("participer.dorian", {route:"liste/5", act:`click('[data-confirm^="s"], [data-part]')`, keep:true});
phone("menu-plus.dorian", {route:"liste/1", act:`click("[data-more]")`, keep:true});
phone("menu-plus-autre.dorian", {route:"liste/2", act:`click("[data-more]")`, keep:true});
phone("porte-ouverture.dorian", {route:"liste/2", gate:true});
// Fenêtres
add("fenetres-arrivee-1.dorian.tel.clair", {keep:true, wait:2600});
add("fenetre-en-ligne.dorian.tel.clair", {act:`click(".herebtn, [data-here]")`, keep:true});
add("fenetre-depuis.dorian.tel.clair", {act:`click("[data-since]")`, route:"profil", keep:true});
add("fenetre-quoi-de-neuf.dorian.tel.clair", {act:`click("[data-news]")`, route:"profil", keep:true});
add("fenetre-plusieurs-listes.lea.tel.clair", {sc:{who:"lea"}, act:`click('[data-go="liste/1"]')`, keep:true});
// Léa : membre ordinaire, pas bêta-testeuse, toutes les nouveautés validées (ce que verra la famille)
const LEA = {who:"lea", beta:"0", feats:"all"};
both("accueil.lea", {sc:LEA});
both("ma-liste.lea", {sc:LEA, route:"liste/3"});
both("liste-autre.lea", {sc:LEA, route:"liste/1"});
both("joffre.lea", {sc:LEA, route:"offre", act:`document.querySelectorAll("details.fold").forEach(d => d.open = true)`});
both("profil.lea", {sc:LEA, route:"profil"});
phone("ajouter-2.lea", {sc:LEA, route:"ajouter", act:`fill("q","Casque audio"); await wait(900)`});
// Léa sans aucune nouveauté validée (la famille aujourd'hui si rien n'est validé)
phone("accueil.lea-sans-nouveautes", {sc:{who:"lea", beta:"0"}});
phone("liste-autre.lea-sans-nouveautes", {sc:{who:"lea", beta:"0"}, route:"liste/1"});
// Mamie : mode simple
const MAMIE = {who:"mamie", beta:"0", feats:"all"};
phone("accueil.mamie-simple", {sc:MAMIE});
phone("ma-liste.mamie-simple", {sc:MAMIE, route:"liste/4"});
phone("liste-autre.mamie-simple", {sc:MAMIE, route:"liste/2"});
phone("joffre.mamie-simple", {sc:MAMIE, route:"offre"});
phone("profil.mamie-simple", {sc:MAMIE, route:"profil"});
phone("ajouter-2.mamie-simple", {sc:MAMIE, route:"ajouter", act:`fill("q","Châle en laine"); await wait(900)`});
add("aide.mamie-simple.tel.clair", {sc:MAMIE, route:"aide"});
// Marc : offre seulement (pas de liste)
const MARC = {who:"marc", beta:"0", feats:"all"};
phone("accueil.marc-sans-liste", {sc:MARC});
phone("profil.marc-sans-liste", {sc:MARC, route:"profil"});
add("joffre.marc-sans-liste.tel.clair", {sc:MARC, route:"offre"});
// Maman : gère la liste de Jules
const MAMAN = {who:"maman", beta:"0", feats:"all"};
phone("accueil.maman-gere", {sc:MAMAN});
phone("liste-geree.maman-gere", {sc:MAMAN, route:"liste/7"});
add("ma-liste.maman-gere.tel.clair", {sc:MAMAN, route:"liste/2"});
// États
add("etat-chargement.tel.clair", {sc:{delay:"20000"}, wait:900, noready:true});
add("etat-erreur-chargement.tel.clair", {sc:{err:"noel_home:boom"}, noready:true});
add("etat-mise-a-jour.tel.clair", {maint:true});
add("etat-liste-vide.dorian.tel.clair", {sc:{empty:"liste"}, route:"liste/1"});
add("etat-accueil-liste-vide.dorian.tel.clair", {sc:{empty:"liste"}});
add("etat-rien.lea.tel.clair", {sc:{...LEA, empty:"tout"}});
add("etat-joffre-vide.lea.tel.clair", {sc:{...LEA, empty:"tout"}, route:"offre"});
add("etat-erreur-action.dorian.tel.clair", {sc:{err:"noel_take:throttled"}, route:"liste/5", act:`click("[data-take]"); await wait(900)`});
add("saison-hors.dorian.tel.clair", {sc:{date:"2027-03-10"}});
add("saison-hors.dorian.pc.clair", {sc:{date:"2027-03-10"}, w:"pc"});
add("saison-noel.dorian.tel.clair", {sc:{date:"2026-12-25"}});
add("anniversaire.lea.tel.clair", {sc:{...LEA, date:"2026-12-14"}});
add("texte-grand.dorian.tel.clair", {ls:{size:"big"}});
add("theme-auto.dorian.tel.clair", {theme:"auto"});

/* ---------- Prise de vue ---------- */
const filter = process.argv[3] ? new RegExp(process.argv[3]) : null;
const label = process.argv[2] || "essai", dir = path.join(OUT, label);
fs.mkdirSync(dir, {recursive:true});
const C = await start({port:+process.env.PORT || 8890, dbg:9333}), {send, evaluate, errors} = C;
async function shoot(s){
  const [w, h] = W[s.w];
  await C.open({sc:s.sc, route:s.route, w:s.w, theme:s.theme, out:s.out, gate:s.gate, ls:s.ls, ready:!s.noready, settle:s.wait || 1200});
  if(s.maint){ await fetch(C.BASE + "/_maint?on=1"); await evaluate(`(async()=>{ location.hash = "offre"; await new Promise(r => setTimeout(r, 1500)); })()`); }
  if(!s.keep || s.act) await C.closeWindows();   // fenêtres d'arrivée fermées ; keep garde celles que l'action ouvre
  if(s.act) await evaluate(`(async()=>{ ${HELPERS} ${s.act}; await wait(900); })()`).catch(e => errors.push("action : " + e.message));
  if(!s.keep && s.act) await evaluate(`document.querySelectorAll(".wn.nudge").forEach(w => w.remove()); true`);
  await evaluate("window.scrollTo(0, 0); document.activeElement && document.activeElement.blur && document.activeElement.blur(); true");
  await sleep(250);
  const m = await evaluate(`(() => { const app = document.getElementById("app"), vis = e => e.offsetHeight > 0 && getComputedStyle(e).visibility !== "hidden";
    const first = app.querySelector(".gift, .person, .offer, details.fold, .rows, form, .entry, .people");
    const fs = new Set([...app.querySelectorAll("*")].filter(e => vis(e) && [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim())).map(e => getComputedStyle(e).fontSize));
    return {premier:first ? Math.round(first.getBoundingClientRect().top + scrollY) : null, hauteur:document.documentElement.scrollHeight,
      tailles:fs.size, boutons:[...app.querySelectorAll("button, a.btn, label.btn")].filter(vis).length, debord:document.documentElement.scrollWidth > innerWidth + 1,
      petits:[...document.querySelectorAll("button, a, label.btn, input, select")].filter(e => vis(e) && !e.closest(".pal .sp, .stz") && e.getBoundingClientRect().height < 32 && e.getBoundingClientRect().width < 32).length}; })()`);
  const full = s.keep ? h : Math.min(m.hauteur, 9000);
  // Pleine page : la fenêtre prend toute la hauteur, pour que la barre du bas et les éléments fixes restent en bas de l'image
  if(full > h){ await send("Emulation.setDeviceMetricsOverride", {width:w, height:full, deviceScaleFactor:1, mobile:s.w === "tel"}); await sleep(400); }
  const shot = await send("Page.captureScreenshot", {format:"jpeg", quality:80, clip:{x:0, y:0, width:w, height:full, scale:1}});
  const img = s.name + ".jpg";
  fs.writeFileSync(path.join(dir, img), Buffer.from(shot.data, "base64"));
  return {...m, img, route:s.route, erreurs:[...new Set(errors)]};
}

const res = {};
for(const s of shots){
  if(filter && !filter.test(s.name)) continue;
  try{ res[s.name] = await shoot(s); process.stdout.write("."); }
  catch(e){ res[s.name] = {erreurs:["capture : " + e.message]}; process.stdout.write("x"); }
}
const prev = fs.existsSync(path.join(dir, "mesures.json")) && filter ? JSON.parse(fs.readFileSync(path.join(dir, "mesures.json"))) : {};
const all = {...prev, ...res};
fs.writeFileSync(path.join(dir, "mesures.json"), JSON.stringify(all, null, 1));
fs.writeFileSync(path.join(dir, "index.html"), page(`Captures « ${label} » (${Object.keys(all).length})`, `<p>Données simulées (design/essai/serve.mjs). Ligne rouge : bas du premier écran.</p><div class="grid">${Object.entries(all).map(([k, v]) =>
  `<a href="${v.img || ""}"><div style="position:relative">${v.img ? `<img loading="lazy" src="${v.img}">` : "—"}</div><b>${esc(k)}</b><br><small>1er contenu ${v.premier ?? "—"} px · ${v.hauteur ?? "?"} px · ${v.tailles ?? "?"} tailles${v.debord ? " · <span class=ko>déborde</span>" : ""}${v.erreurs && v.erreurs.length ? ` · <span class=ko>${esc(v.erreurs.join(" | "))}</span>` : ""}</small></a>`).join("")}</div>`));
console.log(`\n${Object.keys(res).length} captures → ${dir}`);
const bad = Object.entries(res).filter(([, v]) => (v.erreurs || []).length || v.debord);
if(bad.length) console.log("À regarder :\n" + bad.map(([k, v]) => `  ${k} : ${[...(v.erreurs || []), v.debord ? "déborde" : ""].filter(Boolean).join(" | ")}`).join("\n"));
C.stop(); process.exit(0);
