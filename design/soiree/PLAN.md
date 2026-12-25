# Soirée du 24 décembre 2026 : plan arrêté avec Dorian (19 décembre)

Famille TUC : ouverture des cadeaux le 24 à minuit. Groupe « Jura » : Wrapped très simple seulement.
10 joueurs (Dorian ANIME, hors classement), presque tous avec un téléphone ; binômes possibles (Bouba).
Écran télé (ordinateur) + téléphones (manettes) + téléphone de Dorian (télécommande).
Dorian peut SAUTER n'importe quel jeu ou manche à tout moment (manque de temps, ambiance).

## Déroulé
| Moment | Quoi |
|---|---|
| Arrivée | Missions secrètes ouvertes sur les téléphones |
| Apéro (~30 min) | Blind test, puis « 0,1 seconde » |
| Plat | Rien (missions en cours) |
| Après le plat (~25 min, points ×2) | « Tous pareil », « Qui dans la famille… ? » (points à ceux qui votent pareil, sautable) |
| Dessert (~23 h 30) | Carnet d'enquête fermé, révélations des missions, classement final, champion couronné |
| Minuit | Ouverture des cadeaux |
| Fin | Wrapped tranquille (~20 min) |

## Joueurs
- **Daphné ne joue pas** (choix de Dorian, 24 décembre) : ne pas la mettre dans `players` de `contenu.json`. Elle reste dans le Wrapped (statistiques et trophée), calculé sur le groupe et non sur les joueurs.

## Classement (individuel, en direct après chaque question)
- Bonne réponse : 10 points + bonus de vitesse ≤ 5. Après le plat : ×2.
- 🔥 Remontée : les 3 derniers gagnent +50 % sur les points de base (pas la vitesse). Simulation (6 000 soirées) :
  le plus faible ne gagne jamais (0 %), un bon joueur qui rate ses 12 premières questions finit sur le podium
  dans 31 % des cas (13 % sans bonus). REFUSÉS : joker ×2, hold-up du dernier.
