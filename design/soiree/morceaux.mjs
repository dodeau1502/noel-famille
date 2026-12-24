// Prépare les morceaux du blind test (contenu/morceaux.txt) ou de « 0,1 seconde » (contenu/morceaux-demi.txt), secrets, hors git : cherche chaque titre dans l'API publique d'Apple
// (iTunes Search : extraits officiels de 30 s, lus en direct par la télé, jamais téléchargés) et écrit contenu/blind.json ou contenu/demi.json, puis la clé du jeu dans contenu/contenu.json.
// Usage : node design/soiree/morceaux.mjs [demi]     (relançable : ce qui est déjà trouvé est gardé ; ~20 recherches par minute au plus)
import { readFileSync, writeFileSync, existsSync } from "node:fs";
const G = process.argv[2] === "demi" ? "demi" : "blind", DEMI = G === "demi", D = "design/soiree/contenu/", OUT = D + G + ".json";
// Années de naissance des joueurs (PLAN.md) : une chanson de cette année pose la question « Qui est né cette année-là ? »
const BORN = { 1941: ["bouba"], 1964: ["stephane", "philippe"], 1970: ["marie"], 1972: ["liliane"], 2001: ["mathis"], 2003: ["emma"], 2007: ["maxence"], 2009: ["johanne"], 2012: ["lilly"] };
const norm = s => String(s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/œ/g, "oe").replace(/[^a-z0-9]+/g, " ").trim();
const lines = readFileSync(D + (DEMI ? "morceaux-demi.txt" : "morceaux.txt"), "utf8").split("\n").filter(l => l.trim() && !l.startsWith("#"));
const decoys = lines.filter(l => l.startsWith("- ")).map(l => l.slice(2).trim());   // leurres du catalogue de recherche (0,1 seconde)
const list = lines.filter(l => !l.startsWith("- ")).map(l => {
  const star = l.startsWith("*"), [title, artist, year, t = "", a = "", id = ""] = l.replace(/^\*/, "").split("|").map(x => x.trim()), al = s => s.split(";").map(x => x.trim()).filter(Boolean);
  return { star, id, title, artist, year: +year, titles: al(t), artists: al(a) };
});
if (DEMI && existsSync(D + "blind.json")) { const B = new Set(JSON.parse(readFileSync(D + "blind.json", "utf8")).map(b => norm(b.title)));
  for (const s of list) if (B.has(norm(s.title))) throw new Error(`${s.title} est déjà dans le blind test`); }
const old = existsSync(OUT) ? JSON.parse(readFileSync(OUT, "utf8")) : [], out = [], bad = [];
const BAD = /\b(live|karaoke|\w*mix|\w*rmx|cover|tribute|instrumental|version|acoustic|acoustique|edit|medley|sped|slowed|en public|concert|demo|take|originally|rendu|style of|unplugged|session|olympia|bobino|ao vivo)\b/;
for (const s of list) {
  const born = DEMI ? [] : BORN[s.year] || [];
  if (!DEMI && s.star !== born.length > 0) throw new Error(`${s.title} : l'étoile et l'année ${s.year} ne vont pas ensemble`);
  const row = { title: s.title, artist: s.artist, year: s.year, born, titles: s.titles, artists: s.artists, start: 0, len: 30 };
  if (s.id) {   // version choisie à la main (6e colonne : numéro du morceau chez Apple)
    const x = (await (await fetch(`https://itunes.apple.com/lookup?id=${+s.id}&country=FR`, { headers: { "User-Agent": "NoelFamille/1.0" }, signal: AbortSignal.timeout(15000) })).json()).results[0];
    if (x && /^https:\/\/audio-ssl\.itunes\.apple\.com\//.test(x.previewUrl || "")) { out.push({ ...row, file: x.previewUrl, art: (x.artworkUrl100 || "").replace("100x100", "600x600"), src: `${x.trackName} / ${x.artistName}` }); continue; }
  }
  const k = old.find(o => o.title === s.title && o.artist === s.artist && o.file);
  if (k) { out.push({ ...row, file: k.file, art: k.art, src: k.src, ...(k.bips ? { start: k.start, len: k.len, bips: k.bips } : {}), ...(k.ear ? { ear: true } : {}) }); continue; }   // moments du titre chanté : gardés
  let res = null;
  for (let n = 0; n < 5 && !res; n++) {
    await new Promise(r => setTimeout(r, n ? 20000 : 3100));
    const q = new URLSearchParams({ term: norm(s.title) + " " + norm(s.artist), country: "FR", media: "music", entity: "song", limit: "40" });
    const r = await fetch("https://itunes.apple.com/search?" + q, { headers: { "User-Agent": "NoelFamille/1.0" }, signal: AbortSignal.timeout(15000) }).catch(() => null);
    if (r && r.ok) res = (await r.json()).results;
  }
  const names = [s.artist, ...s.artists].map(norm), core = norm(s.title.replace(/\(.*?\)/g, "")) || norm(s.title);
  const cand = (res || []).filter(x => x.previewUrl && /^https:\/\/audio-ssl\.itunes\.apple\.com\//.test(x.previewUrl)).map(x => {
    const t = norm(x.trackName), a = norm(x.artistName); let p = 0;
    if (!t.includes(core)) p -= 100; if (!names.some(n => a.includes(n))) p -= 60; if (!a.includes(names[0])) p -= 10;
    if (BAD.test(t.replace(core, ""))) p -= 40; if (BAD.test(norm(x.collectionName))) p -= 30;   // en public : présentation parlée, applaudissements
    if (/karaoke|tribute|cover/.test(a)) p -= 100;
    p -= Math.min(20, Math.abs(+(x.releaseDate || "2020").slice(0, 4) - s.year) / 3); p -= Math.max(0, t.length - core.length) / 10;
    return { x, p };
  }).sort((u, v) => v.p - u.p);
  const b = cand[0];
  if (!b || b.p < -45) { bad.push(`${s.title} — ${s.artist}${b ? ` (au mieux : ${b.x.trackName} / ${b.x.artistName}, ${b.p.toFixed(0)})` : ""}`); continue; }
  out.push({ ...row, file: b.x.previewUrl, art: (b.x.artworkUrl100 || "").replace("100x100", "600x600"), src: `${b.x.trackName} / ${b.x.artistName} / ${b.x.collectionName} / ${(b.x.releaseDate || "").slice(0, 4)}` });
  writeFileSync(OUT, JSON.stringify(out.concat(old.filter(o => !out.some(y => y.title === o.title && y.artist === o.artist))), null, 1));
}
writeFileSync(OUT, JSON.stringify(out, null, 1));
const ALL = D + "contenu.json", all = existsSync(ALL) ? JSON.parse(readFileSync(ALL, "utf8")) : {};
writeFileSync(ALL, JSON.stringify({ ...all, [G]: out.map(({ src, born, len, ...o }) => DEMI ? o : { ...o, born, len }), ...(DEMI ? { suggest_decoys: decoys } : {}) }, null, 1));   // le fichier à importer depuis la télécommande
console.log(`${out.length} morceaux sur ${list.length}`); if (bad.length) console.log("Introuvables :\n" + bad.join("\n"));
for (const o of out) console.log(`${o.born.length ? "*" : " "} ${o.year} ${o.title} — ${o.artist}  <=  ${o.src}`);
