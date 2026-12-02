// deno test --allow-env --allow-read server/push.test.ts
// Envoi des notifications sans réseau ni base : un faux « fetch » joue le service de notifications, un faux téléphone relit le message.
import webpush from "npm:web-push@3.6.7";
import ece from "npm:http_ece@1.2.0";
import { createECDH, randomBytes } from "node:crypto";

const keys = webpush.generateVAPIDKeys();
Deno.env.set("VAPID_PUBLIC_KEY", keys.publicKey);
Deno.env.set("VAPID_PRIVATE_KEY", keys.privateKey);
const { sendOne, parisHour, awake, VAPID_PUBLIC } = await import("./push.ts");

function eq(a: unknown, b: unknown, msg = "") {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${msg} : ${JSON.stringify(a)} ≠ ${JSON.stringify(b)}`);
}

Deno.test("heure de Paris (hiver UTC+1, été UTC+2) et fenêtre 9 h - 21 h", () => {
  eq(parisHour(new Date("2026-12-02T07:59:00Z")), 8);
  eq(awake(new Date("2026-12-02T07:59:00Z")), false);
  eq(awake(new Date("2026-12-02T08:00:00Z")), true);
  eq(awake(new Date("2026-12-02T19:59:00Z")), true);
  eq(awake(new Date("2026-12-02T20:00:00Z")), false);
  eq(parisHour(new Date("2026-07-01T07:00:00Z")), 9);
});

Deno.test("clé publique lue dans l'environnement", () => eq(VAPID_PUBLIC, keys.publicKey));

Deno.test("message chiffré, signé, et relu par le téléphone ; 410 = disparu ; 500 = échec", async () => {
  const phone = createECDH("prime256v1"); phone.generateKeys();
  const auth = randomBytes(16);
  const it = { endpoint: "https://push.example/abc", p256dh: phone.getPublicKey("base64url"), auth: auth.toString("base64url"),
    title: "🎁 Léa a ajouté 2 idées", body: "Touche pour voir sa liste.", url: "/#liste/3", tag: "idees" };
  let seen: { url: string; headers: Record<string, string>; body: Uint8Array } | null = null;
  const fake = (status: number) => ((url: string, init: RequestInit) => {
    seen = { url, headers: init.headers as Record<string, string>, body: new Uint8Array(init.body as ArrayBuffer) };
    return Promise.resolve(new Response(null, { status }));
  }) as unknown as typeof fetch;

  eq(await sendOne(it, fake(201)), "ok");
  const s = seen!;
  eq(s.url, it.endpoint);
  eq(s.headers["Content-Encoding"], "aes128gcm");
  if (!String(s.headers["Authorization"]).startsWith("vapid t=")) throw new Error("signature VAPID absente");
  const plain = ece.decrypt(Buffer.from(s.body), { version: "aes128gcm", privateKey: phone, authSecret: it.auth });
  eq(JSON.parse(plain.toString()), { title: it.title, body: it.body, url: it.url, tag: it.tag });

  eq(await sendOne(it, fake(410)), "gone");
  eq(await sendOne(it, fake(404)), "gone");
  eq(await sendOne(it, fake(500)), "fail");
  eq(await sendOne(it, (() => Promise.reject(new TypeError("réseau"))) as unknown as typeof fetch), "fail");
});
