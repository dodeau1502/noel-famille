// Télé de la soirée : « Le plus proche » (un nombre) et « Tous pareil » (dire comme les autres). Partage les fonctions de tv.js (tvAv, tvBoard, tvSfx, tvFx…).
const tvNum = (n, year) => year ? String(Math.round(n)) : Number(n).toLocaleString("fr-FR", {maximumFractionDigits: 2});
const tvQP = id => tvBoard().find(p => p.player === id) || {label: "?", members: []};
const tvQSize = (t, big = 116) => t.length > 74 ? big * .62 : t.length > 52 ? big * .74 : t.length > 34 ? big * .87 : big;

// La question : en énorme, et chaque joueur qui a répondu s'allume (sans un mot de ce qu'il a écrit)
function tvAsk(g){
  const B = tvBoard(), pr = g.kind === "proche";
  return `${tvCd(g)}<div class="ask"><span class="tag pop in" style="--d:.5s">${pr ? "Le plus proche gagne" : "Dis comme les autres !"}</span><div class="pn q in" style="--r:-1deg;font-size:${tvQSize(g.payload.text, 132)}px">${tvEsc(g.payload.text)}</div>
    <div class="aw${B.length > 10 ? " lots" : ""}">${B.map(p => `<div class="ap" data-ap="${p.player}">${tvAv((p.members || [])[0], p.label)}<i>✓</i><b>${tvEsc(p.label)}</b></div>`).join("")}</div><span class="tag" data-aleft hidden></span></div>`;
}
function tvAskSync(g){
  const R = document.querySelector(".scn:not(.ghost) .ask"); if(!R || g.step !== "main") return;
  const cd = document.querySelector(".scn:not(.ghost) [data-cd]"); if(cd && g.deadline_at && cd.dataset.cd !== g.deadline_at) cd.dataset.cd = g.deadline_at;
  for(const e of R.querySelectorAll("[data-ap]")){ const on = (g.in || []).includes(+e.dataset.ap); if(on === e.classList.contains("on")) continue; e.classList.toggle("on", on); if(on) tvSfx.tick(); }
  const l = R.querySelector("[data-aleft]"), t = g.closed ? "Réponses fermées" : (g.in || []).length && g.left > 0 ? (g.left > 1 ? `Encore ${g.left} réponses` : "Encore une réponse") : ""; if(l.textContent !== t) l.textContent = t; l.hidden = !t;
}

