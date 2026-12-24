// Vieux téléphones : 1) contrôle que le code de la page se lit dès ES2018 (iOS 12, Android de 2018) : node design/essai/vieux.mjs (acorn doit être installé ou dans le cache npx)
// 2) vieillir(html) : la page telle qu'un Safari d'iOS 12 la verrait (styles qu'il ne connaît pas retirés, fonctions absentes). Utilisé par soiree-lan.mjs (/_go?…&vieux=1).
import { readFileSync, readdirSync } from "node:fs";
import { createRequire } from "node:module";
import { homedir } from "node:os";
import { pathToFileURL } from "node:url";

const RULE = /:has\(|:is\(|:where\(|:focus-visible/, DECL = /(^|[^-\w])(clamp|min|max)\(|color-mix\(|\d(dvh|svh|lvh|cqw|cqi)\b|conic-gradient\(/;
const PROP = /^\s*(inset|aspect-ratio|accent-color|text-wrap|container(-type|-name)?|translate|rotate|scale)\s*:/;
export function vieuxCss(css) {
  css = css.replace(/\/\*[\s\S]*?\*\//g, "");
  let out = "", i = 0;
  while (i < css.length) {
    let j = i, q = ""; for (; j < css.length; j++) { const c = css[j]; if (q) { if (c === q) q = ""; } else if (c === '"' || c === "'") q = c; else if (c === "{" || c === ";" && !css.slice(i, j).includes("{")) break; }
    if (css[j] !== "{") { out += css.slice(i, j + 1); i = j + 1; continue; }
    const sel = css.slice(i, j); let k = j + 1, n = 1; q = "";
    for (; k < css.length && n; k++) { const c = css[k]; if (q) { if (c === q) q = ""; } else if (c === '"' || c === "'") q = c; else if (c === "{") n++; else if (c === "}") n--; }
    const body = css.slice(j + 1, k - 1); i = k;
    if (/^\s*@(media|supports)/.test(sel)) { if (!/@supports[^{]*(has|color-mix)/.test(sel)) out += sel + "{" + vieuxCss(body) + "}"; }
    else if (/^\s*@/.test(sel)) { if (!/@(container|layer|property)/.test(sel)) out += sel + "{" + body + "}"; }
    else if (!RULE.test(sel)) {   // une déclaration avec var() est gardée puis annulée : ici on retire, l'effet est le même
      const D = []; let d = "", p = 0, s = ""; for (const c of body) { if (s) { if (c === s) s = ""; } else if (c === '"' || c === "'") s = c; else if (c === "(") p++; else if (c === ")") p--; if (c === ";" && !p && !s) { D.push(d); d = ""; } else d += c; } D.push(d);
      out += sel + "{" + D.filter(x => x.trim() && !DECL.test(x) && !PROP.test(x)).join(";") + "}";
    }
  }
  return out;
}
const OLD = `<script>(function(){ var w=window;
  try{ delete AbortSignal.timeout; }catch(e){} delete Array.prototype.flat; delete Array.prototype.flatMap; delete Object.fromEntries; delete w.PointerEvent; delete w.createImageBitmap; delete Element.prototype.toggleAttribute;
  delete String.prototype.replaceAll; delete String.prototype.at; delete Array.prototype.at; delete w.structuredClone; delete Element.prototype.replaceChildren; delete Promise.allSettled; delete Promise.any; delete w.IntersectionObserver; delete w.ResizeObserver;
  ["wakeLock","vibrate","share","clipboard","deviceMemory"].forEach(function(k){ try{ delete Navigator.prototype[k]; }catch(e){} });
  var si=Element.prototype.scrollIntoView; Element.prototype.scrollIntoView=function(){ si.call(this,true); };
  w.__err=[]; w.addEventListener("error",function(e){ w.__err.push(String(e.message)); }); w.addEventListener("unhandledrejection",function(e){ w.__err.push("promesse : "+(e.reason&&e.reason.message)); });
  var ce=console.error; console.error=function(){ w.__err.push([].slice.call(arguments).join(" ")); ce.apply(console,arguments); };
  setInterval(function(){ document.documentElement.classList.add("nogap"); document.querySelectorAll("#app *, body > *").forEach(function(e){ if(e.style.gap!=="0px" && /flex/.test(getComputedStyle(e).display)) e.style.gap="0px"; }); },150);
})()</script>`;
export const vieillir = html => html.replace("<script>", () => OLD + "<script>").replace(/<style([^>]*)>([\s\S]*?)<\/style>/g, (m, a, c) => `<style${a}>${vieuxCss(c)}</style>`);
export const vieuxJs = js => js.replace(/(const SOI_CSS = `)([\s\S]*?)(`;)/, (m, a, c, z) => a + vieuxCss(c) + z);

if (import.meta.url === pathToFileURL(process.argv[1] || "").href) {
  let acorn; const req = createRequire(import.meta.url);
  try { acorn = req("acorn"); } catch { const d = homedir() + "/.npm/_npx/"; for (const x of readdirSync(d)) try { acorn = req(d + x + "/node_modules/acorn"); break; } catch { /* suivant */ } }
  if (!acorn) { console.log("acorn introuvable"); process.exit(2); }
  const src = { "index.html": [...readFileSync("site/index.html", "utf8").matchAll(/<script(?![^>]*src)(?![^>]*json)[^>]*>([\s\S]*?)<\/script>/g)].map(m => m[1]).join("\n;\n"), "soiree.js": readFileSync("site/soiree.js", "utf8") };
  let bad = 0;
  for (const [f, c] of Object.entries(src)) {
    try { acorn.parse(c, { ecmaVersion: 2018 }); console.log("ok", f, "se lit dès ES2018"); } catch (e) { bad++; console.log("ÉCHEC", f, e.message, "|", c.slice(Math.max(0, e.pos - 40), e.pos + 40)); }
    for (const [re, t] of [[/\(\?<[=!]/, "(?<= ou (?<! dans une expression (Safari 16.4)"], [/\.(replaceAll|at|findLast|toSorted|replaceChildren)\(/, "fonction récente"], [/structuredClone|Object\.hasOwn|Promise\.(any|allSettled)|randomUUID/, "fonction récente"]]) { const m = re.exec(c); if (m) { bad++; console.log("ÉCHEC", f, t, "|", c.slice(m.index - 40, m.index + 40)); } }
  }
  const css = /const SOI_CSS = `([\s\S]*?)`;/.exec(src["soiree.js"])[1].replace(/\/\*[\s\S]*?\*\//g, "");
  if (RULE.test(css)) { bad++; console.log("ÉCHEC soiree.js : sélecteur récent"); }
  process.exit(bad ? 1 : 0);
}
