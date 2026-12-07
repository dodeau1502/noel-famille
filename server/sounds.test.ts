// deno test --allow-env --allow-read server/sounds.test.ts
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
const { toItems, tooMany, handler } = await import("./sounds.ts");

const bloc = (file: string, title: string) =>
  `<div class="instant"><button class="small-button" onclick="play('/media/sounds/${file}', 'loader-1', 'x-1')" type="button"></button><div class="loader"></div>
   <a href="/en/instant/x-1/" class="instant-link link-secondary">${title}</a></div>`;

Deno.test("toItems : nom et titre, entités décodées, noms douteux et doublons écartés", () => {
  const items = toItems(bloc("bravo.mp3", "Bravo &amp; merci &#233;") + bloc("../x.mp3", "non") + bloc("a/b.mp3", "non") + bloc("bravo.mp3", "doublon") + bloc("pas-un-son.exe", "non"));
  assertEquals(items, [{ id: "bravo.mp3", title: "Bravo & merci é" }]);
  assertEquals(toItems("<html>rien</html>"), []);
});
Deno.test("plafonds", () => {
  for (let i = 0; i < 3; i++) assertEquals(tooMany("t", 3, 1000), false);
  assertEquals(tooMany("t", 3, 1001), true);
  assertEquals(tooMany("t", 3, 1000 + 3600_001), false);
});
Deno.test("recherche puis écoute de bout en bout (site simulé) ; rien d'autre que les résultats", async () => {
  Deno.env.set("SUPABASE_URL", "http://base.test"); Deno.env.set("SUPABASE_ANON_KEY", "anon");
  const mp3 = new Uint8Array(3000); mp3.set([0x49, 0x44, 0x33]);
  const calls: string[] = [], real = globalThis.fetch;
  globalThis.fetch = ((u: string | URL | Request) => {
    const url = String(u); calls.push(url);
    if (url.startsWith("http://base.test/")) return Promise.resolve(new Response(JSON.stringify({ me: { id: 88 } })));
    if (url === "https://www.myinstants.com/en/search/?name=bravo%20toi") return Promise.resolve(new Response(bloc("bravo-toi.mp3", "Bravo toi") + bloc("faux.mp3", "Faux")));
    if (url === "https://www.myinstants.com/en/search/?name=zzzz") return Promise.resolve(new Response("", { status: 404 }));
    if (url === "https://www.myinstants.com/en/search/?name=mur") return Promise.resolve(new Response("", { status: 403 }));
    if (url === "https://www.myinstants.com/media/sounds/bravo-toi.mp3") return Promise.resolve(new Response(mp3));
    if (url === "https://www.myinstants.com/media/sounds/faux.mp3") return Promise.resolve(new Response("<html>pas un son</html>".repeat(40)));
    return Promise.resolve(new Response("?", { status: 500 }));
  }) as typeof fetch;
  try {
    const post = (b: unknown) => handler(new Request("http://x/", { method: "POST", body: JSON.stringify(b) }));
    assertEquals((await (await post({ token: "t", q: "bravo  toi" })).json()).items.length, 2);
    const g = await post({ token: "t", pick: "bravo-toi.mp3" });
    assertEquals(g.status, 200); assertEquals(g.headers.get("content-type"), "audio/mpeg"); await g.body?.cancel();
    assertEquals((await post({ token: "t", pick: "faux.mp3" })).status, 502);
    assertEquals((await post({ token: "t", pick: "jamais-cherche.mp3" })).status, 404);
    assertEquals((await post({ token: "t", pick: "../../etc.mp3" })).status, 404);
    assertEquals(await (await post({ token: "t", q: "zzzz" })).json(), { items: [] });
    assertEquals(await (await post({ token: "t", q: "mur" })).json(), { error: "busy" });
    assertEquals((await post({ token: "t", q: "a" })).status, 400);
    assertEquals((await post({ q: "bravo" })).status, 400);
    assertEquals(calls.filter((c) => c.includes("jamais-cherche")).length, 0);
  } finally { globalThis.fetch = real; }
});
