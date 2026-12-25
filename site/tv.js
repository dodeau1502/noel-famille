/* Soirée du 24 : écran de la télé (ordinateur de Dorian branché à la télé). Ouvre /tv.html connecté en administrateur.
   La télé n'a ni clavier ni souris pendant la soirée : elle obéit à l'état en base (lu toutes les 400 ms) piloté par la télécommande.
   Audio : fichiers de Dorian copiés dans IndexedDB de CE navigateur (jamais envoyés ni dans git), lus par Web Audio, précision à la milliseconde.
   Tout nom global commence par « tv ». Règle 1 : rien sur les listes ni les cadeaux ; les « coulisses » du Wrapped sont du lot G. */
const tvEsc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const $ = id => document.getElementById(id);
let tvToken = ""; try{ tvToken = localStorage.getItem("session") || ""; }catch(e){}
let tvR = null, tvV = null, tvSkew = 0, tvFaces = {}, tvReactAfter = null, tvKey = "", tvPrev = {}, tvRun = false, tvAdm = null, tvErr = 0;
const tvPost = async (fn, body) => {
  const r = await fetch("/rest/v1/rpc/" + fn, {method:"POST", headers:{apikey:SUPABASE_KEY, Authorization:"Bearer " + SUPABASE_KEY, "Content-Type":"application/json"}, body:JSON.stringify(body), signal:AbortSignal.timeout(8000)});
  const d = await r.json().catch(() => null); if(!r.ok || !d) throw new Error("net"); return d;
};
const tvApi = (fn, a = {}) => tvPost(fn, {p_token:tvToken, ...a});

/* ---------- Échelle 1920×1080 ---------- */
function tvFit(){ const s = Math.min(innerWidth / 1920, innerHeight / 1080), st = $("stage"); st.style.transform = `scale(${s}) translate(-50%,-50%)`; st.style.left = "50%"; st.style.top = "50%"; }
addEventListener("resize", tvFit); tvFit();
$("snow").innerHTML = Array.from({length:40}, () => `<i style="left:${Math.random() * 1920}px;--s:${4 + Math.random() * 9}px;--t:${9 + Math.random() * 10}s;--d:-${Math.random() * 14}s;--x:${Math.round(Math.random() * 120 - 60)}px"></i>`).join("");
addEventListener("mousemove", () => { document.body.classList.add("pointer"); clearTimeout(tvFit.t); tvFit.t = setTimeout(() => document.body.classList.remove("pointer"), 3000); });

