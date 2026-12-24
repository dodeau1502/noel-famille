// Télé de la soirée : « Les paroles ». La chanson joue avec ses paroles, la voix disparaît sur une phrase, puis revient ; à la révélation, elle la chante et les mots se remplissent.
// tvKaraoke et tvKarPlan servent aussi à la page de préparation (design/essai/paroles.html). Aucune parole n'est écrite ici : elles viennent du fichier importé.

/* ---------- Enlever la voix en direct (rien n'est enregistré) : la voix est au milieu du son, on ne garde que ce qui diffère entre gauche et droite, plus les graves ---------- */
function tvKaraoke(ctx, b, s, out, mode, cut){
  const dry = ctx.createGain(), wet = ctx.createGain(); s.connect(dry); dry.connect(out); wet.connect(out); wet.gain.value = 0;
  const lp = f => { const a = ctx.createBiquadFilter(), z = ctx.createBiquadFilter(); a.type = z.type = "lowpass"; a.frequency.value = z.frequency.value = f; s.connect(a); a.connect(z); return z; };
  let full = 0, side = 0;
  if(b.numberOfChannels > 1){ const L = b.getChannelData(0), R = b.getChannelData(1), e = Math.min(L.length, Math.round(cut[1] * b.sampleRate)); for(let i = Math.round(cut[0] * b.sampleRate); i < e; i += 5){ full += (L[i] * L[i] + R[i] * R[i]) / 2; const d = (L[i] - R[i]) / 2; side += d * d; } }
  const rel = full ? Math.sqrt(side / full) : 0; if(mode === "sans" && rel < .1) mode = "etouffe";   // vieil enregistrement presque mono : gauche moins droite ne laisse rien
  if(mode === "sans"){
    const sp = ctx.createChannelSplitter(2), l = ctx.createGain(), r = ctx.createGain(), hp = ctx.createBiquadFilter(), up = ctx.createGain();
    l.gain.value = .5; r.gain.value = -.5; hp.type = "highpass"; hp.frequency.value = 130; up.gain.value = Math.max(1, Math.min(4, .75 / rel));
    s.connect(sp); sp.connect(l, 0); sp.connect(r, 1); l.connect(hp); r.connect(hp); hp.connect(up); up.connect(wet); lp(140).connect(wet);
  }else if(mode === "etouffe"){ const up = ctx.createGain(); up.gain.value = 1.7; lp(230).connect(up); up.connect(wet); }
  return {dry, wet, mode};
}
// La voix coupée entre cut[0] et cut[1], à chaque tour de la boucle start → end
function tvKarPlan(K, t0, m){
  const lap = m.end - m.start, D = K.dry.gain, W = K.wet.gain; D.setValueAtTime(1, t0); W.setValueAtTime(0, t0);
  for(let k = 0; k < 30; k++){ const a = Math.max(t0 + .001, t0 + k * lap + m.cut[0] - m.start), z = Math.max(a + .1, t0 + k * lap + m.cut[1] - m.start - .05);
    D.setValueAtTime(1, a); D.linearRampToValueAtTime(0, a + .04); D.setValueAtTime(0, z); D.linearRampToValueAtTime(1, z + .05);
    W.setValueAtTime(0, a); W.linearRampToValueAtTime(1, a + .04); W.setValueAtTime(1, z); W.linearRampToValueAtTime(0, z + .05); }
}

/* ---------- Lecture ---------- */
let TVP = null;   // où en est la chanson : {k, from, start, end, t0, now()}
const tvParKey = g => g.item + ":" + g.step + ":" + (g.replay_at || "");
async function tvParPlay(g, m){
  tvStop(.02); tvAmbience(false); const me = tvPlay.n = (tvPlay.n || 0) + 1, main = g.step === "main", from = main ? m.start : m.from, k = tvParKey(g); if(TVP && TVP.k !== k) TVP = null;
  try{
    const b = await tvBuf(m.file); if(me !== tvPlay.n) return;
    const s = AU.ctx.createBufferSource(), v = AU.ctx.createGain(), t = AU.ctx.currentTime + .06, end = Math.min(m.end, b.duration), lv = tvLevel(b);
    s.buffer = b; s.loop = true; s.loopStart = m.start; s.loopEnd = end; v.connect(AU.master); v.gain.setValueAtTime(0, t); v.gain.linearRampToValueAtTime(lv, t + (main ? .25 : .08));
    if(main) tvKarPlan(tvKaraoke(AU.ctx, b, s, v, m.mode, m.cut), t, {...m, end}); else s.connect(v);
    s.start(t, from); AU.cur = {s, g: v, m: v}; TVP = {k, from, start: m.start, end, t0: t, now: () => AU.ctx.currentTime - (AU.ctx.outputLatency || 0)};
  }catch(e){ if(me === tvPlay.n) tvWarn("Cette chanson ne se charge pas : vérifie Internet, ou passe à la suivante."); }   // l'écran, lui, continue (tvParFrame)
}

