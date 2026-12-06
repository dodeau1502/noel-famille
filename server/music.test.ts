// deno test --allow-env --allow-read server/music.test.ts
// Recherche de musique (réseau simulé, aucune vraie requête, aucune clé réelle).
import { assertEquals } from "jsr:@std/assert@1";

Deno.env.set("SUPABASE_URL", "http://base.test");
Deno.env.set("SUPABASE_ANON_KEY", "anon");
const { handler, toItems, unescapeHtml, tooManySearches, dayFull, DAY_MAX, musicOn } = await import("./music.ts");

const real = globalThis.fetch;
let yt = 0, lastUrl = "";
const YT = { items: [
  { id: { videoId: "dQw4w9WgXcQ" }, snippet: { title: "Douce nuit &amp; Co &#39;live&#39;", channelTitle: "Chorale", thumbnails: { medium: { url: "https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg" } } } },
  { id: { videoId: "mauvais" }, snippet: { title: "Id trop court" } },
  { id: { videoId: "a_b-c1234AB" }, snippet: { title: "Vignette étrangère", thumbnails: { default: { url: "https://evil.test/x.jpg" } } } },
  { id: { channelId: "UC1" }, snippet: { title: "Une chaîne" } },
] };
function fake(session = true, status = 200) {
  return (input: string | URL | Request) => {
    const u = String(input instanceof Request ? input.url : input);
    if (u.startsWith("http://base.test/")) return Promise.resolve(Response.json(session ? { me: { id: 7 } } : { error: "session" }));
    if (u.startsWith("https://www.googleapis.com/youtube/v3/search")) { yt++; lastUrl = u; return Promise.resolve(status === 200 ? Response.json(YT) : new Response("{}", { status })); }
    return Promise.reject(new Error("réseau interdit : " + u));
  };
}
async function call(f: unknown, q = "douce nuit", token = "t", method = "POST") {
  globalThis.fetch = f as typeof fetch;
  try { return await handler(new Request("http://x", { method, body: method === "POST" ? JSON.stringify({ token, q }) : undefined })); } finally { globalThis.fetch = real; }
}

Deno.test("sans clé : éteint", async () => {
  Deno.env.delete("YOUTUBE_API_KEY");
  assertEquals(musicOn(), false);
  assertEquals(await (await call(fake(), "x", "t", "GET")).json(), { on: false });
  assertEquals((await call(fake())).status, 503);
});
Deno.test("avec clé : GET dit « on », la recherche garde seulement des vidéos valides", async () => {
  Deno.env.set("YOUTUBE_API_KEY", "clé-d-essai");
  assertEquals(await (await call(fake(), "x", "t", "GET")).json(), { on: true });
  const r = await call(fake());
  assertEquals(r.status, 200);
  const d = await r.json();
  assertEquals(d.items.map((x: { id: string }) => x.id), ["dQw4w9WgXcQ", "a_b-c1234AB"]);
  assertEquals(d.items[0].title, "Douce nuit & Co 'live'");
  assertEquals(d.items[0].thumb, "https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg");
  assertEquals(d.items[1].thumb, "");   // une vignette qui ne vient pas de YouTube n'est jamais gardée
  const q = new URL(lastUrl).searchParams;
  assertEquals([q.get("videoEmbeddable"), q.get("type"), q.get("maxResults")], ["true", "video", "8"]);
});
Deno.test("même recherche : gardée en mémoire, pas de nouvel appel à YouTube", async () => {
  const avant = yt;
  await call(fake(), "  Douce   NUIT ");
  assertEquals(yt, avant);
});
Deno.test("session absente, texte trop court ou trop long, mauvaise méthode : refusés", async () => {
  assertEquals((await call(fake(false))).status, 403);
  assertEquals((await call(fake(), "a")).status, 400);
  assertEquals((await call(fake(), "x".repeat(81))).status, 400);
  assertEquals((await call(fake(), "ok", "t", "PUT")).status, 405);
});
Deno.test("quota de Google dépassé : « busy », jamais d'erreur brute", async () => {
  const r = await call(fake(true, 403), "une autre recherche");
  assertEquals(r.status, 502); assertEquals((await r.json()).error, "busy");
});
Deno.test("limites : 30 par heure et par membre, 90 par jour pour le site", () => {
  let refus = 0;
  for (let i = 0; i < 35; i++) if (tooManySearches(99, 1000)) refus++;
  assertEquals(refus, 5);
  assertEquals(dayFull(), false);
  assertEquals(DAY_MAX, 90);
});
Deno.test("textes : entités HTML retirées, rien d'autre touché", () => {
  assertEquals(unescapeHtml("a &lt;b&gt; &amp;amp; &quot;c&quot;"), 'a <b> &amp; "c"');
  assertEquals(toItems(null), []);
  assertEquals(toItems({ items: "x" }), []);
});
