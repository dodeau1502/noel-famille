// deno test --allow-env --allow-read server/mail-read.test.ts
import { assert, assertEquals } from "jsr:@std/assert@1";
import { type Ctx, bodyText, cleanText, htmlText, imapHost, keyOk, looksOwn, looksRelevant, mailRequest, parseMail, seal, shortlist, unseal } from "./mail-read.ts";

const KEY = btoa(String.fromCharCode(...new Uint8Array(32).map((_, i) => i * 7)));
const ctx: Ctx = {
  offering: [{ id: 11, title: "LEGO Château de Poudlard", url: "https://www.lego.com/fr-fr/x", price: 60, for: "Léa" }],
  lists: [{ id: 21, title: "Casque Sony WH-1000XM5", price: 300 }, { id: 22, title: "Livre de cuisine italienne" }],
  own: ["Pull en laine rouge Uniqlo"],
};
const reply = (o: unknown) => ({ candidates: [{ content: { parts: [{ text: JSON.stringify(o) }] } }] });
const base = { relevant: true, status: "", mode: "", store: "", order: "", items: "", place: "", addr: "", code: "", until: "", eta: "", carrier: "", number: "", url: "", gift: 0, suggest: [] };
const mail = (text: string, subject = "Votre colis est arrivé en Point Relais") => ({ from: "Mondial Relay <noreply@mondialrelay.fr>", subject, date: "2026-12-08T10:00:00Z", text });

Deno.test("chiffrement : aller-retour, clé fausse refusée", async () => {
  assert(keyOk(KEY) && !keyOk("court"));
  const s = await seal("mot-de-passe-app", KEY);
  assert(s.startsWith("v1:") && !s.includes("mot-de-passe"));
  assertEquals(await unseal(s, KEY), "mot-de-passe-app");
  const other = btoa(String.fromCharCode(...new Uint8Array(32)));
  let failed = false;
  try { await unseal(s, other); } catch (_) { failed = true; }
  assert(failed);
});

Deno.test("serveurs IMAP : liste fermée", () => {
  assertEquals(imapHost("Maman@Yahoo.fr"), "imap.mail.yahoo.com");
  assertEquals(imapHost("x@yahoo.co.uk"), "imap.mail.yahoo.com");
  assertEquals(imapHost("x@orange.fr"), "imap.orange.fr");
  assertEquals(imapHost("x@evil.example"), "");
  assertEquals(imapHost("x@127.0.0.1"), "");
});

Deno.test("tri des e-mails", () => {
  assert(looksRelevant({ from: "", subject: "Votre commande n°123 a été expédiée" }));
  assert(looksRelevant({ from: "", subject: "Your order has shipped" }));
  assert(!looksRelevant({ from: "", subject: "-50 % sur tout le site ce week-end" }));
  assert(!looksRelevant({ from: "", subject: "Code de vérification de votre commande" }));
});

Deno.test("texte : liens inutiles retirés, liens de suivi gardés", () => {
  const t = cleanText("Bonjour   [https://pub.example/promo]\n\n\nSuivre [https://www.laposte.fr/outils/suivre-vos-envois?code=6A123]");
  assert(!t.includes("promo") && t.includes("suivre-vos-envois"));
});

Deno.test("idées proposées : seulement celles qui ressemblent", () => {
  const s = shortlist("Votre casque Sony WH-1000XM5 est prêt", ctx.lists);
  assertEquals(s.map((x) => x.id), [21]);
  const req = mailRequest(mail("x"), ctx.offering, s) as any;
  assert(req.contents[0].parts[0].text.includes("21 · Casque Sony"));
});

Deno.test("lecture : point relais avec code, numéro et date vérifiés dans l'e-mail", () => {
  const m = mail("Votre colis 6A 1234 5678 90 vous attend au Relais Tabac du Centre, 1 rue de la Paix. Code de retrait : 4821. À retirer avant le 18/12.");
  const p = parseMail(reply({ ...base, status: "ready", mode: "relay", place: "Relais Tabac du Centre", addr: "1 rue de la Paix", code: "4821",
    until: "2026-12-18", number: "6A1234567890", carrier: "Mondial Relay", gift: 11 }), m, ctx.offering, [], ctx.own)!;
  assertEquals(p.status, "ready"); assertEquals(p.mode, "relay"); assertEquals(p.code, "4821"); assertEquals(p.number, "6A1234567890");
  assertEquals(p.until, "2026-12-18"); assertEquals(p.gift, 11);
});

