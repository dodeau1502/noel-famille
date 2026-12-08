// Pilote commun des essais : lance le banc (serve.mjs) et le Chrome de la machine sans fenêtre, piloté par son protocole de débogage.
// Aucun téléchargement. Utilisé par captures.mjs et controles.mjs.
import {spawn} from "node:child_process"; import fs from "node:fs"; import path from "node:path"; import os from "node:os"; import {fileURLToPath} from "node:url";
export const HERE = path.dirname(fileURLToPath(import.meta.url));
export const sleep = ms => new Promise(r => setTimeout(r, ms));
export const W = {tel:[390, 844], pc:[1280, 820]};
const CHROME = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const FAR = () => String(Date.now() + 864e6);   // « déjà vu » pour 10 jours (ouvertures une fois par 24 h)

export async function start({port = 8890, dbg = 9333} = {}){
  const BASE = `http://127.0.0.1:${port}`;
  const server = spawn(process.execPath, [path.join(HERE, "serve.mjs")], {env:{...process.env, PORT:String(port)}, stdio:"ignore"});
  const prof = fs.mkdtempSync(path.join(os.tmpdir(), "noel-essai-"));
  const chrome = spawn(CHROME, ["--headless=new", `--remote-debugging-port=${dbg}`, `--user-data-dir=${prof}`, "--no-first-run", "--no-default-browser-check",
    "--hide-scrollbars", "--force-color-profile=srgb", "--lang=fr-FR", "about:blank"], {stdio:"ignore"});
  const stop = () => { try{ chrome.kill(); }catch(e){} try{ server.kill(); }catch(e){} try{ fs.rmSync(prof, {recursive:true, force:true}); }catch(e){} };
  process.on("exit", stop); process.on("SIGINT", () => process.exit(1));
  let ws, seq = 0; const pending = new Map(), errors = [];
  for(let i = 0; i < 60 && !ws; i++){ try{ const t = await (await fetch(`http://127.0.0.1:${dbg}/json/list`)).json(); const p = t.find(x => x.type === "page"); if(p) ws = new WebSocket(p.webSocketDebuggerUrl); }catch(e){} if(!ws) await sleep(200); }
  if(!ws) throw new Error("Chrome ne répond pas");
  await new Promise(r => ws.addEventListener("open", r, {once:true}));
  ws.addEventListener("message", e => { const m = JSON.parse(e.data);
    if(m.id && pending.has(m.id)){ const [ok, ko] = pending.get(m.id); pending.delete(m.id); m.error ? ko(new Error(m.error.message)) : ok(m.result); }
    if(m.method === "Runtime.exceptionThrown") errors.push(m.params.exceptionDetails.exception?.description?.split("\n")[0] || m.params.exceptionDetails.text);
    if(m.method === "Runtime.consoleAPICalled" && m.params.type === "error") errors.push(m.params.args.map(a => a.value ?? a.description).join(" ").slice(0, 200));
  });
  // Délai maximal : une commande restée sans réponse (Chrome qui décroche) échoue au lieu de bloquer tout l'essai
  const send = (method, params = {}) => new Promise((ok, ko) => { const id = ++seq;
    const t = setTimeout(() => { if(pending.has(id)){ pending.delete(id); ko(new Error("Chrome ne répond pas : " + method)); } }, 30000);
    pending.set(id, [v => { clearTimeout(t); ok(v); }, e => { clearTimeout(t); ko(e); }]); ws.send(JSON.stringify({id, method, params})); });
  await send("Page.enable"); await send("Runtime.enable"); await send("Network.enable"); await send("Network.setBypassServiceWorker", {bypass:true});
  for(let i = 0; i < 50; i++){ try{ await fetch(BASE + "/_vide"); break; }catch(e){ await sleep(100); } }
  const evaluate = async expr => { const r = await send("Runtime.evaluate", {expression:expr, awaitPromise:true, returnByValue:true});
    if(r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description || r.exceptionDetails.text); return r.result.value; };
  const nav = async url => { await send("Page.navigate", {url}); await sleep(250); for(let i = 0; i < 40; i++){ if(await evaluate("document.readyState").catch(() => "") === "complete") break; await sleep(100); } };
  const viewport = (w, h, mobile) => send("Emulation.setDeviceMetricsOverride", {width:w, height:h, deviceScaleFactor:1, mobile});
  // Ouvre une page du site comme un appareil donné : scénario du banc, taille, thème, stockage local (fenêtres d'arrivée déjà vues)
  async function open({sc = {}, styles = {}, route = "", w = "tel", theme = "light", out = false, gate = false, ls = {}, ready = true, settle = 1200} = {}){
    const [vw, vh] = W[w];
    await fetch(BASE + "/_s?" + new URLSearchParams(sc)); await fetch(BASE + "/_maint?on=0");
    for(const [id, style] of Object.entries(styles)) await fetch(BASE + "/_deco", {method:"POST", body:JSON.stringify({id:+id, style})});
    await viewport(vw, vh, w === "tel");
    await send("Emulation.setEmulatedMedia", {features:[{name:"prefers-reduced-motion", value:"reduce"}, {name:"prefers-color-scheme", value:theme === "dark" ? "dark" : "light"}]});
    await nav(BASE + "/_vide");
    const st = {theme, vu:"999", vuf:"*", msgvu:"[1]", nudgeAt:FAR(), tipPhoto:"1", ...(out ? {} : {session:"essai"}), ...ls};
    for(const id of [1, 2, 3, 4, 5, 6, 7]){ if(!gate) st["o_ouv" + id] = FAR(); st["o_dv" + id] = st["o_bd" + id] = FAR(); }
    st.o_jour = st.o_bdme = FAR();
    await evaluate(`localStorage.clear(); sessionStorage.clear(); Object.entries(${JSON.stringify(st)}).forEach(([k, v]) => localStorage.setItem(k, v)); true`);
    errors.length = 0;
    await nav(BASE + "/#" + route);
    if(ready) for(let i = 0; i < 60; i++){ if(await evaluate(`!!document.querySelector("#app") && !document.querySelector("#app .loading, #app .skel") && document.querySelector("#app").children.length > 0`).catch(() => false)) break; await sleep(150); }
    await sleep(settle);
  }
  const closeWindows = () => evaluate(`document.querySelectorAll(".wn").forEach(w => w.remove()); document.getElementById("app").inert = false; document.body.style.overflow = ""; true`);
  return {BASE, send, evaluate, nav, viewport, open, closeWindows, errors, stop};
}
// Petites aides injectées dans la page pour les actions (remplir un champ, toucher un bouton)
export const HELPERS = `const wait = ms => new Promise(r => setTimeout(r, ms));
  const fill = (n, v) => { const i = document.querySelector('[name="' + n + '"]'); if(!i) throw new Error("champ " + n); i.value = v; i.dispatchEvent(new Event("input", {bubbles:true})); i.form.requestSubmit(); };
  const click = s => { const b = document.querySelector(s); if(!b) throw new Error("absent : " + s); b.click(); };`;
