/* Soirée du 24 : téléphone des joueurs et télécommande de l'administrateur (chargé à la demande par index.html, comme fete.js).
   Script classique : il partage les variables globales de la page (token, api, esc, faces, toast, typing, paint, home…) et ne fait RIEN au chargement
   sauf définir ses fonctions. Tout nom global commence par « soi ». L'état vient de la base (noel_soiree_state / noel_soiree_admin_view), lu par
   sondage ; le téléphone ne décide de rien : il suit la télé. Règle 1 : aucun écran de liste ou de cadeau ici. */
let soiR = null, soiV = null, soiAdm = null, soiTab = "jouer", soiAT = "jeu", soiLoop = 0, soiBusy = false, soiOffline = false, soiOff = 0;
let soiSent = {}, soiTxt = "", soiMis = null, soiCar = null, soiOpenP = 0, soiSkew = 0, soiGroups = null, soiMsg = "", soiPrep = null, soiReactAfter = null;
const SOI_EMO = ["👏", "😂", "🔥", "😮", "🎄"];
const SOI_CSS = `
.soi{min-height:100dvh;background:#102019;color:#fbf4e4;font-family:Figtree,system-ui,sans-serif;padding:14px 14px 96px;font-size:18px}
html[data-simple] .soi{font-size:22px}
.soi h1{font-family:Fraunces,Georgia,serif;font-size:1.5em;margin:6px 0 10px;line-height:1.15}
.soi h2{font-size:.8em;letter-spacing:.08em;text-transform:uppercase;color:#f2c765;margin:18px 0 6px}
.soi p{margin:6px 0}
.soi .muted{opacity:.7}
.soi .card{background:#182d24;border:1px solid #2d4a3d;border-radius:18px;padding:14px;margin:10px 0}
.soi .head{display:flex;align-items:center;gap:10px;background:#182d24;border-radius:16px;padding:10px 14px;margin-bottom:8px}
.soi .head b{font-size:1.25em;color:#f2c765}
.soi button,.soi .btn{min-height:56px;border:0;border-radius:16px;background:#2f9e6a;color:#fff;font:inherit;font-weight:700;padding:10px 16px;touch-action:manipulation}
html[data-simple] .soi button{min-height:64px}
.soi button.alt{background:#2d4a3d}.soi button.red{background:#c0392b}.soi button.gold{background:#f2c765;color:#24180a}
.soi button:disabled{opacity:.45}
.soi .tiles{display:grid;gap:10px}
.soi .tiles button{text-align:left;font-size:1.05em;background:#21402f;border:2px solid #3a6a52;min-height:72px}
.soi .tiles button.me{border-color:#f2c765;background:#2a5a3f}
.soi .people{display:grid;grid-template-columns:repeat(3,1fr);gap:8px}
.soi .people button{display:flex;flex-direction:column;align-items:center;gap:4px;min-height:92px;background:#21402f;border:2px solid #3a6a52;padding:8px 4px;font-size:.85em}
.soi .av{width:46px;height:46px;border-radius:50%;background:#2d4a3d center/cover;display:grid;place-items:center;font-weight:700}
.soi input[type=text],.soi textarea{width:100%;box-sizing:border-box;min-height:56px;border-radius:14px;border:2px solid #3a6a52;background:#0b1712;color:#fbf4e4;font:inherit;padding:8px 12px}
.soi .sug{display:flex;flex-wrap:wrap;gap:6px;margin:8px 0}.soi .sug button{min-height:44px;font-weight:500;background:#21402f}
.soi .bar{position:fixed;left:0;right:0;bottom:0;display:grid;grid-template-columns:repeat(4,1fr);background:#0b1712;border-top:2px solid #2d4a3d;padding:6px 6px calc(6px + env(safe-area-inset-bottom));z-index:5}
.soi .bar button{background:none;min-height:60px;font-size:.78em;font-weight:600;display:flex;flex-direction:column;gap:2px;align-items:center;color:#cfd8cf}
.soi .bar button.on{color:#f2c765}
.soi .react{display:flex;gap:8px;justify-content:space-between;margin-top:14px}.soi .react button{flex:1;font-size:1.7em;background:#21402f;padding:6px}
.soi .rank{display:flex;align-items:center;gap:10px;padding:8px 10px;border-radius:12px;margin:4px 0;background:#182d24}
.soi .rank.me{outline:2px solid #f2c765}.soi .rank .n{width:2em;font-weight:800;color:#f2c765}.soi .rank .s{margin-left:auto;font-weight:800}
.soi .mis{position:relative;filter:blur(14px);transition:filter .2s;user-select:none;-webkit-user-select:none;font-size:1.15em;line-height:1.35}
.soi .mis.hold{filter:none}
.soi .big{font-size:2.4em;text-align:center;margin:18px 0;font-family:Fraunces,Georgia,serif}
.soi .cd{font-variant-numeric:tabular-nums;font-weight:800;color:#f2c765}
.soi canvas{width:100%;aspect-ratio:4/3;background:#fff;border-radius:14px;touch-action:none;display:block}
.soi .tools{display:flex;gap:8px;margin:8px 0;flex-wrap:wrap}.soi .tools button{flex:1;min-width:64px}
.soi .dot{display:inline-block;width:34px;height:34px;border-radius:50%;border:3px solid #fff;vertical-align:middle}
.soi .off{background:#7a2b22;border-radius:10px;padding:6px 10px;font-size:.8em;margin-bottom:8px}
.soi .rem .rtabs{display:flex;gap:6px;overflow-x:auto;margin:8px 0}.soi .rem .rtabs button{flex:0 0 auto;min-height:48px;background:#21402f}.soi .rem .rtabs button.on{background:#f2c765;color:#24180a}
.soi .rem .top{position:sticky;top:0;background:#102019;padding:6px 0;z-index:4;border-bottom:1px solid #2d4a3d}
.soi .row{display:flex;gap:8px;align-items:center;margin:6px 0;flex-wrap:wrap}.soi .row>span{flex:1;min-width:120px}
.soi .row button{min-height:48px;padding:6px 12px}
.soi .bars i{display:block;height:14px;background:#2f9e6a;border-radius:7px;min-width:4px}
@media (prefers-reduced-motion:reduce){.soi *{transition:none!important;animation:none!important}}
`;
const soiNow = () => Date.now() + soiSkew;
const soiPeople = () => (soiR && soiR.board || []).flatMap(p => (p.members || []).map((id, i) => ({id, name: (p.names || [])[i] || p.label, player: p.player})));
const soiAv = (id, name) => { const u = faces && faces[String(id)]; return `<span class="av"${u && /^(https:|data:image\/)/.test(u) ? ` style="background-image:url('${esc(u)}')"` : ""}>${u ? "" : esc((name || "?").slice(0, 1))}</span>`; };
const soiErr = e => toast(e && e.message || "Ça n'a pas marché.");

