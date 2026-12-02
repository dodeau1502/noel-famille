// Le « favori magique » (site/favori.txt) : lecteur de page exécuté sur le site du magasin.
// Il venait de l'extension (archivée dans archive/extension/) ; site/favori.txt est désormais la seule source.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const a = readFileSync(new URL("../../site/favori.txt", import.meta.url), "utf8");
// Le favori retire les lignes de commentaire et rejoint le reste : aucun commentaire « // » en fin de ligne de code ne doit exister
for (const [i, l] of a.split("\n").entries()) {
  const t = l.trim();
  if (t.startsWith("//")) continue;
  assert.ok(!/[;,{}()\]]\s*\/\/\s/.test(t), `ligne ${i + 1} : commentaire « // » en fin de ligne`);
}
new Function(a + "\nreturn extractPage;"); // syntaxe valide
console.log("favori.test.mjs : OK");
