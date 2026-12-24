/* Soirée du 24 : effets de la télé (particules, sons de scène, titres animés, transitions, icônes de jeux).
   Chargé AVANT tv.js ; n'utilise AU (audio) qu'au moment des appels. Tout nom global commence par « tvFx » ou « tvSfx ». Aucune donnée de liste ici (règle 1). */
const tvReduce = matchMedia("(prefers-reduced-motion: reduce)").matches;

/* ---------- Particules : un seul canvas, une seule boucle, active seulement quand il y a quelque chose à dessiner ---------- */
const tvFx = (() => {
  const cv = document.getElementById("fx"), cx = cv && cv.getContext("2d"), P = [], COL = ["#f2b531", "#e8412c", "#f6ecd6", "#2447d6", "#ff8fb1", "#1f9d6b", "#ff9a2e"];
  let run = false, last = 0;
  const rnd = (a, b) => a + Math.random() * (b - a);
  function loop(t){
    const dt = Math.min(.05, (t - last) / 1000 || .016); last = t;
    cx.clearRect(0, 0, 1920, 1080); cx.globalCompositeOperation = "source-over";
    for(let i = P.length - 1; i >= 0; i--){
      const p = P[i]; p.life -= dt; if(p.life <= 0 || p.y > 1160){ P.splice(i, 1); continue; }
      p.vy += p.g * dt; p.vx *= p.drag; p.vy *= p.drag; p.x += p.vx * dt; p.y += p.vy * dt; p.r += p.vr * dt;
      cx.globalAlpha = Math.max(0, Math.min(1, p.life / p.fade)); cx.fillStyle = p.c;
      cx.save(); cx.translate(p.x, p.y); cx.rotate(p.r);
      if(p.kind === "conf"){ cx.scale(1, Math.cos(p.r * 2.3)); cx.fillRect(-p.s, -p.s * .55, p.s * 2, p.s * 1.1); }
      else if(p.shape === 1){ cx.beginPath(); cx.arc(0, 0, p.s, 0, 6.283); cx.fill(); }
      else if(p.shape === 2){ cx.beginPath(); for(let k = 0; k < 8; k++){ const a = k * Math.PI / 4, r = k % 2 ? p.s * .45 : p.s * 1.5; cx.lineTo(Math.cos(a) * r, Math.sin(a) * r); } cx.fill(); }
      else cx.fillRect(-p.s, -p.s, p.s * 2, p.s * 2);
      cx.restore();
    }
    cx.globalAlpha = 1;
    if(P.length) requestAnimationFrame(loop); else { run = false; cx.clearRect(0, 0, 1920, 1080); }
  }
  const go = () => { if(!run && cx){ run = true; last = performance.now(); requestAnimationFrame(loop); } };
  let ep = 0;
  return {
    confetti(n = 150, x = 960, y = 1100, spread = 1500, power = 1){
      if(tvReduce || !cx) return;
      for(let i = 0; i < n; i++){ const a = -Math.PI / 2 + rnd(-.75, .75); const v = rnd(700, 1500) * power;
        P.push({kind: "conf", x: x + rnd(-spread / 2, spread / 2) * .3, y, vx: Math.cos(a) * v, vy: Math.sin(a) * v, g: 1250, drag: .992, r: rnd(0, 6), vr: rnd(-9, 9), s: rnd(8, 15), c: COL[(Math.random() * COL.length) | 0], life: rnd(3.2, 5), fade: .8}); }
      go();
    },
    rain(n = 120){   // confettis qui tombent du haut
      if(tvReduce || !cx) return;
      for(let i = 0; i < n; i++) P.push({kind: "conf", x: rnd(0, 1920), y: rnd(-300, -20), vx: rnd(-60, 60), vy: rnd(120, 340), g: 120, drag: .999, r: rnd(0, 6), vr: rnd(-6, 6), s: rnd(7, 13), c: COL[(Math.random() * COL.length) | 0], life: rnd(5, 8), fade: 1});
      go();
    },
    burst(x, y, n = 80, color){   // éclatement de feu d'artifice
      if(tvReduce || !cx) return;
      const base = color || COL[(Math.random() * 6) | 0];
      for(let i = 0; i < n; i++){ const a = rnd(0, 6.283), v = rnd(120, 640); P.push({kind: "spark", shape: (Math.random() * 3) | 0, x, y, vx: Math.cos(a) * v, vy: Math.sin(a) * v, g: 420, drag: .965, r: rnd(0, 6), vr: rnd(-8, 8), s: rnd(5, 11), c: Math.random() < .3 ? "#f6ecd6" : base, life: rnd(1.1, 2), fade: .6}); }
      go();
    },
    fireworks(count = 6, gap = 380){
      if(tvReduce) return;
      const me = ep; for(let i = 0; i < count; i++) setTimeout(() => { if(me !== ep) return; tvFx.burst(rnd(300, 1620), rnd(140, 520), 90); tvSfx.pop(); }, i * gap);
    },
    sparks(x, y, n = 26, color = "#f2b531"){ tvFx.burst(x, y, n, color); },
    clear(){ P.length = 0; ep++; },   // tout s'éteint, y compris les feux d'artifice pas encore partis
    // Nombre qui monte de « from » à « to » (éléments .cnt avec data-from / data-to)
    count(root){
      (root || document).querySelectorAll("[data-to]").forEach(e => {
        const a = +e.dataset.from || 0, b = +e.dataset.to || 0, dur = +e.dataset.dur || 1100, dly = +e.dataset.delay || 0;
        if(tvReduce || a === b){ e.textContent = b; return; }
        e.textContent = a; const t0 = performance.now() + dly;
        const step = now => { const k = Math.min(1, Math.max(0, (now - t0) / dur)), ease = 1 - Math.pow(1 - k, 3); e.textContent = Math.round(a + (b - a) * ease); if(k < 1) requestAnimationFrame(step); };
        requestAnimationFrame(step);
      });
    },
    // Titres : chaque mot monte dans un masque, l'un après l'autre. Seulement les éléments qui ne contiennent QUE du texte.
    words(root){
      root.querySelectorAll("h1,.kw").forEach(h => {
        if(h.children.length || h.dataset.until || h.dataset.cd || h.classList.contains("nowords")) return;
        const txt = h.textContent; if(!txt.trim()) return;
        h.setAttribute("aria-label", txt); let i = 0;
        h.innerHTML = txt.split(/\s+/).filter(Boolean).map(w => `<span class="w" aria-hidden="true"><span class="wi" style="--i:${i++}">${tvEsc(w)}</span></span>`).join(" ");
      });
    }
  };
})();