/* ---------- Audio : IndexedDB + Web Audio ---------- */
const tvDB = () => tvDB.p || (tvDB.p = new Promise((ok, ko) => { const q = indexedDB.open("soiree-audio", 1); q.onupgradeneeded = () => q.result.createObjectStore("files"); q.onsuccess = () => ok(q.result); q.onerror = () => ko(q.error); }));
const tvIdb = async (mode, fn) => { const db = await tvDB(); return new Promise((ok, ko) => { const tx = db.transaction("files", mode), s = tx.objectStore("files"), r = fn(s); tx.oncomplete = () => ok(r && r.result); tx.onerror = () => ko(tx.error); }); };
const tvFiles = () => tvIdb("readonly", s => s.getAllKeys());
const AU = {ctx: null, master: null, bufs: new Map(), cur: null, amb: null, ambName: ""};
function tvAudioInit(){ if(AU.ctx) return; AU.ctx = new (window.AudioContext || window.webkitAudioContext)(); AU.master = AU.ctx.createGain(); AU.master.connect(AU.ctx.destination); }
// Un morceau = un fichier de ce navigateur, ou un extrait officiel d'Apple Music (30 s) lu en direct, jamais enregistré. On n'en garde que quelques-uns en mémoire.
const TV_WEB = /^https:\/\/audio-ssl\.itunes\.apple\.com\//;
function tvBuf(name){
  let p = AU.bufs.get(name); if(p){ AU.bufs.delete(name); AU.bufs.set(name, p); return p; }
  p = (async () => {
    let raw;
    if(TV_WEB.test(name)){ const r = await fetch(name, {signal: AbortSignal.timeout(12000)}); if(!r.ok) throw new Error("absent " + name); raw = await r.arrayBuffer(); }
    else { const blob = await tvIdb("readonly", s => s.get(name)); if(!blob) throw new Error("absent " + name); raw = await blob.arrayBuffer(); }
    return AU.ctx.decodeAudioData(raw);
  })();
  AU.bufs.set(name, p); p.catch(() => AU.bufs.delete(name));
  for(const k of AU.bufs.keys()){ if(AU.bufs.size <= 5) break; AU.bufs.delete(k); }
  return p;
}
// Le morceau suivant du même jeu est chargé d'avance : « Suivant » le lance aussitôt
function tvNext(g){
  const L = ((tvAdm && tvAdm.items) || []).filter(i => i.game === g.kind).sort((a, b) => a.ord - b.ord), i = L.findIndex(x => x.id === g.item), n = i < 0 ? null : L.slice(i + 1).find(x => !x.done && !x.skipped);
  if(n && n.secret && n.secret.file) tvBuf(n.secret.file).catch(() => {});
}
// 0,1 seconde : le meilleur endroit où couper. L'attaque la plus nette (un vrai coup après un creux) des 13 premières secondes : 0,1 s doit s'entendre, et il faut 15 s derrière.
function tvAttack(b, from = 0){
  if(b.tvAt != null) return b.tvAt;
  const d = b.getChannelData(0), w = Math.round(b.sampleRate * .01), n = Math.floor(d.length / w), E = new Float32Array(n);
  for(let i = 0; i < n; i++){ let q = 0; for(let j = i * w, e = j + w; j < e; j++) q += d[j] * d[j]; E[i] = Math.sqrt(q / w); }
  const ref = Array.from(E).sort((x, y) => x - y)[Math.floor(n * .92)] || .01, avg = (x, y) => { let q = 0; for(let i = x; i < y; i++) q += E[i]; return q / (y - x); };
  let best = Math.round(from * 100), top = -1;
  for(let i = Math.round(from * 100) + 6, e = Math.min(1300, n - 1530); i < e; i++){
    const pre = avg(i - 6, i), post = avg(i, i + 10), s = Math.min(post / ref, 1.1) + .35 * Math.min(3, Math.log2((post + .001) / (pre + .06 * ref))) - i * .0002;
    if(s > top){ top = s; best = i; }
  }
  return b.tvAt = Math.max(0, best / 100 - .004);
}
function tvStop(fade = .06){
  tvPlay.n = (tvPlay.n || 0) + 1;
  const c = AU.cur; if(!c) return; tvBipOff(c); AU.cur = null; const t = AU.ctx.currentTime;
  try{ c.g.gain.cancelScheduledValues(t); c.g.gain.setValueAtTime(c.g.gain.value, t); c.g.gain.linearRampToValueAtTime(0, t + fade); c.s.stop(t + fade + .02); }catch(e){}
}
// Même volume ressenti pour un 78 tours de 1941 et un tube de 2024 : on ramène chaque morceau à la même puissance moyenne, sans jamais saturer
function tvLevel(b){
  if(b.tvLv) return b.tvLv; const d = b.getChannelData(0); let q = 0, n = 0, pk = .01;
  for(let i = 0; i < d.length; i += 7){ const v = Math.abs(d[i]); q += v * v; n++; if(v > pk) pk = v; }
  return b.tvLv = Math.max(.4, Math.min(3, .16 / Math.max(.01, Math.sqrt(q / n)), 1 / pk > 1 ? 1 / pk : 1));
}
// Blind test : le titre chanté est coupé et remplacé par un « bip » (moments préparés d'avance, media.bips), à chaque tour de la boucle, jusqu'à la révélation.
const TV_BIP = {pad: .06, on: .75};
function tvBipOn(c, t0, offset, dur, bips){
  const L = (Array.isArray(bips) ? bips : []).map(x => [Math.max(offset, +x[0] - TV_BIP.pad), Math.min(dur, +x[1] + TV_BIP.pad)]).filter(x => x[1] > x[0]).sort((a, b) => a[0] - b[0]).reduce((R, x) => { const l = R[R.length - 1]; if(l && x[0] <= l[1] + .15) l[1] = Math.max(l[1], x[1]); else R.push(x); return R; }, []);
  if(!L.length) return; const lap = dur - offset, o = AU.ctx.createOscillator(), og = AU.ctx.createGain(), G = c.m.gain, V = og.gain;
  o.type = "sine"; o.frequency.value = 1000; o.connect(og); og.connect(AU.master); V.setValueAtTime(0, t0); G.setValueAtTime(1, t0);
  for(let k = 0; k < 20; k++) for(const [a, b] of L){                                      // 20 tours = dix minutes d'écoute, bien plus qu'une manche
    const s = t0 + k * lap + a - offset, e = t0 + k * lap + b - offset, x = Math.min(e, s + TV_BIP.on);
    G.setValueAtTime(1, s); G.linearRampToValueAtTime(0, s + .012); G.setValueAtTime(0, e - .02); G.linearRampToValueAtTime(1, e);
    V.setValueAtTime(0, s); V.linearRampToValueAtTime(.16, s + .012); V.setValueAtTime(.16, x - .03); V.linearRampToValueAtTime(0, x);   // un bip court, puis le silence si le titre dure
  }
  o.start(t0); c.o = o; c.og = og;
  c.tick = setInterval(() => { const p = AU.ctx.currentTime - t0; if(p < 0) return; const q = offset + p % lap; document.body.classList.toggle("bip", L.some(x => q >= x[0] && q < Math.max(x[1], x[0] + .5))); }, 40);
}
function tvBipOff(c = AU.cur){
  if(c && c.s.loop && c.end){ c.s.loopStart = 0; c.s.loopEnd = c.end; }                       // l'extrait raccourci redevient entier
  if(!c || !c.o) return; clearInterval(c.tick); document.body.classList.remove("bip"); const t = AU.ctx.currentTime, G = c.m.gain, V = c.og.gain;
  try{ const v = G.value, w = V.value; G.cancelScheduledValues(t); G.setValueAtTime(v, t); G.linearRampToValueAtTime(1, t + .08); V.cancelScheduledValues(t); V.setValueAtTime(w, t); V.linearRampToValueAtTime(0, t + .03); c.o.stop(t + .05); }catch(e){}
  c.o = null;
}
async function tvPlay(name, offset, dur, loop, bips, len){
  if(!AU.ctx) return; tvStop(.02); tvAmbience(false); const me = tvPlay.n = (tvPlay.n || 0) + 1;
  try{
    const b = await tvBuf(name); if(me !== tvPlay.n) return;   // un autre morceau (ou l'arrêt) est passé devant pendant le chargement
    const s = AU.ctx.createBufferSource(), g = AU.ctx.createGain(), m = AU.ctx.createGain(), t = AU.ctx.currentTime + .02;
    s.buffer = b; s.connect(m); m.connect(g); g.connect(AU.master); if(loop){ s.loop = true; s.loopStart = Math.max(0, offset); s.loopEnd = len ? Math.min(b.duration, offset + len) : b.duration; }
    const end = dur ? dur : Math.max(0, b.duration - offset);
    g.gain.setValueAtTime(0, t); const lv = tvLevel(b); g.gain.linearRampToValueAtTime(lv, t + .005);           // fondu de 5 ms en entrée
    if(dur){ g.gain.setValueAtTime(lv, t + end - .005); g.gain.linearRampToValueAtTime(0, t + end); }   // et en sortie
    s.start(t, Math.max(0, offset), dur ? end : undefined); AU.cur = {s, g, m, end: b.duration}; if(loop && !tvPlay.free) tvBipOn(AU.cur, t, Math.max(0, offset), s.loopEnd, bips);
  }catch(e){ if(me === tvPlay.n) tvWarn(TV_WEB.test(name) ? "Ce morceau ne se charge pas : vérifie Internet, ou passe au suivant." : "Son absent : " + name); }
}
async function tvAmbience(on){
  if(!AU.ctx) return;
  if(!on){ if(AU.amb){ const a = AU.amb; AU.amb = null; const t = AU.ctx.currentTime; a.g.gain.linearRampToValueAtTime(0, t + 1); try{ a.s.stop(t + 1.1); }catch(e){} } return; }
  if(AU.amb) return;
  const list = (tvR && tvR.state && tvR.state.ambiance) || []; if(!list.length) return;
  const name = list[Math.floor(Math.random() * list.length)];
  try{ const b = await tvBuf(name); if(AU.amb || AU.cur) return; const s = AU.ctx.createBufferSource(), g = AU.ctx.createGain(); s.buffer = b; s.loop = true; s.connect(g); g.connect(AU.master);
    g.gain.setValueAtTime(0, AU.ctx.currentTime); g.gain.linearRampToValueAtTime(.5, AU.ctx.currentTime + 1); s.start(); AU.amb = {s, g}; }catch(e){}
}
const tvWarn = t => { $("warn").textContent = t; clearTimeout(tvWarn.t); tvWarn.t = setTimeout(() => $("warn").textContent = "", 6000); };
// ---- 0,1 seconde : six extraits de plus en plus longs. L'extrait du palier se répète tout seul jusqu'à la fin du palier ----
const PAL = [.1, .5, 2, 4, 8, 15], PAL_PTS = [12, 10, 8, 6, 4, 2], palFmt = i => String(PAL[i]).replace(".", ",");
const tvWait = ms => new Promise(ok => setTimeout(ok, ms));
let tvSnipN = 0, tvSnipBad = 0;
// Un souffle inaudible entre les extraits : sans lui, beaucoup de télés et d'enceintes s'endorment et avalent les 0,1 s
function tvHiss(on){
  if(!on){ if(AU.hiss){ try{ AU.hiss.stop(); }catch(e){} AU.hiss = null; } return; }
  if(AU.hiss) return; const n = AU.ctx.sampleRate, b = AU.ctx.createBuffer(1, n, n), d = b.getChannelData(0); for(let i = 0; i < n; i++) d[i] = (Math.random() * 2 - 1) * .0006;
  const s = AU.ctx.createBufferSource(); s.buffer = b; s.loop = true; s.connect(AU.ctx.destination); s.start(); AU.hiss = s;
}
async function tvSnip(g, m){
  const me = ++tvSnipN, i = +g.step.slice(1), live = () => { const x = tvR && tvR.state && tvR.state.game; return me === tvSnipN && x && x.item === g.item && x.step === g.step && !x.closed ? x : null; };
  tvStop(.05); tvHiss(true);
  const b = await tvBuf(m.file).catch(() => null); if(!live()) return;
  if(!b){ tvSnipBad = g.item; tvWarn("Ce morceau ne se charge pas : vérifie Internet, ou passe au suivant."); return; }
  const at = m.offset != null ? (+m.start || 0) + +m.offset : tvAttack(b, +m.start || 0);
  await tvWait(i ? 700 : 1700);
  for(let n = 0; ; n++){
    const x = live(); if(!x) return; if(n && tvNow() + PAL[i] * 1000 > Date.parse(x.deadline_at) + 300) return;
    tvPlay(m.file, at, PAL[i]); tvDemiPlay(i);
    await tvWait(PAL[i] * 1000 + (i < 2 ? 1900 : 2400));
  }
}
let tvAKey = "";
async function tvAudioSync(r){
  if(!AU.ctx) return; const st = r.state || {}, g = st.game;
  AU.master.gain.setTargetAtTime({muet: 0, doux: .35, normal: 1}[st.vol] ?? .35, AU.ctx.currentTime, .1);
  if(!g || st.screen !== "game"){ tvHiss(false); if(tvAKey){ tvAKey = ""; tvSnipN++; tvStop(.3); } tvAmbience(st.screen === "antenne" || st.screen === "repas" || (st.screen === "attente" && (st.wait || {}).k !== "noir")); return; }
  // blind test : le morceau tourne en boucle de l'écoute jusqu'à « Suivant » (il ne repart du début que sur « Réécouter »)
  const key = g.item + ":" + (g.kind === "blind" ? "" : g.step) + ":" + (g.replay_at || "") + (g.kind === "demi" ? ":" + g.closed : ""); if(g.kind === "blind"){ tvPlay.free = g.step !== "main"; if(tvPlay.free) tvBipOff(); }   // révélation : la chanson continue, sans bip
  if(key === tvAKey) return; tvAKey = key; tvSnipN++;
  const m = g.media; if(!m || !m.file){ tvStop(.2); return; }
  const start = +m.start || 0;
  if(g.kind === "blind"){
    await tvPlay(m.file, start, null, true, m.bips, +m.len || 0); tvNext(g);
  }else if(g.kind === "demi"){
    if(/^p\d$/.test(g.step)){ if(g.closed) tvStop(.1); else tvSnip(g, m); }
    else { const b = await tvBuf(m.file).catch(() => null); tvPlay(m.file, m.offset != null ? start + +m.offset : b ? tvAttack(b, start) : start, null, true); tvNext(g); }   // la chanson continue après la révélation
  }else if(g.kind === "paroles"){ await tvParPlay(g, m); tvNext(g); }
  else tvStop(.2);
}

/* ---------- Lecture de l'état ---------- */
const tvNow = () => Date.now() + tvSkew;
// Photo de profil : noel_faces donne le numéro de la photo (servie à /photo/<numéro>.jpg) ; sans photo, l'initiale
const tvPic = id => { const u = String(tvFaces[String(id)] || ""); return /^[a-f0-9]{24}$/.test(u) ? `/photo/${u}.jpg` : ""; };
const tvAv = (id, name, big) => { const u = tvPic(id), st = (u ? `background-image:url('${u}');` : "") + (big ? `width:${big}px;height:${big}px` : ""); return `<span class="av"${st ? ` style="${st}"` : ""}>${u ? "" : tvEsc((name || "?").slice(0, 1))}</span>`; };
const tvPics = {};   // images déjà demandées : elles sont prêtes quand l'écran s'affiche
async function tvFacesLoad(){   // relu chaque minute : une photo ajoutée pendant la soirée arrive à l'écran suivant
  tvFacesLoad.at = Date.now();
  try{ const f = await tvApi("noel_faces"); if(!f.faces) return; tvFaces = f.faces; Object.keys(tvFaces).forEach(id => { const u = tvPic(id); if(u && !tvPics[u]){ tvPics[u] = new Image(); tvPics[u].src = u; } }); }catch(e){}
}
async function tvPoll(){
  if(!tvRun) return;
  if(Date.now() - (tvFacesLoad.at || 0) > 60000) tvFacesLoad();
  try{
    const w = tvR && tvR.state && tvR.state.screen === "attente" && tvR.state.wait.k === "debut" && Date.now() - (tvPoll.at || 0) > 2500; if(w) tvPoll.at = Date.now();   // « Ça va commencer » : qui vient d'arriver
    const r = await tvApi("noel_soiree_state", {p_v: w ? null : tvV, p_react_after: tvReactAfter});
    if(r.error === "session"){ tvLogin("Session expirée : reconnecte-toi."); return; }
    tvErr = 0; $("warn").textContent = "";
    if(r.reacts && r.reacts.length){ tvReactAfter = r.reacts[r.reacts.length - 1].id; tvReacts(r.reacts); }
    else if(tvReactAfter === null && r.reacts) tvReactAfter = 0;
    if(!r.same){ tvR = r; tvV = r.v; if(r.server_now) tvSkew = Date.parse(r.server_now) - Date.now(); tvAudioSync(r); }
    tvDraw();
  }catch(e){ tvErr++; if(tvErr > 2) $("warn").textContent = "⚠️ Connexion perdue, je réessaie…"; }   // on garde le dernier écran
  setTimeout(tvPoll, 400);
}
function tvReacts(list){
  const box = $("reacts"); const board = (tvR && tvR.board) || [];
  list.forEach((x, i) => { const p = board.find(b => b.player === x.player) || {}; const e = document.createElement("b");
    const inGame = !!(tvR && tvR.state && tvR.state.game && tvR.state.screen === "game");   // pendant une question : plus petites, sur les bords (jamais devant les réponses)
    if(inGame){ e.className = "sm"; e.style.left = (Math.random() < .5 ? 24 + Math.round(Math.random() * 90) : 1640 + Math.round(Math.random() * 80)) + "px"; }
    else e.style.left = Math.round(80 + Math.random() * 1640) + "px"; e.style.animationDelay = (i * .12) + "s"; e.innerHTML = `${tvEsc(x.emoji)}${tvAv((p.members || [])[0], p.label)}`; box.append(e); setTimeout(() => e.remove(), 5600); });
}

