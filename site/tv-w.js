/* Wrapped de la télé (refonte du 21 décembre 2026) : les scènes et leur mise en scène.
   Une scène = {t: couleur, h: html ou fonction(état), seq: [[ms, étape, fonction?], …], fin: fonction?, ask?, ans?, live?}. Les éléments [data-s="n"] apparaissent à l'étape n.
   ask : question posée aux téléphones ({key, text, options}) ; ans : sa réponse ({key, answer: [ids]}, envoyée aux téléphones seulement au moment ms = at, pour ne rien
   gâcher) ; live(root, état) : appelé à chaque lecture (compteur de réponses, qui a trouvé). L'envoi est dans tv.js (tvWQuizSync).
   Refonte du 23 décembre 2026 : environ 25 scènes, chaque fait dit UNE fois ; tous les chiffres par personne viennent de w.table.
   Chargé après tv-fx.js et avant tv.js ; n'utilise tvEsc, tvFx, tvSfx, tvReduce, TV_STAR, tvCrown qu'au moment des appels.
   Règle 1 : ne reçoit que ce que noel_wrapped renvoie (jamais de prise avant l'ouverture, jamais d'euros payés). */

/* ---------- Petits outils ---------- */
const tvWNb = s => String(s).replace(/ ([?!:;»%€])/g, "\u00a0$1").replace(/« /g, "«\u00a0").replace(/(\d) (h|min|j)(?![\p{L}])/gu, "$1\u00a0$2");
// Nom affiché en grand : sans les décorations (♪ ✩ ˚ …), les emojis restent
const tvWNm = n => { const c = String(n || "").replace(/[\p{Sk}\p{Sm}\p{Po}\p{Pd}\p{Pc}]|\p{So}(?<!\p{Emoji_Presentation})/gu, "").replace(/\s+/g, " ").trim(); return c || String(n || "").trim(); };
const tvWEur = n => (n < 10 && n % 1 ? n.toLocaleString("fr-FR", {minimumFractionDigits: 2, maximumFractionDigits: 2}) : Math.round(n).toLocaleString("fr-FR")).replace(/[\u202f\u00a0 ]/g, "\u00a0") + "\u00a0€";
const tvWInt = n => Math.round(n).toLocaleString("fr-FR").replace(/[\u202f\u00a0 ]/g, "\u00a0");
const tvWHm = m => m >= 60 ? Math.floor(m / 60) + "\u00a0h\u00a0" + String(Math.round(m % 60)).padStart(2, "0") : Math.round(m) + "\u00a0min";
const tvWFmt = {int: tvWInt, eur: tvWEur, hm: tvWHm, pct: n => Math.round(n) + "\u00a0%", dec: n => n.toLocaleString("fr-FR", {minimumFractionDigits: 1, maximumFractionDigits: 1})};
const tvWFit = (s, max, min = 90, w = 1740, k = .62) => Math.max(min, Math.min(max, Math.round(w / (Math.max(1, String(s).length) * k))));
const tvWPhoto = id => id ? `/photo/${tvEsc(id)}.jpg` : "";
const tvWAv = (p, s = 120, cls = "") => {
  const n = tvWNm((p && p.name) || "?");
  return `<i class="wav ${cls}" style="--s:${s}px;${p && p.photo ? `background-image:url(&quot;${tvWPhoto(p.photo)}&quot;)` : ""}">${p && p.photo ? "" : tvEsc(Array.from(n)[0] || "?")}</i>`;
};
// Titres lisibles : la fin technique des titres de boutiques et de YouTube s'en va
const tvWCut = (t, n = 46) => { t = String(t || "").replace(/\s*(?:[–|(\[]| - |ref\s*:).*$/i, "").trim() || String(t || "").trim(); t = t.charAt(0).toUpperCase() + t.slice(1); return t.length > n ? t.slice(0, n - 1).replace(/\s+\S*$/, "") + "…" : t; };
const tvWSong = t => { t = String(t || ""); const q = t.match(/[“"«]\s*([^”"»]{4,})[”"»]/); t = q ? q[1] : t.replace(/\s*[(\[|#].*$/, ""); t = t.trim(); if(t.length > 6 && t === t.toUpperCase()) t = t.split(" - ").map(x => x.charAt(0) + x.slice(1).toLowerCase()).join(" - "); return t; };
const TV_SHOPS = {hollisterco: "Hollister", enroutejewelry: "En Route Jewelry", asos: "ASOS", hm: "H&M"};
const tvWShop = x => { const b = String(x || "").toLowerCase().replace(/^www\./, "").replace(/\.(com|fr|net|co\.uk|org|eu|shop|store)$/, ""); return TV_SHOPS[b] || b.charAt(0).toUpperCase() + b.slice(1); };
const tvWOrd = n => n === 1 ? "1er" : n + "e";

/* ---------- Joueur de scène : étapes, compteurs, sons ---------- */
let tvWTm = [], tvWInstant = false, tvWRev = "";
function tvWStop(){ tvWTm.forEach(clearTimeout); tvWTm = []; }
function tvWAt(ms, f){ tvWTm.push(setTimeout(f, ms)); }
function tvWCount(root, instant){
  const list = root.matches && root.matches("[data-to]") ? [root] : [...root.querySelectorAll("[data-to]")];
  list.forEach(e => {
    const to = +e.dataset.to || 0, from = +e.dataset.from || 0, dur = +e.dataset.dur || 1500, dl = +e.dataset.delay || 0, f = tvWFmt[e.dataset.fmt || "int"] || tvWInt;
    if(instant || tvReduce || from === to){ e.textContent = f(to); return; }
    e.textContent = f(from); const t0 = performance.now() + dl;
    const step = now => { if(!e.isConnected) return; const k = Math.min(1, Math.max(0, (now - t0) / dur)), z = 1 - Math.pow(1 - k, 3); e.textContent = f(from + (to - from) * z); if(k < 1) requestAnimationFrame(step); };
    requestAnimationFrame(step);
  });
}
function tvWShow(root, n, instant){
  root.querySelectorAll(`[data-s="${n}"]`).forEach(e => { if(instant && e.classList.contains("wcd")) return; e.classList.add("on"); tvWCount(e, instant); });
}
// fresh : la scène vient d'arriver (animation et sons) ; sinon (mise à jour sur place, audit) : état final tout de suite
function tvWPlay(sc, fresh){
  tvWStop(); const root = document.querySelector(".scn:not(.ghost) .wsc"); if(!root || !sc) return;
  const inst = !fresh || tvReduce || tvWInstant, OFF = 520;
  if(fresh) tvWRev = "";
  if(sc.ans){ if(inst) tvWRev = sc.ans.key; else tvWAt(OFF + sc.at, () => { tvWRev = sc.ans.key; }); }
  if(inst){ (sc.seq || []).forEach(s => tvWShow(root, s[1], true)); root.querySelectorAll("[data-s]").forEach(e => { if(!e.classList.contains("wcd")){ e.classList.add("on"); tvWCount(e, true); } }); if(sc.fin) sc.fin(root); return; }
  tvWAt(160, () => tvSfx.whoosh());
  (sc.seq || []).forEach(([ms, n, f]) => tvWAt(OFF + ms, () => { if(n != null) tvWShow(root, n); if(f) f(root); }));
}

/* ---------- Décor ---------- */
function tvWDecor(i, o = {}){
  const st = typeof TV_STAR === "string" ? TV_STAR : "";
  const D = [
    `<i class="wsh o" style="right:60px;top:36px"></i><i class="wsh q" style="right:36px;top:770px"></i>`,
    `<i class="wsh s" style="right:30px;top:700px">${st}</i><i class="wsh o" style="right:-70px;top:420px"></i>`,
    `<i class="wsh t" style="right:90px;top:20px"></i><i class="wsh o" style="left:40px;top:800px;--r2:-10deg"></i>`,
    `<i class="wsh s" style="right:50px;top:30px">${st}</i><i class="wsh t" style="right:40px;top:790px"></i>`
  ];
  const one = Array(6).fill(`<span>${tvEsc(o.b || "Wrapped 2026")}</span><span>✦</span>`).join("");
  return `<div class="wdc">${o.g ? `<div class="wgh${o.l ? " l" : ""}">${o.g}</div>` : o.gt ? `<div class="wgh txt">${tvEsc(o.gt)}</div>` : ""}${o.noShapes ? "" : D[i % D.length]}</div><div class="wband"><div class="mq">${one}${one}</div></div>`;
}

/* ---------- Fiche façon récap (télé et téléphones) ---------- */
const TV_CK = {
  ideas: {l: "idées ajoutées", f: "int"}, loved: {l: "réactions reçues", f: "int"}, given: {l: "réactions données", f: "int"},
  mods: {l: "modifications", f: "int"}, sum: {l: "de souhaits", f: "eur"}, mins: {l: "sur le site", f: "hm"}, visits: {l: "visites", f: "int"}
};
function tvWMine(table, id){
  const me = (table || []).find(p => +p.id === +id); if(!me) return [];
  return Object.keys(TV_CK).map(k => { const n = +me[k] || 0; if(n <= 0) return null;
    const of = table.filter(p => (+p[k] || 0) > 0).length, rank = 1 + table.filter(p => (+p[k] || 0) > n).length; return {key: k, n, rank, of}; }).filter(Boolean);
}
function tvWBest(mine, k = 3){
  const pref = Object.keys(TV_CK);
  return mine.slice().sort((a, b) => ((a.rank - 1) / Math.max(1, a.of - 1)) - ((b.rank - 1) / Math.max(1, b.of - 1)) || pref.indexOf(a.key) - pref.indexOf(b.key)).slice(0, k);
}
const TV_WCARD_COL = [["#0f5c45", "#f2b531"], ["#2540d8", "#ffd23f"], ["#b3389c", "#ffd9f4"], ["#0b7f7b", "#fff0a8"], ["#7b3fe4", "#ffd23f"], ["#c4560a", "#fff0a8"], ["#e8412c", "#ffe08a"], ["#1c1f4a", "#ffd23f"]];
// p : {name, photo}, trophy : {emoji, title, fact}, best : [{key, n, rank, of}]
function tvWCardHtml(p, trophy, best, ci = 0, extra = ""){
  const [bg, pop] = TV_WCARD_COL[ci % TV_WCARD_COL.length], E = tvEsc;
  return `<div class="wcard" style="--cbg:${bg};--cpop:${pop}"><div class="hd">${tvWAv(p, 150)}<div class="who"><div class="yr">Wrapped · Noël ${new Date().getFullYear()}</div><div class="nm">${E(tvWNm(p.name))}</div></div></div>
    ${trophy ? `<div class="tro"><div class="e">${E(trophy.emoji)}</div><div><b>${E(trophy.title)}</b><small>${E(tvWNb(trophy.fact))}</small></div></div>` : ""}
    <div class="st">${best.map(b => { const c = TV_CK[b.key]; return `<div class="sr"><b>${E((tvWFmt[c.f] || tvWInt)(b.n))}</b><span>${E(c.l)}${b.of >= 3 ? `<em class="${b.rank === 1 ? "one" : ""}">${b.rank === 1 ? "N°1 🏆" : tvWOrd(b.rank) + " sur " + b.of}</em>` : ""}</span></div>`; }).join("")}</div>${extra}
    <div class="ft"><span>La famille</span><i>✦ Joyeux Noël ✦</i></div></div>`;
}

/* ---------- Les scènes ---------- */
function tvWScenes(w){
  const S = [], E = tvEsc, N = tvWNb, R = w.ranks || {}, P = w.plus || {}, RW = w.rewind || {}, U = w.usage || {}, A = w.artists || {}, T = w.table || [], TRO = w.trophies || [];
  const byName = {}; T.forEach(p => { byName[p.name] = p; }); const person = n => byName[n] || {name: n}, byId = id => T.find(p => +p.id === +id);
  const YEAR = w.since ? new Date(Date.parse(w.since) + 864e5).getFullYear() : new Date().getFullYear();
  const DEP = U.from ? "Depuis le " + new Date(U.from).toLocaleDateString("fr-FR", {day: "numeric", month: "long", timeZone: "Europe/Paris"}) : "";   // l'usage n'est mesuré que depuis cette date : on l'écrit
  const TH = ["w1", "w2", "w3", "w4", "w5", "w6", "w7", "w10", "w8", "w11", "w9"]; let ti = 0, di = 0; const nextT = () => TH[ti++ % TH.length];
  const wrap = (deco, inner) => `<div class="wsc">${tvWDecor(di++, deco || {})}<div class="wc">${inner}</div></div>`;
  const sc = (t, deco, inner, seq = [], fin, more = {}) => { S.push({t: t || nextT(), h: wrap(deco, inner), seq, fin, ...more}); };
  const kick = (t, s, r = -2) => `<span class="wk abs" data-s="${s}" style="--r:${r}deg;left:90px;top:62px">${E(N(t))}</span>`;
  const stampFx = () => { tvSfx.stamp(); tvFx.confetti(70, 960, 760, 1000, .6); };
  const ding = () => tvSfx.ding(), pop = () => tvSfx.pop(), tick = () => tvSfx.tick();
  const col = (...p) => `<div class="abs" style="left:90px;right:90px;top:170px;bottom:170px;display:flex;flex-direction:column;justify-content:center;gap:34px;align-items:flex-start">${p.join("")}</div>`;
  const num = (to, fmt, s, size, extra = "") => `<div class="wn" ${s != null ? `data-s="${s}"` : ""} data-to="${to}" data-fmt="${fmt}" data-dur="1700" style="font-size:${size}px;${extra}">0</div>`;
  const panel = (t, s, cls = "", r = 1, st = "") => `<div class="wl ${cls}" data-s="${s}" style="--r:${r}deg;${st}">${t}</div>`;
  const nm = p => tvWNm(p && p.name), pl = (n, a, b) => `${n} ${n > 1 ? b || a + "s" : a}`;
  const chap = (title, sub, emoji) => sc(null, {g: emoji, l: true, b: title}, `<div class="wchap"><div class="no em" data-s="1">${emoji}</div><div class="tx"><div class="wh" data-s="2" style="font-size:${tvWFit(title, 220, 110, 1000, .6)}px">${E(title)}</div><span class="wk" data-s="3" style="--r:2deg">${E(N(sub))}</span></div></div>`, [[0, 1, () => tvSfx.stamp()], [450, 2], [900, 3, ding]]);

  // ----- Deviner avant la révélation -----
  let qn = 0;
  const canAsk = T.length >= 4, order = T.slice().sort((a, b) => nm(a).localeCompare(nm(b), "fr"));
  const ask = (key, text) => { if(!canAsk) return; qn++;
    const per = Math.max(6, Math.ceil(order.length / 2)), av = Math.min(148, Math.floor(1000 / per));
    sc(null, {noShapes: true, gt: "?", b: "À vos téléphones"}, `<span class="wk abs" data-s="1" style="--r:-2deg;left:90px;top:62px">Question ${qn}</span>
      <div class="abs wqn" data-s="3" style="right:90px;top:50px;--r:2deg">📱 <b data-live="n">0</b><span data-live="of"></span></div>
      <div class="abs wh" data-s="2" style="left:90px;width:1740px;top:185px;font-size:${text.length > 52 ? 96 : text.length > 34 ? 112 : 130}px;line-height:.95">${E(N(text))}</div>
      <div class="abs wface" data-s="3" style="grid-template-columns:repeat(${per},1fr)">${order.map(p => `<div>${tvWAv(p, av)}<b${per > 5 && nm(p).length > 9 ? ` style="font-size:${nm(p).length > 11 ? 30 : 36}px"` : ""}>${E(nm(p))}</b></div>`).join("")}</div>`,
      [[0, 1, ding], [350, 2, () => tvSfx.stamp()], [1200, 3, () => tvSfx.whoosh()]], null,
      {ask: {key, text: N(text), options: order.map(p => ({id: +p.id, name: nm(p)}))}, live: (root, st) => { const q = st.quiz, on = q && q.key === key, set = (k, v) => { const e = root.querySelector(`[data-live="${k}"]`); if(!e || e.textContent === String(v)) return; e.textContent = v; if(k === "n" && +v > 0){ tvSfx.pop(); const b = e.parentNode; b.classList.remove("bump"); void b.offsetWidth; b.classList.add("bump"); } };
        set("n", on ? q.n || 0 : 0); set("of", on && q.of ? ` / ${Math.max(q.of, q.n || 0)}` : ""); }}); };
  // Qui a trouvé, et ce que la famille avait dit
  const box = (st = "") => `<div class="abs wfound" data-live="found" style="${st}" hidden></div>`;
  const found = (key, ids) => (root, st) => { const e = root.querySelector('[data-live="found"]'), q = st.quiz; if(!e) return;
    const ok = q && q.key === key && q.closed && (q.tally || []).length, sig = ok ? JSON.stringify([q.found, q.tally]) : ""; if(e.dataset.sig === sig) return; e.dataset.sig = sig; e.hidden = !ok; if(!ok) return;
    const n = q.tally.reduce((a, x) => a + x.n, 0), f = q.found || [], who = f.map(byId).filter(Boolean).slice(0, 5), top = q.tally[0], miss = !ids.map(Number).includes(+top.id) && top.n > f.length && byId(top.id);
    e.innerHTML = `<b>${f.length ? E(N(`${f.length} sur ${n} ${f.length > 1 ? "ont" : "a"} trouvé`)) : "Personne n'a trouvé"}</b>${who.length ? `<div>${who.map(p => tvWAv(p, 64)).join("")}</div>` : ""}${miss ? `<small>${E(N(`Vous aviez dit : ${nm(miss)}.`))}</small>` : ""}`; };
  const ansOf = (key, ids, at) => canAsk ? {ans: {key, answer: ids.map(Number)}, at, live: found(key, ids)} : {};

  // Un concours : la roulette des visages, le nom, puis les suivants
  const contest = c => {
    const rk = R[c.k]; if(!rk || !rk.rows || rk.rows.length < 3) return;
    const rows = rk.rows, win = rows[0], rest = rows.slice(1, 5), fm = tvWFmt[c.fmt], ties = rows.filter(r => r.n === win.n), mx = win.n, ord = rows.map((_, i) => i).sort((a, b) => ((a * 7 + 3) % 5) - ((b * 7 + 3) % 5));
    ask(c.k, c.q);
    sc(null, {g: c.g, b: c.tag, noShapes: true}, `
      <div class="wq" data-s="1"><div class="wh" style="font-size:${c.q.length > 34 ? 120 : 150}px">${E(N(c.q))}</div><div class="wroul">${ord.map(i => `<span data-w="${i}">${tvWAv(rows[i], 210)}</span>`).join("")}</div></div>
      <div class="wwin" data-s="3"><div class="top">${tvWAv(win, 300, "crown")}<div class="nm" style="font-size:${tvWFit(nm(win), 190, 80, 470, .62)}px">${E(nm(win))}</div></div>
        ${num(win.n, c.fmt, null, c.fmt === "eur" ? 190 : 260)}
        <div class="wh" style="font-size:54px;text-shadow:5px 5px 0 var(--ink)">${E(N(c.unit))}</div>
        <div class="wl y" style="font-size:46px;padding:12px 30px;--r:-1deg">${E(N(ties.length > 1 ? `Ex æquo avec ${nm(ties[1])}.` : c.joke(win, rows)))}</div></div>
      <div class="wrows">${rest.map((r, i) => `<div class="wrow" data-s="${i + 4}" style="--w:${Math.max(30, Math.round(r.n / mx * 100))}%;--r:${i % 2 ? .5 : -.5}deg"><div class="rk">${1 + rows.filter(x => x.n > r.n).length}</div>${tvWAv(r, 100)}<div class="nm">${E(nm(r))}</div><div class="v">${E(fm(r.n))}</div><i class="tr"></i></div>`).join("")}</div>
      ${box("left:1010px;top:780px;width:820px")}`,
      [[0, 1, () => { tvWRoulette(c, rows, ord); }], [3300, 2, root => { const q = root.querySelector(".wq"); if(q) q.classList.add("out"); tvSfx.stamp(); tvFx.confetti(110, 480, 760, 900, .8); }], [3300, 3], [4300, 4, pop], [4700, 5, pop], [5100, 6, pop], [5500, 7, pop]],
      root => { const q = root.querySelector(".wq"); if(q) q.classList.add("out"); }, ansOf(c.k, ties.map(r => r.id), 3500));
  };

  // ===== Ouverture : 3, 2, 1, puis le titre =====
  const wall = T.length ? Array.from({length: 28}, (_, i) => tvWAv(T[i % T.length], 200)).join("") : "";
  sc("w0", {noShapes: true, b: "Wrapped · Noël " + YEAR}, `
    <div class="wfaceswall">${wall}</div>
    <div class="wcd c1" data-s="1"><b>3</b></div><div class="wcd c2" data-s="2"><b>2</b></div><div class="wcd c3" data-s="3"><b>1</b></div>
    <div class="ctr" style="top:210px"><div class="wtitle" data-s="4" style="justify-content:center">${"WRAPPED".split("").map((c, i) => `<span style="--i:${i}">${c}</span>`).join("")}</div></div>
    <div class="ctr" style="top:640px"><span class="wk" data-s="5" style="--r:-3deg;font-size:70px">La famille · ${YEAR}</span></div>`,
    [[0, 1, tick], [900, 2, tick], [1800, 3, tick], [2700, 4, () => { tvSfx.fanfare(); tvFx.confetti(240); }], [3600, 5, ding]]);

  // ===== Ensemble =====
  if(RW.ideas){
    const tiles = [[RW.ideas, "💡", "idées ajoutées"], [(P.devices || {}).visits, "🚪", U.from ? "visites dès le " + new Date(U.from).toLocaleDateString("fr-FR", {day: "numeric", month: "numeric", timeZone: "Europe/Paris"}) : "visites du site"], [RW.stickers, "🎨", "stickers posés"], [RW.reactions, "💚", "réactions"]].filter(t => t[0] > 0);
    sc(null, {g: "⏪", noShapes: true}, `${kick("On rembobine", 1)}
      <div class="abs wtiles" style="left:90px;top:200px">${tiles.map(([n, e, l], i) => `<div class="wtile" data-s="${i + 2}" style="--r:${[-1.2, 1, 1.2, -1][i]}deg"><div class="em">${e}</div><div><b data-to="${n}" data-dur="1600">0</b><span style="white-space:nowrap${l.length > 16 ? ";font-size:46px" : ""}">${E(l)}</span></div></div>`).join("")}</div>`,
      [[0, 1, ding], ...tiles.map((_, i) => [700 + i * 650, i + 2, pop])]);
  }
  const mos = (P.mosaic || []).filter(u => /^(https:|data:image\/)/.test(u)).slice(0, 48);
  if(mos.length >= 12 && RW.photos){
    const sans = RW.ideas - RW.photos;
    sc(null, {noShapes: true, b: "Les photos"}, `<div class="wmos2" data-s="1">${mos.map((u, i) => `<i style="background-image:url(&quot;${E(u)}&quot;);--r:${[-2, 1.5, -1, 2, -1.5, 1][i % 6]}deg;transition-delay:${(i * 55 + (i * 37) % 120) | 0}ms"></i>`).join("")}</div>
      <div class="ctr" style="top:270px"><div class="wl y" data-s="2" style="--r:-3deg;font-size:130px;padding:26px 70px"><b data-to="${RW.photos}" data-dur="1500">0</b> idées en photo</div></div>
      ${sans > 0 ? `<div class="ctr" style="top:560px"><div class="wl" data-s="3" style="--r:2deg">${N(sans > 1 ? `${sans} n'en ont pas. On imagine.` : "Une seule n'en a pas. On imagine.")}</div></div>` : ""}`,
      [[0, 1, () => tvSfx.whoosh()], [1700, 2, stampFx], [3300, 3, ding]]);
  }
  if(P.sum > 0){
    const dy = Math.floor(P.sum / 449), nb = Math.min(dy, 24);
    sc(null, {g: "💶", b: "Les souhaits", noShapes: true}, `${kick("Tout ce qu'on demande", 1)}
      <div class="abs" style="left:90px;top:190px">${num(P.sum, "eur", 2, 330)}</div>
      ${dy >= 2 ? `<div class="abs" style="left:90px;top:535px;width:1740px"><div class="wgifts" data-s="3" style="gap:4px 8px;width:1740px">${Array.from({length: nb}, () => `<i style="font-size:${nb > 13 ? 98 : 118}px">🎁</i>`).join("")}</div></div>
      <div class="abs" style="left:90px;top:780px"><div class="wl y" data-s="4" style="--r:-1deg">${N(`Ou ${dy} Dyson Airwrap. Père Noël, à toi de voir.`)}</div></div>` : ""}`,
      [[0, 1, ding], [400, 2, () => tvSfx.drumroll(1.5)], [2200, 3, () => { [...document.querySelectorAll(".scn:not(.ghost) .wgifts i")].forEach((e, i) => setTimeout(() => { e.classList.add("on"); tvSfx.tick(); }, i * 110)); }], [2200 + nb * 110 + 300, 4, stampFx]],
      root => root.querySelectorAll(".wgifts i").forEach(e => e.classList.add("on")));
  }

  contest({k: "ideas", q: "Qui a ajouté le plus d'idées ?", tag: "Les idées", unit: "idées sur la liste", fmt: "int", g: "💡", joke: (x, r) => x.n >= 15 ? `Le Père Noël demande un deuxième traîneau.` : "Le Père Noël a de quoi faire."});

  const words = (w.words || []).slice(0, 5);
  if(words.length >= 3){
    const mx = words[0].n, ad = words.find(x => /^adaptateur/.test(x.word)), jk = ad && ad !== words[0] ? `${ad.n} adaptateurs. Il faut bien brancher tout ça.` : "";
    sc(null, {gt: "abc", b: "Les mots", noShapes: true}, `${kick("Les mots qui reviennent le plus", 1)}
      <div class="wcloud abs" style="bottom:${jk ? 330 : 190}px">${words.slice().reverse().map((x, i) => { const rank = words.length - i; return `<div class="wd ${rank === 1 ? "top" : ""}" data-s="${i + 2}" style="font-size:${Math.round(84 + x.n / mx * 84)}px;--r:${[-3, 2, -2, 3, -1][i % 5]}deg">${E(x.word)}<b>×${x.n}</b></div>`; }).join("")}</div>
      ${jk ? `<div class="abs" style="left:90px;top:790px">${panel(E(N(jk)), 9, "y", -1)}</div>` : ""}`,
      [[0, 1, ding], ...words.map((_, i) => [800 + i * 650, i + 2, i === words.length - 1 ? stampFx : pop]), [800 + words.length * 650 + 700, 9, ding]]);
  }
  const stores = (w.stores || []).filter(s => s.store).slice(0, 5);
  if(stores.length >= 3 && P.ideas){
    const top = stores[0], mx = top.n, share = top.n / P.ideas, name = tvWShop(top.store);
    sc(null, {g: "🛍️", b: "Les magasins", noShapes: true}, `${kick("Le magasin de la famille", 1)}
      <div class="abs wring" data-s="2" style="left:130px;top:190px;width:460px;height:460px;--c:1068;--p:${share}"><svg width="460" height="460" viewBox="0 0 400 400"><circle class="bg" cx="200" cy="200" r="170" stroke-width="46"/><circle class="fg" cx="200" cy="200" r="170" stroke-width="46" transform="rotate(-90 200 200)"/></svg><div class="ct" style="font-size:130px"><span data-to="${Math.round(100 * share)}" data-fmt="pct">0</span></div></div>
      <div class="abs" style="left:700px;top:190px;width:1130px;display:flex;flex-direction:column;gap:18px">${stores.map((s, i) => `<div data-s="${i + 3}" class="wshop"><div class="wh">${E(tvWShop(s.store))}</div><div class="wbar ${i ? "" : "y"}" style="--w:${Math.round(110 + s.n / mx * 510)}px">${s.n}</div></div>`).join("")}</div>
      <div class="abs" style="left:90px;top:780px">${panel(E(N(/^amazon$/i.test(name) ? `${top.n} idées sur ${P.ideas}. Le Père Noël livre en carton.` : `${name} : ${top.n} idées sur ${P.ideas}.`)), 9, "y", -1)}</div>`,
      [[0, 1, ding], [500, 2, () => tvSfx.drumroll(1.2)], ...stores.map((_, i) => [1700 + i * 380, i + 3, i ? tick : stampFx]), [1700 + stores.length * 380 + 500, 9, stampFx]]);
  }

  // ===== La plus petite et la plus grande idée =====
  const c = RW.cheapest, g = RW.priciest;
  if(c && g && c.price > 0 && g.price > c.price * 4 && person(c.name).id != null){
    const same = c.name === g.name, tc = tvWCut(c.title), tg = tvWCut(g.title);
    ask("petit", `Qui a demandé « ${tvWCut(c.title, 34)} » à ${tvWEur(c.price)} ?`);
    const side = (x, t, s, cls, size) => `<div class="wside" data-s="${s}">${num(x.price, "eur", null, size)}<div class="wl ${cls}" style="font-size:44px;padding:14px 30px;max-width:760px">${E(N(t))}</div></div>`;
    const who = (x, s, again) => `<div class="wwho" data-s="${s}">${tvWAv(person(x.name), 120)}<div class="wh" style="font-size:${tvWFit((again ? "Encore " : "") + nm(x), 96, 50, 620, .66)}px">${again ? "Encore " : ""}${E(nm(x))}</div></div>`;
    sc(null, {noShapes: true, g: "⚖️", b: "Le grand écart"}, `${kick("Le grand écart", 1)}
      <div class="wgap"><div>${side(c, tc, 1, "", 210)}${who(c, 2)}</div><div class="wvs" data-s="3">VS</div><div>${side(g, tg, 4, "y", 270)}${who(g, 5, same)}</div></div>
      <div class="abs" style="right:90px;top:62px"><span class="wk" data-s="6" style="--r:3deg">${N(`${Math.round(g.price / c.price)} fois plus cher`)}</span></div>
      ${box("left:90px;top:790px;width:820px")}`,
      [[0, 1, () => tvSfx.drumroll(1.8)], [2100, 2, stampFx], [3900, 3, tick], [4500, 4, () => tvSfx.stamp()], [6300, 5, stampFx], [7300, 6, ding]], null, ansOf("petit", [person(c.name).id], 2300));
  }

  // ===== Quand on se connecte =====
  const hrs = U.hours || [];
  if(hrs.some(x => x)){
    const mx = Math.max(...hrs), pkH = hrs.indexOf(mx);
    const r0 = 118, L = 240, bars = hrs.map((n, h) => { const a = (h * 15 - 90) * Math.PI / 180, len = Math.max(12, Math.round(n / mx * L)), x1 = 390 + Math.cos(a) * r0, y1 = 390 + Math.sin(a) * r0, x2 = 390 + Math.cos(a) * (r0 + len), y2 = 390 + Math.sin(a) * (r0 + len);
      return `<line class="hb ${h === pkH ? "pk" : ""}" style="--l:${len};transition-delay:${h * 45}ms" x1="${x1.toFixed(1)}" y1="${y1.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${y2.toFixed(1)}"/>`; }).join("");
    const lbl = [0, 6, 12, 18].map(h => { const a = (h * 15 - 90) * Math.PI / 180; return `<text x="${(390 + Math.cos(a) * 372).toFixed(1)}" y="${(390 + Math.sin(a) * 372 + 12).toFixed(1)}">${h} h</text>`; }).join("");
    const jk = pkH >= 18 && pkH <= 20 ? "Pile quand il faut mettre la table." : pkH === 12 || pkH === 13 ? "Entre le plat et le dessert." : pkH >= 21 ? "Le téléphone au lit, donc." : pkH >= 9 && pkH <= 17 ? "En pleine journée. On ne dira rien." : "Avant le café.";
    sc(null, {g: "🕒", l: true, b: "Les heures", noShapes: true}, `<div class="wdial" data-s="1"><svg viewBox="0 0 780 780">${bars}${lbl}<g class="nd" style="--a:${720 + pkH * 15}deg"><line x1="390" y1="390" x2="390" y2="40" stroke="#17131f" stroke-width="8" stroke-linecap="round" opacity=".55"/></g><circle cx="390" cy="390" r="100" fill="#f6ecd6" stroke="#17131f" stroke-width="9"/><text x="390" y="420" style="font-size:90px;stroke:none">🕒</text></svg></div>
      <div class="abs" style="left:1000px;top:130px;width:830px;display:flex;flex-direction:column;gap:34px;align-items:flex-start"><span class="wk" data-s="2" style="--r:2deg">L'heure de pointe</span><div class="wn" data-s="2" style="font-size:340px">${pkH}&nbsp;h</div>
        ${panel(N(jk) + (DEP ? `<small>${E(N(DEP))}</small>` : ""), 3, "", -1)}</div>`,
      [[0, 1, () => tvSfx.whoosh()], [1700, 2, stampFx], [2900, 3, pop]]);
  }
  const owl = U.owl, oh = owl && String(owl.at).match(/^(\d\d):(\d\d)$/), op = owl && person(owl.name);
  if(oh && op.id != null){
    const at = `${+oh[1]} h ${oh[2]}`, both = U.lark && U.lark.name === owl.name && U.lark.at === owl.at, rec = R.visits && R.visits.rows && R.visits.rows[0] && R.visits.rows[0].name === owl.name ? R.visits.rows[0].n : 0;
    ask("nuit", `Qui était sur le site à ${at} du matin ?`);
    sc("w10", {g: "🌙", b: "En pleine nuit", noShapes: true}, `<div class="abs wn" data-s="1" style="left:90px;top:80px;font-size:330px">${N(at)}</div>
      <div class="abs" data-s="2" style="left:90px;top:430px;display:flex;align-items:center;gap:44px">${tvWAv(op, 260)}<div class="wh" style="font-size:${tvWFit(nm(op), 210, 90, 1300)}px">${E(nm(op))}</div></div>
      <div class="abs" style="left:90px;top:755px">${panel(E(N(both || +oh[1] >= 4 ? "Couche-tard ou lève-tôt ?" : "Le Père Noël, lui, dormait.")), 3, "y", -1)}</div>
      ${rec ? `<div class="abs" style="right:90px;top:120px">${panel(E(N(`${rec} visites en tout : le record.`)) + (DEP ? `<small>${E(N(DEP))}</small>` : ""), 4, "", 2, "font-size:50px;max-width:560px")}</div>` : ""}
      ${box("right:90px;top:745px;width:760px")}`,
      [[0, 1, () => tvSfx.drumroll(1.8)], [2100, 2, stampFx], [3300, 3, pop], [4600, 4, ding]], null, ansOf("nuit", [op.id], 2300));
  }
  const scr = P.screens || {};
  if(scr.mine > 0 && scr.other / scr.mine >= 1.2){
    const ratio = Math.round(scr.other / scr.mine * 10) / 10, mx = scr.other;
    sc(null, {g: "👀", l: true, b: "Chez les voisins", noShapes: true}, `${kick("Chez les voisins", 1)}
      <div class="abs" style="left:90px;top:200px;width:1700px;display:flex;flex-direction:column;gap:56px">
        <div data-s="2"><div class="wh" style="font-size:60px;text-shadow:5px 5px 0 var(--ink);margin-bottom:12px">Sur sa propre liste</div><div class="wbar" style="--w:${Math.max(230, Math.round(scr.mine / mx * 1250))}px">${tvWHm(scr.mine)}</div></div>
        <div data-s="3"><div class="wh" style="font-size:60px;text-shadow:5px 5px 0 var(--ink);margin-bottom:12px">Sur les listes des autres</div><div class="wbar y" style="--w:1250px">${tvWHm(scr.other)}</div></div></div>
      <div class="abs" style="left:1330px;top:190px"><span class="wk" data-s="4" style="--r:-6deg;font-size:150px;padding:14px 50px">×&nbsp;${E(String(ratio).replace(".", ","))}</span></div>
      <div class="abs" style="left:90px;top:750px"><div class="wl" data-s="5" style="--r:1deg">${N("Pour trouver des idées, bien sûr.")}${DEP ? `<small>${E(N(DEP))}</small>` : ""}</div></div>`,
      [[0, 1, ding], [500, 2, pop], [1500, 3, pop], [3000, 4, stampFx], [4000, 5, ding]]);
  }

  contest({k: "mods", q: "Qui change le plus d'avis ?", tag: "Les changements d'avis", unit: "modifications", fmt: "int", g: "🌀", joke: x => { const p = byId(x.id); return p && p.ideas > 1 ? `Pour ${p.ideas} idées sur la liste.` : "Rien n'est jamais définitif."; }});
  contest({k: "sum", q: "Qui a la liste la plus chère ?", tag: "Les rêves", unit: "de souhaits", fmt: "eur", g: "💎", joke: x => { const f = P.sum / x.n, k = Math.round(f); return k >= 2 && k <= 6 ? `${f > k * 1.03 ? "Près d'un" : f < k * .97 ? "Plus d'un" : "Un"} euro sur ${["deux", "trois", "quatre", "cinq", "six"][k - 2]}, à une seule liste.` : "Le Père Noël demande un crédit."; }});

  // ===== Entre nous =====
  const gv = R.given && R.given.rows && R.given.rows[0], allG = T.reduce((a, p) => a + (+p.given || 0), 0);
  if(gv && allG >= 10 && gv.n / allG >= .3){
    const share = gv.n / allG, half = share > .5 ? "Plus de la moitié" : share >= .45 ? "Presque la moitié" : share >= .36 ? "Plus d'un tiers" : "Un tiers";
    sc(null, {g: "💚", b: "Les réactions", noShapes: true}, `${kick(`${allG} réactions. ${half} viennent de…`, 1)}
      <div class="abs wring" data-s="2" style="left:130px;top:200px;width:520px;height:520px;--c:1068;--p:${share}"><svg width="520" height="520" viewBox="0 0 400 400"><circle class="bg" cx="200" cy="200" r="170" stroke-width="46"/><circle class="fg" cx="200" cy="200" r="170" stroke-width="46" transform="rotate(-90 200 200)"/></svg><div class="ct" style="font-size:210px"><span data-to="${gv.n}">0</span></div></div>
      <div class="abs" data-s="3" style="left:780px;top:270px;display:flex;align-items:center;gap:44px">${tvWAv(gv, 320)}<div class="wh" style="font-size:${tvWFit(nm(gv), 260, 90, 680)}px">${E(nm(gv))}</div></div>
      <div class="abs" style="left:780px;top:690px">${panel(N("Les autres, on vous attend."), 4, "y", -1)}</div>`,
      [[0, 1, ding], [500, 2, () => tvSfx.drumroll(1.8)], [2700, 3, stampFx], [3900, 4, pop]]);
  }
  const wsh = P.wishes;
  if(wsh && wsh.n >= 3){
    const n = Math.min(wsh.n, 8);
    sc(null, {g: "🎂", b: "Joyeux anniversaire", noShapes: true}, `${kick("Joyeux anniversaire", 1)}
      <div class="abs" data-s="2" style="left:90px;top:265px;display:flex;align-items:center;gap:50px">${tvWAv(person(wsh.name), 280, "crown")}<div class="wh" style="font-size:${tvWFit(tvWNm(wsh.name), 260, 100, 1250)}px">${E(tvWNm(wsh.name))}</div></div>
      <div class="abs wmanyemo" style="left:90px;top:575px;width:1740px;gap:0 10px">${Array.from({length: n}, (_, i) => `<i style="font-size:150px">${["🎈", "🎉", "🎂", "🎁"][i % 4]}</i>`).join("")}</div>
      <div class="abs" style="left:90px;top:785px">${panel(E(N(`${wsh.n} personnes y ont pensé sur le site.`)), 4, "y", -1)}</div>`,
      [[0, 1, ding], [500, 2, stampFx], [1300, 3, () => { [...document.querySelectorAll(".scn:not(.ghost) .wmanyemo i")].forEach((e, i) => setTimeout(() => { e.classList.add("on"); tvSfx.pop(); }, i * 180)); }], [1300 + n * 180 + 300, 4, ding]],
      root => root.querySelectorAll(".wmanyemo i").forEach(e => e.classList.add("on")));
  }
  const mus = (A.music || []).filter(m => m.title);
  if(mus.length >= 2){
    const rowsN = Math.ceil(mus.length / 2), hh = Math.min(165, Math.floor((720 - (rowsN - 1) * 14) / rowsN)), rr = mus.findIndex(m => /never gonna give you up/i.test(m.title));
    sc(null, {g: "🎵", b: "La playlist de la famille", noShapes: true}, `${kick("La playlist de la famille", 1)}
      <div class="wjuke2" style="grid-template-rows:repeat(${rowsN},${hh}px)">${mus.map((m, i) => `<div class="jr" data-s="${i + 2}" style="--r:${i % 2 ? .4 : -.4}deg${i === rr ? ";z-index:5" : ""}">${tvWAv(person(m.name), Math.min(110, hh - 34))}<div><b>${E(tvWNm(m.name))}</b><span>${E(tvWSong(m.title))}</span></div>${i === rr ? `<em class="wk" data-s="30" style="--r:-7deg">C'est un piège</em>` : ""}</div>`).join("")}</div>`,
      [[0, 1, ding], ...mus.map((_, i) => [600 + i * 420, i + 2, pop]), [600 + mus.length * 420 + 700, 30, rr >= 0 ? stampFx : null]]);
  }

  // ===== Les trophées : un par personne. Deux ont leur scène (deux nombres qui jurent), les autres arrivent en rafale. =====
  if(TRO.length){
    chap("Les trophées", "Un par personne", "🏅");
    const duo = (x, a, la, b, lb, punch) => { const p = person(x.name);
      sc(null, {noShapes: true, g: x.emoji, b: x.title}, `<div class="wduo"><div data-s="1"><div class="wn">${E(N(a))}</div><div class="wh">${E(N(la))}</div></div><div data-s="2"><div class="wn">${E(N(b))}</div><div class="wh">${E(N(lb))}</div></div></div>
        <div class="abs" data-s="3" style="left:90px;top:520px;display:flex;align-items:center;gap:44px">${tvWAv(p, 240, "crown")}<div><span class="wk" style="--r:-2deg">${x.emoji} ${E(x.title)}</span><div class="wh" style="margin-top:22px;font-size:${tvWFit(nm(p), 170, 80, 1300)}px">${E(nm(p))}</div></div></div>
        <div class="abs" style="left:90px;top:800px">${panel(E(N(punch)) + (DEP ? ` <small style="display:inline">${E(N(DEP))}</small>` : ""), 4, "y", -1)}</div>`,
        [[0, 1, () => tvSfx.stamp()], [1400, 2, () => tvSfx.stamp()], [3200, 3, () => { tvSfx.tada(); tvFx.confetti(90, 700, 760, 900, .7); }], [4300, 4, ding]]); };
    const mini = TRO.find(x => x.key === "minimal"), fast = TRO.find(x => x.key === "speed"), pm = mini && person(mini.name), pf = fast && person(fast.name), solo = [];
    if(pf && pf.mins){ solo.push(fast.id); duo(fast, String(pf.visits), pf.visits > 1 ? "visites" : "visite", tvWHm(pf.mins), "en tout", "Le temps de dire bonjour."); }
    if(pm && pm.mins >= 20){ solo.push(mini.id); duo(mini, tvWHm(pm.mins), "sur le site", "1", "idée", "Mais la bonne."); }
    // La plus longue attente : l'idée « le lien, demain », montrée telle qu'elle est sur la liste
    const late = TRO.find(x => x.key === "promise");
    if(late){ solo.push(late.id); const p = person(late.name);
      sc(null, {noShapes: true, g: late.emoji, b: late.title}, `${kick(late.emoji + " " + late.title, 1)}
        <div class="abs" data-s="2" style="left:90px;top:235px;display:flex;align-items:center;gap:44px">${tvWAv(p, 170, "crown")}<div class="wh" style="font-size:${tvWFit(nm(p), 150, 80, 1300)}px">${E(nm(p))}</div></div>
        <div class="abs" data-s="3" style="left:90px;top:455px;width:1150px;box-sizing:border-box;background:var(--paper);color:var(--ink);border:8px solid var(--ink);border-radius:32px;box-shadow:14px 14px 0 var(--ink);padding:30px 44px;transform:rotate(-1.2deg)">
          <div style="font-size:36px;font-weight:700;opacity:.65">Sur sa liste, sans photo ni lien :</div><div style="font-size:70px;font-weight:800;line-height:1.05;margin-top:14px">« ${E(N(late.gift))} »</div></div>
        <div class="abs" data-s="4" style="left:1330px;top:420px;width:500px;text-align:center"><div class="wn" style="font-size:300px">${+late.days}</div><div class="wh" style="font-size:80px;margin-top:16px">${+late.days > 1 ? "jours" : "jour"}</div></div>
        <div class="abs" style="left:90px;top:775px">${panel(E(N("Demain, c'est toujours demain.")), 5, "y", -1)}</div>`,
        [[0, 1, ding], [900, 2, () => tvSfx.drumroll(1.2)], [2300, 3, () => tvSfx.stamp()], [4200, 4, () => { tvSfx.tada(); tvFx.confetti(90, 1500, 600, 700, .7); }], [6000, 5, ding]]); }
    const rest = TRO.filter(x => !solo.includes(x.id)), packs = Math.max(1, Math.ceil(rest.length / 6)), size = Math.ceil(rest.length / packs);
    for(let k = 0; k < packs; k++){ const L = rest.slice(k * size, (k + 1) * size); if(!L.length) continue;
      sc(null, {noShapes: true, g: "🏆", b: "Les trophées"}, `${kick(packs > 1 ? `Les trophées, ${k + 1} sur ${packs}` : "Les trophées", 1)}
        <div class="wtros">${L.map((x, i) => `<div data-s="${i + 2}" style="--r:${[-1, .8, -.6, 1, -.8, .6][i]}deg;${L.length <= 4 ? "width:800px" : ""}"><div class="t"><i>${E(x.emoji)}</i><b>${E(N(x.title))}</b></div><div class="p">${tvWAv(person(x.name), 88)}<strong>${E(tvWNm(x.name))}</strong></div><p>${E(N(x.fact))}</p></div>`).join("")}</div>`,
        [[0, 1, ding], ...L.map((_, i) => [900 + i * 1500, i + 2, () => { tvSfx.stamp(); tvFx.confetti(26, 340 + (i % 3) * 620, i < 3 ? 520 : 900, 300, .5); }])]); }
  }

  // ===== Coulisses (seulement quand les listes sont ouvertes : la base décide) =====
  const b = w.backstage;
  if(b){
    chap("Les coulisses", "Tout est ouvert, on peut parler", "🎬");
    const who = (tg, nameTxt, detail, g) => sc(null, {g, b: tg, noShapes: true}, `${kick(tg, 1)}<div class="abs" data-s="2" style="left:90px;top:250px;display:flex;align-items:center;gap:50px">${tvWAv(person(nameTxt), 330)}<div class="wh" style="font-size:${tvWFit(tvWNm(nameTxt), 230, 90, 1280)}px">${E(tvWNm(nameTxt))}</div></div><div class="abs" style="left:90px;top:680px">${panel(E(N(detail)), 3, "y", -1, "max-width:1740px")}</div>`, [[0, 1, () => tvSfx.drumroll(1.2)], [1500, 2, stampFx], [2700, 3, pop]]);
    const big = (tg, n, fmt, detail, g) => sc(null, {g, b: tg, noShapes: true}, col(`<span class="wk" data-s="1" style="--r:-2deg">${E(N(tg))}</span>`, num(n, fmt, 2, 430), panel(E(N(detail)), 3, "y", -1)), [[0, 1, ding], [500, 2, () => tvSfx.drumroll(1.2)], [1900, 3, stampFx]]);
    if((b.race || []).length >= 2){ const L = b.race.slice(0, 6), mx = Math.max(...L.map(x => x.total), 1);
      sc(null, {g: "🏁", b: "La course des listes", noShapes: true}, `${kick("Les listes les plus gâtées", 1)}<div class="abs" style="left:90px;top:190px;width:1740px;display:flex;flex-direction:column;gap:20px">${L.map((x, i) => `<div style="display:flex;align-items:center;gap:26px" data-s="${L.length - i + 1}">${tvWAv(person(x.name), 96)}<div class="wh" style="width:400px;font-size:${tvWFit(tvWNm(x.name), 48, 40, 390, .66)}px;text-shadow:5px 5px 0 var(--ink);text-align:right">${E(tvWNm(x.name))}</div><div class="wbar ${i ? "" : "y"}" style="--w:${Math.max(110, Math.round(x.total / mx * 1000))}px;height:86px">${x.total}</div></div>`).join("")}</div>`,
        [[0, 1, ding], ...L.map((_, i) => [500 + i * 480, i + 2, i === L.length - 1 ? stampFx : tick])]); }
    if(b.first) who("Le premier cadeau pris", b.first.by, `« ${tvWCut(b.first.title)} », pour ${tvWNm(b.first.list)}.`, "🥇");
    if(b.fastest && b.fastest.seconds != null){ const sec = +b.fastest.seconds, m = Math.round(sec / 60); big("La prise la plus rapide", sec < 120 ? sec : m, "int", `${sec < 120 ? "secondes" : "minutes"}. ${tvWNm(b.fastest.by)} sur « ${tvWCut(b.fastest.title, 34)} ».`, "⚡"); }
    if(b.latest) who("La prise la plus tardive", b.latest.by, `${String(b.latest.at).replace(/^0?(\d+):/, "$1 h ")} : « ${tvWCut(b.latest.title)} ».`, "🌙");
    if(b.top && b.top.of >= 5) big("Les ★ très envie", b.top.n, "int", `sur ${b.top.of} déjà pris. Le message est passé.`, "⭐");
    if(b.mind >= 5) big("« Je ne l'offre plus »", b.mind, "int", "changements d'avis, en silence.", "🔁");
    if((b.full || []).length) sc(null, {g: "🧹", b: "Listes vidées", noShapes: true}, `${kick(b.full.length > 1 ? "Listes vidées" : "Liste vidée", 1)}<div class="abs wface" data-s="2" style="bottom:auto;top:230px;grid-template-columns:repeat(${Math.min(5, b.full.length)},1fr)">${b.full.slice(0, 5).map(x => `<div>${tvWAv(person(x), b.full.length === 1 ? 370 : 250)}<b style="font-size:${b.full.length === 1 ? 84 : 54}px">${E(tvWNm(x))}</b></div>`).join("")}</div><div class="abs" style="left:90px;top:780px">${panel(N("Tout est pris. Rien à ajouter."), 3, "y", -1)}</div>`, [[0, 1, ding], [600, 2, stampFx], [1800, 3, pop]]);
  }

  // ===== La soirée =====
  const so = w.soiree;
  if(so){
    const titres = (so.titles || []).filter(x => !/^Champion/.test(x.title)).slice(0, 6), Q = (so.qdlf || []).slice(0, 5), J = (w.jukebox || []).filter(j => (j.born || []).length).slice(0, 4);
    const list = (tg, g, L) => sc(null, {g, b: tg, noShapes: true}, `${kick(tg, 1)}<div class="abs wlist">${L.map((x, i) => `<div data-s="${i + 2}" style="--r:${i % 2 ? .4 : -.4}deg"><span>${E(N(x[0]))}</span><b>${E(x[1])}</b></div>`).join("")}</div>`, [[0, 1, ding], ...L.map((_, i) => [700 + i * 900, i + 2, pop])]);
    if(titres.length || Q.length || so.champion) chap("La soirée", "Ce qu'on retiendra de ce soir", "🎄");
    if(J.length) list("Vos chansons de naissance", "🎶", J.map(j => [`${j.year} · ${tvWCut(j.title, 30)}`, j.born.map(tvWNm).join(" et ")]));
    if(Q.length) list("Qui dans la famille ?", "🙋", Q.map(q => [q.text, tvWNm(q.name)]));
    if(titres.length) list("Les titres de la soirée", "🎖️", titres.map(x => [`${x.emoji} ${x.title}`, tvWNm(x.label)]));
    if(so.zero1) sc(null, {g: "⚡", b: "0,1 seconde", noShapes: true}, `${kick("En 0,1 seconde", 1)}${col(`<div class="wh" data-s="2" style="font-size:${tvWFit(tvWNm(so.zero1.who), 260, 100)}px">${E(tvWNm(so.zero1.who))}</div>`, panel(E(N(`a reconnu « ${tvWCut(so.zero1.title)} ».`)), 3, "y", -1))}`, [[0, 1, ding], [500, 2, stampFx], [1400, 3, pop]]);
    if(so.champion) sc("w0", {g: "👑", b: "Champion de la soirée"}, `${kick("Champion de la soirée", 1)}<div class="abs" style="left:0;right:0;top:230px;text-align:center"><div class="wcrown" data-s="2" style="display:inline-block">${typeof tvCrown === "string" ? tvCrown.replace('class="crown"', 'style="width:420px;height:280px;filter:drop-shadow(12px 12px 0 #17131f)"') : ""}</div><div class="wh" data-s="3" style="font-size:${tvWFit(tvWNm(so.champion), 330, 120, 1700)}px;margin-top:10px">${E(tvWNm(so.champion))}</div></div>`,
      [[0, 1, ding], [500, 2, () => tvSfx.drumroll(1.8)], [2500, 3, () => { tvSfx.fanfare(); tvFx.confetti(240); tvFx.fireworks(5, 420); }]]);
  }

  // ===== Finale =====
  // Les meilleurs devins : d'après les réponses envoyées pendant le Wrapped (le contenu dépend de l'état lu au moment où la scène s'affiche)
  if(qn){
    const deco = {noShapes: true, g: "🔮", b: "Les devins"}, i0 = di++;
    S.push({t: nextT(), h: st => { di = i0; const sco = st.quiz_scores || {}, L = T.map(p => ({p, n: +sco[p.id] || 0})).filter(x => x.n > 0).sort((a, b) => b.n - a.n), mx = L.length ? L[0].n : 0, top = L.filter(x => x.n === mx).slice(0, 4), next = L.filter(x => x.n < mx).slice(0, 5);
      return wrap(deco, `${kick("Qui connaît le mieux la famille ?", 1)}${L.length ? `<div class="abs wface" data-s="2" style="bottom:auto;top:255px;grid-template-columns:repeat(${top.length},1fr)">${top.map(x => `<div>${tvWAv(x.p, top.length > 2 ? 230 : 290, "crown")}<b style="font-size:${top.length > 2 ? 64 : 90}px">${E(nm(x.p))}</b></div>`).join("")}</div>
        <div class="abs" style="left:0;right:0;top:${top.length > 2 ? 640 : 695}px;text-align:center">${panel(E(N(`${pl(mx, "bonne réponse", "bonnes réponses")} sur ${qn}`)), 3, "y", -1)}</div>
        ${next.length ? `<div class="abs wnext" data-s="4">${next.map(x => `<span>${tvWAv(x.p, 72)}${E(nm(x.p))} <b>${x.n}</b></span>`).join("")}</div>` : ""}`
        : col(`<div class="wh" data-s="2" style="font-size:190px">Personne</div>`, panel(E(N(`${qn} questions, aucune bonne réponse.`)), 3, "y", -1))}`); },
      seq: [[0, 1, () => tvSfx.drumroll(1.8)], [2100, 2, () => { tvSfx.fanfare(); tvFx.confetti(160); }], [3200, 3, ding], [4000, 4, pop]]});
  }
  const sample = TRO.map(x => ({x, p: person(x.name)})).filter(o => o.p.id != null).map(o => ({...o, best: tvWBest(tvWMine(T, o.p.id))})).filter(o => o.best.length >= 3).slice(0, 5);
  if(sample.length >= 2){
    sc("w5", {g: "📲", b: "Ton Wrapped à toi", noShapes: true}, `<div class="abs" style="left:90px;top:130px;width:560px"><span class="wk" data-s="1" style="--r:-3deg">Et toi ?</span><div class="wh" data-s="2" style="font-size:112px;margin-top:40px">Chacun<br>sa carte</div></div>
      <div class="abs" style="right:90px;top:200px;width:480px"><div class="wl y" data-s="3" style="--r:2deg;font-size:56px">${N("Sur ton téléphone, juste après la soirée.")}</div></div>
      <div class="wphone" data-s="2" style="--r:0deg"><div class="scr">${sample.map((o, i) => tvWCardHtml(o.p, o.x, o.best, i)).join("")}</div></div>`,
      [[0, 1, ding], [600, 2, () => { tvSfx.whoosh(); tvWCards(sample.length); }], [1700, 3, pop]],
      root => { const c = root.querySelector(".wphone .wcard"); if(c) c.classList.add("cur"); });
  }
  sc("w0", {noShapes: true, b: "Joyeux Noël"}, `<div class="wfaceswall">${wall}</div><div class="ctr" style="top:120px"><div class="wh" data-s="1" style="font-size:320px;line-height:1.08">JOYEUX<br>NOËL</div></div>`,
    [[0, 1, () => { tvSfx.fanfare(); tvFx.confetti(260); tvFx.fireworks(7, 420); }]]);
  return S;
}

// Roulette d'un concours : les visages s'allument l'un après l'autre, ralentissent et s'arrêtent sur le gagnant
function tvWRoulette(c, rows, order){
  const root = document.querySelector(".scn:not(.ghost) .wsc"); if(!root) return;
  const faces = [...root.querySelectorAll(".wroul [data-w] .wav")], posWin = order.indexOf(0), n = faces.length; if(!n) return;
  const set = k => faces.forEach((f, i) => f.classList.toggle("hl", i === k));
  let i = 0, d = 110, t = 0; const total = 2500;
  const step = () => { if(!root.isConnected) return; if(t >= total){ set(posWin); tvSfx.ding(); return; } set(i % n); tvSfx.tick(); i++; d *= 1.075; t += d; tvWAt(d, step); };
  tvSfx.drumroll(2.6); step();
}

// Les fiches défilent dans le téléphone : une toutes les 3 secondes
function tvWCards(n){
  let i = 0; const root = document.querySelector(".scn:not(.ghost) .wsc"); if(!root) return;
  const cards = [...root.querySelectorAll(".wphone .wcard")]; if(!cards.length) return;
  const go = () => { if(!root.isConnected) return; cards.forEach((c, k) => { c.classList.toggle("cur", k === i % n); c.classList.toggle("gone", k === (i + n - 1) % n && i > 0); }); i++; tvSfx.pop(); tvWAt(3000, go); };
  go();
}