/* ---------- Sons de scène (WebAudio, calculés : rien à fournir). Passent par le volume général : « muet » les coupe. ---------- */
const tvSfx = (() => {
  let nb = null;
  const ok = () => typeof AU !== "undefined" && AU.ctx && AU.ctx.state === "running" && AU.master;
  const noiseBuf = () => { if(nb) return nb; const n = AU.ctx.sampleRate * 2, b = AU.ctx.createBuffer(1, n, AU.ctx.sampleRate), d = b.getChannelData(0); for(let i = 0; i < n; i++) d[i] = Math.random() * 2 - 1; return nb = b; };
  function tone(f, t0, dur, o = {}){
    const c = AU.ctx, s = c.createOscillator(), g = c.createGain(), fl = c.createBiquadFilter(), t = c.currentTime + t0;
    s.type = o.type || "sine"; s.frequency.setValueAtTime(f, t); if(o.to) s.frequency.exponentialRampToValueAtTime(o.to, t + dur);
    if(o.det) s.detune.value = o.det; fl.type = "lowpass"; fl.frequency.value = o.lp || 9000;
    g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(o.gain || .15, t + (o.atk || .01)); g.gain.exponentialRampToValueAtTime(.0001, t + dur);
    s.connect(fl); fl.connect(g); g.connect(AU.master); s.start(t); s.stop(t + dur + .05);
  }
  function noise(t0, dur, o = {}){
    const c = AU.ctx, s = c.createBufferSource(), g = c.createGain(), fl = c.createBiquadFilter(), t = c.currentTime + t0;
    s.buffer = noiseBuf(); fl.type = o.type || "bandpass"; fl.frequency.setValueAtTime(o.f || 1000, t); if(o.to) fl.frequency.exponentialRampToValueAtTime(o.to, t + dur); fl.Q.value = o.q || 1;
    g.gain.setValueAtTime(0, t); g.gain.linearRampToValueAtTime(o.gain || .2, t + (o.atk || .01)); g.gain.exponentialRampToValueAtTime(.0001, t + dur);
    s.connect(fl); fl.connect(g); g.connect(AU.master); s.start(t, Math.random()); s.stop(t + dur + .05);
  }
  return {
    ding(){ if(!ok()) return; tone(1318, 0, .9, {gain: .12}); tone(1760, .02, .8, {gain: .07}); },
    pop(){ if(!ok()) return; noise(0, .25, {f: 3000, to: 800, q: 2, gain: .08}); tone(180, 0, .18, {to: 60, gain: .1}); },
    whoosh(){ if(!ok()) return; noise(0, .7, {f: 300, to: 4200, q: 1.4, gain: .14, atk: .25}); },
    tick(){ if(!ok()) return; tone(1500, 0, .06, {type: "square", gain: .04}); },
    stamp(){ if(!ok()) return; tone(110, 0, .35, {to: 40, gain: .35, type: "triangle"}); noise(0, .2, {f: 900, type: "lowpass", gain: .3}); },
    drumroll(dur = 3){ if(!ok()) return; let t = 0, gap = .13; while(t < dur){ noise(t, .09, {f: 220, q: .8, gain: .06 + .16 * (t / dur)}); t += gap; gap = Math.max(.035, gap * .93); } },
    crash(){ if(!ok()) return; noise(0, 1.8, {type: "highpass", f: 5000, gain: .22}); noise(0, .5, {f: 400, type: "lowpass", gain: .3}); },
    fanfare(){
      if(!ok()) return;
      [[523, 0], [659, .17], [784, .34]].forEach(([f, t]) => { tone(f, t, .3, {type: "sawtooth", lp: 2400, gain: .1}); tone(f * 2, t, .25, {type: "square", lp: 3000, gain: .03}); });
      [523, 659, 784, 1047].forEach((f, i) => { tone(f, .55, 1.6, {type: "sawtooth", lp: 2600, gain: .09, det: i * 4}); tone(f / 2, .55, 1.6, {type: "triangle", gain: .06}); });
      tone(2093, .6, 1.4, {gain: .04}); tvSfx.crash();
    },
    tada(){ if(!ok()) return; tvSfx.crash(); [659, 784, 1047, 1319].forEach((f, i) => tone(f, i * .09, 1.2, {type: "triangle", gain: .1})); }
  };
})();