/* ---------- Écrans ---------- */
const tvBoard = () => (tvR && tvR.board) || [];
const TV_SPARK = `<svg viewBox="0 0 60 60"><path d="M30 3l6 17 17-6-11 14 14 11-17 1 1 17-9-15-12 13 3-17-16-5 17-6z" fill="#ffd23f" stroke="#17131f" stroke-width="4" stroke-linejoin="round"/><circle cx="30" cy="31" r="8" fill="#e8412c"/></svg>`;
const TV_LOCK = `<svg width="44" height="50" viewBox="0 0 46 52" style="vertical-align:-6px;margin-right:16px"><rect x="4" y="22" width="38" height="28" rx="6" fill="#17131f"/><path d="M12 22v-8a11 11 0 0 1 22 0v8" fill="none" stroke="#17131f" stroke-width="6"/></svg>`;
const TV_PHONE = `<svg class="ph" viewBox="0 0 100 160"><rect x="8" y="6" width="84" height="148" rx="16" fill="#f6ecd6" stroke="#17131f" stroke-width="8"/><rect x="22" y="26" width="56" height="86" rx="6" fill="#17131f"/><circle cx="50" cy="134" r="8" fill="#17131f"/><path d="M36 52l12 12 20-24" fill="none" stroke="#f2b531" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
const TV_STAR = `<svg viewBox="0 0 100 100"><path d="M50 6l13 29 31 3-23 21 7 31-28-16-28 16 7-31L6 38l31-3z" fill="#e8412c" stroke="#17131f" stroke-width="6" stroke-linejoin="round"/></svg>`;
function tvCd(g){ return g.deadline_at && !g.closed ? `<div class="timer" data-cd="${tvEsc(g.deadline_at)}"><div class="fuse"><div class="fl"></div><div class="sp">${TV_SPARK}</div></div><div class="num"><b>–</b></div></div>` : ""; }

// Chiffres à plaques qui roulent (de « from » à « to ») : seul le dessin de la plaque est ici, le roulement part après le dessin (--d posé par tvDraw)
function tvFlap(from, to, delay = .35){
  const b = String(to), a = String(from).padStart(b.length, "0").slice(-b.length);
  return `<span class="flap">${[...b].map((d, i) => `<span class="fd"><span class="col" data-d="${d}" style="--d:${a[i]};transition-delay:${delay}s">${"0123456789".split("").map(n => `<i>${n}</i>`).join("")}</span></span>`).join("")}</span>`;
}
let tvPrevIdx = {};
// Classement : chaque ligne est elle-même la barre (sa longueur dit le score) ; les lignes glissent quand l'ordre change.
const tvTeamList = () => { const t = tvR && tvR.state && tvR.state.teams; return t && t.list && t.list.length ? t.list : null; };
// Classement censuré : la base n'envoie plus aucun vrai score. Des lignes sans nom échangent leurs places au hasard (tvHidStep) : rien à deviner.
const tvHid = () => { const st = tvR && tvR.state; return !!(st && st.hide && st.screen !== "podium"); };
function tvHidRanking(limit){
  const n = Math.min(limit || 99, tvBoard().length), rh = Math.max(54, Math.min(limit ? 84 : 112, Math.floor(((tvTeamList() && !limit ? 640 : 780) - 10 * n) / Math.max(1, n))));
  return `<div class="rank hid" style="--rh:${rh}px;height:${n * (rh + 10)}px">${Array.from({length: n}, (x, i) => `<div class="rrow${i ? "" : " first"}" data-hy="${i}" style="--y:${i}"><span class="rk">?</span><span class="av">?</span><div class="fillbox"><div class="fill" style="width:${tvHidW(i, n)}%"><i class="cens" style="width:${tvHidN()}px"></i></div></div><span class="pts">${tvFlap(0, 100 + Math.floor(Math.random() * 900), .1)}</span></div>`).join("")}<span class="stampbox ko hidst">Censuré</span></div>`;
}
const tvHidW = (y, n) => Math.round(96 - 52 * y / Math.max(1, n - 1) + Math.random() * 6 - 3), tvHidN = () => 130 + Math.round(Math.random() * 190);
function tvHidStep(){
  const R = [...document.querySelectorAll(".scn:not(.ghost) .rank.hid .rrow")], n = R.length; if(n < 2) return;
  for(let k = 0; k < (n > 5 ? 2 : 1); k++){ const a = Math.floor(Math.random() * n), d = 1 + Math.floor(Math.random() * Math.min(3, n - 1)), b = a + d < n ? a + d : a - d; if(b < 0) continue; const t = R[a].dataset.hy; R[a].dataset.hy = R[b].dataset.hy; R[b].dataset.hy = t; }
  R.forEach(r => { const y = +r.dataset.hy; r.style.setProperty("--y", y); r.classList.toggle("first", !y); r.querySelector(".fill").style.width = tvHidW(y, n) + "%"; r.querySelector(".cens").style.width = tvHidN() + "px";
    r.querySelectorAll(".col").forEach(c => c.style.setProperty("--d", Math.floor(Math.random() * 10))); });
}
setInterval(tvHidStep, 1700);
function tvTeams(){
  const T = tvTeamList(); if(!T) return "";
  const best = Math.min(...T.map(t => t.rank));
  return `<div class="teams n${T.length}">${T.map((t, i) => `<div class="tm t${i}${t.rank === best && t.score ? " lead" : ""}"><span class="em">${tvEsc(t.emoji)}</span><span class="nm">${tvEsc(t.name)}<small>${tvEsc((t.players || []).map(id => (tvBoard().find(p => p.player === id) || {}).label).filter(Boolean).join(" · "))}</small></span><span class="sc">${tvHid() ? "?" : t.score}</span></div>`).join("")}</div>`;
}
function tvRanking(limit, live = true){
  if(tvHid()) return tvHidRanking(limit);
  let b = tvBoard(); if(limit) b = b.slice(0, limit);
  const room = tvTeamList() && !limit ? 640 : 780;
  const top = Math.max(1, ...b.map(x => x.score)), rh = Math.max(54, Math.min(limit ? 84 : 112, Math.floor((room - 10 * b.length) / Math.max(1, b.length))));
  const wOf = sc => Math.round(28 + 72 * sc / top);
  const worst = new Set(b.length > 4 ? b.slice(-3).map(x => x.player) : []);
  return `<div class="rank" style="--rh:${rh}px;height:${b.length * (rh + 10)}px">${b.map((p, i) => { const prev = live ? tvPrev[p.player] : undefined, d = prev != null ? p.score - prev : 0, py = live && tvPrevIdx[p.player] != null ? tvPrevIdx[p.player] : i;
    return `<div class="rrow${i === 0 && p.score ? " first" : ""}" data-y="${i}" style="--y:${live ? py : i}"><span class="rk">${p.score > 0 ? p.rank : "–"}</span>${tvAv((p.members || [])[0], p.label)}<div class="fillbox"><div class="fill" data-w="${wOf(p.score)}" style="width:${prev != null && live ? wOf(prev) : 0}%">${tvEsc(p.label)}</div></div><span class="pts">${tvFlap(prev != null ? prev : (live ? 0 : p.score), p.score, .5)}${d > 0 ? `<span class="plus">+${d}</span>` : ""}</span></div>`; }).join("")}</div>`;
}
function tvUntil(hhmm){ if(!/^\d{1,2}:\d{2}$/.test(hhmm || "")) return null; const [h, m] = hhmm.split(":").map(Number), d = new Date(); d.setHours(h, m, 0, 0); return d.getTime(); }
const TV_NOEL = new Date(2026, 11, 25).getTime();   // minuit, le 25 : après, on ne compte plus, c'est Noël
const tvMidnight = () => TV_NOEL, tvIsNoel = () => Date.now() >= TV_NOEL;
const tvHMS = ms => { const s = Math.max(0, Math.floor(ms / 1000)); return `${Math.floor(s / 3600) ? Math.floor(s / 3600) + " h " : ""}${String(Math.floor(s % 3600 / 60)).padStart(2, "0")} min ${String(s % 60).padStart(2, "0")} s`; };
const tvPol = (id, name, d = 0, r = -3) => `<span class="pol in" style="--d:${d}s;--r:${r}deg">${tvAv(id, name)}${tvEsc(name)}</span>`;

function tvAntenne(st, repas){
  if(repas) return `<div class="center"><span class="tag pop in" style="font-size:96px;--r:-3deg;padding:12px 44px">À table !</span><div class="bigclock" data-clock="1"></div><span class="tag" style="font-size:52px;--r:1.5deg">${tvIsNoel() ? "Joyeux Noël !" : `Les cadeaux dans <span data-until="${tvMidnight()}"></span>`}</span></div>`;
  const cards = [], prog = st.program || [];
  const next = prog.find(p => !p.done && !p.skipped);
  cards.push(`<div class="ant"><h2 class="sticker">Ce soir</h2><div class="board">${prog.map(p => `<div class="row${p.done || p.skipped ? " done" : ""}"><span class="h">${tvEsc(p.at || "")}</span><span>${tvEsc(p.title)}</span>${p.done ? `<span class="ck">✓</span>` : ""}</div>`).join("")}</div></div>`);
  if(next) cards.push(tvTransition(st, tvUntil(next.at) > Date.now() && tvUntil(next.at) - Date.now() < 108e5 ? `<span class="tag pop in" style="position:absolute;right:90px;top:70px;font-size:56px;--r:2deg;--d:.7s;z-index:7">dans <span data-until="${tvUntil(next.at) || 0}"></span></span>` : ""));
  if(!tvIsNoel()) cards.push(`<div class="ant" style="justify-content:center"><h2 class="sticker">Les cadeaux dans</h2><div class="until" data-until="${tvMidnight()}"></div></div>`);
  cards.push(`<div class="ant"><h2 class="sticker">Plus tard</h2><div class="locks">${["Les révélations des missions", "Le podium", "Le Wrapped"].map((t, i) => `<span class="tag in" style="--d:${i * .15}s;--r:${i % 2 ? 1.6 : -1.6}deg">${TV_LOCK}${t}</span>`).join("")}</div></div>`);
  if(tvHid() || tvBoard().some(p => p.score)) cards.push(`<div class="ant"><h2 class="sticker">Classement</h2>${tvRanking(6, false)}</div>`);
  const on = tvBoard().filter(p => p.online);
  cards.push(`<div class="ant"><h2 class="sticker">${on.length} sur ${tvBoard().length} sont prêts</h2><div class="faces">${on.map((p, i) => tvPol((p.members || [])[0], p.label, i * .08, i % 2 ? 2.4 : -2.4)).join("")}</div></div>`);
  if(tvR && tvR.missions_done != null) cards.push(`<div class="ant"><h2 class="sticker">Missions accomplies</h2><div class="bignum">${tvR.missions_done}</div><span class="tag" style="align-self:flex-start">${tvR.guesses} note${tvR.guesses > 1 ? "s" : ""} dans les carnets</span></div>`);
  return cards[Math.floor(tvNow() / 15000) % cards.length];
}
// Écrans d'attente choisis à la télécommande
function tvWaitView(st){
  const w = st.wait || {}, B = tvBoard(), big = (lines, size) => `<div class="wbig" style="font-size:${size}px">${lines.map((l, i) => `<span style="--i:${i}">${l}</span>`).join("")}</div>`;
  if(w.k === "noir") return `<div class="wnoir"></div>`;
  if(w.k === "debut"){ const on = B.filter(p => p.online);
    return `<div class="wait2"><div class="wtx">${big(["Ça va", "commencer"], 180)}<span class="tag pop in" style="--r:-2deg;--d:.6s;font-size:54px">Prends ton téléphone : ${tvEsc(location.host)}</span></div>
      <div class="wready"><span class="tag" style="--r:1.5deg;font-size:44px">${on.length === B.length && B.length ? "Tout le monde est prêt !" : `${on.length} sur ${B.length} sont prêts`}</span><div class="wfaces${B.length > 12 ? " lots" : ""}">${B.map(p => `<span class="wf${p.online ? " on" : ""}">${tvAv((p.members || [])[0], p.label)}<b>${tvEsc(p.label)}</b></span>`).join("")}</div></div></div>`; }
  if(w.k === "cadeaux") return tvIsNoel() ? `<div class="center">${big(["Joyeux", "Noël !"], 400)}</div>` : `<div class="center"><span class="tag pop in" style="font-size:72px;--r:-2deg">Les cadeaux dans</span><div class="wcount" data-hms="${tvMidnight()}"></div></div>`;
  if(w.k === "fin") return `<div class="center">${big(["Merci !"], 380)}<span class="tag pop in" style="font-size:72px;--r:-2deg;--d:.5s">Joyeux Noël à tous</span><div class="wfaces row1">${B.map(p => `<span class="wf on">${tvAv((p.members || [])[0], p.label)}<b>${tvEsc(p.label)}</b></span>`).join("")}</div></div>`;
  return `<div class="center">${big(["Pause"], 470)}${w.until ? `<div class="wback" data-back="${Date.parse(w.until)}"></div>` : `<span class="tag pop in" style="font-size:64px;--r:-2deg;--d:.4s">On revient tout de suite</span>`}</div>`;
}
const tvDemiNum = i => `${palFmt(i)}<small>s</small>`;
const tvDemiCells = c => `<span class="cs">${PAL.map((v, j) => `<i class="c ${(c || {})["p" + j] || ""}"></i>`).join("")}</span>`;
// La barre se remplit pendant que l'extrait joue, comme un vrai lecteur
function tvDemiPlay(i){
  const R = document.querySelector(".scn:not(.ghost) .dm"); if(!R) return; const S = [...R.querySelectorAll(".sg u")], total = PAL[i] * 1000; let at = 0;
  R.classList.remove("beat"); void R.offsetWidth; R.classList.add("beat");
  S.forEach((u, j) => { u.style.transition = "none"; u.style.transform = "scaleX(0)"; });
  void R.offsetWidth;
  S.slice(0, i + 1).forEach((u, j) => { const d = total / (i + 1); u.style.transition = `transform ${d}ms linear ${at}ms`; u.style.transform = "none"; at += d; });
}
// Palier suivant, nouvelle case : mis à jour sur place, sans redessiner (l'extrait et la barre continuent)
function tvDemiSync(g){
  const R = document.querySelector(".scn:not(.ghost) .dm"); if(!R || g.kind !== "demi" || !/^p\d$/.test(g.step)) return;
  const i = +g.step.slice(1), cd = document.querySelector(".scn:not(.ghost) [data-cd]");
  if(cd && g.deadline_at && cd.dataset.cd !== g.deadline_at) cd.dataset.cd = g.deadline_at;
  if(+R.dataset.i !== i){ R.dataset.i = i; const n = R.querySelector(".dn"); n.innerHTML = tvDemiNum(i); n.classList.remove("pop"); void n.offsetWidth; n.classList.add("pop"); R.querySelector("[data-dpt]").textContent = PAL_PTS[i] + " points";
    R.querySelectorAll(".sg u").forEach(u => { u.style.transition = "none"; u.style.transform = "scaleX(0)"; }); }
  R.querySelectorAll(".sg").forEach((e, j) => { e.classList.toggle("on", j <= i); e.classList.toggle("cur", j === i); });
  const lf = R.querySelector("[data-dleft]"), t = g.closed ? "Pause" : g.left > 0 ? `${g.left} ${g.left > 1 ? "réponses attendues" : "réponse attendue"}` : ""; if(lf.textContent !== t) lf.textContent = t; lf.hidden = !t;
  for(const e of R.querySelectorAll("[data-dr]")){
    const c = (g.grid || {})[e.dataset.dr] || {}, C = e.querySelectorAll(".c"), won = Object.values(c).includes("t"); let nw = "";
    C.forEach((x, j) => { const k = c["p" + j] || "", cls = "c " + (k || (j === i && !won ? "cur" : "")); if(x.className !== cls){ if(k && !x.classList.contains(k)) nw = k; x.className = cls; } });
    e.classList.toggle("got", won);
    if(nw){ e.classList.remove("bump"); void e.offsetWidth; e.classList.add("bump"); if(nw === "t") tvSfx.ding(); else tvSfx.tick(); }
  }
}
// La télé enchaîne les paliers toute seule : dès que tous ceux qui cherchent ont répondu, ou à la fin du temps. « Pause » (réponses fermées) l'arrête.
let tvAutoKey = "", tvAutoAt = 0;
setInterval(async () => {
  const st = tvR && tvR.state, g = st && st.game;
  const ask = g && /^(proche|pareil|paroles)$/.test(g.kind) && g.step === "main";   // ces jeux aussi : la réponse tombe dès que tout le monde a répondu
  if(!tvRun || !g || !(ask || (g.kind === "demi" && /^p\d$/.test(g.step) && tvSnipBad !== g.item)) || st.screen !== "game" || g.closed || !tvR.group){ tvAutoAt = 0; return; }
  const k = g.item + ":" + g.step + ":" + g.deadline_at; if(k === tvAutoKey) return;
  const all = g.left === 0 && (ask ? (g.in || []).length > 0 : Object.values(g.grid || {}).some(c => c[g.step])), over = tvNow() > Date.parse(g.deadline_at) + 1100;
  if(g.kind === "paroles" && tvParCut !== tvParKey(g)){ tvAutoAt = 0; return; }   // pas de réponse avant d'avoir entendu jusqu'au trou
  if(!all) tvAutoAt = 0; else if(!tvAutoAt) tvAutoAt = Date.now() + 1400;
  if(!over && !(all && Date.now() >= tvAutoAt)) return;
  tvAutoKey = k; tvAutoAt = 0;
  try{ await tvApi("noel_soiree_control", {p_group: tvR.group, p_action: "next", p_args: {step: g.step, item: g.item}}); }catch(e){ setTimeout(() => { if(tvAutoKey === k) tvAutoKey = ""; }, 1500); }
}, 250);
function tvGame(g, st){
  const k = g.kind, people = tvBoard().flatMap(p => (p.members || []).map((id, i) => ({id, name: (p.names || [])[i] || p.label}))).concat(g.extra || []);
  const nameOf = id => (people.find(p => p.id === id) || {}).name || "?";
  const found = p => (g.finders || []).find(f => f.player === p.player) || {};
  if(k === "blind"){
    const s = g.solution || {}, B = tvBoard(), F = g.finders || [];
    // Rien à lire : on écoute. Chaque joueur a deux badges (titre, artiste) qui s'allument quand il trouve, sans jamais dire quoi.
    if(g.step === "main") return `${tvCd(g)}<div class="blind"><div class="vin">${TV_ICON.blind}<span class="bipt">Bip !</span></div><div class="bside"><div class="bq">${g.closed ? "Stop !" : "C'est quoi ?"}</div><div class="bplay${B.length > 8 ? " many" : ""}${B.length > 12 ? " lots" : ""}">${B.map(p => { const f = found(p); return `<div class="bp${f.title && f.artist ? " all" : ""}" data-bp="${p.player}">${tvAv((p.members || [])[0], p.label)}<b>${tvEsc(p.label)}</b><i class="${f.title ? "on" : ""}">Titre</i><i class="${f.artist ? "on" : ""}">Artiste</i></div>`; }).join("")}</div></div></div>`;
    if(g.step === "answer"){
      const art = /^https:\/\//.test(s.art || "") ? s.art : "", win = F.map(f => ({f, p: B.find(x => x.player === f.player)})).filter(x => x.p), len = String(s.title || "").length;
      return `<div class="blind bans"><div class="sleeve"><div class="vin">${TV_ICON.blind}</div><div class="cov"${art ? ` style="background-image:url('${tvEsc(art)}')"` : ""}>${art ? "" : TV_ICON.blind}</div></div><div class="bside"><div class="bt" style="font-size:${len > 26 ? 104 : len > 15 ? 130 : 168}px">${tvEsc(s.title)}</div><div class="ba"><span class="tag pop">${tvEsc(s.artist)}</span></div><div class="bwin">${win.length ? win.map(({f, p}, i) => `<div class="bw in" style="--d:${(.5 + i * .08).toFixed(2)}s">${tvAv((p.members || [])[0], p.label)}<b>${tvEsc(p.label)}</b><small>${f.title && f.artist ? "les deux !" : f.title ? "titre" : "artiste"}</small></div>`).join("") : `<span class="tag">Personne n'a trouvé</span>`}</div></div></div>${art ? `<div class="bsrc">Extrait et pochette : Apple Music</div>` : ""}`;
    }
    if(g.step === "bonus") return `${tvCd(g)}<div class="center"><div class="disp wob" style="font-size:560px;line-height:.8;color:var(--pop);text-shadow:12px 12px 0 var(--ink)">?</div><span class="tag pop" style="font-size:68px">Qui est né l'année de cette chanson ?</span></div>`;
    const born = s.born || [];
    return `<div class="byear${born.length > 1 ? " two" : ""}"><div class="who">${born.map((id, i) => tvPol(id, nameOf(id), i * .15, i ? 3 : -3)).join("")}</div><div class="yr"><span class="tag">${tvEsc(s.title)}</span><div class="t">${tvEsc(s.year)}</div>${born.length > 1 ? `<span class="tag pop">Ils sont deux !</span>` : ""}</div></div>`;
  }
  if(k === "demi"){
    const B = tvBoard(), G = g.grid || {}, s = g.solution || {};
    if(/^p\d$/.test(g.step)){
      const n = Math.max(1, B.length), two = n > 11, h = Math.min(two ? 72 : 92, Math.floor(770 / (two ? Math.ceil(n / 2) : n)) - 10);
      return `${tvCd(g)}<div class="dm" data-i="${g.step.slice(1)}"><div class="dl"><div class="dn">${tvDemiNum(+g.step.slice(1))}</div><div class="dbar">${PAL.map((v, j) => `<div class="sg"><b><u></u></b><span>${palFmt(j)}</span></div>`).join("")}</div><div class="dpt"><span class="tag pop" data-dpt>${PAL_PTS[+g.step.slice(1)]} points</span><span class="tag" data-dleft></span></div></div>
        <div class="dg${two ? " two" : ""}" style="--h:${h}px">${B.map(p => `<div class="dr" data-dr="${p.player}">${tvAv((p.members || [])[0], p.label)}<b>${tvEsc(p.label)}</b>${tvDemiCells(G[p.player])}</div>`).join("")}<div class="dlg"><i class="c t"></i>trouvé<i class="c a"></i>bon artiste<i class="c x"></i>raté<i class="c p"></i>passé</div></div></div>`;
    }
    const F = s.finders || [], fi = id => { const k = F.findIndex(f => f.player === id); return k < 0 ? 99 : k; }, zero = F.filter(f => f.step === "p0").map(f => (B.find(p => p.player === f.player) || {}).label).filter(Boolean);
    const art = /^https:\/\//.test(s.art || "") ? s.art : "", len = String(s.title || "").length, L = B.filter(p => G[p.player]).sort((a, b) => fi(a.player) - fi(b.player));
    return `${zero.length ? `<div class="slam go"><span>Impossible !</span></div>` : ""}<div class="blind bans dans"><div class="sleeve"><div class="vin">${TV_ICON.blind}</div><div class="cov"${art ? ` style="background-image:url('${tvEsc(art)}')"` : ""}>${art ? "" : TV_ICON.demi}</div></div><div class="bside"><div class="bt" style="font-size:${len > 30 ? 80 : len > 20 ? 100 : len > 12 ? 124 : 160}px">${tvEsc(s.title)}</div><div class="ba"><span class="tag pop">${tvEsc(s.artist)}</span>${s.year ? `<span class="tag">${tvEsc(s.year)}</span>` : ""}</div>
      ${F.length ? "" : `<div><span class="tag">Personne n'a trouvé !</span></div>`}<div class="dres${L.length > 10 ? " lots" : ""}">${L.map((p, i) => `<div class="dr in${fi(p.player) < 99 ? " got" : ""}" style="--d:${(.45 + i * .07).toFixed(2)}s">${tvAv((p.members || [])[0], p.label)}<b>${tvEsc(p.label)}</b>${tvDemiCells(G[p.player])}<em>${(s.pts || {})[p.player] ? "+" + tvEsc(s.pts[p.player]) : ""}</em></div>`).join("")}</div></div></div>${art ? `<div class="bsrc">Extrait et pochette : Apple Music</div>` : ""}`;
  }
  if(k === "proche" || k === "pareil") return g.step === "main" ? tvAsk(g) : k === "proche" ? tvProche(g) : tvPareil(g);
  if(k === "paroles") return tvParoles(g);
  if(k === "stars"){
    const p = g.payload, s = g.solution;
    return `${tvCd(g)}<div class="stars"><div class="pn poster2 in" style="--r:-2deg"><div class="k">Né le même jour que</div><div class="nm">${tvEsc(p.name)}</div>${TV_STAR}${p.show_date && p.date_fr ? `<div class="tag" style="margin-top:14px">${tvEsc(p.date_fr)}</div>` : ""}</div><div class="strips">${(p.clues || []).map((c, i) => `<div class="strip in" style="--d:${(.3 + i * .35).toFixed(2)}s;--r:${i % 2 ? 1.2 : -1.1}deg">${tvEsc(c)}</div>`).join("")}${s ? `<div class="who" style="display:flex;gap:24px;flex-wrap:wrap">${(s.members || []).map((id, i) => tvPol(id, nameOf(id), i * .15, i ? 3 : -3)).join("")}</div>` : ""}</div></div>`;
  }
  if(k === "qdlf"){
    const res = g.results, ent = res ? Object.entries(res).sort((a, b) => b[1] - a[1]).slice(0, 5) : [], mx = ent.length ? Math.max(1, ent[0][1]) : 1;
    return `${tvCd(g)}<div class="qd"><div class="pn q in" style="--r:-1deg">${tvEsc(g.payload.text)}</div>${res ? `<div class="res">${ent.map(([id, n]) => `<div class="r">${tvAv(+id, nameOf(+id))}<span class="nm">${tvEsc(nameOf(+id))}</span><div style="flex:1"><div class="bar" data-w="${Math.round(n / mx * 100)}">${n}</div></div></div>`).join("")}</div>` : ""}</div>`;
  }
  return "";
}
function tvReveal(st){
  const rv = st.reveal; if(!rv) return `<div class="center"><h1>Les révélations</h1></div>`;
  const dets = (rv.detectives || []).map(id => { const p = tvBoard().find(b => b.player === id) || {}; return tvPol((p.members || [])[0], p.label, 0, -2); }).join("");
  return `<div class="rev"><div class="who">${tvEsc(rv.label || "")}</div><div class="mis">« ${tvEsc(rv.mission || "")} »</div>
    ${rv.stage !== "mission" ? `<span class="stampbox ${rv.done ? "ok" : "ko"}">${rv.done ? "Réussie" : "Ratée"}</span>${rv.note ? `<span class="tag" style="align-self:flex-start;font-size:48px">« ${tvEsc(rv.note)} »</span>` : ""}` : ""}
    ${rv.stage === "detectives" ? (dets ? `<div class="who">Démasquée par</div><div style="display:flex;gap:24px;flex-wrap:wrap">${dets}</div>` : `<span class="tag pop" style="align-self:flex-start;font-size:80px">Personne ! +15</span>`) : ""}</div>`;
}
function tvPodium(st){
  const B = tvBoard(), b = B.slice(0, 3), T = st.titles || [], ti = id => T.find(x => x.player === id), rest = B.slice(3);
  const delay = {2: .4, 1: 1.5, 0: 2.9};
  const who = (p, i) => { const x = ti(p.player); return `<div class="who">${i === 0 ? tvCrown : ""}<div>${tvAv((p.members || [])[0], p.label)}</div><div class="nmt">${tvEsc(p.label)}</div><div class="sc">${tvFlap(0, p.score, delay[i] + 1.1)}</div><div class="ttl">${x ? tvEsc(x.emoji) + " " + tvEsc(x.title) : ""}</div></div>`; };
  const step = i => `<div class="step s${i + 1}" style="--d:${delay[i]}s">${who(b[i], i)}<div class="blk">${i + 1}</div></div>`;
  const cols = rest.length > 4 && rest.length <= 6 ? 3 : 4, rr = Math.ceil(rest.length / cols);
  return `<div class="pod" style="--rr:${rr};--rc:${Math.min(cols, rest.length || 1)};--b:${rr > 2 ? 110 : 200}px"><div class="rays"></div><div class="head"><div class="cap">Le podium</div></div>${(() => { const T = tvTeamList(); if(!T) return ""; const w = T.slice().sort((a, c) => a.rank - c.rank)[0]; return `<div class="teamwin">${tvEsc(w.emoji)} ${tvEsc(w.name)} gagnent</div>`; })()}<div class="steps">${[1, 0, 2].filter(i => b[i]).map(step).join("")}</div>${rest.length ? `<div class="podrest">${rest.map(p => { const x = ti(p.player); return `<span>${tvAv((p.members || [])[0], p.label)}<span><b>${p.rank}. ${tvEsc(p.label)}</b>${x ? `<small>${tvEsc(x.emoji)} ${tvEsc(x.title)}</small>` : ""}</span></span>`; }).join("")}</div>` : ""}</div>`;
}
// Affiche d'annonce d'un jeu : le nom en énorme, l'icône qui déborde, une phrase.
const tvNextKey = st => st.screen === "transition" && st.next || ((st.program || []).find(p => !p.done && !p.skipped) || {}).key || "";
function tvTransition(st, extra = ""){
  const k = tvNextKey(st), n = (st.program || []).find(p => p.key === k), G = TV_GAME[k] || {lines: [String(n ? n.title : "La suite").toUpperCase()], size: 240, rule: ""};
  return `<div class="poster"><div class="swipe"></div><div class="ico in" style="--d:.45s;--r:5deg">${TV_ICON[k] || TV_ICON.podium}</div><div class="big" style="font-size:${G.size}px">${G.lines.map((l, i) => `<span style="--i:${i}">${tvEsc(l)}</span>`).join("")}</div>${G.rule ? `<div class="pn rule in" style="--d:1s;--r:-1.6deg;padding:14px 34px;position:absolute">${tvEsc(G.rule)}</div>` : ""}${TV_PHONE}${extra}</div>`;
}
let tvTickSig = "";   // bandeau du bas : la place (seulement avec des points : à 0, tout le monde serait « 2 »), le prénom, les points
function tvTicker(show){
  $("stage").dataset.t = show ? "1" : "0"; if(!show) return;   // caché : on ne le réécrit pas (au podium, il montrerait les gagnants en sortant)
  const hid = tvHid(), b = tvBoard(), sig = hid ? "caché" : b.map(p => p.label + ":" + p.score).join("|"); if(sig === tvTickSig) return; tvTickSig = sig;
  const one = hid ? `<span><b>?</b>Classement secret<em>jusqu'au podium</em></span>` + [170, 110, 210].map(w => `<span><b>?</b><i class="cens" style="width:${w}px"></i><em>??? pts</em></span>`).join("") : b.map(p => `<span>${p.score > 0 ? `<b>${p.rank}</b>` : ""}${tvEsc(p.label)}<em>${p.score} pt${Math.abs(p.score) > 1 ? "s" : ""}</em></span>`).join(""), unit = one.repeat(Math.max(1, Math.ceil(7 / Math.max(1, hid ? 4 : b.length))));
  $("tickr").innerHTML = unit + unit; $("tickr").style.setProperty("--mq", Math.max(24, b.length * 6) + "s");
}