/* ---------- Le plus proche : les réponses rangées sur une ligne, le curseur avance et le nombre grimpe jusqu'à la vraie valeur ---------- */
const TVQ_W = 1740;
function tvProcheGeo(s){   // cartes à intervalles égaux, du plus petit au plus grand : lisible même si quelqu'un répond un milliard
  const R = s.rows || [], n = R.length, A = +s.answer, X = R.map((r, i) => (i + .5) * TVQ_W / Math.max(1, n)), V = R.map(r => +r.n);
  const eq = V.map((v, i) => v === A ? i : -1).filter(i => i >= 0), below = V.filter(v => v < A).length, half = TVQ_W / Math.max(1, n) / 2;
  let x; if(!n) x = TVQ_W / 2; else if(eq.length) x = (X[eq[0]] + X[eq[eq.length - 1]]) / 2; else if(!below) x = X[0] - half * .62; else if(below === n) x = X[n - 1] + half * .62;
  else{ const f = (A - V[below - 1]) / (V[below] - V[below - 1]); x = X[below - 1] + (X[below] - X[below - 1]) * (.24 + .52 * f); }
  return {R, X, V, x, A};
}
const tvProcheVal = (G, x, year) => {   // le nombre affiché quand le curseur est en x
  const P = [[0, year ? Math.min(G.V.length ? G.V[0] : G.A, G.A) - 30 : 0]]; G.V.forEach((v, i) => { if(v < G.A && G.X[i] < G.x) P.push([G.X[i], v]); }); P.push([G.x, G.A]);
  for(let i = 1; i < P.length; i++) if(x <= P[i][0]) return P[i - 1][1] + (P[i][1] - P[i - 1][1]) * (x - P[i - 1][0]) / Math.max(1, P[i][0] - P[i - 1][0]); return G.A;
};
function tvProche(g){
  const s = g.solution || {}, y = g.payload.year, G = tvProcheGeo(s), n = G.R.length, two = n > 7, w = Math.min(230, Math.floor((two ? 2 : 1) * TVQ_W / Math.max(1, n)) - 14), pts = g.pts || {};
  const win = G.R.filter(r => r.rank === 1), pile = win.length && +win[0].n === G.A, txt = tvNum(G.A, y);
  return `<div class="px${two ? " two" : ""}"><div class="pn pq" style="font-size:${tvQSize(g.payload.text, 58)}px">${tvEsc(g.payload.text)}</div><div class="pnum"><span data-pnum style="font-size:${txt.length > 9 ? 190 : 240}px">${txt}</span>${g.payload.unit ? `<small>${tvEsc(g.payload.unit)}</small>` : ""}</div>
    <div class="pl" style="width:${TVQ_W}px"><div class="bar"></div><div class="bar on" style="width:${G.x}px"></div><div class="cur" style="left:${G.x}px"></div>
    ${G.R.map((r, i) => { const p = tvQP(r.player), t = tvNum(r.n, y), k = pts[r.player]; return `<div class="pc${two && i % 2 ? " pdn" : ""}${r.rank === 1 ? " win" : k ? " ok" : ""}" data-px="${G.X[i]}" style="left:${G.X[i]}px;--w:${w}px"><div class="bx">${tvAv((p.members || [])[0], p.label)}<b>${tvEsc(p.label)}</b><u style="font-size:${t.length > 13 ? 24 : t.length > 9 ? 32 : t.length > 6 ? 40 : 50}px">${t}</u>${k ? `<em>+${tvEsc(k)}</em>` : ""}</div></div>`; }).join("")}</div>
    <div class="pf">${!n ? `<span class="tag pop">Personne n'a répondu</span>` : ""}${s.fact ? `<span class="tag">${tvEsc(s.fact)}</span>` : ""}</div></div>${pile ? `<div class="slam go pile"><span>Pile !</span></div>` : ""}`;
}
let tvProcheRun = 0;
function tvProchePlay(g){
  const R = document.querySelector(".scn:not(.ghost) .px"); if(!R) return; const G = tvProcheGeo(g.solution || {}), y = g.payload.year, run = ++tvProcheRun, num = R.querySelector("[data-pnum]"), cur = R.querySelector(".cur"), on = R.querySelector(".bar.on"), C = [...R.querySelectorAll(".pc")];
  if(matchMedia("(prefers-reduced-motion:reduce)").matches) return;
  R.classList.add("run"); const ms = 2600 + 1900 * G.x / TVQ_W, t0 = performance.now() + 900; let passed = 0; num.textContent = tvNum(tvProcheVal(G, 0, y), y);
  const whole = Number.isInteger(G.A);
  const end = () => { R.classList.remove("run"); num.textContent = tvNum(G.A, y); cur.style.left = on.style.width = G.x + "px"; };
  const step = t => {
    if(run !== tvProcheRun || !R.isConnected){ end(); return; }
    const k = Math.min(1, Math.max(0, (t - t0) / ms)), e = 1 - Math.pow(1 - k, 2.2), x = G.x * e;
    cur.style.left = on.style.width = x + "px"; const v = tvProcheVal(G, x, y); num.textContent = tvNum(whole ? Math.round(v) : Math.round(v * 10) / 10, y);
    const n = C.filter(c => +c.dataset.px < x - 2).length; if(n > passed){ passed = n; tvSfx.tick(); C.forEach(c => c.classList.toggle("past", +c.dataset.px < x - 2)); }
    if(k < 1) return requestAnimationFrame(step);
    end(); R.classList.add("hit"); tvSfx.stamp(); setTimeout(() => { if(run !== tvProcheRun) return; tvSfx.tada(); const w = R.querySelector(".pc.win"); if(w){ const b = w.getBoundingClientRect(), S = $("stage").getBoundingClientRect(), z = 1920 / S.width; tvFx.confetti(90, (b.left + b.width / 2 - S.left) * z, (b.top - S.top) * z, 700, .8); } }, 350);
  };
  requestAnimationFrame(step);
}

