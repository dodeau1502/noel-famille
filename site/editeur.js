// Éditeur « Personnaliser une liste » (#style), chargé à la demande par needEditor() de index.html.
// Script classique (pas un module) : il partage les variables globales de la page (sdraft, home, render, api…).
// Ne rien y appeler au chargement : seulement des définitions et des écouteurs sur « app ».

// Thèmes prêts à l'emploi : ne touchent qu'à l'apparence (jamais aux textes, photos, ouverture, cadre)
const mk = (e, x, y, z = 2, r = 0) => ({k:"e", e, x, y, z, r, fl:0});
const mv = (v, x, y, z = 2, r = 0) => ({k:"v", v, x, y, z, r, fl:0});     // sticker dessiné (SVG_ART de la page)
const THEMES = {
  "Nuit étoilée":{c:"violet", f:"etoiles", p:"elegante", fm:"", ds:"", sp:"etoiles", s:[mk("⭐", 90, 5, 2, 10), mk("🌙", 8, 12, 3, -15), mk("✨", 80, 38, 1), mk("🌟", 14, 64, 2)]},
  "Papier kraft":{c:"orange", f:"points", p:"manuscrite", fm:"etiquette", ds:"", sp:"ligne", s:[{k:"w", q:0, x:12, y:2, z:2, r:-18, fl:0}, {k:"w", q:0, x:88, y:2, z:2, r:15, fl:0}]},
  "Bonbon":{c:"rose", f:"coeurs", p:"ronde", fm:"polaroid", ds:"", sp:"", s:[mk("🍬", 10, 6, 2, -20), mk("🎀", 88, 6, 3, 15), mk("🍓", 92, 55, 2), mk("💖", 8, 80, 2)]},
  "Forêt":{c:"sapin", f:"sapins", p:"elegante", fm:"", ds:"", sp:"guirlande", s:[mk("🌲", 8, 8, 3), mk("🍁", 90, 12, 2, 20), mk("🦊", 88, 70, 3), mk("🍀", 10, 55, 1)]},
  "Rétro":{c:"or", f:"points", p:"ronde", fm:"carre", ds:"", sp:"ligne", s:[mk("🎸", 10, 8, 2, -12), mk("📷", 90, 10, 2, 10), mk("🎧", 88, 60, 2)]},
  "Galaxie lointaine":{c:"bleu", f:"espace", p:"galactique", fm:"carre", ds:"", sp:"sabre", s:[mk("🪐", 90, 4, 3, 12), mk("🛸", 7, 2, 2, -14), mk("🌠", 86, 42, 1, 0), mk("🤖", 10, 70, 2, 0), mk("👽", 90, 88, 1, 8)]},
  "Côté obscur":{c:"rouge", f:"espace", p:"galactique", fm:"carre", ds:"", sp:"sabre", s:[mk("🌑", 88, 5, 3, 0), mk("🦾", 10, 9, 2, -10), mk("👾", 90, 60, 1, 12), mk("💫", 9, 82, 1, 0)]},
  "École de sorciers":{c:"rouge", f:"magie", p:"magique", fm:"etiquette", ds:"", sp:"etoiles", s:[mk("🪄", 90, 4, 2, 25), mk("🦉", 8, 3, 2, -8), mk("⚡", 92, 45, 1, 10), mk("📜", 9, 75, 1, -12)]},
  "Super-héros":{c:"rouge", f:"bd", p:"bd", fm:"carre", ds:"", sp:"eclair", s:[mk("💥", 90, 4, 3, 12), mk("🦸", 8, 3, 2, -6), mk("⚡", 92, 55, 1, 0), mk("🦇", 9, 80, 1, -10)]},
  "Reine des neiges":{c:"bleu", f:"flocons", p:"elegante", fm:"polaroid", ds:"", sp:"etoiles", s:[mk("⛄", 90, 4, 2, 8), mk("🧊", 8, 3, 2, -10), mk("👸", 90, 60, 1, 0), mk("💎", 10, 82, 1, 10)]},
  "Années 80":{c:"rose", f:"neon", p:"galactique", fm:"carre", ds:"", sp:"ligne", s:[mk("📼", 90, 4, 2, 12), mk("🚲", 8, 3, 2, -8), mk("🧇", 91, 55, 1, 0), mk("🔦", 9, 80, 1, -20)]},
  "Pirates":{c:"or", f:"ocean", p:"western", fm:"etiquette", ds:"", sp:"vagues", s:[mk("🦜", 90, 4, 2, 10), mk("⚓", 8, 3, 2, -12), mk("💰", 91, 55, 1, 0), mk("🧭", 9, 80, 1, 0)]},
  "Dinosaures":{c:"orange", f:"sapins", p:"bd", fm:"carre", ds:"", sp:"ligne", s:[mk("🦖", 90, 4, 3, 0), mk("🌋", 8, 3, 2, 0), mk("🦕", 90, 60, 2, 0), mk("🥚", 10, 82, 1, 12)]},
  "Monde en cubes":{c:"", f:"pixel", p:"pixel", fm:"carre", ds:"", sp:"pixels", s:[mk("🟩", 90, 4, 2, 0), mk("🧱", 8, 3, 2, 0), mk("🐷", 90, 60, 1, 0), mk("💎", 10, 82, 1, 0)]},
  "Arcade":{c:"rouge", f:"pixel", p:"pixel", fm:"carre", ds:"", sp:"pixels", s:[mk("🍄", 90, 4, 2, 0), mk("🪙", 8, 3, 2, 0), mk("👾", 90, 60, 1, 0), mk("⭐", 10, 82, 1, 0)]},
  "Sous l'océan":{c:"bleu", f:"ocean", p:"ronde", fm:"", ds:"", sp:"vagues", s:[mk("🐠", 90, 4, 2, 0), mk("🐚", 8, 3, 2, -10), mk("🧜", 90, 60, 1, 0), mk("🐙", 10, 82, 1, 8)]},
  "Far West":{c:"orange", f:"points", p:"western", fm:"etiquette", ds:"", sp:"ligne", s:[mk("🤠", 90, 4, 2, 8), mk("🌵", 8, 3, 2, 0), mk("🐴", 90, 60, 1, 0), mk("⭐", 10, 82, 1, 0)]},
  "Manga":{c:"violet", f:"bd", p:"bd", fm:"carre", ds:"", sp:"eclair", s:[mk("🍥", 90, 4, 2, 0), mk("🥷", 8, 3, 2, -6), mk("🐉", 90, 60, 1, 0), mk("🍜", 10, 82, 1, 0)]},
  "Contes de fées":{c:"rose", f:"etoiles", p:"magique", fm:"polaroid", ds:"", sp:"etoiles", s:[mk("🏰", 90, 4, 2, 0), mk("🦄", 8, 3, 2, -8), mk("👸", 90, 60, 1, 0), mk("🌹", 10, 82, 1, 10)]},
  "Pôle Nord":{c:"rouge", f:"flocons", p:"manuscrite", fm:"etiquette", ds:"", sp:"guirlande", s:[mv("polenord", 88, 4, 2, 12), mv("houx", 10, 4, 2, -10), mv("kraft", 90, 55, 1, -8), mv("etoile", 10, 80, 1, 0)]},
  // Thèmes de saison : les listes vivent toute l'année (anniversaires…)
  "Printemps":{c:"rose", f:"printemps", p:"ronde", fm:"polaroid", ds:"", sp:"", s:[mv("fleur", 10, 5, 2, -12), mk("🦋", 89, 6, 2, 8), mv("fleur", 90, 55, 1, 10), mk("🌸", 11, 82, 1, 0)]},
  "Été":{c:"orange", f:"ete", p:"manuscrite", fm:"carre", ds:"", sp:"vagues", s:[mv("soleil", 88, 5, 3, 0), mk("🌊", 10, 6, 2, 0), mk("🍉", 90, 60, 1, 10), mk("🏄", 10, 82, 1, 0)]},
  "Automne":{c:"orange", f:"automne", p:"elegante", fm:"etiquette", ds:"", sp:"ligne", s:[mv("feuille", 10, 5, 2, -20), mk("🍁", 88, 7, 2, 12), mv("feuille", 90, 52, 1, 25), mk("🦊", 12, 84, 2, 0)]},
  "Anniversaire":{c:"violet", f:"fete", p:"ronde", fm:"polaroid", ds:"", sp:"etoiles", s:[mv("ballon", 9, 4, 3, -8), mv("couronne", 90, 5, 2, 12), mk("🎉", 90, 60, 1, 0), mk("🍰", 10, 84, 2, 0)]},
  "Sobre":{c:"ardoise", f:"", p:"", fm:"carre", ds:"grande", sp:"ligne", s:[]}
};
// Thème en cours : son bouton est coché dans l'éditeur (même apparence ; les stickers déplacés ou ajoutés ne comptent pas)
const THEME_KEYS = ["c", "f", "p", "fm", "ds", "sp"], nz = v => v === "sapin" ? "" : v || "";
// Hors saison, la couleur « sapin » (celle du site, sans rien d'enregistré) n'est plus verte : un thème prévu en vert garde son vert (couleur libre)
const PINE = "#2f9e6a", thK = t => t.c === "sapin" && !NOEL ? PINE : "";
const themeOn = (d, t) => (d.k || "") === thK(t) && !d.d && THEME_KEYS.every(k => nz(d[k]) === nz(t[k]));
// « 🎲 Décore pour moi ! » : en un geste, une combinaison toute prête et harmonieuse. Chaque ambiance va ensemble (couleur, fond, police,
// forme, séparateur, stickers de la même famille) ; seuls les détails sont tirés au hasard. 3 stickers posés aux coins, loin des boutons.
const rnd = a => a[Math.floor(Math.random() * a.length)];
const AMBIANCES = [
  {c:["sapin", "rouge"], f:["flocons", "sapins"], p:["manuscrite", "elegante"], fm:["etiquette", "polaroid"], sp:["guirlande", "etoiles"], e:["🎄", "⭐", "🎁", "🔔", "🦌", "⛄"], v:["houx", "etoile", "polenord"]},
  {c:["violet", "bleu"], f:["etoiles"], p:["elegante", "magique"], fm:["", "polaroid"], sp:["etoiles"], e:["🌙", "⭐", "✨", "🌟", "💫"]},
  {c:["rose", "violet"], f:["coeurs", "printemps"], p:["ronde", "manuscrite"], fm:["polaroid"], sp:["", "etoiles"], e:["💖", "🎀", "🌸", "🍓", "🦋"], v:["fleur"]},
  {c:["orange", "or"], f:["automne", "points"], p:["elegante", "manuscrite"], fm:["etiquette"], sp:["ligne"], e:["🍁", "🦊", "🍄", "🦉", "☕"], v:["feuille"]},
  {c:["bleu", "sapin"], f:["ocean"], p:["ronde"], fm:["", "carre"], sp:["vagues"], e:["🐠", "🐚", "🐙", "🌊", "⚓"]},
  {c:["orange", "rose"], f:["ete"], p:["manuscrite", "ronde"], fm:["carre", "polaroid"], sp:["vagues", ""], e:["🍉", "🌴", "🏄", "🌈", "🍓"], v:["soleil"]},
  {c:["violet", "rose", "or"], f:["fete"], p:["ronde"], fm:["polaroid"], sp:["etoiles"], e:["🎉", "🍰", "🎊", "🎁", "✨"], v:["ballon", "couronne"]},
  {c:["ardoise", "sapin"], f:["", "points"], p:["elegante"], fm:["carre"], sp:["ligne"], e:["☕", "📚", "🌲", "🍀"], v:["feuille"]},
  {c:["rouge", "or"], f:["bd"], p:["bd"], fm:["carre"], sp:["eclair"], e:["💥", "⚡", "⭐", "🚀"]}
].map(a => ({...a, c:a.c.filter(k => k in PAL), f:a.f.filter(k => !k || k in FONDS), p:a.p.filter(k => k in POLICES), fm:a.fm.filter(k => !k || k in FORMES),
  sp:a.sp.filter(k => !k || k in SEPS), e:a.e.filter(x => EMOJIS.includes(x))   /* sécurité : valeurs acceptées par la base */, v:(a.v || []).filter(k => k in SVGS)}));
