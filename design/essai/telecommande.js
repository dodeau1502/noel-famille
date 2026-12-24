// Une soirée entière jouée en touchant les vrais boutons de la télécommande sur le banc soiree-lan.mjs, dans la page #soiree (administrateur) :
// const s = document.createElement("script"); s.src = "/_telecommande"; document.head.append(s);   puis lire window.TELECO après ~1 min 30.
// TELECO : pour chaque toucher : le bouton touché → ce que la télécommande dit de la télé, le gros bouton suivant ; et les écarts avec ce qui était attendu.
window.TELECO = null;
(async () => {
  const w = ms => new Promise(r => setTimeout(r, ms)), T = await (await fetch("/_tokens")).json(), J = Object.keys(T).filter(k => /^j\d+$/.test(k)), log = [], bad = [];
  const rpc = async (f, b) => (await fetch("/rest/v1/rpc/" + f, {method: "POST", body: JSON.stringify(b)})).json();
  const big = () => (document.querySelector(".soi .next") || {}).textContent, tv = () => (document.querySelector(".soi .tv b") || {}).textContent, st = () => soiAdm.state;
  const fix = async (el, name) => { if(!el){ bad.push("introuvable : " + name); return; } el.click(); if(el.dataset.arm){ await w(120); const e2 = [...document.querySelectorAll("[data-soi]")].find(x => x.dataset.soi === el.dataset.soi); e2.click(); } const v = soiAdm.v; for(let i = 0; i < 30 && soiAdm.v === v; i++) await w(60); await w(250); };
  const find = t => [...document.querySelectorAll(".soi button")].find(b => !b.classList.contains("next") && (b.querySelector("b") || b).textContent.replace(/^[^\wÀ-ÿ+]+/, "").trim() === t) || [...document.querySelectorAll(".soi button")].find(b => b.textContent.includes(t) && !b.classList.contains("next"));
  const see = (t, wantTv, wantBig) => { log.push(t + " → " + tv() + " | " + big()); if(wantTv && !new RegExp(wantTv).test(tv())) bad.push(`${t} : télé « ${tv()} », attendu ${wantTv}`); if(wantBig && !new RegExp(wantBig).test(big())) bad.push(`${t} : gros bouton « ${big()} », attendu ${wantBig}`); };
  const B = async (a, b) => { const t = big(); await fix(document.querySelector(".soi .next"), "gros bouton"); see("[" + t + "]", a, b); }, C = async (t, a, b) => { await fix(find(t), t); see(t, a, b); };
  await C("Ça commence", "Ça commence"); await C("Blind test", "Annonce : Blind test", "Commencer : Blind test"); await B("Blind test", "Voir la réponse");
  await rpc("noel_soiree_answer", {p_token: T[J[0]], p_item: st().game.item, p_step: "main", p_value: {text: "zzz"}}); await w(900); if(!find("Accepter à la main (1)")) bad.push("pas de réponse à accepter");
  await B("Blind test"); for(let i = 0; i < 3 && /bonus|réponse/i.test(big()); i++) await B(); see("après le premier morceau", "", "Morceau suivant");
  // double toucher : un seul pas
  { const n = (soiAdm.items || []).filter(i => i.done).length, b = document.querySelector(".soi .next"); b.click(); b.click(); await w(1200); const n2 = soiAdm.items.filter(i => i.done).length; if(n2 !== n + 1 || st().game.step !== "main") bad.push("double toucher : " + n + " → " + n2 + ", étape " + (st().game || {}).step); see("double toucher", "Blind test", "Voir la réponse"); }
  const cut = st().game.item; await C("Pause", "Pause", "Reprendre : Blind test"); await C("10 min", "Pause"); if(!st().wait.until) bad.push("pause sans fin");
  await B("Blind test", "Voir la réponse"); if(st().game.item !== cut) bad.push("la question coupée par la pause n'est pas revenue");
  for(let i = 0; i < 40 && tv() !== "Classement"; i++) await B(); see("cinq morceaux", "Classement", "Morceau suivant");
  await C("Passer à : 0,1 seconde", "Annonce : 0,1 seconde", "Commencer"); await B("0,1 seconde", "Plus long"); await C("Révéler la chanson", "0,1 seconde", "Morceau suivant"); if(!st().program.find(p => p.key === "blind").done) bad.push("le blind test n'est pas coché au programme");
  await C("Annuler", "0,1 seconde", "Plus long"); await C("À table", "À table", "Reprendre : 0,1 seconde"); if(!st().program.find(p => p.key === "repas").done) bad.push("repas pas coché");
  for(const [t, k] of [["Le plus proche", "proche"], ["Tous pareil", "pareil"], ["Stars", "stars"], ["Qui dans la famille", "qdlf"]]){ await C(t, "Annonce : " + t, "Commencer : " + t); await B(t, "Voir la réponse"); if(st().game.kind !== k) bad.push(k + " : pas lancé"); await B(t); }
  await C("Compte à rebours", "Compte"); await C("Programme", "Programme"); await C("Écran noir", "Écran noir"); await C("Classement", "Classement");
  await C("Révélations", "Annonce : les révélations", "Commencer les révélations"); await B("Révélations", "Réussie"); await B("Révélations", "démasqué"); await B("Révélations", "Personne suivante"); for(let i = 0; i < 45 && tv() === "Révélations"; i++) await B(); see("fin des révélations", "Classement", "Voir le podium");
  await B("Podium", "Lancer le Wrapped"); await B("Wrapped", "Scène suivante"); await B("Wrapped"); await C("◀ Précédente", "Wrapped"); await C("Au revoir", "Au revoir", "Envoyer les cartes"); await B("Au revoir", "Écran noir"); if(!st().cards) bad.push("cartes pas envoyées");
  return {touches: log.length, ecarts: bad, log};
})().then(r => { window.TELECO = r; }, e => { window.TELECO = {casse: String(e && e.stack)}; });