/* ---------- Boucle de lecture ---------- */
function soiStart(){
  if(!document.getElementById("soicss")){ const s = document.createElement("style"); s.id = "soicss"; s.textContent = SOI_CSS; document.head.append(s); }
  if(soiLoop) return;
  soiLoop = 1; soiPoll();
  document.addEventListener("visibilitychange", () => { if(!document.hidden && soiLoop){ clearTimeout(soiLoop); soiPoll(); } });
  app.addEventListener("click", soiClick); app.addEventListener("input", soiInput);
  setInterval(soiTick, 250);
}
function soiStop(){ clearTimeout(soiLoop); soiLoop = 0; soiR = soiAdm = soiMis = soiCar = null; soiV = null; }
async function soiPoll(){
  if(!token){ soiLoop = 0; return; }
  const admin = !!(soiR && soiR.admin) || (home && home.me && home.me.admin);
  try{
    if(!document.hidden){
      const calls = [api("noel_soiree_state", {p_v: soiV, p_react_after: soiReactAfter})];
      if(admin && soiTab !== "none") calls.push(api("noel_soiree_admin_view").catch(() => null));
      const [r, adm] = await Promise.all(calls);
      soiOff = 0; if(soiOffline){ soiOffline = false; }
      if(adm && adm.ok) soiAdm = adm;
      if(!r.same){ soiR = r; soiV = r.v; if(r.server_now) soiSkew = Date.parse(r.server_now) - Date.now(); }
      const ph = soiR && soiR.phase;
      if(!soi && ph && ph !== "off") soi = {phase: ph, group: soiR.group, player: !!soiR.me, teaser_at: soiR.teaser_at};
      if(soi && ph && ph !== soi.phase){ soi.phase = ph; if(!(soi.player && ph === "soiree") && !soiRoute()){ soiLoop = 0; render(); return; } }
      soiRender();
    }
  }catch(e){
    if(e.code === "session"){ soiLoop = 0; return; }
    soiOff++; if(soiOff >= 2 && !soiOffline){ soiOffline = true; soiRender(); }
  }
  soiLoop = setTimeout(soiPoll, admin ? 800 : 1000);
}
const soiRoute = () => /^soiree/.test(route());
const soiAdmin = () => !!(home && home.me && home.me.admin) || !!(soiR && soiR.admin) || !!(soiAdm);

/* ---------- Rendu ---------- */

