# Prompt : revue critique UI/UX du site « Listes de Noël » et de la proposition v2

Copie tout ce qui suit (à partir de « Tu es… ») dans une nouvelle conversation avec une IA qui a accès à ce dépôt (Claude Code par exemple),
idéalement avec un navigateur pour ouvrir le site d'essai et la maquette.

---

Tu es designer produit senior, spécialiste des interfaces mobiles pour un public peu à l'aise avec le numérique (personnes âgées, enfants,
familles). Tu fais une **revue critique, honnête et argumentée**. Pas de compliments de politesse : ce qui marche se dit en une ligne, ce qui ne
marche pas se démontre.

## Le produit
Un site d'une seule page pour les listes de cadeaux d'UNE famille (une quinzaine de personnes, de 8 à 85 ans), surtout utilisé sur téléphone,
en français. Chacun fait sa liste d'idées ; les autres choisissent en secret ce qu'ils offrent. Les listes restent ouvertes toute l'année
(anniversaires, occasions). Chacun peut décorer sa liste (thèmes, fonds, polices, stickers, post-its). Usage 100 % privé.

Demande constante du propriétaire (Dorian) : **TRÈS simple**, pour créer sa liste comme pour choisir sur celles des autres ; **festif mais
discret** (une version chargée a déjà été refusée « trop »). Personnalisation de sa liste possible « à fond » pour qui veut.

## À lire d'abord (dans le dépôt)
1. `CLAUDE.md` : l'état complet du site et les règles. Retiens surtout la **règle 1 (la surprise)** : sur sa propre liste, rien ne doit laisser
   deviner ce qui a été pris, ni champ, ni compteur, ni ordre, ni réponse différente. Toute proposition qui l'enfreint est irrecevable.
2. `design/proposition-ui-v2.md` : la revue déjà faite et la proposition v2 (écrans, listes décorées, « stickers accrochés »).
3. Les choix déjà tranchés par Dorian (ne les repropose pas, ou alors explique précisément pourquoi il faudrait les rouvrir) :
   - REFUSÉS : accueil en tableau de bord (résumés « Ma liste » / « J'offre ») ; fiche cadeau intermédiaire (toucher une carte ouvre la page du
     produit) ; nouvelles couleurs ; filtre par prix ; profil « tailles et goûts » ; idée cachée ; recherche ou suivi de prix ; « Décorer » dans
     le profil.
   - VALIDÉS : accueil en grandes tuiles des listes des autres ; cartes compactes ; « Déjà pris » en bas ; profil en lignes groupées ; mode simple.

## À regarder
- **Le site actuel**, avec des données simulées (aucune vraie base) : `node design/essai/serve.mjs` puis http://localhost:8801. Pour entrer sans
  compte, dans la console du navigateur : `localStorage.setItem("session","essai"); location.reload()`. Les données simulées font apparaître
  « Depuis ta dernière visite » à chaque rechargement : ce n'est pas un défaut du site.
  Écrans : `#` (accueil), `#liste/2` (liste décorée d'un autre), `#liste/1` (sa liste), `#ajouter`, `#offre`, `#profil`, `#style` (éditeur de décor),
  `#aide`, `#idee`. Le mode simple se voit en ajoutant, dans la console, `sessionStorage.setItem("as","simple")` puis en rechargeant.
- **Les captures** du site actuel sur trois listes décorées : `design/captures/` (`polenord`, `galaxie`, `bonbon` ; `-1` haut, `-2` plus bas).
- **La maquette v2** : https://claude.ai/artifact/5F6rMYvLH9gb5DSuAMXPDV (si tu ne peux pas l'ouvrir, lis les sources
  `design/maquette-v2/*.dc.html` : HTML avec styles en ligne, un fichier par écran de 390 × 844 px ; `canvas.json` donne les titres).
- Le code de la page si besoin : `site/index.html` (tout le site), `site/editeur.js` (éditeur de décor).

Teste en **390 px de large**, en **clair et en sombre**, en **mode simple**, et au moins une **liste très décorée**. Mets-toi successivement dans
la peau de : Mamie (78 ans, petit téléphone Android, gros doigts, lit mal) ; Léa (14 ans, veut une liste qui en jette) ; Papa (pressé, offre
6 cadeaux, veut savoir ce qu'il reste à acheter) ; Dorian (administrateur).

## Ce que je veux
1. **Verdict en 5 lignes** : le site actuel, puis la proposition v2. La v2 est-elle vraiment meilleure ? Où est-elle pire ?
2. **Parcours essentiels**, notés de 1 à 5 avec le nombre de touchers et les hésitations probables, actuel puis v2 :
   (a) première connexion ; (b) ajouter une idée à partir d'un lien ; (c) choisir un cadeau sur la liste de quelqu'un ; (d) offrir à plusieurs ;
   (e) savoir ce qu'il reste à acheter ; (f) décorer sa liste ; (g) cadeau déjà reçu ; (h) retrouver une liste quand on a 15 personnes.
3. **Problèmes**, classés par gravité (bloquant / gênant / détail). Pour chacun : écran, ce qui se passe, pour qui c'est un problème, preuve
   (capture, mesure, ligne de code, élément de la maquette), proposition de correction concrète.
4. **Listes décorées** : la proposition « stickers accrochés à un élément » tient-elle ? Cas limites (cadeau retiré, liste vide, 12 stickers et
   2 cadeaux, très longue liste, ordinateur large, propriétaire qui voit ses cadeaux dans un autre ordre). Les thèmes restent-ils lisibles
   (contraste, police décorative sur les noms et les prix) ? Le décor gêne-t-il l'action « Je l'offre » ?
5. **Accessibilité** : contrastes (cite les couleurs et le ratio), tailles de texte, zones à toucher (≥ 44 px), lecteur d'écran, dépendance à la
   couleur seule, animations (confettis, ouvertures) et réglage « réduire les animations ».
6. **Ce qui manque ou est en trop** : fonctions qu'un membre de la famille ne trouvera jamais, fonctions qui ne servent qu'à Dorian, textes
   ambigus (cite-les mot pour mot et propose le remplacement).
7. **Les 10 changements les plus rentables**, par ordre : gain pour la famille, effort estimé (petit / moyen / gros), risque pour la règle 1.

## Règles de ta réponse
- En français, mots simples, phrases courtes.
- Sois précis : nomme l'écran, l'élément, le texte exact, la mesure. Pas de « on pourrait améliorer l'ergonomie ».
- Distingue ce que tu as **vu** (testé, mesuré) de ce que tu **supposes**.
- Ne propose rien qui touche à la règle 1 sans le dire en gras et expliquer pourquoi c'est sans risque.
- Ne modifie aucun fichier, ne pousse rien, ne touche à aucune base : c'est une revue, pas une intégration.
- Si quelque chose est bien, dis-le en une ligne et passe à la suite.
