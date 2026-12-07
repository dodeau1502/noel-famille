// Serveur d'essai : sert site/ et simule les réponses noel_* (aucune base réelle). Lancer : node design/essai/serve.mjs (port 8801, ou PORT=…)
// Connexion : la page demande un prénom ; pour entrer directement, dans la console : localStorage.setItem("session","essai"); location.reload()
import http from "node:http"; import fs from "node:fs"; import path from "node:path"; import {fileURLToPath} from "node:url";
const HERE = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(HERE, "../../site");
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
const PNG = fs.readFileSync(path.join(HERE, "p.png"));
const BETA = {on:true, rel:new Map()};
let AURA = {a:"or", t:"createur", e:"rayons", h:1, x:1}; let AS = 1;
const calls = []; let liked = false;
const R = {
  _calls: () => calls,
  // Demander plus d'idées : 2 demandes sur ma liste, 1 sur celle de Jules ; j'ai déjà demandé à Léa (3)
  noel_idea_asks: () => (globalThis.ASKS ??= {lists:[{id:1, n:2}, {id:7, n:1}], asked:[3]}),
  noel_ask_ideas: a => { const x = R.noel_idea_asks(); x.asked = x.asked.filter(i => i != a.p_member); if(a.p_on) x.asked.push(+a.p_member); calls.push(["ask", a]); return {ok:true}; },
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
  noel_wishlists: () => { const W = (globalThis.WL ??= {lists:[{id:11, owner:2, kind:"anniv", title:"Anniversaire", date:"2027-01-04"}, {id:12, owner:1, kind:"mariage", title:"Notre mariage", date:null}], gifts:{2:11, 3:12}});
    return {lists:W.lists.filter(x => !x.off).map(x => ({...x, n:Object.values(W.gifts).filter(v => v === x.id).length})), gifts:Object.fromEntries(Object.entries(W.gifts).filter(([, v]) => W.lists.some(x => x.id === v && !x.off)))}; },
  noel_wishlist_save: a => { calls.push(["wlsave", a]); R.noel_wishlists(); let x = globalThis.WL.lists.find(y => y.id === a.p_id); if(!x) globalThis.WL.lists.push(x = {id:100 + globalThis.WL.lists.length, owner:a.p_member}); Object.assign(x, {kind:a.p_kind, title:a.p_title, date:a.p_date}); return {ok:true, id:x.id}; },
  noel_wishlist_remove: a => { R.noel_wishlists(); globalThis.WL.lists.find(y => y.id === a.p_id).off = true; return {ok:true}; },
  noel_gift_wishlist: a => { calls.push(["wlgift", a]); R.noel_wishlists(); globalThis.WL.gifts[a.p_gift] = a.p_list || 0; return {ok:true}; },
  // Liste privée simulée
  noel_private: () => { const P = (globalThis.PRIV ??= [{id:2, title:"Appareil photo instantané", price:79, url:"https://example.com/p", store:"Fnac", image:"https://picsum.photos/seed/p1/300", top:true}, {id:1, title:"Cours de poterie", note:"Un samedi"}]);
    return {ideas:P.filter(x => !x.off && !x.moved), trash:P.filter(x => x.off)}; },
  noel_private_save: a => { calls.push(["psave", a]); R.noel_private(); const x = globalThis.PRIV.find(y => y.id === a.p_id); if(x) Object.assign(x, a.p_data); else globalThis.PRIV.unshift({id:Date.now() % 100000, ...a.p_data}); return {ok:true}; },
  noel_private_remove: a => { calls.push(["premove", a]); R.noel_private(); globalThis.PRIV.find(y => y.id === a.p_id).off = a.p_removed; return {ok:true}; },
  noel_private_move: a => { calls.push(["pmove", a]); R.noel_private(); const x = globalThis.PRIV.find(y => y.id === a.p_id); x.moved = true; gifts.push({...x, id:900 + x.id, shares:[], deco:{}}); return {ok:true, id:900 + x.id}; },
  noel_trash: () => ({gifts:[]}), noel_news: () => ({news:{5:2}}), noel_seen: () => ({ids:[]}),
  noel_style_save: a => { calls.push(["style",a]); style = a.p_style; return {ok:true}; },
  noel_photo_add: a => (calls.push(["photo", a.p_data.length]), {ok:true, id:"abcdefabcdefabcdefabcdef"}),
  noel_suggestions: () => ({suggestions:[{id:1, name:"Léa", body:"Pouvoir trier par prix ?", at:"2026-12-01", done:false, reply:null}, {id:2, name:"Papi", body:"Le texte est trop petit", at:"2026-11-30", done:true, reply:"Profil → Texte agrandi !"}]}),
  noel_my_suggestions: () => ({suggestions:[{id:3, body:"Une idée de moi", at:"2026-12-02", reply:"Merci, c'est noté !", replied:"2026-12-02T10:00:00"}, {id:4, body:"Autre idée", at:"2026-11-28", reply:null, replied:null}]}),
  noel_suggestion_reply: a => (calls.push(["reply", a]), {ok:true}),
  noel_since: () => ({now:new Date().toISOString(), since:new Date(Date.now() - 2*864e5).toISOString(),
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
  noel_beta_save: a => (BETA.on = !!a.p_on, {ok:true}),
  noel_feature_release: a => (a.p_on ? BETA.rel.set(a.p_key, new Date().toISOString()) : BETA.rel.delete(a.p_key), {ok:true}),
  noel_features: () => ({released:Object.fromEntries(BETA.rel), testers:BETA.on ? ["Dorian"] : []}),
  noel_aura_save: a => { calls.push(["aura", a]); AURA = a.p_aura && Object.keys(a.p_aura).length ? a.p_aura : null; return {ok:true}; },
  noel_admin_stats: () => ({people:[{id:2,name:"Maman",active:true,at:new Date().toISOString()},{id:3,name:"Léa",active:true,at:new Date(Date.now()-2*864e5).toISOString()},{id:4,name:"Mamie",active:true,at:new Date(Date.now()-45*864e5).toISOString()},{id:5,name:"Papi",active:false,at:null},{id:7,name:"Jules",child:true,at:null}], ideas:42, ideas_week:6, lists:5, taken_week:3, suggestions_open:2, suggestions_week:1, photos:57, photos_mb:4.2, db_mb:18.6}),
  _as: a => { AS = a.id; return {ok:true}; },
  _admin: a => { me.admin = !!a.on; return {ok:true}; },
};
// Maintenance simulée (comme maintenance/nginx.conf : tout en 503 avec la page d'attente) : GET /_maint?on=1, puis /_maint?on=0
let MAINT = false; const WAIT = path.resolve(HERE, "../../maintenance/index.html");
http.createServer((req, res) => {
  if(req.url.startsWith("/_maint")){ MAINT = req.url.includes("on=1"); return res.end("maint " + MAINT); }
  if(MAINT){ res.statusCode = 503; res.setHeader("content-type", "text/html; charset=utf-8"); res.setHeader("retry-after", "30"); return res.end(fs.readFileSync(WAIT)); }
  if(req.method === "POST" && req.url.startsWith("/rest/v1/rpc/")){
    let b = ""; req.on("data", c => b += c); req.on("end", () => {
      const fn = req.url.split("/").pop(), f = R[fn], a = b ? JSON.parse(b) : {};
      res.setHeader("content-type", "application/json"); res.end(JSON.stringify(f ? f(a) : {ok:true}));
    }); return;
  }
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
  if(req.url.startsWith("/functions/")){ res.setHeader("content-type", "application/json"); return res.end('{"on":false}'); }
  let p = decodeURIComponent(req.url.split("?")[0]); if(p === "/") p = "/index.html";
  const f = path.join(ROOT, p);
  if(!f.startsWith(ROOT) || !fs.existsSync(f)){ res.statusCode = 404; return res.end(); }
  res.setHeader("content-type", f.endsWith(".html") ? "text/html; charset=utf-8" : f.endsWith(".js") ? "text/javascript" : "text/plain");
  res.setHeader("cache-control", "no-store"); res.setHeader("referrer-policy", "no-referrer"); if(f.endsWith(".html")) res.setHeader("content-security-policy", "default-src 'self'; script-src 'self' 'unsafe-inline' https://www.youtube.com; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; " +
  "font-src 'self' https://fonts.gstatic.com; img-src 'self' https: data: blob:; media-src 'self' blob:; connect-src 'self'; worker-src 'self'; manifest-src 'self'; frame-src https://www.youtube-nocookie.com https://www.youtube.com; " +
  "object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'");
  res.end(f.endsWith('.html') ? fs.readFileSync(f, 'utf8').replaceAll('__VAPID_PUBLIC_KEY__', '') : fs.readFileSync(f));
}).listen(+process.env.PORT || 8801);