// ---- Wrapped : ma carte perso (noel_wrapped_me) ----
let soiWrMe = null, soiWrAsk = false;
function soiWrapCard(){
  if(!soiWrMe && !soiWrAsk){ soiWrAsk = true; api("noel_wrapped_me").then(r => { soiWrMe = r; soiRender.last = null; soiRender(); }).catch(() => { soiWrAsk = false; }); }
  const m = soiWrMe;
  if(!m) return `<div class="soi"><div class="card"><div class="big">✨</div><p class="muted" style="text-align:center">Je prépare ta carte…</p></div></div>`;
  if(m.error) return `<div class="soi"><div class="card"><div class="big">✨</div><p class="muted" style="text-align:center">Ta carte n'est pas encore prête.</p></div><p><button class="alt" data-soi="back">← Revenir aux listes</button></p></div>`;
  const n = (v, l) => v ? `<div style="text-align:center"><b class="gold" style="font-size:2.2em">${esc(v)}</b><br><small class="muted">${l}</small></div>` : "";
  return `<div class="soi"><div class="card" id="wrcard"><div class="big">✨</div><h1 style="text-align:center">Ton Noël, ${esc(m.name)}</h1>
    <div style="display:flex;justify-content:space-around;flex-wrap:wrap;gap:12px">${n(m.ideas, "idées ajoutées")}${n(m.photos, "photos")}${n(m.stickers, "stickers")}${n(m.reactions, "réactions")}${n(m.comments, "commentaires")}</div>
    ${m.player && m.rank ? `<p style="text-align:center">🏆 <b>${m.rank}${m.rank === 1 ? "er" : "e"}</b> à la soirée · ${esc(m.score)} points</p>` : ""}
    ${m.title ? `<p style="text-align:center" class="gold"><b>${esc(m.title.emoji)} ${esc(m.title.title)}</b></p>` : ""}
    ${m.song ? `<p style="text-align:center">🎵 Ta chanson de naissance (${esc(m.song.year)}) :<br><b>${esc(m.song.title)}</b> · ${esc(m.song.artist)}</p>` : ""}
    ${m.gifters && m.gifters.length ? `<p style="text-align:center">🎁 ${m.gifters.map(esc).join(", ")} ${m.gifters.length > 1 ? "t'ont" : "t'a"} gâté.</p>` : ""}
    <p style="text-align:center" class="muted">Joyeux Noël 🎄</p></div>
    <p style="text-align:center"><button class="alt" data-soi="share">📤 Partager ma carte</button></p><p><button class="alt" data-soi="back">← Revenir aux listes</button></p></div>`;
}
async function soiWrapShare(){
  const m = soiWrMe; if(!m || m.error) return;
  const txt = `Mon Noël en famille : ${m.ideas} idées${m.rank ? `, ${m.rank}${m.rank === 1 ? "er" : "e"} à la soirée` : ""}${m.title ? `, ${m.title.title}` : ""} 🎄`;
  try{ if(navigator.share) await navigator.share({text: txt}); else { await navigator.clipboard.writeText(txt); toast("Texte copié"); } }catch(e){}
}
function soiRender(){
  soiStart();
  if(!soiR && !soiAdm) return paint(`<div class="soi"><h1>🎉 La soirée</h1><p class="muted">Un instant…</p></div>`);
  const wrapOnly = soiR && !soiAdmin() && (soiR.phase === "wrapped" || (soiR.phase === "off" && soiR.wrapped));
  const html = wrapOnly ? soiWrapCard() : soiAdmin() && (soiRoute() || !(soi && soi.player)) ? soiRemote() : soiPlayer();
  if(typing()){ if(soiRender.last === html.replace(/ data-v="\d+"/, "")) return; }
  soiRender.last = html.replace(/ data-v="\d+"/, "");
  paint(html);
  soiAfterPaint();
}
const soiOffBanner = () => soiOffline ? `<p class="off">Hors ligne, je réessaie…</p>` : "";
function soiBar(){
  const t = (k, ic, l) => `<button class="${soiTab === k ? "on" : ""}" data-soi="tab:${k}"><span>${ic}</span>${l}</button>`;
  return `<nav class="bar" aria-label="Soirée">${t("jouer", "🎮", "Jouer")}${t("mission", "🕵️", "Ma mission")}${t("carnet", "📓", "Carnet")}${t("classement", "🏆", "Classement")}</nav>`;
}
function soiHead(){
  const me = soiR && soiR.me; if(!me) return "";
  const fl = me.flame >= 2 ? ` 🔥${me.flame}` : "";
  const gap = me.rank === 1 ? "Tu mènes !" : me.gap != null ? `à ${me.gap} point${me.gap > 1 ? "s" : ""} de ${esc(me.ahead)}` : "";
  return `<div class="head"><b>${me.rank}${me.rank === 1 ? "er" : "e"}</b><span>${me.score} pts${fl}<br><small class="muted">${gap}</small></span>${me.boost ? `<span title="Remontée">🔥 +50 %</span>` : ""}</div>`;
}
function soiPlayer(){
  const body = soiTab === "mission" ? soiMission() : soiTab === "carnet" ? soiCarnet() : soiTab === "classement" ? soiRanking() : soiPlay();
  const back = soiR && soiR.phase !== "soiree" ? `<p><button class="alt" data-soi="back">← Revenir aux listes</button></p>` : "";
  return `<div class="soi" data-v="${soiV}">${soiOffBanner()}${soiHead()}${body}${back}${soiR && soiR.phase === "soiree" ? soiBar() : ""}</div>`;
}
function soiReact(){ return `<div class="react">${SOI_EMO.map(e => `<button data-soi="react:${e}" aria-label="Réagir ${e}">${e}</button>`).join("")}</div>`; }
function soiNext(st){
  const n = (st.program || []).find(p => !p.done && !p.skipped);
  return n ? `<p class="muted">Prochaine épreuve : <b>${esc(n.title)}</b>${n.at ? " · " + esc(n.at) : ""}</p>` : "";
}
function soiPlay(){
  const st = (soiR && soiR.state) || {}, g = st.game;
  if(st.screen === "game" && g) return soiGame(g, st);
  const msg = {antenne: ["📺", "Regarde la télé", "Ça va bientôt commencer !"], repas: ["🍽️", "Bon appétit !", "Les missions continuent… 🕵️"], transition: ["📱", "Prépare-toi !", "La prochaine épreuve arrive."],
    classement: ["🏆", "Le classement", "Regarde la télé 📺"], reveal: ["🕵️", "Les révélations", "Regarde la télé 📺"], podium: ["👑", "Le podium", "Regarde la télé 📺"], wrapped: ["✨", "Le Wrapped", "Regarde la télé 📺"]}[st.screen] || ["🎉", "La soirée", ""];
  return `<div class="card"><div class="big">${msg[0]}</div><h1 style="text-align:center">${msg[1]}</h1><p style="text-align:center" class="muted">${msg[2]}</p>${soiNext(st)}</div>${soiReact()}`;
}
const soiPts = g => g.my_points != null ? `<p style="text-align:center" class="gold"><b>${g.my_points > 0 ? "+" + g.my_points + " points" : "Pas de point cette fois"}</b></p>` : "";
function soiCd(g){ return g.deadline_at && !g.closed ? `<p class="muted">⏱️ <span class="cd" data-soicd="${esc(g.deadline_at)}"></span></p>` : ""; }
function soiPeopleGrid(act){ return `<div class="people">${soiPeople().map(p => `<button data-soi="${act}:${p.id}">${soiAv(p.id, p.name)}${esc(p.name)}</button>`).join("")}</div>`; }
function soiGame(g, st){
  const key = g.item + ":" + g.step, sent = g.answered || soiSent[key], k = g.kind;
  let h = "";
  if(k === "blind"){
    if(g.step === "main"){
      h = `<h1>🎵 Blind test</h1>${soiCd(g)}` + (sent ? `<div class="card"><div class="big">✓</div><p style="text-align:center">Réponse envoyée</p></div>` :
        `<div class="tiles">${(g.payload.choices || []).map((c, i) => `<button data-soi="ans:main:${i}">${esc(c)}</button>`).join("")}</div>`);
    }else if(g.step === "answer"){
      const s = g.solution || {}, ch = (g.payload.choices || [])[s.correct];
      h = `<h1>🎵 C'était…</h1><div class="card"><p class="big" style="font-size:1.6em">${esc(ch || (s.title + " — " + s.artist))}</p></div>${soiPts(g)}<p class="muted" style="text-align:center">Regarde la télé 📺</p>${soiReact()}`;
    }else if(g.step === "bonus"){
      h = `<h1>🎂 Quelqu'un est né l'année de sortie de cette chanson…</h1>${soiCd(g)}<p>Qui ?</p>` + (sent ? `<div class="card"><div class="big">✓</div><p style="text-align:center">Réponse envoyée</p></div>` : soiPeopleGrid("ans:bonus"));
    }else{
      const s = g.solution || {}, nm = soiPeople().filter(p => (s.born || []).includes(p.id)).map(p => p.name);
      h = `<h1>🎂 ${esc(nm.join(" et ") || "Personne")}</h1><p class="big" style="font-size:1.6em">${nm.length > 1 ? "😮 Ils sont deux ! " : ""}${s.year ? "En " + esc(s.year) : ""}</p>${soiPts(g)}${soiReact()}`;
    }
  }else if(k === "demi"){
    if(/^p\d$/.test(g.step) && !g.closed){
      const q = (soiTxt || "").toLowerCase(), sug = q.length >= 2 ? (g.payload.suggest || []).filter(x => x.toLowerCase().includes(q)).slice(0, 5) : [];
      h = `<h1>⏱️ Une demi-seconde</h1>${soiCd(g)}<p class="muted">Palier ${+g.step.slice(1) + 1} sur 8</p>` + (sent ? `<div class="card"><div class="big">✓</div><p style="text-align:center">Réponse envoyée</p></div>` :
        `<input type="text" id="soitxt" autocomplete="off" autocapitalize="off" placeholder="Titre ou artiste" value="${esc(soiTxt)}"><div class="sug">${sug.map(x => `<button data-soi="pick:${esc(x)}">${esc(x)}</button>`).join("")}</div><p><button data-soi="send:${esc(g.step)}">Envoyer</button></p>`) +
        `<p><button class="alt" data-soi="replay">🔁 Réécouter</button></p>`;
    }else if(g.step === "answer"){ const s = g.solution || {}; h = `<h1>⏱️ C'était…</h1><div class="card"><p class="big" style="font-size:1.6em">${esc(s.title)}<br><small>${esc(s.artist)}</small></p></div>${s.found_step === "p0" ? `<p class="big">🤯</p>` : ""}${soiPts(g)}${soiReact()}`; }
    else h = `<h1>⏱️ Une demi-seconde</h1><p class="muted" style="text-align:center">Écoute la télé 📺</p>`;
  }else if(k === "stars"){
    h = `<h1>🌟 Cette star est née le même jour que…</h1>${soiCd(g)}<p class="muted">Points doublés</p>` + (g.step === "main" && !g.closed ? (sent ? `<div class="card"><div class="big">✓</div></div>` : soiPeopleGrid("ans:main")) : `<p class="muted" style="text-align:center">Regarde la télé 📺</p>${soiReact()}`);
  }else if(k === "qdlf"){
    h = `<h1>${esc(g.payload.text || "Qui dans la famille… ?")}</h1>${soiCd(g)}` + (g.step === "main" && !g.closed ? (sent ? `<div class="card"><div class="big">✓</div><p style="text-align:center">Vote envoyé</p></div>` : soiPeopleGrid("ans:main")) : `<p class="muted" style="text-align:center">Regarde la télé 📺</p>${soiReact()}`);
  }else if(k === "picto"){
    const mine = soiR.me && g.drawer && soiR.me.player === g.drawer;
    if(g.step !== "drawing" || g.closed) h = `<h1>🖍️ Pictionary</h1><p class="big" style="font-size:1.6em">${g.solution ? esc(g.solution.word) : ""}</p>${soiReact()}`;
    else if(mine) h = `<h1>🖍️ Dessine : <u>${esc(g.word || "")}</u></h1>${soiCd(g)}<canvas id="soicv" width="800" height="600"></canvas><div class="tools"><button class="alt" data-soi="undo">↶ Annuler</button><button class="alt" data-soi="clear">🗑</button>${["#222222", "#e0454f", "#2f6fe0"].map(c => `<button data-soi="col:${c}" aria-label="couleur" style="background:${c}"> </button>`).join("")}<button class="alt" data-soi="w:4">fin</button><button class="alt" data-soi="w:12">gros</button></div><p class="muted">Pas de mots, pas de lettres !</p>`;
    else h = `<h1>🖍️ ${esc(g.drawer_label || "Quelqu'un")} dessine !</h1>${soiCd(g)}<p class="muted">Regarde la télé et écris ce que tu vois.</p><input type="text" id="soitxt" autocomplete="off" autocapitalize="off" placeholder="Ta réponse" value="${esc(soiTxt)}"><p><button data-soi="send:drawing">Envoyer</button></p>${soiSent[key + "!"] ? `<p class="muted">✓ Envoyé, tu peux réessayer</p>` : ""}`;
  }
  return `<div>${h}</div>`;
}
function soiRanking(){
  const me = soiR.me && soiR.me.player;
  return `<h1>🏆 Classement</h1>` + (soiR.board || []).map(p => `<div class="rank${p.player === me ? " me" : ""}"><span class="n">${p.rank}</span>${soiAv((p.members || [])[0], (p.names || [])[0] || p.label)}<span>${esc(p.label)}</span><span class="s">${p.score}</span></div>`).join("");
}

