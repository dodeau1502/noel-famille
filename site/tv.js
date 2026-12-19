/* Soirée du 24 : écran de la télé (ordinateur de Dorian branché à la télé). Ouvre /tv.html connecté en administrateur.
   La télé n'a ni clavier ni souris pendant la soirée : elle obéit à l'état en base (lu toutes les 400 ms) piloté par la télécommande.
   Audio : fichiers de Dorian copiés dans IndexedDB de CE navigateur (jamais envoyés ni dans git), lus par Web Audio, précision à la milliseconde.
   Tout nom global commence par « tv ». Règle 1 : rien sur les listes ni les cadeaux ; les « coulisses » du Wrapped sont du lot G. */
const tvEsc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
const $ = id => document.getElementById(id);
let tvToken = ""; try{ tvToken = localStorage.getItem("session") || ""; }catch(e){}
let tvR = null, tvV = null, tvSkew = 0, tvFaces = {}, tvReactAfter = null, tvKey = "", tvPrev = {}, tvRun = false, tvAdm = null, tvStrokes = [], tvSeq = 0, tvStrokeItem = 0, tvErr = 0;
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
async function tvBuf(name){
  if(AU.bufs.has(name)) return AU.bufs.get(name);
  const blob = await tvIdb("readonly", s => s.get(name)); if(!blob) throw new Error("absent " + name);
  const b = await AU.ctx.decodeAudioData(await blob.arrayBuffer()); AU.bufs.set(name, b); return b;
}
// Premier échantillon qui dépasse -40 dBFS (fenêtre glissante de 10 ms) à partir de « from » : pour que le palier 0,1 s s'entende
function tvOnset(buf, from){
  const d = buf.getChannelData(0), win = Math.round(buf.sampleRate * .01), thr = Math.pow(10, -40 / 20);
  for(let i = Math.floor(from * buf.sampleRate); i < d.length - win; i += Math.round(win / 2)){ let m = 0; for(let j = 0; j < win; j++) m = Math.max(m, Math.abs(d[i + j])); if(m > thr) return i / buf.sampleRate - from; }
  return 0;
}
function tvStop(fade = .06){
  const c = AU.cur; if(!c) return; AU.cur = null; const t = AU.ctx.currentTime;
  try{ c.g.gain.cancelScheduledValues(t); c.g.gain.setValueAtTime(c.g.gain.value, t); c.g.gain.linearRampToValueAtTime(0, t + fade); c.s.stop(t + fade + .02); }catch(e){}
}
async function tvPlay(name, offset, dur){
  if(!AU.ctx) return; tvStop(.02); tvAmbience(false);
  try{
    const b = await tvBuf(name), s = AU.ctx.createBufferSource(), g = AU.ctx.createGain(), t = AU.ctx.currentTime + .02;
    s.buffer = b; s.connect(g); g.connect(AU.master);
    const end = dur ? dur : Math.max(0, b.duration - offset);
    g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(1, t + .005);           // fondu de 5 ms en entrée
    if(dur){ g.gain.setValueAtTime(1, t + end - .005); g.gain.linearRampToValueAtTime(0, t + end); }   // et en sortie
    s.start(t, Math.max(0, offset), dur ? end : undefined); AU.cur = {s, g};
  }catch(e){ tvWarn("Son absent : " + name); }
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
const PAL = [.1, .25, .5, 1, 2, 4, 8, 15];
let tvAKey = "";
async function tvAudioSync(r){
  if(!AU.ctx) return; const st = r.state || {}, g = st.game;
  AU.master.gain.setTargetAtTime({muet: 0, doux: .35, normal: 1}[st.vol] ?? .35, AU.ctx.currentTime, .1);
  if(!g || st.screen !== "game"){ if(tvAKey){ tvAKey = ""; tvStop(.3); } tvAmbience(st.screen === "antenne" || st.screen === "repas"); return; }
  const key = g.item + ":" + g.step + ":" + (g.replay_at || ""); if(key === tvAKey) return; tvAKey = key;
  const m = g.media; if(!m || !m.file){ tvStop(.2); return; }
  const start = +m.start || 0;
  if(g.kind === "blind"){
    if(g.step === "main") tvPlay(m.file, start, +m.len || 20);
    else if(g.step === "answer" || g.step === "bonus" || g.step === "bonus_answer"){ if(!AU.cur) tvPlay(m.file, start + (+m.len || 20), null); }   // la chanson continue jusqu'à « Suivant »
  }else if(g.kind === "demi"){
    if(/^p\d$/.test(g.step)){ const b = await tvBuf(m.file).catch(() => null); const off = m.offset != null ? +m.offset : (b ? tvOnset(b, start) : 0); tvPlay(m.file, start + off, PAL[+g.step.slice(1)]); }
    else tvPlay(m.file, start, null);
  }else tvStop(.2);
}

/* ---------- Lecture de l'état ---------- */
const tvNow = () => Date.now() + tvSkew;
const tvAv = (id, name, big) => { const u = tvFaces[String(id)]; return `<span class="av"${u && /^(https:|data:image\/)/.test(u) ? ` style="background-image:url('${tvEsc(u)}')"` : ""}${big ? ` style="width:${big}px;height:${big}px"` : ""}>${u ? "" : tvEsc((name || "?").slice(0, 1))}</span>`; };
async function tvPoll(){
  if(!tvRun) return;
  try{
    const r = await tvApi("noel_soiree_state", {p_v: tvV, p_react_after: tvReactAfter});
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
    const g = tvR && tvR.state && tvR.state.game;
    if(g && tvR.state.screen === "game") return;   // jamais pendant une question
    e.style.left = Math.round(80 + Math.random() * 1640) + "px"; e.style.animationDelay = (i * .12) + "s"; e.innerHTML = `${tvEsc(x.emoji)}${tvAv((p.members || [])[0], p.label)}`; box.append(e); setTimeout(() => e.remove(), 5600); });
}

