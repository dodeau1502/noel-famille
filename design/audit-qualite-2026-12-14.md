# Audit qualité et interfaces (14 décembre 2026)

Demande de Dorian : « rendre mon site de qualité public : changer les interfaces améliorables, augmenter la qualité globale ».
Ce document complète `design/audit-public-2026-12-14.md`, qui traite de l'ouverture elle-même (plusieurs familles, comptes et e-mail,
RGPD et pages légales, droits des contenus, coûts des services, exploitation). Ici : ce que voit et touche la personne, et la qualité du code qui le produit.
Rien n'a été changé.

Méthode : le site servi par `design/essai/serve.mjs` (données simulées), parcouru à 375 px (clair et sombre) et à 1280 px ;
mesures sur `site/index.html` et sa feuille de style ; essais `node` lancés (tous passent).

Effort : **P** = quelques heures, **M** = quelques jours, **G** = une semaine ou plus.

---

## 0. En résumé

Le site est déjà plus soigné que la plupart des projets personnels : aucune erreur de console, aucun bouton sans nom, zones à toucher ≥ 44 px,
`lang="fr"`, animations réduites respectées, chargement très rapide, retours d'action et messages d'erreur cohérents.
Ce qui le sépare d'un produit public tient en cinq constats :

1. **Trop de choses à l'écran, et trop de choses tout court.** 47 nouveautés derrière une clé bêta, des fenêtres à l'arrivée, 4 rangées de boutons
   avant la première idée de « Ma liste ». Un public qui découvre le site n'a pas le contexte de la famille. → section 1.
2. **La géométrie figée des anciens stickers bloque la refonte des cartes** : zone de boutons à hauteur fixe (cartes à moitié vides),
   « Voir le produit » affiché deux fois, stickers posés sur le texte. → section 2. C'est le verrou n° 1 de l'interface.
3. **La feuille de style est un empilement de refontes** (v2, v3, v4, audits) : `.gift` redéfini 69 fois, `.pal` 85 fois,
   267 couleurs écrites en dur, 75 tailles de texte, 37 arrondis. Chaque retouche risque d'en casser une autre. → section 3.
4. **Le code a la dette d'un site qui a grandi vite** : un fichier de 716 Ko, des fonctions globales (le bug `personView` du jour vient de là),
   47 clés bêta qui doublent les chemins du code, aucun essai lancé automatiquement. → section 5.
5. **Rien n'est prévu pour quelqu'un qui arrive de l'extérieur** : pas de page de présentation, pas d'aperçu quand on partage le lien,
   pas de liens légaux sur l'écran d'entrée, une vingtaine de textes qui nomment « Dorian ». → section 4.

Ordre conseillé : section 7.

---

## 1. Simplicité : moins de choses, mieux placées

### Constats (vus à l'écran)
- **Accueil (téléphone)** : avant la première tuile, on traverse « Bonjour », trois pastilles sur trois lignes (compte à rebours, « 4 en ligne »,
  « Suggestion / retour »), le bloc « Pour toi » (2 lignes + « Voir les 7 autres »), puis les filtres. Les tuiles commencent sous la ligne de flottaison.
- **« Pour toi »** : les titres sont coupés au milieu de l'information (« Papi a changé « Radio… », « « Radio portable » : à… »). On ne sait pas quoi faire
  sans toucher. Le compte « Voir les 4 autres » passe à « 7 » une seconde après l'affichage (saut visible).
- **Ma liste** : quatre rangées de commandes avant le titre (Moi / Jules ; Principale / Notre mariage / Privée ; Ajouter / Décorer / ⋯ ; « 1 commentaire attend ta
  réponse »). Sur un écran de 812 px, la première idée apparaît à mi-hauteur.
- **Fenêtres à l'arrivée** : message aux bêta-testeurs, « Depuis ta dernière visite », « Quoi de neuf ? », « Nouveautés à tester ». Une seule à la fois
  (`arriveMaybe`), mais une à presque chaque ouverture. Pour un nouveau venu, c'est une fenêtre avant même d'avoir vu le site.