/* ---------- Écran ---------- */
const tvParWords = t => String(t || "").trim().split(/\s+/).reduce((R, w) => { if(!/[\p{L}\p{N}]/u.test(w) && R.length) R[R.length - 1] += "\u00a0" + w; else R.push(w); return R; }, []);   // « ! » reste avec son mot
function tvParoles(g){
  const m = g.media || {lines: [], hide: 0}, p = g.payload, s = g.solution, B = tvBoard(), ans = g.step !== "main", L = m.lines || [], W = ans ? tvParWords(s && s.text) : Array.from({length: p.n}, () => "");
  const long = Math.max(16, ans ? W.join("").length + W.length * 1.5 : p.n * 5.2, ...L.map(l => String(l.text || "").length)), fs = Math.round(Math.min(88, 1560 / (long * .47), (L.length > 6 ? 460 : 500) / Math.max(3, L.length) / 1.36));
  const hole = `<span class="ws">${W.map((w, i) => `<u data-pw="${i}"${ans ? "" : ` style="width:${(1.5 + (i * 7 % 5) * .22).toFixed(2)}em"`}>${ans ? `<s>${tvEsc(w)}</s>` : ""}</u>`).join("")}</span>`;
  const R = (s && s.rows) || [], pts = g.pts || {}, art = s && /^https:\/\//.test(s.art || "") ? s.art : "";
  return `${tvCd(g)}<div class="ask par${ans ? " ans" : ""}${L.length > 6 ? " lots" : ""}"><div class="ph">${art ? `<span class="pc0" style="background-image:url('${tvEsc(art)}')"></span>` : ""}<span class="tag pop">${tvEsc(p.title)}</span>${p.artist ? `<span class="tag" style="--r:1.5deg">${tvEsc(p.artist)}</span>` : ""}<span class="tag" data-aleft hidden></span></div>
    <div class="pn lyr in" style="--r:-.6deg;font-size:${fs}px">${L.map((l, i) => `<p data-pl="${l.t}"${i === m.hide ? ' class="hole"' : ""}>${i === m.hide ? hole : tvEsc(l.text)}</p>`).join("")}<span class="toi">À toi !</span></div>
    ${ans ? `<div class="prs">${R.length ? R.map((r, i) => { const q = tvQP(r.player); return `<div class="pr${r.n >= p.n ? " all" : ""}" style="--d:${(i * .09).toFixed(2)}s">${tvAv((q.members || [])[0], q.label)}<span><b>${tvEsc(q.label)}</b><small>${r.n >= p.n ? "Tout juste !" : `${r.n} mot${r.n > 1 ? "s" : ""} sur ${p.n}`}</small></span>${pts[r.player] ? `<em>+${tvEsc(pts[r.player])}</em>` : ""}</div>`; }).join("") : `<span class="tag pop" style="font-size:56px">Personne n'a répondu</span>`}</div>`
      : `<div class="aw lots">${B.map(q => `<div class="ap" data-ap="${q.player}">${tvAv((q.members || [])[0], q.label)}<i>✓</i><b>${tvEsc(q.label)}</b></div>`).join("")}</div>`}</div>`;
}
let tvParSeen = {k: "", at: 0}, tvParFin = "";
function tvParFrame(){
  requestAnimationFrame(tvParFrame);
  const st = tvR && tvR.state, g = st && st.screen === "game" && st.game; if(!g || g.kind !== "paroles" || !g.media){ if(TVP) TVP = null; return; }
  const R = document.querySelector(".scn:not(.ghost) .par"); if(!R) return; const k = tvParKey(g), m = g.media, ans = g.step !== "main"; if(R.classList.contains("ans") !== ans) return;
  if(tvParSeen.k !== k) tvParSeen = {k, at: performance.now()};
  if((!TVP || TVP.k !== k) && performance.now() - tvParSeen.at > 6000){ const t0 = performance.now() / 1000; TVP = {k, from: ans ? m.from : m.start, start: m.start, end: m.end, t0, now: () => performance.now() / 1000}; }   // pas de son : les paroles avancent quand même
  const on = TVP && TVP.k === k, el = on ? Math.max(0, TVP.now() - TVP.t0) : 0, raw = on ? TVP.from + el : -1, lap = on && raw >= TVP.end, pos = lap ? TVP.start + (raw - TVP.start) % (TVP.end - TVP.start) : raw;
  const P = [...R.querySelectorAll("[data-pl]")], T = P.map(e => +e.dataset.pl), cur = T.filter(t => t <= pos + .08).length - 1;
  P.forEach((e, i) => { const c = i === cur ? "now" : i < cur ? "past" : ""; if((e.dataset.s || "") !== c){ e.dataset.s = c; e.classList.toggle("now", c === "now"); e.classList.toggle("past", c === "past"); } });
  const gap = !ans && pos >= m.cut[0] && pos < m.cut[1]; if(R.classList.contains("gap") !== gap){ R.classList.toggle("gap", gap); if(gap) tvSfx.tick(); }
  if(!ans) return;
  const fin = tvParFin === k || lap || raw >= m.cut[1], U = [...R.querySelectorAll("[data-pw]")], N = U.map(u => u.textContent.length + 1), tot = N.reduce((a, b) => a + b, 0) || 1; let at = 0;
  U.forEach((u, i) => { const t = m.cut[0] + (m.cut[1] - m.cut[0]) * .9 * at / tot; at += N[i]; if((fin || raw >= t) && !u.classList.contains("on")) u.classList.add("on"); });
  if(fin && !R.classList.contains("fin")){ R.classList.add("fin"); if(tvParFin !== k){ tvParFin = k; const all = ((g.solution || {}).rows || []).filter(r => r.n >= g.payload.n).length; if(all){ tvSfx.tada(); tvFx.confetti(60 + 30 * Math.min(5, all)); } else tvSfx.stamp(); } }
}
