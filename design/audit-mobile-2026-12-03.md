# Audit téléphone (390 px), 3 décembre 2026

Page `be59a28`, réponses `noel_*` simulées (banc d'essai : `/private/tmp/claude-501/s/636131660681/scratchpad/audit/serve.mjs`).
Listes essayées : Dorian (Pirates, stickers accrochés), Maman (Pôle Nord, anciens stickers, enveloppe), Léa (Galaxie, carte à gratter),
Tonton Marc (Néon, dégradé libre, polaroïd « grandes photos », post-its, bulle, ruban, photo, 22 idées), Jules (Bonbon, couverture, paquet,
profil enfant géré), Mamie (Pixels, liste vide), Papi (sans déco), Marie-Bernadette (jaune clair, Été, rideaux), Hugo (Sorciers, neige).
Thème sombre, clair, texte agrandi, mode simple ; administrateur, puis Léa sans et avec mode bêta.

## État (3 décembre, même jour)
Les 40 points sont traités dans `site/index.html` et `site/editeur.js`. Vérifiés à 390 px sur le même banc d'essai, en clair, en sombre et en mode
simple : 1, 2, 3, 4, 5, 6, 8, 10, 13, 16, 22, 23, 28 et 37. Les autres ont été corrigés sans capture d'écran. Ces points restent **partiels** :
- 2 : le texte passe devant les stickers, mais un sticker posé exprès sur un nom reste dessous.
- 5 : avec « Grandes photos », une carte fait encore environ 350 px (7 200 px pour 22 idées au lieu de 8 000).
- 21 : l'occasion déjà ouverte vient de `noel_admin_views` (`open`) ; c'est sans doute un défaut du banc d'essai.
- 23 : le clavier ouvert n'a pas été essayé.

## Graves (gênent la lecture ou l'usage)
1. **Fond de page qui reste noir.** D'une liste à fond sombre (Espace, Néon) vers une liste claire (Maman), `#pagebg` garde `rgb(5,6,15)`.
   En thème clair, le titre rouge foncé et « 8 encore libres » vert foncé deviennent presque illisibles sur du noir. Un rechargement corrige.
   Cause : `syncBg()` lit `--bg` de la nouvelle liste alors que `data-palnight` de l'ancienne est encore sur `<html>` (il est retiré après).
2. **Des stickers cachent du texte.**
   - Une bulle accrochée à une carte (`g7`) recouvre tout le nom « Montre connectée ». Tout le monde le voit, le mode bêta n'y change rien.
   - Sur Marie-Bernadette, la couronne et le soleil (couverture, x en %) cachent « La liste de Marie-Bernadette ». La place du titre dépend de la
     longueur du prénom, de la police et du texte agrandi.
   - Les anciens stickers accrochés automatiquement (`legView`) tombent n'importe où : le ruban de Maman barre « Joyeux Noël à toute la famille »,
     l'étoile couvre le coin de « Je l'offre », l'éclair d'Hugo coupe le nom d'un cadeau, la photo de Tonton Marc couvre un nom.
   - Sur la liste vide de Mamie, les 4 stickers s'entassent sur l'en-tête : la brique et le diamant couvrent sa photo.
   - Un nouveau sticker de l'éditeur (`spotForNew`) se pose au milieu du titre.
3. **Le gestionnaire doit déballer la liste qu'il gère.** Sur Jules, Dorian (qui gère sa liste) a le paquet à ouvrir, une fois par 24 h.
   Dans `listView`, la condition teste `!mine` mais pas `!manage`. Sous le paquet, « Moi / Jules » et « Ajouter un cadeau pour Jules » sont cachés.
4. **Prix illisible sur les cartes polaroïd.** Avec la police Pixel, le prix est jaune pâle sur une carte crème, avec très peu de contraste.
   Le nom du cadeau est en Pixel à 12,5 px.
5. **Les cartes deviennent immenses.**
   - Les noms longs ne sont jamais coupés : 7 lignes en Far West, 8 en Magique (tout en majuscules).
   - « Autre info » s'affiche en entier.
   - En « Grandes photos », une carte fait environ 330 px : 22 idées donnent 8 000 px. « Ma liste » avec 12 idées fait 4 500 px.
6. **« Ma liste » ne montre aucun cadeau au premier écran.** Au-dessus, il y a : Quelle liste ?, Ajouter, Décorer / Comme ma famille, Grand tri,
   titre, humeur, petit mot et titre de l'occasion. Le premier cadeau commence vers 780 px sur un écran de 844 px.
7. **On voit mal quel choix est actif dans les boutons segmentés** (Moi / Jules, Noël / Crémaillère, Auto / Clair / Sombre, fiche Moi / Jules).
   Seul le fond change, un peu plus clair ou plus foncé, sans ✓ ni couleur.
8. **« Modifier » a deux boutons d'enregistrement.** « Section » et « Décor du cadeau » sont SOUS « Enregistrer », dans un autre bloc, avec un
   second bouton « Enregistrer le décor ». On règle la section après avoir enregistré, ou on ne sait pas quel bouton garde quoi.

## Moyens
9. Les effets d'ouverture continuent sur l'écran suivant : la neige d'Hugo tombe encore sur « J'offre ».
10. Avec « stickers derrière » (`sd`), la bulle et les post-its passent sous la photo polaroïd : la bulle est illisible (on ne voit qu'un « r »).
11. Grand tri : « 1 idée a plus d'un an : tu les veux toujours ? » doit devenir « tu la veux toujours ? ».
12. « 0 € » est affiché (Chocolats) au lieu de ne rien afficher.
13. Sur la liste d'un autre, l'administrateur voit « Corbeille (1) / Remettre dans la liste » sans « Mode gestion ». Les autres outils de gestion
    sont pourtant derrière ce mode.
14. Bas de la liste d'un autre : 4 à 5 blocs sans lien s'empilent (Déjà pris, Bravo, Mode gestion, Prendre le même style, Corbeille).
15. « Bravo pour la déco » est proposé sur une liste vide (Mamie).
16. Les intertitres ont deux emojis : celui du séparateur et celui de l'occasion (« 🌊 🏡 Crémaillère », « 🎄 💍 Mariage… »).
17. « Humeur » s'affiche en pastille « 💬 😄 » sans texte, qu'on ne comprend pas.
18. « Précisions (taille, couleur…) » (Ajouter) et « Choisir son identifiant » (Ajouter une personne) n'ont pas l'air de boutons : aucun
    chevron ni « + ».
19. Le bouton retour change de nom sur l'écran Ajouter : « ← Accueil », puis « ← Ma liste » après « Continuer ».
20. « Pour quand ? » : Noël est choisi par défaut alors que la crémaillère est dans 17 jours (avant Noël).
21. Fiche d'une personne (gestion) :
    - « Supprimer ce compte » est un lien vert (couleur des actions) au lieu de `--err`.
    - Le champ date de l'occasion est natif et clair au milieu du thème sombre.
    - L'intertitre « Liste de Noël » ne colle plus aux listes ouvertes toute l'année.
    - L'occasion déjà ouverte n'apparaît pas dans le formulaire (à vérifier avec les vraies données).
22. Sur `#livre`, l'onglet « Listes » est allumé au lieu de « Mes listes ».
23. Éditeur :
    - Les thèmes n'ont pas d'aperçu (nom et emoji seulement).
    - Le tiroir couvre la moitié de l'écran : après un choix, on ne voit que le titre.
    - Annuler / Rétablir (↰ ↱) et 👀 n'ont pas de texte.
    - « Quitter sans enregistrer ? » est un `confirm()` natif, le seul du site.
    - Clavier ouvert + tiroir : sans doute plus rien de la liste visible (non essayé).
24. Tuile de Maman : une occasion lointaine (mariage le 12 juin 2027) prend 3 lignes et passe avant « N idées restantes ».
25. Plein écran : la guirlande et les sapins de Noël se posent sur les fonds Espace, Néon et Été.
26. En sombre, le fond Été est olive et terne. Les fonds Océan et Pixels sont très chargés derrière les boutons du haut.
27. Mode simple :
    - La tuile d'anniversaire garde ses confettis derrière le texte.
    - Les intertitres et le titre d'occasion sont en petites capitales de 11 px.
    - « Voir le produit ↗ » ET « 🔗 Voir l'article » sont sur la même carte (doublon).
28. La fenêtre de bienvenue ne se ferme pas, n'a pas de « Passer », et reste par-dessus quand l'écran change derrière.
29. Pendant le chargement, les photos polaroïd sont de grands carrés blancs vides.

## Petits
30. Textes trop petits :
    - « (créateur du site) » dans « Pris par » : 10 px.
    - Badge « CRÉATEUR DU SITE » : 10,2 px.
    - Pastille « 2 à acheter » de la barre du bas : 11,5 px.
31. Dans l'aperçu de la fiche (profil), le titre du créateur est coupé (« CRÉATEUR DU SITE … »).
32. Profil : deux façons d'enregistrer. Le prénom et les anniversaires ont un bouton « Enregistrer », la fiche et les réglages s'enregistrent
    au toucher.
33. Fiche de l'accueil : on ne comprend pas la première pastille de couleur (🎨).
34. Modifier : avec « Précisions » ouvert, les intitulés collent au champ du dessus. « Décor du cadeau(facultatif) » n'a pas d'espace.
35. « C'est son anniversaire aujourd'hui ! » : le « ! » est seul sur sa ligne. « 1 sur 2 » / « acheté » sont coupés de la même façon dans J'offre.
36. « Depuis ta dernière visite » : « La liste de Jules » à côté de « Léa », « Papi ».
37. Gestion : « cachée à 1 » ne dit pas à qui.
38. Salle des machines : « Un petit message pour les relancer ? » sans bouton.
39. Le 📼 dans le coin de la tuile se voit à peine sur fond sombre.
40. « Corbeille (1) » n'a pas d'emoji, « 🎁 Déjà reçus (3) » en a un.

## Non couvert
- Vrai téléphone (Safari iOS, doigt, clavier virtuel) : essai fait avec l'émulation 390 px du navigateur intégré.
- Données simulées : certaines formes de réponse peuvent différer de la vraie base (vœux et bravos vus par un gestionnaire, occasion dans `noel_admin_views`).
