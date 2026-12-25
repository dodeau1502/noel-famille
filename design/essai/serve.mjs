// Serveur d'essai : sert site/ et simule les réponses noel_* (aucune base réelle). Lancer : node design/essai/serve.mjs (port 8801, ou PORT=…)
// Connexion : prénom (Dorian, Léa, Maman, Marc : code 1234 ; Mamie : premier code ; Papi : code réinitialisé ; « Bloqué »), ou dans la console :
// localStorage.setItem("session","essai"); location.reload(). Scénarios (rôles, date, erreurs…) : voir « Scénarios » plus bas (GET /_s?…).
import http from "node:http"; import fs from "node:fs"; import path from "node:path"; import {fileURLToPath} from "node:url";
const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = process.env.SITE ? path.resolve(process.env.SITE) : path.resolve(HERE, "../../site");   // SITE : servir une autre copie de la page (version d'avant)
const img = c => "data:image/svg+xml," + encodeURIComponent(`<svg xmlns='http://www.w3.org/2000/svg' width='200' height='200'><rect width='200' height='200' fill='${c}'/></svg>`);
let style = {c:"rouge", f:"etoiles", s:[{e:"⭐", x:90, y:5, z:2, r:10}, {e:"🎅", x:10, y:40, z:3, r:-10}, {k:"b", t:"J'adore !", x:70, y:75, z:2, r:0}]};
const THX = {audio:null, gif:null, n:0};   // « Mon merci » simulé : le son est un silence de 1 s, le GIF une image de 120 px
const GIF1 = Buffer.from('R0lGODlhAQABAIAAAP8AAAAAACwAAAAAAQABAAACAkQBADs=', 'base64');
const WAV = (() => { const n = 8000, b = Buffer.alloc(44 + n); b.write('RIFF', 0); b.writeUInt32LE(36 + n, 4); b.write('WAVEfmt ', 8); b.writeUInt32LE(16, 16); b.writeUInt16LE(1, 20); b.writeUInt16LE(1, 22); b.writeUInt32LE(8000, 24); b.writeUInt32LE(8000, 28); b.writeUInt16LE(1, 32); b.writeUInt16LE(8, 34); b.write('data', 36); b.writeUInt32LE(n, 40); b.fill(128, 44); return b; })();
const gifts = [
  {id:30, title:"Coffret de chocolats", price:20, url:"", image:"https://picsum.photos/seed/g1/300", shares:[], deco:{}, taken:true, by:"Dorian"},
  {id:1, title:"Casque audio sans fil avec réduction de bruit", price:89, url:"https://example.com/a", image:"https://picsum.photos/seed/g2/300", size:"", color:"Noir", note:"", top:true, shares:[], deco:{}, used:true, added:"2025-03-02"},
  {id:8, title:"Service à raclette", price:60, url:"", image:"", shares:[], deco:{}, occ:true, added:"2026-11-02"},
  {id:9, title:"Plante verte", price:25, url:"", image:"https://picsum.photos/seed/g4/300", shares:[], deco:{}, occ:true, taken:true, by:"Léa", added:"2026-11-02"},
  {id:2, title:"Livre de recettes", price:25, url:"", image:"https://picsum.photos/seed/g5/300", shares:[], deco:{}, added:"2025-01-10"},
  {id:3, title:"Pull en laine", price:45, size:"M", color:"Vert", url:"", image:"", shares:[], deco:{}},
  {id:4, title:"Jeu de société coopératif", price:35, url:"https://example.com/j", image:"https://picsum.photos/seed/g7/300", shares:[], deco:{}, taken:true, by:"Hugo"},
  {id:5, title:"Plaid tout doux", price:30, url:"", image:"https://picsum.photos/seed/g8/300", shares:[], deco:{}, taken:true, mine:true},
  {id:6, title:"Bougie parfumée", price:18, url:"", image:"https://picsum.photos/seed/g9/300", shares:[], deco:{}, multi:true, givers:[{name:"Léa"}]},
  {id:7, title:"Montre connectée", price:120, url:"https://example.com/m", store:"Darty", image:"https://picsum.photos/seed/g10/300", shares:[{name:"Léa", amount:30}], deco:{}},
];
const me = {id:1, name:"Dorian", admin:true, hasList:true};
const USAGE = [];
function usageStats(){
  const cnt = (k, f = x => x.v) => { const m = {}; for(const e of USAGE.filter(x => x.k === k)){ const v = f(e); m[v] = m[v] || {v, n:0, p:1, sec:0, err:0}; m[v].n++; m[v].sec += e.n || 0; if(k === "act" && e.n === 0) m[v].err++; } return Object.values(m).sort((a, b) => b.n - a.n); };
  const vis = USAGE.filter(x => x.k === "visit"), dv = k => { const m = {}; for(const v of vis){ const x = k === "app" ? (v.i.app ? "icone" : "navigateur") : k === "dark" ? (v.i.dark ? "sombre" : "clair") : v.i[k] || "?"; m[x] = (m[x] || 0) + 1; } return m; };
  const sec = USAGE.filter(x => x.k === "screen").reduce((s, x) => s + (x.n || 0), 0);
  const hours = Array.from({length:24}, (_, h) => [3, 9, 12, 18, 20, 21].includes(h) ? h % 7 + 1 : 0), dows = [4, 2, 3, 5, 6, 9, 7];
  return {from:new Date(Date.now() - 30 * 864e5).toISOString(), now:new Date().toISOString(), days:30, first:new Date(Date.now() - 3 * 864e5).toISOString(), events:USAGE.length + 180,
    visits:vis.length + 24, people_n:5, sec:sec + 7300, hours, dows,
    daily:Array.from({length:6}, (_, i) => ({d:new Date(Date.now() - (5 - i) * 864e5).toISOString().slice(0, 10), visits:[3, 5, 2, 7, 4, vis.length + 1][i], people:[2, 3, 2, 4, 3, 2][i]})),
    devices:{f:{tel:14, pc:6, tablette:2, ...dv("f")}, os:{ios:9, android:5, windows:4, ...dv("os")}, br:{safari:9, chrome:10, ...dv("br")}, app:{icone:6, navigateur:16, ...dv("app")}, dark:dv("dark"), notif:dv("notif")},
    screens:[...cnt("screen"), {v:"liste:autre", n:31, p:4, sec:2400}, {v:"accueil", n:40, p:5, sec:1500}], taps:[...cnt("tap"), {v:"go:liste:autre", n:25, p:4}], acts:[...cnt("act"), {v:"noel_gift_save", n:9, p:3, err:1}],
    feats:[{v:"musique", p:2, who:["Léa", "Dorian"]}, ...cnt("feat").map(f => ({v:f.v, p:1, who:["Dorian"]}))],
    people:[{id:1, name:"Dorian", me:true, visits:vis.length + 3, days:2, last:new Date().toISOString(), sec:sec + 900, hours, simple:false,
              devices:[{f:"pc", os:"mac", br:"chrome", app:false, n:3}], screens:cnt("screen"), taps:cnt("tap"), acts:cnt("act"), feats:[...new Set(USAGE.filter(x => x.k === "feat").map(x => x.v))]},
            {id:3, name:"Léa", visits:9, days:5, last:new Date(Date.now() - 3600e3).toISOString(), sec:3100, hours, simple:false, devices:[{f:"tel", os:"ios", br:"safari", app:true, n:9}],
              screens:[{v:"liste:autre", n:12, sec:1900}, {v:"accueil", n:10, sec:400}], taps:[{v:"go:liste:autre", n:11}], acts:[{v:"noel_gift_save", n:4}], feats:["musique"]},
            {id:4, name:"Mamie", visits:2, days:2, last:new Date(Date.now() - 4 * 864e5).toISOString(), sec:420, hours, simple:true, devices:[{f:"tablette", os:"android", br:"chrome", app:false, n:2}],
              screens:[{v:"accueil", n:3, sec:200}], taps:[], acts:[], feats:[]}]};
}
const PNG = fs.readFileSync(path.join(HERE, "p.png"));
const BETA = {on:true, rel:new Map()};
let AURA = {a:"or", t:"createur", e:"rayons", h:1, x:1}; let AS = 1;
const calls = []; let liked = false;
const R = {
  _calls: () => calls,
  // Demander plus d'idées : 2 demandes sur ma liste, 1 sur celle de Jules ; j'ai déjà demandé à Léa (3)
  noel_idea_asks: () => (globalThis.ASKS ??= {lists:[{id:1, n:2}, {id:7, n:1}], asked:[3]}),
  noel_ask_ideas: a => { const x = R.noel_idea_asks(); x.asked = x.asked.filter(i => i != a.p_member); if(a.p_on) x.asked.push(+a.p_member); calls.push(["ask", a]); return {ok:true}; },
  // « Le prix a changé ? » : Dorian (1) a une suggestion sur sa liste ; les autres en envoient
  noel_price_tips: () => (globalThis.PTIPS ??= {lists:[{gift:101, owner:1, title:"Casque audio", image:null, old:45, price:39.9, n:2, at:"2026-12-08T10:00:00Z"}], mine:{}}),
  noel_price_tip: a => { const x = R.noel_price_tips(); if(a.p_price == null) delete x.mine[a.p_gift]; else x.mine[a.p_gift] = a.p_price; calls.push(["ptip", a]); return {ok:true}; },
  noel_price_tip_answer: a => { const x = R.noel_price_tips(); x.lists = x.lists.filter(t => t.gift != a.p_gift); calls.push(["ptipans", a]); return {ok:true}; },
  // Invitations hors de la famille : une demande de Léa à valider, une validée, un lien pris, un invité arrivé
  noel_guest_requests_all: () => ({list: (globalThis.GR ??= [{id:3, name:"Sophie", owner:"Léa", ownerId:3, by:"Léa", guestId:null, state:"asked"}, {id:2, name:"Nina", owner:"Dorian", ownerId:1, by:"Dorian", guestId:21, state:"approved"}, {id:1, name:"Paul", owner:"Maman", ownerId:2, by:"Maman", guestId:20, state:"joined"}])}),
  noel_guests: () => ({list: R.noel_guest_requests_all().list.filter(x => x.ownerId === 1 || x.id === 3).map(x => ({id:x.id, name:x.name, state:x.state}))}),
  noel_guest_ask: a => { R.noel_guest_requests_all(); globalThis.GR.unshift({id:9, name:a.p_name, owner:"Dorian", ownerId:1, by:"Dorian", guestId:null, state:"asked"}); calls.push(["gask", a]); return {ok:true, id:9}; },
  noel_guest_accept: a => { R.noel_guest_requests_all().list.find(x => x.id == a.p_id).state = "approved"; return {ok:true}; },
  noel_guest_link: a => { const r = R.noel_guest_requests_all().list.find(x => x.id == a.p_id); r.state = "sent"; return {ok:true, invite:"0123456789abcdef0123456789abcdef", name:r.name, owner:r.owner}; },
  noel_guest_refuse: a => { globalThis.GR = R.noel_guest_requests_all().list.filter(x => x.id != a.p_id); return {ok:true}; },
  noel_idea_asks_seen: a => { const x = R.noel_idea_asks(); x.lists = x.lists.filter(l => l.id != a.p_member); return {ok:true}; },
  // Réactions sous une liste : la mienne (1) montre les nombres et les prénoms ; les autres, les nombres et mes choix
  noel_comments: a => ({can_write:true, owner:globalThis.CMOWN??false, unanswered:(globalThis.CM??[]).filter(x=>!x.reply).length || 1, list: (globalThis.CM ??= [{id:2, by:{id:3, name:"Léa"}, at:"2026-12-05T10:00:00Z", body:"Super liste, bravo !", mine:false, reply:"Merci Léa 💚", reply_at:"2026-12-05T12:00:00Z", reply_by:"Dorian", can_remove:true}, {id:1, by:{id:5, name:"Papi"}, at:"2026-12-04T10:00:00Z", body:"Tu veux toujours le casque ?", mine:false, reply:null, reply_at:null, reply_by:null, can_remove:true}]).slice()}),
  noel_comment_add: a => { (globalThis.CM ??= []).unshift({id:Date.now()%100000, by:{id:1, name:"Dorian"}, at:new Date().toISOString(), body:a.p_body, mine:true, reply:null, reply_at:null, reply_by:null, can_remove:true}); return {ok:true}; },
  noel_comment_reply: a => { const c=(globalThis.CM ??= []).find(x=>x.id==a.p_id); if(c){c.reply=a.p_body||null; c.reply_by="Dorian"; c.reply_at=new Date().toISOString();} return {ok:true}; },
  noel_comment_remove: a => { globalThis.CM = (globalThis.CM ?? []).filter(x=>x.id!=a.p_id); return {ok:true}; },
  noel_ports: () => ({ports: (globalThis.PT ??= {}), paid: (globalThis.PP ??= {})}),
  noel_paid_port: a => { const t = (globalThis.PP ??= {}); if(a.p_port == null) delete t[a.p_gift]; else t[a.p_gift] = a.p_port; return {ok:true}; },
  noel_gift_port: a => { const t = (globalThis.PT ??= {}); if(a.p_port == null) delete t[a.p_id]; else t[a.p_id] = a.p_port; return {ok:true}; },
  noel_reactions: a => a.p_member == 1 ? {counts:{"💚":2, "😍":3, "🎉":1}, mine:[], names:["Léa", "Papi", "Hugo"]} : (globalThis.RX ??= {counts:{"💚":2, "😍":1}, mine:["😍"]}),
  noel_react: a => { const x = R.noel_reactions(a); x.counts[a.p_emoji] = Math.max(0, (x.counts[a.p_emoji] || 0) + (a.p_on ? 1 : -1)); if(!x.counts[a.p_emoji]) delete x.counts[a.p_emoji]; x.mine = a.p_on ? [...new Set([...x.mine, a.p_emoji])] : x.mine.filter(e => e !== a.p_emoji); calls.push(["react", a]); return {ok:true}; },
  // Qui est en ligne : HERE=0 (personne), HERE=1 (Léa), sinon quatre personnes dont une qui offre seulement
  noel_here: a => a.p_away ? {ok:true} : {people:[{id:3, name:"Léa", hasList:true}, {id:5, name:"Papi", hasList:true}, {id:2, name:"Maman", hasList:true}, {id:9, name:"Tata Zoé", hasList:false}].slice(0, process.env.HERE ? +process.env.HERE : 4)},
  noel_gift_keep: a => (calls.push(["keep", a]), {ok:true}), noel_gift_delete: a => (calls.push(["del", a]), {ok:true}),
  // Gestion de la famille (#famille) : quelques comptes de chaque sorte
  noel_admin: () => ({members:[{id:1, name:"Dorian", login:"dorian", admin:true, active:true, groups:[1, 2]}, {id:2, name:"Maman", login:"maman", active:true, groups:[1]}, {id:3, name:"Léa", login:"lea", active:true, groups:[1, 2]},
    {id:4, name:"Mamie", login:"mamie", active:false, groups:[1]}, {id:5, name:"Papi", login:"papi", active:false, reset:"pending", groups:[2]}, {id:6, name:"Tonton Marc", login:"marc", active:true, groups:[2]}, {id:7, name:"Jules", login:"jules", active:false, groups:[1]}],
    groups:[{id:1, name:"Côté maman"}, {id:2, name:"Côté papa"}], removed:[{id:9, name:"Ancien compte"}], removedGroups:[]}),
  noel_admin_views: () => ({members:[{id:1, hasList:true, seesAll:true, sees:[], hiddenFrom:[], managers:[]}, {id:2, hasList:true, seesAll:true, sees:[], hiddenFrom:[3], managers:[], parent:"mere", simple:true},
    {id:3, hasList:true, seesAll:true, sees:[], hiddenFrom:[], managers:[]}, {id:4, hasList:true, seesAll:true, sees:[], hiddenFrom:[], managers:[]}, {id:5, hasList:true, seesAll:false, sees:[2], hiddenFrom:[], managers:[]},
    {id:6, hasList:false, seesAll:true, sees:[], hiddenFrom:[], managers:[]}, {id:7, hasList:true, seesAll:true, sees:[], hiddenFrom:[], managers:[1, 2]}]}),
  noel_admin_occasion: a => (calls.push(["occ", a]), {ok:true}), noel_admin_parent: a => (calls.push(["parent", a]), {ok:true}),
  noel_home: () => AS === 3 ? ({me:{id:3, name:"Léa", admin:false, hasList:true, count:3}, groups:[{id:1, name:"Famille", members:[{id:1, name:"Dorian", count:6, offered:1, free:4}, {id:2, name:"Maman", count:7, offered:0, free:5}, {id:5, name:"Papi", count:5, offered:0, free:5}, {id:4, name:"Mamie", count:0, offered:0}]}], managed:[], offering:[]}) : ({me:{...me, count:6, birth:[12,2], occasion:{k:"cremaillere", d:"2026-12-20", t:null}}, groups:[{id:1, name:"Côté maman", members:[{id:2, name:"Maman", count:7, offered:1, birth:[3,2], fete:"mere", occasion:{k:"mariage", d:"2027-06-12", t:"Mariage de Maman et Jean"}}, {id:3, name:"Léa", count:3, offered:0, birth:[12,14]}, {id:4, name:"Mamie", count:0, offered:0, birth:[12,8]}]}, {id:2, name:"Côté papa", members:[{id:3, name:"Léa", count:3, offered:0, birth:[1,14]}, {id:5, name:"Papi", count:5, offered:0}, {id:6, name:"Tonton Marc", count:2, offered:0}]}], managed:[{id:7, name:"Jules", count:4}], offering:[{id:5, title:"Plaid tout doux", ownerId:2, ownerName:"Maman", price:30, shares:[], bought:true, paid:28}, {id:9, title:"Écharpe", ownerId:3, ownerName:"Léa", price:20, shares:[], bought:false, received:true}]}),
  noel_faces: () => ({faces:{}, styles:{1:style, 2:{c:"rouge", f:"flocons", p:"manuscrite", fm:"etiquette", sp:"guirlande", ou:globalThis.OUV || "enveloppe", s:[{k:"v", v:"polenord", x:88, y:4, z:2, r:12}, {k:"v", v:"houx", x:10, y:4, z:2, r:-10}, {k:"v", v:"kraft", x:90, y:55, z:1, r:-8}, {k:"v", v:"etoile", x:10, y:80, z:1, r:0}]}, 3:{c:"orange", f:"automne", s:[{k:"v", v:"feuille", x:10, y:5, z:2, r:-20}]}}, login:"dorian", auras:AURA ? {1:AURA} : {}, creators:{1:"Dorian"}, beta:BETA.on, feats:[...BETA.rel.keys()]}),
  _ouv: a => { globalThis.OUV = a.k; return {ok:true}; },
  noel_birthday_wishes: a => a.p_member == 1 ? {today:true, count:2, names:["Léa", "Papi"]} : {today:true, count:1, mine:!!globalThis.WISHED},
  noel_birthday_wish: a => (globalThis.WISHED = true, calls.push(["wish", a]), {ok:true}),
  noel_souvenirs: () => ({souvenirs:{"21":{n:"Offert par Mamie, je l'adore !", i:"abcdefabcdefabcdefabcdef"}}}),
  noel_souvenir_save: a => (calls.push(["souv", a]), {ok:true}),
  noel_style_likes: a => a.p_member == 1 ? {count:2, names:["Léa", "Papi"]} : {count:1, mine:liked},
  noel_style_like: a => (calls.push(["like", a]), liked = a.p_on, {ok:true}),
  noel_take: a => (calls.push(["take",a]), {ok:true}), noel_release: a => (calls.push(["release",a]), {ok:true}), noel_bought: a => (calls.push(["bought",a]), {ok:true}), noel_paid: a => (calls.push(["paid",a]), {ok:true}), noel_gift_deco: a => (calls.push(["deco",a]), {ok:true}), noel_gift_save: a => { calls.push(["save",a]); let id = a.p_id; if(!id){ id = 500 + gifts.length; gifts.push({id, title:a.p_title, price:a.p_price, url:a.p_url, image:a.p_image, shares:[], deco:{}}); } return {ok:true, id}; },
  noel_list: a => ({member:{id:a.p_member || 1, name:a.p_member == 2 ? "Maman" : "Dorian", birth:[12,2], occasion:{k:"cremaillere", d:"2026-12-20", t:null}}, mine:(a.p_member || 1) == AS, manage:false, gifts,
    received:(a.p_member || 1) == 1 ? [{id:21, title:"Écharpe en laine rouge", image:"https://picsum.photos/seed/g11/300", year:2025}, {id:22, title:"Coffret de thés du monde", image:"", year:2025}, {id:23, title:"Vélo de ville", image:"", given:"2026-05"}] : []}),
  // Plusieurs listes simulées : Maman (2) en a une, moi aussi
  noel_order: () => ({ok:true, ...(globalThis.ORD ??= {secs:[], gifts:[]})}),
  noel_order_save: a => { calls.push(["order", a]); globalThis.ORD = {secs:a.p_secs, gifts:a.p_gifts}; return {ok:true}; },
  noel_wishlists: () => { const W = (globalThis.WL ??= {lists:[{id:11, owner:2, kind:"anniv", title:"Anniversaire", date:"2027-01-04"}, {id:12, owner:1, kind:"mariage", title:"Notre mariage", date:null}], gifts:{2:11, 3:12}});
    return {lists:W.lists.filter(x => !x.off).map(x => ({...x, n:Object.values(W.gifts).filter(v => v === x.id).length})), gifts:Object.fromEntries(Object.entries(W.gifts).filter(([, v]) => W.lists.some(x => x.id === v && !x.off)))}; },
  noel_wishlist_save: a => { calls.push(["wlsave", a]); R.noel_wishlists(); let x = globalThis.WL.lists.find(y => y.id === a.p_id); if(!x) globalThis.WL.lists.push(x = {id:100 + globalThis.WL.lists.length, owner:a.p_member}); Object.assign(x, {kind:a.p_kind, title:a.p_title, date:a.p_date}); return {ok:true, id:x.id}; },
  noel_wishlist_remove: a => { R.noel_wishlists(); globalThis.WL.lists.find(y => y.id === a.p_id).off = true; return {ok:true}; },
  noel_gift_wishlist: a => { calls.push(["wlgift", a]); R.noel_wishlists(); globalThis.WL.gifts[a.p_gift] = a.p_list || 0; return {ok:true}; },
  // Liste privée simulée
  noel_private: () => { const P = (globalThis.PRIV ??= [{id:2, title:"Appareil photo instantané", price:79, url:"https://example.com/p", store:"Fnac", image:"https://picsum.photos/seed/p1/300", top:true}, {id:1, title:"Cours de poterie", note:"Un samedi"}]);
    return {ideas:P.filter(x => !x.off && !x.moved), trash:P.filter(x => x.off)}; },
  noel_private_save: a => { calls.push(["psave", a]); R.noel_private(); const x = globalThis.PRIV.find(y => y.id === a.p_id); if(x) Object.assign(x, a.p_data); else globalThis.PRIV.unshift({id:Date.now() % 100000, ...a.p_data}); return {ok:true}; },
  noel_private_note: () => ({ok:true, text:globalThis.PNOTE ?? "Station d'accueil / Cloneur hors-ligne pour disques durs et SSD SATA 2,5\"/3,5\" (ex. Sabrent / UGREEN) (~25 € à 38 €)\n\nRuban LED adressable haute densité COB (ex. Govee Neon Rope / COB Strip) (~30 € à 49 €)\n\nBouton poussoir sans fil domotique"}),
  noel_private_note_save: a => { calls.push(["pnote", a]); if(typeof a.p_text !== "string" || a.p_text.length > 5000) return {error:"invalid"}; globalThis.PNOTE = a.p_text; return {ok:true}; },
  noel_private_remove: a => { calls.push(["premove", a]); R.noel_private(); globalThis.PRIV.find(y => y.id === a.p_id).off = a.p_removed; return {ok:true}; },
  noel_private_move: a => { calls.push(["pmove", a]); R.noel_private(); const x = globalThis.PRIV.find(y => y.id === a.p_id); x.moved = true; gifts.push({...x, id:900 + x.id, shares:[], deco:{}}); return {ok:true, id:900 + x.id}; },
  noel_trash: () => ({gifts:[]}), noel_news: () => ({news:{5:2}}), noel_seen: () => ({ids:[]}),
  noel_style_save: a => { calls.push(["style",a]); style = a.p_style; return {ok:true}; },
  noel_photo_add: a => (calls.push(["photo", a.p_data.length]), {ok:true, id:"abcdefabcdefabcdefabcdef"}),
  noel_suggestions: () => ({suggestions:[{id:1, name:"Léa", body:"Pouvoir trier par prix ?", at:"2026-12-01", done:false, reply:null}, {id:2, name:"Papi", body:"Le texte est trop petit", at:"2026-11-30", done:true, reply:"Profil → Texte agrandi !"}]}),
  noel_my_suggestions: () => ({suggestions:[{id:3, body:"Une idée de moi", at:"2026-12-02", reply:"Merci, c'est noté !", replied:"2026-12-02T10:00:00"}, {id:4, body:"Autre idée", at:"2026-11-28", reply:null, replied:null}]}),
  noel_suggestion_reply: a => (calls.push(["reply", a]), {ok:true}),
  noel_since: () => ({now:new Date().toISOString(), since:new Date(Math.floor(Date.now() / 864e5) * 864e5 - 2*864e5).toISOString(),   // date fixe sur la journée : la page doit être comparable d'un passage à l'autre
    people:[{id:7, name:"Jules", kid:true, ideas:0, taken:1, by:["Mamie"]}, {id:3, name:"Léa", kid:false, ideas:3, taken:0, by:[]}, {id:5, name:"Papi", kid:false, ideas:1, taken:2, by:["Léa", "Tonton Marc"]}],
    offers:[{id:5, title:"Plaid tout doux", ownerId:2, ownerName:"Maman", kind:"changed"}],
    likes:[{id:1, name:"Dorian", mine:true, names:["Léa", "Papi"]}], replies:1}),
  noel_thanks_mine: () => ({audio:THX.audio, gif:THX.gif, mime:THX.audio ? "audio/wav" : null}),
  noel_thanks_save: a => { THX[a.p_kind] = a.p_data ? "a1b2c3d4e5f6a7b8c9d0e1f" + (++THX.n % 10) : null; calls.push(["thanks_save", a.p_kind, (a.p_data || "").length, a.p_mime]); return {ok:true, id:THX[a.p_kind]}; },
  noel_thanks: a => ({audio:THX.audio, gif:THX.gif, mime:"audio/wav"}),
  noel_since_done: a => (calls.push(["since_done", a]), {ok:true}),
  noel_messages: () => ({list:(globalThis.MSG ??= [{id:1, by:"Dorian", at:"2026-12-07T10:00:00Z", body:"Salut les testeurs !\nDites-moi si la musique marche sur vos téléphones."}]).slice(), testers:["Léa", "Papi"]}),
  noel_message_send: a => { const l = R.noel_messages(); const id = Date.now() % 100000; globalThis.MSG = [...l.list, {id, by:"Dorian", at:new Date().toISOString(), body:a.p_body}]; return {ok:true, id}; },
  noel_message_remove: a => { globalThis.MSG = R.noel_messages().list.filter(m => m.id != a.p_id); return {ok:true}; },
  // Profil d'une personne : jamais ce qui est sur la liste de celui qui regarde (ici : rien pour « Dorian » quand c'est lui qui regarde)
  noel_person_offers: a => { const id = +a.p_member; return {ok:true, member:{id, name:id === 1 ? "Dorian" : id === 2 ? "Maman" : "Léa", hasList:true}, bio:globalThis.PBIO ?? "Fan de chocolat et de randonnée", canEdit:id === 1, show:globalThis.PSHOW ?? true, canList:id !== 1, hidden:globalThis.PHIDE === true,
    offers:globalThis.PHIDE === true ? [] : [{id:2, name:"Maman", gifts:[{id:90, title:"Écharpe en soie", price:35, image:img("#9fdcb4"), part:false}, {id:91, title:"Montre connectée", price:120, image:"", part:true}]}, {id:4, name:"Papi", gifts:[{id:92, title:"Livre de jardinage", price:22, image:img("#f6d58a"), part:false}]}]}; },
  noel_person_save: a => (globalThis.PBIO = a.p_bio, globalThis.PSHOW = a.p_show, {ok:true}),
  noel_beta_save: a => (BETA.on = !!a.p_on, {ok:true}),
  noel_feature_release: a => (a.p_on ? BETA.rel.set(a.p_key, new Date().toISOString()) : BETA.rel.delete(a.p_key), {ok:true}),
  noel_features: () => ({released:Object.fromEntries(BETA.rel), testers:BETA.on ? ["Dorian"] : []}),
  noel_aura_save: a => { calls.push(["aura", a]); AURA = a.p_aura && Object.keys(a.p_aura).length ? a.p_aura : null; return {ok:true}; },
  // Usage du site (2027-01-20-noel-usage) : les lots reçus sont gardés en mémoire (GET /_usage les montre) ; la lecture en fait un résumé
  noel_usage_send: a => { const ev = Array.isArray(a.p_events) ? a.p_events : []; for(const e of ev) USAGE.push({...e, sess:a.p_sess}); return {ok:true, kept:ev.length}; },
  noel_usage_stats: () => usageStats(),
  noel_admin_stats: () => ({people:[{id:2,name:"Maman",active:true,at:new Date().toISOString()},{id:3,name:"Léa",active:true,at:new Date(Date.now()-2*864e5).toISOString()},{id:4,name:"Mamie",active:true,at:new Date(Date.now()-45*864e5).toISOString()},{id:5,name:"Papi",active:false,at:null},{id:7,name:"Jules",child:true,at:null}], ideas:42, ideas_week:6, lists:5, taken_week:3, suggestions_open:2, suggestions_week:1, photos:57, photos_mb:4.2, db_mb:18.6}),
  _as: a => { AS = a.id; return {ok:true}; },
  _admin: a => { me.admin = !!a.on; return {ok:true}; },
};
/* ---------- Scénarios (lot 0 de la refonte v4) ----------
   GET /_s?who=lea&beta=0&feats=all&date=2026-12-20&err=noel_take:throttled&delay=800&empty=liste
   remet l'état simulé à zéro et choisit un scénario (GET /_s sans rien = Dorian, comme avant). Tout est simulé : aucune base réelle.
   who   : dorian (administrateur, gère Jules), lea (membre ordinaire), mamie (mode simple), marc (offre seulement, sans liste),
           maman (gère la liste de Jules, sans être administratrice)
   beta  : 1 / 0 (bêta-testeur ; par défaut oui pour Dorian seulement) · feats : all (toutes les nouveautés validées) ou rien
   date  : AAAA-MM-JJ (date de l'appareil, injectée dans la page) · err : fn:code,fn:code (réponse {error}) · delay : ms par appel
   empty : liste (ma liste vide), tout (aucun groupe, rien offert) · offer : simple (J'offre réduit) · track : 0 (suivi automatique éteint)
   hour  : heure de l'appareil avec date (10 par défaut) · recus : 1 = après Noël, cadeaux à valider (noel_received_ask)
   Règle 1 respectée par la simulation : sur sa propre liste, noel_list ne renvoie jamais rien sur les réservations. */