/* ---------- Ma mission ---------- */
function soiMission(){
  if(!soiMis) { soiLoadMis(); return `<h1>🕵️ Ma mission</h1><p class="muted">Un instant…</p>`; }
  const m = soiMis;
  if(!m.text) return `<h1>🕵️ Ma mission</h1><p class="muted">Ta mission arrive bientôt.</p>`;
  return `<h1>🕵️ Ma mission</h1><p class="muted">Personne ne doit voir ton écran. Reste appuyé pour lire.</p>
    <div class="card"><div class="mis" data-soimis>${esc(m.text)}</div></div>
    ${m.closed ? `<p class="muted">Carnet fermé : ${m.done ? "mission accomplie ✅" : "mission non accomplie"}.</p>` :
      m.done ? `<div class="card">✅ Mission accomplie !${m.note ? `<br><small>${esc(m.note)}</small>` : ""}</div><p><button class="alt" data-soi="undone">Je me suis trompé</button></p>`
      : `<input type="text" id="soinote" maxlength="140" placeholder="Une petite phrase (facultatif)"><p><button data-soi="done">✅ C'est fait !</button></p>`}`;
}
async function soiLoadMis(){ if(soiLoadMis.busy) return; soiLoadMis.busy = 1; try{ const m = await api("noel_soiree_mission"); soiMis = m; soiRender(); }catch(e){} finally{ soiLoadMis.busy = 0; } }