- **Nombre de fonctions** : 47 clés `feat()` distinctes (`suivi` à lui seul en a 15 points d'entrée). Musique, merci vocal, GIF, effets sonores, colis par e-mail,
  aura du créateur, réactions, commentaires, bravo, vœux, livre, ordre, fond photo, cadenas… Chacune est réussie seule ; ensemble, elles font un site
  où il faut un guide.

### À faire
- **Choisir le cœur du produit public** (décision de Dorian, **P**) : je propose de garder visibles par défaut
  *ajouter une idée (lien, capture), choisir en secret, J'offre, profils enfants, liste toute l'année, mode simple, décorer (thèmes + stickers)*.
  Tout le reste devient « Plus de fonctions » (réglage par famille) ou disparaît (voir la liste en annexe A).
- **Accueil** (**P**) : une seule ligne de pastilles qui défile (comme les filtres), « Suggestion / retour » déplacé dans le profil pour le public,
  « Pour toi » limité à 1 ligne visible avec phrase complète et courte (« Papi a changé un cadeau que tu offres » ; le nom du cadeau en second).
- **Ma liste** (**M**) : fusionner « Moi / Jules » et les onglets de listes en UN sélecteur (« Ma liste principale ▾ ») ; garder une seule ligne
  « + Ajouter une idée · 🎨 · ⋯ » ; la ligne « commentaires » va dans « Pour toi ».
- **Fenêtres** (**P**) : au plus une fenêtre par jour et par appareil ; « Depuis ta dernière visite » remplacé par une ligne dans « Pour toi »
  (« 5 nouveautés depuis samedi › ») sauf s'il y a une alerte sur un cadeau que j'offre. Jamais de fenêtre à la toute première visite d'un compte,
  à part la bienvenue.
- **Nettoyer les clés bêta** (**M**) : chaque clé validée depuis plus de 2 semaines est retirée du code (le chemin « sans la clé » supprimé).
  Les clés refusées : la fonction est retirée. But : passer de 47 à moins de 10 clés vivantes. Voir aussi section 5.

---

## 2. Cartes et listes décorées : lever le verrou des anciens stickers

### Constats
- Les listes avec des stickers sans accroche (`legacy(st)`, `.pal.fixe`) gardent l'ancienne géométrie : photo de 112 px, zone de boutons de 124 px
  **fixe**. Résultat vu sur « Ma liste » : « Coffret de chocolats » et « Service à raclette » ont un tiers de carte vide ; « Casque audio » montre
  **deux fois** « Voir le produit » (lien dans la ligne du prix + bouton, gardé « pour ne pas déplacer les stickers ») ;
  la bulle « J'adore ! » est posée sur le nom du cadeau.
- Sur la liste d'un autre, la règle « rien qui dépende de qui regarde dans `.pal` » oblige à sortir des éléments du cadre et explique pourquoi
  « Pour Léa » (vœux, réactions, commentaires) est une colonne centrée plus étroite que la liste au-dessus (à 1280 px, on le voit bien).
- Les règles CSS de `.pal` (85 redéfinitions) sont les plus fragiles du site, et `controles.mjs` doit comparer 216 cas de géométrie à chaque retouche.

### À faire
- **Accrocher une fois pour toutes les anciens stickers** (**M**, migration de données : sauvegarde vérifiée et accord de Dorian) : le calcul existe déjà
  (`legRun`, cadre caché de 390 px, ordre du propriétaire, tout libre). L'exécuter pour chaque liste, enregistrer le style accroché,
  vérifier en capture avant/après liste par liste. Ensuite : supprimer `legacy`, `.pal.fixe`, `legView`, le `zoom` sur ordinateur et la moitié des règles `.pal`.
- **Puis refaire la carte de cadeau** (**M**) : hauteur libre, un seul « Voir le produit », boutons à la largeur du contenu ; stickers toujours derrière le texte
  (le halo `text-shadow` ne suffit pas pour une bulle opaque : les bulles et post-its ne doivent pas pouvoir couvrir le nom ni le prix ; `spotForNew` le fait
  pour un nouveau sticker, pas pour un sticker glissé).
- **Ordinateur** (**P**) : une liste de 1 à 2 idées en grille de cartes de 320 px laisse un grand vide ; passer en une colonne centrée de 720 px tant qu'il y a
  moins de 4 idées, et aligner le bloc « Pour X » sur la même largeur que la liste.

---

## 3. Système visuel : une seule couche, des jetons

### Constats (mesurés dans le `<style>` de la page, ~1 900 lignes)
| Mesure | Valeur | Ce qu'il faudrait |
|---|---|---|
| Redéfinitions de `.gift` / `.pal` / `.person` / `.btn` | 69 / 85 / 40 / 19 | 1 bloc par composant |
| Couleurs hexadécimales distinctes | 267 | ~25 jetons (`--bg`, `--surface`, `--ink`, `--green`, `--gold`, `--red`, `--blue`, états) |
| Tailles de texte distinctes | 75 | l'échelle `--t-xs` … `--t-3xl` existe (lot 4 de la v4) mais n'est pas utilisée partout |
| Arrondis distincts | 37 | `--r-s/m/l` existent, idem |
| `@media` | 47 | regroupés par écran |
| `!important` | 21 | 0 à 3 |

Les commentaires de la feuille racontent l'histoire : « Revue du 3 décembre », « Ordinateur v2 », « Audit téléphone », « Refonte v3 », « Refonte v4, lot 4 »,
« finitions »… chaque couche corrige la précédente au lieu de la remplacer.

### Incohérences vues à l'écran
- **Rouge** : réservé aux erreurs (`--err`, CLAUDE.md), mais utilisé pour la bordure de la tuile « Anniversaire dans 21 j », la puce « À commander »
  et la barre de Jules dans « J'offre ». Un anniversaire ressemble à une alerte. Proposition : or ou rose doux pour les fêtes, ambre pour « à commander ».
- **Profil** : « Modifier » en lien souligné à droite (prénom, anniversaire) puis lignes à chevron « › » (code, listes) dans la même carte. Une seule forme.
- **Thème clair d'une liste décorée** : titre « La liste de Dorian » doré sur fond rose pâle, contraste faible (à mesurer : probablement < 3:1).
- **Pastilles de l'accueil** : trois styles différents (rouge plein tendre, verre, pointillés or) pour trois informations de même rang.

### À faire
- **Réécrire la feuille de style en une couche** (**G**, après la section 2) : jetons en tête, puis base, puis un bloc par composant
  (bouton, carte, tuile, ligne, pastille, feuille, fenêtre, champ), puis un bloc par écran, puis `data-simple`, `data-season`, ordinateur.
  Les styles des listes décorées (`data-font`, thèmes) dans leur propre bloc. Garde-fou : `captures.mjs` avant/après sur tous les écrans,
  clair et sombre, 375 et 1280 px ; `controles.mjs` pour la règle 1.
- En attendant (**P**) : corriger les quatre incohérences ci-dessus.
- **Petit guide de style** (**P**) : une page `design/systeme.md` (ou une page `#createur/systeme` qui montre chaque composant en vrai) : quand utiliser vert, or,
  rouge ; bouton plein / contour / lien ; ligne à chevron ; pastille.

---

## 4. Premières impressions pour quelqu'un d'extérieur

### Constats
- **Écran d'entrée** : beau et clair pour la famille (« Ton prénom », sapin), mais rien pour qui ne connaît pas : ni à quoi sert le site, ni comment entrer
  sans y être invité, ni lien vers `a-propos.html` / `confidentialite.html`.
- **Partage du lien** (WhatsApp, SMS, Messenger) : aucune balise `og:title`, `og:description`, `og:image`, ni `<meta name="description">`.
  L'aperçu est vide ou laid. Utile dès maintenant pour la famille, indispensable en public. (**P**)
- **Hors saison**, le titre devient « Listes de la famille » : bien, mais le nom du site doit être UN nom (voir l'audit public, section 7).
- **Textes qui nomment Dorian** : ~20 phrases visibles (« Demander à Dorian », « Dorian t'a répondu », « C'est envoyé à Dorian ✓ »,
  « Je ne trouve pas ce prénom… demande à Dorian », « Dorian, qui a fait ce site, brille maintenant sur l'accueil »…).
  `grep -n "Dorian" site/index.html` (65 lignes, commentaires compris). Remplacer par une variable (`ADMIN_NAME` lue dans `noel_faces`, ou
  « l'administrateur de ta famille »). (**P**)
- **Ton** : le tutoiement va bien à un produit grand public et familial ; le garder, mais l'écrire dans le guide de style pour qu'il reste constant.
- **Aide** : `#aide` a 4 réponses ; pour le public, une FAQ accessible sans compte (les mêmes réponses + « Comment créer ma famille », « La surprise, comment
  c'est garanti ? », « Mes données »).

### À faire
- Page de présentation avant connexion (**M**) : une phrase, trois captures (ajouter / choisir en secret / J'offre), la règle de la surprise expliquée,
  « Entrer » et « Créer ma famille » (quand l'inscription existe). Liens légaux en bas.
- Méta et aperçu de partage, image 1200 × 630 (**P**).
- Écran d'erreur pour une adresse inconnue (`#nimporte-quoi`) : vérifier qu'il mène à l'accueil avec un message, pas à un écran vide (**P**).

---

## 5. Qualité du code et de l'outillage

### Constats
- `site/index.html` : 716 Ko, 7 788 lignes, ~470 fonctions globales (294 `function` + 179 fonctions fléchées), 112 lignes de plus de 300 caractères ;
  `editeur.js` (75 Ko) partage les variables globales de la page. **Le bug du jour** (« Ce profil ne s'ouvre pas » : `personView` défini deux fois)
  est exactement le genre d'erreur qu'un outil aurait vu.
- `site/fete.js` : 64 Ko pour une fête d'un seul jour, déjà passée (11 décembre).
- 47 clés bêta = 47 embranchements « avec / sans » ; une clé validée laisse le chemin mort dans le code.
- Essais : 53 essais SQL, une dizaine d'essais `node` et `deno`, `controles.mjs`, `captures.mjs`, `e2e-merci.mjs` : très bien. Mais **aucun n'est lancé automatiquement** :
  `.github/workflows/` ne contient que `pages.yml` (redirection). On peut pousser une page cassée sans le savoir.
- `confirm`/`prompt` du navigateur : encore 3 `prompt()` en secours de copie (favori, messages d'invitation). Rares, mais laids sur téléphone.
- « Jamais essayé sur un vrai téléphone » (CLAUDE.md) : glisser les stickers, recadrer (pincer), photos collées, micro du merci, lecture automatique, GIF
  de la galerie, écran « Ton prénom ». « Jamais essayé avec la vraie API » : Gemini, SerpAPI, 17TRACK, Giphy, YouTube, Gmail.

### À faire
- **Intégration continue** (**P**) : une action GitHub qui lance les essais `node`, `deno test`, `deno check server/main.ts` et les essais SQL sur PGlite
  à chaque envoi sur `main`, `dev` et `vps-migration`. Coolify ne déploie que si c'est vert (ou au moins : Dorian voit le rouge).
- **Analyse statique** (**P**) : ESLint sur le JavaScript extrait de la page avec `no-redeclare`, `no-undef`, `no-unused-vars`, `no-shadow` ;
  aurait trouvé `personView`. À lancer dans l'intégration continue.
- **Essai de bout en bout de l'interface** (**M**) : Playwright sur `serve.mjs` : se connecter, ajouter une idée, « Je l'offre », « Je ne l'offre plus »,
  J'offre, éditeur (poser et glisser un sticker), mode simple ; en 375 et 1280 px ; vérifier zéro erreur de console. `controles.mjs --regle1` dedans.
- **Découper la page** (**G**, sans outil de construction) : modules ES servis par le serveur (`site/js/liste.js`, `offre.js`, `profil.js`, `gestion.js`, `ui.js`…),
  chargés à la demande comme `editeur.js`. Le serveur prépare déjà la compression et l'ETag par fichier. Le CSS dans `site/app.css`.
  À faire après la purge des clés (sinon on découpe du code mort).
- Retirer `fete.js` et `FETE` (ou en faire une fonction générique, voir l'audit public) (**P**).
- Remplacer les `prompt()` de secours par une petite feuille avec le texte sélectionné et « Copier » (**P**).
- **Banc d'appareils réels** (**P** par passage) : une liste de contrôle (iPhone Safari, iPhone icône d'écran d'accueil, Android Chrome, iPad, ordinateur)
  à repasser avant chaque mise en ligne visible. Pour l'ouverture : la parcourir une fois en entier et noter ce qui casse.

---

## 6. Accessibilité, performance, robustesse

### Ce qui va bien (mesuré)
- Aucun bouton sans nom ; aucune image sans `alt` ; 128 `aria-hidden`, 78 `aria-label`, `role=dialog` + `aria-modal` sur les fenêtres, `app.inert` derrière ;
  zones à toucher ≥ 44 px (aucune plus petite trouvée sur la liste d'un autre) ; `prefers-reduced-motion` global ; mode simple à fort contraste.
- Chargement local : page prête en ~40 ms (hors réseau) ; polices servies par le site ; éditeur, fête et merci chargés à la demande ; service worker.

### À faire
- **Contrastes des listes décorées** (**M**) : `phLegible` règle le texte sur les fonds photo ; faire la même vérification automatique (4,5:1 texte, 3:1 titres)
  pour les 20 thèmes et les couleurs libres en clair et en sombre, dans `controles.mjs`. Le titre doré sur rose pâle en est un exemple.
- **Emoji seul porteur de sens** (**P**) : « 🟢 4 en ligne », « ● Nouveau », ✓ des tuiles : vérifier qu'un lecteur d'écran lit une phrase (« 4 personnes en ligne »).
- **Glisser pour ranger** (`#ordre`) et stickers : alternatives clavier existent (↑ ↓, flèches) ; tester une fois avec VoiceOver sur iPhone (**P**).
- **Vérification RGAA rapide** avant ouverture (**M**, ou un prestataire) : obligatoire seulement pour certains acteurs, mais c'est la meilleure liste de contrôle en français.
- **Poids** : `index.html` 716 Ko non compressé (~67 Ko compressé d'après CLAUDE.md) se télécharge à chaque mise en ligne ; après découpage, seules les parties
  changées le sont. Mesurer sur un vrai 4G lent (Lighthouse, profil « Moto G ») après la section 5.
- **Sauts d'affichage** : compteurs qui changent après coup (« Voir les 4 / 7 autres »), pastille « en ligne » qui apparaît ; réserver la place ou attendre la
  première réponse complète.

---

## 7. Ordre conseillé

1. **Décisions** (Dorian) : le cœur du produit public (annexe A) ; le nom ; ce que deviennent les fonctions « famille seulement ».
2. **Sans risque, tout de suite (P)** : intégration continue + ESLint ; méta et aperçu de partage ; liens légaux et phrase de présentation sur l'écran d'entrée ;
   « Dorian » remplacé par une variable ; `fete.js` retiré ; rouge réservé aux erreurs ; « Modifier » du profil en lignes à chevron ; pastilles de l'accueil sur une ligne ;
   « Pour toi » avec phrases complètes ; une fenêtre par jour au plus ; `prompt()` remplacés.
3. **Purge des clés bêta (M)** : valider ou retirer, puis effacer les chemins morts.
4. **Accrocher les anciens stickers (M)** — sauvegarde, accord, captures liste par liste — puis supprimer la géométrie figée.
5. **Refaire la carte de cadeau et « Ma liste » (M)** sur cette base libérée.
6. **Feuille de style en une couche + guide de style (G)**, captures avant/après.
7. **Découpage du code en modules + essais Playwright (G)**.
8. **Page de présentation, FAQ publique (M)** ; puis le chantier de l'audit public (plusieurs familles, comptes, RGPD).
9. **Passage sur appareils réels et vérification d'accessibilité**, puis bêta fermée avec 2 ou 3 familles amies.

Les étapes 2 à 7 profitent tout de suite à la famille, même si l'ouverture publique ne se fait jamais.

---

## Annexe A. Proposition de tri des fonctions pour le public

| Garder, mettre en avant | Garder, en option (« Plus de fonctions ») | Retirer ou réserver à la famille de Dorian |
|---|---|---|
| Ajouter par lien / capture / nom | Plusieurs listes, liste privée, brouillon | Aura, sanctuaire, badge ✦, « Voir le site comme… » (exploitant) |
| Je l'offre, Participer, Tu offres | Colis par e-mail (IMAP / transfert, pas Gmail) | Effets sonores (myinstants) |
| J'offre (états, prix payé, port) | Suivi de colis 17TRACK (si coût réglé) | Musique YouTube invisible (ou lecteur visible au toucher) |
| Surprise garantie (règle 1) | Merci vocal + GIF | Fête d'un jour codée en dur |
| Profils enfants, gestionnaires | Réactions, commentaires, bravo | Salle des machines et usage par prénom |
| Liste toute l'année, Déjà reçus, livre | Ordre de la liste, cadenas, fond photo | Message aux bêta-testeurs (devient « annonces » par famille) |
| Mode simple, aide | Grand tri, prix a changé ?, demander des idées | Clés bêta pour le public (garder pour tests internes) |
| Décorer (thèmes, stickers, dé) | Anniversaires, fêtes des parents, occasions | |
| Notifications, écran d'accueil | Qui est en ligne | |

## Annexe B. Commandes de mesure (pour refaire l'audit)
- Redéfinitions d'un sélecteur : extraire le `<style>` (`sed -n '/<style>/,/<\/style>/p' site/index.html`) puis compter les occurrences de `.gift` en début de règle.
- Couleurs : `grep -oE '#[0-9a-fA-F]{6}\b' site/index.html | sort -u | wc -l`.
- Clés bêta : `grep -oE 'feat\("[a-z0-9-]+"\)' site/index.html site/editeur.js | sort -u`.
- Textes « Dorian » : `grep -n "Dorian" site/index.html`.