// ---- Wrapped : scènes d'après noel_wrapped (administrateur), une par « Suivant » de la télécommande ----
let tvW = null, tvWAsk = false;
async function tvWrappedLoad(){
  if(tvW || tvWAsk || !tvR || !tvR.group) return; tvWAsk = true;
  try{ const r = await tvApi("noel_wrapped", {p_group: tvR.group}); tvW = r.wrapped || {error: r.error || "?"}; }catch(e){ tvWAsk = false; return; }
  tvLast = null; tvDraw();
}
let tvWS = null;   // les scènes sont dans tv-w.js (tvWScenes)
// ---- Clavier (Wrapped) : → espace entrée = suivant, ← = précédent, début / fin ; pour essayer depuis l'ordinateur de la télé ----
let tvKeyAt = 0;
addEventListener("keydown", async e => {
  if(e.ctrlKey || e.metaKey || e.altKey || /^(INPUT|TEXTAREA|SELECT|BUTTON)$/.test((e.target && e.target.tagName) || "")) return;
  const st = tvR && tvR.state; if(!st || st.screen !== "wrapped" || !tvR.group || !tvWS) return;
  const K = e.key, cur = Math.min(Math.max(0, +st.wrapped_scene || 0), tvWS.length - 1);
  let act = null, args = {};
  if(K === "ArrowRight" || K === " " || K === "Enter" || K === "PageDown") act = "next";
  else if(K === "ArrowLeft" || K === "PageUp" || K === "Backspace") act = "prev";
  else if(K === "Home"){ act = "wrapped_scene"; args = {scene: 0}; }
  else if(K === "End"){ act = "wrapped_scene"; args = {scene: tvWS.length - 1}; }
  else return;
  e.preventDefault();
  if(Date.now() - tvKeyAt < 180) return; tvKeyAt = Date.now();
  if((act === "next" && cur >= tvWS.length - 1) || (act === "prev" && cur <= 0)) return;
  try{ await tvApi("noel_soiree_control", {p_group: tvR.group, p_action: act, p_args: args}); }catch(err){}
});
function tvWCur(st){ if(!tvW || tvW.error) return null; if(!tvWS) tvWS = tvWScenes(tvW); return tvWS[Math.min(Math.max(0, +st.wrapped_scene || 0), tvWS.length - 1)]; }
// Questions du Wrapped : la télé pose, révèle ou referme la question sur les téléphones selon la scène affichée. Chaque envoi peut être répété sans dégât.
let tvQBusy = false;
async function tvWQuizSync(st){
  if(tvQBusy || !st || !tvR.group) return;
  const q = st.quiz, done = st.quiz_done || []; let p = null, over = false;
  if(st.screen !== "wrapped"){ if(q) p = {}; }
  else if(tvW && !tvW.error){
    const c = tvWCur(st), i = tvWS.indexOf(c), was = q && !q.closed && tvWS.find(x => x.ans && x.ans.key === q.key);
    over = +st.wrapped_scene > tvWS.length - 1;                                   // « Suivant » de trop : on ne dépasse pas la dernière scène
    if(i === 0){ if(q || done.length) p = {restart: true}; }                      // retour au début : on rejoue tout
    else if(was && (tvWRev === q.key || tvWS.indexOf(was) < i)) p = was.ans;      // révélée (ou passée très vite) : la réponse part, les votes comptent
    else if(c.ask && !(q && q.key === c.ask.key) && !done.includes(c.ask.key)) p = c.ask;
    else if(q && !(c.ask && c.ask.key === q.key) && !(c.ans && c.ans.key === q.key)) p = {};
  }
  if(!p && !over) return; tvQBusy = true;
  try{ if(over) await tvApi("noel_soiree_control", {p_group: tvR.group, p_action: "wrapped_scene", p_args: {scene: tvWS.length - 1}}); else await tvApi("noel_wrapped_quiz", {p_group: tvR.group, p_quiz: p}); }catch(e){}
  setTimeout(() => { tvQBusy = false; }, 500);   // le temps de relire l'état
}
function tvWrapped(st){
  tvWrappedLoad();
  if(!tvW) return `<div class="wp"><div class="cap wname" style="font-size:240px">…</div></div>`;
  if(tvW.error) return `<div class="wp"><span class="tag pop">Wrapped indisponible (${tvEsc(tvW.error)})</span></div>`;
  const c = tvWCur(st), n = tvWS.length, i = Math.min(Math.max(0, +st.wrapped_scene || 0), n - 1);
  return `${typeof c.h === "function" ? c.h(st) : c.h}<div class="wdots">${tvWS.map((_, k) => `<i class="${k === i ? "on" : k < i ? "done" : ""}"></i>`).join("")}</div>`;
}
function tvVote(st){
  const v = st.vote || {}, C = v.counts || {}, O = v.options || [], B = tvBoard(), max = Math.max(1, ...O.map(k => C[k] || 0)), n = (v.voted || []).length;
  return `<div class="tvote"><h1>${v.closed ? "Le jeu choisi" : "On joue à quoi ?"}</h1><div class="opts" style="--n:${O.length}">${O.map(k => { const G = TV_GAME[k] || {lines: [k]};
    return `<div class="opt${v.closed ? (v.winner === k ? " win" : " lost") : ""}"><div class="ico">${TV_ICON[k] || TV_ICON.podium}</div><div class="bar"><i style="height:${Math.round(100 * (C[k] || 0) / max)}%"></i></div><b>${C[k] || 0}</b><span>${tvEsc(G.lines.join(" "))}</span></div>`; }).join("")}</div>
    <div class="tag">${v.closed ? "Préparez-vous !" : `Votez sur vos téléphones · ${n} sur ${B.length}`}</div></div>`;
}
function tvViewHtml(){
  if(!tvR || tvR.phase === "off" || !tvR.state) return `<div class="center"><div class="cap" style="font-size:240px;color:var(--paper);text-shadow:10px 10px 0 var(--ink)">Bientôt</div></div>`;
  const st = tvR.state, g = st.game;
  if(st.screen === "game" && g) return tvGame(g, st);
  switch(st.screen){
    case "repas": return tvAntenne(st, true);
    case "vote": return tvVote(st);
    case "attente": return tvWaitView(st);
    case "transition": return tvTransition(st);
    case "classement": return `<h1>Classement${tvHid() ? ` <span class="tag pop hidtag">Secret jusqu'au podium</span>` : ""}</h1>${tvTeams()}${tvRanking()}`;
    case "reveal": return tvReveal(st);
    case "podium": return tvPodium(st);
    case "wrapped": return tvWrapped(st);
    default: return tvAntenne(st, false);
  }
}
let tvScene = "", tvCdMax = {}, tvVoteWon = "";
const tvWaitKey = st => !st ? "" : st.screen === "transition" ? st.next || "" : st.screen === "attente" ? st.wait.k + (st.wait.k === "cadeaux" ? +tvIsNoel() : "") + (st.wait.until || "") : "";
function tvTheme(st, g){
  if(!st) return "";
  if(st.screen === "game" && g) return g.kind;
  if(st.screen === "reveal") return "reveal";
  if(st.screen === "wrapped"){ const c = tvWCur(st); return c ? c.t : "w0"; }
  if(st.screen === "podium" || st.screen === "classement") return "podium";
  if(st.screen === "transition") return tvNextKey(st);
  if(st.screen === "attente") return "wait-" + ((st.wait || {}).k || "pause");
  return "";
}
// Change de scène : l'ancienne s'efface (copie sans identifiants), la nouvelle monte ; même scène mise à jour : remplacement sur place, sans animation.
function tvSwap(html, id){
  const v = $("view"), old = v.querySelector(".scn:not(.ghost)"), fresh = id !== tvScene;
  const el = document.createElement("div"); el.className = "scn" + (fresh ? "" : " still"); el.innerHTML = html; tvFx.words(el);
  if(old){ if(fresh){ const gh = old.cloneNode(true); gh.className = "scn ghost"; gh.querySelectorAll("[id]").forEach(x => x.removeAttribute("id")); v.append(gh); setTimeout(() => gh.remove(), 450); } old.remove(); }
  v.querySelectorAll(".scn.ghost").forEach(x => v.append(x));
  v.insertBefore(el, v.firstChild); tvScene = id; return fresh;
}
function tvDraw(){
  const st = tvR && tvR.state, g = st && st.game;
  const stp = g && (g.kind === "demi" && /^p\d$/.test(g.step) ? "p" : g.step);   // 0,1 seconde : les paliers se suivent dans la même scène
  const key = !tvR ? "x" : [tvR.phase, st && st.screen, g && g.item, stp, g && stp !== "p" && g.closed, g && g.kind === "blind" && g.deadline_at, st && st.reveal && st.reveal.player + st.reveal.stage, tvHid() ? "caché" : tvBoard().map(p => p.score).join(","),
    st && st.screen === "antenne" ? Math.floor(tvNow() / 15000) : "", tvWaitKey(st), st && st.screen === "attente" && st.wait.k === "debut" ? tvBoard().map(p => +!!p.online).join("") : "", (st && st.program || []).map(p => +p.done + "" + +p.skipped).join(""), g && g.solution ? 1 : 0, g && g.results ? JSON.stringify(g.results) : "", g && g.kind === "pareil" && g.step !== "main" ? JSON.stringify([g.groups, g.pts]) : "", st && st.titles ? st.titles.length : "", st && st.wrapped_scene, tvW ? 1 : 0, tvTeamList() ? tvTeamList().map(t => t.score + "." + t.players.join("-")).join(",") : "", st && st.screen === "vote" && st.vote ? JSON.stringify([st.vote.counts, st.vote.closed, st.vote.winner, (st.vote.voted || []).length]) : ""].join("|");
  $("stage").className = st && st.screen === "repas" ? "repas" : "";
  $("stage").dataset.g = tvTheme(st, g);
  if(key !== tvKey){
    tvKey = key;
    const id = !tvR ? "x" : [tvR.phase, st && st.screen, g && g.item, stp, st && st.screen === "antenne" ? Math.floor(tvNow() / 15000) : "", tvWaitKey(st), st && st.reveal && st.reveal.player + st.reveal.stage, st && st.wrapped_scene].join("|");
    const fresh = tvSwap(tvViewHtml(), id), scr = st && st.screen;
    if(scr === "wrapped" && tvW && !tvW.error){ const cur = tvWCur(st); if(cur) tvWPlay(cur, fresh); } else tvWStop();
    requestAnimationFrame(() => requestAnimationFrame(() => { document.querySelectorAll("[data-w]").forEach(b => b.style.width = b.dataset.w + "%"); document.querySelectorAll("[data-y]").forEach(r => r.style.setProperty("--y", r.dataset.y)); document.querySelectorAll(".col[data-d]").forEach(c => c.style.setProperty("--d", c.dataset.d)); }));
    const tick = () => tvTicker(!!st && (st.screen === "antenne" || (st.screen === "attente" && st.wait.k === "pause") || (st.screen === "game" && g)) && (tvHid() || tvBoard().some(p => p.score)));
    if(fresh && g && g.step === "answer" && /^(proche|pareil|paroles)$/.test(g.kind)) setTimeout(() => { if(tvKey === key) tick(); }, g.kind === "proche" ? 6200 : g.kind === "paroles" ? (g.media ? g.media.cut[0] - tvParBack(g.media) + 2 : 8) * 1000 : 3500); else tick();   // le bandeau ne dévoile pas les points avant l'image
    if(scr === "classement" && tvHid()) setTimeout(() => tvSfx.stamp(), 300);
    else if(scr === "classement"){ setTimeout(() => { tvBoard().forEach((p, i) => { tvPrev[p.player] = p.score; tvPrevIdx[p.player] = i; }); }, 2600); if(fresh) tvSfx.whoosh(); }
    if(fresh && scr === "attente"){ tvFx.clear(); const k = st.wait.k, fete = k === "fin" || (k === "cadeaux" && tvIsNoel());
      if(fete){ tvSfx.fanfare(); tvFx.confetti(220); tvFx.fireworks(9, 500); } else if(k !== "noir") tvSfx.whoosh(); }
    if(scr === "vote" && st.vote && st.vote.closed && tvVoteWon !== st.vote.winner){ tvVoteWon = st.vote.winner; tvSfx.fanfare(); tvFx.confetti(140); } else if(scr === "vote" && st.vote && !st.vote.closed){ tvVoteWon = ""; if(fresh) tvSfx.whoosh(); }
    if(fresh && scr === "transition"){ tvSfx.whoosh(); setTimeout(() => tvSfx.ding(), 700); }
    if(fresh && scr === "podium"){ tvSfx.drumroll(3.1); setTimeout(() => { tvSfx.fanfare(); tvFx.confetti(220); tvFx.fireworks(7, 420); }, 3300); }
    if(fresh && scr === "reveal" && st.reveal && st.reveal.stage !== "mission"){
      const lag = tvDrum(st.reveal.stage === "result" ? "Réussie… ou ratée ?" : "Qui l'a démasqué ?", st);
      setTimeout(() => { tvSfx.stamp(); if(st.reveal.done) tvFx.confetti(60, 960, 700, 900, .6); }, 450 + lag);
    }
    if(fresh && g && g.kind === "demi" && g.step === "answer" && ((g.solution || {}).finders || []).some(f => f.step === "p0")){ tvSfx.stamp(); tvFx.confetti(140); }
    if(fresh && g && g.step === "answer"){ if(g.kind === "proche") tvProchePlay(g); if(g.kind === "pareil") tvPareilPlay(g); }
  }
  if(g && g.kind === "blind" && g.step === "main") for(const f of g.finders || []){ const e = document.querySelector(`.scn:not(.ghost) [data-bp="${f.player}"]`); if(!e) continue;
    const [t, a] = e.querySelectorAll("i"), nw = (f.title && !t.classList.contains("on")) || (f.artist && !a.classList.contains("on")); if(!nw) continue;
    t.classList.toggle("on", !!f.title); a.classList.toggle("on", !!f.artist); e.classList.toggle("all", !!(f.title && f.artist)); e.classList.remove("bump"); void e.offsetWidth; e.classList.add("bump"); tvSfx.ding(); }
  if(g && st.screen === "game"){ tvDemiSync(g); if(/^(proche|pareil|paroles)$/.test(g.kind)) tvAskSync(g); }
  if(st && st.screen === "wrapped"){ const c = tvWCur(st), root = document.querySelector(".scn:not(.ghost) .wsc"); if(c && c.live && root) c.live(root, st); }
  tvWQuizSync(st);
  tvTick();
}
// Tambour avant un moment fort : l'écran se cache, la question pulse, roulement de caisse claire, puis la scène (déjà prête dessous) revient.
let tvDrumOn = false;
function tvDrum(text, st, ms = 2400){
  if(st && st.drum === false) return 0;
  const stg = $("stage"), el = document.createElement("div"); tvDrumOn = true;
  el.id = "drum"; el.innerHTML = `<div class="rays"></div><div class="dq">${tvEsc(text)}</div><div class="beats"><i></i><i></i><i></i><i></i><i></i></div>`;
  stg.classList.add("drumming"); stg.append(el); tvSfx.drumroll(ms / 1000);
  setTimeout(() => { el.classList.add("out"); stg.classList.remove("drumming"); }, ms);
  setTimeout(() => { el.remove(); tvDrumOn = false; }, ms + 350);
  return ms;
}
function tvTick(){
  document.querySelectorAll("[data-cd]").forEach(e => {
    const rem = Math.max(0, (Date.parse(e.dataset.cd) - tvNow()) / 1000), k = e.dataset.cd; if(!(k in tvCdMax) || rem > tvCdMax[k]) tvCdMax[k] = Math.max(rem, 1);
    const b = e.querySelector(".num b"); if(b) b.textContent = Math.ceil(rem);
    const f = e.querySelector(".fuse"); if(f) f.style.setProperty("--p", String(rem / tvCdMax[k]));
    e.classList.toggle("low", rem <= 5 && rem > 0); const sc = e.closest(".scn"), q = sc && sc.querySelector(".bq"); if(q) q.textContent = rem ? "C'est quoi ?" : "Stop !";
  });
  document.querySelectorAll("[data-until]").forEach(e => { e.textContent = tvHMS(+e.dataset.until - Date.now()); });
  document.querySelectorAll("[data-hms]").forEach(e => { const s = Math.max(0, Math.ceil((+e.dataset.hms - Date.now()) / 1000)), h = Math.floor(s / 3600), t = [h, Math.floor(s % 3600 / 60), s % 60].slice(h ? 0 : 1).map(x => String(x).padStart(2, "0")).join(":");
    const v = s <= 10 ? String(s) : t; if(e.textContent !== v){ e.textContent = v; e.classList.toggle("last", s <= 10); if(s <= 10 && s) tvSfx.ding(); } });
  document.querySelectorAll("[data-back]").forEach(e => { const s = Math.ceil((+e.dataset.back - tvNow()) / 1000); e.innerHTML = s > 0 ? `<span class="tag pop" style="font-size:72px;--r:-2deg">On reprend dans ${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}</span>` : `<span class="tag pop" style="font-size:72px;--r:-2deg">On reprend !</span>`; });
  document.querySelectorAll("[data-clock]").forEach(e => { e.textContent = new Date().toLocaleTimeString("fr-FR", {hour: "2-digit", minute: "2-digit"}); });
}
setInterval(tvTick, 250); tvParFrame();