/* ---------- Carnet d'enquête ---------- */
function soiCarnet(){
  if(!soiCar){ soiLoadCar(); return `<h1>📓 Carnet d'enquête</h1><p class="muted">Un instant…</p>`; }
  const c = soiCar, mine = c.mine || [];
  return `<h1>📓 Carnet d'enquête</h1><p class="muted">${c.closed ? "Carnet fermé." : "Tu peux cocher jusqu'à 2 soupçons par personne. Tes soupçons restent secrets jusqu'aux révélations."}</p>` +
    (c.players || []).map(p => {
      const n = mine.filter(x => x.target === p.id).length, open = soiOpenP === p.id, nm = (p.members || [])[0];
      return `<div class="card"><button class="alt" style="width:100%;display:flex;gap:10px;align-items:center" data-soi="cpl:${p.id}">${soiAv(nm, p.label)}<span style="flex:1;text-align:left">${esc(p.label)}</span><span>${n ? "🔎" + n : ""}</span></button>` +
        (open ? (c.missions || []).map(m => { const on = mine.some(x => x.target === p.id && x.mission === m.id);
          return `<div class="row"><span>${esc(m.text)}</span><button class="${on ? "gold" : "alt"}" ${c.closed ? "disabled" : ""} data-soi="gs:${p.id}:${m.id}:${on ? 0 : 1}">${on ? "🔎 Soupçon" : "Soupçonner"}</button></div>`; }).join("") : "") + `</div>`; }).join("");
}
async function soiLoadCar(){ if(soiLoadCar.busy) return; soiLoadCar.busy = 1; try{ soiCar = await api("noel_soiree_carnet"); soiRender(); }catch(e){} finally{ soiLoadCar.busy = 0; } }

