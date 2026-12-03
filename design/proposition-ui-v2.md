# Proposition UI/UX mobile v2 (3 décembre 2026)

Statut : **proposition, rien n'est intégré au site**. À valider par Dorian écran par écran.

- Maquette interactive : https://claude.ai/artifact/5F6rMYvLH9gb5DSuAMXPDV
  (page « Écrans v2 » : 6 écrans ; page « Listes décorées » : 3 thèmes avant / après).
- Sources de la maquette : `design/maquette-v2/*.dc.html` (format Design de Claude, une page par écran de 390 px ; `canvas.json` = disposition).
  Les écrans « Avant… » n'affichent que des captures.
- Captures du site actuel (390 px, données simulées) : `design/captures/` (`polenord-*`, `galaxie-*`, `bonbon-*` ; `-1` = haut de la liste, `-2` = plus bas).
- Couleurs et polices : celles du site (vert sapin `#1d6b45`, crème `#f8f4ec`, rouge `#b4232f`, or ; Fraunces + Figtree ; thème sombre repris de `site/index.html`).

## 1. Constat (revue du site actuel à 390 px, clair, sombre, mode simple)

Ce qui marche : « Je l'offre » en un toucher avec « Annuler » dans le message ; ajout par un seul champ au départ ; **le mode simple, la meilleure
version du site** ; aucune zone à toucher sous 40 px ; aucun défilement horizontal.

Ce qui ne va pas : l'accumulation. Chaque nouveauté a ajouté un bandeau, un bouton ou une fenêtre ; le mode normal n'est plus « très simple ».

### Défauts constatés
1. **« J'offre », cadeau déjà reçu** (`offerView`, `site/index.html` vers la ligne 1880) : volet fermé « 0 cadeau » + « ⚠ Un cadeau a changé : à vérifier »
   (faux : il a été reçu) ; volet ouvert : « C'est acheté » et « Prix payé » encore proposés (`o.amount != null ? … : boughtBox(o) + paidBox(o)` n'exclut
   pas `gone(o)`) ; « X a indiqué l'avoir déjà reçu » en rouge `--err` alors que c'est une information.
2. **« Annuler »** sur un cadeau que j'offre (carte « C'est toi qui l'offres ») : ambigu ; ailleurs c'est « Je ne l'offre plus ».
3. **Forme « étiquette »** : le trou de l'étiquette ressemble à une case à cocher vide ; dans « Déjà pris » il chevauche la photo et le crayon ✏️.
4. **Stickers sur les boutons** (captures) : le robot de « Galaxie lointaine » sur « Je l'offre », un post-it qui cache « Je l'offre » et un autre
   qui cache le petit mot et le titre de l'occasion (liste « Bonbon » chargée), l'étoile qui cache la dernière lettre du titre.

### Trop chargé
- Accueil : bonjour, compte à rebours, grand bandeau d'occasion, filtres sur 2 lignes → 2 tuiles visibles à l'ouverture.
- Ma liste : 4 éléments avant le premier cadeau (Moi/Jules, Ajouter + Décorer, « Voir ce que voit ma famille », grand tri).
- Liste décorée avec stickers (`.pal.fixe`) : une carte ≈ un écran (boutons empilés, zone de 124 px), 10 cadeaux ≈ 4 écrans ; chez le propriétaire,
  ~70 px vides sous « Modifier ».
- « Depuis ta dernière visite » : une grande carte par élément, fenêtre plein écran qui défile.
- Formulaire d'ajout : ~2,5 écrans, grande zone photo vide, champ « Adresse de l'image » en double du bouton « Lien », « Enregistrer » tout en bas.
- Profil : ~4 écrans, réglages tantôt avec « Enregistrer », tantôt enregistrés au toucher.