/* ---------- Tous pareil : un groupe par ligne, du plus petit au plus grand ; ceux qui sont seuls ensemble en bas ---------- */
function tvPareil(g){
  const L = g.groups || [], T = L.filter(x => x.players.length > 1), solo = L.filter(x => x.players.length === 1), pts = g.pts || {}, lab = x => x.hide ? "🙈" : tvEsc(x.label);
  const few = !T.length || (solo.length <= 6 && T.length < 5), sr = Math.ceil(solo.length / (few ? 3 : 4)), most = Math.max(1, ...T.map(x => x.players.length)), lmax = Math.max(0, ...T.map(x => String(x.label || "").length));
  const crowd = T.length === 1 && most > 6, two = !crowd && T.length > 4 && most < 5 && lmax < 17, rows = two ? Math.ceil(T.length / 2) : T.length;   // presque tous d'accord : le groupe prend l'écran ; beaucoup de petits groupes : deux colonnes
  const h = crowd ? (solo.length > 6 ? 130 : 170) : two ? Math.min(132, Math.floor((740 - (solo.length ? 80 + sr * 76 : 0)) / rows) - 16) : Math.max(62, Math.min(few ? 176 : 140, Math.floor((1580 - Math.min(860, 90 + lmax * 44)) / most / 1.06), Math.floor((740 - (solo.length ? 80 + sr * (few ? 104 : 76) : 0)) / Math.max(1, T.length)) - 16)), last = T.length;
  const all = L.length === 1 && T.length === 1 && T[0].players.length > 2;
  return `<div class="tp"><div class="pn pq" style="font-size:${tvQSize(g.payload.text, 64)}px">${tvEsc(g.payload.text)}</div>
    <div class="tg${crowd ? " crowd" : two ? " two" : ""}" style="--h:${h}px">${T.map((x, i) => { const n = String(x.label || "").length, big = x.players.length === T[0].players.length, d = .5 + (last - 1 - i) * .55 + (solo.length ? .7 : 0), k = pts[x.players.find(p => pts[p]) || 0], reg = Math.min(...x.players.map(p => +pts[p] || 0));
      return `<div class="tr${big ? " top" : ""}" style="--d:${d.toFixed(2)}s"><span class="lb" style="font-size:${Math.round(two ? Math.min(h * .58, (560 - x.players.length * h * 1.06) / Math.max(4, n) / .56) : h * (n > 24 ? .36 : n > 15 ? .46 : .58))}px">${lab(x)}</span><span class="tn">${x.players.map((id, j) => { const p = tvQP(id); return `<span class="ta" style="--j:${j}">${tvAv((p.members || [])[0], p.label)}<b>${tvEsc(p.label)}</b></span>`; }).join("")}</span><em>+${reg || k || 0}</em></div>`; }).join("")}</div>
    ${solo.length ? `<div class="ts${few ? " few" : ""}${T.length ? "" : " all"}"><span class="tag pop">${solo.length > 1 ? (T.length ? "Tout seuls" : "Personne d'accord !") : "Tout seul"}</span><div class="sl">${solo.map((x, i) => { const p = tvQP(x.players[0]); return `<span class="s1 in" style="--d:${(.35 + i * .08).toFixed(2)}s;--r:${i % 2 ? 1 : -1}deg">${tvAv((p.members || [])[0], p.label)}<b>${lab(x)}</b></span>`; }).join("")}</div></div>` : ""}
    ${L.length ? "" : `<div><span class="tag pop" style="font-size:64px">Personne n'a répondu</span></div>`}</div>${all ? `<div class="slam go"><span style="font-size:210px;white-space:nowrap">Tous pareils !</span></div>` : ""}`;
}
function tvPareilPlay(g){
  const L = g.groups || [], T = L.filter(x => x.players.length > 1).length, solo = L.length - T; if(!T){ if(solo) tvSfx.stamp(); return; }
  const at = i => (.5 + i * .55 + (solo ? .7 : 0)) * 1000; for(let i = 0; i < T; i++) setTimeout(() => { if(document.querySelector(".scn:not(.ghost) .tp")) i === T - 1 ? tvSfx.tada() : tvSfx.ding(); }, at(i));
  setTimeout(() => { if(document.querySelector(".scn:not(.ghost) .tp")) tvFx.confetti(90); }, at(T - 1) + 150);
}
