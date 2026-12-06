// deno test --allow-env --allow-read server/diag.test.ts
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
const { KINDS, shortUa, cleanInfo, tooMany, handler, recent } = await import("./diag.ts");
Deno.test("navigateur abrégé", () => {
  assertEquals(shortUa("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"), "iOS Safari");
  assertEquals(shortUa("Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36"), "Android Chrome");
});
Deno.test("texte nettoyé et court", () => { assertEquals(cleanInfo("code 150 <script>v=abc"), "code 150 scriptv=abc"); assertEquals(cleanInfo("x".repeat(500)).length, 120); });
Deno.test("30 par heure et par membre", () => { for (let i = 0; i < 30; i++) assertEquals(tooMany(4242, 1000), false); assertEquals(tooMany(4242, 1001), true); });
Deno.test("refus : type inconnu, pas de jeton, pas du JSON", async () => {
  const post = (b: string) => handler(new Request("http://x/", { method: "POST", body: b }));
  assertEquals((await post("pas du json")).status, 400);
  assertEquals((await post(JSON.stringify({ token: "t", kind: "inconnu" }))).status, 400);
  assertEquals((await post(JSON.stringify({ kind: "gif-img" }))).status, 400);
  assertEquals((await handler(new Request("http://x/", { method: "GET" }))).status, 405);
  assertEquals(KINDS.has("thx-img"), true); assertEquals(recent.length, 0);
});
