# Soirée du 24 : plan visuel (21 décembre 2026)

Objectif de Dorian : « excellent visuel, parfait, beau, spectaculaire ». Ce document liste TOUT ce qui sera vu (télé, téléphones, télécommande,
Wrapped), le style de chacun, et l'ordre de fabrication. On crée les visuels ensuite, écran par écran, avec captures de contrôle.
Référence d'ambiance déjà validée : `design/wrapped/soiree.html` (typographie animée, grain, vignette, scènes colorées).

## 1. Direction artistique

**Idée** : une cérémonie de remise de prix au Pôle Nord. Un plateau de télé : projecteurs, rubans, feux d'artifice, un présentateur invisible.
Chaque jeu a SA couleur et SON décor (on reconnaît le jeu sans lire). Le vert sapin et l'or du site restent la base ; le spectaculaire vient du
mouvement, de la lumière et du son, pas de l'entassement (règle de la maison : festif mais pas chargé).

| Élément | Choix |
|---|---|
| Typo | Fraunces 600 (titres, chiffres, noms), Figtree (texte). Pas d'autre police. Chiffres tabulaires pour scores et chronos. |
| Base | fond `#05140e` → `#102019`, or `#f2c765`, crème `#f6f0e4`, rouge cerise `#d7263d` en accent rare. |
| Lumière | halo doux derrière l'élément important, projecteurs en cône balayant lentement l'écran d'antenne, grain (`#grain`) et vignette sur toute la télé. |
| Mouvement | courbe unique `cubic-bezier(.16,1,.3,1)` ; entrées par mots (masque + glissement) pour les titres, ressort pour les chiffres, 60 images/s (transform et opacity seulement). |
| Particules | canvas unique (`#fx`) : flocons, confettis, étincelles, feux d'artifice. Une seule boucle d'animation pour toute la télé. |
| Son-image | chaque grand moment (bonne réponse, révélation, podium) a son pendant sonore court (WebAudio, déjà en place) ; muet = visuel seulement. |
| Mode repas | plus sombre, plus lent, bougies et neige ; aucune animation vive. |
| Accessibilité | `prefers-reduced-motion` : fondus seulement. Jamais d'information portée par la couleur seule. Lisible à 4 m (texte ≥ 44 px sur télé). |

**Identité par jeu** (couleur dominante, motif de fond, icône dessinée, pas seulement un emoji) :
| Jeu | Couleur | Décor |
|---|---|---|
| Blind test | violet nuit + or | disque vinyle qui tourne, égaliseur en barres, notes qui montent |
| Une demi-seconde | cyan électrique | onde sonore, chronomètre géant à anneau, éclair |
| Cette star est née… | rose / or | rideaux de théâtre, étoile, calendrier qui se feuillette |
| Qui dans la famille… ? | orange chaud | bulles de vote, avatars qui s'alignent |
| Pictionary | blanc papier + bleu crayon | chevalet, feuille quadrillée, crayon animé |
| Missions / carnet | rouge sombre + sépia | dossier « top secret », tampon, loupe, ruban de scène de crime discret |
| Classement / podium | or | projecteurs, confettis, marches 3D |
| Wrapped | une couleur par scène (déjà dessinée dans la démo) | typographie géante |

