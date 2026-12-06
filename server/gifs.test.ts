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

Deno.test("recherche puis choix de bout en bout (Giphy simulé)", async () => {
  Deno.env.set("GIPHY_API_KEY", "cle-essai"); Deno.env.set("SUPABASE_URL", "http://base.test"); Deno.env.set("SUPABASE_ANON_KEY", "anon");
  const gif = new Uint8Array(3000); gif.set([0x47, 0x49, 0x46, 0x38, 0x39, 0x61]);
  const calls: string[] = [], real = globalThis.fetch;
  globalThis.fetch = ((u: string | URL | Request, _i?: RequestInit) => {
    const url = String(u); calls.push(url);
    if (url.startsWith("http://base.test/rest/v1/rpc/noel_home")) return Promise.resolve(new Response(JSON.stringify({ me: { id: 77 } })));
    if (url.startsWith("https://api.giphy.com/v1/gifs/search")) {
      const q = new URL(url).searchParams;
      if (q.get("api_key") !== "cle-essai" || q.get("rating") !== "g") return Promise.resolve(new Response("{}", { status: 400 }));
      return Promise.resolve(new Response(JSON.stringify({ data: [{ id: "essaiMerci1", title: "Merci", images: { downsized: { url: "https://media3.giphy.com/media/x/giphy.gif", size: "3000" }, fixed_width_small: { url: "https://media3.giphy.com/media/x/100w.gif", size: "900" } } }] })));
    }
    if (url === "https://media3.giphy.com/media/x/giphy.gif") return Promise.resolve(new Response(gif, { headers: { "content-type": "image/gif" } }));
    return Promise.resolve(new Response("?", { status: 500 }));
  }) as typeof fetch;
  try {
    const post = (b: unknown) => handler(new Request("http://x/", { method: "POST", body: JSON.stringify(b) }));
    const s = await post({ token: "t", q: "merci" });
    assertEquals(s.status, 200);
    const { items } = await s.json();
    assertEquals(items.length, 1); assertEquals(items[0].id, "essaiMerci1"); assertEquals(items[0].thumb, "https://media3.giphy.com/media/x/100w.gif");
    const g = await post({ token: "t", pick: "essaiMerci1" });
    assertEquals(g.status, 200); assertEquals(g.headers.get("content-type"), "image/gif");
    assertEquals(new Uint8Array(await g.arrayBuffer()).length, 3000);
    assertEquals((await post({ token: "t", pick: "pasdansleresultat" })).status, 404);   // une adresse ou un identifiant inventé par la page n'est jamais suivi
    assertEquals(calls.filter((c) => c.includes("giphy.com/v1/gifs/search")).length, 1);
    const again = await post({ token: "t", q: "Merci" });                                  // même recherche : gardée en mémoire, pas d'appel de plus
    assertEquals(again.status, 200); assertEquals(calls.filter((c) => c.includes("giphy.com/v1/gifs/search")).length, 1);
  } finally { globalThis.fetch = real; Deno.env.delete("GIPHY_API_KEY"); }
});