### Détails
- Libellés de la barre du bas : 11,8 px, même en mode simple.
- Case « Pour l'occasion » cochée d'office : une idée de Noël part dans la crémaillère sans qu'on le voie.
- Tuile d'une personne sans idée : « Anniv. dans 5 j » passe avant « Pas encore d'idée ».
- Couleurs de fiche rouges qui se lisent comme une alerte.
- « Participer » : aucun mot sur ce que ça implique.
- Éditeur : « ← Ma liste » sur 2 lignes, « Encore une fois pour une autre idée » affiché avant le premier toucher, tiroir qui cache la moitié de la liste.
- Connexion : écran correct mais froid (aucune phrase d'accueil).

## 2. Écrans v2 (page « Écrans v2 » de la maquette)

| Écran | Changements |
|---|---|
| Accueil (`Main`) | Tout sur un écran : bonjour + compte à rebours ; occasion en une ligne fine cliquable ; filtres de groupe sur une ligne ; tuiles 3 colonnes, une seule info ; personne sans idée = tuile en pointillés « Pas encore d'idée » ; « ✓ » rond vert = j'offre déjà ; barre du bas à 13 px. |
| Depuis ta dernière visite (`Depuis`) | Volet qui monte du bas, une ligne de 60 px par élément (toute la ligne touchable), « OK, merci ! ». Règle 1 inchangée : compté par liste. |
| Liste d'un autre (`Liste`) | Cartes compactes (vignette 76 px, « Je l'offre » + « À plusieurs » côte à côte) ; en-tête « 10 idées · 6 encore libres » ; pris par moi : bandeau vert + « Voir dans J'offre » / « Je ne l'offre plus » ; à plusieurs : barre « 30 € réunis sur 120 € » ; « Déjà pris · 3 » replié. |
| Ma liste (`MaListe`) | Choix Ma liste / Jules en interrupteur ; un gros « Ajouter une idée » ; « Décorer » et « Comme ma famille » en petits boutons ; grand tri en une ligne ; cartes avec crayon à droite (plus de zone vide). |
| Ajouter (`Ajouter`) | Un écran : photo en vignette (Galerie, Coller), Nom, Prix, « Pour quand ? » (Noël / Crémaillère, choix visible), 3 cases (très envie, plusieurs, seconde main), précisions repliées, « Enregistrer » collé en bas. Barre du bas cachée. |
| J'offre (`Offre`) | Total + barre de progression des achats ; « À commander bientôt » en haut ; volets par personne ; cadeau reçu : info dorée, ni « Acheté » ni « Prix payé », bouton « Le retirer de ma liste », en-tête « 1 cadeau déjà reçu ». |

Choix pris sans Dorian (à confirmer) : « Participer » renommé « À plusieurs » (comme dans la maquette validée le 2 décembre) ; Noël choisi par défaut
dans « Pour quand ? » ; mode simple sans écran à part (il marche déjà).

## 3. Listes décorées (page « Listes décorées » de la maquette)

Trois thèmes réels de `THEMES` (`site/editeur.js`), avant / après :
- **Pôle Nord** (`rouge`, `flocons`, `manuscrite`, `etiquette`, `guirlande`, stickers dessinés polenord, houx, kraft, étoile) ;
- **Galaxie lointaine** (`bleu`, `espace`, `galactique`, `carre`, `sabre`, 5 emoji) ;
- **Bonbon très chargée** (`rose`, `coeurs`, `ronde`, `polaroid`, petit mot, 12 stickers dont 2 post-its, 1 bulle, 1 ruban).

Principes :
- Le décor couvre toute la page (fond), plus une boîte dans la page.
- L'en-tête devient une « couverture » : titre dans la police du thème, avatar, compte « encore libres », petit mot, stickers.
- Cartes au format compact v2, habillées par le thème : forme (étiquette = coins coupés + œillet ; polaroïd = cadre blanc penché autour de la photo ;
  carré), police du thème pour les noms et les prix, couleur du thème pour « Je l'offre ». Texte des boutons toujours dans la police normale.
- Séparateurs du thème sous chaque titre de section.

