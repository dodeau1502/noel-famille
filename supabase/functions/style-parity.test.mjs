// Les listes fermées de la personnalisation existent deux fois : dans la page (site/index.html) et dans la migration (noel_style_clean, noel_gift_deco).
// Ce test les compare, et vérifie que le bloc de tables de la page est autonome.
// node supabase/functions/style-parity.test.mjs
import fs from "fs";
import assert from "assert";
const html = fs.readFileSync(new URL("../../site/index.html", import.meta.url), "utf8");
// Dernière migration qui redéfinit noel_style_clean et noel_gift_deco (les listes fermées) : c'est elle qui fait foi
const sql = fs.readFileSync(new URL("../migrations/2026-12-23-noel-fetes.sql", import.meta.url), "utf8");
// noel_gift_deco (décor d'un cadeau) n'a pas changé depuis la fiche : sa liste d'emojis et ses couleurs y sont toujours
const sqlFiche = fs.readFileSync(new URL("../migrations/2026-12-17-noel-fiche.sql", import.meta.url), "utf8");
const sqlStyle = fs.readFileSync(new URL("../migrations/2026-12-08-noel-style.sql", import.meta.url), "utf8");
const schema = fs.readFileSync(new URL("../schema.sql", import.meta.url), "utf8");
// noel_style_clean a été redéfinie (photos déjà sur la liste acceptées) : ses listes doivent rester celles de la fiche
const sqlFix = fs.readFileSync(new URL("../migrations/2026-12-19-noel-corrections.sql", import.meta.url), "utf8");
// noel_style_clean redéfinie encore (textes des stickers plus longs) : mêmes listes que les fêtes, limites de texte de la page
const sqlLiv = fs.readFileSync(new URL("../migrations/2026-12-26-noel-livraison.sql", import.meta.url), "utf8");

const a = html.indexOf("const PAL = "), b = html.indexOf("/*FIN-TABLES-STYLE*/");
assert(a > 0 && b > a, "bloc de tables introuvable");
const T = new Function(html.slice(a, b) + "; return {PAL, FONDS, POLICES, FORMES, DISPOS, SEPS, OUVS, SVGS, CADRES, EMOJIS, PACKS_PLUS, STK_EMOJIS, STK_MAX, STK_POSTIT, STK_BULLE, STK_PHOTO, STK_YMAX, STK_TXT_B, STK_TXT_P, STK_RMAX};")();