/* ---------- Télécommande ---------- */
const soiGroup = () => (soiAdm && soiAdm.group) || (soiR && soiR.group) || 0;
const soiCtl = (action, args) => api("noel_soiree_control", {p_group: soiGroup(), p_action: action, p_args: args || {}}).then(r => { soiV = null; return r; }).catch(soiErr);
function soiRemote(){
  const a = soiAdm || {}, st = a.state || {}, g = st.game, tabs = [["jeu", "🎮 Jeu"], ["prog", "📋 Programme"], ["pts", "➕ Points"], ["mis", "🕵️ Missions"], ["phase", "🚦 Phases"], ["prep", "🧰 Préparation"]];
  const nAns = g ? (a.players || []).filter(p => p.active).length - (a.waiting || []).length : 0, nAll = (a.players || []).filter(p => p.active).length;
  const top = `<div class="top"><div class="row"><span><b>${esc(st.screen || "—")}</b>${g ? " · " + esc(g.kind + " " + g.step) : ""}${g && g.deadline_at && !g.closed ? ` · <span class="cd" data-soicd="${esc(g.deadline_at)}"></span>` : ""}</span>
    <button data-soi="c:next" style="min-width:140px">⏭ Suivant</button><button class="alt" data-soi="c:screen:antenne">⏸ Antenne</button></div>
    <div class="row">${["muet", "doux", "normal"].map(v => `<button class="${st.vol === v ? "gold" : "alt"}" data-soi="c:vol:${v}">${{muet: "🔇", doux: "🔉", normal: "🔊"}[v]} ${v}</button>`).join("")}</div>
    ${g ? `<p>${nAns}/${nAll} ont répondu${(a.waiting || []).length ? " · en attente : " + esc(a.waiting.join(", ")) : ""}</p>` : ""}</div>`;
  const body = {jeu: soiRJeu, prog: soiRProg, pts: soiRPts, mis: soiRMis, phase: soiRPhase, prep: soiRPrep}[soiAT](a, st, g);
  return `<div class="soi rem" data-v="${soiAdm ? soiAdm.v : 0}">${soiOffBanner()}<h1>📱 Télécommande</h1>${top}<div class="rtabs">${tabs.map(t => `<button class="${soiAT === t[0] ? "on" : ""}" data-soi="at:${t[0]}">${t[1]}</button>`).join("")}</div>${soiMsg ? `<p class="card">${esc(soiMsg)}</p>` : ""}${body}<p><button class="alt" data-soi="leave">← Revenir au site</button></p></div>`;
}
const soiPl = (a, id) => ((a.players || []).find(p => p.id === id) || {}).label || "?";
function soiRJeu(a, st, g){
  const NAMES = {blind: "🎵 Blind test", demi: "⏱️ Une demi-seconde", stars: "🌟 Stars", qdlf: "🤔 Qui dans la famille", picto: "🖍️ Pictionary"};
  let h = "";
  if(g) h += `<h2>En cours</h2><div class="card"><div class="row"><button class="alt" data-soi="c:replay">🔁 Réécouter</button>${g.kind === "demi" ? `<button class="alt" data-soi="c:next_palier">⏩ Palier suivant</button>` : ""}<button class="alt" data-soi="c:timer:{&quot;secs&quot;:10}">+10 s</button><button class="alt" data-soi="c:close_game">Fermer les réponses</button></div>
    ${(a.answers || []).map(r => `<div class="row"><span>${esc(soiPl(a, r.player))} : ${esc(r.value && (r.value.text || r.value.choice != null && r.value.choice || r.value.member) || "")} ${r.correct ? "✅" : ""}</span>${(g.kind === "demi" || g.kind === "picto") && !r.correct ? `<button data-soi="val:${g.item}:${esc(r.step)}:${r.player}">Valider</button>` : ""}</div>`).join("")}</div>`;
  h += `<h2>Lancer</h2>`;
  for(const k of Object.keys(NAMES)){
    const its = (a.items || []).filter(i => i.game === k); if(!its.length) continue;
    h += `<div class="card"><b>${NAMES[k]}</b> <small class="muted">${its.filter(i => i.done || i.skipped).length}/${its.length}</small>` + its.map(i => {
      const title = i.secret && (i.secret.title || i.secret.word) || (i.payload && (i.payload.text || i.payload.name)) || "#" + i.ord;
      return `<div class="row"><span>${i.done ? "✓ " : ""}${i.skipped ? "⏭ " : ""}${esc(title)}</span>${i.done || i.skipped ? "" : `<button data-soi="c:open:{&quot;item&quot;:${i.id}}">▶</button><button class="alt" data-soi="c:skip_item:{&quot;item&quot;:${i.id}}">Sauter</button>`}</div>`; }).join("") + `</div>`;
  }
  return h + `<h2>Écran</h2><div class="row">${["antenne", "repas", "transition", "classement", "podium"].map(s => `<button class="alt" data-soi="c:screen:${s}">${s}</button>`).join("")}</div>
    <div class="row"><button class="alt" data-soi="c:x2:{&quot;on&quot;:true}">×2 activé</button><button class="alt" data-soi="c:x2:{&quot;on&quot;:false}">×2 coupé</button><span>(×2 actuel : ${st.x2 ? "oui" : "non"})</span></div>`;
}
function soiRProg(a, st){
  return `<h2>Programme</h2>` + (st.program || []).map(p => `<div class="row"><span>${p.done ? "✓ " : ""}${p.skipped ? "⏭ " : ""}<b>${esc(p.title)}</b> ${esc(p.at || "")}${p.x2 ? " ×2" : ""}</span><button class="alt" data-soi="c:skip_game:{&quot;key&quot;:&quot;${esc(p.key)}&quot;,&quot;on&quot;:${!p.skipped}}">${p.skipped ? "Remettre" : "Sauter"}</button><button class="alt" data-soi="c:done_game:{&quot;key&quot;:&quot;${esc(p.key)}&quot;}">Fait</button></div>`).join("") || `<p class="muted">Aucun programme : importe le contenu (Préparation).</p>`;
}
function soiRPts(a){
  return `<h2>Points</h2>` + (a.players || []).map(p => `<div class="row"><span>${esc(p.label)} <b>${p.score}</b>${p.online ? " 🟢" : ""}</span>${[-5, -1, 1, 5].map(d => `<button class="alt" data-soi="pt:${p.id}:${d}">${d > 0 ? "+" : ""}${d}</button>`).join("")}<button class="alt" data-soi="c:active:{&quot;player&quot;:${p.id},&quot;on&quot;:${!p.active}}">${p.active ? "Présent" : "Absent"}</button></div>`).join("") +
    `<h2>Registre</h2>` + (a.points || []).slice(0, 25).map(q => `<p class="muted">${esc(soiPl(a, q.player))} : ${q.delta > 0 ? "+" : ""}${q.delta} (${esc(q.kind)}${q.note ? " · " + esc(q.note) : ""})${q.hidden ? " 🔒" : ""}</p>`).join("");
}
function soiRMis(a, st){
  return `<h2>Missions</h2><div class="row"><button data-soi="assign">🎲 Attribuer au hasard</button></div>` + (a.missions || []).map(m => `<div class="row"><span><b>${esc(m.label)}</b> ${m.done ? "✅" : "⬜"}<br><small>${esc(m.text)}${m.note ? " · « " + esc(m.note) + " »" : ""}</small></span><button class="alt" data-soi="repl:${m.player}">Remplacer</button></div>`).join("") +
    `<h2>Carnet et révélations</h2><div class="row"><button class="alt" data-soi="c:close_carnet" ${st.carnet_closed ? "disabled" : ""}>${st.carnet_closed ? "Carnet fermé" : "Fermer le carnet"}</button><button data-soi="c:reveal_begin">🕵️ Lancer les révélations</button><button data-soi="c:reveal_next">Révélation suivante</button></div>
    <div class="row"><span>Fermeture automatique du carnet :</span>${[15, 30, 60].map(m => `<button class="alt" data-soi="c:carnet_at:{&quot;minutes&quot;:${m}}">dans ${m} min</button>`).join("")}<button class="alt" data-soi="c:carnet_at:{}">annuler</button></div>${st.carnet_close_at && !st.carnet_closed ? `<p class="muted">Fermeture prévue à ${new Date(st.carnet_close_at).toLocaleTimeString("fr-FR", {hour: "2-digit", minute: "2-digit"})}</p>` : ""}
    <p class="muted">Missions accomplies : ${soiR ? soiR.missions_done : "?"} · soupçons : ${soiR ? soiR.guesses : "?"}</p>`;
}
function soiRPhase(a){
  const gid = soiGroup(); const P = ["off", "teaser", "soiree", "wrapped"];
  return `<h2>Phase de la soirée</h2><p>Actuelle : <b>${esc(a.phase || "off")}</b></p><div class="row">${P.map(p => `<button class="${a.phase === p ? "gold" : "alt"}" data-soi="ph:${p}">${p}</button>`).join("")}</div>
    <h2>Remise à zéro</h2><p class="muted">Efface points, réponses et soupçons (répétitions seulement).</p><button class="red" data-soi="reset">Remettre à zéro</button>${gid ? "" : `<p class="muted">Choisis d'abord un groupe dans Préparation.</p>`}`;
}
function soiRPrep(a){
  if(!soiGroups) soiLoadGroups();
  const gs = soiGroups || [];
  return `<h2>Groupe</h2><div class="row"><select id="soigrp" style="min-height:48px;font:inherit">${gs.map(x => `<option value="${x.id}" ${x.id === soiGroup() ? "selected" : ""}>${esc(x.name)}</option>`).join("")}</select></div>
    <h2>Importer le contenu</h2><p class="muted">Fichier contenu.json (jamais dans git).</p><input type="file" id="soifile" accept="application/json,.json">
    ${soiPrep ? `<div class="card"><p>${soiPrep.players} joueurs · ${soiPrep.items} éléments · ${soiPrep.missions} missions</p>${(soiPrep.unknown || []).length ? `<p>⚠️ Comptes inconnus : ${esc(soiPrep.unknown.join(", "))}</p>` : ""}${(soiPrep.problems || []).map(x => `<p>⚠️ ${esc(x)}</p>`).join("")}<p class="muted">Fichiers audio attendus : ${(soiPrep.files || []).length}</p></div>` : ""}
    <h2>Aperçu</h2><div class="row"><button class="alt" data-soi="c:preview:{&quot;on&quot;:true}">Essai sans points : oui</button><button class="alt" data-soi="c:preview:{&quot;on&quot;:false}">non</button></div>
    <p class="muted">La télé se règle sur son propre écran : ouvre <b>/tv.html</b> sur l'ordinateur branché à la télé.</p>`;
}
async function soiLoadGroups(){ if(soiLoadGroups.busy) return; soiLoadGroups.busy = 1; try{ const r = await api("noel_admin"); soiGroups = r.groups || []; soiRender(); }catch(e){ soiGroups = []; } }