/* ---------- Écrans ---------- */
const tvBoard = () => (tvR && tvR.board) || [];
function tvCd(g){ return g.deadline_at && !g.closed ? `<div class="cd" data-cd="${tvEsc(g.deadline_at)}">–</div>` : ""; }
function tvRanking(){
  const b = tvBoard(), top = Math.max(1, ...b.map(x => x.score));
  return b.map(p => { const prev = tvPrev[p.player], d = prev != null ? p.score - prev : 0;
    return `<div class="row"><span class="rk">${p.rank === 1 ? "👑" : p.rank}</span>${tvAv((p.members || [])[0], p.label)}<span class="nm">${tvEsc(p.label)}</span><div style="flex:1"><div class="bar" data-w="${Math.round(p.score / top * 100)}" style="width:${prev != null ? Math.round(prev / top * 100) : 0}%"></div></div><span class="pts">${p.score}${d > 0 ? `<span class="plus">+${d}</span>` : ""}</span></div>`; }).join("");
}
function tvProgram(st){ return (st.program || []).map(p => `<div class="row" style="margin:8px 0;${p.skipped ? "opacity:.4;text-decoration:line-through" : ""}"><span style="width:60px">${p.done ? "✅" : "⬜"}</span><span style="flex:1">${tvEsc(p.title)}</span><span class="gold">${tvEsc(p.at || "")}</span></div>`).join(""); }
function tvUntil(hhmm){ if(!/^\d{1,2}:\d{2}$/.test(hhmm || "")) return null; const [h, m] = hhmm.split(":").map(Number), d = new Date(); d.setHours(h, m, 0, 0); return d.getTime(); }
function tvMidnight(){ const d = new Date(); d.setHours(24, 0, 0, 0); return d.getTime(); }
const tvHMS = ms => { const s = Math.max(0, Math.floor(ms / 1000)); return `${Math.floor(s / 3600) ? Math.floor(s / 3600) + " h " : ""}${String(Math.floor(s % 3600 / 60)).padStart(2, "0")} min ${String(s % 60).padStart(2, "0")} s`; };
function tvAntenne(st, repas){
  const cards = [];
  const next = (st.program || []).find(p => !p.done && !p.skipped), todo = (st.program || []).filter(p => !p.done && !p.skipped).length;
  cards.push(`<h2>📋 Au programme</h2><div class="card">${tvProgram(st)}</div><p class="sub">${todo ? `Encore ${todo} étape${todo > 1 ? "s" : ""} avant les cadeaux` : "Tout est fait !"}</p>`);
  if(next) cards.push(`<h2>⏭️ Prochaine épreuve</h2><h1>${tvEsc(next.title)}</h1>${next.at ? `<p class="sub">à ${tvEsc(next.at)} · dans <span class="gold" data-until="${tvUntil(next.at) || 0}"></span></p>` : ""}<p class="sub dim">📱 Gardez vos téléphones à portée de main</p>`);
  cards.push(`<h2>🎁 Minuit</h2><h1 class="gold" data-until="${tvMidnight()}"></h1><p class="sub">avant l'ouverture des cadeaux</p>`);
  cards.push(`<h2>🔒 Surprises à venir</h2><div class="card lock"><p>🕵️ Les révélations des missions</p><p>🏆 Le podium de la soirée</p><p>✨ Le Wrapped après les cadeaux</p></div>`);
  if(tvBoard().some(p => p.score)) cards.push(`<h2>🏆 Classement</h2>${tvRanking().split('<div class="row">').slice(0, 5).map(x => x && `<div class="row">${x}`).join("")}`);
  const on = tvBoard().filter(p => p.online);
  cards.push(`<h2>📱 Téléphones prêts</h2><p class="sub">${on.length} sur ${tvBoard().length}</p>${on.map(p => `<span class="pill">${tvAv((p.members || [])[0], p.label)} ${tvEsc(p.label)}</span>`).join("")}`);
  if(tvR && tvR.missions_done != null) cards.push(`<h2>🕵️ Missions secrètes</h2><h1>${tvR.missions_done} accomplie${tvR.missions_done > 1 ? "s" : ""}</h1><p class="sub">${tvR.guesses} soupçon${tvR.guesses > 1 ? "s" : ""} dans les carnets</p>`);
  const i = repas ? 0 : Math.floor(tvNow() / 15000) % cards.length;
  if(repas) return `<div class="center"><div style="font-size:150px">🕯️</div><h1>Bon appétit !</h1><p class="sub gold" style="font-size:80px" data-clock="1"></p><p class="sub">Les cadeaux dans <span class="gold" data-until="${tvMidnight()}"></span></p>${tvR && tvR.missions_done != null ? `<p class="sub dim">🕵️ ${tvR.missions_done} mission${tvR.missions_done > 1 ? "s" : ""} accomplie${tvR.missions_done > 1 ? "s" : ""}</p>` : ""}</div>`;
  return `<div style="height:100%">${cards[i]}</div><div id="join" class="dim">noel.dorianlab.fr</div>`;
}
function tvGame(g, st){
  const k = g.kind, people = tvBoard().flatMap(p => (p.members || []).map((id, i) => ({id, name: (p.names || [])[i] || p.label})));
  const nameOf = id => (people.find(p => p.id === id) || {}).name || "?";
  if(k === "blind"){
    const ch = g.payload.choices || [], s = g.solution || {};
    if(g.step === "main") return `<h2>🎵 Blind test</h2><div class="eq">${Array.from({length:12}, (_, i) => `<i style="animation-delay:-${(i * .13).toFixed(2)}s"></i>`).join("")}</div>${tvCd(g)}<div class="grid2" style="margin-top:20px">${ch.map(c => `<div class="choice">${tvEsc(c)}</div>`).join("")}</div>`;
    if(g.step === "answer") return `<h2>🎵 C'était…</h2><div class="eq">${Array.from({length:12}, (_, i) => `<i style="animation-delay:-${(i * .13).toFixed(2)}s"></i>`).join("")}</div><div class="grid2">${ch.map((c, i) => `<div class="choice ${i === s.correct ? "ok" : "no"}">${tvEsc(c)}</div>`).join("")}</div>`;
    if(g.step === "bonus") return `<div class="center"><div style="font-size:160px">🎂</div><h1>Quelqu'un est né l'année de sortie de cette chanson…</h1><p class="sub">Qui ?</p>${tvCd(g)}</div>`;
    const nm = (s.born || []).map(nameOf);
    return `<div class="center"><div style="font-size:150px">🎂</div><h1>${tvEsc(nm.join(" et ") || "Personne")}</h1>${nm.length > 1 ? `<p class="sub gold">😮 Ils sont deux !</p>` : ""}<p class="sub">${s.year ? "Sortie en " + tvEsc(s.year) : ""}</p></div>`;
  }
  if(k === "demi"){
    const i = /^p\d$/.test(g.step) ? +g.step.slice(1) : 8, s = g.solution || {}, PTS = [10, 8, 6, 5, 4, 3, 2, 1];
    if(i === 8 || g.step === "answer") return `<div class="center">${s.found_step === "p0" ? `<h1 class="gold" style="font-size:150px">🤯 IMPOSSIBLE !</h1>` : ""}<h2>⏱️ C'était…</h2><h1>${tvEsc(s.title)}</h1><p class="sub">${tvEsc(s.artist)}</p>${(s.finders || []).length ? `<p class="sub gold">Trouvé par ${(s.finders || []).map(tvEsc).join(", ")}${s.found_step ? " à " + String(PAL[+s.found_step.slice(1)]).replace(".", ",") + " s" : ""}</p>` : `<p class="sub dim">Personne n'a trouvé</p>`}</div>`;
    return `<div class="center"><h2>⏱️ Une demi-seconde</h2><h1>${PAL[i]} s</h1><div class="dots">${PAL.map((_, j) => `<i class="${j < i ? "on" : j === i ? "cur" : ""}"></i>`).join("")}</div><p class="sub">${PTS[i]} points ${g.closed ? "· réponses fermées" : ""}</p>${tvCd(g)}</div>`;
  }
  if(k === "stars"){
    const p = g.payload, s = g.solution;
    return `<h2>🌟 Cette star est née le même jour que…</h2><h1>${tvEsc(p.name)}</h1>${(p.clues || []).map(c => `<p class="sub">• ${tvEsc(c)}</p>`).join("")}${p.show_date && p.date_fr ? `<p class="gold">${tvEsc(p.date_fr)}</p>` : ""}${tvCd(g)}${s ? `<h2>Réponse</h2>${(s.members || []).map(id => `<span class="pill">${tvAv(id, nameOf(id))} ${tvEsc(nameOf(id))}</span>`).join("")}` : ""}<p class="gold">Points doublés</p>`;
  }
  if(k === "qdlf"){
    const res = g.results, tot = res ? Object.values(res).reduce((a, b) => a + b, 0) || 1 : 1;
    return `<h2>🤔 Qui dans la famille… ?</h2><h1>${tvEsc(g.payload.text)}</h1>${tvCd(g)}${res ? Object.entries(res).sort((a, b) => b[1] - a[1]).map(([id, n]) => `<div class="row">${tvAv(+id, nameOf(+id))}<span class="nm">${tvEsc(nameOf(+id))}</span><div style="flex:1"><div class="bar sm" data-w="${Math.round(n / tot * 100)}"></div></div><span class="pts">${n}</span></div>`).join("") : ""}`;
  }
  if(k === "picto"){
    return `<div style="display:flex;gap:50px"><div><canvas id="cv" width="1280" height="960"></canvas></div><div style="flex:1"><h2>🖍️ Pictionary</h2><p class="sub">${tvEsc(g.drawer_label || "")} dessine</p>${tvCd(g)}${g.solution ? `<h1 class="gold">${tvEsc(g.solution.word)}</h1>` : `<p class="sub dim">Écrivez ce que vous voyez sur votre téléphone</p>`}</div></div>`;
  }
  return "";
}
function tvReveal(st){
  const rv = st.reveal; if(!rv) return `<div class="center"><h1>🕵️ Les révélations</h1></div>`;
  const dets = (rv.detectives || []).map(id => { const p = tvBoard().find(b => b.player === id) || {}; return `<span class="pill">${tvAv((p.members || [])[0], p.label)} ${tvEsc(p.label)}</span>`; }).join("");
  return `<h2>🕵️ ${tvEsc(rv.label || "")}</h2><h1 style="font-size:84px">« ${tvEsc(rv.mission || "")} »</h1>
    ${rv.stage !== "mission" ? `<h1 class="${rv.done ? "gold" : "dim"}">${rv.done ? "✅ Mission accomplie !" : "❌ Pas accomplie"}</h1>${rv.note ? `<p class="sub">« ${tvEsc(rv.note)} »</p>` : ""}` : ""}
    ${rv.stage === "detectives" ? (dets ? `<h2>Démasqué par</h2>${dets}` : `<h1 class="gold">🕵️ Personne ! +15</h1>`) : ""}`;
}
function tvPodium(st){
  const b = tvBoard().slice(0, 3), medal = ["🥇", "🥈", "🥉"], T = st.titles || [], ti = id => T.find(x => x.player === id), rest = tvBoard().slice(3);
  const tt = p => { const x = ti(p.player); return x ? `<p class="sub gold" style="font-size:36px;margin:4px 0 0">${tvEsc(x.emoji)} ${tvEsc(x.title)}</p>` : ""; };
  return `<div style="height:100%"><h1 style="text-align:center;margin-bottom:10px">👑 Le podium</h1><div style="display:flex;gap:50px;align-items:flex-end;justify-content:center">${[1, 0, 2].filter(i => b[i]).map(i => { const p = b[i]; return `<div class="card" style="text-align:center;min-width:430px;min-height:${400 - i * 40}px;padding:24px 20px">${medal[i]}<br>${tvAv((p.members || [])[0], p.label, 130)}<h1 style="font-size:58px;margin:10px 0 0">${tvEsc(p.label)}</h1><p class="gold" style="font-size:60px;margin:0">${p.score}</p>${tt(p)}</div>`; }).join("")}</div><div style="display:flex;flex-wrap:wrap;gap:8px 30px;justify-content:center;margin-top:44px;font-size:34px">${rest.map(p => `<span>${tvAv((p.members || [])[0], p.label, 56)} ${tvEsc(p.label)} · ${tvEsc((ti(p.player) || {}).emoji || "")} ${tvEsc((ti(p.player) || {}).title || "")}</span>`).join("")}</div></div>`;
}

