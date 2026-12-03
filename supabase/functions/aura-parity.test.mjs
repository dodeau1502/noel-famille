// node supabase/functions/aura-parity.test.mjs
// Profil du créateur : les listes fermées de la page (AURAS, TITRES, ENTREES, FONDS_DV) doivent être celles de noel_aura_clean
// (migration 2026-12-28-noel-createur). Une valeur dans la page seulement serait refusée (« invalid ») par la base.
import fs from "node:fs";
import assert from "node:assert/strict";
const root = new URL("../../", import.meta.url);
const page = fs.readFileSync(new URL("site/index.html", root), "utf8");
const sql = fs.readFileSync(new URL("supabase/migrations/2026-12-28-noel-createur.sql", root), "utf8");
const keysOf = name => {
  const m = page.match(new RegExp(`const ${name} = \\{(.*?)\\};`));
  assert.ok(m, name + " introuvable dans la page");
  return [...m[1].matchAll(/(?:^|[{,]\s*)([a-z]+):/g)].map(x => x[1]).sort();
};
const arrOf = key => {
  const m = sql.match(new RegExp(`if k = '${key}' then\\s*\\n\\s*if s is null or not \\(s = any\\(array\\[(.*?)\\]\\)\\)`));
  assert.ok(m, "liste '" + key + "' introuvable dans la migration");
  return [...m[1].matchAll(/'([a-z]+)'/g)].map(x => x[1]).sort();
};
assert.deepEqual(keysOf("AURAS"), arrOf("a"), "AURAS");
assert.deepEqual(keysOf("TITRES"), arrOf("t"), "TITRES");
assert.deepEqual(keysOf("ENTREES"), arrOf("e"), "ENTREES");
assert.deepEqual(keysOf("FONDS_DV"), arrOf("f"), "FONDS_DV");
console.log("aura-parity : les listes de la page et de la base sont les mêmes");
