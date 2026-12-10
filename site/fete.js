// La fête d'un jour (anniversaire de Johanne, 11 décembre 2026). Chargé seulement ce jour-là par la page (feteMaybe / feteOpen).
// Script classique qui partage les variables de la page (home, faces, api, esc, simpleMode, go, musHold…) ; il n'exécute rien au chargement.
// Décor et vœux seulement : rien sur les cadeaux ni les réservations (règle 1). Aucune ressource externe : dessins, particules et musique faits ici.
function feteShow(){
  if(document.querySelector(".jfete")) return;
  const who = feteStar(), name = who ? who.name : FETE.name, isMe = !!who && who.id === home.me.id;
  const calm = simpleMode || matchMedia("(prefers-reduced-motion: reduce)").matches;
  const photo = who && /^[a-f0-9]{24}$/.test(faces[who.id] || "") ? faces[who.id] : "";
  const COLS = ["#ff4d6d", "#ffd166", "#4cd9a0", "#52b6ff", "#c58bff", "#ff8fd0", "#ffffff"];
  const R = (a, b) => a + Math.random() * (b - a), pick = a => a[Math.random() * a.length | 0];
  const timers = new Set(), later = (ms, f) => { const t = setTimeout(() => { timers.delete(t); if(w.isConnected) f(); }, ms); timers.add(t); };
  const buzz = p => { try{ navigator.vibrate && navigator.vibrate(p); }catch(e){} };

  feteCss();
  const w = document.createElement("div");
  w.className = "jfete" + (calm ? " calm" : ""); w.setAttribute("role", "dialog"); w.setAttribute("aria-modal", "true");
  w.setAttribute("aria-label", "Joyeux anniversaire " + name);
  const candle = (x, i) => `<g class="jf-candle" data-candle="${i}" tabindex="0" role="button" aria-label="Souffler la bougie ${i + 1}">
    <rect x="${x - 18}" y="0" width="36" height="86" fill="transparent"/>
    <rect x="${x - 5}" y="40" width="10" height="44" rx="3" fill="${COLS[i]}"/><path d="M${x - 5} 52l10-7M${x - 5} 66l10-7M${x - 5} 80l10-7" stroke="#fff" stroke-width="3" opacity=".7"/>
    <path d="M${x} 41v-6" stroke="#3a2a20" stroke-width="2"/>
    <g class="jf-flame" style="--d:${(i * .17).toFixed(2)}s"><ellipse cx="${x}" cy="24" rx="15" ry="19" fill="url(#jfglow)"/><path d="M${x} 10c7 9 9 14 9 18a9 9 0 0 1-18 0c0-4 2-9 9-18z" fill="#ffb52e"/><path d="M${x} 22c3 4 4 7 4 9a4 4 0 0 1-8 0c0-2 1-5 4-9z" fill="#fff6c9"/></g>
    <g class="jf-smoke"><circle cx="${x}" cy="28" r="4"/><circle cx="${x + 4}" cy="16" r="5"/><circle cx="${x - 3}" cy="4" r="6"/></g></g>`;
  const cake = `<svg class="jf-cake" viewBox="0 0 300 230" aria-label="Gâteau d'anniversaire">
    <defs><radialGradient id="jfglow"><stop offset="0" stop-color="#ffd166" stop-opacity=".75"/><stop offset="1" stop-color="#ffd166" stop-opacity="0"/></radialGradient></defs>
    <ellipse cx="150" cy="212" rx="140" ry="15" fill="#d9dde8"/><ellipse cx="150" cy="208" rx="128" ry="11" fill="#fff"/>
    <rect x="38" y="138" width="224" height="68" rx="14" fill="#7a3f2a"/><path d="M38 152q0-14 14-14h196q14 0 14 14v8q-9 0-9 12t-12 12q-12 0-12-14t-14-14q-12 0-12 20t-13 20q-13 0-13-18t-14-18q-13 0-13 12t-12 12q-12 0-12-16t-14-16q-12 0-12 22t-13 22q-13 0-13-20t-13-14q-10 0-10 8t-8 6z" fill="#ff8fb3"/>
    <rect x="62" y="86" width="176" height="56" rx="13" fill="#a05a37"/><path d="M62 100q0-14 14-14h148q14 0 14 14v6q-10 0-10 11t-12 11q-12 0-12-14t-14-9q-12 0-12 18t-13 18q-13 0-13-20t-14-12q-13 0-13 9t-12 9q-12 0-12-13t-14-9q-11 0-11 14t-10 6q-9 0-10-13z" fill="#fff3d6"/>
    ${Array.from({length:34}, (_, i) => `<rect x="${(i % 17) * 12 + 48 + (i > 16 ? 6 : 0)}" y="${i > 16 ? 192 : 180 + (i % 3) * 4}" width="7" height="3" rx="1.5" fill="${COLS[i % 6]}" transform="rotate(${i * 47 % 180} ${(i % 17) * 12 + 51} ${i > 16 ? 193 : 182})"/>`).join("")}
    ${[78, 114, 150, 186, 222].map(candle).join("")}</svg>`;
  const letters = (text, from) => text.split(" ").map(word => `<span class="jf-word">${[...word].map(c => `<span class="jf-l" style="--i:${from++}">${esc(c)}</span>`).join("")}</span>`).join(" ");
  w.innerHTML = `<div class="jf-sky" aria-hidden="true">${Array.from({length:70}, () => `<i style="left:${R(0, 100).toFixed(1)}%;top:${R(0, 100).toFixed(1)}%;--s:${R(1, 3).toFixed(1)}px;--d:${R(0, 3).toFixed(2)}s"></i>`).join("")}<b class="jf-beam b1"></b><b class="jf-beam b2"></b></div>
    <canvas class="jf-fx" aria-hidden="true"></canvas><div class="jf-balloons"></div><canvas class="jf-conf" aria-hidden="true"></canvas>
    <div class="jf-intro">
      <p class="jf-hush">${isMe ? `${esc(name)}…` : "Chut…"}</p>
      <p class="jf-hush2">${isMe ? "Ce cadeau est pour toi." : "Aujourd'hui n'est pas un jour comme les autres."}</p>
      <button type="button" class="jf-gift" data-jf="open" aria-label="Ouvrir le cadeau surprise"><span class="jf-rays" aria-hidden="true"></span><span class="jf-box" aria-hidden="true"><i class="lid"><u></u></i><i class="body"></i></span><b>Touche le cadeau</b></button>
    </div>
    <div class="jf-count" aria-live="assertive"></div>
    <div class="jf-show"><div class="jf-in">
      <div class="jf-face"><span class="jf-ring" aria-hidden="true"></span>${photo ? `<img src="/photo/${photo}.jpg" alt="">` : `<span class="jf-letter" aria-hidden="true">${esc([...name][0].toUpperCase())}</span>`}<span class="jf-crown" aria-hidden="true">👑</span></div>
      <h1 aria-label="Joyeux anniversaire ${esc(name)} !"><span class="jf-sub" aria-hidden="true">${letters("Joyeux anniversaire", 0)}</span><span class="jf-name" aria-hidden="true">${esc(name)}</span></h1>
      <div class="jf-cakewrap">${cake}<p class="jf-hint" aria-live="polite">🕯️ Souffle les bougies : passe ton doigt sur les flammes</p></div>
      <div class="jf-actions"><div class="jf-wish"></div>${who ? `<button type="button" class="jf-btn book" data-jf="book">📖 ${isMe ? "Ouvrir mon livre d'or" : "Écrire dans le livre d'or"}</button>` : ""}
        <div class="jf-row">${who ? `<button type="button" class="jf-btn ghost" data-jf="list">🎁 ${isMe ? "Ma liste" : "Voir sa liste"}</button>` : ""}<button type="button" class="jf-btn ghost" data-jf="close">Aller au site</button></div></div>
    </div></div>
    <div class="jf-top"><button type="button" class="jf-ico" data-jf="sound" aria-label="Couper le son">🔊</button><button type="button" class="jf-ico" data-jf="close" aria-label="Fermer la fête">✕</button></div>`;
  const $ = s => w.querySelector(s);

  /* ---------- Musique et bruitages (WebAudio, démarre au toucher) ---------- */
  let ac = null, out = null, muted = false;
  const audio = () => {
    if(ac) return ac.resume().catch(()=>{});
    const A = window.AudioContext || window.webkitAudioContext; if(!A) return;
    ac = new A(); out = ac.createGain(); out.gain.value = muted ? 0 : .8; out.connect(ac.destination);
    return ac.resume().catch(()=>{});
  };
  const tone = (f, t, dur, vol, type = "sine") => { const o = ac.createOscillator(), g = ac.createGain(); o.type = type; o.frequency.value = f;
    g.gain.setValueAtTime(.0001, t); g.gain.exponentialRampToValueAtTime(vol, t + .012); g.gain.exponentialRampToValueAtTime(.0001, t + dur); o.connect(g).connect(out); o.start(t); o.stop(t + dur + .05); };
  let noiseBuf = null;
  const noise = (dur, freq, vol, delay = 0) => { if(!ac) return; if(!noiseBuf){ noiseBuf = ac.createBuffer(1, ac.sampleRate, ac.sampleRate); const d = noiseBuf.getChannelData(0); for(let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1; }
    const t = ac.currentTime + delay, s = ac.createBufferSource(), f = ac.createBiquadFilter(), g = ac.createGain(); s.buffer = noiseBuf; f.type = "lowpass"; f.frequency.value = freq;
    g.gain.setValueAtTime(vol, t); g.gain.exponentialRampToValueAtTime(.0001, t + dur); s.connect(f).connect(g).connect(out); s.start(t); s.stop(t + dur); };
  const boom = () => { noise(.7, R(500, 1100), .35); noise(.5, 6000, .05, .18); };
  const popS = () => noise(.09, 4000, .45);
  let songEnd = 0;
  // « Joyeux anniversaire » (air tombé dans le domaine public) : boîte à musique et basse
  const song = () => {
    if(!ac || ac.currentTime < songEnd) return;
    const N = {C3:130.8, F3:174.6, G3:196, G4:392, A4:440, B4:493.9, C5:523.3, D5:587.3, E5:659.3, F5:698.5, G5:784};
    const mel = "G4:.75 G4:.25 A4:1 G4:1 C5:1 B4:2 G4:.75 G4:.25 A4:1 G4:1 D5:1 C5:2 G4:.75 G4:.25 G5:1 E5:1 C5:1 B4:1 A4:1.6 F5:.75 F5:.25 E5:1 C5:1 D5:1 C5:3".split(" ");
    let t = ac.currentTime + .1;
    mel.forEach(x => { const [n, d] = x.split(":"), len = d * .46; tone(N[n], t, len * 1.9, .22, "triangle"); tone(N[n] * 2, t, len * 1.2, .07); tone(N[n] * 3, t, .18, .025); t += len; });
    let b = ac.currentTime + .1 + .46;
    "C3 G3 G3 C3 C3 F3 C3 C3".split(" ").forEach((n, i) => { tone(N[n], b, 1.3, .14); tone(N[n] * 1.5, b + .46, .5, .05); tone(N[n] * 2, b + .92, .5, .05); b += 1.38; });
    songEnd = t + .5;
  };

  /* ---------- Particules : feux d'artifice (traînées), confettis, prénom écrit dans le ciel ---------- */
  const fx = $(".jf-fx"), cf = $(".jf-conf"), X = fx.getContext("2d"), C = cf.getContext("2d");
  let W = 0, H = 0, raf = 0, last = 0, rockets = [], sparks = [], confs = [], dots = [];
  const size = () => { const dpr = Math.min(2, devicePixelRatio || 1); W = w.clientWidth; H = w.clientHeight; for(const c of [fx, cf]){ c.width = W * dpr; c.height = H * dpr; c.getContext("2d").setTransform(dpr, 0, 0, dpr, 0, 0); } };
  const explode = (x, y, col, n = 70) => { const c2 = pick(COLS), ring = Math.random() < .3;
    for(let i = 0; i < n && sparks.length < 900; i++){ const a = i / n * 6.283 + R(-.05, .05), v = ring ? 4.2 : R(1, 5.6); sparks.push({x, y, vx:Math.cos(a) * v, vy:Math.sin(a) * v, life:R(.8, 1.25), c:i % 4 ? col : c2}); } };
  const rocket = (x = R(.15, .85) * W, y = R(.1, .42) * H) => rockets.push({x:x + R(-30, 30), y:H + 10, tx:x, ty:y, c:pick(COLS), t:0});
  const confetti = (x, y, n, angle, spread, power) => { for(let i = 0; i < n && confs.length < 650; i++){ const a = angle + R(-spread, spread), v = R(.35, 1) * power;
    confs.push({x, y, vx:Math.cos(a) * v, vy:Math.sin(a) * v, r:R(0, 6), vr:R(-.2, .2), f:R(0, 6), c:pick(COLS), s:R(6, 12), round:Math.random() < .2}); } };
  const cannons = () => { const p = Math.min(26, H / 34); confetti(-5, H * .92, 90, -1.1, .35, p); confetti(W + 5, H * .92, 90, -2.04, .35, p); popS(); };
  const rain = n => { for(let i = 0; i < n && confs.length < 650; i++) confs.push({x:R(0, W), y:R(-H * .6, -10), vx:R(-1, 1), vy:R(1, 3), r:R(0, 6), vr:R(-.15, .15), f:R(0, 6), c:pick(COLS), s:R(6, 11), round:Math.random() < .2}); };
  // Le prénom écrit avec des étincelles : on dessine le texte à part, puis chaque point allumé devient la cible d'une particule
  const writeName = () => {
    const o = document.createElement("canvas"); o.width = W; o.height = H; const c = o.getContext("2d"), text = name.toUpperCase();
    const face = "Figtree, system-ui, sans-serif";
    let fs = 130; c.font = `900 ${fs}px ${face}`; fs = Math.min(190, fs * W * .92 / c.measureText(text).width);
    c.font = `900 ${fs}px ${face}`; c.textAlign = "center"; c.textBaseline = "middle"; c.fillStyle = "#fff"; c.fillText(text, W / 2, H * .4); c.strokeStyle = "#fff"; c.lineWidth = fs / 34; c.strokeText(text, W / 2, H * .4);
    const d = c.getImageData(0, 0, W, H).data, step = Math.max(4, Math.round(fs / 24)); dots = [];
    for(let y = 0; y < H; y += step) for(let x = 0; x < W; x += step) if(d[(y * W + x) * 4 + 3] > 128){
      const a = R(0, 6.283), r = R(60, Math.max(W, H) * .7);
      dots.push({x:W / 2 + Math.cos(a) * r, y:H * .4 + Math.sin(a) * r, tx:x, ty:y, s:R(1.3, 2.6) * step / 5, c:Math.random() < .75 ? pick(["#ffd166", "#ffe9a8", "#ffbf47"]) : pick(COLS), d:R(0, .35), t:0});
    }
  };
  const burstName = () => { for(const p of dots) if(sparks.length < 900 && Math.random() < .7) sparks.push({x:p.x, y:p.y, vx:(p.x - W / 2) / W * R(4, 12), vy:(p.y - H * .4) / 60 + R(-3, 1), life:R(.6, 1.1), c:p.c}); dots = []; };
  const frame = now => {
    raf = requestAnimationFrame(frame);
    const dt = Math.min(2.5, last ? (now - last) / 16.67 : 1); last = now;
    X.globalCompositeOperation = "destination-out"; X.fillStyle = `rgba(0,0,0,${Math.min(1, .22 * dt)})`; X.fillRect(0, 0, W, H);
    X.globalCompositeOperation = "lighter"; C.clearRect(0, 0, W, H);
    rockets = rockets.filter(r => { r.t += .022 * dt; const k = 1 - Math.pow(1 - Math.min(1, r.t), 2), x = r.x + (r.tx - r.x) * k, y = r.y + (r.ty - r.y) * k;
      X.fillStyle = "#fff1c4"; X.fillRect(x - 1.5, y - 1.5, 3, 5);
      if(r.t < 1) return true; explode(r.tx, r.ty, r.c); boom(); return false; });
    sparks = sparks.filter(p => { p.x += p.vx * dt; p.y += p.vy * dt; p.vx *= Math.pow(.975, dt); p.vy = p.vy * Math.pow(.975, dt) + .055 * dt; p.life -= .013 * dt;
      if(p.life <= 0) return false; X.globalAlpha = Math.min(1, p.life); X.fillStyle = p.c; X.beginPath(); X.arc(p.x, p.y, 1.9, 0, 6.3); X.fill(); return true; });
    X.globalAlpha = 1;
    for(const p of dots){ p.t += .0167 * dt; if(p.t > p.d){ const k = 1 - Math.pow(.88, dt); p.x += (p.tx - p.x) * k; p.y += (p.ty - p.y) * k; }
      X.fillStyle = p.c; X.globalAlpha = .55 + .45 * Math.random(); X.beginPath(); X.arc(p.x + R(-.5, .5), p.y + R(-.5, .5), p.s, 0, 6.3); X.fill(); }
    X.globalAlpha = 1;
    confs = confs.filter(p => { p.vx *= Math.pow(.97, dt); p.vy = Math.min(p.vy * Math.pow(.97, dt) + .32 * dt, 2.6 + p.s / 6); p.f += .12 * dt; p.x += (p.vx + Math.sin(p.f) * .8) * dt; p.y += p.vy * dt; p.r += p.vr * dt;
      if(p.y > H + 20) return false; C.save(); C.translate(p.x, p.y); C.rotate(p.r); C.scale(1, Math.max(.15, Math.abs(Math.cos(p.f)))); C.fillStyle = p.c;
      if(p.round){ C.beginPath(); C.arc(0, 0, p.s / 2, 0, 6.3); C.fill(); } else C.fillRect(-p.s / 2, -p.s / 3, p.s, p.s * .66); C.restore(); return true; });
  };
  const animate = () => { if(!raf){ last = 0; raf = requestAnimationFrame(frame); } };

  /* ---------- Ballons à éclater ---------- */
  const balloons = $(".jf-balloons");
  const balloon = (first) => { if(balloons.childElementCount >= 12) return;
    const b = document.createElement("button"); b.type = "button"; b.className = "jf-bal"; b.setAttribute("aria-label", "Éclater un ballon"); b.tabIndex = -1;
    const edge = Math.random() < .5 ? R(-3, 24) : R(60, 86);
    b.style.cssText = `left:${edge.toFixed(1)}%; --c:${pick(COLS.slice(0, 6))}; --t:${R(9, 16).toFixed(1)}s; --dl:${(first ? R(0, 5) : 0).toFixed(1)}s; --s:${R(.75, 1.15).toFixed(2)}`;
    b.innerHTML = `<i></i>`;
    b.addEventListener("animationend", e => { if(e.animationName === "jfRise"){ b.remove(); later(R(500, 2500), balloon); } });
    balloons.append(b);
  };

  /* ---------- Déroulé ---------- */
  let started = false, loop = 0;
  const reveal = () => {
    if(w.classList.contains("show")) return;
    w.classList.add("show"); burstName();
    if(calm) return;
    cannons(); rain(150); buzz([40, 60, 120]);
    for(let i = 0; i < 11; i++) later(i * 420 + R(0, 150), () => rocket());
    for(let i = 0; i < 10; i++) balloon(true);
    // Ensuite, un petit feu de temps en temps tant que la fête reste ouverte
    loop = setInterval(() => { if(document.visibilityState !== "visible" || document.querySelector(".jbook")) return; rocket(); if(confs.length < 120) rain(18); }, 2600);
  };
  const open = async () => {
    if(started) return; started = true;
    audio(); buzz(30);
    const g = $(".jf-gift"); g.classList.add("shake");
    try{ await document.fonts.load("900 100px Figtree"); }catch(e){}
    const count = $(".jf-count");
    const num = (n, i) => later(650 + i * 650, () => { count.innerHTML = `<b>${n}</b>`; if(ac) tone([523, 659, 784][i], ac.currentTime, .35, .3, "triangle"); buzz(25); });
    later(600, () => w.classList.add("counting"));
    [3, 2, 1].forEach(num);
    later(2600, () => { count.innerHTML = ""; w.classList.add("sky"); size(); writeName(); animate(); boom(); cannons(); buzz([80, 40, 160]); if(ac){ [523, 659, 784, 1047].forEach((f, i) => tone(f, ac.currentTime + i * .07, 1.1, .18, "triangle")); } });
    later(3200, () => { rocket(W * .18, H * .18); rocket(W * .82, H * .22); });
    later(4300, () => { rocket(W * .5, H * .15); rocket(W * .3, H * .65); rocket(W * .72, H * .68); });
    later(6100, () => { reveal(); song(); });
  };
  let out_ = 0;
  const blow = g => {
    if(!g || g.classList.contains("off")) return;
    g.classList.add("off"); out_++; buzz(20); noise(.28, 1400, .3);
    if(ac) tone(700 + out_ * 130, ac.currentTime, .5, .16, "triangle");
    const hint = $(".jf-hint");
    if(out_ < 5){ hint.textContent = `Encore ${5 - out_} ! 💨`; return; }
    hint.innerHTML = isMe ? "✨ Fais un vœu… il est pour toi !" : `✨ Bravo ! Fais un vœu pour ${esc(name)}`;
    w.classList.add("wished");
    if(calm) return;
    later(250, () => { cannons(); rain(220); buzz([60, 50, 60, 50, 200]); });
    for(let i = 0; i < 18; i++) later(300 + i * 190, () => rocket(R(.08, .92) * W, R(.06, .7) * H));
    later(900, () => { songEnd = 0; audio(); song(); });
  };

  /* ---------- Vœux : le bouton de la liste (noel_birthday_wish), si la date d'anniversaire est bien notée sur le compte ---------- */
  let wishT = 0;
  const wishBox = $(".jf-wish");
  const wishes = async () => {
    if(!who) return;
    let r; try{ r = await api("noel_birthday_wishes", {p_member:who.id}); }catch(e){ return; }
    if(!w.isConnected || !r || r.error || !r.today) return;
    if(Array.isArray(r.names)){      // la personne fêtée (ou qui gère sa liste) : les prénoms
      wishBox.innerHTML = r.count ? `<p class="jf-msg">💌 ${r.names.map(esc).join(", ")} ${r.count > 1 ? "te souhaitent" : "te souhaite"} un joyeux anniversaire !</p>` : `<p class="jf-msg">💌 Les vœux de la famille arriveront ici.</p>`;
      if(!isMe) wishBox.innerHTML = r.count ? `<p class="jf-msg">💌 ${r.names.map(esc).join(", ")} : joyeux anniversaire !</p>` : "";
    }else{
      const others = r.count - (r.mine ? 1 : 0);
      wishBox.innerHTML = r.mine ? `<p class="jf-msg">✓ Tes vœux sont envoyés${others > 0 ? ` (avec ${others > 1 ? others + " autres personnes" : "une autre personne"})` : ""} 💚</p>`
        : `<button type="button" class="jf-btn" data-jf="wish">🎉 Souhaiter bon anniversaire à ${esc(name)}</button>`;
    }
  };

  /* ---------- Ouverture, fermeture ---------- */
  const oldOverflow = document.body.style.overflow, prevFocus = document.activeElement;
  const onKey = e => { if(e.key === "Escape") close(); if((e.key === "Enter" || e.key === " ") && e.target.closest && e.target.closest("[data-candle]")){ e.preventDefault(); blow(e.target.closest("[data-candle]")); } };
  const onVis = () => { if(!ac) return; (document.visibilityState === "visible" ? ac.resume() : ac.suspend()).catch(()=>{}); };
  const onResize = () => { if(raf) size(); };
  const close = to => {
    if(!w.isConnected) return;
    w.remove(); timers.forEach(clearTimeout); timers.clear(); clearInterval(loop); clearInterval(wishT); cancelAnimationFrame(raf);
    if(ac) ac.close().catch(()=>{});
    document.body.style.overflow = oldOverflow;
    document.removeEventListener("keydown", onKey); document.removeEventListener("visibilitychange", onVis); removeEventListener("resize", onResize); removeEventListener("hashchange", leave);
    musHold(false);
    if(typeof to === "string") go(to); else { if(prevFocus && prevFocus.focus) try{ prevFocus.focus({preventScroll:true}); }catch(e){} if(!typing()) render(); arriveMaybe(); }
  };
  const leave = () => close();
  w.addEventListener("click", async e => {
    const c = e.target.closest("[data-candle]"); if(c){ audio(); return blow(c); }
    const bal = e.target.closest(".jf-bal");
    if(bal && !bal.classList.contains("pop")){ const r = bal.getBoundingClientRect(); bal.classList.add("pop"); audio(); popS(); buzz(15); confetti(r.left + r.width / 2, r.top + r.height * .4, 34, -1.57, 3.14, 9); later(200, () => { bal.remove(); later(1500, balloon); }); return; }
    const b = e.target.closest("[data-jf]");
    if(!b){ if(!calm && w.classList.contains("show") && !e.target.closest("button")) { audio(); rocket(e.clientX, e.clientY); } return; }   // toucher le ciel : un feu d'artifice
    const k = b.dataset.jf;
    if(k === "open") return open();
    if(k === "close") return close();
    if(k === "book") return feteBook();
    if(k === "list") return close("liste/" + who.id);
    if(k === "sound"){ muted = !muted; b.textContent = muted ? "🔇" : "🔊"; b.setAttribute("aria-label", muted ? "Remettre le son" : "Couper le son"); audio(); if(out) out.gain.value = muted ? 0 : .8; if(!muted && w.classList.contains("show")) song(); return; }
    if(k === "wish"){
      b.disabled = true;
      try{ const r = await api("noel_birthday_wish", {p_member:who.id}); if(r && r.error) throw new Error(); }
      catch(err){ b.disabled = false; b.textContent = "Pas parti… touche pour réessayer"; return; }
      audio(); if(!calm){ cannons(); rain(80); rocket(); rocket(); } buzz([40, 40, 120]); wishes();
    }
  });
  // Passer le doigt sur les flammes les souffle, comme un souffle
  w.addEventListener("pointermove", e => { if(!w.classList.contains("show") || (e.pointerType === "mouse" && !e.buttons)) return; const el = document.elementFromPoint(e.clientX, e.clientY); const c = el && el.closest && el.closest("[data-candle]"); if(c) blow(c); });
  document.addEventListener("keydown", onKey); document.addEventListener("visibilitychange", onVis); addEventListener("resize", onResize); addEventListener("hashchange", leave);
  musHold(true);                       // la musique d'une liste attend la fin de la fête
  document.body.style.overflow = "hidden";
  document.body.append(w);
  feteSeen();
  size(); wishes(); wishT = setInterval(wishes, 20000);
  if(calm){ started = true; reveal(); }   // mode simple, animations réduites : la carte de fête directement, sans mouvement ni son automatique
  else $(".jf-gift").focus({preventScroll:true});
}

const feteCss = () => { if(!document.getElementById("jfcss")){ const s = document.createElement("style"); s.id = "jfcss"; s.textContent = FETE_CSS; document.head.append(s); } };

/* ---------- Le livre d'or ----------
   Les mots sont les commentaires de la liste de la personne fêtée (noel_comments, aucune table de plus) écrits le jour de la fête : chacun signe de
   son prénom, la personne lit et répond, tout reste en base. Ne parle que de la fête : la page rappelle de ne pas dire ce qu'on offre (règle 1). */
function feteBook(){
  const who = feteStar(); if(!who || document.querySelector(".jbook")) return;
  const isMe = who.id === home.me.id, name = who.name, today = feteToday();
  const onDay = iso => { const d = new Date(iso); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}` === FETE.day; };
  feteCss();
  const w = document.createElement("div");
  w.className = "jbook"; w.setAttribute("role", "dialog"); w.setAttribute("aria-modal", "true"); w.setAttribute("aria-label", "Livre d'or de " + name);
  w.innerHTML = `<div class="jb-in">
    <button type="button" class="jb-x" data-jb="close" aria-label="Fermer le livre d'or">✕</button>
    <header><span aria-hidden="true">📖</span><h2>${isMe ? "Mon livre d'or" : "Le livre d'or de " + esc(name)}</h2><p>11 décembre 2026</p></header>
    <div class="jb-write"></div>
    <p class="jb-err" role="alert" hidden></p>
    <p class="jb-count" aria-live="polite">J'ouvre le livre…</p>
    <ul class="jb-list"></ul></div>`;
  const $ = s => w.querySelector(s), errEl = $(".jb-err");
  const say = t => { errEl.textContent = t || ""; errEl.hidden = !t; };
  let data = null, reply = 0, asked = 0, form = false, busy = false, shown = "";
  const draw = () => {
    if(!data) return;
    const words = (data.list || []).filter(c => onDay(c.at)).reverse();   // dans l'ordre où ils ont été écrits
    if(data.can_write && today && !form){
      form = true;
      $(".jb-write").innerHTML = `<form><label for="jb-t">Ton mot pour ${esc(name)}</label><textarea id="jb-t" rows="3" maxlength="300" required placeholder="Joyeux anniversaire !"></textarea>
        <small>Signé de ton prénom. Surprise : ne dis pas ce que tu offres.</small><button class="jf-btn">✍️ Signer le livre</button></form>`;
    }
    $(".jb-count").textContent = words.length ? (words.length > 1 ? words.length + " mots" : "1 mot") : isMe ? "Les mots de la famille arriveront ici. 💌" : today ? "Sois la première personne à signer ! ✨" : "Aucun mot.";
    if(reply && $(".jb-reply")) return;      // une réponse est en cours d'écriture : on ne redessine pas sous le doigt
    const html = words.map((c, i) => `<li style="--r:${[-1.2, .9, -.6, 1.3][i % 4]}deg">
      <p>${esc(c.body)}</p><b>— ${c.mine ? "Toi" : esc(c.by.name)}</b>
      ${c.reply ? `<p class="jb-ans">💚 ${esc(c.reply_by || name)} : ${esc(c.reply)}</p>` : ""}
      ${data.owner && !c.reply ? (reply === c.id ? `<form class="jb-reply" data-id="${c.id}"><input type="text" maxlength="300" required value="Merci 💚" aria-label="Ta réponse"><button class="jb-small">Envoyer</button></form>`
          : `<button type="button" class="jb-small" data-reply="${c.id}">Répondre</button>`) : ""}
      ${c.mine && today ? `<button type="button" class="jb-small quiet" data-del="${c.id}">${asked === c.id ? "Vraiment retirer ?" : "Retirer mon mot"}</button>` : ""}</li>`).join("");
    if(html !== shown){ shown = html; $(".jb-list").innerHTML = html; }
  };
  const read = async () => {
    try{ data = await api("noel_comments", {p_list:who.id}); }
    catch(e){ if(!data){ $(".jb-count").textContent = ""; say(e.message); } return; }
    if(w.isConnected){ say(""); draw(); }
  };
  const act = async (fn, args, ok) => {
    if(busy) return; busy = true; say("");
    try{ await api(fn, args); if(ok) ok(); await read(); }
    catch(e){ say(e.message); }
    busy = false;
  };
  w.addEventListener("submit", e => {
    e.preventDefault();
    const f = e.target;
    if(f.classList.contains("jb-reply")) return act("noel_comment_reply", {p_id:+f.dataset.id, p_body:f.querySelector("input").value.trim()}, () => { reply = 0; shown = ""; $(".jb-list").innerHTML = ""; });
    const t = f.querySelector("textarea"), v = t.value.trim(); if(!v) return;
    act("noel_comment_add", {p_list:who.id, p_body:v}, () => { t.value = ""; t.blur(); burst(); toast("C'est dans le livre ! 💚"); });
  });
  w.addEventListener("click", e => {
    e.stopPropagation();
    if(e.target === w || e.target.closest('[data-jb="close"]')) return close();
    const r = e.target.closest("[data-reply]"); if(r){ reply = +r.dataset.reply; draw(); const i = $(".jb-reply input"); if(i) i.focus(); return; }
    const d = e.target.closest("[data-del]");
    if(d){ const id = +d.dataset.del; if(asked !== id){ asked = id; return draw(); } return act("noel_comment_remove", {p_id:id}, () => { asked = 0; }); }
  });
  const oldOverflow = document.body.style.overflow;
  const key = e => { if(e.key === "Escape"){ e.stopPropagation(); close(); } };
  let timer = 0;
  const close = () => {
    if(!w.isConnected) return;
    w.remove(); clearInterval(timer); document.body.style.overflow = oldOverflow; document.removeEventListener("keydown", key, true); removeEventListener("hashchange", close);
    if(!document.querySelector(".jfete")){ if(!typing()) render(); }
  };
  document.addEventListener("keydown", key, true); addEventListener("hashchange", close);
  document.body.style.overflow = "hidden";
  document.body.append(w);
  $(".jb-x").focus({preventScroll:true});
  read(); timer = setInterval(() => { if(document.visibilityState === "visible") read(); }, 12000);
}

const FETE_CSS = `
.jfete{position:fixed; inset:0; z-index:40; overflow:hidden; color:#fff; font-family:Figtree,system-ui,sans-serif; touch-action:manipulation; user-select:none; -webkit-user-select:none;
  background:radial-gradient(120% 80% at 50% 8%,#3b1a66 0%,#170c3a 45%,#070418 100%); animation:jfIn .5s ease}
.jfete button{font:inherit; color:inherit; cursor:pointer; -webkit-tap-highlight-color:transparent}
.jf-sky,.jfete canvas,.jf-balloons{position:absolute; inset:0; width:100%; height:100%; pointer-events:none}
.jf-balloons{z-index:1; overflow:hidden} .jfete canvas.jf-conf{z-index:4}
.jf-sky i{position:absolute; width:var(--s); height:var(--s); border-radius:50%; background:#fff; animation:jfTwinkle 2.4s ease-in-out var(--d) infinite}
.jf-beam{position:absolute; bottom:-10%; width:34vmax; height:130%; transform-origin:50% 100%; clip-path:polygon(46% 100%,54% 100%,100% 0,0 0); background:linear-gradient(0deg,#ffd16630,transparent 80%); animation:jfSweep 7s ease-in-out infinite alternate}
.jf-beam.b1{left:-14vmax} .jf-beam.b2{right:-14vmax; animation-delay:-3.5s; animation-direction:alternate-reverse; background:linear-gradient(0deg,#ff6fb52c,transparent 80%)}
.jf-top{position:absolute; z-index:6; top:calc(10px + env(safe-area-inset-top)); right:12px; display:flex; gap:8px}
.jf-ico{width:44px; height:44px; border-radius:50%; border:1px solid #fff3; background:#0006; font-size:1.1rem}
.jf-intro{position:absolute; inset:0; z-index:3; display:flex; flex-direction:column; align-items:center; justify-content:center; padding:24px; text-align:center}
.jf-hush{margin:0; font-family:Fraunces,Georgia,serif; font-size:clamp(2.2rem,11vw,3.6rem); font-weight:700; color:#ffe3a1; animation:jfUp .8s ease both}
.jf-hush2{margin:.4rem 0 3vh; font-size:1.15rem; opacity:.9; animation:jfUp .8s .7s ease both}
.jf-gift{position:relative; background:none; border:0; padding:50px 40px 0; display:flex; flex-direction:column; align-items:center; gap:34px; animation:jfPop .8s 1.3s cubic-bezier(.2,1.6,.4,1) both}
.jf-gift b{font-size:1.2rem; padding:12px 26px; border-radius:99px; background:linear-gradient(90deg,#ffbf47,#ffe9a8,#ffbf47); background-size:200% 100%; color:#3a2200; animation:jfShine 2s linear infinite}
.jf-rays{position:absolute; left:50%; top:130px; width:420px; height:420px; margin:-210px; border-radius:50%; z-index:-1; background:repeating-conic-gradient(#ffd16638 0 8deg,transparent 8deg 24deg); -webkit-mask:radial-gradient(circle,#000 20%,transparent 68%); mask:radial-gradient(circle,#000 20%,transparent 68%); animation:jfSpin 16s linear infinite}
.jf-box{position:relative; width:170px; height:160px; display:block; filter:drop-shadow(0 18px 30px #0009); animation:jfWobble 2.2s ease-in-out infinite; transform-origin:50% 100%}
.jf-box i{position:absolute; display:block; border-radius:10px}
.jf-box .body{left:10px; bottom:0; width:150px; height:112px; background:linear-gradient(90deg,transparent 63px,#ffd166 63px 87px,transparent 87px),linear-gradient(160deg,#ff4d6d,#b3123a)}
.jf-box .lid{left:0; top:14px; width:170px; height:40px; background:linear-gradient(90deg,transparent 73px,#ffd166 73px 97px,transparent 97px),linear-gradient(160deg,#ff6b85,#c81b45); box-shadow:0 6px 8px #0004}
.jf-box .lid u{position:absolute; left:45px; bottom:36px; width:80px; height:34px; background:radial-gradient(ellipse at 28% 60%,transparent 7px,#ffd166 8px 17px,transparent 18px),radial-gradient(ellipse at 72% 60%,transparent 7px,#ffd166 8px 17px,transparent 18px)}
.jf-gift.shake .jf-box{animation:jfShake .16s linear infinite}
.jfete.counting .jf-intro{opacity:0; transform:scale(1.25); transition:opacity .5s,transform .5s; pointer-events:none}
.jf-count{position:absolute; inset:0; z-index:5; display:grid; place-items:center; pointer-events:none}
.jf-count b{font-family:Fraunces,Georgia,serif; font-size:min(55vw,16rem); color:#ffe3a1; text-shadow:0 0 50px #ffbf47; animation:jfNum .65s ease-out both}
.jf-count b:nth-child(1){grid-area:1/1}
.jfete.sky .jf-intro{display:none}
.jfete.sky{animation:jfQuake .5s}
.jf-show{position:absolute; inset:0; z-index:2; display:none; overflow-y:auto; overscroll-behavior:contain; pointer-events:none}
.jf-cake,.jf-actions > *{pointer-events:auto}
.jfete.show .jf-show{display:flex}
.jf-in{margin:auto; width:100%; max-width:460px; padding:calc(58px + env(safe-area-inset-top)) 16px calc(18px + env(safe-area-inset-bottom)); display:flex; flex-direction:column; align-items:center; text-align:center; gap:min(1.8vh,16px)}
.jf-face{position:relative; width:min(34vw,19vh,170px); aspect-ratio:1; flex:none; animation:jfPop .9s cubic-bezier(.2,1.7,.4,1) both}
.jf-face img,.jf-letter{position:absolute; inset:7px; width:calc(100% - 14px); height:calc(100% - 14px); border-radius:50%; object-fit:cover}
.jf-letter{display:grid; place-items:center; background:linear-gradient(135deg,#ff4d6d,#c58bff); font-family:Fraunces,Georgia,serif; font-size:min(15vw,9vh,4.4rem); font-weight:700}
.jf-ring{position:absolute; inset:0; border-radius:50%; background:conic-gradient(#ffd166,#ff4d6d,#c58bff,#52b6ff,#4cd9a0,#ffd166); box-shadow:0 0 45px #ffbf4799; animation:jfSpin 5s linear infinite}
.jf-crown{position:absolute; left:50%; top:-.62em; font-size:min(13vw,7.5vh,3.8rem); transform:translateX(-50%) rotate(-6deg); animation:jfCrown 1s .7s cubic-bezier(.3,1.8,.5,1) both; filter:drop-shadow(0 4px 6px #0008)}
.jfete h1{margin:0; width:100%; font-family:Fraunces,Georgia,serif; line-height:1.05; color:#fff}
.jf-sub{display:block; font-size:clamp(1.35rem,7vw,2.1rem); font-weight:600}
.jf-word{display:inline-block; white-space:nowrap}
.jf-l{display:inline-block; animation:jfDrop .7s calc(.3s + var(--i) * .055s) cubic-bezier(.3,1.7,.5,1) both}
.jf-name{display:block; font-size:clamp(3rem,19vw,5.6rem); font-weight:900; overflow-wrap:anywhere; padding:0 4px .08em;
  background:linear-gradient(100deg,#ffbf47 0%,#fff6c9 22%,#ffbf47 40%,#ff8fd0 60%,#fff6c9 78%,#ffbf47 100%); background-size:250% 100%; -webkit-background-clip:text; background-clip:text; color:transparent;
  filter:drop-shadow(0 4px 18px #ffbf4766); animation:jfPop 1s 1.4s cubic-bezier(.2,1.7,.4,1) both,jfShine 3.5s 2.4s linear infinite}
.jf-cakewrap{width:100%; animation:jfUp .8s 1.9s ease both}
.jf-cake{width:min(86vw,34vh,320px); height:auto; overflow:visible}
.jf-candle{cursor:pointer; outline:none} .jf-candle:focus-visible rect:first-child{stroke:#fff; stroke-width:2}
.jf-flame{transform-box:fill-box; transform-origin:50% 90%; animation:jfFlame .5s var(--d) ease-in-out infinite alternate; transition:opacity .15s}
.jf-smoke{fill:#cfd3e6; opacity:0}
.jf-candle.off .jf-flame{opacity:0; animation:none}
.jf-candle.off .jf-smoke{animation:jfSmoke 1.6s ease-out forwards}
.jf-hint{margin:2px 0 0; font-weight:700; color:#ffe3a1; min-height:1.4em}
.jf-actions{width:100%; display:flex; flex-direction:column; gap:10px; animation:jfUp .8s 2.4s ease both}
.jf-row{display:flex; gap:10px} .jf-row > *{flex:1}
.jf-btn{min-height:50px; width:100%; padding:10px 16px; border-radius:16px; border:0; font-weight:800; background:linear-gradient(90deg,#ffbf47,#ffe9a8); box-shadow:0 8px 24px #ffbf4755}
.jfete .jf-btn{color:#3a2200}
.jfete .jf-btn.ghost{background:#ffffff1c; border:1px solid #ffffff55; color:#fff; box-shadow:none}
.jf-msg{margin:0; padding:12px 14px; border-radius:16px; background:#ffffff1c; font-weight:700}
.jf-bal{position:absolute; bottom:-150px; width:62px; height:140px; padding:0; border:0; background:none; pointer-events:auto; transform:scale(var(--s)); animation:jfRise var(--t) linear var(--dl) forwards}
.jf-bal i{position:absolute; left:3px; top:0; width:56px; height:68px; border-radius:50% 50% 50% 50%/46% 46% 54% 54%; background:radial-gradient(circle at 32% 28%,#fff9 0 6px,transparent 16px),var(--c); box-shadow:inset -8px -10px 16px #0003; animation:jfSway 3s ease-in-out infinite alternate}
.jf-bal i::before{content:""; position:absolute; left:50%; bottom:-7px; margin-left:-6px; border:6px solid transparent; border-bottom-color:var(--c); border-top:0}
.jf-bal i::after{content:""; position:absolute; left:50%; top:74px; width:1.5px; height:60px; background:#ffffff66}
.jf-bal.pop i{animation:jfBang .2s ease-out forwards}
.jfete.calm *{animation:none !important; transition:none !important}
.jfete.calm .jf-sky,.jfete.calm .jf-intro,.jfete.calm [data-jf="sound"]{display:none}
@media (max-height:700px){ .jf-in{gap:6px; padding-top:calc(16px + env(safe-area-inset-top))} .jf-face{width:14vh} .jf-letter{font-size:7vh} .jf-crown{font-size:6vh} .jf-name{font-size:clamp(2.6rem,15vw,4rem)} .jf-sub{font-size:1.3rem} .jf-cake{width:min(70vw,27vh)} .jf-hint{font-size:.9rem} .jf-btn{min-height:44px; font-size:.95rem} .jf-actions{gap:6px} }
.jfete .jf-btn.book{background:linear-gradient(90deg,#ff8fd0,#ffc2e6)}
.jbook{position:fixed; inset:0; z-index:45; overflow-y:auto; overscroll-behavior:contain; background:#1a0e33ee; animation:jfIn .3s ease; font-family:Figtree,system-ui,sans-serif}
.jb-in{position:relative; max-width:480px; min-height:calc(100% - 24px); margin:12px auto; padding:20px 16px calc(28px + env(safe-area-inset-bottom)); border-radius:22px; color:#3a2a20;
  background:linear-gradient(90deg,#e7d3ac,#fff8e8 26px,#fffaf0); box-shadow:0 20px 50px #0008; border-left:10px solid #8d1b3d}
@media (max-width:500px){ .jb-in{margin:12px 10px} }
.jb-x{position:absolute; right:10px; top:10px; width:44px; height:44px; border-radius:50%; border:1px solid #0002; background:#fff; color:#3a2a20; font:inherit; font-size:1.1rem; cursor:pointer}
.jbook header{text-align:center; padding:6px 40px 12px} .jbook header span{font-size:2.4rem}
.jbook h2{margin:4px 0; font-family:Fraunces,Georgia,serif; font-size:1.7rem; line-height:1.15; text-transform:none; letter-spacing:0; color:#8d1b3d}
.jbook h2::before{content:none !important}
.jbook header p{margin:0; font-size:.9rem; opacity:.65}
.jb-write form{display:flex; flex-direction:column; gap:8px; margin:0 0 14px}
.jb-write label{font-weight:800}
.jbook textarea,.jbook input{width:100%; box-sizing:border-box; font:inherit; font-size:1.05rem; padding:12px; border-radius:14px; border:2px solid #d9c49a; background:#fff; color:#3a2a20; margin:0}
.jbook .jf-btn{min-height:50px; width:100%; border:0; border-radius:16px; font:inherit; font-weight:800; cursor:pointer; color:#3a2200; background:linear-gradient(90deg,#ffbf47,#ffe9a8)}
.jb-err{margin:0 0 10px; padding:10px 12px; border-radius:12px; background:#fde4e4; color:#8a1020; font-weight:700}
.jb-count{margin:6px 0 10px; text-align:center; font-weight:800; color:#8d1b3d}
.jb-list{list-style:none; margin:0; padding:0; display:flex; flex-direction:column; gap:14px}
.jb-list li{padding:14px 16px; border-radius:6px 16px 8px 14px; background:#fff; box-shadow:0 3px 10px #5a3a1a2b; transform:rotate(var(--r)); overflow-wrap:anywhere}
.jb-list li > p{margin:0; font-family:Fraunces,Georgia,serif; font-size:1.15rem; line-height:1.4; white-space:pre-line}
.jb-list li > b{display:block; text-align:right; margin-top:6px; color:#8d1b3d}
.jb-list li > p.jb-ans{margin-top:8px; padding-top:8px; border-top:1px dashed #d9c49a; font-family:inherit; font-size:.98rem}
.jb-small{min-height:40px; margin-top:8px; padding:6px 14px; border-radius:99px; border:1px solid #c9ab74; background:#fff6e0; color:#3a2a20; font:inherit; font-weight:700; cursor:pointer}
.jb-small.quiet{background:none; border:0; text-decoration:underline; font-weight:600; opacity:.7}
.jb-reply{display:flex; gap:8px; align-items:flex-end; margin-top:8px} .jb-reply input{flex:1; min-width:0; padding:8px 10px}
@keyframes jfIn{from{opacity:0}}
@keyframes jfTwinkle{50%{opacity:.15}}
@keyframes jfSweep{from{transform:rotate(-24deg)} to{transform:rotate(30deg)}}
@keyframes jfUp{from{opacity:0; transform:translateY(24px)}}
@keyframes jfPop{from{opacity:0; transform:scale(.2)}}
@keyframes jfShine{to{background-position:-250% 0}}
@keyframes jfSpin{to{transform:rotate(360deg)}}
@keyframes jfWobble{0%,60%,100%{transform:none} 66%{transform:rotate(-7deg)} 72%{transform:rotate(6deg)} 78%{transform:rotate(-4deg)} 84%{transform:translateY(-12px)}}
@keyframes jfShake{25%{transform:translateX(-5px) rotate(-4deg) scale(1.06)} 75%{transform:translateX(5px) rotate(4deg) scale(1.06)}}
@keyframes jfNum{0%{opacity:0; transform:scale(2.4)} 30%{opacity:1; transform:scale(1)} 100%{opacity:0; transform:scale(.7)}}
@keyframes jfQuake{20%{transform:translate(-7px,5px)} 40%{transform:translate(6px,-6px)} 60%{transform:translate(-4px,-3px)} 80%{transform:translate(3px,3px)}}
@keyframes jfDrop{from{opacity:0; transform:translateY(-60px) rotate(-30deg) scale(1.8)}}
@keyframes jfCrown{from{opacity:0; transform:translate(-50%,-220px) rotate(140deg)}}
@keyframes jfFlame{from{transform:scale(1,1) rotate(-3deg)} to{transform:scale(.9,1.14) rotate(3deg)}}
@keyframes jfSmoke{0%{opacity:.8} 100%{opacity:0; transform:translateY(-34px)}}
@keyframes jfRise{to{translate:0 calc(-100vh - 320px)}}
@keyframes jfSway{from{transform:rotate(-7deg)} to{transform:rotate(7deg)}}
@keyframes jfBang{to{transform:scale(1.7); opacity:0}}
`;