// ---- Wrapped : scènes d'après noel_wrapped (administrateur), une par « Suivant » de la télécommande ----
let tvW = null, tvWAsk = false;
async function tvWrappedLoad(){
  if(tvW || tvWAsk || !tvR || !tvR.group) return; tvWAsk = true;
  try{ const r = await tvApi("noel_wrapped", {p_group: tvR.group}); tvW = r.wrapped || {error: r.error || "?"}; }catch(e){ tvWAsk = false; return; }
  tvLast = null; tvDraw();
}
function tvWScenes(w){
  const S = [], c = (e, h, sub) => `<div class="center"><div style="font-size:150px">${e}</div><h1>${h}</h1>${sub ? `<p class="sub">${sub}</p>` : ""}</div>`;
  const big = (n, l) => `<div style="text-align:center"><div class="gold" style="font-size:150px;font-weight:800">${tvEsc(n)}</div><p class="sub">${tvEsc(l)}</p></div>`;
  S.push(c("✨", "Le Wrapped de la famille", "Novembre à Noël, en quelques chiffres"));
  const r = w.rewind || {};
  S.push(`<div class="center"><h1>⏪ On rembobine</h1><div style="display:flex;gap:90px;margin-top:30px">${big(r.ideas || 0, "idées ajoutées")}${big(r.photos || 0, "photos")}${big(r.stickers || 0, "stickers posés")}${big(r.reactions || 0, "réactions")}</div></div>`);
  if(r.first) S.push(c("🥇", "La toute première idée", `${tvEsc(r.first.name)} : « ${tvEsc(r.first.title)} »`));
  if(r.word) S.push(c("🔤", `Le mot le plus tapé : « ${tvEsc(r.word.word)} »`, `${r.word.n} fois dans les idées`));
  if(r.prolific) S.push(c("✍️", "Le plus d'idées", `${tvEsc(r.prolific.name)} · ${r.prolific.n} idées`));
  if(r.priciest) S.push(c("💎", "L'idée la plus chère", `${tvEsc(r.priciest.name)} : « ${tvEsc(r.priciest.title)} » · ${Math.round(r.priciest.price)} €`));
  if(r.cheapest) S.push(c("🪙", "La plus petite", `${tvEsc(r.cheapest.name)} : « ${tvEsc(r.cheapest.title)} » · ${Math.round(r.cheapest.price)} €`));
  const u = w.usage || {};
  if(u.hours && u.hours.some(x => x)){ const mx = Math.max(...u.hours, 1);
    S.push(`<div class="center"><h1>🕐 Quand on s'est connectés</h1><div style="display:flex;align-items:flex-end;gap:10px;height:360px;margin-top:20px">${u.hours.map((n, h) => `<div style="text-align:center;font-size:24px"><div style="background:var(--gold,#e8c36a);width:46px;height:${Math.max(4, Math.round(n / mx * 300))}px;border-radius:8px 8px 0 0"></div>${h}h</div>`).join("")}</div>${u.from ? `<p class="sub dim">Depuis le ${new Date(u.from).toLocaleDateString("fr-FR", {day: "numeric", month: "long"})}</p>` : ""}</div>`); }
  if(u.owl) S.push(c("🦉", "L'oiseau de nuit", `${tvEsc(u.owl.name)} s'est connecté à ${tvEsc(u.owl.at)}`));
  if(u.lark) S.push(c("🐓", "Le lève-tôt", `${tvEsc(u.lark.name)} à ${tvEsc(u.lark.at)}`));
  if(u.marathon) S.push(c("🏃", "Le marathon", `${tvEsc(u.marathon.name)} · ${u.marathon.minutes} minutes sur le site`));
  const h = w.habits || {};
  if(h.undecided) S.push(c("🤔", "L'indécis", `${tvEsc(h.undecided.name)} a changé ses idées ${h.undecided.n} fois`));
  if(h.cleaner) S.push(c("🧹", "Le grand ménage", `${tvEsc(h.cleaner.name)} · ${h.cleaner.n} idées rangées`));
  const a = w.artists || {};
  if(a.decorated) S.push(c("🎨", "La liste la plus décorée", tvEsc(a.decorated.name)));
  if(a.sticker) S.push(c(tvEsc(a.sticker.emoji), "Le sticker préféré", `posé ${a.sticker.n} fois`));
  if(a.reaction) S.push(c(tvEsc(a.reaction.emoji), "La réaction reine", `${a.reaction.n} fois`));
  if((a.music || []).length) S.push(c("🎵", "Les listes qui ont leur musique", a.music.map(m => tvEsc(m.name)).join(", ")));
  (w.jukebox || []).forEach(j => S.push(c("🎂", `Né${(j.born || []).length > 1 ? "s" : ""} en ${j.year}`, `${(j.born || []).map(tvEsc).join(" et ")} · ${tvEsc(j.title)}, ${tvEsc(j.artist)}`)));
  const s = w.soiree;
  if(s){ if(s.champion) S.push(c("👑", "Champion de la soirée", tvEsc(s.champion)));
    (s.qdlf || []).forEach(q => S.push(c("🙋", tvEsc(q.text), `${tvEsc(q.name)} · ${q.n} vote${q.n > 1 ? "s" : ""}`)));
    if(s.zero1) S.push(c("🤯", "Le 0,1 s", `${tvEsc(s.zero1.who)} a trouvé « ${tvEsc(s.zero1.title)} »`)); }
  const b = w.backstage;
  if(b){   // coulisses : présentes seulement si les listes sont ouvertes (la base décide). Des nombres, jamais d'euros.
    S.push(c("🎬", "Les coulisses", "Maintenant que tout est ouvert…"));
    if((b.race || []).length){ const mx = Math.max(...b.race.map(x => x.total), 1);
      S.push(`<div class="center"><h1>🏁 La course des listes</h1><div style="width:1300px">${b.race.slice(0, 8).map(x => `<div style="display:flex;align-items:center;gap:20px;margin:8px 0;font-size:36px"><span style="width:240px">${tvEsc(x.name)}</span><div style="background:var(--gold,#e8c36a);height:36px;border-radius:18px;width:${Math.round(x.total / mx * 900)}px"></div><b>${x.total}</b></div>`).join("")}</div></div>`); }
    if(b.first) S.push(c("⚡", "Le premier cadeau pris", `« ${tvEsc(b.first.title)} » sur la liste de ${tvEsc(b.first.list)} par ${tvEsc(b.first.by)}`));
    if(b.fastest && b.fastest.seconds != null) S.push(c("🚀", "Le plus rapide", `« ${tvEsc(b.fastest.title)} » : pris ${b.fastest.seconds < 120 ? b.fastest.seconds + " secondes" : Math.round(b.fastest.seconds / 60) + " minutes"} après l'ajout`));
    if(b.latest) S.push(c("🌙", "Le plus tardif", `« ${tvEsc(b.latest.title)} » pris à ${tvEsc(b.latest.at)}`));
    if(b.shared) S.push(c("🤝", "Les cadeaux à plusieurs", `${b.shared} cadeau${b.shared > 1 ? "x" : ""}`)); }
  S.push(c("🎄", "Joyeux Noël !", "Chacun reçoit sa carte sur son téléphone 📱"));
  return S;
}
function tvWrapped(st){
  tvWrappedLoad();
  if(!tvW) return `<div class="center"><div style="font-size:160px">✨</div><h1>Le Wrapped</h1><p class="sub dim">Je prépare…</p></div>`;
  if(tvW.error) return `<div class="center"><div style="font-size:120px">✨</div><h1>Le Wrapped</h1><p class="sub dim">Indisponible (${tvEsc(tvW.error)})</p></div>`;
  const S = tvWScenes(tvW), i = Math.min(Math.max(0, +st.wrapped_scene || 0), S.length - 1);
  return `<div style="height:100%;display:flex;align-items:center;justify-content:center">${S[i]}</div><p class="dim" style="position:absolute;bottom:20px;right:40px;font-size:24px">${i + 1} / ${S.length}</p>`;
}
function tvViewHtml(){
  if(!tvR || tvR.phase === "off" || !tvR.state) return `<div class="center"><div style="font-size:160px">🎄</div><h1>La soirée va commencer</h1><p class="sub dim">En attente de Dorian…</p></div>`;
  const st = tvR.state, g = st.game;
  if(st.screen === "game" && g) return tvGame(g, st);
  switch(st.screen){
    case "repas": return tvAntenne(st, true);
    case "transition": { const n = (st.program || []).find(p => !p.done && !p.skipped); return `<div class="center"><div style="font-size:150px">📱</div><h1>${tvEsc(n ? n.title : "Prochaine épreuve")}</h1><p class="sub">Préparez vos téléphones !</p></div>`; }
    case "classement": return `<h1>🏆 Classement</h1>${tvRanking()}`;
    case "reveal": return tvReveal(st);
    case "podium": return tvPodium(st);
    case "wrapped": return tvWrapped(st);
    default: return tvAntenne(st, false);
  }
}
function tvDraw(){
  const st = tvR && tvR.state, g = st && st.game;
  const key = !tvR ? "x" : [tvR.phase, st && st.screen, g && g.item, g && g.step, g && g.closed, st && st.reveal && st.reveal.player + st.reveal.stage, tvBoard().map(p => p.score).join(","),
    st && st.screen === "antenne" ? Math.floor(tvNow() / 15000) : "", (st && st.program || []).map(p => +p.done + "" + +p.skipped).join(""), g && g.solution ? 1 : 0, g && g.results ? JSON.stringify(g.results) : "", st && st.titles ? st.titles.length : "", st && st.wrapped_scene, tvW ? 1 : 0].join("|");
  $("stage").className = st && st.screen === "repas" ? "repas" : "";
  if(key !== tvKey){
    tvKey = key; $("view").innerHTML = tvViewHtml();
    requestAnimationFrame(() => requestAnimationFrame(() => { document.querySelectorAll("[data-w]").forEach(b => b.style.width = b.dataset.w + "%"); }));
    if(st && st.screen === "classement"){ setTimeout(() => { tvBoard().forEach(p => tvPrev[p.player] = p.score); }, 1800); }
    if(g && g.kind === "picto"){ tvStrokes = []; tvSeq = 0; tvStrokeItem = g.item; }
  }
  tvTick();
  if(g && g.kind === "picto" && st.screen === "game") tvFetchStrokes(g.item);
}
function tvTick(){
  document.querySelectorAll("[data-cd]").forEach(e => { e.textContent = Math.max(0, Math.ceil((Date.parse(e.dataset.cd) - tvNow()) / 1000)); });
  document.querySelectorAll("[data-until]").forEach(e => { e.textContent = tvHMS(+e.dataset.until - Date.now()); });
  document.querySelectorAll("[data-clock]").forEach(e => { e.textContent = new Date().toLocaleTimeString("fr-FR", {hour: "2-digit", minute: "2-digit"}); });
}
setInterval(tvTick, 250);

