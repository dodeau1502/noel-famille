// deno test --allow-env --allow-read supabase/functions/noel-link/image.test.ts
// Copie locale d'une photo de magasin (réseau simulé, aucune vraie requête).
import { assertEquals } from "jsr:@std/assert@1";

Deno.env.set("SUPABASE_URL", "http://base.test");
Deno.env.set("SUPABASE_ANON_KEY", "anon");
let dns = ["151.101.1.1"];
Object.defineProperty(Deno, "resolveDns", { value: (_h: string, t: string) => Promise.resolve(t === "A" ? dns : []), configurable: true, writable: true });
const { handler, tooManyCopies } = await import("./image.ts");

const JPEG = new Uint8Array(500).fill(0xff);
function fake(type = "image/jpeg", status = 200, bytes: Uint8Array<ArrayBuffer> = JPEG, session = true) {
  return (input: string | URL | Request) => {
    const u = String(input instanceof Request ? input.url : input);
    if (u.startsWith("http://base.test/")) return Promise.resolve(Response.json(session ? { me: { id: 7 } } : { error: "session" }));
    if (u === "https://img.shop.test/redir.jpg") return Promise.resolve(new Response(null, { status: 302, headers: { location: "/p.jpg" } }));
    if (u.startsWith("https://img.shop.test/")) return Promise.resolve(new Response(bytes, { status, headers: { "content-type": type } }));
    return Promise.reject(new Error("réseau interdit : " + u));
  };
}
const real = globalThis.fetch;
async function call(f: unknown, url = "https://img.shop.test/p.jpg", token = "t") {
  globalThis.fetch = f as typeof fetch;
  try { return await handler(new Request("http://x", { method: "POST", body: JSON.stringify({ token, url }) })); } finally { globalThis.fetch = real; }
}

Deno.test("image JPEG : renvoyée telle quelle, jamais exécutable", async () => {
  const r = await call(fake());
  assertEquals(r.status, 200);
  assertEquals(r.headers.get("content-type"), "image/jpeg");
  assertEquals(r.headers.get("content-security-policy"), "default-src 'none'; sandbox");
  assertEquals((await r.arrayBuffer()).byteLength, 500);
});
Deno.test("redirection suivie et contrôlée", async () => {
  const r = await call(fake("image/webp"), "https://img.shop.test/redir.jpg");
  assertEquals(r.status, 200); assertEquals(r.headers.get("content-type"), "image/webp"); await r.body?.cancel();
});
Deno.test("SVG, page HTML, refus du site, image trop grande : refusés", async () => {
  for (const f of [fake("image/svg+xml"), fake("text/html"), fake("image/jpeg", 403), fake("image/jpeg", 200, new Uint8Array(6_000_001))]) {
    const r = await call(f);
    assertEquals(r.status, 422); assertEquals((await r.json()).error, "unreadable");
  }
});
Deno.test("adresse interne : refusée", async () => {
  dns = ["10.0.0.5"];
  try { const r = await call(fake()); assertEquals(r.status, 422); await r.body?.cancel(); } finally { dns = ["151.101.1.1"]; }
});
Deno.test("http, sans session : refusés", async () => {
  let r = await call(fake(), "http://img.shop.test/p.jpg"); assertEquals(r.status, 400); await r.body?.cancel();
  r = await call(fake("image/jpeg", 200, JPEG, false)); assertEquals(r.status, 403); await r.body?.cancel();
});
Deno.test("40 copies par heure et par membre", () => {
  const t = 1_000_000;
  for (let i = 0; i < 40; i++) assertEquals(tooManyCopies(99, t), false);
  assertEquals(tooManyCopies(99, t), true);
  assertEquals(tooManyCopies(99, t + 3600_001), false);
});