const FEATURE_KEYS = [...fs.readFileSync(path.join(ROOT, "index.html"), "utf8").split("const FEATURES = [")[1].split("];")[0].matchAll(/\{k:"([a-z0-9-]+)"/g)].map(m => m[1]);
const SC0 = {pris:"1", who:"dorian", beta:"", feats:"", date:"", err:"", delay:"0", empty:"", offer:"", track:"1", mail:"1", hour:"10", recus:"0"};
let SC = {...SC0};
const PEOPLE = {
  1:{id:1, name:"Dorian", login:"dorian", admin:true, hasList:true, birth:[12,2], groups:[1, 2]},
  2:{id:2, name:"Maman", login:"maman", hasList:true, birth:[1,4], fete:"mere", groups:[1]},
  3:{id:3, name:"Léa", login:"lea", hasList:true, birth:[12,14], groups:[1, 2]},
  4:{id:4, name:"Mamie", login:"mamie", hasList:true, birth:[12,8], groups:[1]},
  5:{id:5, name:"Papi", login:"papi", hasList:true, groups:[2]},
  6:{id:6, name:"Tonton Marc", login:"marc", hasList:false, groups:[2]},
  7:{id:7, name:"Jules", login:"jules", hasList:true, child:true, groups:[1], managers:[1, 2]},
};
const WHO = {dorian:1, lea:3, mamie:4, marc:6, maman:2};
const meId = () => WHO[SC.who] || 1;
const GROUPS = [{id:1, name:"Côté maman"}, {id:2, name:"Côté papa"}];
const managedBy = id => Object.values(PEOPLE).filter(p => (p.managers || []).includes(id));
const pic = s => "https://picsum.photos/seed/" + s + "/300";
const LISTS = {
  2:[{id:40, title:"Bougie parfumée au figuier", price:24, image:pic("m1"), top:true, url:"https://example.com/bougie", store:"Nature & Découvertes"},
     {id:41, title:"Livre « L'art du jardin »", price:32, image:pic("m2"), taken:true, by:"Léa"},
     {id:42, title:"Peignoir doux", price:55, size:"M", color:"Bleu nuit", image:pic("m3"), shares:[{name:"Papi", amount:20}]},
     {id:43, title:"Carte cadeau librairie", price:30, image:"", multi:true, givers:[{name:"Papi"}]},
     {id:44, title:"Sécateur de jardin", price:28, image:pic("m5"), taken:true, by:"Tonton Marc"},
     {id:45, title:"Plaid tout doux", price:30, image:pic("g8"), taken:true, mine:true}],
  3:[{id:50, title:"Casque de vélo", price:49, image:pic("l1"), size:"S"},
     {id:51, title:"Puzzle 1000 pièces", price:19, image:pic("l2"), taken:true, by:"Maman"},
     {id:52, title:"Écharpe", price:20, image:pic("l3"), taken:true, mine:true}],
  4:[],
  5:[{id:60, title:"Livre de recettes du Sud-Ouest", price:25, image:pic("p1")},
     {id:61, title:"Pantoufles", price:35, size:"43", image:"", taken:true, by:"Maman"},
     {id:62, title:"Radio portable", price:45, image:pic("p3"), url:"https://example.com/radio", store:"Darty"},
     {id:63, title:"Jeu de cartes", price:12, image:pic("p4")},
     {id:64, title:"Gants en cuir", price:40, image:pic("p5"), top:true}],
  7:[{id:70, title:"Draisienne", price:69, image:pic("j1"), taken:true, by:"Mamie"},
     {id:71, title:"Livre d'images des animaux", price:14, image:pic("j2")},
     {id:72, title:"Pyjama dinosaure", price:22, size:"4 ans", image:pic("j3")},
     {id:73, title:"Cubes en bois", price:30, image:"", shares:[{name:"Dorian", amount:15, mine:true}]}],
};
const RESERV = ["taken", "by", "mine", "shares", "givers"];
const own = g => Object.fromEntries(Object.entries(g).filter(([k]) => !RESERV.includes(k)));
const giftsOf = id => (id === 1 ? gifts : LISTS[id] || []).map(g => ({shares:[], deco:{}, ...g})).map(g => SC.pris === "0" ? {...own(g), shares:[]} : g);   // pris=0 : personne n'a rien pris (contrôle de la règle 1)
let STY = {};   // styles imposés par POST /_deco {id, style} (contrôle de la géométrie des stickers)
const ORIG = {noel_list:R.noel_list, noel_faces:R.noel_faces, noel_comments:R.noel_comments, noel_home:R.noel_home, noel_trash:R.noel_trash, noel_reactions:R.noel_reactions, noel_style_likes:R.noel_style_likes};
const offering = () => {
  if(SC.empty === "tout") return [];
  const all = [
    {id:45, title:"Plaid tout doux", ownerId:2, ownerName:"Maman", price:30, image:pic("g8"), shares:[], bought:true, paid:28, at:"2026-12-01"},
    {id:43, title:"Carte cadeau librairie", ownerId:2, ownerName:"Maman", price:30, image:"", multi:true, shares:[], bought:false, at:"2026-12-03"},
    {id:73, title:"Cubes en bois", ownerId:7, ownerName:"Jules", price:30, image:"", amount:15, buyer:true, bought:false,
      shares:[{name:"Dorian", amount:15, buyer:true, mine:true}, {name:"Léa", amount:15}], at:"2026-12-02"},
    {id:42, title:"Peignoir doux", ownerId:2, ownerName:"Maman", price:55, image:pic("m3"), amount:20, settled:false,
      shares:[{name:"Papi", amount:20, buyer:true, bought:true, paid:55}, {name:"Dorian", amount:20, mine:true}], at:"2026-12-04"},
    {id:62, title:"Radio portable", ownerId:5, ownerName:"Papi", price:45, image:pic("p3"), url:"https://example.com/radio", shares:[], bought:false, ship:[10, 20], at:"2026-12-05",
      changed:true, was:{price:[39, 45], title:["Radio", "Radio portable"]}},
    {id:64, title:"Gants en cuir", ownerId:5, ownerName:"Papi", price:40, image:pic("p5"), shares:[], bought:true, at:"2026-11-28"},
    {id:52, title:"Écharpe", ownerId:3, ownerName:"Léa", price:20, image:pic("l3"), shares:[], bought:false, received:true},
    {id:63, title:"Jeu de cartes", ownerId:5, ownerName:"Papi", price:12, image:pic("p4"), shares:[], bought:false, removed:true},
  ];
  if(SC.offer === "simple") return all.slice(0, 2);
  if(meId() === 1) return all;
  if(meId() === 3) return all.filter(o => o.ownerId !== 3).slice(0, 4);
  if(meId() === 6) return all.filter(o => [2, 5].includes(o.ownerId)).slice(0, 3);
  return all.filter(o => o.ownerId !== meId()).slice(0, 2);
};
const TRACKS = {45:{number:"6A12345678901", status:"Delivered", delivered:"2026-12-06T10:12:00Z", checked:"2026-12-07T09:00:00Z"},
  64:{number:"LP987654321FR", status:"OutForDelivery", event:"Colis en cours de livraison", place:"Bordeaux", at:"2026-12-08T07:40:00Z", checked:"2026-12-08T08:00:00Z"},
  73:{state:"todo"}};
const visible = me => [...new Set(PEOPLE[me].groups.flatMap(g => Object.values(PEOPLE).filter(p => p.id !== me && p.groups.includes(g)).map(p => p.id)))];
const memberCard = id => { const p = PEOPLE[id], gl = giftsOf(id); const mine = offering().filter(o => o.ownerId === id && !o.removed && !o.received).length;
  return {id, name:p.name, count:gl.length, offered:mine, free:gl.filter(g => (!g.taken || g.multi) && !g.mine).length, birth:p.birth, fete:p.fete}; };
Object.assign(R, {
  noel_home: () => { const id = meId(), p = PEOPLE[id];
    const me = {id, name:p.name, admin:!!p.admin, hasList:p.hasList, count:SC.empty ? 0 : giftsOf(id).length, birth:p.birth, occasion:id === 1 ? {k:"cremaillere", d:"2026-12-20", t:null} : null};
    const groups = SC.empty === "tout" ? [] : GROUPS.filter(g => p.groups.includes(g.id)).map(g => ({...g, members:Object.values(PEOPLE).filter(x => x.id !== id && x.groups.includes(g.id) && x.hasList && !managedBy(id).includes(x)).map(x => memberCard(x.id))}));
    return {me, groups, managed:managedBy(id).map(x => memberCard(x.id)), offering:offering()}; },
  noel_list: a => { const id = +(a.p_member || meId()), me = meId(), p = PEOPLE[id] || PEOPLE[1];
    if(id !== me && !visible(me).includes(id) && !managedBy(me).some(x => x.id === id) && !PEOPLE[me].admin) return {error:"denied"};
    const mine = id === me, manage = managedBy(me).some(x => x.id === id);
    let gl = SC.empty && mine ? [] : giftsOf(id).filter(g => ![52, 63].includes(g.id));   // 52 déjà reçu, 63 retiré (voir offering)
    if(!mine && SC.pris !== "0"){   // ce que la personne connectée offre (« J'offre ») se retrouve sur la liste : « Tu offres »
      const off = Object.fromEntries(offering().filter(o => !o.removed && !o.received).map(o => [o.id, o]));
      gl = gl.map(g => { const o = off[g.id];
        if(!o) return g.mine ? {...g, mine:false, by:"Hugo"} : g;
        if(o.multi) return {...g, givers:[...(g.givers || []), {name:PEOPLE[me].name, mine:true}]};
        if(o.amount) return {...g, taken:false, shares:o.shares.map(x => ({name:x.name, amount:x.amount, mine:!!x.mine, buyer:!!x.buyer}))};
        return {...g, taken:true, mine:true, by:""}; }); }
    if(mine) gl = gl.map(own);                                           // règle 1 : rien sur les réservations de sa propre liste
    const base = id === 1 ? ORIG.noel_list({p_member:1}) : {received:[]};
    return {member:{id, name:p.name, birth:p.birth, occasion:id === 1 ? {k:"cremaillere", d:"2026-12-20", t:null} : null}, mine, manage, gifts:gl,
      received:mine || manage ? (id === 1 ? base.received : id === 7 ? [{id:79, title:"Doudou lapin", image:"", year:2025}] : []) : []}; },
  // Après Noël (2027-02-10-noel-recus) : ce qui était pris est à valider (Dorian : sa liste et celle de Jules), et ce que j'ai offert
  noel_received_ask: () => { if(SC.recus !== "1") return {year:2026, ask:[], done:[], wait:[], given:[]};
    const me = meId(), own = [me, ...managedBy(me).map(x => x.id)], A = globalThis.REC ??= {};
    const cards = own.flatMap(id => giftsOf(id).filter(g => g.taken || g.multi && (g.givers || []).length || (g.shares || []).length).slice(0, 4).map(g => ({id:g.id, title:g.title, image:g.image, price:g.price, multi:!!g.multi, details:g.color || null, owner:id, name:PEOPLE[id].name, year:2026})));
    const giv = offering().filter(o => !o.removed && !o.received && !own.includes(o.ownerId));
    return {year:2026, ask:cards.filter(x => !A[x.id]), done:cards.filter(x => A[x.id]).map(x => ({...x, answer:A[x.id]})),
      wait:[...giv.filter((o, i) => i > 1 && !o.multi).map(o => ({id:o.id, owner:o.ownerId})), {id:41, owner:2}, {id:61, owner:5}],
      given:giv.map((o, i) => ({id:o.id, title:o.title, image:o.image, owner:o.ownerId, name:o.ownerName, multi:!!o.multi, state:i === 0 ? "yes" : i === 1 ? "no" : "wait", free:i === 1}))}; },
  noel_admin_recus: a => { const H = globalThis.HELD ??= new Set([2]); if(a.p_ask != null){ calls.push(["recusfam", a]); a.p_ask ? H.delete(a.p_group) : H.add(a.p_group); }
    return {ok:true, open:SC.recus === "1", groups:R.noel_admin().groups.map(g => ({id:g.id, held:H.has(g.id)}))}; },
  noel_received_answer: a => { const A = globalThis.REC ??= {}; calls.push(["recu", a]); a.p_answer ? A[a.p_gift] = a.p_answer : delete A[a.p_gift]; return {ok:true}; },
  noel_faces: () => { const f = ORIG.noel_faces(), id = meId();
    const beta = SC.beta === "" ? id === 1 && BETA.on : SC.beta === "1";
    return {...f, styles:{...f.styles, ...STY}, login:PEOPLE[id].login, auras:id === 1 ? f.auras : f.auras, beta, feats:SC.feats === "all" ? [...FEATURE_KEYS, ...BETA.rel.keys()] : [...BETA.rel.keys()],
      simple:id === 4 ? true : (f.simple ?? false), theme:(globalThis.THM ??= {})[id] ?? null}; },
  noel_theme_save: a => { (globalThis.THM ??= {})[meId()] = a.p_theme; calls.push(["theme", a]); return {ok:true}; },
  noel_comments: a => { const r = ORIG.noel_comments(a), mine = +a.p_list === meId() || managedBy(meId()).some(x => x.id === +a.p_list);
    return {...r, can_write:!mine, owner:mine}; },
  noel_trash: a => ({gifts:+a.p_member === meId() && !SC.empty ? [{id:90, title:"Mug « Meilleur papa »", image:pic("t1")}] : []}),
  noel_tracks: () => ({tracks:TRACKS}),
  // Mes colis (2027-01-22-noel-colis) : scénario « mail » = 0 (aucune boîte), sinon une boîte Yahoo et des colis
  noel_mail_links: () => ({links:SC.mail === "0" ? [] : (globalThis.MLINKS ??= [{id:1, provider:"imap", address:"maman@yahoo.fr", state:"ok", synced:new Date(Date.now() - 180e3).toISOString()}])}),
  noel_mail_unlink: a => { globalThis.MLINKS = (globalThis.MLINKS || []).filter(l => l.id !== +a.p_id); return {ok:true}; },
  noel_parcels: () => ({parcels:SC.mail === "0" ? [] : (globalThis.PARCELS ??= [
    {id:1, gift:62, match:"auto", giftTitle:"Radio portable", for:"Papi", store:"Fnac", mode:"relay", status:"ready", place:"Relais Tabac du Centre", addr:"12 rue de la République, Lyon", code:"4821", until:new Date(Date.now() + 864e5).toISOString().slice(0, 10), carrier:"Mondial Relay", number:"6A1234567890", source:"imap"},
    {id:2, gift:45, match:"auto", giftTitle:"Plaid tout doux", for:"Maman", store:"Maisons du Monde", mode:"relay", status:"ready", place:"Relais Tabac du Centre", addr:"12 rue de la République, Lyon", code:"7730", until:new Date(Date.now() + 5 * 864e5).toISOString().slice(0, 10), source:"imap"},
    {id:3, match:"ask", store:"Fnac", items:"Casque Sony WH-1000XM5", mode:"store", status:"ready", place:"Fnac Lyon Part-Dieu", order:"F123456", source:"imap", suggest:[{id:31, title:"Casque audio sans fil", for:"Léa", mine:false}]},
    {id:4, gift:64, match:"auto", giftTitle:"Gants en cuir", for:"Papi", store:"Amazon", mode:"home", status:"shipped", eta:new Date(Date.now() + 2 * 864e5).toISOString().slice(0, 10), carrier:"Colissimo", number:"6A9999999999", source:"imap"},
    {id:5, match:"none", store:"Cultura", items:"Puzzle 1000 pièces", status:"ordered", order:"C-778", source:"imap"},
    {id:6, gift:43, match:"auto", giftTitle:"Carte cadeau librairie", for:"Maman", store:"Decitre", mode:"home", status:"delivered", picked:new Date().toISOString(), source:"imap"},
  ])}),
  noel_parcel_set: a => { const p = (globalThis.PARCELS || []).find(x => x.id === +a.p_parcel); calls.push(["parcel", a]);
    if(p){ if(a.p_action === "picked") p.picked = new Date().toISOString(); if(a.p_action === "unpicked") delete p.picked; if(a.p_action === "ignore") p.match = "ignored";
      if(a.p_action === "gift"){ const o = offering().find(x => x.id === +a.p_gift); p.match = "mine"; p.gift = +a.p_gift; p.giftTitle = o ? o.title : "Cadeau"; p.for = o ? o.ownerName : "Dorian"; } }
    return {ok:true}; },
  noel_track_save: a => { TRACKS[a.p_gift] = {...(TRACKS[a.p_gift] || {}), number:a.p_number, url:a.p_url}; return {ok:true}; },
  noel_offer_state: a => { TRACKS[a.p_gift] = {...(TRACKS[a.p_gift] || {}), state:a.p_state, stateAt:new Date().toISOString()}; return {ok:true}; },
  noel_share: a => (calls.push(["share", a]), {ok:true}), noel_buyer: a => (calls.push(["buyer", a]), {ok:true}), noel_settled: a => (calls.push(["settled", a]), {ok:true}),
  noel_gift_received: a => (calls.push(["recu", a]), {ok:true}), noel_gift_restore: a => (calls.push(["restore", a]), {ok:true}),
  noel_simple_save: a => (calls.push(["simple", a]), {ok:true}), noel_profile_save: a => (calls.push(["profile", a]), {ok:true}), noel_birthday: a => (calls.push(["bd", a]), {ok:true}),
  noel_suggest: a => (calls.push(["suggest", a]), {ok:true}), noel_suggestion_done: () => ({ok:true}), noel_change_pin: a => a.p_old === "1234" ? {ok:true} : {error:"denied"},
  noel_logout: () => ({ok:true}), noel_adopt: () => ({ok:true}), noel_push_save: () => ({ok:true}), noel_push_delete: () => ({ok:true}),
  // Connexion : « Mamie » n'a jamais choisi de code, « Papi » a un code réinitialisé, les autres ont un code (1234) ; « Bloqué » est bloqué
  noel_login: a => { const l = String(a.p_login || "").trim().toLowerCase(), p = Object.values(PEOPLE).find(x => x.login === l || x.name.toLowerCase() === l);
    if(l === "bloqué" || l === "bloque") return {error:"throttled"};
    if(!p || p.child) return {error:"denied"};
    if(p.id === 4) return {reset:true, first:true, name:p.name, login:p.login};
    if(p.id === 5) return {reset:true, first:false, name:p.name, login:p.login};
    if(!a.p_pin) return {error:"pin"};
    return a.p_pin === "1234" ? {token:"essai"} : {error:"denied"}; },
  noel_invite_info: a => a.p_invite.startsWith("0123") ? {name:"Sophie", login:"sophie", guest:true, owner:"Léa", ownerId:3} : {name:"Mamie", login:"mamie"}, noel_activate: () => ({token:"essai"}), noel_reset_choose: () => ({token:"essai"}),
  noel_setup: a => a.p_owner_code === "essai" ? {invite:"0123456789abcdef0123456789abcdef"} : {error:"denied"},
});
// Maintenance simulée (comme maintenance/nginx.conf : tout en 503 avec la page d'attente) : GET /_maint?on=1, puis /_maint?on=0
let MAINT = false; const WAIT = path.resolve(HERE, "../../maintenance/index.html");
http.createServer((req, res) => {
  if((req.url === "/_s" || req.url.startsWith("/_s?"))){
    const q = new URL(req.url, "http://x").searchParams; SC = {...SC0};
    for(const k of Object.keys(SC0)) if(q.has(k)) SC[k] = q.get(k);
    for(const k of ["CM", "WL", "PRIV", "ASKS", "RX", "MSG", "PT", "PP", "WISHED", "PARCELS", "MLINKS", "REC", "THM"]) delete globalThis[k];
    STY = {};
    res.setHeader("content-type", "application/json"); return res.end(JSON.stringify(SC));
  }
  if(req.url.startsWith("/functions/v1/noel-mail")){ res.setHeader("content-type", "application/json");
    if(req.method === "GET") return res.end(JSON.stringify({gmail:true, imap:true, paste:true}));
    let b = ""; req.on("data", c => b += c); req.on("end", () => { const j = JSON.parse(b || "{}"); calls.push(["mail", j.action]);
      if(j.action === "imap" && j.password !== "abcdabcdabcdabcd"){ res.statusCode = 400; return res.end(JSON.stringify({error:"auth"})); }
      if(j.action === "google") return res.end(JSON.stringify({url:"/#offre"}));
      res.end(JSON.stringify({ok:true})); }); return; }
  if(req.url.startsWith("/functions/v1/noel-track")){ res.setHeader("content-type", "application/json"); return res.end(JSON.stringify({on:SC.track !== "0"})); }
  if(req.url === "/_deco" && req.method === "POST"){ let b = ""; req.on("data", c => b += c); req.on("end", () => { const j = JSON.parse(b); STY[j.id] = j.style; res.end("ok"); }); return; }
  if(req.url === "/_usage"){ res.setHeader("content-type", "application/json"); return res.end(JSON.stringify(USAGE, null, 1)); }   // usage reçu (2027-01-20-noel-usage)
  if(req.url === "/_vide"){ res.setHeader("content-type", "text/plain"); return res.end(""); }   // page vide de même origine (captures.mjs prépare l'appareil)
  if(req.url.startsWith("/_maint")){ MAINT = req.url.includes("on=1"); return res.end("maint " + MAINT); }
  if(MAINT){ res.statusCode = 503; res.setHeader("content-type", "text/html; charset=utf-8"); res.setHeader("retry-after", "30"); return res.end(fs.readFileSync(WAIT)); }
  if(req.method === "POST" && req.url.startsWith("/rest/v1/rpc/")){
    let b = ""; req.on("data", c => b += c); req.on("end", () => {
      const fn = req.url.split("/").pop(), f = R[fn], a = b ? JSON.parse(b) : {};
      const bad = SC.err.split(",").map(x => x.split(":")).find(([k]) => k === fn);
      const out = bad ? {error:bad[1] || "invalid"} : f ? f(a) : {ok:true};
      setTimeout(() => { res.setHeader("content-type", "application/json"); res.end(JSON.stringify(out)); }, +SC.delay || 0);
    }); return;
  }
  // Lecture d'un lien (simulée) : un produit avec photo, prix et délai de livraison
  if(req.url.startsWith("/functions/v1/noel-link") && req.method === "POST"){ let b = ""; req.on("data", c => b += c); req.on("end", () => { res.setHeader("content-type", "application/json");
    setTimeout(() => res.end(JSON.stringify({title:"Casque audio sans fil", price:89, image:"https://picsum.photos/seed/casque/400/400", store:"exemple.fr", ship:[2, 4]})), 1200); }); return; }
  if(req.url.startsWith("/functions/v1/noel-image")){ let b = ""; req.on("data", c => b += c); req.on("end", () => { calls.push(["image", JSON.parse(b).url]); res.setHeader("content-type", "image/png"); res.end(PNG); }); return; }
  if(req.url.startsWith("/merci/")){ const g = req.url.includes(THX.gif || "zzz"); res.setHeader("content-type", g ? "image/gif" : "audio/wav"); return res.end(g ? GIF1 : WAV); }
  if(req.url === "/healthz"){ res.setHeader("X-Started", new Date(Date.now()-3*3600e3).toISOString()); return res.end("ok"); }
  if(req.url.startsWith("/functions/v1/noel-music")){ res.setHeader("content-type", "application/json");
    if(req.method === "GET") return res.end('{"on":true}');
    let b = ""; req.on("data", c => b += c); req.on("end", () => { const q = JSON.parse(b).q; calls.push(["music", q]); res.end(JSON.stringify({items:[
      {id:"dQw4w9WgXcQ", title:"Douce nuit (version piano) · " + q, channel:"Chorale du village", thumb:"https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg"},
      {id:"a_b-c1234AB", title:"Musique douce pour Noël, une heure", channel:"Ambiance", thumb:""}]})); }); return; }
  if(req.url.startsWith("/functions/v1/noel-sound")){ let b = ""; req.on("data", c => b += c); req.on("end", () => {   // SON = MP3 local pour l'essai
    const j = b ? JSON.parse(b) : {};
    if(j.pick){ res.setHeader("content-type", "audio/mpeg"); return res.end(process.env.SON ? fs.readFileSync(process.env.SON) : Buffer.alloc(0)); }
    res.setHeader("content-type", "application/json"); res.end(JSON.stringify({items:[{id:"merci.mp3", title:"Merci beaucoup"}, {id:"bravo.mp3", title:"Bravo !"}, {id:"rire.mp3", title:"Rire"}]}));
  }); return; }
  if(req.url.startsWith("/functions/v1/noel-gif")){
    if(req.method === "GET"){ res.setHeader("content-type", "application/json"); return res.end('{"on":true}'); }
    let b = ""; req.on("data", c => b += c); req.on("end", () => { const j = JSON.parse(b);
      if(j.pick){ calls.push(["gifpick", j.pick]); res.setHeader("content-type", "image/gif"); return res.end(GIF1); }
      calls.push(["gif", j.q]); res.setHeader("content-type", "application/json");
      const t = "data:image/gif;base64," + GIF1.toString("base64");
      res.end(JSON.stringify({items:["merci1","bravo2","coeur3","fete4","wow5aa"].map((id, i) => ({id, title:"GIF " + j.q + " " + i, thumb:t}))})); }); return; }
  { const m = req.url.match(/^\/photo\/([a-f0-9]{24})\.jpg$/); if(m){ const f = path.join(path.dirname(new URL(import.meta.url).pathname), "photos", m[1] + ".jpg");
    if(fs.existsSync(f)){ res.setHeader("content-type", "image/jpeg"); return res.end(fs.readFileSync(f)); } res.statusCode = 404; return res.end(); } }
  if(req.url.startsWith("/functions/")){ res.setHeader("content-type", "application/json"); return res.end('{"on":false}'); }
  let p = decodeURIComponent(req.url.split("?")[0]); if(p === "/") p = "/index.html";
  const f = path.join(ROOT, p);
  if(!f.startsWith(ROOT) || !fs.existsSync(f)){ res.statusCode = 404; return res.end(); }
  res.setHeader("content-type", f.endsWith(".html") ? "text/html; charset=utf-8" : f.endsWith(".js") ? "text/javascript" : "text/plain");
  res.setHeader("cache-control", "no-store"); res.setHeader("referrer-policy", "no-referrer"); if(f.endsWith(".html")) res.setHeader("content-security-policy", "default-src 'self'; script-src 'self' 'unsafe-inline' https://www.youtube.com; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; " +
  "font-src 'self' https://fonts.gstatic.com; img-src 'self' https: data: blob:; media-src 'self' blob:; connect-src 'self'; worker-src 'self'; manifest-src 'self'; frame-src https://www.youtube-nocookie.com https://www.youtube.com; " +
  "object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'");
  // Date simulée (scénario date=AAAA-MM-JJ) : l'horloge de la page avance normalement à partir de ce jour-là, à 10 h
  const clock = /^\d{4}-\d{2}-\d{2}$/.test(SC.date) ? `<script>(()=>{const D=Date,o=new D("${SC.date}T${String(SC.hour).replace(/\D/g, "").padStart(2, "0")}:00:00").getTime()-D.now();class F extends D{constructor(...a){a.length?super(...a):super(D.now()+o)}static now(){return D.now()+o}}window.Date=F})()</script>` : "";
  res.end(f.endsWith('.html') ? fs.readFileSync(f, 'utf8').replaceAll('__VAPID_PUBLIC_KEY__', '').replace("<head>", "<head>" + clock) : fs.readFileSync(f));
}).listen(+process.env.PORT || 8801);