/* ---------- Pictionary en direct : traits normalisés 0..1 envoyés par le téléphone du dessinateur ---------- */
let tvFetching = false;
async function tvFetchStrokes(item){
  if(tvFetching) return; tvFetching = true;
  try{
    const r = await tvApi("noel_soiree_strokes", {p_item: item, p_after: tvSeq});
    if(r.ok && item === tvStrokeItem) for(const k of r.strokes){ tvSeq = Math.max(tvSeq, k.seq);
      if(k.undo) tvStrokes.pop(); else if(k.data.clear) tvStrokes = [];
      else { let s = tvStrokes.find(x => x.id === k.data.id); if(!s){ s = {id: k.data.id, c: k.data.c, w: k.data.w, pts: []}; tvStrokes.push(s); } s.pts.push(...(k.data.pts || [])); } }
    const c = $("cv"); if(c){ const x = c.getContext("2d"); x.lineCap = x.lineJoin = "round"; x.clearRect(0, 0, c.width, c.height);
      for(const s of tvStrokes){ x.strokeStyle = s.c; x.lineWidth = s.w * 3; x.beginPath(); s.pts.forEach((p, i) => i ? x.lineTo(p[0] * c.width, p[1] * c.height) : x.moveTo(p[0] * c.width, p[1] * c.height)); if(s.pts.length === 1) x.lineTo(s.pts[0][0] * c.width + .1, s.pts[0][1] * c.height); x.stroke(); } }
  }catch(e){} finally{ tvFetching = false; }
}