// Mode bêta (feat de la page) : les nouveautés de déco « deco-fetes » ne sont PROPOSÉES qu'aux bêta-testeurs tant qu'elles ne sont pas
// validées ; ce qui est déjà choisi reste affiché (et une liste qui s'en sert s'affiche toujours pour tous).
const NEW_F = ["printemps", "ete", "automne", "fete"], NEW_OU = ["enveloppe", "gratter", "rideaux", "neige"],
  NEW_TH = ["Pôle Nord", "Printemps", "Été", "Automne", "Anniversaire"], decoNew = () => feat("deco-fetes");
let lastLook = -1;
function randomLook(){
  const n0 = NOEL ? 0 : 1, nA = AMBIANCES.length - n0;         // la première ambiance est celle de Noël : en saison seulement
  let i = n0 + Math.floor(Math.random() * nA);
  if(i === lastLook) i = n0 + (i - n0 + 1) % nA;               // jamais deux fois de suite la même ambiance
  lastLook = i;
  const a0 = AMBIANCES[i], a = decoNew() ? a0 : {...a0, f:a0.f.filter(k => !NEW_F.includes(k)), v:[]}, col = rnd(a.c.length ? a.c : ["sapin"]);
  // Coins du haut, puis un côté plus bas : rien au milieu, où sont les cadeaux et leurs boutons
  const spots = [[9, 4, -12], [90, 5, 10], rnd([[91, 48, 8], [9, 55, -8]])];
  const pool = [...a.e.map(e => x => mk(e, ...x)), ...a.v.map(v => x => mv(v, ...x))].sort(() => Math.random() - .5);
  return {c:col === "sapin" ? "" : col, k:col === "sapin" && !NOEL ? PINE : "", d:"", f:rnd(a.f.length ? a.f : [""]), p:rnd(a.p.length ? a.p : [""]), fm:rnd(a.fm.length ? a.fm : [""]), ds:"",
    sp:rnd(a.sp.length ? a.sp : [""]), s:spots.map(([x, y, r], n) => pool[n % pool.length]([x, y, n === 2 ? 1 : 2, r]))};
}