### La règle qui change tout : stickers accrochés
Aujourd'hui un sticker a une position `x` (%) / `y` (points de 6 px) sur la liste ; pour qu'il tombe au même endroit chez tous, la mise en page des
listes avec stickers est figée (`.pal.fixe` : colonne de 420 px, boutons empilés, zone de 124 px).

Proposition : chaque sticker est **accroché à un élément** :
- la couverture (zone libre de hauteur fixe) ;
- un intercalaire (titre de section) ;
- le coin haut d'une carte (identifiée par l'id du cadeau) ;
- l'espace entre deux cartes.
Position relative à cet élément → même endroit chez tout le monde, sur téléphone comme sur ordinateur, sans figer la mise en page.
**Interdit : la zone des boutons.** Les post-its deviennent des blocs dans le fil de la liste (scotchés, penchés), ils ne recouvrent plus rien.

### Conséquences techniques (à chiffrer)
- Nouvelle forme d'un sticker (ex. `a` = ancre : `"cv"`, `"sec:<n>"`, `"g:<id>"`, `"gap:<id>"`), `noel_style_clean` à étendre → **migration avant la
  page**, listes en double à garder (`style-parity.test.mjs`).
- Conversion des stickers existants : rattacher chaque `x`/`y` à l'élément le plus proche (côté page à la lecture, ou migration de style ; sans perte).
- Éditeur (`site/editeur.js`) : glisser = choisir l'ancre la plus proche + position relative ; l'aimant existant peut servir.
- Ce qui dépend de qui regarde reste hors du cadre décoré (règle actuelle) ; l'ordre des cadeaux diffère toujours chez le propriétaire (règle 1),
  ce qui est sans effet puisque les stickers suivent les cartes.
- Un sticker accroché à un cadeau retiré : le garder sur l'intercalaire précédent.

## 4. Décisions du 3 décembre
- Règle 7 supprimée : les thèmes peuvent citer marques, films et personnages (usage privé).
- Proposition v2 jugée « bien » par Dorian ; demande d'une revue critique par une autre IA avant intégration (`design/prompt-revue-ui.md`).

## 5. Retour de la revue critique (autre IA, 3 décembre, avec `design/prompt-revue-ui.md`)

Vérifié dans le code : ses constats techniques sont exacts (`label{display:flex}` l. 88 annule `hidden` sur `[data-linkbox]` ; texte
« Bulle : 24 caractères. Post-it : 40 » faux dans `editeur.js` l. 135 ; `|| sdraft.s[…].t` l. 336 empêche de vider un texte ; `.toast button`
40 px, `.seg button` 42 px, `.admedit` 40 px, `.wn-dots button` 24 px ; `.pal.styled h1` écrase `h1.dname`).

