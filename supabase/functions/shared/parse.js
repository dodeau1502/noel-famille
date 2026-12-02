// Lecture d'une page produit : titre, photo, prix, boutique (sans dépendance)
const ENT = { "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"', "&#39;": "'", "&apos;": "'", "&nbsp;": " " };
export function decode(s) {
  return String(s ?? "")
    .replace(/&(amp|lt|gt|quot|apos|nbsp|#39);/g, m => ENT[m] ?? m)
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(+n))
    .replace(/&#x([0-9a-f]+);/gi, (_, n) => String.fromCodePoint(parseInt(n, 16)))
    .trim();
}

export function metaTags(html) {
  const out = {};
  const re = /<meta\s+([^>]*?)\/?>/gi;
  let m;
  while ((m = re.exec(html))) {
    const attrs = {};
    const ar = /([a-zA-Z:_-]+)\s*=\s*("([^"]*)"|'([^']*)'|([^\s"'>]+))/g;
    let a;
    while ((a = ar.exec(m[1]))) attrs[a[1].toLowerCase()] = a[3] ?? a[4] ?? a[5] ?? "";
    const key = (attrs.property || attrs.name || attrs.itemprop || "").toLowerCase();
    if (key && attrs.content !== undefined && !(key in out)) out[key] = decode(attrs.content);
  }
  return out;
}

export function parsePrice(v) {
  if (v === null || v === undefined || v === "") return null;
  if (typeof v === "number") return isFinite(v) && v >= 0 && v < 100000 ? Math.round(v * 100) / 100 : null;
  let s = String(v).replace(/[^\d.,]/g, "");
  if (!s) return null;
  const lastComma = s.lastIndexOf(","), lastDot = s.lastIndexOf(".");
  if (lastComma > -1 && lastDot > -1) {
    // le dernier séparateur est la décimale
    if (lastComma > lastDot) s = s.replace(/\./g, "").replace(",", ".");
    else s = s.replace(/,/g, "");
  } else if (lastComma > -1) {
    s = /,\d{1,2}$/.test(s) ? s.replace(",", ".") : s.replace(/,/g, "");
  } else if (lastDot > -1 && !/\.\d{1,2}$/.test(s)) {
    s = s.replace(/\./g, "");
  }
  const n = parseFloat(s);
  return isFinite(n) && n >= 0 && n < 100000 ? Math.round(n * 100) / 100 : null;
}

function walk(node, found) {
  if (!node || typeof node !== "object") return;
  if (Array.isArray(node)) { node.forEach(n => walk(n, found)); return; }
  const t = [].concat(node["@type"] || []).map(String);
  if (t.some(x => /Product/i.test(x))) found.products.push(node);
  if (t.some(x => /Offer/i.test(x))) found.offers.push(node);
  for (const k of Object.keys(node)) if (typeof node[k] === "object") walk(node[k], found);
}

export function jsonLd(html) {
  const found = { products: [], offers: [] };
  const re = /<script[^>]+type\s*=\s*["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi;
  let m;
  while ((m = re.exec(html))) {
    try { walk(JSON.parse(m[1].trim()), found); } catch (e) { /* JSON-LD invalide, on ignore */ }
  }
  return found;
}

function firstImage(v) {
  if (!v) return null;
  if (typeof v === "string") return v;
  if (Array.isArray(v)) return firstImage(v[0]);
  if (typeof v === "object") return v.url || v.contentUrl || null;
  return null;
}

// Groupe de déclinaisons (Decathlon…) : la fiche « ProductGroup » n'a pas de photo, ses « Product » en ont.
// D'abord la déclinaison dont les données citent la référence qui termine le lien, sinon la première qui a une photo.
function variantImage(products, finalUrl) {
  const withImage = products.filter(p => firstImage(p.image));
  const ref = (String(finalUrl).split(/[?#]/)[0].match(/\d{5,}(?=\/?$)/) || [])[0];
  const hit = (ref && withImage.find(p => JSON.stringify(p).includes(ref))) || withImage[0];
  return hit ? firstImage(hit.image) : null;
}

// Pages sans og:image (Amazon…) : <link rel="image_src">, sinon la photo principale d'Amazon (id="landingImage").
function pageImage(html) {
  const attr = (tag, name) => decode((tag.match(new RegExp("\\s" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')", "i")) || []).slice(1).find(Boolean) || "");
  const TAG = /^<[a-z]+(?:[^>"']|"[^"]*"|'[^']*')*>/i;       // un « > » dans un attribut ne ferme pas la balise
  const link = html.match(/<link\b[^>]*rel\s*=\s*["']image_src["'][^>]*>/i);
  if (link && attr(link[0], "href")) return attr(link[0], "href");
  const at = html.search(/\sid\s*=\s*["']landingImage["']/);
  if (at < 0) return "";
  const tag = (html.slice(html.lastIndexOf("<img", at), at + 4000).match(TAG) || [""])[0];
  const dynamic = (attr(tag, "data-a-dynamic-image").match(/https:\/\/[^"]+/) || [""])[0];
  const src = attr(tag, "src");
  return attr(tag, "data-old-hires") || dynamic || (src.startsWith("https://") ? src : "");
}

// Délai de livraison des données structurées (schema.org OfferShippingDetails : préparation + transport, en jours) : [min, max] ou null
export function findShip(offers) {
  const days = (q, k) => { const v = Number(q && q[k]); const u = String(q && q.unitCode || "DAY").toUpperCase(); return Number.isFinite(v) && (u === "DAY" || u === "D") ? v : null; };
  for (const o of offers) {
    for (const s of [].concat(o && o.shippingDetails || [])) {
      const t = s && s.deliveryTime; if (!t) continue;
      const h = t.handlingTime || {}, x = t.transitTime || {};
      const lo = (days(h, "minValue") ?? 0) + (days(x, "minValue") ?? days(x, "maxValue") ?? NaN), hi = (days(h, "maxValue") ?? days(h, "minValue") ?? 0) + (days(x, "maxValue") ?? days(x, "minValue") ?? NaN);
      if (Number.isInteger(lo) && Number.isInteger(hi) && lo >= 0 && hi <= 60 && lo <= hi) return [lo, hi];
    }
  }
  return null;
}

export function extract(html, finalUrl) {
  const meta = metaTags(html);
  const ld = jsonLd(html);
  const prod = ld.products[0] || {};
  let title = meta["og:title"] || meta["twitter:title"] || prod.name || "";
  if (!title) { const t = html.match(/<title[^>]*>([\s\S]*?)<\/title>/i); if (t) title = decode(t[1]); }
  let image = meta["og:image:secure_url"] || meta["og:image"] || meta["twitter:image"] || firstImage(prod.image) || variantImage(ld.products, finalUrl) || pageImage(html) || "";
  try { image = image ? new URL(decode(image), finalUrl).toString() : ""; } catch (e) { image = ""; }
  if (!image.startsWith("https://")) image = "";

  let price = null, currency = "";
  const cand = [
    [meta["product:price:amount"] || meta["og:price:amount"] || meta["product:sale_price:amount"], meta["product:price:currency"] || meta["og:price:currency"]],
  ];
  for (const o of ld.offers.concat([].concat(prod.offers || []))) {
    const spec = o.priceSpecification && !Array.isArray(o.priceSpecification) ? o.priceSpecification : {};
    cand.push([o.price ?? o.lowPrice ?? spec.price, o.priceCurrency || spec.priceCurrency]);
  }
  // Déclinaisons (taille, couleur…) : la liste des offres JSON-LD de la page, et celle qui correspond au lien (?variant=…, Shopify)
  const variants = [], ldOffers = [...new Set(ld.offers.concat([].concat(prod.offers || [])))];
  for (const o of ldOffers.slice(0, 80)) {
    const spec = o.priceSpecification && !Array.isArray(o.priceSpecification) ? o.priceSpecification : {};
    const n = parsePrice(o.price ?? spec.price), c = String(o.priceCurrency || spec.priceCurrency || "EUR").toUpperCase();
    if (n !== null && n > 0 && c === "EUR") variants.push({ price: n, stock: findStock({ offers: [o] }), url: String(o.url || "") });
  }
  const chosen = selectedVariant(variants, finalUrl);
  if (chosen) cand.unshift([chosen.price, "EUR"]);
  for (const [p, c] of cand) {
    const n = parsePrice(p);
    if (n !== null && n > 0) { price = n; currency = String(c || "EUR").toUpperCase(); break; }
  }
  // On n'affiche que des prix en euros pour éviter les erreurs de lecture
  if (currency && currency !== "EUR") price = null;

  let store = meta["og:site_name"] || "";
  if (!store) { try { store = new URL(finalUrl).hostname.replace(/^www\./, ""); } catch (e) {} }
  const h = html.match(/<h1[^>]*>([\s\S]*?)<\/h1>/i);
  const heading = h ? decode(h[1].replace(/<[^>]*>/g, " ").replace(/\s+/g, " ")).slice(0, 160) : "";
  return {
    title: title.slice(0, 120), heading, image, price, store: store.slice(0, 80), ship: findShip(ldOffers),
    gtin: findGtin(prod, ld, html), stock: chosen && chosen.stock ? chosen.stock : findStock(ld, prod), name: String(prod.name || "").slice(0, 160),
    prices: chosen ? 1 : distinctPrices(cand),       // déclinaison désignée par le lien : lecture non ambiguë
    variants: variants.map(v => ({ price: v.price, stock: v.stock })),
  };
}

// Déclinaison désignée par le lien (?variant=ID) : l'offre JSON-LD dont l'adresse porte le même identifiant, sinon l'offre unique
// de la page (Shopify n'écrit alors que la déclinaison choisie). Sans ?variant= : aucune (la page montre plusieurs prix).
export function selectedVariant(variants, finalUrl) {
  let id = "";
  try { id = new URL(finalUrl).searchParams.get("variant") || ""; } catch (_) { /* adresse illisible */ }
  if (!/^\d+$/.test(id)) return null;
  const hit = variants.find(v => { try { return !!v.url && new URL(v.url, finalUrl).searchParams.get("variant") === id; } catch (_) { return false; } });
  if (hit) return hit;
  return variants.length === 1 ? variants[0] : null;
}

// Code-barres (EAN/GTIN) : 8, 12, 13 ou 14 chiffres
export function cleanGtin(v) {
  const d = String(v ?? "").replace(/\D/g, "");
  return [8, 12, 13, 14].includes(d.length) && !/^0+$/.test(d) ? d : "";
}
function findGtin(prod, ld, html) {
  const offers = ld.offers.concat([].concat(prod.offers || []));
  for (const o of [prod, ...offers]) {
    for (const k of ["gtin13", "gtin", "gtin14", "gtin12", "gtin8", "ean", "isbn"]) {
      const g = cleanGtin(o?.[k]);
      if (g) return g;
    }
  }
  const m = html.match(/"gtin(?:8|12|13|14)?"\s*:\s*"?(\d{8,14})"?/i);
  return m ? cleanGtin(m[1]) : "";
}

// Disponibilité annoncée par la page : "in", "out", "pre" ou "" (inconnue)
export function findStock(ld, prod = {}) {
  const list = (ld.offers || []).concat([].concat(prod.offers || []));
  const seen = new Set();
  for (const o of list) {
    const a = String(o?.availability ?? "").toLowerCase();
    if (/instock|limitedavailability|onlineonly|instoreonly/.test(a)) seen.add("in");
    else if (/outofstock|soldout|discontinued/.test(a)) seen.add("out");
    else if (/preorder|backorder|presale/.test(a)) seen.add("pre");
  }
  if (seen.has("in")) return "in";
  if (seen.has("out")) return "out";
  if (seen.has("pre")) return "pre";
  return "";
}

// Nombre de prix différents lus dans la page : s'il y en a plusieurs, la lecture est ambiguë
function distinctPrices(cand) {
  const s = new Set();
  for (const [p] of cand) { const n = parsePrice(p); if (n !== null && n > 0) s.add(n); }
  return s.size;
}

export function isPrivateIp(ip) {
  if (ip.includes(":")) {
    const l = ip.toLowerCase();
    return l === "::1" || l === "::" || l.startsWith("fc") || l.startsWith("fd") || l.startsWith("fe8") || l.startsWith("fe9") || l.startsWith("fea") || l.startsWith("feb") || l.startsWith("::ffff:");
  }
  const p = ip.split(".").map(Number);
  if (p.length !== 4 || p.some(n => !(n >= 0 && n <= 255))) return true;
  const [a, b] = p;
  return a === 0 || a === 10 || a === 127 || (a === 169 && b === 254) || (a === 172 && b >= 16 && b <= 31) ||
         (a === 192 && b === 168) || (a === 100 && b >= 64 && b <= 127) || a >= 224;
}

export function badHostname(h) {
  const l = h.toLowerCase();
  if (l === "localhost" || l.endsWith(".localhost") || l.endsWith(".local") || l.endsWith(".internal") || l.endsWith(".lan")) return true;
  if (/^\d+\.\d+\.\d+\.\d+$/.test(l) || l.includes(":") || l.startsWith("[")) return true; // adresses IP directes refusées
  return !l.includes(".");
}