/* ---------- Connexion, préparation audio, démarrage ---------- */
function tvLogin(msg){
  tvRun = false;
  $("prep").style.display = "block";
  $("prep").innerHTML = `<h1>📺 Télé de la soirée</h1><div class="login"><p>${tvEsc(msg || "Connecte-toi avec le compte de Dorian (administrateur).")}</p><input id="lg" placeholder="Identifiant" autocomplete="username"><br><input id="pn" type="password" inputmode="numeric" maxlength="4" placeholder="Code à 4 chiffres" autocomplete="current-password"><br><button id="go">Se connecter</button><p id="le" class="miss"></p></div>`;
  $("go").onclick = async () => { try{ const d = await tvPost("noel_login", {p_login: $("lg").value, p_pin: $("pn").value}); if(!d.token) throw new Error(); tvToken = d.token; try{ localStorage.setItem("session", tvToken); }catch(e){} tvPrep(); }catch(e){ $("le").textContent = "Identifiant ou code incorrect."; } };
}
// Lancement : « La soirée », 3 – 2 – 1, fanfare, confettis ; le sondage de l'état démarre aussitôt dessous.
function tvLaunch(){
  const el = $("intro"), R = `<div class="rays"></div>`; tvRun = true; tvV = null; tvPoll();
  el.className = "on"; el.innerHTML = `${R}<div class="cap">La soirée</div><div class="sm">Noël 2026</div>`;
  [3, 2, 1].forEach((n, i) => setTimeout(() => { el.innerHTML = `${R}<div class="n">${n}</div>`; tvSfx.ding(); }, 2300 + i * 1000));
  setTimeout(() => { el.innerHTML = `${R}<div class="cap" style="font-size:250px">C'est parti !</div>`; tvSfx.fanfare(); tvFx.confetti(240); tvFx.fireworks(5, 380); }, 5300);
  setTimeout(() => { el.className = "on out"; }, 7000);
  setTimeout(() => { el.className = ""; el.innerHTML = ""; }, 7700);
}
// Avant la soirée : tous les extraits en ligne répondent-ils ? (en-têtes seulement, 8 à la fois)
async function tvWebCheck(list){
  const q = [...list], bad = []; const one = async () => { for(let u; (u = q.shift()); ) try{ const r = await fetch(u, {method: "HEAD", signal: AbortSignal.timeout(10000)}); if(!r.ok) bad.push(u); }catch(e){ bad.push(u); } };
  await Promise.all(Array.from({length: 8}, one)); const el = $("webn"); if(!el) return;
  const t = u => { const i = ((tvAdm && tvAdm.items) || []).find(x => x.secret && x.secret.file === u); return i ? i.secret.title : "?"; };
  el.className = bad.length ? "miss" : ""; el.textContent = bad.length ? `${list.length - bad.length} extraits en ligne sur ${list.length}. Ne répondent pas : ${bad.slice(0, 6).map(t).join(", ")}${bad.length > 6 ? "…" : ""}` : `${list.length} extraits en ligne prêts (il faut Internet pendant le jeu).`;
}
async function tvPrep(){
  tvRun = false;
  let adm; try{ adm = await tvApi("noel_soiree_admin_view"); }catch(e){ return tvLogin("Le site ne répond pas. Réessaie."); }
  if(adm.error){ return tvLogin(adm.error === "denied" ? "Ce compte n'est pas administrateur." : "Reconnecte-toi."); }
  tvAdm = adm;
  await tvFacesLoad();
  const have = new Set(await tvFiles().catch(() => []));
  await tvParLoad();
  const sansTexte = (adm.items || []).some(i => i.game === "paroles") && !have.has("paroles-texte.json");
  const need = [...new Set([...(adm.items || []).map(i => i.secret && i.secret.file).filter(Boolean), ...((adm.state && adm.state.ambiance) || [])])];
  const web = need.filter(n => TV_WEB.test(n)), local = need.filter(n => !TV_WEB.test(n)), missing = local.filter(n => !have.has(n));
  $("prep").style.display = "block";
  $("prep").innerHTML = `<h1>📺 Télé de la soirée</h1>
    ${sansTexte ? "<p><b>Paroles complètes absentes</b> : rechoisis le dossier des morceaux.</p>" : ""}
    <p>Joueurs : <b>${(adm.players || []).length}</b> · éléments : <b>${(adm.items || []).length}</b> · phase : <b>${tvEsc(adm.phase || "—")}</b></p>
    <h2>🎵 Morceaux</h2>${web.length ? `<p id="webn">${web.length} extraits en ligne : vérification…</p>` : ""}${local.length ? `<p>${local.length - missing.length} fichiers sur ${local.length} trouvés dans ce navigateur.</p>` : ""}
    ${missing.length ? `<p class="miss">Manquants : ${tvEsc(missing.join(", "))}</p>` : ""}
    <label class="btn" style="display:${local.length ? "inline-block" : "none"}">📁 Choisir le dossier des morceaux<input id="dir" type="file" webkitdirectory multiple hidden></label>
    <br><button id="start">🔊 Tester le son et démarrer la soirée</button>
    <p class="dim" style="font-size:28px">Les morceaux restent dans ce navigateur : rien n'est envoyé au serveur.</p>`;
  if(web.length) tvWebCheck(web);
  $("dir").onchange = async e => { let n = 0; for(const f of e.target.files){ if(f.name !== "paroles-texte.json" && !/\.(mp3|m4a|wav|ogg|aac|flac|opus)$/i.test(f.name)) continue; await tvIdb("readwrite", s => s.put(f, f.name)); n++; } tvPrep(); };
  $("start").onclick = () => { tvAudioInit(); AU.ctx.resume().then(() => { const o = AU.ctx.createOscillator(), g = AU.ctx.createGain(); o.frequency.value = 880; g.gain.value = .15; o.connect(g); g.connect(AU.ctx.destination); o.start(); o.stop(AU.ctx.currentTime + .18); }); $("prep").style.display = "none"; tvLaunch(); };
  if(missing.length) tvWarn("Morceaux manquants : " + missing.length);
}
document.addEventListener("visibilitychange", () => { if(!document.hidden && tvRun){ tvV = null; } });
if(tvToken) tvPrep(); else tvLogin();
