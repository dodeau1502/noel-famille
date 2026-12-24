# Journal des lots de la soirée

## Lot A : base (19 décembre 2026)
Fait :
- `supabase/migrations/2027-01-29-noel-soiree.sql` (aussi recopiée à la fin de `schema.sql`) : 10 tables fermées, `noel_groups.opens_at`, toutes les
  fonctions du cahier §4.2 (état projeté par sondage, réponses et points calculés en base, demi-seconde avec tolérance de fautes, remontée, missions,
  carnet, révélations pilotées, télécommande `noel_soiree_control`, réinitialisation), `noel_faces.soiree`, garde-fou `noel_wrapped_open`.
- `supabase/tests/soiree.sql` : passé sur PGlite (échoue sans la migration). Lancer : charger `schema.sql` privé de la dernière migration, puis migration, puis essai.
- Erreurs ajoutées à `MSG` (page) : `soiree_off`, `not_player`, `closed`, `too_late`, `limit`.
Pas fait : `noel_wrapped` et `noel_wrapped_me` (lot G) ; titres du podium calculés (lot E) ; `deno check` / essais de la liste « Vérifier avant de pousser » non relancés.
Écarts avec le cahier : `noel_soiree_assign.target_player` (le joueur ciblé) au lieu de `target_member` ; colonnes en plus (`players.level`, `points.hidden/reveal_player/reveal_stage`,
`answers.detail/posted`, `items.done_at`) ; `noel_soiree_state(p_token, p_v, p_react_after)` (3e paramètre facultatif : réactions pour la télé).
À savoir pour B à H :
- Actions de `noel_soiree_control` : `screen`, `vol`, `x2`, `preview`, `active`, `program`, `skip_game`, `done_game`, `open` (`item` ou `game`, `drawer`), `next`,
  `skip_item`, `replay`, `timer`, `close_game`, `close_carnet`, `reveal_begin`, `reveal_next`, `wrapped_scene`. `next` fait avancer le jeu et révèle (points écrits au registre à ce moment).
- Étapes : blind `main`→`answer`→`bonus`→`bonus_answer`→fin ; demi `p0..p7` (`next` ferme le palier, `next` ouvre le suivant ou passe à `answer`) ; stars/qdlf `main`→`answer` ; picto `drawing`→`answer`.
- Le téléphone voit `state.game.payload`, jamais le secret ; la télé (administrateur) reçoit `game.media` (fichier, début, durée) ; le mot du Pictionary seulement au dessinateur (`game.word`).
- Un joueur ne reçoit jamais « juste / faux » avant la révélation ; les points de mission sont cachés (`hidden`) jusqu'aux révélations.
- Fonctions volatiles obligatoires pour tout ce qui lit le registre dans la même requête qu'une écriture (une `stable` ne voit pas les écritures de sa propre requête).

## Lots B et C : moteur client et télé (19 décembre 2026)
Fait :
- `site/soiree.js` (téléphone + télécommande, chargé à la demande) : boucle de lecture (1 s joueur, 0,8 s télécommande, arrêt onglet caché, relecture au retour, « Hors ligne, je réessaie… »),
  écrans Jouer (blind test, demi-seconde avec suggestions et réécoute, stars, qui dans la famille, Pictionary avec canvas et paquets de traits toutes les 150 ms, antenne/repas/transition,
  réactions), Ma mission (lecture en restant appuyé 500 ms, se reflouté à 10 s), Carnet (2 soupçons par cible), Classement ; télécommande `#soiree` (Jeu, Programme, Points, Missions, Phases, Préparation avec import de `contenu.json`).
- `site/index.html` : `soi`, `soiOn`, `needSoiree`, veille de phase toutes les 15 s, bascule dans `render()` et `show()`, arrêt des fenêtres d'arrivée, conseils, musique et `tick` pendant la soirée ;
  `noel_soiree_*` n'entre ni dans l'usage du site ni dans la relecture de `noel_faces`.