Deno.test("lecture : rien d'inventé (numéro, code, lien, cadeau absents)", () => {
  const m = mail("Votre commande est confirmée.", "Confirmation de commande");
  const p = parseMail(reply({ ...base, status: "ordered", number: "XX99999999FR", code: "1234", url: "https://track.example/abc", gift: 99, suggest: [77] }), m, ctx.offering, [], ctx.own)!;
  assertEquals(p.number, undefined); assertEquals(p.code, undefined); assertEquals(p.url, undefined); assertEquals(p.gift, undefined); assertEquals(p.suggest, undefined);
});

Deno.test("lecture : publicité = rien", () => {
  assertEquals(parseMail(reply({ ...base, relevant: false }), mail("Soldes"), ctx.offering, [], ctx.own), null);
  assertEquals(parseMail({ candidates: [] }, mail("x"), ctx.offering, [], ctx.own), null);
});

Deno.test("règle 1 : un colis qui ressemble à un cadeau de MA liste est mis de côté", () => {
  assert(looksOwn("Pull laine rouge", ctx.own));
  assert(!looksOwn("Casque audio", ctx.own));
  const m = mail("Votre Pull en laine rouge arrive aujourd'hui", "Votre colis arrive aujourd'hui");
  const p = parseMail(reply({ ...base, status: "out", items: "Pull en laine rouge" }), m, ctx.offering, [], ctx.own)!;
  assertEquals(p.own, true); assertEquals(p.items, undefined); assertEquals(p.status, undefined);
});

Deno.test("suggestion : une idée d'une liste reconnue", () => {
  const m = mail("Votre casque Sony WH-1000XM5 est prêt à retirer en magasin Fnac Lyon.", "Votre commande est prête");
  const p = parseMail(reply({ ...base, status: "ready", mode: "store", store: "Fnac", place: "Fnac Lyon", suggest: [21, 21, 500] }), m, ctx.offering, ctx.lists, ctx.own)!;
  assertEquals(p.suggest, [21]); assertEquals(p.mode, "store");
});

// 8 décembre : les e-mails Colissimo n'ont qu'une version HTML ; mailparser rendait un texte vide, Gemini ne voyait rien
Deno.test("e-mail sans version texte : le HTML est lu", () => {
  const html = `<html><head><style>.x{color:red}</style><title>t</title></head><body><table><tr><td>N° du colis</td><td><a href="https://t.notif.example/TrackActions/abc">9L37456768147</a></td></tr>
    <tr><td>Votre colis <b>Rituals</b> est en transit.</td></tr><tr><td>Il sera livr&eacute;&#xFEFF; mardi 08 d&#233;cembre</td></tr>
    <tr><td>Code&nbsp;: &#xFEFF;336127&#xFEFF;</td></tr></table><!-- pixel --></body></html>`;
  const t = htmlText(html);
  assert(t.includes("9L37456768147 [https://t.notif.example/TrackActions/abc]"), t);
  assert(t.includes("livré") && t.includes("décembre") && t.includes("Rituals"), t);
  assert(!t.includes("color:red") && !t.includes("pixel") && !t.includes("<"), t);
  assertEquals(bodyText("", html), t);
  assertEquals(bodyText("  \n ", html), t);
  const long = "Votre commande est expédiée. ".repeat(5);
  assertEquals(bodyText(long, html), long);
  assertEquals(bodyText("", undefined), "");
  const c = cleanText("| |\n\n| |\nN° du colis 9L37\u{FEFF}456768147\n| | |\nfin");
  assertEquals(c, "N° du colis 9L37456768147\nfin");
});

Deno.test("lecture : numéro écrit « #9L37… » gardé, sans le #", () => {
  const m = { from: "Rituals", subject: "Confirmation d'expédition", date: "2026-12-05T07:22:38Z", text: "Numéro de suivi : #9L37456768147\nCommande #20372791333" };
  const p = parseMail(reply({ ...base, status: "shipped", order: "#20372791333", number: "#9L37456768147" }), m, ctx.offering, [], ctx.own)!;
  assertEquals(p.number, "9L37456768147");
  const q = parseMail(reply({ ...base, status: "shipped", code: "336127" }), { ...m, text: "Code : \u{FEFF}336127\u{FEFF}" }, ctx.offering, [], ctx.own)!;
  assertEquals(q.code, "336127");
});