/* ---------- Personnaliser une liste ---------- */
// On décore la vraie liste (listView avec le style en cours), en entier : ce qu'on voit est ce que la famille verra.
// En bas, un tiroir à onglets (Thèmes, Stickers, Couleurs, Textes, Plus) ; quand un sticker est choisi, ses outils prennent la place du tiroir.
// Le brouillon (sdraft) contient les champs d'un style, plus : id (de qui), sel (sticker choisi), tab (onglet ouvert, "" = fermé),
// pack (onglet d'emojis), cdl / cdd (anniversaire en cours de saisie), note. Annuler / rétablir : piles d'instantanés (HIST).
const STYLE_KEYS = Object.keys(EMPTY_STYLE()).filter(k => k !== "cd").concat(["cdl", "cdd"]);
const HIST = {u:[], r:[]};
const newDraft = (id, st, note = "") => ({id, ...st, cdl:st.cd ? st.cd.l : "", cdd:st.cd ? st.cd.d : "", sel:-1, tab:"", pack:0, note});
const draftRaw = d => ({...d, cd:txt(d.cdl, 30) && d.cdd ? {l:d.cdl, d:d.cdd} : null});
const draftStyle = d => ({...cleanStyle(draftRaw(d)), s:d.s});         // les stickers du brouillon sont déjà valides : leurs numéros ne doivent pas bouger
const snap = () => JSON.stringify(Object.fromEntries(STYLE_KEYS.map(k => [k, sdraft[k]])));
const commit = () => { HIST.u.push(snap()); if(HIST.u.length > 60) HIST.u.shift(); HIST.r = []; };
const restore = str => { Object.assign(sdraft, JSON.parse(str)); sdraft.sel = -1; };
// Ce qui se copie d'une autre liste : l'apparence seulement (pas ses textes ni ses photos)
const VISUAL = ["c", "k", "d", "f", "p", "fm", "ds", "sp", "sd", "an"];
function copyVisual(fromId){
  const o = cleanStyle(styles[fromId]), r = {};
  VISUAL.forEach(k => r[k] = o[k]); r.s = o.s.filter(x => x.k !== "i").map(x => x.a && x.a !== "cv" ? (({a, ...y}) => ({...y, y:8}))(x) : x);
  return r;
}
// Stickers en plus et recherche (clé bêta « stickers-plus ») : les paquets de PACKS_PLUS (dans la page) suivent ceux de PACKS ;
// STK_MOTS donne des mots-clés français à chaque emoji (sans accents), le nom du paquet compte aussi. Rien n'est exécuté au chargement
// (index construit au premier usage).
const STK_MOTS = `🎄 sapin noel arbre
🎁 cadeau paquet surprise
⭐ etoile
🌟 etoile brillante
⛄ bonhomme de neige hiver
🎅 pere noel
🦌 renne cerf rudolph
🔔 c l o h e   t cloche
🧦 chaussette
🍪 biscuit cookie gateau sable
🍫 chocolat
🍬 bonbon
🎀 noeud ruban
🎉 fete confettis cotillon
🎊 confettis fete
🥂 champagne trinquer verre sante
✨ etincelles paillettes magie brillant
🌈 arc-en-ciel
🌸 fleur cerisier sakura printemps
🌻 tournesol fleur ete
🍀 trefle chance
🌙 lune croissant nuit
🌊 vague mer ocean
🍁 feuille erable automne
🌲 sapin foret arbre
🌵 cactus desert
🐻 ours nounours
🐱 chat
🐶 chien
🦊 renard
🦄 licorne
🐼 panda
🐨 koala
🐰 lapin
🦋 papillon
🐢 tortue
🐙 pieuvre poulpe
🦉 hibou chouette
🍕 pizza
🍔 burger hamburger
🍟 frites
🍩 donut beignet
🍰 gateau part
🍓 fraise
🍒 cerise
🍉 pasteque
🥐 croissant viennoiserie
☕ cafe tasse
🍷 vin verre
🧋 bubble tea the
⚽ foot football ballon
🏀 basket ballon
🎾 tennis balle
🏐 volley ballon
🏄 surf vague
🚴 velo cyclisme
🥊 boxe gant
🎮 jeu video manette console
🎲 de jeu societe
🧩 puzzle
📚 livres lecture
🎨 peinture palette art dessin
🎬 cinema film clap
🎵 musique note
🎸 guitare rock
🎹 piano clavier
📷 appareil photo
🎧 casque musique ecouteurs
🚀 fusee espace
🌍 terre monde planete voyage
🚗 voiture auto
⛵ voilier bateau voile
💖 coeur rose brillant amour
💚 coeur vert
💙 coeur bleu
💜 coeur violet
🧡 coeur orange
💛 coeur jaune
🔥 feu flamme
💎 diamant bijou
👑 couronne roi reine
🧸 nounours ours peluche doudou
🛸 soucoupe ovni
🪐 planete saturne
🌌 galaxie voie lactee
👽 extraterrestre alien
🤖 robot
👾 monstre pixel jeu
🌠 etoile filante voeu
🔭 telescope
🌑 nouvelle lune
💫 etourdi etoile
🌕 pleine lune
🦾 bras robot
🪄 baguette magique
🧙 sorcier magicien
📜 parchemin
🏰 chateau
🧚 fee
👸 princesse
🌹 rose fleur
🔮 boule de cristal voyance
🧪 potion fiole
🐉 dragon
⚡ eclair foudre
🦢 cygne
🧊 glacon glace
💥 boum explosion
🦸 super-heros heroine
🦹 mechant
🦇 chauve-souris
💪 muscle biceps fort
🥷 ninja
🎯 cible flechettes
🏆 coupe trophee champion
🦜 perroquet
⚓ ancre marin
💰 sac d'argent tresor
🧭 boussole
🦑 calamar
🤠 cowboy
🐴 cheval
🦖 dinosaure t-rex
🦕 dinosaure diplodocus
🌋 v o l c a n volcan
🥚 oeuf
🌴 palmier ile
🐠 poisson
🐬 dauphin
🐳 baleine
🧜 sirene
🐚 coquillage
🦀 crabe
🐡 poisson-globe
🦈 requin
🍄 c h a m p i g n o champignon
🪙 piece monnaie
🟩 carre vert bloc
🟫 carre marron bloc
🧱 brique mur
🐷 c o h n cochon
🏁 drapeau damier arrivee course
🚲 velo bicyclette
📼 cassette video vhs
🧇 gaufre
🔦 lampe torche
📻 radio
📺 television tele
🛹 skate planche
💾 disquette
🍜 ramen nouilles
🍥 naruto
🍙 onigiri riz
🎏 carpe koinobori
🏯 chateau japonais
🐲 dragon tete
😀 sourire content heureux
😃 joie content
😄 rire content
😁 grand sourire dents
😆 mort de rire
😅 ouf sueur
🤣 rire pleurer
😂 larmes rire mdr
🙂 sourire
🙃 a l'envers
😉 clin d'oeil
😊 timide content
😇 ange aureole sage
🥰 amoureux coeurs
😍 amour yeux coeur
🤩 waouh etoiles
😘 bisou
😋 miam delicieux
😜 farceur langue
🤪 fou zinzin
😝 langue grimace
🤑 argent riche
🤗 calin
🤭 oups
🤫 chut secret
🤔 reflechir hmm
😏 malin
🙄 yeux au ciel
😬 gene
😌 soulage zen
😴 dormir sommeil dodo
🥳 fete anniversaire
😎 cool lunettes soleil
🤓 intello lunettes
🧐 monocle
😮 surpris
😳 rougir gene
🥺 supplier mignon
😢 larme triste
😭 pleurer
😱 cri peur horreur
😤 fache
😡 colere
😈 diable coquin
💀 tete de mort squelette halloween
💩 caca
🤡 clown
👻 fantome halloween
🎃 citrouille halloween
🥶 froid gele
🥵 chaud canicule
🤯 tete qui explose
👶 bebe
🧒 enfant
👧 fille
👦 garcon
👩 femme
👨 homme
👵 mamie grand-mere
👴 papi grand-pere
🤶 mere noel
👼 ange bebe
🤴 prince
👰 mariee mariage
🤵 marie costume
🤰 enceinte grossesse
🧝 elfe lutin
🧛 vampire
🧞 genie lampe
🧟 zombie
👮 police
👷 ouvrier chantier
💂 garde
💃 danseuse danse
🕺 danseur danse disco
🧘 yoga zen meditation
🏃 courir course
🚶 marcher promenade
🧗 escalade grimpe
🤸 gym roue
🤹 jongler cirque
🏊 natation nager piscine
🚣 aviron barque
🏇 course de chevaux jockey
👍 pouce bravo top
👎 pouce bas
👌 ok parfait
🤞 croiser les doigts chance
🤟 je t'aime
🤘 rock metal
🤙 appelle-moi
👋 coucou salut bonjour
👏 applaudir bravo
🙌 hourra youpi
👐 mains ouvertes
🤲 mains
🙏 merci priere s'il te plait
🤝 accord poignee de main
✋ main stop
🤚 main levee
🖖 vulcain
👆 doigt haut
👇 doigt bas
👈 doigt gauche
👉 doigt droite
💅 vernis ongles
🤳 selfie
👀 yeux regarder
👂 oreille
👃 nez
👄 bouche
👅 langue
💋 bisou levres
🧠 cerveau
🦷 dent
🦴 os
🦵 jambe
🦶 pied
🖤 coeur noir
🤍 coeur blanc
🤎 coeur marron
💔 coeur brise
💕 deux coeurs amour
💞 coeurs qui tournent
💓 coeur qui bat
💗 coeur qui grandit
💘 coeur fleche cupidon
💝 coeur ruban cadeau
💟 coeur decoration
💌 lettre d'amour
💯 cent parfait
💤 dodo sommeil
💦 gouttes eau
💨 vent vite
💬 bulle dialogue
💭 pensee bulle
🔴 rond rouge
🟠 rond orange
🟡 rond jaune
🟢 rond vert
🔵 rond bleu
🟣 rond violet
🟤 rond marron
⚫ rond noir
⚪ rond blanc
🟥 carre rouge
🟧 carre orange
🟨 carre jaune
🟦 carre bleu
🟪 carre violet
⬛ carre noir
⬜ carre blanc
🔶 losange orange
🔷 losange bleu
🔺 triangle rouge
💠 losange fleur
🐮 vache
🐄 vache
🐖 cochon
🐑 mouton
🐐 chevre
🐓 coq
🐔 poule
🐣 poussin oeuf
🐤 poussin
🐥 poussin
🦆 canard
🦃 dinde
🐇 lapin
🐭 souris
🐁 souris
🐹 hamster
🐸 grenouille
🐕 chien
🐩 caniche chien
🐈 chat
🐎 cheval
🐾 pattes empreintes
🦮 chien guide
🐵 singe
🙈 singe ne rien voir
🙉 singe ne rien entendre
🙊 singe ne rien dire
🐒 singe
🦍 gorille
🦧 orang-outan
🐯 tigre
🐅 tigre
🦁 lion
🐆 leopard guepard
🦓 zebre
🦒 girafe
🐘 elephant
🦏 rhinoceros
🦛 hippopotame
🐪 chameau dromadaire
🐫 chameau
🦙 lama
🦘 kangourou
🦥 paresseux
🦦 loutre
🦨 moufette
🦡 blaireau
🦔 herisson
🐺 loup
🐗 sanglier
🐊 crocodile
🐍 serpent
🦎 lezard
🐧 pingouin manchot
🐦 oiseau
🦅 aigle
🦚 paon
🦩 flamant rose
🦤 dodo oiseau
🐝 abeille miel
🐛 chenille
🐌 escargot
🐞 coccinelle
🐜 fourmi
🦗 criquet grillon
🦂 scorpion
🦟 moustique
🦐 crevette
🦞 homard
🦭 phoque
🐋 baleine
🐟 poisson
🦪 huitre
🌷 tulipe
🥀 fleur fanee
🌺 hibiscus fleur
🌼 marguerite fleur
💐 bouquet fleurs
🌱 pousse graine jardin
🪴 plante en pot
🌳 arbre
🌾 ble epi
🌿 herbe feuilles
🍃 feuilles vent
🍂 feuilles mortes automne
🌰 chataigne marron
🎋 bambou
🪵 buche bois
🌞 soleil
🌝 pleine lune visage
🌛 croissant de lune
🌚 lune noire
🌓 premier quartier lune
🌗 dernier quartier lune
🌎 terre amerique
🌏 terre asie
🌐 globe
⛅ nuage soleil
☔ parapluie pluie
🌂 parapluie
🌀 tourbillon cyclone
🌁 brouillard
💧 goutte eau
🌅 lever de soleil
🌄 montagne soleil
🌇 coucher de soleil ville
🌆 ville soir
🌃 nuit etoilee ville
🌉 pont nuit
🗻 mont fuji montagne
⛺ tente camping
🍎 pomme rouge
🍏 pomme verte
🍐 poire
🍊 orange mandarine clementine
🍋 citron
🍌 banane
🍍 ananas
🥭 mangue
🍇 raisin
🍈 melon
🍑 peche
🥝 kiwi
🍅 tomate
🥥 noix de coco
🥑 avocat
🍆 aubergine
🥔 pomme de terre patate
🥕 carotte
🌽 mais epi
🥒 concombre cornichon
🥬 salade chou
🥦 brocoli
🧄 ail
🧅 oignon
🥜 cacahuete
🫐 myrtille
🍞 pain
🥖 baguette pain
🥨 bretzel
🥞 crepes pancakes
🧀 fromage
🍖 viande os
🍗 poulet cuisse
🥩 steak viande
🥓 bacon lard
🌭 hot dog
🥪 sandwich
🌮 tacos
🌯 burrito
🥙 kebab
🍳 oeuf au plat poele
🥘 paella plat
🍲 soupe marmite
🥣 bol cereales
🥗 salade
🍿 popcorn cinema
🧈 beurre
🧂 sel
🍱 bento
🍚 riz
🍛 curry
🍝 pates spaghetti
🍣 sushi
🍤 crevette tempura
🥟 raviolis
🫕 fondue savoyarde
🍦 glace cornet
🍧 granite
🍨 glace coupe
🎂 gateau d'anniversaire
🧁 cupcake petit gateau
🥧 tarte
🍮 flan creme caramel
🍭 sucette
🍯 miel pot
🍡 dango
🍼 biberon bebe
🥛 lait verre
🍵 the tasse
🫖 theiere
🧃 jus brique
🥤 soda gobelet
🍺 biere
🍻 biere sante
🍸 cocktail
🍹 cocktail tropical
🍾 champagne bouteille
🥃 whisky
🍶 sake
🎈 ballon de baudruche
🪅 pinata
🎆 feu d'artifice
🎇 cierge magique
🧨 petard
🎐 carillon
🏮 lanterne
🎎 poupees japonaises
🪆 poupee russe
🎫 ticket billet
🧧 enveloppe rouge
🛷 luge traineau
🎿 ski
🏂 snowboard
🥌 curling
🧣 echarpe
🧤 gants moufles
🧥 manteau
🥾 chaussure de rando
👢 botte
⛪ eglise
🏈 football americain
⚾ baseball
🥎 softball
🏉 rugby
🎳 bowling quilles
🏏 cricket
🏑 hockey sur gazon
🏒 hockey sur glace
🏓 ping-pong tennis de table
🏸 badminton
🥅 but cage
⛳ golf drapeau
🎣 peche canne
🤿 plongee masque
🥋 judo karate
🤺 escrime
🚵 vtt velo
🛶 canoe kayak
🛼 roller patin
🪁 cerf-volant
🥇 medaille d'or premier
🥈 medaille d'argent deuxieme
🥉 medaille de bronze troisieme
🏅 medaille
🎤 micro chanter karaoke
🎼 partition
🎶 notes de musique
🎷 saxophone
🎺 trompette
🎻 violon
🥁 batterie tambour
🪕 banjo
🪗 accordeon
🎭 theatre masques
🩰 danse classique ballet chaussons
🎪 cirque chapiteau
🎠 manege chevaux de bois
🎡 grande roue fete foraine
🎢 montagnes russes
🃏 joker cartes
🎴 cartes
🀄 mahjong
🎱 billard
🪀 yoyo
🧶 tricot laine pelote
🧵 couture fil
🪡 aiguille couture
🎰 machine a sous
👓 lunettes
🥽 masque de ski lunettes
👔 cravate chemise
👕 t-shirt
👖 jean pantalon
👗 robe
👘 kimono
👙 maillot de bain
👚 blouse
👛 porte-monnaie
👜 sac a main
🎒 sac a dos cartable ecole
👟 basket chaussure
👞 chaussure
👠 talon chaussure
👡 sandale
🩴 tong
🧢 casquette
🎩 chapeau haut-de-forme
👒 chapeau
🎓 diplome remise
💄 rouge a levres maquillage
💍 bague mariage fiancailles
💼 mallette travail
🧳 valise voyage
🏠 maison
🏡 maison jardin
🏢 immeuble bureau
🏥 hopital
🏫 ecole
🗼 tour eiffel
🗽 statue de la liberte new york
🗿 statue moai
⛲ fontaine
🛁 baignoire bain
🚿 douche
🪑 chaise
🚪 porte
🪟 fenetre
🧺 panier linge
🧹 balai
🧼 savon
🧽 eponge
🪥 brosse a dents
🔑 cle
🔒 cadenas
📦 colis carton demenagement
📮 boite aux lettres
📫 boite aux lettres
🛒 caddie courses
💡 ampoule idee
🔋 pile batterie
📱 telephone portable smartphone
💻 ordinateur portable
⌚ montre
⏰ reveil
⌛ sablier
📸 appareil photo flash
📹 camera video
🎥 camera cinema
💿 cd disque
📀 dvd
📡 antenne satellite
📞 telephone combine
📣 megaphone
📢 haut-parleur annonce
🔊 son volume
🔍 loupe
🔨 marteau bricolage
🪛 tournevis
🔧 cle a molette
🪚 scie
🧰 boite a outils
🧲 aimant
🪜 echelle
🔬 microscope science
🧬 adn
🧮 boulier
🩺 stethoscope docteur medecin
💉 seringue vaccin
💊 medicament pilule
🩹 pansement
📖 livre ouvert
📕 livre rouge
📗 livre vert
📘 livre bleu
📙 livre orange
📓 cahier
📒 carnet
📝 note memo
📎 trombone
📏 regle
📐 equerre
📌 punaise
📍 epingle lieu
🔖 marque-page
🚂 train locomotive vapeur
🚄 tgv train rapide
🚆 train
🚇 metro
🚊 tramway
🚌 bus autobus
🚐 minibus camping-car
🚑 ambulance
🚒 camion de pompiers
🚓 voiture de police
🚕 taxi
🚙 voiture 4x4
🚚 camion livraison
🚜 tracteur ferme
🛵 scooter
🛴 trottinette
🚁 helicoptere
🛫 avion decollage vacances
🛬 avion atterrissage
🪂 parachute
🚢 bateau paquebot croisiere
🚤 bateau hors-bord
🚡 telepherique
🚠 telecabine
🚦 feu tricolore
🚧 travaux
⛽ essence pompe
✅ coche vert valide
❌ croix non
❓ question point d'interrogation
❗ point d'exclamation attention
⭕ rond cercle
➕ plus
🆗 ok
🆒 cool
🆕 nouveau new
🆓 gratuit free
🔝 top
🔆 soleil luminosite
🚫 interdit
⛔ sens interdit
🚩 drapeau rouge
🏴 drapeau noir pirate
🔅 lumiere`;
const stkPacks = () => feat("stickers-plus") ? {...PACKS, ...Object.fromEntries(Object.entries(PACKS_PLUS).map(([n, s]) => [n, s.split(" ")]))} : PACKS;
const stkFold = t => String(t || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[’'-]/g, " ");
let STK_IDX = null;
function stkIndex(){
  if(STK_IDX) return STK_IDX;
  const m = new Map();
  for(const l of STK_MOTS.split("\n")){ const i = l.indexOf(" "); m.set(l.slice(0, i), " " + stkFold(l.slice(i + 1))); }
  for(const [n, list] of Object.entries(stkPacks())) for(const e of list) m.set(e, (m.get(e) || "") + " " + stkFold(n));
  return STK_IDX = m;
}
// Chaque mot cherché doit commencer un mot-clé (« chat » trouve « chaton », pas « achat ») ; pluriel simple retiré (« chats », « gateaux »)
function stkFind(q){
  const ws = stkFold(q).split(/\s+/).filter(Boolean).map(w => w.length > 3 && /[sx]$/.test(w) ? w.slice(0, -1) : w);
  if(!ws.length) return null;
  const ok = t => ws.every(w => t.includes(" " + w));
  const exact = t => ws.filter(w => (t + " ").includes(" " + w + " ")).length;   // mot entier d'abord : 🐱 avant 🏰 pour « chat »
  const allowed = new Set(Object.values(stkPacks()).flat());
  return {e:[...stkIndex()].filter(([e, t]) => allowed.has(e) && ok(t)).map(([e, t]) => [e, exact(t)]).sort((a, b) => b[1] - a[1]).map(([e]) => e),
    v:decoNew() ? Object.entries(SVGS).filter(([, l]) => ok(" " + stkFold(l))).map(([k]) => k) : []};
}
// Paquets ou résultats de recherche (le champ reste en dehors : il garde la main pendant la saisie)
function stkResHtml(d){
  const full = d.s.length >= STK_MAX, P = stkPacks(), names = Object.keys(P), pack = names[d.pack] || names[0];
  const btnE = e => `<button type="button" data-ss="${e}"${full ? " disabled" : ""}>${e}</button>`;
  const btnV = k => `<button type="button" data-sv="${k}" title="${esc(SVGS[k])}" aria-label="${esc(SVGS[k])}"${full ? " disabled" : ""}>${SVG_ART[k]}</button>`;
  const r = feat("stickers-plus") ? stkFind(d.q) : null;
  if(r) return !r.e.length && !r.v.length ? `<p class="muted">Aucun sticker pour « ${esc(d.q)} ». Essaie un autre mot : chat, gâteau, foot, cœur…</p>`
    : `<p class="muted">${r.e.length + r.v.length} sticker${r.e.length + r.v.length > 1 ? "s" : ""} trouvé${r.e.length + r.v.length > 1 ? "s" : ""}</p>
      <div class="stkgrid" role="group" aria-label="Stickers trouvés">${r.e.map(btnE).join("")}</div>
      ${r.v.length ? `<div class="stkgrid svgs" role="group" aria-label="Dessins trouvés">${r.v.map(btnV).join("")}</div>` : ""}`;
  return `<div class="row packs">${names.map((n, i) => `<button type="button" class="btn small" data-pack="${i}" aria-pressed="${n === pack}">${n}</button>`).join("")}</div>
    <div class="stkgrid" role="group" aria-label="Ajouter un sticker">${P[pack].map(btnE).join("")}</div>
    ${decoNew() ? `<p class="muted">Dessins faits maison</p>
    <div class="stkgrid svgs" role="group" aria-label="Ajouter un dessin">${Object.keys(SVGS).map(btnV).join("")}</div>` : ""}`;
}
const optBtn = (f, v, label, cur) => `<button type="button" class="btn small" data-opt="${f}:${v}" aria-pressed="${String(cur) === String(v)}">${label}</button>`;
const emojiPick = (f, cur) => `<div class="stkgrid" role="group">${EMOJIS.map(e => `<button type="button" data-pickf="${f}:${e}" aria-pressed="${cur === e}" aria-label="${e}">${e}</button>`).join("")}</div>`;
const edFold = (k, title, inner, open = false) => `<details class="card edfold" data-k="${k}"${open || opened.has(k) ? " open" : ""}><summary>${title}</summary>${inner}</details>`;
const edPerson = d => d.id === home.me.id ? home.me : managed().find(x => x.id === d.id) || home.me;
// La liste décorée : la vraie (avec ses cadeaux) ; si elle n'a pas pu être lue, deux cadeaux pour l'exemple
function canvasHtml(d){
  const st = draftStyle(d);
  if(list && list.member && list.member.id === d.id) return listView(st, d.sel);
  const person = edPerson(d), mine = d.id === home.me.id;
  const demoGift = (t, p) => `<li class="gift"><div class="top">${picture("")}<div class="txt"><h3>${t}</h3><p class="price">${p}</p></div></div><div class="acts"></div></li>`;
  return `${palOpen(st, 'data-canvas aria-label="Aperçu de la liste"', "edit")}<div class="cvz" data-anc="cv">${coverHtml(st)}
    <div class="head">${avatar(person.id, person.name)}<div><h1>${st.ti ? esc(st.ti) : mine ? "Ma liste" : "La liste de " + esc(person.name)}</h1></div></div>${decorHtml(st)}${voeuxHtml(st)}${stkAt(st, "cv", d.sel)}</div>${postits(st, "cv", d.sel)}
    <ul class="gifts">${demoGift("Un cadeau", "25 €")}${demoGift("Un autre", "40 €")}</ul>${coverHtml(st, 1)}${signatureHtml(st)}${stickersHtml(st, d.sel)}</div>`;
}
// Outils du sticker choisi (à la place des onglets)
function toolsHtml(d){
  const cur = d.s[d.sel], kind = cur.k, label = kind === "b" ? "la bulle" : kind === "p" ? "le post-it" : kind === "r" ? "le ruban" : kind === "w" ? "le scotch" : kind === "i" ? "la photo" : kind === "v" ? "le dessin" : "le sticker";
  const btn = (a, text, on = true) => `<button type="button" class="btn small ghost" data-sa="${a}"${on ? "" : " disabled"}>${text}</button>`;
  // Figé (clé bêta « cadenas ») : ni déplacé, ni tourné, ni enlevé tant qu'on ne l'a pas libéré
  if(cur.lk) return `<div class="edtools" role="group" aria-label="Le sticker choisi">
    <p><b>🔒 Figé.</b> Tu ne peux pas le déplacer par erreur.</p>
    <div class="row"><button type="button" class="btn ghost" data-sa="lock">🔓 Libérer</button><button type="button" class="btn" data-sdone>✓ OK</button></div>
  </div>`;
  const lockBtn = feat("cadenas");
  // Avec la molette (clé bêta « molette ») : outils compacts sur deux lignes, pour laisser voir la liste et le sticker qu'on place
  if(feat("molette")){
    const ico = (a, icon, name, on = true, cls = "") => `<button type="button" class="btn small ghost ico${cls}" data-sa="${a}" aria-label="${name}" title="${name}"${on ? "" : " disabled"}>${icon}</button>`;
    return `<div class="edtools mini" role="group" aria-label="Le sticker choisi">
    ${kind === "b" || kind === "p" ? `<textarea class="field" data-stxt rows="1" aria-label="Texte" placeholder="Texte" maxlength="${kind === "b" ? STK_TXT_B : STK_TXT_P}">${esc(cur.t)}</textarea>` : ""}
    <div class="minirow">${rotHtml(cur.r)}
      <div class="icons">${ico("small", "−", "Plus petit", cur.z > 1)}${ico("big", "+", "Plus grand", cur.z < 3)}${ico("r0", "⬆", "Tout droit", !!cur.r)}
        ${kind !== "b" && kind !== "p" ? ico("flip", "⇋", "Miroir") : ""}${kind === "p" || kind === "r" || kind === "w" ? ico("col", "🎨", "Couleur") : ""}${lockBtn ? ico("lock", "🔒", "Figer ce sticker") : ""}${ico("del", "🗑", "Enlever", true, " danger")}</div>
      <button type="button" class="btn" data-sdone>✓ OK</button></div>
  </div>`;
  }
  return `<div class="edtools" role="group" aria-label="Le sticker choisi">
    <p><b>Glisse ${label}</b> avec le doigt (ou la souris) pour le placer.</p>
    ${kind === "b" || kind === "p" ? `<label>Texte<textarea class="field" data-stxt rows="2" maxlength="${kind === "b" ? STK_TXT_B : STK_TXT_P}">${esc(cur.t)}</textarea></label>` : ""}
    <div class="tools">${btn("small", "− Plus petit", cur.z > 1)}${btn("big", "+ Plus grand", cur.z < 3)}${btn("turn", "↻ Pencher")}
      ${kind !== "b" && kind !== "p" ? btn("flip", "⇋ Miroir") : ""}${kind === "p" || kind === "r" || kind === "w" ? btn("col", "🎨 Couleur") : ""}
      ${lockBtn ? btn("lock", "🔒 Figer") : ""}
      <button type="button" class="btn small danger" data-sa="del">Enlever</button></div>
    <button type="button" class="btn" data-sdone>✓ C'est bon</button>
  </div>`;
}
// Molette d'angle (clé bêta « molette », migration 2027-01-01-noel-angle) : glisser la poignée autour du cadran tourne le sticker en direct,
// à l'angle exact (-180 à 180°) ; aimant à 0, ±45, ±90 et 180°. Clavier : flèches (1°), Maj + flèches (15°).
const rotHtml = r => `<div class="rotdial" data-rot role="slider" tabindex="0" aria-label="Angle du sticker" title="Fais tourner le rond vert pour pencher le sticker" aria-valuemin="${-STK_RMAX}" aria-valuemax="${STK_RMAX}" aria-valuenow="${r}" aria-valuetext="${r} degrés" style="--r:${r}"><span class="arm"><i class="knob"></i></span><b>${r}°</b></div>`;
let rot = null;
function rotShow(r){
  const el = app.querySelector("[data-rot]"), sp = app.querySelector(`[data-canvas] [data-sp="${sdraft.sel}"]`);
  if(el){ el.style.setProperty("--r", r); el.setAttribute("aria-valuenow", r); el.setAttribute("aria-valuetext", r + " degrés"); el.querySelector("b").textContent = r + "°"; }
  if(sp) sp.style.setProperty("--r", r);
  const z = app.querySelector('[data-sa="r0"]'); if(z) z.disabled = !r;
}
function rotTo(cx, cy){
  const x = sdraft && sdraft.s[sdraft.sel]; if(!x || !rot) return;
  let r = Math.round(Math.atan2(cx - rot.c[0], rot.c[1] - cy) * 180 / Math.PI);   // 0 = en haut, sens des aiguilles d'une montre
  if(r <= -STK_RMAX) r = STK_RMAX;
  const near = [-180, -135, -90, -45, 0, 45, 90, 135, 180].find(v => Math.abs(v - r) <= 4), snapped = near !== undefined;
  if(snapped) r = near === -180 ? 180 : near;
  if(snapped && !rot.snap) try{ navigator.vibrate && navigator.vibrate(6); }catch(e){}
  rot.snap = snapped;
  if(r !== x.r){ x.r = r; rot.moved = true; rotShow(r); }
}
app.addEventListener("pointerdown", e=>{
  const el = e.target.closest && e.target.closest("[data-rot]"); if(!el || !sdraft || e.button > 0) return;
  e.preventDefault(); el.focus();
  const b = el.getBoundingClientRect();
  rot = {el, c:[b.left + b.width / 2, b.top + b.height / 2], before:snap(), moved:false, snap:false};
  el.classList.add("on");
  try{ el.setPointerCapture(e.pointerId); }catch(err){}
  rotTo(e.clientX, e.clientY);
});
app.addEventListener("pointermove", e=>{ if(rot) rotTo(e.clientX, e.clientY); });
const rotEnd = () => { if(!rot) return; rot.el.classList.remove("on"); if(rot.moved){ HIST.u.push(rot.before); HIST.r = []; } rot = null; render(); };
app.addEventListener("pointerup", rotEnd); app.addEventListener("pointercancel", rotEnd);
app.addEventListener("keydown", e=>{
  const el = e.target.closest && e.target.closest("[data-rot]"), x = sdraft && sdraft.s[sdraft.sel]; if(!el || !x) return;
  const step = e.shiftKey ? 15 : 1, d = {ArrowRight:step, ArrowUp:step, ArrowLeft:-step, ArrowDown:-step}[e.key];
  if(d == null && e.key !== "Home") return;
  e.preventDefault(); commit();
  x.r = e.key === "Home" ? 0 : Math.max(-STK_RMAX, Math.min(STK_RMAX, x.r + d));
  rotShow(x.r);
});

// Contenu de chaque onglet du tiroir
function panelHtml(d, person, mine){
  const nS = k => d.s.filter(x => x.k === k).length, full = d.s.length >= STK_MAX;
  const thPart = d.tab !== "th" ? "" : `<h2>Thèmes</h2><div class="themes">${Object.entries(THEMES).filter(([n]) => decoNew() || !NEW_TH.includes(n)).sort(([a], [b]) => NOEL ? 0 : (a === "Pôle Nord") - (b === "Pôle Nord")).map(([n, t]) => { const on = themeOn(d, t), es = t.s.filter(x => x.k === "e").slice(0, 3).map(x => x.e).join("") || "🎨";
      // Petit aperçu : la couleur du thème en bord, fond sombre pour les thèmes de nuit, ses premiers stickers
      const hex = t.k && /^#[0-9a-f]{6}$/.test(t.k) ? t.k : (PAL[t.c] || PAL.sapin)[1];
      return `<button type="button" class="btn small thm${NIGHT(t.f) ? " thn" : ""}" style="--thc:${hex}" data-theme="${esc(n)}" aria-pressed="${on}"><span class="thm-n">${on ? "✓ " : ""}${esc(n)}</span><span class="thm-e" aria-hidden="true">${es}</span></button>`; }).join("")}${feat("decore-moi") ? `<button type="button" class="btn small" data-dice>🎲 Décore pour moi !</button>` : ""}</div>
    <p class="muted">Un thème change l'apparence ; tes textes et tes photos restent.</p>`;
  if(d.tab === "st") return `<h2>Stickers <span class="muted">${d.s.length} sur ${STK_MAX}</span></h2>
    <p class="muted">Touche-en un : il se pose sur la partie de la liste que tu vois. Tu le glisses ensuite où tu veux.</p>
    ${feat("stickers-plus") ? `<input class="field stkq" type="search" data-stkq value="${esc(d.q || "")}" placeholder="🔎 Chercher : chat, gâteau, foot…" aria-label="Chercher un sticker" enterkeyhint="search" autocomplete="off">` : ""}
    <div data-stkres>${stkResHtml(d)}</div>
    <p class="muted">Pose d'abord la bulle ou le post-it, écris ensuite dedans.</p>
    <div class="row"><button type="button" class="btn small ghost" data-addk="b"${full || nS("b") >= STK_BULLE ? " disabled" : ""}>💬 Bulle</button>
      <button type="button" class="btn small ghost" data-addk="p"${full || nS("p") >= STK_POSTIT ? " disabled" : ""}>📝 Post-it</button>
      <button type="button" class="btn small ghost" data-addk="r"${full ? " disabled" : ""}>🎀 Ruban</button>
      <button type="button" class="btn small ghost" data-addk="w"${full ? " disabled" : ""}>📎 Scotch</button>
      <label class="btn small ghost">🖼️ Ma photo<input type="file" accept="image/*" data-stkphoto hidden${full || nS("i") >= STK_PHOTO ? " disabled" : ""}></label></div>
    <p class="muted">Bulle : ${STK_TXT_B} caractères. Post-it : ${STK_TXT_P}, trois au plus. Photo : trois au plus. Une bulle ou un post-it sans texte n'est pas enregistré.</p>
    <p class="muted">Les stickers</p><div class="row">${optBtn("sd", 0, "Devant", d.sd)}${optBtn("sd", 1, "Derrière", d.sd)}${optBtn("an", 0, "Immobiles", d.an)}${optBtn("an", 1, "Animés", d.an)}</div>`;
  const coPart = d.tab !== "co" ? "" : `<h2>Couleur et fond</h2><div class="swatches" role="group" aria-label="Couleur">${Object.entries(PAL).map(([k, [label, hex]]) => k === "sapin" && !NOEL ? [k, ["Couleur du site", "#4a70cf"]] : [k, [label, hex]]).map(([k, [label, hex]]) =>
      `<button type="button" class="sw" style="--sw:${hex}" data-sc="${k}" aria-label="${label}" aria-pressed="${!d.k && (d.c || "sapin") === k}"></button>`).join("")}</div>
    <div class="row"><label>Couleur libre<input type="color" data-sk name="k" value="${d.k || "#2f9e6a"}"></label>${d.k ? `<button type="button" class="btn small ghost" data-clr="k">Retirer</button>` : ""}
      <label>Dégradé vers<input type="color" data-sk name="d" value="${d.d || "#e0559a"}"></label>${d.d ? `<button type="button" class="btn small ghost" data-clr="d">Retirer</button>` : ""}</div>
    <p class="muted">Le texte reste lisible : si une couleur est trop claire ou trop sombre, je l'ajuste à l'affichage.</p>
    <p class="muted">Fond</p><div class="row">${optBtn("f", "", "Aucun fond", d.f)}${Object.entries(FONDS).filter(([k]) => decoNew() || !NEW_F.includes(k) || d.f === k).map(([k, [label, e]]) => optBtn("f", k, e + " " + label, d.f)).join("")}</div>`;
  if(d.tab === "tx") return `<h2>Textes</h2><label>Titre<input type="text" data-sk name="ti" maxlength="40" placeholder="${mine ? "Ma liste" : "La liste de " + esc(person.name)}" value="${esc(d.ti)}"></label>
    <label>Petit mot sous le titre<input type="text" data-sk name="m" maxlength="60" placeholder="Ex. : Surprenez-moi !" value="${esc(d.m)}"></label>
    <label>Humeur du moment<input type="text" data-sk name="h" maxlength="40" placeholder="Ex. : Cette année, plutôt cosy" value="${esc(d.h)}"></label>
    <label>Carte de vœux<textarea class="field" data-sk name="ca" rows="3" maxlength="300" placeholder="Un mot plus long pour la famille">${esc(d.ca)}</textarea></label>
    <label>Compte à rebours : de quoi ?<input type="text" data-sk name="cdl" maxlength="30" placeholder="Ex. : Mon anniversaire" value="${esc(d.cdl)}"></label>
    <label>Compte à rebours : quel jour ?<input type="date" data-sk name="cdd" value="${esc(d.cdd)}"></label>
    <p class="muted">Signature, en bas de la liste</p><div class="row"><button type="button" class="btn small ghost" data-pickf="sg:">Aucune</button></div>${emojiPick("sg", d.sg)}`;
  const others = [...home.groups.flatMap(g => g.members), ...managed()].filter((m, i, all) => m.id !== d.id && all.findIndex(x => x.id === m.id) === i && (() => { const o = cleanStyle(styles[m.id]); return o.s.length || o.c || o.f || o.k; })());
  // Refonte v4 : « Plus » est réparti. Photos (bannière, fond, couverture) et Ambiance (musique, ouverture) ont leur onglet ;
  // cartes et police vont avec les couleurs ; « S'inspirer des autres » et « Tout effacer » sous les thèmes.
  const cards = `    ${edFold("e-ca", "Cartes et police", `<p class="muted">Police du titre</p><div class="row">${optBtn("p", "", "Normale", d.p)}${Object.entries(POLICES).map(([k, l]) => optBtn("p", k, l, d.p)).join("")}</div>
      <p class="muted">Forme des cartes</p><div class="row">${optBtn("fm", "", "Arrondies", d.fm)}${Object.entries(FORMES).map(([k, l]) => optBtn("fm", k, l, d.fm)).join("")}</div>
      <p class="muted">Disposition</p><div class="row">${optBtn("ds", "", "Liste", d.ds)}${Object.entries(DISPOS).map(([k, l]) => optBtn("ds", k, l, d.ds)).join("")}</div>
      <p class="muted">Entre les sections</p><div class="row">${optBtn("sp", "", "Rien", d.sp)}${Object.entries(SEPS).map(([k, l]) => optBtn("sp", k, l, d.sp)).join("")}</div>`)}`;
  const photos = `    ${feat("fond-photo") ? edFold("e-cv", "Bannière (photo du haut ou du bas)", `${d.cv ? `<div class="cover${d.cs ? " cs-" + d.cs : ""}" style="background-image:url(/photo/${d.cv}.jpg)"></div>` : ""}
      <p class="muted">Taille</p><div class="row">${optBtn("cs", "f", "Fine", d.cs)}${optBtn("cs", "m", "Moyenne", d.cs)}${optBtn("cs", "", "Grande", d.cs)}${optBtn("cs", "h", "Haute", d.cs)}</div>
      <p class="muted">Place</p><div class="row">${optBtn("cp", "", "En haut", d.cp)}${optBtn("cp", "b", "En bas de la liste", d.cp)}</div>
      <div class="row"><label class="btn small ghost">🖼️ ${d.cv ? "Changer" : "Choisir une photo"}<input type="file" accept="image/*" data-cover hidden></label>${d.cv && feat("cadrage") ? `<button type="button" class="btn small ghost" data-recov="cv">✂️ Recadrer</button>` : ""}${d.cv ? `<button type="button" class="btn small ghost" data-clr="cv">Retirer</button>` : ""}</div>`)
    + edFold("e-bg", "Fond de la liste (photo)", `<p class="muted">Une photo fixe derrière ta liste, à la taille d'un téléphone.</p>${d.bg ? `<div class="bgprev" style="background-image:url(/photo/${d.bg}.jpg)"></div>` : ""}
      <div class="row"><label class="btn small ghost">🖼️ ${d.bg ? "Changer" : "Choisir une photo"}<input type="file" accept="image/*" data-bgfile hidden></label>${d.bg && feat("cadrage") ? `<button type="button" class="btn small ghost" data-recov="bg">✂️ Recadrer</button>` : ""}${d.bg ? `<button type="button" class="btn small ghost" data-clr="bg">Retirer</button>` : ""}</div>`)
    : edFold("e-cv", "Photo de couverture", `${d.cv ? `<div class="cover" style="background-image:url(/photo/${d.cv}.jpg)"></div>` : ""}
      <div class="row"><label class="btn small ghost">🖼️ ${d.cv ? "Changer" : "Choisir une photo"}<input type="file" accept="image/*" data-cover hidden></label>${d.cv ? `<button type="button" class="btn small ghost" data-clr="cv">Retirer</button>` : ""}</div>`)}`;
  const ambi = `    ${feat("musique") ? edFold("e-mu", "🎵 Musique de la liste", musicPanel(d)) : ""}
    ${edFold("e-ou", "À l'ouverture de la liste", `<p class="muted">Quand la famille ouvre ta liste. Touche pour essayer.</p><div class="row">${optBtn("ou", "", "Rien", d.ou)}${Object.entries(OUVS).filter(([k]) => decoNew() || !NEW_OU.includes(k) || d.ou === k).map(([k, l]) => optBtn("ou", k, l, d.ou)).join("")}</div>`)}`;
  const more = `    ${others.length ? edFold("e-in", "S'inspirer des autres", `<p class="muted">Copie l'apparence d'une liste (pas ses textes ni ses photos). Tu peux ensuite tout retoucher.</p>
      ${others.map(m => `<div class="line"><div class="grow"><b>${esc(m.name)}</b></div><button type="button" class="btn small ghost" data-copy="${m.id}">Copier</button></div>`).join("")}`) : ""}
    <button type="button" class="link" data-sreset>Tout effacer et revenir au style d'origine</button>`;
  if(d.tab === "co") return coPart + cards;
  if(d.tab === "th") return thPart + more;
  if(d.tab === "ph") return `<h2>Photos</h2>${photos}`;
  if(d.tab === "am") return `<h2>Ambiance</h2>${ambi}`;
  return `<h2>Plus d'options</h2>${cards}${photos}${ambi}${more}`;
}

/* ---------- Musique de la liste (clé bêta « musique » ; le lecteur est dans la page : MUS, musPlay, musPause) ----------
   Recherche YouTube (si GET /functions/v1/noel-music répond {"on":true}) ou lien collé ; on choisit la seconde de départ avec la jauge, « Écouter
   d'ici » joue le morceau depuis là. Le choix est dans le brouillon (sdraft.mu) : rien n'est gardé sans « Enregistrer ». */
const MUSQ = {q:"", items:null, busy:false, err:"", on:null, link:"", linkErr:""};
const MUS_MSG = {busy:"La recherche est très demandée aujourd'hui. Colle plutôt un lien YouTube.", throttled:"Trop de recherches d'un coup : réessaie dans un moment.", off:"La recherche n'est pas encore activée : colle un lien YouTube.",
  unreadable:"La recherche n'a pas marché. Réessaie, ou colle un lien YouTube.", invalid:"Écris au moins deux lettres."};
async function musCheck(){
  if(MUSQ.on !== null) return;
  MUSQ.on = false;
  try{ const r = await fetch(location.origin + "/functions/v1/noel-music"); MUSQ.on = !!(await r.json()).on; }catch(e){}
  if(sdraft) render();
}
const musDur = () => { try{ return MUS.p && MUS.ready ? Math.floor(MUS.p.getDuration() || 0) : 0; }catch(e){ return 0; } };
function musicPanel(d){
  musCheck();
  const mu = d.mu, dur = musDur(), max = Math.max(dur, mu ? mu.t : 0, 60);
  const cur = mu ? `<div class="mucur"><b>${esc(mu.n || "Ta musique")}</b>
    <label class="mutime"><span>Elle démarre à <b data-mutime>${musClock(mu.t)}</b></span><input type="range" min="0" max="${max}" step="1" value="${mu.t}" data-mut aria-label="Seconde où la musique démarre"></label>
    ${dur ? "" : `<p class="muted">La durée s'affiche après la première écoute.</p>`}
    <div class="row"><button type="button" class="btn small" data-mu="play">${MUS.playing && MUS.edit ? "⏸ Pause" : "▶ Écouter d'ici"}</button><button type="button" class="btn small ghost" data-mu="clear">Retirer</button></div>
    ${MUS.err === "play" ? `<p class="err" role="alert">Cette vidéo ne peut pas être lue ici. Choisis-en une autre.</p>` : ""}</div>` : `<p class="muted">Elle joue doucement quand on ouvre ta liste. Tu choisis à quel moment elle démarre.</p>`;
  const found = (MUSQ.items || []).map(x => `<div class="line mures"><span class="muthumb"${x.thumb && /^https:\/\/i\.ytimg\.com\//.test(x.thumb) ? ` style="background-image:url(${esc(x.thumb)})"` : ""} aria-hidden="true"></span>
    <div class="grow"><b>${esc(x.title)}</b><small>${esc(x.channel)}</small></div><button type="button" class="btn small" data-mu="pick" data-v="${esc(x.id)}" data-n="${esc(x.title.slice(0, 60))}">Choisir</button></div>`).join("");
  return `${cur}
    ${MUSQ.on ? `<form data-museek class="museek"><label>Chercher une musique<input class="field" name="q" maxlength="80" value="${esc(MUSQ.q)}" placeholder="Un titre, un artiste…" enterkeyhint="search"></label>
      <button type="submit" class="btn small"${MUSQ.busy ? " disabled" : ""}>${MUSQ.busy ? "Je cherche…" : "🔎 Chercher"}</button></form>
      ${MUSQ.err ? `<p class="err" role="alert">${esc(MUSQ.err)}</p>` : ""}${MUSQ.items && !MUSQ.items.length && !MUSQ.err ? `<p class="muted">Rien trouvé. Essaie d'autres mots.</p>` : ""}${found}` : ""}
    <form data-mulink class="museek"><label>${MUSQ.on ? "Ou colle un lien YouTube" : "Colle un lien YouTube"}<input class="field" name="l" inputmode="url" autocomplete="off" value="${esc(MUSQ.link)}" placeholder="https://youtu.be/…"></label>
      <button type="submit" class="btn small ghost">Utiliser ce lien</button></form>
    ${MUSQ.linkErr ? `<p class="err" role="alert">${esc(MUSQ.linkErr)}</p>` : ""}`;
}
// Le lecteur change d'état (ou la durée arrive) : la jauge et le bouton suivent, sans redessiner tout l'écran
function edMusSync(){
  if(!sdraft || !sdraft.mu) return;
  const r = app.querySelector("[data-mut]"), dur = musDur();
  if(r && dur && +r.max !== Math.max(dur, sdraft.mu.t)){ r.max = Math.max(dur, sdraft.mu.t); r.value = sdraft.mu.t; }
  const b = app.querySelector('[data-mu="play"]'); if(b) b.textContent = MUS.playing && MUS.edit ? "⏸ Pause" : "▶ Écouter d'ici";
  if(MUS.title && sdraft.mu && !sdraft.mu.n){ sdraft.mu.n = txt(MUS.title, 60); const c = app.querySelector(".mucur > b"); if(c) c.textContent = sdraft.mu.n; }
}
function edMusPlay(){ if(!sdraft || !sdraft.mu) return; MUS.edit = true; MUS.title = ""; musPlay({v:sdraft.mu.v, t:sdraft.mu.t, n:sdraft.mu.n}, true, true); }
app.addEventListener("click", async e => {
  const t = e.target.closest("button[data-mu]"); if(!t || !sdraft || !feat("musique")) return;
  const k = t.dataset.mu;
  if(k === "play") return MUS.playing && MUS.edit ? musPause() : edMusPlay();
  if(k === "clear"){ commit(); sdraft.mu = null; musPause(); MUS.edit = false; return render(); }
  if(k === "pick"){ commit(); sdraft.mu = {v:t.dataset.v, t:0, n:txt(t.dataset.n, 60)}; MUSQ.linkErr = ""; render(); return edMusPlay(); }
});
app.addEventListener("submit", async e => {
  const f = e.target;
  if(!sdraft || !feat("musique")) return;
  if("museek" in f.dataset){
    e.preventDefault(); e.stopImmediatePropagation();
    const q = f.elements.namedItem("q").value.replace(/\s+/g, " ").trim(); MUSQ.q = q;
    if(q.length < 2){ MUSQ.err = MUS_MSG.invalid; return render(); }
    MUSQ.busy = true; MUSQ.err = ""; render();
    try{
      const r = await fetch(location.origin + "/functions/v1/noel-music", {method:"POST", headers:{"Content-Type":"application/json"}, body:JSON.stringify({token, q}), signal:AbortSignal.timeout(15000)});
      const d = await r.json().catch(() => ({}));
      if(d.error === "session") return toLogin(MSG.session);
      if(!r.ok) throw d;
      MUSQ.items = d.items || [];
    }catch(x){ diag("music-search", (x && x.error) || "reseau"); MUSQ.items = null; MUSQ.err = MUS_MSG[x && x.error] || MUS_MSG.unreadable; }
    MUSQ.busy = false; if(sdraft) render();
  }
  else if("mulink" in f.dataset){
    e.preventDefault(); e.stopImmediatePropagation();
    const raw = f.elements.namedItem("l").value, y = ytParse(raw); MUSQ.link = raw.slice(0, 300);
    if(!y){ MUSQ.linkErr = "Ce n'est pas un lien YouTube. Copie l'adresse depuis YouTube (bouton Partager)."; return render(); }
    commit(); sdraft.mu = {v:y.v, t:y.t, n:""}; MUSQ.linkErr = ""; MUSQ.link = ""; render(); edMusPlay();
  }
}, true);
app.addEventListener("input", e => {
  const r = e.target.closest("[data-mut]"); if(!r || !sdraft || !sdraft.mu) return;
  sdraft.mu.t = Math.max(0, Math.min(43200, Math.floor(+r.value) || 0));
  const l = app.querySelector("[data-mutime]"); if(l) l.textContent = musClock(sdraft.mu.t);
});
app.addEventListener("change", e => {
  const r = e.target.closest("[data-mut]"); if(!r || !sdraft || !sdraft.mu) return;
  commit(); edMusPlay();            // lâcher la jauge : on entend aussitôt d'où ça démarre
});
const ED_TABS = [["th", "🎨", "Thèmes"], ["st", "⭐", "Stickers"], ["co", "🖌️", "Couleurs"], ["tx", "✏️", "Textes"], ["ph", "🖼️", "Photos"], ["am", "🎵", "Ambiance"]];
const edWide = () => matchMedia("(min-width:900px)").matches;
function sheetHtml(d, person, mine){
  if(d.s[d.sel]) return `<div class="edsheet" data-sheet>${toolsHtml(d)}</div>`;
  // Ordinateur : le tiroir est un panneau à droite, jamais vide (Thèmes par défaut)
  const tab = d.tab || (edWide() ? "th" : "");
  return `<div class="edsheet" data-sheet>${tab ? `<div class="edpanel" role="region" aria-label="Réglages" data-keep="edpanel-${tab}">${panelHtml(Object.assign({}, d, {tab}), person, mine)}</div>` : ""}
    <nav class="edtabs" aria-label="Personnaliser">${ED_TABS.map(([k, e, l]) => `<button type="button" data-tab="${k}" aria-expanded="${tab === k}"><b aria-hidden="true">${e}</b>${l}</button>`).join("")}</nav></div>`;
}
function styleView(){
  Object.keys(FONT_Q).forEach(loadFont);
  const d = sdraft, mine = d.id === home.me.id, person = edPerson(d);
  if(famView) return `<div class="edbar"><b class="grow">👀 Ce que verra ta famille</b><button type="button" class="btn" data-famview>Continuer</button></div>
  <p class="muted famnote">Pas encore enregistré.${d.ou ? ` <button type="button" class="link" data-replay>Revoir l'ouverture</button>` : ""}</p>
  <div inert>${canvasHtml(Object.assign({}, d, {sel:undefined}))}</div>`;
  if(d.exitAsk) return `<div class="edbar edask" role="alertdialog" aria-label="Quitter sans enregistrer ?"><b class="grow">Quitter sans enregistrer tes changements ?</b>
    <button type="button" class="btn ghost" data-sstay>Rester</button><button type="button" class="btn danger" data-sexit="force">Quitter</button></div>
  <div inert>${canvasHtml(Object.assign({}, d, {sel:undefined}))}</div>`;
  return `<div class="edbar"><button type="button" class="link" data-sexit style="white-space:nowrap">← Retour</button><span class="grow"></span>
    <button type="button" class="btn ghost ico" data-famview title="Ce que verra ta famille"><span aria-hidden="true">👀</span><small>Aperçu</small></button>
    <button type="button" class="btn ghost ico" data-undo${HIST.u.length ? "" : " disabled"}><span aria-hidden="true">↶</span><small>Annuler</small></button>
    <button type="button" class="btn ghost ico" data-redo${HIST.r.length ? "" : " disabled"}><span aria-hidden="true">↷</span><small>Rétablir</small></button>
    <button type="button" class="btn" data-savestyle>Enregistrer</button></div>
  ${errHtml()}${d.note ? `<p class="muted">${esc(d.note)}</p>` : ""}
  ${d.lost ? `<p class="muted">${d.lost > 1 ? d.lost + " stickers sont cachés" : "1 sticker est caché"} : ${d.lost > 1 ? "leur" : "son"} cadeau n'est plus sur la liste. <button type="button" class="link" data-unhide>Les remettre en haut</button></p>` : ""}
  <p class="muted">${mine ? "Voici ta liste comme la famille la verra." : "Voici la liste de " + esc(person.name) + " comme la famille la verra."} ${edWide() ? "Choisis à droite." : "Choisis en bas."} Touche un sticker pour le bouger.</p>
  ${feat("decore-moi") ? `<div class="row"><button type="button" class="btn small" data-dice>🎲 Décore pour moi !</button>${lastLook >= 0 ? `<span class="muted">Encore une fois pour une autre idée.</span>` : ""}</div>` : ""}
  <div data-preview>${canvasHtml(d)}</div>
  ${sheetHtml(d, person, mine)}`;
}

// Enregistre le style du brouillon, puis retourne sur la liste
function saveStyle(){
  if(!sdraft) return;
  const id = sdraft.id, style = toPayload(draftStyle(sdraft));
  return run(async()=>{ await api("noel_style_save", {p_member:id === home.me.id ? null : id, p_style:style}); HIST.u = []; HIST.r = []; location.hash = "liste/" + id; }, "Style enregistré ✓");
}
// Un nouveau sticker se pose au milieu de la partie de la liste qu'on voit (entre la barre du haut et le tiroir), dans la liste
function spotForNew(n, k){
  const c = app.querySelector("[data-canvas]"), bar = app.querySelector(".edbar"), sh = app.querySelector("[data-sheet]");
  const x = 30 + (n * 23) % 40;
  if(!c) return {x, y:18 + (n * 31) % 40};
  const r = c.getBoundingClientRect(), top = Math.max(r.top, bar ? bar.getBoundingClientRect().bottom : 0), bottom = Math.min(r.bottom, sh ? sh.getBoundingClientRect().top : innerHeight);
  const mid = bottom > top ? (top + bottom) / 2 : r.top + 60;
  // Accroché à l'élément le plus proche du milieu de ce qu'on voit (qui a encore de la place) ; sinon, comme avant, sur toute la liste
  const cx = r.left + r.width * x / 100, an = feat("accroches") ? ancAt(cx, mid, -1) : null;
  // Un endroit libre de l'accroche, jamais sur du texte (titre, petit mot, nom du cadeau, prix) ni sur un autre sticker :
  // on essaie les bords d'abord (coins de la photo sur une carte), puis le reste ; à défaut, un coin
  if(an){
    const R = an.r, half = k === "b" ? 60 : k === "r" || k === "w" ? 34 : 24, card = an.a[0] === "g";
    const words = [...an.el.querySelectorAll("h1,h2,h3,p,small,.price,.mood,.devise,.voeux,.chips li,.btn,.tagchip,.star,.dtitle,.ava")].map(e => e.getBoundingClientRect()).filter(r => r.width && r.height);
    const others = [...an.el.querySelectorAll(".sp")].map(e => e.getBoundingClientRect());
    const hit = (px, py) => [...words, ...others].some(r => px + half > r.left && px - half < r.right && py + half * .8 > r.top && py - half * .8 < r.bottom);
    const xs = (card ? [7, 93, 30, 70] : [93, 7, 75, 25]).map(v => R.left + R.width * v / 100), ys = [];
    for(let y = R.top + 14; y < R.bottom - 10; y += 20) ys.push(y);
    let at = null;
    for(const py of ys){ for(const px of xs) if(!hit(px, py)){ at = [px, py]; break; } if(at) break; }
    at = at || [R.left + R.width * (card ? 7 : 93) / 100, R.top + 14];
    return relTo(an, at[0], at[1], k);
  }
  return {x, y:Math.round(clampN((mid - r.top) / 6 + (n % 3 - 1) * 4, 2, yMax(r) - 2, 50))};
}
// Accroches de la liste dans l'éditeur (attribut data-anc de la page) : couverture, titres de section, haut de chaque carte
const ancEls = () => [...app.querySelectorAll("[data-canvas] [data-anc]")].filter(el => el.dataset.anc);
// L'accroche d'un point (l'élément le plus bas au-dessus de lui dans sa colonne, ancPick) qui a encore de la place ; skip = le sticker qu'on déplace
function ancAt(cx, cy, skip){
  const used = a => sdraft.s.filter((x, i) => i !== skip && x.a === a).length;
  return ancPick(ancEls().map(el => ({el, r:el.getBoundingClientRect(), a:el.dataset.anc})), cx, cy, a => used(a) < ancMax(a));
}
// Position dans l'accroche : x en % de sa largeur, y en points de 6 px depuis son haut, jusqu'au bas de la liste (ancPos de la page ;
// post-it : bloc dans le fil, seul x compte)
const relTo = (c, cx, cy, k) => { const pal = app.querySelector("[data-canvas]"); return ancPos(c, cx, cy, k, pal ? pal.getBoundingClientRect().bottom : c.r.bottom); };
// Après chaque dessin de l'éditeur (render de la page) : les stickers sans accroche (anciens, thème, « Décore pour moi », copie) sont accrochés
// à l'élément sur lequel ils tombent dans la mise en page de la liste (ordre du propriétaire : rien sur les réservations, règle 1) ;
// on compte aussi ceux dont l'élément n'existe plus (cadeau retiré ou reçu).
function edAfterPaint(){
  if(!sdraft || famView || drag || !feat("accroches")) return;   // accroches : nouveauté en test (mode bêta)
  const pal = app.querySelector("[data-canvas]"); if(!pal || !pal.querySelector("[data-anc]")) return;
  const R = pal.getBoundingClientRect(); if(!R.width) return;
  let moved = 0, left = 0;
  if(!sdraft.conv && sdraft.s.some(x => !x.a)){
    sdraft.conv = true;
    const old = sdraft.s.map((x, i) => [x, i]).filter(([x]) => !x.a).sort((p, q) => p[0].y - q[0].y);
    const pts = old.map(([x]) => [R.left + x.x / 100 * R.width, R.top + Math.min(x.y * 6, R.height - 16)]);
    old.forEach(([x, i], j) => { const c = ancAt(pts[j][0], pts[j][1], i); if(c){ Object.assign(x, relTo(c, pts[j][0], pts[j][1], x.k)); moved++; } else left++; });
    if(moved && !sdraft.quiet) sdraft.note = "Tes stickers sont maintenant accrochés au titre et aux cadeaux : ils restent à leur place chez tout le monde. Vérifie, puis touche « Enregistrer »."
      + (left ? ` ${left > 1 ? left + " stickers n'ont" : "1 sticker n'a"} pas trouvé de place : enlève-en un peu.` : "");
    sdraft.quiet = false;
  }
  const have = new Set(ancEls().map(el => el.dataset.anc)), lost = sdraft.s.filter(x => x.a && !have.has(x.a)).length;
  if(moved || lost !== (sdraft.lost || 0)){ sdraft.lost = lost; render(); }
}
// y le plus bas possible : le bas de la liste (même règle que .sp), sans dépasser la borne de la base
const yMax = r => Math.max(4, Math.min(STK_YMAX, Math.floor((r.height - 16) / 6)));
// Après un ajout : montrer le sticker choisi s'il est hors de vue
function showSel(){
  const el = app.querySelector(".sp.sel"); if(!el) return;
  const r = el.getBoundingClientRect(), sh = app.querySelector("[data-sheet]"), lim = sh ? sh.getBoundingClientRect().top : innerHeight;
  if(r.top < 70 || r.bottom > lim) el.scrollIntoView({block:"center", behavior:matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth"});
}

// Glisser un sticker sur la liste : x en % de la largeur, y en points de 6 px depuis le haut (même règle que .sp) ; l'écran est redessiné au lâcher.
// Près du haut ou du tiroir, la page défile toute seule pour descendre (ou remonter) le sticker.
let drag = null, dragScroll = 0;
function dragTo(cx, cy){
  const r = drag.box.getBoundingClientRect(), x = sdraft.s[sdraft.sel];
  if(!x || !r.width || !r.height) return;
  if(x.a) return dragAnc(x, cx, cy);
  x.x = Math.round(clampN((cx - r.left) / r.width * 100, 0, 100, 50)); x.y = Math.round(clampN((cy - r.top) / 6, 0, yMax(r), 50)); drag.moved = true;   // y : même règle que .sp
  // Aimant d'alignement : près du milieu de la liste, ou de la colonne / de la ligne d'un autre sticker, il s'y colle et une fine ligne guide apparaît
  const others = sdraft.s.filter((_, i) => i !== sdraft.sel), near = (vals, v) => vals.reduce((b, w) => Math.abs(w - v) < Math.abs(b - v) ? w : b, Infinity);
  const nx = near([50, ...others.map(o => o.x)], x.x), ny = near(others.map(o => o.y), x.y);
  const sx = Math.abs(nx - x.x) <= SNAP_X ? nx : null, sy = Math.abs(ny - x.y) <= SNAP_Y ? ny : null;
  if(sx != null) x.x = sx;
  if(sy != null) x.y = sy;
  if((sx != null && drag.sx == null) || (sy != null && drag.sy == null)) try{ navigator.vibrate && navigator.vibrate(6); }catch(e){}   // petit « clic » au doigt (Android)
  drag.sx = sx; drag.sy = sy;
  guide(drag.box, "v", sx); guide(drag.box, "h", sy);
  drag.el.style.setProperty("--x", x.x); drag.el.style.setProperty("--y", x.y);
}
// Sticker accroché : il suit le doigt (décalage visuel), l'accroche visée est entourée ; il s'y pose au lâcher (dragEnd).
// Partout sur la liste : sous une carte, il reste accroché à elle et déborde (les boutons restent devant).
function dragAnc(x, cx, cy){
  const px = drag.c0[0] + cx - drag.sx, py = drag.c0[1] + cy - drag.sy, c = ancAt(px, py, sdraft.sel);
  drag.moved = true;
  drag.el.style.translate = `${cx - drag.sx}px ${cy - drag.sy + scrollY - drag.scroll0}px`;
  if(drag.t && drag.t.c.el !== (c && c.el)){ drag.t.c.el.classList.remove("edanc"); guide(drag.t.c.el, "v", null); }
  if(!c){ drag.t = null; return; }
  const p = relTo(c, px, py, x.k);
  // Aimant : le milieu de l'élément, ou la colonne d'un autre sticker de la même accroche
  const others = sdraft.s.filter((o, i) => i !== sdraft.sel && o.a === c.a).map(o => o.x);
  const nx = [50, ...others].reduce((b, w) => Math.abs(w - p.x) < Math.abs(b - p.x) ? w : b, Infinity), sx = Math.abs(nx - p.x) <= SNAP_X ? nx : null;
  if(sx != null){ p.x = sx; if(!drag.t || drag.t.sx == null) try{ navigator.vibrate && navigator.vibrate(6); }catch(e){} }
  c.el.classList.add("edanc"); guide(c.el, "v", sx);
  drag.t = {c, p, sx};
}
// Aimant : 2,5 % de la largeur (une dizaine de pixels sur téléphone), 2 points de 6 px en hauteur
const SNAP_X = 2.5, SNAP_Y = 2;
// Ligne guide (verticale v à x %, horizontale h à y points) posée dans le cadre pendant le glisser ; v null = l'enlever
function guide(box, kind, v){
  let g = box.querySelector(":scope > .edguide." + kind);
  if(v == null){ if(g) g.remove(); return; }
  if(!g){ g = document.createElement("i"); g.className = "edguide " + kind; g.setAttribute("aria-hidden", "true"); box.append(g); }
  g.style.setProperty(kind === "v" ? "--x" : "--y", v);
}
function autoScroll(){
  if(!drag) return void (dragScroll = 0);
  const sh = app.querySelector("[data-sheet]"), bar = app.querySelector(".edbar"), low = (sh ? sh.getBoundingClientRect().top : innerHeight) - 50, high = (bar ? bar.getBoundingClientRect().bottom : 0) + 50;
  const v = drag.cy > low ? 10 : drag.cy < high ? -10 : 0;
  if(v){ scrollBy(0, v); dragTo(drag.cx, drag.cy); dragScroll = requestAnimationFrame(autoScroll); } else dragScroll = 0;
}
app.addEventListener("pointerdown", e=>{
  const el = e.target.closest("[data-sp]"); if(!el || !sdraft || e.button > 0) return;
  if(sdraft.s[+el.dataset.sp] && sdraft.s[+el.dataset.sp].lk) return;   // figé : le doigt fait défiler la page ; un simple toucher le choisit (clic)
  e.preventDefault();
  const r0 = el.getBoundingClientRect();
  sdraft.sel = +el.dataset.sp; drag = {el, box:el.closest(".pal"), before:snap(), moved:false, cx:e.clientX, cy:e.clientY, sx:e.clientX, sy:e.clientY, scroll0:scrollY, c0:[r0.left + r0.width / 2, r0.top + r0.height / 2]};
  app.querySelectorAll(".sp.sel").forEach(x => x.classList.remove("sel")); el.classList.add("sel");
  try{ el.setPointerCapture(e.pointerId); }catch(err){}
});
app.addEventListener("pointermove", e=>{
  if(!drag || !sdraft) return;
  drag.cx = e.clientX; drag.cy = e.clientY; dragTo(e.clientX, e.clientY);
  if(!dragScroll) autoScroll();
});
const dragEnd = () => { if(drag){ drag.box.querySelectorAll(".edguide").forEach(g => g.remove()); drag.box.querySelectorAll(".edanc").forEach(g => g.classList.remove("edanc"));
    const x = sdraft && sdraft.s[sdraft.sel]; if(x && x.a && drag.t) Object.assign(x, drag.t.p);
    if(drag.moved){ HIST.u.push(drag.before); HIST.r = []; } drag = null; cancelAnimationFrame(dragScroll); dragScroll = 0; render(); } };
app.addEventListener("pointerup", dragEnd); app.addEventListener("pointercancel", dragEnd);

// Boutons de l'éditeur, dont « copier l'apparence d'une autre liste » pendant l'édition
app.addEventListener("click", e=>{
  if(sdraft && e.target.closest && e.target.closest("[data-canvas] [data-sp]")) e.preventDefault();   // un sticker accroché dans la carte : ne pas ouvrir le magasin
  const lk = sdraft && e.target.closest && e.target.closest("[data-canvas] [data-sp]");
  if(lk && sdraft.s[+lk.dataset.sp] && sdraft.s[+lk.dataset.sp].lk){ sdraft.sel = +lk.dataset.sp; return render(); }
  if(sdraft && "unhide" in (e.target.closest("button") || {dataset:{}}).dataset){ commit(); const have = new Set(ancEls().map(el => el.dataset.anc));
    sdraft.s.forEach(x => { if(x.a && !have.has(x.a) && sdraft.s.filter(o => o.a === "cv").length < ancMax("cv")) Object.assign(x, {a:"cv", x:20 + Math.round(Math.random() * 60), y:4}); }); return render(); }
  // Toucher la liste ailleurs que sur un sticker : on lâche le sticker choisi
  if(sdraft && sdraft.sel >= 0 && e.target.closest && e.target.closest("[data-canvas]") && !e.target.closest("[data-sp]")){ sdraft.sel = -1; return render(); }
  const t = e.target.closest("button"); if(!t || t.disabled || !sdraft) return;
  const d = t.dataset;
  if("tab" in d){ sdraft.sel = -1; sdraft.tab = sdraft.tab === d.tab ? "" : d.tab; error = ""; return render(); }
  if("sdone" in d){ sdraft.sel = -1; return render(); }
  if("sexit" in d){
    const changed = JSON.stringify(toPayload(draftStyle(sdraft))) !== JSON.stringify(toPayload(cleanStyle(styles[sdraft.id])));
    if(changed && d.sexit !== "force"){ sdraft.exitAsk = true; return render(); }
    HIST.u = []; HIST.r = []; location.hash = "liste/" + sdraft.id; return;
  }
  if("sstay" in d){ sdraft.exitAsk = false; return render();
  }
  if("copy" in d){
    if(sdraft){ const base = cleanStyle(Object.fromEntries(STYLE_KEYS.map(k => [k, sdraft[k]]).concat([["cd", draftRaw(sdraft).cd]])));
      commit(); Object.assign(sdraft, {...base, ...copyVisual(+d.copy)}, {sel:-1, conv:false, quiet:true, note:"Style copié : touche « Enregistrer » pour le garder."}); return render(); }
  }
  if(sdraft && ("sc" in d || "sf" in d || "ss" in d || "sv" in d || "sa" in d || "sreset" in d || "opt" in d || "pickf" in d || "theme" in d || "dice" in d || "pack" in d || "addk" in d
      || "clr" in d || "undo" in d || "redo" in d || "savestyle" in d)){
    if("pack" in d){ sdraft.pack = +d.pack; return render(); }
    if("savestyle" in d) return saveStyle();
    if("undo" in d){ if(HIST.u.length){ HIST.r.push(snap()); restore(HIST.u.pop()); } return render(); }
    if("redo" in d){ if(HIST.r.length){ HIST.u.push(snap()); restore(HIST.r.pop()); } return render(); }
    commit();
    if("sc" in d){ sdraft.c = d.sc === "sapin" ? "" : d.sc; sdraft.k = ""; }
    if("sf" in d) sdraft.f = d.sf;
    if("opt" in d){ const i = d.opt.indexOf(":"), f = d.opt.slice(0, i), v = d.opt.slice(i + 1); if(["f", "p", "fm", "ds", "sp", "ou", "fr", "sd", "an", ...(feat("fond-photo") ? ["cp", "cs"] : [])].includes(f)) sdraft[f] = f === "sd" || f === "an" ? +v : v; }
    if("pickf" in d){ const i = d.pickf.indexOf(":"), f = d.pickf.slice(0, i), v = d.pickf.slice(i + 1); if(f === "sg" || f === "av") sdraft[f] = sdraft[f] === v ? "" : v; }
    if("clr" in d && ["k", "d", "cv", ...(feat("fond-photo") ? ["bg"] : [])].includes(d.clr)) sdraft[d.clr] = "";
    if("theme" in d && THEMES[d.theme]){ const t = JSON.parse(JSON.stringify(THEMES[d.theme])); Object.assign(sdraft, {c:"", k:"", d:"", sd:0, an:0}, t, {k:thK(t), sel:-1, conv:false, quiet:true}); }
    if("dice" in d) Object.assign(sdraft, {k:"", d:""}, randomLook(), {sel:-1, conv:false, quiet:true});
    if("ss" in d && sdraft.s.length < STK_MAX){   // posé sur la partie visible de la liste ; on le glisse ensuite
      const n = sdraft.s.length; sdraft.s.push({k:"e", e:d.ss, ...spotForNew(n, "e"), z:2, r:0, fl:0}); sdraft.sel = n;
      render(); return showSel();
    }
    if("sv" in d && SVGS[d.sv] && sdraft.s.length < STK_MAX){
      const n = sdraft.s.length; sdraft.s.push({k:"v", v:d.sv, ...spotForNew(n, "v"), z:2, r:0, fl:0}); sdraft.sel = n;
      render(); return showSel();
    }
    if("addk" in d && sdraft.s.length < STK_MAX){
      const n = sdraft.s.length, k = d.addk;
      if((k === "b" && sdraft.s.filter(x => x.k === "b").length >= STK_BULLE) || (k === "p" && sdraft.s.filter(x => x.k === "p").length >= STK_POSTIT)){ error = k === "b" ? "4 bulles au plus." : "3 post-it au plus."; return render(); }
      const o = {k, ...spotForNew(n, k), z:2, r:k === "r" || k === "w" ? -20 : 0, fl:0}; if(k === "b" || k === "p") o.t = ""; if(k !== "b") o.q = 0;
      sdraft.s.push(o); sdraft.sel = n; error = "";
      render(); return showSel();
    }
    if("sa" in d && sdraft.s[sdraft.sel]){
      const x = sdraft.s[sdraft.sel];
      if(d.sa === "del"){ sdraft.s.splice(sdraft.sel, 1); sdraft.sel = -1; }
      else if(d.sa === "small") x.z = Math.max(1, x.z - 1);
      else if(d.sa === "big") x.z = Math.min(3, x.z + 1);
      else if(d.sa === "turn") x.r = x.r >= 30 ? -30 : x.r + 15;
      else if(d.sa === "r0") x.r = 0;
      else if(d.sa === "flip") x.fl = x.fl ? 0 : 1;
      else if(d.sa === "col") x.q = ((x.q || 0) + 1) % 4;
      else if(d.sa === "lock") x.lk = x.lk ? 0 : 1;
    }
    if("sreset" in d){ const tab = sdraft.tab, keep = Object.fromEntries(FICHE_KEYS.map(k => [k, sdraft[k]])); sdraft = Object.assign(newDraft(sdraft.id, {...EMPTY_STYLE(), ...keep}), {tab}); }   // la fiche de l'accueil (profil) n'est pas touchée
    render();
    // Effet d'ouverture choisi (ou touché de nouveau) : on le joue tout de suite pour le voir
    if("opt" in d && /^ou:./.test(d.opt)) playOpening(d.opt.slice(3), draftStyle(sdraft));
    return;
  }
});

// Un champ du style prend le focus : on garde l'état d'avant pour « Annuler »
app.addEventListener("focusin", e=>{ if(sdraft && ("sk" in e.target.dataset || "stxt" in e.target.dataset)) commit(); });
function refreshPreview(){
  const el = app.querySelector("[data-preview]"); if(!el || !sdraft) return;
  el.innerHTML = canvasHtml(sdraft); lastHtml = ""; syncBg();
}
app.addEventListener("input", e=>{
  const t = e.target;
  if(sdraft && "sk" in t.dataset){          // champ du style : le brouillon et l'aperçu suivent, sans redessiner l'écran (le sélecteur de couleur doit rester ouvert)
    sdraft[t.name] = t.name === "k" || t.name === "d" ? t.value.toLowerCase() : t.value;
    return refreshPreview();
  }
  if(sdraft && "stkq" in t.dataset){        // recherche de stickers : seuls les résultats changent, le champ garde la main
    sdraft.q = t.value.slice(0, 40); const r = app.querySelector("[data-stkres]"); if(r) r.innerHTML = stkResHtml(sdraft); return;
  }
  if(sdraft && "stxt" in t.dataset && sdraft.s[sdraft.sel]){ sdraft.s[sdraft.sel].t = txt(t.value, sdraft.s[sdraft.sel].k === "b" ? STK_TXT_B : STK_TXT_P); return refreshPreview(); }   // vide permis pendant la saisie ; une bulle vide n'est pas enregistrée (toPayload)
});

app.addEventListener("change", e=>{
  const i = e.target;
  if(sdraft && ("cover" in i.dataset || "stkphoto" in i.dataset || "bgfile" in i.dataset) && i.files && i.files[0]){
    let file = i.files[0]; const cover = "cover" in i.dataset, back = "bgfile" in i.dataset; i.value = "";
    return coverUpload(file, back ? "bg" : cover ? "cv" : "st");
  }
});

// Photo de la bannière (cv), du fond (bg) ou d'un sticker (st) : recadrée d'abord (clé bêta « cadrage »), puis envoyée comme les autres photos
const COVER_RATIO = {f:4, m:3, "":2.2, h:1.5};
async function coverUpload(file, kind){
  if(feat("cadrage")){
    const o = kind === "bg" ? {title:"Photo de fond", ratios:[["Téléphone", 9 / 16]], max:1100}
      : kind === "cv" ? {title:"Photo de la bannière", ratios:[["Bannière", COVER_RATIO[feat("fond-photo") ? sdraft.cs || "" : ""] || 2.2]], max:1100}
      : {title:"Photo du sticker", ratios:[["Carré", 1]], max:600};
    file = await cropAsk(file, o); if(!file) return;
  }
  toast("J'envoie la photo…");
  return run(async()=>{
    const box = kind === "st" && !feat("cadrage") ? await centerBox(file) : null, big = kind === "st" ? 260 : kind === "bg" ? 1000 : 900, small = kind === "st" ? 200 : kind === "bg" ? 760 : 600;
    let b = await shrink(file, big, 0.8, box);
    if(b.length > 400000) b = await shrink(file, small, 0.65, box);
    const ph = await api("noel_photo_add", {p_data:b});
    commit();
    if(kind === "cv") sdraft.cv = ph.id;
    else if(kind === "bg") sdraft.bg = ph.id;
    else if(sdraft.s.length < STK_MAX){ sdraft.s.push({k:"i", i:ph.id, ...spotForNew(sdraft.s.length, "i"), z:2, r:0, fl:0}); sdraft.sel = sdraft.s.length - 1; }
  }, kind === "bg" ? "Photo de fond ajoutée ✓" : kind === "cv" ? "Photo de couverture ajoutée ✓" : "Photo ajoutée ✓").then(() => showSel());
}
// « ✂️ Recadrer » une bannière ou un fond déjà envoyé : on la reprend, on la recadre, la nouvelle remplace l'ancienne dans le brouillon
app.addEventListener("click", async e => {
  const b = e.target.closest("[data-recov]"); if(!b || !sdraft) return;
  const kind = b.dataset.recov, id = sdraft[kind]; if(!id) return;
  const blob = await photoBlob(location.origin + "/photo/" + id + ".jpg");
  if(!blob){ toast("Cette photo ne peut pas être recadrée ici."); return; }
  coverUpload(blob, kind);
});
