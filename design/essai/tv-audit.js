/* Audit de lisibilité de la télé (à charger dans /tv.html via le banc : fetch("/_audit.js")). tvAudit() : un écran ; tvRunAudit() : tous les écrans. */
window.tvAudit = function(){
  const cv = document.createElement("canvas").getContext("2d", {willReadFrequently: true});
  const rgba = c => { cv.clearRect(0, 0, 1, 1); cv.fillStyle = "#000"; cv.fillStyle = c; cv.fillRect(0, 0, 1, 1); const d = cv.getImageData(0, 0, 1, 1).data; return [d[0], d[1], d[2], d[3] / 255]; };
  const lum = ([r, g, b]) => { const f = v => { v /= 255; return v <= .03928 ? v / 12.92 : Math.pow((v + .055) / 1.055, 2.4); }; return .2126 * f(r) + .7152 * f(g) + .0722 * f(b); };
  const cr = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + .05) / (Math.min(x, y) + .05); };
  const st = document.getElementById("stage"), stBg = rgba(getComputedStyle(st).backgroundColor), sr = st.getBoundingClientRect(), out = [], seen = new Set();
  const bgOf = el => { for(let e = el; e && e !== document.body; e = e.parentElement){ const c = rgba(getComputedStyle(e).backgroundColor); if(c[3] > .85) return c.slice(0, 3); } return stBg.slice(0, 3); };
  const nodes = [], walk = root => { const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT); for(let n; n = w.nextNode();) if(n.textContent.trim()) nodes.push(n); };
  walk(document.getElementById("view")); const tk = document.getElementById("tick"), tickOn = st.dataset.t === "1"; if(tickOn) walk(tk);
  for(const n of nodes){
    const el = n.parentElement; if(seen.has(el)) continue; seen.add(el);
    if(el.closest(".flap")) continue;
    if(el.closest(".wdc,.wband,.wav,.wcard .yr,.wcard .ft") || /^[\p{Extended_Pictographic}\u200d\ufe0f\s]+$/u.test(n.textContent) || getComputedStyle(el).textOverflow === "ellipsis") continue;   // décor, avatars, emojis seuls, textes coupés par « … » exprès                       // plaques qui roulent : colonnes hors cadre par construction
    const cs = getComputedStyle(el); if(cs.visibility === "hidden") continue;
    const r = el.getBoundingClientRect(); if(r.width < 2) continue;
    let op = 1; for(let e = el; e && e !== st; e = e.parentElement) op *= +getComputedStyle(e).opacity;
    if(op < .02) continue;
    const fg = rgba(cs.color), bg = bgOf(el), ratio = cr(fg.slice(0, 3), bg), fs = parseFloat(cs.fontSize), fw = parseInt(cs.fontWeight) || 400, big = fs >= 56 || (fs >= 44 && fw >= 700);
    const outside = !el.closest("#tick") && (r.left < sr.left - 2 || r.right > sr.right + 2 || r.top < sr.top - 2 || r.bottom > sr.bottom + 2);
    const clipped = cs.overflow !== "visible" && el.scrollWidth > el.clientWidth + 2;
    const issues = [];
    if(ratio < (big ? 3 : 4.5)) issues.push("contraste " + ratio.toFixed(1));
    if(op < .9 && op > .1) issues.push("opacité " + op.toFixed(2));
    if(fs < 40 && !el.closest(".av")) issues.push("petit " + Math.round(fs) + "px");
    if(outside) issues.push("hors écran"); if(clipped) issues.push("coupé");
    if(issues.length) out.push(n.textContent.trim().slice(0, 28) + " [" + Math.round(fs) + "px] " + issues.join(", "));
  }
  return out;
};
window.tvRunAudit = async function(){
  const sleep = ms => new Promise(r => setTimeout(r, ms)), res = {};
  const ctl = (a, args = {}) => tvApi("noel_soiree_control", {p_group: tvR.group, p_action: a, p_args: args});
  const snap = async (label, wait = 2400) => { tvV = null; await sleep(wait); res[label] = [...new Set(tvAudit())]; };
  await ctl("screen", {screen: "antenne"});
  for(let i = 0; i < 8; i++){ await sleep(400); tvSkew += 15000; tvKey = ""; tvDraw(); await sleep(1700); res["antenne#" + i] = [...new Set(tvAudit())]; }
  await ctl("screen", {screen: "repas"}); await snap("repas");
  await ctl("screen", {screen: "transition"}); await snap("annonce");
  for(const g of ["blind", "demi", "stars", "qdlf"]){
    await ctl("open", {game: g}); await snap(g + ":1");
    for(let k = 2; k <= (g === "demi" ? 4 : 4); k++){ await ctl("next"); await snap(g + ":" + k, 2000); }
    await ctl("screen", {screen: "antenne"});
  }
  await ctl("reveal_begin"); await snap("reveal:0"); await ctl("reveal_next"); await snap("reveal:1"); await ctl("reveal_next"); await snap("reveal:2");
  await ctl("screen", {screen: "classement"}); await snap("classement", 3200);
  await ctl("screen", {screen: "podium"}); await snap("podium", 9000);
  return Object.fromEntries(Object.entries(res).filter(([, v]) => v.length));
};

window.tvRunAuditW = async function(){
  const sleep = ms => new Promise(r => setTimeout(r, ms)), res = {};
  for(let n = 0; n < tvWS.length; n++){
    await tvApi("noel_soiree_control", {p_group: tvR.group, p_action: "wrapped_scene", p_args: {scene: n}}); tvV = null; await sleep(2200);
    const r = [...new Set(tvAudit())]; if(r.length) res["scène " + n] = r;
  }
  return res;
};