/* ---------- Actions ---------- */
async function soiClick(e){
  const b = e.target.closest("[data-soi]"); if(!b) return;
  const [a, ...p] = b.dataset.soi.split(":");
  const g = soiR && soiR.state && soiR.state.game;
  try{
    if(a === "tab"){ soiTab = p[0]; soiMis = p[0] === "mission" ? null : soiMis; if(p[0] === "carnet") soiCar = null; soiRender(); }
    else if(a === "back"){ location.hash = ""; render(); }
    else if(a === "share") await soiWrapShare();
    else if(a === "leave"){ soiStop(); location.hash = ""; render(); }
    else if(a === "react"){ api("noel_soiree_react", {p_emoji: p[0]}).catch(() => {}); if(navigator.vibrate) navigator.vibrate(15); }
    else if(a === "ans" && g){ const step = p[0], v = step === "main" && g.kind === "blind" ? {choice: +p[1]} : {member: +p[1]}; soiSent[g.item + ":" + step] = true; soiRender();
      try{ await api("noel_soiree_answer", {p_item: g.item, p_step: step, p_value: v}); }catch(er){ delete soiSent[g.item + ":" + step]; soiErr(er); soiRender(); } }
    else if(a === "pick"){ soiTxt = b.dataset.soi.slice(5); const i = document.getElementById("soitxt"); if(i) i.value = soiTxt; soiRender.last = ""; soiRender(); }
    else if(a === "send" && g){ const step = p[0], t = (document.getElementById("soitxt") || {}).value || soiTxt; if(!t.trim()) return; soiSent[g.item + ":" + step + (g.kind === "picto" ? "!" : "")] = true; soiTxt = "";
      try{ await api("noel_soiree_answer", {p_item: g.item, p_step: step, p_value: {text: t.trim()}}); if(g.kind === "picto") toast("Envoyé !"); }catch(er){ if(er.code !== "taken") soiErr(er); } soiRender(); }
    else if(a === "replay"){ const r = await api("noel_soiree_replay_vote"); toast(r.replay ? "🔁 On réécoute !" : "Vote noté 👍"); }
    else if(a === "done"){ await api("noel_soiree_mission_done", {p_done: true, p_note: (document.getElementById("soinote") || {}).value || ""}); soiMis = null; soiRender(); }
    else if(a === "undone"){ await api("noel_soiree_mission_done", {p_done: false, p_note: ""}); soiMis = null; soiRender(); }
    else if(a === "cpl"){ soiOpenP = soiOpenP === +p[0] ? 0 : +p[0]; soiRender(); }
    else if(a === "gs"){ try{ await api("noel_soiree_guess", {p_target: +p[0], p_mission: +p[1], p_on: p[2] === "1"}); }catch(er){ soiErr(er); } soiCar = await api("noel_soiree_carnet"); soiRender(); }
    else if(a === "undo"){ if(g) await api("noel_soiree_draw_undo", {p_item: g.item}); soiCvUndo(); }
    else if(a === "clear"){ soiCvClear(); }
    else if(a === "col"){ soiCv.col = p[0]; }
    else if(a === "w"){ soiCv.w = +p[0]; }
    else if(a === "at"){ soiAT = p[0]; soiRender.last = ""; soiRender(); }
    else if(a === "c"){ const act = p[0]; let args = {}; if(act === "vol" || act === "screen") args = {[act]: p[1]}; else if(p[1]) args = JSON.parse(b.dataset.soi.split(":").slice(2).join(":")); const r = await soiCtl(act, args); soiMsg = r && r.error ? (MSG[r.error] || r.error) : ""; soiPollNow(); }
    else if(a === "val"){ await api("noel_soiree_validate", {p_item: +p[0], p_step: p[1], p_player: +p[2]}); soiPollNow(); }
    else if(a === "pt"){ await api("noel_soiree_points_fix", {p_player: +p[0], p_delta: +p[1], p_note: "télécommande"}); soiPollNow(); }
    else if(a === "assign"){ const r = await api("noel_soiree_assign_missions", {p_mode: "hasard"}); soiMsg = r.assigned + " missions attribuées"; soiPollNow(); }
    else if(a === "repl"){ await api("noel_soiree_replace_mission", {p_player: +p[0]}); soiMsg = "Mission remplacée"; soiPollNow(); }
    else if(a === "ph"){ if(!confirm("Passer en phase « " + p[0] + " » ?")) return; await api("noel_soiree_phase", {p_group: soiGroup(), p_phase: p[0]}); soiMsg = ""; soiPollNow(); }
    else if(a === "reset"){ if(!confirm("Remettre la soirée à zéro ?") || !confirm("Vraiment tout effacer (points, réponses, soupçons) ?")) return; const r = await api("noel_soiree_reset", {p_group: soiGroup(), p_force: true}); soiMsg = "Remise à zéro faite"; soiPollNow(); }
  }catch(er){ soiErr(er); }
}
function soiPollNow(){ soiV = null; clearTimeout(soiLoop); soiPoll(); }
function soiInput(e){ if(e.target.id === "soitxt"){ soiTxt = e.target.value; const g = soiR && soiR.state && soiR.state.game; if(g && g.kind === "demi"){ /* suggestions : seulement la zone dédiée */ soiSug(); } } }
function soiSug(){
  const g = soiR && soiR.state && soiR.state.game, box = document.querySelector(".sug"); if(!g || !box) return;
  const q = soiTxt.toLowerCase(), sug = q.length >= 2 ? (g.payload.suggest || []).filter(x => x.toLowerCase().includes(q)).slice(0, 5) : [];
  box.innerHTML = sug.map(x => `<button data-soi="pick:${esc(x)}">${esc(x)}</button>`).join("");
}
document.addEventListener("change", async e => {
  if(e.target.id === "soigrp"){ soiAdm = soiAdm || {}; soiAdm.group = +e.target.value; }
  if(e.target.id !== "soifile" || !e.target.files[0]) return;
  try{ const c = JSON.parse(await e.target.files[0].text()); const r = await api("noel_soiree_setup", {p_group: soiGroup() || +(document.getElementById("soigrp") || {}).value, p_content: c}); soiPrep = r; soiMsg = "Contenu importé"; soiPollNow(); }catch(er){ soiErr(er); }
});