- Missions : réussie +30 dès « C'est fait ! » (demande de Dorian, 24 décembre ; repris par « Je me suis trompé » ; les +15 et +8 restent aux révélations), personne ne l'a démasquée +15, carnet +8 par bonne réponse, plafonné à +40
  (sans plafond, un très bon enquêteur pouvait prendre +90 d'un coup et écraser les quiz).

## Missions secrètes (à la confiance)
- Une par personne, niveaux 🟢 / 🟡 / 🔴 ; lues en restant appuyé. Liste à écrire avec Dorian ; il choisit ou tire au hasard.
- « ✅ Accomplie » + petite phrase facultative. AUCUNE preuve, aucun vote (choix de Dorian : confiance).
- Carnet d'enquête (refait le 24 décembre) : un texte libre par personne, aucune mission affichée ; Dorian lit et touche « Trouvé ? ». Résultats inconnus avant les révélations.
- Chacun peut changer de mission 2 fois, sans jamais reprendre une ancienne. Missions en réserve : `contenu/missions-en-plus.json` (hors git).
- Jamais de mission sur les cadeaux (règle 1) ni qui pousse à boire de l'alcool. Bouba : une mission en portugais.

## Blind test (texte libre, extraits officiels Apple Music, PAS YouTube)
- Refait le 23 décembre à la demande de Dorian : une centaine de morceaux, **aucune proposition à l'écran**, chacun écrit librement le titre, l'artiste ou les deux
  (autant d'essais qu'on veut pendant 30 s, fautes tolérées). Titre 5 points, artiste 5, vitesse 5 au plus.
- Au moins une chanson de l'année de naissance de chacun, dans les 35 premiers ; les suivants servent à continuer tant qu'on veut. « Suivant » enchaîne, classement tous les 5 morceaux.
- Extraits de 30 s lus en direct chez Apple par la télé (Internet obligatoire), jamais téléchargés. Liste : `contenu/morceaux.txt` puis `node design/soiree/morceaux.mjs`.
- Ne jamais annoncer combien de chansons sont « d'anniversaire » ; bien les mêler aux neutres, pour que les
  dernières ne se trouvent pas par élimination.
- Après la révélation, la chanson continue jusqu'à « Suivante » de Dorian (on chante, on commente).
- Chanson d'une année de naissance : réponse (titre + artiste, SANS année), puis
  « 🎂 Quelqu'un est né l'année de sortie de cette chanson… Qui ? » (vote), puis la personne + l'année.
  L'année n'est jamais affichée avant. Deux personnes de la même année : deux bonnes réponses (« Ils sont deux ! »).
- 2 classiques portugais pour Bouba (Amália Rodrigues : « Uma Casa Portuguesa », « Canção do Mar »).
- Années de naissance : seulement dans le contenu, hors git (dépôt public).

## 0,1 seconde (refait le 23 décembre 2026, demande de Dorian : « comme les vrais jeux »)
- Six extraits de plus en plus longs du même morceau : 0,1 / 0,5 / 2 / 4 / 8 / 15 s (12, 10, 8, 6, 4, 2 points). L'extrait se répète tout seul pendant le palier.
- Une tentative par extrait, ou « Je passe ». Titre = les points de l'extrait ; bon artiste seul = la moitié, puis le titre complète avec la moitié de SON extrait ;
  +2 au premier de tous. Chacun continue jusqu'à trouver ; ceux qui ont trouvé attendent (« Chut »).
- Cases de couleur par joueur (✓ trouvé, ♪ bon artiste, ✕ raté, – passé), en direct sur la télé, en grille à la révélation ; jamais ce qui a été tapé.
- La télé enchaîne les paliers toute seule (tous ont répondu, ou temps fini) ; la télécommande garde « Plus long », « Révéler la chanson », « Pause », « Accepter ».
  Révélation dès que tous ont trouvé ou après 15 s ; le morceau suivant s'enchaîne, classement tous les 5.
- Le point de coupe est choisi par la télé (`tvAttack` : l'attaque la plus nette des 13 premières secondes de l'extrait), réglable par morceau (`offset`).
- Titres proposés en tapant : grand catalogue (`noel_soiree_catalogue` : les morceaux des deux jeux et des leurres).
- Morceaux : `contenu/morceaux-demi.txt` (hors git), `node design/soiree/morceaux.mjs demi`. Aucun titre du blind test. Une trentaine au plus dans la soirée.

## Le plus proche et Tous pareil (23 décembre 2026, demande de Dorian ; refusés : « C'est qui ce bébé ? », « Emojis »)
- **Le plus proche** : une question dont la réponse est un nombre, 35 s, chacun tape son nombre (modifiable jusqu'à la fin ; ce qui est écrit part tout seul). La télé range les réponses sur une
  ligne, le curseur avance et le nombre grimpe jusqu'à la vraie valeur. Points : 10, 7, 5, 3 pour les quatre plus proches (ex æquo : mêmes points), +5 si c'est pile.
- **Tous pareil** : « Un plat de Noël » ; 30 s, on écrit ce que les autres vont écrire. 2 points par personne du groupe (12 au plus), 0 si on est seul. Les réponses voisines sont réunies toutes seules
  (accents, pluriels, petites fautes, synonymes du contenu) ; Dorian peut « Réunir » deux groupes, en « Cacher » un ou tout refaire, les points suivent.
- Exception assumée à « aucun texte libre d'un membre sur la télé » : les réponses de « Tous pareil » s'affichent (le téléphone le dit avant).
- Questions : `node design/soiree/contenu/questions-jeux.mjs` (hors git) écrit `proche` (28) et `pareil` (20) dans `contenu.json`.

## Après le plat
- Stars : une star née le même jour que chaque membre (noms et indices, pas de photo de star). Il faut les dates.
- « Qui dans la famille… ? » : ~12 questions validées par Dorian, vote, barres animées. Depuis le 24 décembre au soir (demande de Dorian, migration `2027-02-08-noel-soiree-qdlf-points`) : 2 points par personne ayant voté pareil, soi compris (12 au plus), 0 si on est seul ; 137 questions de plus (`contenu/qdlf-en-plus.json`, hors git).
- Pictionary : **RETIRÉ** (choix de Dorian, 24 décembre 2026) : page, télé, programme et contenu ; la base ignore ce qu'il en resterait. Avec lui, le vote « plus beau dessin ».

## Wrapped (après les cadeaux)
On rembobine (chiffres, titres : couche-tard… ; usage du site depuis le 8 décembre seulement), les artistes,
le juke-box de la famille (chansons de naissance), les coulisses (APRÈS l'heure d'ouverture du groupe ; nombres,
jamais d'euros par personne), Lutins d'Or, carte perso sur le téléphone. Jura : version simple.

## Fichiers audio
Fournis par Dorian ; jamais téléchargés depuis YouTube (règle 6). Chargés dans la page télé depuis l'ordinateur
(choix du dossier, gardés dans ce navigateur), jamais envoyés sur le serveur ni dans git.

## Mode Soirée (le site change de peau, déclenché par Dorian)
Interrupteur dans la gestion, par groupe (TUC ; Jura non concerné), avec 4 phases que Dorian enchaîne quand il veut :
1. Teaser (hype, ex. le 24 au matin) : le site reste normal, mais l'accueil affiche « 🎉 Ce soir, la Soirée TUC »,
   un compte à rebours, la carte « 🔒 Ta mission arrive à l'heure de l'apéro », des indices sur les jeux.
   Notification facultative (« 🎉 Ce soir, gardez votre téléphone chargé ! ») si les clés de notification sont posées.
2. Soirée : pour le groupe, l'app devient UNIQUEMENT la soirée. Listes, cadeaux, J'offre et accueil disparaissent
   (rien sur les réservations à l'écran, règle 1 bien gardée). Nouvelle barre du bas : Jouer · Ma mission ·
   Carnet · Classement. Le téléphone suit la télé tout seul (question, vote, dessin, réactions, antenne).
3. Wrapped : après les cadeaux, la carte perso de chacun s'ouvre sur le téléphone.
4. Retour au site normal quand Dorian le décide.
Dorian peut prévisualiser chaque phase (« Voir le site comme… ») avant de l'ouvrir. Personne ne voit rien tant
qu'il n'a pas basculé (pas besoin de clé bêta : l'interrupteur en tient lieu).

## Écran d'antenne (la télé n'est jamais vide)
Entre deux jeux, la télé passe en « antenne » : des cartes qui tournent toutes les 15 s environ, sur un fond animé discret.
- Le programme de la soirée : épreuves faites (cochées), la prochaine, l'heure prévue de chacune (recalculée quand Dorian saute
  ou décale un jeu), « Encore 3 épreuves avant les cadeaux ».
- Compte à rebours : vers la prochaine épreuve (« Préparez vos téléphones » dans la dernière minute), et vers minuit.
- Surprises à venir : cartes verrouillées 🔒 (« Révélations à 23 h 30 », « Le Wrapped après les cadeaux »), avec des indices.
- Le classement en direct (podium et flammes 🔥), et « qui est connecté » (téléphones prêts).
- Missions : compteurs GLOBAUX seulement (« 6 missions accomplies », « 41 soupçons dans les carnets »), jamais qui.
- Mises en bouche du Wrapped : chiffres anodins de la saison (règle 1 : jamais de coulisses avant l'heure d'ouverture).
- Musique d'ambiance douce (fichiers de Dorian), coupée automatiquement quand un jeu démarre.
Dorian bascule antenne ↔ jeu depuis son téléphone ; l'antenne revient seule à la fin de chaque jeu.

## Révélations des missions (dessert, pilotées par Dorian, une par une)
1. La mission de X. 2. Réussie ou non, avec sa petite phrase. 3. Qui l'avait démasquée, ou « 🕵️ Personne ! +15 ».
Puis classement final ; podium avec un titre pour CHACUN (Meilleur enquêteur, Agent fantôme, Éclair du buzzer,
Picasso de la soirée…) pour que personne ne finisse « juste dernier » ; moment photo devant la télé.

## Télécommande de Dorian
- « 7/10 ont répondu » + prénoms des retardataires (sur son téléphone seulement, jamais sur la télé).
- Correction de score (+/- sur un joueur), valider une réponse à la main, remplacer discrètement la mission
  d'un joueur (écran vu par accident), sauter / décaler un jeu.
- Volume : Muet / Doux / Normal.

## Robustesse
- Écran « 🔊 Tester le son et démarrer la soirée » sur la télé avant l'arrivée des invités (déverrouille Web Audio).
- Téléphones : reconnexion silencieuse au réveil de l'onglet (visibilitychange), état gardé ; bandeau
  « 🎉 Rejoindre la soirée » en haut du site le 24, et petit QR code dans un coin de l'antenne.

## Petits plus
- Réactions en direct : 5 gros boutons emoji (👏 😂 🔥 😮 🎄) sur les téléphones pendant l'antenne, les révélations
  et le Wrapped ; ils flottent sur la télé (déjà esquissé dans design/wrapped/soiree.html).
- Mode « Repas » de l'antenne pendant le plat : plus sombre et lent (flocons, horloge, compte à rebours minuit,
  compteur discret des missions).
- « Qui dans la famille… ? » : résultats (anonymes) gardés et ressortis en clin d'œil dans les Lutins d'Or.

## Priorités (tout est sautable le soir même)
1. Moteur télé + téléphones, classement, blind test, missions et carnet, Wrapped de base.
2. Une demi-seconde, stars.
3. « Qui dans la famille… ? », carte perso.

## Encore à obtenir
- Les dates d'anniversaire (jour, mois) de chacun.
- Les fichiers audio, avec la liste finale des morceaux.
- La liste des missions.

## Titre chanté coupé dans le blind test (24 décembre 2026, demande de Dorian)
- `bips` = `[[début, fin], …]` (secondes de l'extrait) par morceau dans `contenu/blind.json` et `contenu/contenu.json` (secrets) : pendant l'écoute, la télé coupe le son et fait « bip » (0,75 s au plus,
  puis le silence), étiquette « Bip ! » sur le disque (`tvBipOn`, `tvBipOff` de `tv.js`), à chaque tour de la boucle ; à la révélation, la chanson revient entière. Les téléphones ne reçoivent jamais `bips`
  (contrôlé par `e2e-soiree.mjs`). `start` / `len` : seulement une partie de l'extrait, quand le titre revient sans arrêt.
- Moments trouvés par la reconnaissance vocale de macOS, sur ce Mac (extraits lus en mémoire, rien d'enregistré ni d'envoyé). `ear: true` = pas assez sûr, à vérifier à l'oreille :
  `http://localhost:8790/_ecoute` (banc `soiree-lan.mjs`, page `design/essai/ecoute.html`), qui corrige les deux fichiers et la partie en cours. `morceaux.mjs` garde ces réglages.

## Répondre vite (24 décembre 2026, demande de Dorian : « plus simple qu'un champ libre »)
- Blind test et 0,1 seconde : `soiSearch` / `soiSugHtml` (`soiree.js`). Deux lettres suffisent, un toucher envoie (plus de bouton « Envoyer ») ; fautes tolérées (`soiFind`, `soiNear`) ; au blind test, titres (« chanson ») et artistes (« artiste ») proposés À PART, jamais liés (demande de Dorian ; `pick` de `noel_soiree_answer`, migration `2027-02-02-noel-soiree-titres` : ce qui est touché est comparé exactement) ; au 0,1 seconde, « titre + artiste » ensemble ;
  « Envoyer « … » » pour ce qui n'est pas dans la liste. Rien n'est proposé avant d'avoir tapé. Catalogue (`noel_soiree_catalogue`) : morceaux des deux jeux et leurres, sans dire lesquels vont passer.
  Base : un morceau touché dans la liste (« Titre — Artiste ») est comparé EXACTEMENT au titre (« Belle » n'est pas « Bella »), un texte tapé garde la tolérance aux fautes. Blind test : 30 s pour tous, même si l'extrait est raccourci.
- Le plus proche : pavé de chiffres dans la page (`pad:`), le clavier du téléphone ne s'ouvre pas (`inputmode="none"`). Tout tient sans défiler, aussi sur 375 × 667.
- Tous pareil : réponses à toucher (`payload.choices` = le premier mot de chaque groupe, par ordre alphabétique ; les synonymes restent secrets), « Autre chose… » pour écrire la sienne. Un toucher envoie, on peut changer.

## Vieux téléphones et réseau qui coupe (24 décembre 2026, demande de Dorian : « que même sur les vieux téléphones ça ne bug absolument pas »)
- Code lisible dès ES2018 (iOS 12, Android de 2018) : ni `?.`, ni `??`, ni fonction récente sans remplacement (petit script en tête d'`index.html`). Contrôle : `node design/essai/vieux.mjs`.
- Styles de la soirée sans `:has`, `:is`, `clamp`, `dvh`, `cqw`, `aspect-ratio`, `inset` ; classe `nogap` (espaces entre blocs) et `lent` (aplats) posées par `soiOld`.
- Réseau : lecture abandonnée au bout de 7 s, une seule compte à la fois (`soiGen`), relue au retour de veille, chien de garde de 10 s. `soiSend` renvoie tout seul une réponse (6 essais).
  Bandeau « Pas de réseau, je réessaie tout seul… » hors de l'écran dessiné. L'écran n'est jamais redessiné sous un doigt posé (`soiDown`). Erreur d'affichage : redessin, puis rechargement.
- Simplicité : question ouverte = la question seule (ni score ni menu), et elle s'affiche quel que soit l'onglet ouvert ; mission lue d'un toucher (cachée après 12 s) ; pavé sans clavier du téléphone.
- Essais : `/_go?u=j1&to=/%23soiree&vieux=1` (vieux navigateur simulé), `/_panne?m=coupe|fige|perdu|lent|1sur3` (vide pour arrêter), `node design/essai/onze-telephones.mjs`.
  Vu aussi dans le moteur de Safari du Mac (WKWebView). Jamais essayé sur un vrai vieux téléphone.

## Télécommande et écrans d'attente (24 décembre)
- `#soiree` (administrateur), onglet Télé : en haut, ce que montre la télé et UN gros bouton qui dit la suite (`soiBig` dans `site/soiree.js`). Dessous : Jeux, Écrans d'attente, Grands moments ;
  un toucher y va. Si une question est en cours, il faut un second toucher (3 s). Autres onglets : Joueurs, Missions, Réglages.
- Écrans d'attente : Ça commence, Pause (avec ou sans durée), À table, Compte à rebours jusqu'à minuit, Programme, Classement, Au revoir, Écran noir (`tvWaitView` dans `site/tv.js`,
  `state.wait` dans `noel_soiree_control`). Une question coupée par une pause revient à la reprise. Le programme se coche tout seul (`noel_soiree_mark`).
- Essais : `supabase/tests/soiree-tele.sql` ; `design/essai/telecommande.js` joue une soirée entière en touchant les vrais boutons (mode d'emploi en tête du fichier).

## Mise en service sur le vrai site (24 décembre)
- Dorian : accueil (les 23 et 24 décembre) → « 🎮 Ma télécommande de la soirée », ou Profil → Gestion → « 🎮 La soirée ». Télé : `/tv.html` sur l'ordinateur branché, même compte.
- Une fois : télécommande → Réglages → Contenu, choisir le groupe puis `design/soiree/contenu/soiree-24.json` (hors git ; refait par `python3 design/soiree/contenu/pret.py`).
  Les missions sont données aussitôt. Une personne du fichier = « #numéro », identifiant ou prénom unique du groupe (`noel_soiree_who`). Mauvais groupe : refusé, rien n'est touché (`nobody`).
- Aucune annonce avant l'ouverture (choix de Dorian : « je veux pas leur dire qu'il y a jeu ce soir ») : la phase « Bientôt » est retirée de la page. « En cours » : chaque téléphone où le site est ouvert passe tout seul à la soirée (`soiLook` : 4 s au plus les 23, 24 et 25 décembre,
  15 s sinon, et aussitôt qu'on rallume l'écran) ; fenêtres fermées, brouillon enregistré, musique de liste coupée (`soiEnter`). « Éteinte » ou « Après » : retour aux listes.
- Un téléphone resté ouvert sur l'ancienne page (d'avant la mise en ligne) doit être rechargé une fois. Un téléphone où le site est fermé ne s'ouvre pas tout seul : aucun site ne le peut.
- Bandeau « En direct » et classements : pas de place affichée à 0 point (tout le monde était « 2 »).

## Les paroles (24 décembre 2026, demande de Dorian ; migration `2027-02-03-noel-soiree-paroles`, à appliquer après `2027-02-02-noel-soiree-titres`)
- Télé (`site/tv-p.js`) : la chanson joue, les phrases s'allument, la voix disparaît sur une phrase (cases vides, « À toi ! »), puis revient ; deux écoutes, 45 à 75 s. Réponse : la chanson repart de la phrase d'avant,
  avec la voix, et les mots se remplissent ; ensuite les joueurs (« 4 mots sur 7 », jamais ce qu'ils ont écrit).
- Voix enlevée en direct (`tvKaraoke` : gauche moins droite + graves), plus ou moins bien selon le morceau ; enregistrement presque mono (Piaf, Tino Rossi…) : musique étouffée à la place. Choix par chanson (`mode` : sans, etouffe, silence).
- Points (`noel_soiree_score_par`) : part des mots trouvés, dans l'ordre, sur 10 ; + 5 si toute la phrase y est ; petites fautes et apostrophes oubliées acceptées (`noel_soiree_hits`) ; mots en trop : la part baisse.
- La phrase à deviner n'est envoyée ni aux téléphones ni à la télé avant la réponse. Télécommande : elle s'affiche pour Dorian.
- Préparation : page `/_paroles` du banc (`design/essai/paroles.html`) → `contenu/paroles.json` → `pret.py` → `soiree-24.json`. Les paroles sont mises par Dorian, JAMAIS dans git ni écrites par l'IA (droit d'auteur) ;
  les essais utilisent un texte inventé. Sans chanson prête, le jeu n'est pas au programme.

## Classement censuré (25 décembre 2026, demande de Dorian ; migration `2027-02-12-noel-soiree-censure`)
- Télécommande → Télé : « 🤫 Censurer le classement » (`hide_board`, `state.hide`). Plus personne ne voit places ni scores, à la télé comme sur les téléphones
  (en-tête, onglet Classement, équipes, bandeau du bas) ; à la télé, des lignes sans nom échangent leurs places au hasard. Le podium montre tout.
- Caché dans la base (`noel_soiree_censor`, dans `noel_soiree_state`) : aucun vrai score n'est envoyé, joueurs dans un ordre fixe. La télécommande garde les vrais (Joueurs).
- Les points gagnés à une question restent affichés à la révélation. « Annuler » ne lève pas la censure. Essai : `supabase/tests/soiree-censure.sql`.
