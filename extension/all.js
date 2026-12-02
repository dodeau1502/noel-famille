// Relevé groupé : ouvre les pages de la liste dans le navigateur du propriétaire (à sa demande seulement), lit les prix, puis enregistre
// ceux qu'il a cochés. Un prix différent de l'ancien n'est jamais coché d'office : la lecture peut prendre une autre déclinaison
// ou ignorer une remise.
import { eur, readingsFor, readingFrom, offersAfter } from "./lib.js";
import { api, store, rpc } from "./api.js";

const $ = id => document.getElementById(id);
const sleep = ms => new Promise(r => setTimeout(r, ms));
const AT_ONCE = 3, TIMEOUT = 25000;
let cfg = {}, results = [];

async function readTab(url) {
  let tab;
  try {
    tab = await api.tabs.create({ url, active: false });
    const end = Date.now() + TIMEOUT;
    let last = null;
    while (Date.now() < end) {
      await sleep(1500);
      const t = await api.tabs.get(tab.id);
      try {
        const [r] = await api.scripting.executeScript({ target: { tabId: tab.id }, func: extractPage });
        last = (r && r.result) || last;
      } catch (e) { /* page pas encore lisible */ }
      if (t.status === "complete" && last && last.price != null) break;   // certains sites affichent le prix après le chargement
    }
    return last;
  } finally {
    if (tab) await api.tabs.remove(tab.id).catch(() => {});
  }
}

function row(item) {
  const li = document.createElement("li"), label = document.createElement("label"), box = document.createElement("input");
  const name = document.createElement("span"), state = document.createElement("small"), link = document.createElement("a");
  label.className = "check"; box.type = "checkbox"; box.disabled = true;
  name.textContent = `${item.title} · ${item.store}`;
  state.textContent = `Enregistré : ${eur(item.old)}. En attente…`;
  link.href = item.url; link.target = "_blank"; link.rel = "noopener"; link.textContent = "Voir la page";
  name.append(state, link); label.append(box, name); li.append(label); $("rows").append(li);
  return { box, state };
}

async function run() {
  $("rows").textContent = ""; $("msg").textContent = ""; $("save").hidden = true; results = [];
  const d = await rpc(cfg, "noel_get", { p_code: cfg.code });
  if (d.role !== "owner") throw new Error("Le code propriétaire est refusé.");
  const queue = readingsFor(d.gifts).map(item => ({ item, ui: row(item) }));
  if (!queue.length) { $("msg").textContent = "Aucune page à relever."; return; }
  let next = 0;
  await Promise.all(Array.from({ length: AT_ONCE }, async () => {
    while (next < queue.length) {
      const { item, ui } = queue[next++];
      ui.state.textContent = `Enregistré : ${eur(item.old)}. Lecture…`;
      let r = null;
      try { r = readingFrom(item, await readTab(item.url)); } catch (e) { /* page en échec : signalée ci-dessous */ }
      if (!r) { ui.state.textContent = `Prix non lu (${eur(item.old)} conservé). Ouvre la page et mets-le à jour à la main.`; continue; }
      ui.state.textContent = r.same ? `Inchangé : ${eur(r.price)}${r.stockOut ? ", rupture" : ""}`
        : `À vérifier : ${eur(item.old)} → ${eur(r.price)}${r.stockOut ? ", rupture" : ""}`;
      ui.box.disabled = false; ui.box.checked = r.same;
      results.push({ ...r, box: ui.box });
    }
  }));
  $("save").hidden = !results.length;
}

$("go").addEventListener("click", async () => {
  // Autorisation de lire les pages ouvertes : à demander directement dans le clic, avant tout « await »
  const asking = api.permissions.request({ origins: ["https://*/*"] });
  $("go").disabled = true;
  try {
    if (!(await asking)) throw new Error("Sans cette autorisation, l'extension ne peut pas lire les pages.");
    cfg = await store.get();
    if (!cfg.site || !cfg.code || !cfg.key) throw new Error("Renseigne d'abord les réglages de l'extension.");
    await run();
  } catch (e) { $("msg").textContent = e.message; }
  $("go").disabled = false;
});

$("save").addEventListener("click", async () => {
  const picked = results.filter(r => r.box.checked);
  if (!picked.length) { $("msg").textContent = "Coche au moins un prix."; return; }
  $("save").disabled = true; $("go").disabled = true; $("msg").textContent = "Enregistrement…";
  try {
    const d = await rpc(cfg, "noel_get", { p_code: cfg.code });     // relu juste avant d'écrire
    if (d.role !== "owner") throw new Error("Le code propriétaire est refusé.");
    let n = 0;
    for (const g of d.gifts || []) {
      const mine = picked.filter(r => r.giftId === g.id);
      const offers = mine.length && offersAfter(g, mine);
      if (!offers) continue;
      await rpc(cfg, "noel_edit_offers", { p_code: cfg.code, p_id: g.id, p_offers: offers });
      n += mine.length;
    }
    $("msg").textContent = `${n} prix enregistré(s), datés d'aujourd'hui.`;
    $("save").hidden = true;
  } catch (e) { $("msg").textContent = e.message; }
  $("save").disabled = false; $("go").disabled = false;
});