/* ---------- Compte à rebours, après-peinture ---------- */
function soiTick(){
  document.querySelectorAll("[data-soicd]").forEach(el => { const s = Math.max(0, Math.ceil((Date.parse(el.dataset.soicd) - soiNow()) / 1000)); el.textContent = s + " s"; });
  const m = document.querySelector("[data-soimis]");
  if(m && !m._soi){ m._soi = 1; let t = 0, off = 0;
    const on = () => { t = setTimeout(() => { m.classList.add("hold"); off = setTimeout(() => m.classList.remove("hold"), 10000); }, 500); }, no = () => { clearTimeout(t); clearTimeout(off); m.classList.remove("hold"); };
    m.addEventListener("pointerdown", on); ["pointerup", "pointercancel", "pointerleave"].forEach(ev => m.addEventListener(ev, no)); m.addEventListener("contextmenu", ev => ev.preventDefault()); }
}
function soiAfterPaint(){ soiTick(); const c = document.getElementById("soicv"); if(c && c !== soiCv.el) soiCvInit(c); }

/* ---------- Dessin (Pictionary) : traits normalisés 0..1, envoyés par paquets toutes les 150 ms ---------- */
const soiCv = {el: null, col: "#222222", w: 4, strokes: [], cur: null, q: [], t: 0, item: 0};
function soiCvInit(c){
  const g = soiR.state.game; soiCv.el = c; soiCv.strokes = []; soiCv.cur = null; soiCv.item = g.item;
  const x = c.getContext("2d"); x.lineCap = x.lineJoin = "round";
  const pt = e => { const r = c.getBoundingClientRect(); return [+((e.clientX - r.left) / r.width).toFixed(4), +((e.clientY - r.top) / r.height).toFixed(4)]; };
  c.addEventListener("pointerdown", e => { c.setPointerCapture(e.pointerId); soiCv.cur = {id: Date.now() + Math.random().toString(36).slice(2, 5), c: soiCv.col, w: soiCv.w, pts: [pt(e)], sent: 0}; soiCv.strokes.push(soiCv.cur); soiCvPaint(); soiCvQ(); e.preventDefault(); });
  c.addEventListener("pointermove", e => { if(!soiCv.cur) return; soiCv.cur.pts.push(pt(e)); soiCvPaint(); });
  const end = () => { soiCv.cur = null; soiCvFlush(); };
  c.addEventListener("pointerup", end); c.addEventListener("pointercancel", end);
  clearInterval(soiCv.t); soiCv.t = setInterval(soiCvFlush, 150);
}
function soiCvPaint(){
  const c = soiCv.el; if(!c || !c.isConnected) return; const x = c.getContext("2d"); x.clearRect(0, 0, c.width, c.height);
  for(const s of soiCv.strokes){ x.strokeStyle = s.c; x.lineWidth = s.w * 2; x.beginPath(); s.pts.forEach((p, i) => i ? x.lineTo(p[0] * c.width, p[1] * c.height) : x.moveTo(p[0] * c.width, p[1] * c.height)); if(s.pts.length === 1) x.lineTo(s.pts[0][0] * c.width + .1, s.pts[0][1] * c.height); x.stroke(); }
}
const soiCvQ = () => {};
async function soiCvFlush(){
  const c = soiCv.el; if(!c || !c.isConnected){ clearInterval(soiCv.t); return; }
  for(const s of soiCv.strokes){ if(s.sent < s.pts.length){ const pts = s.pts.slice(s.sent), from = s.sent; s.sent = s.pts.length;
    try{ await api("noel_soiree_draw", {p_item: soiCv.item, p_points: {id: s.id, c: s.c, w: s.w, from, pts}}); }catch(e){ s.sent = from; } } }
}
function soiCvUndo(){ soiCv.strokes.pop(); soiCvPaint(); }
function soiCvClear(){ const g = soiR.state.game; soiCv.strokes = []; soiCvPaint(); api("noel_soiree_draw", {p_item: g.item, p_points: {clear: true}}).catch(() => {}); }