## 2. Système de design (à construire UNE fois, utilisé partout)
1. `site/soiree.css` (partagé téléphone + télé) : variables, boutons, cartes, avatars, barres, pastilles, étiquettes, chronos.
2. Composants télé : `titre animé par mots`, `compte à rebours en anneau`, `barre de score animée` (+points qui s'envolent), `avatar avec anneau`,
   `carte verre dépoli`, `bandeau de transition entre jeux` (swipe diagonal de 0,8 s avec nom et icône du jeu).
3. Moteur de scène télé : transitions entrée / sortie pour TOUS les écrans (aujourd'hui `innerHTML` brut, aucun fondu).
4. Canvas d'effets : `confetti()`, `fireworks()`, `sparks(x, y)`, `snow()`, `spotlight()`.
5. Icônes dessinées en SVG en ligne (une par jeu, trophée, loupe, micro, étoile) : originales, sans `id`, comme les stickers du site.
6. Avatars : photo du profil si présente, sinon initiale sur pastille colorée stable par personne.

## 3. Inventaire des écrans

### 3.A Télé (1920 × 1080, `tv.html`, `tv.js`)
| # | Écran | Ce qu'on voit, version cible |
|---|---|---|
| T0 | Connexion | carte centrée, logo, identifiant + code. |
| T1 | Préparation audio | liste des morceaux trouvés (coches animées), manquants en rouge, bouton « Tester le son et démarrer » géant avec halo. |
| T2 | Lancement | « Test du son » : courte fanfare, le titre « Soirée TUC » se construit, compte à rebours « 3, 2, 1 ». |
| T3 | Antenne : programme | frise horizontale des épreuves (cochées, en cours, à venir), heures, « Encore 3 épreuves avant les cadeaux ». |
| T4 | Antenne : prochaine épreuve | grande carte du jeu à venir avec son identité, « Préparez vos téléphones » dans la dernière minute, compte à rebours en anneau. |
| T5 | Antenne : minuit | horloge / sablier doré, compte à rebours vers l'ouverture des cadeaux. |
| T6 | Antenne : surprises verrouillées | cartes 🔒 avec cadenas qui oscille, indices flous. |
| T7 | Antenne : classement en direct | barres animées, flammes 🔥 pour la remontée, 5 premiers. |
| T8 | Antenne : téléphones prêts | avatars qui s'allument à mesure qu'ils se connectent. |
| T9 | Antenne : missions (compteurs globaux) | gros compteurs, jamais de noms. |
| T10 | Antenne : mises en bouche du Wrapped | chiffres anodins en typographie géante. |
| T11 | Mode repas | bougies, neige lente, horloge, compte à rebours minuit, compteur discret des missions. |
| T12 | Transition entre jeux | bandeau diagonal : icône + nom du jeu + règle en une phrase (« 10 points, plus vite = plus de points »). |
| T13 | Blind test : écoute | vinyle qui tourne, égaliseur synchronisé au son (analyseur WebAudio), 4 choix en cartes, anneau de temps, « 7/10 ont répondu » SANS prénoms. |
| T14 | Blind test : réponse | bonne réponse qui s'illumine, les autres s'éteignent, pochette / titre / artiste en grand, points qui s'envolent vers le classement. |
| T15 | Blind test : bonus anniversaire | gâteau animé, « Quelqu'un est né l'année de sortie… Qui ? », puis révélation de la personne avec confettis (deux personnes si même année). |
| T16 | Demi-seconde : paliers | chronomètre en anneau, point lumineux par palier (0,1 → 15 s), onde qui grandit, suspense. |
| T17 | Demi-seconde : réponse | « 🤯 IMPOSSIBLE » à 0,1 s (plein écran, secousse), sinon titre, trouvé par X au palier Y. |
| T18 | Stars | rideau qui s'ouvre, indices qui apparaissent un par un, calendrier, puis nom de la personne. |
| T19 | Qui dans la famille : question | grande question, avatars, compte à rebours. |
| T20 | Qui dans la famille : résultats | barres animées par avatar, vainqueur qui grossit, clin d'œil humoristique. |
| T21 | Pictionary | chevalet : dessin EN DIRECT grand format, trait fluide, chrono, « X dessine », mot révélé à la fin. |
| T22 | Classement après un jeu | barres qui se réordonnent (FLIP), +points, 👑, remontée en flammes. |
| T23 | Révélations (3 temps) | dossier qui s'ouvre : la mission → tampon « RÉUSSIE / RATÉE » → « Démasquée par… » ou « Personne ! +15 ». |
| T24 | Podium | marches, projecteurs, confettis, titre pour CHACUN (Meilleur enquêteur…), pause photo. |
| T25 | Wrapped (≈ 12 scènes, §3.D) | typographie animée plein écran. |
| T26 | Réactions flottantes | emojis qui montent avec avatar, jamais pendant une question. |
| T27 | Erreurs et hors ligne | bandeau discret en bas, jamais un écran vide. |

### 3.B Téléphone joueur (390 px, `soiree.js`)
| # | Écran | Version cible |
|---|---|---|
| P0 | Bandeau « 🎉 Rejoindre la soirée » (accueil du site) | bandeau animé, compte à rebours. |
| P1 | Teaser (le 24 au matin) | accueil festif : « Ce soir, la Soirée TUC », compte à rebours, carte 🔒 « Ta mission arrive à l'apéro ». |
| P2 | Barre du bas | Jouer · Ma mission · Carnet · Classement, icône active qui rebondit, pastille de notification. |
| P3 | Jouer : attente / antenne | « Regarde la télé 📺 », avatars connectés, réactions 👏😂🔥😮🎄 (gros boutons, rafale au toucher). |
| P4 | Blind test | 4 grands boutons colorés, minuteur en barre, état « Réponse envoyée » sans dire juste / faux. |
| P5 | Blind test : après | « ✅ +14 points » ou « ❌ », animation de score. |
| P6 | Bonus anniversaire | grille de visages à toucher. |
| P7 | Demi-seconde | champ avec suggestions, boutons « 🔁 Réécouter » (vote), état du palier. |
| P8 | Stars | choix de la personne (grille d'avatars). |
| P9 | Qui dans la famille | grille d'avatars à voter. |
| P10 | Pictionary dessinateur | canvas plein écran, palette, épaisseur, « ↶ Annuler », mot affiché en haut, chrono. |
| P11 | Pictionary devineur | champ de réponse, indice de longueur du mot, chrono. |
| P12 | Ma mission | carte « top secret » ; texte révélé en restant appuyé (barre de progression), « ✅ Accomplie » + petite phrase. |
| P13 | Carnet d'enquête | grille de cibles, missions masquées à cocher (2 soupçons), état fermé à l'heure. |
| P14 | Classement | liste animée avec ma ligne en évidence, flammes. |
| P15 | Révélations (suivi) | suit la télé : « Regarde l'écran ! ». |
| P16 | Podium (suivi) | mon titre, mon rang, bouton photo. |
| P17 | Carte Wrapped perso | carte verticale partageable (image), 5 à 6 écrans qui défilent comme des stories. |
| P18 | États : hors ligne, reconnexion, jeu déjà joué | bandeau « Hors ligne, je réessaie… », jamais bloquant. |

### 3.C Télécommande de Dorian (téléphone, `#soiree`)
Outil, pas un spectacle : lisible, gros boutons, tout à portée du pouce. Onglets : **Jeu** (Suivant, Palier suivant, Réécouter, Sauter, qui n'a pas
répondu), **Programme** (ordre, heures, sauter / décaler), **Points** (±), **Missions** (remplacer une mission, voir les accomplies),
**Phases** (teaser, soirée, Wrapped, fin), **Préparation** (import, contrôles, volume, mode repas, antenne ↔ jeu).
Visuel : thème sombre, un gros bouton principal vert « ▶ Suivant » toujours collé en bas, état du jeu en tête (« Blind test · 2/3 · 7/10 ont répondu »).

### 3.D Wrapped (télé + carte perso)
Scènes télé (une par « Suivant »), chacune plein écran avec sa couleur : Ouverture · On rembobine (chiffres) · Quand on s'est connectés (histogramme) ·
La course des listes · Les artistes · Le juke-box de la famille · Les coulisses (après minuit, règle 1) · Lutins d'Or (un titre par personne) ·
La soirée en chiffres · Qui est là ? · Merci / fin. Version Jura : 3 à 4 scènes simples.
Carte perso (téléphone) : mêmes codes couleur, partageable en image.

## 4. Fabrication : ordre et méthode
1. **Fondations** : `soiree.css`, composants, canvas d'effets, moteur de transition, icônes SVG. (≈ une demi-journée)
2. **Télé coeur** : T12, T22, T24 (transitions, classement, podium) : c'est ce qui donne l'impression de « grand spectacle ».
3. **Jeux, par priorité** : blind test (T13 à T15) → missions et révélations (T23) → demi-seconde → Pictionary → stars → qdlf.
4. **Antenne et repas** (T3 à T11).
5. **Téléphone** : même ordre, avec le soin sur les gros boutons et les animations de score.
6. **Wrapped** : reprendre la démo `design/wrapped/soiree.html` branchée sur les vraies données.
7. **Contrôle** : une captures-planche par écran (390 px clair/sombre et 1920 × 1080), via le banc `design/essai/soiree-lan.mjs`
   (Dorian regarde sur sa vraie télé et son vrai téléphone), puis retouches.

Règles à garder pendant tout ça : la règle 1 (jamais de réservation à l'écran), aucune fuite de réponse vers les téléphones (`e2e-soiree.mjs`
doit rester vert), pas de nouvelle source externe sans la déclarer dans `CSP`, rien de plus lourd que nécessaire (la télé doit tenir 60 images/s
sur l'ordinateur de Dorian et le téléphone ne doit pas chauffer).

## 5. Décisions à prendre avec Dorian
- Style des icônes : dessins SVG originaux (recommandé) ou emojis.
- Niveau de spectacle : « plateau de télé » (projecteurs, 3D légère, recommandé) ou plus sobre.
- Sons : fanfare de lancement, tampon, tambour du podium : à créer par calcul (WebAudio) ou à fournir ?
- Photos des participants sur la télé (podium, avatars) : oui / non.
- Temps : tout ne tiendra pas d'ici le 24 ; l'ordre du §4 est aussi l'ordre de sacrifice (de bas en haut).