### Retenu (corrige la proposition)
- **Accueil en 2 colonnes compactes**, pas 3 (la grille en 2 colonnes est l'état validé dans `CLAUDE.md`) : tuiles `min-height` ~112 px, avatar
  50 px, 4 tuiles visibles à l'ouverture. Filtres de groupe sur une ligne qui défile (`overflow-x: auto`), 44 px de haut.
- Badge « Noël dans N jours » : garder `#c93443` en sombre (le rose `#ff8c9b` donne 2,2:1 avec du blanc).
- Ajouter : choix de liste (Moi / Jules) en interrupteur de 44 px, seulement si on gère une liste ; garder la capture d'écran de secours et « Lien »
  pour la photo ; « Pour quand ? » : Noël par défaut en saison, l'occasion seulement si elle est à moins de 45 jours (hors saison).
- J'offre : le volet ouvert garde « Prix payé », « Voir le produit » et « Je ne l'offre plus » ; on accepte de défiler.
- « ✓ N » de la tuile toujours vert sapin, quelle que soit la couleur de la fiche. Tuile d'une personne sans idée : « Pas encore d'idée » d'abord.
- Ma liste : « Modifier » écrit (petit bouton) plutôt qu'un crayon seul ; onglet « Mes listes » quand on gère une autre liste.
- Toutes les zones à toucher ≥ 44 px (« Annuler » du message, crayon admin, `.seg`, points de « Quoi de neuf ? », boutons de « Depuis »).
  Barre du bas 13 px (13,5 en mode simple). Bordures des champs ≥ 3:1. `inert` sur la page derrière une fenêtre. Restes de
  `prefers-reduced-motion` (défilement doux de l'éditeur, enveloppe, interrupteurs). Mode simple : pas de confettis.
- Stickers accrochés : **pas d'ancre `gap:<id>`** (l'espace bouge quand un cadeau passe dans « Déjà pris ») ; ancres `cv`, `sec:<n>`, `g:<id>` ;
  post-its = blocs dans le fil, en tête de liste ou de section. Limites : 4 sur la couverture, 2 par intercalaire, 2 par carte. Cible disparue
  (cadeau retiré, reçu) : sticker **masqué**, pas déplacé (il revient si le cadeau est restauré), signalé dans l'éditeur. Conversion des anciens
  `x`/`y` calculée sur l'ordre du propriétaire, jamais d'après les réservations (règle 1). Sur ordinateur, débordement des stickers de carte ≤ 8 px.
  L'éditeur doit montrer l'ancre pendant le glisser et refuser la zone des boutons.
- « N encore libres » : seulement sur la liste des AUTRES, jamais sur la sienne (règle 1).
- Polices décoratives : titre et intertitres toujours ; noms et prix des cadeaux en police normale pour `pixel`, `bd`, `western`, `magique`.
- Éditeur : « ← Retour » sur une ligne, tiroir ≤ 34 % de l'écran et replié à la pose d'un sticker, « Encore une fois… » après le premier toucher.
- Rendre trouvables « Je l'ai déjà reçu » (en haut de `#modifier/<id>`) et « Section » (hors du repli « Décor du cadeau »).
- Textes : « Annuler » → « Je ne l'offre plus » ; volet de J'offre « 1 cadeau déjà reçu » / « 1 cadeau retiré » / « 1 cadeau modifié » ;
  sur un cadeau reçu « Retirer de ma liste » ; profil « Fond » → « Couleurs du site » ; phrase d'accueil sur l'écran « Ton prénom ».

### À trancher par Dorian (la revue va contre un choix déjà fait)
- Interrupteur « 🧪 Bêta-testeur » visible de tous dans le profil (choix actuel) ou réglé par l'administrateur seul (revue).
- Effets du créateur vus par la famille (tuile légendaire, entrée, étincelles, badge ✦ répété) : la revue les juge contraires au « festif mais
  discret ». Demande expresse de Dorian : à garder tels quels, adoucir, ou réserver à sa propre vue ?
- « Participer » → « À plusieurs » (revue et maquette d'accord) ou « Offrir à plusieurs ».
- « + Ajouter un cadeau pour X » et crayons ✏️ de l'administrateur sur les listes des autres : tels quels, ou derrière un petit « Mode gestion ».

### Découpage proposé
1. **Corrections sûres** (petit, sans migration) : J'offre « déjà reçu », `[hidden]`, textes faux ou ambigus, zones à toucher, barre du bas,
   ✓ vert, tuile sans idée, bugs de l'éditeur (textes 24/40, champ impossible à vider), `inert`, animations restantes.
2. **Écrans v2 sans base** : accueil compact 2 colonnes, « Depuis » en volet, cartes compactes (listes sans stickers), Ajouter sur un écran,
   J'offre, Ma liste.
3. **Stickers accrochés** (gros, migration de `noel_style_clean` avant la page) : supprime `.pal.fixe`, puis cartes compactes partout.

## 6. Questions ouvertes
- Garder « Participer » ou passer à « À plusieurs » ?
- « Pour quand ? » : Noël par défaut, ou l'occasion quand elle est proche ?
- Faut-il garder l'ancien rendu figé pour les listes déjà décorées pendant une transition ?
- Ordinateur (≥ 900 px) : la maquette ne couvre que le téléphone.