- `site/tv.html` + `site/tv.js` : scène 1920×1080, connexion (session du site ou identifiant + code), préparation audio (dossier copié dans IndexedDB, manquants en rouge), « Tester le son et démarrer »,
  Web Audio (extraits à la milliseconde, fondus de 5 ms, détection du début du son à −40 dBFS, volume muet/doux/normal, ambiance en boucle coupée au début d'un jeu), antenne (cartes de 15 s), repas, transition, tous les jeux,
  classement animé (barres, +points, 👑), révélations, podium (top 3), réactions flottantes (jamais pendant une question), Pictionary en direct.
- Banc d'essai : `node design/essai/soiree-serve.mjs` (vraie base PGlite + soirée préparée), jetons sur `http://127.0.0.1:8790/_tokens` ; poser `localStorage.session` puis ouvrir `/#soiree` (téléphone, 390 px) ou `/tv.html`.
  Vérifié à la main : un joueur répond au blind test (« Réponse envoyée », rien avant la révélation), la télé enchaîne réponse → classement → antenne, la télécommande liste les jeux.
- `noel_soiree_board` renvoie aussi `names` (prénoms) pour les grilles de choix : migration et `schema.sql` mis à jour, essai `soiree.sql` toujours vert.
Pas fait / limites :
- Pas de QR code (texte « noel.dorianlab.fr » dans l'antenne) ; pas de titres du podium (lot E) ; écran Wrapped = « Bientôt… » (lot G) ; pas de bonus « 🤯 IMPOSSIBLE ».
- Jamais essayé sur un vrai téléphone (canvas au doigt, maintien pour lire la mission) ni avec de vrais fichiers audio (aucun mp3 dans le banc : le son est seulement construit, pas entendu).
- Télécommande : pas de réordonnancement du programme (sauter, marquer fait seulement) ; pas de « Palier suivant » séparé (`Suivant` ferme le palier puis ouvre le suivant).
- Piège : le CSS d'index définit `.tabs` (barre du bas) ; la télécommande utilise `.rtabs`.

## Lots D et E : blind test, demi-seconde, missions, titres (19 décembre 2026)
Fait (base, migration `2027-01-29-noel-soiree.sql` mise à jour, `schema.sql` recopié) :
- Demi-seconde : `found_step` (palier où quelqu'un a trouvé) et `solution.finders` (qui) renvoyés à la révélation ; « 🤯 IMPOSSIBLE » à la télé et sur le téléphone si trouvé à 0,1 s ;
  action `next_palier` de la télécommande (ferme le palier, écrit les points, ouvre le suivant même si quelqu'un a trouvé).
- `game.my_points` : les points gagnés sur l'élément, renvoyés au joueur APRÈS la révélation seulement (« +13 points »).
- Titres du podium (`noel_soiree_titles`) : champion d'abord, puis Meilleur enquêteur, Agent fantôme, Éclair du buzzer, Picasso, Roi du 0,1 s, Remontée, Mémoire des anniversaires, Le plus régulier ;
  chaque joueur en reçoit un, tous différents (titres génériques pour les autres). Renvoyés dans `state.titles` seulement quand l'écran est « podium ».
- Fermeture automatique du carnet : action `carnet_at` (`minutes`, vide = annuler), appliquée par la première lecture d'état après l'heure.
- Contrôles de préparation de `noel_soiree_setup` (`problems`) : moins de missions que de joueurs, niveau sans assez de missions, `{cible}` avec moins de 2 joueurs, moins de 4 leurres.
Fait (page) : téléphone (points gagnés, 🤯), télé (finders, IMPOSSIBLE, podium avec titres et classement des autres), télécommande (« Palier suivant », fermeture auto du carnet à +15/30/60 min).
Essais : `supabase/tests/soiree.sql` puis `supabase/tests/soiree-jeux.sql` (deux nés la même année, réécoute à la majorité et plafond de 2, palier forcé, titres distincts, carnet automatique) : passés sur PGlite.
Vérifié sur le banc : demi-seconde trouvée à 0,1 s (télé : « IMPOSSIBLE », « Trouvé par Léa à 0,1 s »), podium avec titres.
Pas fait : le Wrapped (lot G) ; pas d'animation d'arrivée des titres ; ordre des révélations toujours « du moins bien classé au mieux classé » sans possibilité de le changer.

## Lots F et G : Pictionary, « Qui dans la famille », Wrapped (19 décembre 2026)
F : pas de nouveau code de jeu, mais essai `supabase/tests/soiree-picto.sql` (passé sur PGlite) : dessinateur tiré, mot visible du seul dessinateur, traits lisibles par le dessinateur et la télé (administrateur) seulement
  (les joueurs regardent la télé), article toléré, dessinateur qui ne répond pas, points du dessinateur ×2 après le plat, votes « Qui dans la famille ».
G : migration `2027-01-30-noel-wrapped.sql` (recopiée dans `schema.sql`, NON appliquée) : `noel_wrapped(token, groupe)` (administrateur seul : rembobinage, usage du site, habitudes, artistes, juke-box, soirée,
  coulisses) et `noel_wrapped_me(token)` (ma carte). **Règle 1** : les coulisses (prises, participations) ne passent que par `noel_wrapped_takes`, filtré par `noel_wrapped_open` ; avant l'ouverture : aucune clé
  `backstage`, pas de « X t'a gâté » ; jamais d'euros ni de nombre par personne qui offre. Essai `supabase/tests/wrapped.sql` (échoue bien si on retire le garde-fou : vérifié).
  Page : télé = scènes pilotées par « Suivant » (`wrapped_scene`, action `next`/`prev` quand l'écran est « wrapped »), téléphone = carte perso (`#soiree` hors phase « soiree »), bouton « ✨ Ton Wrapped » sur l'accueil.
  `noel_soirees.phase = 'wrapped'` pour un groupe sans jeux (Jura) : crée la ligne de soirée à la main.
Pas fait : la carte « image » à partager (texte seulement), QR code, animations entre scènes, l'usage du site n'existe que depuis le 8 décembre (non affiché pour l'instant sur la télé : « Depuis le … »).

## Lot H : essai de bout en bout (19 décembre 2026)
`node design/essai/e2e-soiree.mjs` : 10 joueurs robots + administrateur jouent toute la soirée sur PGlite (missions, blind avec bonus, demi-seconde sur trois paliers, étoiles, qdlf, Pictionary, carnet, soupçons, clôture,
révélations, classement, podium, Wrapped, remise à zéro, charge). 125 contrôles dont les fuites : un joueur ne reçoit jamais la mission d'un autre, ni l'année / les noms du bonus, ni l'artiste ou l'alias de la demi-seconde,
ni le mot du Pictionary (sauf le dessinateur), ni la bonne personne des étoiles avant la fin, ni de coulisse du Wrapped avant l'ouverture, ni de montant.
Trois défauts trouvés et corrigés dans la migration `2027-01-29` : (1) demi-seconde : un palier fermé SANS gagnant envoyait la solution à tous les téléphones ; (2) étoiles : la date `date_fr` partait dans le contenu public même
sans `show_date` ; (3) une réponse mal formée (étoiles) levait une erreur serveur au lieu d'être fausse. Charge : lecture d'état 0,4 ms sur PGlite (sans réseau : à mesurer pour de vrai le 23).
Pas fait : contrôle visuel 390 px clair/sombre de tous les écrans, vraie répétition (voir `REPETITION-23.md`).

## Blind test en texte libre (23 décembre 2026)
Plus de choix à l'écran : champ libre (`noel_soiree_has`), titre et artiste comptés à part, 97 extraits officiels Apple Music lus en direct (`design/soiree/morceaux.mjs`, liste hors git),
volume égalisé (`tvLevel`), enchaînement avec classement tous les 5 (`chain`), réponses acceptées à la main par titre ou artiste. Migration `2027-01-29-noel-soiree` modifiée en place (appliquée nulle part).
Essayé sur le banc PGlite (télé 1920 × 1080, téléphone et télécommande 390 px) ; jamais sur de vrais téléphones ni à l'oreille.

## 0,1 seconde refait (23 décembre 2026)
Six paliers, une tentative chacun, artiste seul = la moitié, cases de couleur (`grid`, `left`, `mine` dans l'état), enchaînement automatique par la télé (`next` avec `step` et `item` :
jamais deux fois), `reveal_song`, « Pause », catalogue de recherche (`noel_soirees.catalogue`), révélation avec pochette et année. Vote de réécoute et `next_palier` retirés.
Migrations `2027-01-29-noel-soiree` et `2027-01-31-noel-soiree-plus` modifiées en place (appliquées nulle part).

## Le plus proche et Tous pareil (23 décembre 2026)
Fait : base (migration `2027-01-29-noel-soiree` modifiée en place, jamais appliquée ; recopiée dans `schema.sql`), télé (`site/tv-q.js`, `tv.css`), téléphone et télécommande (`site/soiree.js`), contenu (hors git).
Essais : `soiree-nombres.sql` et les quatre autres sur PGlite, `design/essai/e2e-soiree.mjs` (180 contrôles, aucune fuite), parties jouées à l'écran à 11 joueurs, mises en page vérifiées à 15.
Pas fait : jamais essayé sur de vrais téléphones ; rien d'appliqué sur le dev ni en production.
