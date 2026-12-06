// deno test --allow-env --allow-read server/gifs.test.ts
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
const { toItems, tooMany, hourFull, HOUR_MAX, gifsOn, handler, GIF_MAX } = await import("./gifs.ts");

const img = (url: string, size: number) => ({ url, size: String(size) });
Deno.test("toItems : garde le plus grand GIF sous la limite, sur Giphy seulement", () => {
  const items = toItems({ data: [
    { id: "abc12345", title: "Merci\nbeaucoup", images: { downsized: img("https://media2.giphy.com/a.gif", GIF_MAX + 1), fixed_height: img("https://media2.giphy.com/b.gif", 300000), fixed_width_small: img("https://media2.giphy.com/s.gif", 50000) } },
    { id: "evil1234", images: { downsized: img("https://evil.example/a.gif", 1000), fixed_height: img("http://media1.giphy.com/b.gif", 1000) } },
    { id: "../x", images: { downsized: img("https://media1.giphy.com/a.gif", 1000) } },
    { id: "tiny1234", images: { downsized: img("https://media1.giphy.com/a.gif", 10) } },
  ] });
  assertEquals(items.length, 1);
  assertEquals(items[0].id, "abc12345");
  assertEquals(items[0].thumb, "https://media2.giphy.com/s.gif");
  assertEquals(items[0].title, "Merci beaucoup");
});
Deno.test("toItems : réponse illisible", () => { assertEquals(toItems(null), []); assertEquals(toItems({ data: "x" }), []); });
Deno.test("plafonds", () => {
  for (let i = 0; i < 30; i++) assertEquals(tooMany(9001, 30, 1000), false);
  assertEquals(tooMany(9001, 30, 1001), true);
  assertEquals(tooMany(9001, 30, 1000 + 3600_001), false);
  let full = false; for (let i = 0; i < HOUR_MAX + 1; i++) full = hourFull(5_000_000); assertEquals(full, true);
});
Deno.test("sans clé : éteint", async () => {
  Deno.env.delete("GIPHY_API_KEY");
  assertEquals(gifsOn(), false);
  assertEquals(await (await handler(new Request("http://x/", { method: "GET" }))).json(), { on: false });
  assertEquals((await handler(new Request("http://x/", { method: "POST", body: "{}" }))).status, 503);
});
Deno.test("avec clé : requête invalide refusée avant tout appel", async () => {
  Deno.env.set("GIPHY_API_KEY", "k");
  assertEquals((await handler(new Request("http://x/", { method: "POST", body: "pas du json" }))).status, 400);
  assertEquals((await handler(new Request("http://x/", { method: "POST", body: JSON.stringify({ q: "merci" }) }))).status, 400);
  Deno.env.delete("GIPHY_API_KEY");
});
