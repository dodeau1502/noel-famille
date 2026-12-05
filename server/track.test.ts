// deno test --allow-env --allow-read server/track.test.ts
// Suivi de colis sans réseau ni base : un faux 17TRACK, une fausse base, de fausses notifications.
const { readInfo, trackRound } = await import("./track.ts");

function eq(a: unknown, b: unknown, msg = "") {
  if (JSON.stringify(a) !== JSON.stringify(b)) throw new Error(`${msg} : ${JSON.stringify(a)} ≠ ${JSON.stringify(b)}`);
}

Deno.test("lecture d'un état 17TRACK", () => {
  eq(readInfo({ latest_status: { status: "InTransit" }, latest_event: { time_utc: "2026-12-05T09:30:00Z", description: "Pris en charge", location: "LYON" } }),
    { status: "InTransit", event: "Pris en charge", place: "LYON", at: "2026-12-05T09:30:00.000Z" });
  eq(readInfo({ latest_status: { status: "Delivered" }, latest_event: { time_iso: "2026-12-06T10:00:00+01:00", description: "Delivered",
    description_translation: { lang: "fr", description: "Livré" } } }).event, "Livré", "traduction préférée");
  eq(readInfo({ latest_status: { status: "Bizarre" } }), { status: null, event: null, place: null, at: null }, "état inconnu");
  eq(readInfo(null), { status: null, event: null, place: null, at: null }, "vide");
  eq(readInfo({ latest_event: { time_utc: "pas une date", description: "  " } }).at, null, "date illisible");
});

Deno.test("un tour : annonce, relecture, écriture, notification", async () => {
  const calls: { fn: string; body: any }[] = [];
  const due = { items: [
    { gift: 1, member: 10, number: "6A12345678901", registered: false },
    { gift: 2, member: 11, number: "CB123456789FR", registered: true },
    { gift: 3, member: 12, number: "BAD12", registered: false },
    { gift: 4, member: 13, number: "6A12345678901", registered: false },   // même colis, deux participants
  ] };
  const rpc = (fn: string, body: any) => {
    calls.push({ fn, body });
    if (fn === "noel_track_due") return Promise.resolve(due);
    if (fn === "noel_track_result" && body.p_status === "Delivered")
      return Promise.resolve({ items: [{ endpoint: "https://push.example/" + body.p_member, p256dh: "x", auth: "y", title: "📦 Colis livré", body: "", url: "/#offre", tag: "colis" }] });
    return Promise.resolve({ items: [] });
  };
  const seen: { url: string; key: string; body: any }[] = [];
  const fake = ((url: string, init: RequestInit) => {
    const body = JSON.parse(String(init.body)); seen.push({ url, key: (init.headers as Record<string, string>)["17token"], body });
    const data = url.endsWith("/register")
      ? { accepted: body.filter((x: any) => x.number !== "BAD12").map((x: any) => ({ number: x.number })), rejected: [{ number: "BAD12", error: { code: -18010012 } }] }
      : { accepted: [
          { number: "6A12345678901", track_info: { latest_status: { status: "Delivered" }, latest_event: { time_utc: "2026-12-06T09:00:00Z", description: "Livré", location: "Paris" } } },
          { number: "CB123456789FR", track_info: { latest_status: { status: "InTransit" }, latest_event: { description: "En route" } } },
        ], rejected: [] };
    return Promise.resolve(new Response(JSON.stringify({ code: 0, data }), { status: 200 }));
  }) as unknown as typeof fetch;
  const pushed: string[] = [];
  const r = await trackRound(rpc, "clé", fake, (it) => { pushed.push(it.endpoint); return Promise.resolve(it.endpoint.endsWith("13") ? "gone" : "ok"); }, 0);

  eq(seen.map((s) => s.url.split("/").pop()), ["register", "gettrackinfo"], "deux demandes");
  eq(seen[0].key, "clé", "clé envoyée");
  eq(seen[0].body.map((x: any) => x.number), ["6A12345678901", "BAD12"], "chaque nouveau numéro annoncé une fois");
  eq(seen[1].body.map((x: any) => x.number).sort(), ["6A12345678901", "CB123456789FR"], "relecture des numéros annoncés");
  const res = calls.filter((c) => c.fn === "noel_track_result").map((c) => [c.body.p_gift, c.body.p_status, c.body.p_registered]);
  eq(res.sort(), [[1, "Delivered", true], [2, "InTransit", true], [3, "Invalid", false], [4, "Delivered", true]], "résultats écrits");
  eq(pushed.sort(), ["https://push.example/10", "https://push.example/13"], "les deux participants prévenus");
  eq(calls.filter((c) => c.fn === "noel_push_result").map((c) => c.body.p_gone).sort(), [false, true], "appareil disparu signalé");
  eq(r, { checked: 4, pushed: 1 });
});

Deno.test("rien à relire : aucune demande à 17TRACK ; erreur 17TRACK : le tour s'arrête", async () => {
  let n = 0;
  const fake = (() => { n++; return Promise.resolve(new Response(JSON.stringify({ code: -18010002 }), { status: 200 })); }) as unknown as typeof fetch;
  eq(await trackRound(() => Promise.resolve({ items: [] }), "k", fake, undefined, 0), { checked: 0, pushed: 0 });
  eq(n, 0);
  let failed = false;
  await trackRound(() => Promise.resolve({ items: [{ gift: 1, member: 1, number: "6A12345678901", registered: false }] }), "k", fake, undefined, 0).catch(() => failed = true);
  eq(failed, true, "clé refusée");
});