// Premier tableau « nom text[] := array[...]; » de la migration, dans l'ordre d'apparition
const arrays = (name, t = sql) => [...t.matchAll(new RegExp(name + "\\s+text\\[\\]\\s*:=\\s*array\\[([^\\]]*)\\]", "g"))].map(m => [...m[1].matchAll(/'([^']*)'/g)].map(x => x[1]));
const same = (label, got, want) => assert.deepStrictEqual([...got].sort(), [...want].sort(), label);

same("couleurs", arrays("colors")[0], Object.keys(T.PAL));
same("fonds", arrays("fonds")[0], Object.keys(T.FONDS));
same("polices", arrays("polices")[0], Object.keys(T.POLICES));
same("formes", arrays("formes")[0], Object.keys(T.FORMES));
same("dispositions", arrays("dispos")[0], Object.keys(T.DISPOS));
same("séparateurs", arrays("seps")[0], Object.keys(T.SEPS));
same("ouvertures", arrays("ouvs")[0], Object.keys(T.OUVS));
same("cadres", arrays("cadres")[0], Object.keys(T.CADRES));
same("stickers dessinés", arrays("svgs")[0], Object.keys(T.SVGS));
const emo = [arrays("emojis")[0], arrays("emojis", sqlFiche)[1]];
assert.strictEqual(arrays("emojis", sqlFiche).length, 2, "deux listes d'emojis dans la fiche (style et décor)");
emo.forEach((e, i) => same("emojis " + i, e, T.EMOJIS));
assert.strictEqual(new Set(T.EMOJIS).size, T.EMOJIS.length, "emoji en double");
for(const e of T.EMOJIS) assert.strictEqual([...e].length, 1, "emoji à plusieurs points de code : " + e);
// Le décor accepte les mêmes couleurs, sauf l'ordre
same("couleurs du décor", arrays("colors", sqlFiche)[1], Object.keys(T.PAL));
// Limites
assert(sql.includes("jsonb_array_length(v) > " + T.STK_MAX), "limite de stickers");
assert(sql.includes("n_p > " + T.STK_POSTIT) && sql.includes("n_b > " + T.STK_BULLE) && sql.includes("n_i > " + T.STK_PHOTO), "limites post-it, bulles, photos");
assert(sql.includes("(el->>'y')::numeric between 0 and " + T.STK_YMAX), "borne de y des stickers");
// schema.sql reprend la migration telle quelle
assert(schema.includes(sqlStyle.trim()), "schema.sql n'est pas à jour avec la migration du style");
assert(schema.includes(sqlFiche.trim()), "schema.sql n'est pas à jour avec la migration de la fiche");
assert(schema.includes(sql.trim()), "schema.sql n'est pas à jour avec la migration des fêtes");
assert(schema.indexOf(sqlFiche.trim()) > schema.indexOf(sqlStyle.trim()), "la migration de la fiche doit venir après celle du style dans schema.sql");
assert(schema.indexOf(sql.trim()) > schema.indexOf(sqlFix.trim()), "la migration des fêtes doit venir après celle des corrections dans schema.sql");
for (const n of ["colors", "fonds", "polices", "formes", "dispos", "seps", "ouvs", "cadres", "emojis"]) {
  const re = new RegExp(n + "\\s+text\\[\\]\\s*:=\\s*array\\[([^\\]]*)\\]");
  const pick = t => [...t.match(re)[1].matchAll(/'([^']*)'/g)].map(x => x[1]);
  assert.deepStrictEqual(pick(sqlFix), pick(sqlFiche), "liste " + n + " différente dans 2026-12-19-noel-corrections");
}
assert(sqlFix.includes("jsonb_array_length(v) > " + T.STK_MAX) && sqlFix.includes("(el->>'y')::numeric between 0 and " + T.STK_YMAX), "bornes des stickers (corrections)");
assert(schema.includes(sqlFix.trim()), "schema.sql n'est pas à jour avec la migration des corrections");
assert(sql.includes("k = 'tc'") && sql.includes("'te')"), "clés de la fiche (tc, te)");
assert(sql.includes("kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v')") && sql.includes("when 'v' then array['v']"), "sticker dessiné (k = 'v')");
for (const n of ["colors", "fonds", "polices", "formes", "dispos", "seps", "ouvs", "cadres", "emojis", "svgs"])
  assert.deepStrictEqual(arrays(n, sqlLiv)[0], arrays(n)[0], "liste " + n + " différente dans 2026-12-26-noel-livraison");
assert(sqlLiv.includes("jsonb_array_length(v) > " + T.STK_MAX) && sqlLiv.includes("n_p > " + T.STK_POSTIT) && sqlLiv.includes("(el->>'y')::numeric between 0 and " + T.STK_YMAX), "bornes des stickers (livraison)");
assert(sqlLiv.includes(`case kind when 'b' then ${T.STK_TXT_B} else ${T.STK_TXT_P} end`), "textes des bulles et post-it");
assert(schema.includes(sqlLiv.trim()) && schema.indexOf(sqlLiv.trim()) > schema.indexOf(sql.trim()), "schema.sql : la migration livraison doit venir après celle des fêtes");
// Stickers accrochés (2026-12-29-noel-accroches) : copie de la livraison plus la clé « a » ; mêmes listes, mêmes bornes, accroches de la page
const sqlAcc = fs.readFileSync(new URL("../migrations/2026-12-29-noel-accroches.sql", import.meta.url), "utf8");
for (const n of ["colors", "fonds", "polices", "formes", "dispos", "seps", "ouvs", "cadres", "emojis", "svgs"])
  assert.deepStrictEqual(arrays(n, sqlAcc)[0], arrays(n)[0], "liste " + n + " différente dans 2026-12-29-noel-accroches");
assert(sqlAcc.includes(`case kind when 'b' then ${T.STK_TXT_B} else ${T.STK_TXT_P} end`) && sqlAcc.includes("(el->>'y')::numeric between 0 and " + T.STK_YMAX), "bornes (accroches)");
const A = new Function(html.slice(html.indexOf("const ANC_RE = "), html.indexOf("/*FIN-ACCROCHES*/")) + "; return {ANC_RE, ANC_MAX};")();
assert(sqlAcc.includes("'" + A.ANC_RE.source + "'"), "même motif d'accroche dans la page et la base");
assert(sqlAcc.includes(`(case when anc = 'cv' then ${A.ANC_MAX.cv} else ${A.ANC_MAX.other} end)`), "mêmes limites par accroche");
assert(schema.includes(sqlAcc.trim()) && schema.indexOf(sqlAcc.trim()) > schema.indexOf(sqlLiv.trim()), "schema.sql : la migration des accroches doit venir après celle de la livraison");
// Stickers en plus (2026-12-31-noel-stickers-plus) : copie des accroches plus le tableau « plus » (stickers emoji seulement)
const sqlPlus = fs.readFileSync(new URL("../migrations/2026-12-31-noel-stickers-plus.sql", import.meta.url), "utf8");
for (const n of ["colors", "fonds", "polices", "formes", "dispos", "seps", "ouvs", "cadres", "emojis", "svgs"])
  assert.deepStrictEqual(arrays(n, sqlPlus)[0], arrays(n)[0], "liste " + n + " différente dans 2026-12-31-noel-stickers-plus");
const plusSql = arrays("plus", sqlPlus)[0];
assert.deepStrictEqual(plusSql, T.STK_EMOJIS.filter(e => !T.EMOJIS.includes(e)), "stickers en plus : page et base");
assert.strictEqual(new Set(plusSql).size, plusSql.length, "sticker en plus en double");
for (const e of T.STK_EMOJIS) assert(/^\p{Emoji_Presentation}$/u.test(e), "sticker à un seul point de code, affiché en couleur : " + e);
assert(sqlPlus.includes("not ((el->>'e') = any(emojis) or (el->>'e') = any(plus))"), "plus accepté pour les stickers emoji");
assert(!sqlPlus.includes("function public.noel_gift_deco"), "le décor d'un cadeau garde la liste emojis");
assert(sqlPlus.includes(`(case when anc = 'cv' then ${A.ANC_MAX.cv} else ${A.ANC_MAX.other} end)`) && sqlPlus.includes(`case kind when 'b' then ${T.STK_TXT_B} else ${T.STK_TXT_P} end`), "bornes (stickers en plus)");
assert(schema.includes(sqlPlus.trim()) && schema.indexOf(sqlPlus.trim()) > schema.indexOf(sqlAcc.trim()), "schema.sql : la migration des stickers en plus doit venir après celle des accroches");
// Angle libre (2027-01-01-noel-angle) : copie des stickers en plus, seule la borne de r change
const sqlAngle = fs.readFileSync(new URL("../migrations/2027-01-01-noel-angle.sql", import.meta.url), "utf8");
const body = t => t.slice(t.indexOf("create or replace function public.noel_style_clean"));
assert.strictEqual(body(sqlAngle), body(sqlPlus).replace("between -45 and 45", `between -${T.STK_RMAX} and ${T.STK_RMAX}`), "angle : copie exacte des stickers en plus, borne de r = STK_RMAX");
assert(schema.includes(sqlAngle.trim()) && schema.indexOf(sqlAngle.trim()) > schema.indexOf(sqlPlus.trim()), "schema.sql : la migration de l'angle doit venir après celle des stickers en plus");
// L'éditeur donne des mots-clés à chaque sticker (recherche)
const ed = fs.readFileSync(new URL("../../site/editeur.js", import.meta.url), "utf8");
const mots = new Set(ed.match(/const STK_MOTS = `([^`]*)`/)[1].split("\n").map(l => l.split(" ")[0]));
for (const e of T.STK_EMOJIS) assert(mots.has(e), "sticker sans mots-clés pour la recherche : " + e);
console.log("style : listes fermées identiques (page et migration), schema.sql à jour");