/* ---------- Connexion, préparation audio, démarrage ---------- */
function tvLogin(msg){
  tvRun = false;
  $("prep").style.display = "block";
  $("prep").innerHTML = `<h1>📺 Télé de la soirée</h1><div class="login"><p>${tvEsc(msg || "Connecte-toi avec le compte de Dorian (administrateur).")}</p><input id="lg" placeholder="Identifiant" autocomplete="username"><br><input id="pn" type="password" inputmode="numeric" maxlength="4" placeholder="Code à 4 chiffres" autocomplete="current-password"><br><button id="go">Se connecter</button><p id="le" class="miss"></p></div>`;
  $("go").onclick = async () => { try{ const d = await tvPost("noel_login", {p_login: $("lg").value, p_pin: $("pn").value}); if(!d.token) throw new Error(); tvToken = d.token; try{ localStorage.setItem("session", tvToken); }catch(e){} tvPrep(); }catch(e){ $("le").textContent = "Identifiant ou code incorrect."; } };
}
async function tvPrep(){
  tvRun = false;
  let adm; try{ adm = await tvApi("noel_soiree_admin_view"); }catch(e){ return tvLogin("Le site ne répond pas. Réessaie."); }
  if(adm.error){ return tvLogin(adm.error === "denied" ? "Ce compte n'est pas administrateur." : "Reconnecte-toi."); }
  tvAdm = adm;
  try{ const f = await tvApi("noel_faces"); tvFaces = f.faces || {}; }catch(e){}
  const have = new Set(await tvFiles().catch(() => []));
  const need = [...new Set([...(adm.items || []).map(i => i.secret && i.secret.file).filter(Boolean), ...((adm.state && adm.state.ambiance) || [])])];
  const missing = need.filter(n => !have.has(n));
  $("prep").style.display = "block";
  $("prep").innerHTML = `<h1>📺 Télé de la soirée</h1>
    <p>Joueurs : <b>${(adm.players || []).length}</b> · éléments : <b>${(adm.items || []).length}</b> · phase : <b>${tvEsc(adm.phase || "—")}</b></p>
    <h2>🎵 Morceaux</h2><p>${need.length - missing.length} sur ${need.length} trouvés dans ce navigateur.</p>
    ${missing.length ? `<p class="miss">Manquants : ${tvEsc(missing.join(", "))}</p>` : ""}
    <label class="btn" style="display:inline-block">📁 Choisir le dossier des morceaux<input id="dir" type="file" webkitdirectory multiple hidden></label>
    <br><button id="start">🔊 Tester le son et démarrer la soirée</button>
    <p class="dim" style="font-size:28px">Les morceaux restent dans ce navigateur : rien n'est envoyé au serveur.</p>`;
  $("dir").onchange = async e => { let n = 0; for(const f of e.target.files){ if(!/\.(mp3|m4a|wav|ogg|aac|flac|opus)$/i.test(f.name)) continue; await tvIdb("readwrite", s => s.put(f, f.name)); n++; } tvPrep(); };
  $("start").onclick = () => { tvAudioInit(); AU.ctx.resume().then(() => { const o = AU.ctx.createOscillator(), g = AU.ctx.createGain(); o.frequency.value = 880; g.gain.value = .15; o.connect(g); g.connect(AU.ctx.destination); o.start(); o.stop(AU.ctx.currentTime + .18); }); $("prep").style.display = "none"; tvRun = true; tvV = null; tvPoll(); };
  if(missing.length) tvWarn("Morceaux manquants : " + missing.length);
}
document.addEventListener("visibilitychange", () => { if(!document.hidden && tvRun){ tvV = null; } });
if(tvToken) tvPrep(); else tvLogin();