/* ---------- Icônes des jeux (SVG originaux, couleurs par variables) ---------- */
const TV_GAME = {
  blind: {lines: ["BLIND", "TEST"], size: 330, rule: "Écoute, puis écris le titre et l'artiste."},
  demi: {lines: ["0,1", "SECONDE"], size: 330, rule: "Un éclair de chanson. Tu la reconnais ?"},
  paroles: {lines: ["LES", "PAROLES"], size: 330, rule: "La musique s’arrête… Une minute pour écrire la suite !"},
  stars: {lines: ["NÉ LE", "MÊME JOUR"], size: 270, rule: "Quelle star a ton anniversaire ?"},
  qdlf: {lines: ["QUI DANS", "LA FAMILLE ?"], size: 250, rule: "Vote comme les autres : plus vous êtes nombreux, plus vous gagnez."},
  proche: {lines: ["LE PLUS", "PROCHE"], size: 330, rule: "Un nombre à deviner. Le plus proche gagne."},
  pareil: {lines: ["TOUS", "PAREIL"], size: 340, rule: "Réponds comme les autres : plus vous êtes nombreux, plus vous gagnez."},
  reveal: {lines: ["LES", "RÉVÉLATIONS"], size: 240, rule: "Les missions secrètes, enfin dévoilées."}
};
const TV_ICON = {
  blind: `<svg viewBox="0 0 200 200"><g class="spin"><circle cx="100" cy="100" r="94" fill="#17131f"/><circle cx="100" cy="100" r="78" fill="none" stroke="#ffffff30" stroke-width="2"/><circle cx="100" cy="100" r="64" fill="none" stroke="#ffffff30" stroke-width="2"/><circle cx="100" cy="100" r="50" fill="none" stroke="#ffffff30" stroke-width="2"/><path d="M100 10a90 90 0 0 1 64 28" fill="none" stroke="#f6ecd6" stroke-opacity=".5" stroke-width="6" stroke-linecap="round"/><circle cx="100" cy="100" r="34" fill="var(--pop)" stroke="#17131f" stroke-width="5"/><path d="M100 82l5 11 12 1-9 8 3 12-11-6-11 6 3-12-9-8 12-1z" fill="#17131f"/></g></svg>`,
  demi: `<svg viewBox="0 0 200 200"><rect x="84" y="6" width="32" height="22" rx="6" fill="#17131f"/><rect x="92" y="24" width="16" height="16" fill="#17131f"/><circle cx="100" cy="116" r="76" fill="#f6ecd6" stroke="#17131f" stroke-width="9"/><path d="M100 116L100 48A68 68 0 0 1 150 70Z" fill="var(--pop)" stroke="#17131f" stroke-width="4"/><path d="M100 116L100 56" stroke="#17131f" stroke-width="9" stroke-linecap="round"/><circle cx="100" cy="116" r="9" fill="#17131f"/></svg>`,
  paroles: `<svg viewBox="0 0 200 200"><g transform="rotate(35 100 100)"><path d="M78 92h44l-10 92a12 12 0 0 1-24 0z" fill="#17131f"/><rect x="70" y="80" width="60" height="18" rx="6" fill="var(--pop)" stroke="#17131f" stroke-width="8"/><circle cx="100" cy="48" r="38" fill="#f6ecd6" stroke="#17131f" stroke-width="9"/><path d="M68 34h64M64 50h72M70 66h60M84 14v68M100 11v74M116 14v68" stroke="#17131f" stroke-width="4" fill="none" opacity=".55"/></g></svg>`,
  stars: `<svg viewBox="0 0 200 200"><path d="M100 12l26 57 62 7-46 42 13 62-55-32-55 32 13-62-46-42 62-7z" fill="var(--pop)" stroke="#17131f" stroke-width="9" stroke-linejoin="round"/><path d="M100 40l12 30" stroke="#17131f" stroke-width="0"/><circle cx="82" cy="98" r="7" fill="#17131f"/><circle cx="118" cy="98" r="7" fill="#17131f"/><path d="M84 122q16 16 32 0" fill="none" stroke="#17131f" stroke-width="7" stroke-linecap="round"/></svg>`,
  qdlf: `<svg viewBox="0 0 200 200"><circle cx="64" cy="96" r="34" fill="#f6ecd6" stroke="#17131f" stroke-width="8"/><path d="M14 188a50 50 0 0 1 100 0z" fill="var(--pop)" stroke="#17131f" stroke-width="8" stroke-linejoin="round"/><circle cx="144" cy="108" r="28" fill="#f6ecd6" stroke="#17131f" stroke-width="8"/><path d="M104 188a40 40 0 0 1 80 0z" fill="#e8412c" stroke="#17131f" stroke-width="8" stroke-linejoin="round"/><path d="M150 14h-58a16 16 0 0 0-16 16v26a16 16 0 0 0 16 16h8l14 16 12-16h24a16 16 0 0 0 16-16V30a16 16 0 0 0-16-16z" fill="#f6ecd6" stroke="#17131f" stroke-width="7" stroke-linejoin="round"/><text x="121" y="60" font-size="40" font-weight="800" text-anchor="middle" fill="#17131f">?</text></svg>`,
  proche: `<svg viewBox="0 0 200 200"><circle cx="100" cy="100" r="90" fill="#f6ecd6" stroke="#17131f" stroke-width="9"/><circle cx="100" cy="100" r="62" fill="#e8412c" stroke="#17131f" stroke-width="7"/><circle cx="100" cy="100" r="36" fill="#f6ecd6" stroke="#17131f" stroke-width="7"/><circle cx="100" cy="100" r="13" fill="var(--pop)" stroke="#17131f" stroke-width="6"/><path d="M112 88L166 34" stroke="#17131f" stroke-width="11" stroke-linecap="round"/><path d="M154 46l4-30 14 12 14 14-30 6z" fill="var(--pop)" stroke="#17131f" stroke-width="7" stroke-linejoin="round"/></svg>`,
  pareil: `<svg viewBox="0 0 200 200"><path d="M22 20h100a16 16 0 0 1 16 16v52a16 16 0 0 1-16 16H70l-26 26v-26H22A16 16 0 0 1 6 88V36a16 16 0 0 1 16-16z" fill="#f6ecd6" stroke="#17131f" stroke-width="8" stroke-linejoin="round"/><path d="M78 78h100a16 16 0 0 1 16 16v52a16 16 0 0 1-16 16h-18v26l-26-26H78a16 16 0 0 1-16-16V94a16 16 0 0 1 16-16z" fill="var(--pop)" stroke="#17131f" stroke-width="8" stroke-linejoin="round"/><path d="M100 110h56M100 132h56" stroke="#17131f" stroke-width="12" stroke-linecap="round"/></svg>`,
  reveal: `<svg viewBox="0 0 200 200"><path d="M10 50h66l14 20h100v112H10z" fill="#d9a35f" stroke="#17131f" stroke-width="8" stroke-linejoin="round"/><rect x="34" y="104" width="100" height="10" rx="5" fill="#17131f" opacity=".35"/><rect x="34" y="126" width="132" height="10" rx="5" fill="#17131f" opacity=".35"/><g transform="rotate(-12 140 150)"><rect x="82" y="128" width="104" height="46" rx="6" fill="#f6ecd6" stroke="#e8412c" stroke-width="6"/><text x="134" y="161" font-size="26" font-weight="900" text-anchor="middle" fill="#e8412c">SECRET</text></g></svg>`,
  podium: `<svg viewBox="0 0 200 200"><rect x="66" y="80" width="68" height="100" fill="var(--pop)" stroke="#17131f" stroke-width="8"/><rect x="8" y="118" width="58" height="62" fill="#d8dde3" stroke="#17131f" stroke-width="8"/><rect x="134" y="138" width="58" height="42" fill="#d98b4c" stroke="#17131f" stroke-width="8"/></svg>`
};
const tvCrown = `<svg class="crown" viewBox="0 0 120 80" aria-hidden="true"><path d="M10 68L4 18l32 22L60 6l24 34 32-22-6 50z" fill="#f2b531" stroke="#17131f" stroke-width="7" stroke-linejoin="round"/><circle cx="60" cy="20" r="6" fill="#e8412c" stroke="#17131f" stroke-width="3"/></svg>`;
