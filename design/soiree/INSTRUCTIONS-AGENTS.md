# Soirée du 24 : cahier d'instructions pour les agents qui codent

Ce document dit QUOI construire, OÙ, dans quel ORDRE, et comment savoir que c'est FINI. Le contenu et les choix de Dorian
sont dans `design/soiree/PLAN.md` (source de vérité pour les règles des jeux) ; les règles du site sont dans `CLAUDE.md`
(à lire en entier avant toute ligne de code). En cas de conflit : CLAUDE.md (règles 1 à 7) > PLAN.md > ce document.

Date butoir : répétition générale sur le dev le 23 décembre 2026, mise en production le 24 au matin.
Tout doit pouvoir être SAUTÉ par Dorian le soir même : aucun jeu ne doit bloquer le suivant.

---------------------------------------------------------------------------------------------------------------------------------

## 0. Comment travailler

1. Lire `CLAUDE.md`, `design/soiree/PLAN.md`, puis ce document. Lire `design/wrapped/soiree.html` (démo du 3 décembre : moteur de
   scènes 1920×1080, confettis, réactions, animations ; à réutiliser, pas à réinventer).
2. Un lot (section 14) = un agent. Respecter les dépendances. Chaque lot livre : code, essais, une courte note dans
   `design/soiree/JOURNAL-LOTS.md` (ce qui est fait, ce qui ne l'est pas, comment tester).
3. Tout se fait sur le DEV d'abord (branche `dev`, `noel.dev.dorianlab.fr`). Rien en production sans l'accord de Dorian.
4. Les fonctions de la page sont GLOBALES (`site/index.html` fait ~740 Ko, sans build). Tout nouveau nom global commence par
   `soi` (téléphone, `site/soiree.js`) ou `tv` (télé, `site/tv.js`). Vérifier qu'un nom est libre : `grep -n "function soiNom" site/*`.
   (Piège déjà vécu : `personView` défini deux fois.)
5. Messages de commit en français, à l'image de l'historique. Aucun secret, aucun contenu des jeux dans git (voir 3.3).

## 1. Règles non négociables appliquées à la soirée

- Règle 1 (la surprise) :
  - En phase « soirée », les écrans de listes, cadeaux, « J'offre », « Pris par », colis… n'existent plus pour le groupe concerné.
  - Missions : jamais de mission qui touche aux cadeaux.
  - Wrapped : les « coulisses » (qui a pris quoi, quand, combien de prises par personne) d'une liste ne sont calculées et renvoyées
    qu'APRÈS l'heure d'ouverture de son propriétaire (section 11.3). Avant : la base ne renvoie rien, pas même un compteur.
  - Jamais d'euros dépensés par personne, même après l'ouverture.
  - Écran d'antenne : compteurs globaux seulement (« 6 missions accomplies »), jamais qui.
- Règle 3 (base fermée) : toute table RLS sans policy + `revoke all` pour `public, anon, authenticated` ; toute fonction
  `revoke` de `public` puis `grant execute` à `anon, authenticated` seulement si la page l'appelle. Les fonctions lues par le serveur
  seul : `grant execute … to service_role` et revoke du reste (voir la panne de `noel_thanks_get`).
- Règle 5 : tout texte venant de la base passe par `esc()`.
- Règle 6 : AUCUN audio téléchargé depuis YouTube ou ailleurs. L'audio vient de fichiers fournis par Dorian (section 3.4).
- Conventions de la base : fonctions `noel_*` renvoient du jsonb `{"ok":true,…}` ou `{"error":"…"}` sans lever d'exception ; la page
  traduit les erreurs (`MSG`). Nouvelles erreurs à ajouter à `MSG` : `soiree_off`, `not_player`, `closed`, `too_late`, `limit`.
- CSP (`server/main.ts`) : aucune nouvelle source externe. Pas de CDN : une petite bibliothèque (QR code) est recopiée dans `site/`
  avec sa licence (MIT), ou le QR est généré par un code maison.

## 2. Vue d'ensemble

Trois clients, une seule source de vérité (la base) :

| Client | Fichier | Qui | Rôle |
|---|---|---|---|
| Télé | `site/tv.html` + `site/tv.js` (nouveaux) | session de Dorian (administrateur) sur l'ordinateur branché à la télé | affiche, joue l'audio, anime |
| Téléphone joueur | `site/soiree.js` (nouveau, chargé à la demande par `index.html`, comme `fete.js`) | chaque joueur | répond, vote, dessine, enquête, réagit |
| Télécommande | même `site/soiree.js`, vue administrateur | téléphone de Dorian | pilote : suivant, sauter, valider, corriger |

La télé et la télécommande sont deux sessions du même compte (administrateur) : c'est permis (une session par appareil).
La télé n'a ni clavier ni souris pendant la soirée : tout se pilote depuis la télécommande ; la télé obéit à l'état en base.

## 3. Principes techniques

### 3.1 Synchronisation par état versionné (pas de WebSocket)
- La base garde UN état de soirée (jsonb) avec un numéro `v` qui augmente à chaque changement.
- Les clients interrogent `noel_soiree_state(p_token, p_v)` : réponse `{"same":true}` si rien n'a changé, sinon l'état PROJETÉ
  pour ce client (jamais les réponses avant la révélation, jamais la mission des autres…).
- Fréquences : télé 400 ms ; téléphones 1 s ; télécommande 700 ms ; pendant le Pictionary, la télé lit les traits toutes les 250 ms.
  Onglet caché : arrêt ; au retour (`visibilitychange`) : relecture immédiate, sans recharger la page.
- Charge attendue : ~12 clients, ~15 requêtes par seconde au plus : PostgREST et le relais du serveur suffisent.
  Le relais existant (`POST /rest/v1/rpc/noel_*`) suffit : AUCUNE nouvelle route serveur n'est nécessaire, sauf servir `tv.html`/`tv.js`
  (déjà couvert par le service des fichiers de `site/`, vérifier la mise en cache et la CSP de `tv.html`).

### 3.2 Le temps et la vitesse se mesurent sur le serveur
- Ouvrir une question pose `opened_at = clock_timestamp()` ; chaque réponse enregistre `at = clock_timestamp()`. Le bonus de vitesse
  se calcule en base (jamais d'après l'horloge du téléphone).
- La télé peut afficher un compte à rebours d'après `deadline_at` renvoyé par l'état, corrigé du décalage d'horloge
  (`server_now` renvoyé à chaque lecture).

### 3.3 Le contenu des jeux est secret et vit en base
- Questions, réponses, missions, mots du Pictionary, stars : JAMAIS dans `site/` (fichiers publics, lisibles par la famille dans le code
  source) ni dans git. Dorian les garde dans `design/soiree/contenu/*.json` (dossier ajouté à `.gitignore`) et les importe depuis la
  télécommande (écran Préparation, section 7.1). La base renvoie chaque élément au moment où il sert, et la bonne réponse au moment
  de la révélation seulement.

### 3.4 L'audio : fichiers locaux, lus par la télé seulement
- Écran « Préparation audio » de la télé : bouton « Choisir le dossier des morceaux » (`<input type="file" webkitdirectory multiple>`,
  et `showDirectoryPicker` si présent). Les fichiers sont copiés dans IndexedDB de CE navigateur (clé = nom du fichier), jamais envoyés
  au serveur. Le contenu importé désigne chaque morceau par son nom de fichier (`"file":"02-penitencier.mp3"`).
- Lecture : Web Audio (`AudioContext`, `decodeAudioData` une fois par morceau, tampons gardés en mémoire pour le jeu en cours).
  Extraits : `source.start(when, offset, duration)` avec fondu de 5 ms (GainNode) en entrée et en sortie. Précision : milliseconde.
- `startOffset` par morceau (« Une demi-seconde ») : détection automatique du premier échantillon dont l'amplitude dépasse -40 dBFS
  (fenêtre glissante de 10 ms), réglable à la main dans la préparation (curseur + « écouter 0,1 s »), enregistré avec le contenu.
- Déverrouillage : écran d'accueil de la télé « 🔊 Tester le son et démarrer la soirée » (un clic = `audioCtx.resume()` + bip).
- Volume : un GainNode maître ; Muet / Doux (35 %) / Normal (100 %) piloté par l'état (`vol`).
- Musique d'ambiance de l'antenne : fichiers marqués `"ambiance":true`, en boucle aléatoire, coupés en fondu (1 s) au début d'un jeu.
- Vérification au démarrage : la télé liste les fichiers attendus par le contenu et signale les manquants (en rouge, sur la télé
  ET la télécommande).

## 4. Base de données : migration `supabase/migrations/2027-01-29-noel-soiree.sql`

En-tête comme les autres migrations (but, ordre, « dev d'abord », « migration AVANT la page »). À appliquer en `noel_owner`, une
transaction, après `pg_dump -Fc`. Recopier à la fin de `schema.sql`. Ces tables ne sont pas des données de liste : pas de journal,
sauf mention ; elles peuvent être vidées entre deux répétitions par `noel_soiree_reset` (administrateur).

### 4.1 Tables (toutes fermées : RLS, aucune policy, revoke)
- `noel_soirees` : `id`, `group_id` (→ noel_groups), `phase` (`off|teaser|soiree|wrapped`), `state` jsonb, `v` bigint,
  `teaser_at`, `created_at`, `updated_at`. Une ligne par groupe au plus (unique `group_id`).
- `noel_soiree_players` : `id`, `soiree_id`, `label` (« Bouba & Emma » pour un binôme), `members` bigint[] (1 ou 2 comptes),
  `active` bool, `last_seen`. Dorian (administrateur) n'est jamais joueur. Un compte n'appartient qu'à un joueur par soirée.
- `noel_soiree_items` : `id`, `soiree_id`, `game` (`blind|demi|stars|qdlf|picto`), `ord`, `payload` jsonb (ce que les joueurs peuvent
  voir : choix proposés, indices…), `secret` jsonb (bonne réponse, alias, nés cette année-là, mot à dessiner…), `skipped` bool.
- `noel_soiree_answers` : `item_id`, `step` (palier ou sous-question : `main`, `bonus`, `p0`…`p7`), `player_id`, `value` jsonb,
  `at` timestamptz, `correct` bool, `points` int. Unique (`item_id`, `step`, `player_id`) sauf Pictionary et demi-seconde
  (une réponse par palier : unique avec le palier dans `step`).
- `noel_soiree_points` : registre de TOUS les points : `player_id`, `delta`, `kind` (`answer|speed|remontee|bonus|mission|discret|
  carnet|picto_drawer|manual`), `item_id` null, `note`, `at`. Le score d'un joueur = somme de ses lignes. Aucune mise à jour : on ajoute.
- `noel_soiree_missions` : `id`, `soiree_id`, `text` (avec `{cible}` éventuel), `level` (`facile|moyen|difficile`), `decoy` bool
  (leurre pour le carnet), `public_text` (texte du carnet, cible masquée : « Faire dire « bûche » à quelqu'un »).
- `noel_soiree_assign` : `player_id` (unique), `mission_id`, `target_member` null, `done_at`, `note` (≤ 140 car.), `replaced` int.
- `noel_soiree_guesses` : `guesser_id`, `target_id`, `mission_id`, `at`. Au plus 2 lignes par (guesser, target). Fermé à `carnet_closed`.
- `noel_soiree_strokes` : `item_id`, `seq` bigserial, `data` jsonb (traits normalisés 0..1, couleur, épaisseur), `undo` bool.
- `noel_soiree_reacts` : `player_id`, `emoji`, `at` (purge > 10 min ; limite 3 par seconde et par joueur).
- `noel_groups.opens_at` timestamptz null (NOUVELLE colonne) : heure d'ouverture des cadeaux du groupe (TUC : 2026-12-25 00:00 Paris).

### 4.2 Fonctions pour la page (token d'abord ; `noel_auth(p_token)` comme partout)
Joueurs (et télécommande) :
- `noel_soiree_state(p_token, p_v)` : état projeté (section 5.2) + `me` (mon joueur, mon score, mon rang, l'écart avec le joueur de
  devant, ma réponse à l'élément en cours, ma flamme 🔥) + `server_now`.
- `noel_soiree_answer(p_token, p_item, p_step, p_value)` : refuse si l'étape n'est pas ouverte (`closed`), si déjà répondu, si hors délai.
  Calcule `correct` et les points EN BASE (section 9), sauf Pictionary et « Qui dans la famille » (section 8).
- `noel_soiree_catalogue(p_token)` (0,1 seconde : titres proposés en tapant), `noel_soiree_draw(p_token, p_item, p_points jsonb)` (dessinateur seul),
  `noel_soiree_draw_undo(p_token, p_item)`, `noel_soiree_strokes(p_token, p_item, p_after)` (télé et téléphones).
- `noel_soiree_mission(p_token)` : MA mission (texte avec la cible en clair), `done_at`, `note`.
- `noel_soiree_mission_done(p_token, p_done bool, p_note)` : marquer / démarquer « accomplie » (jusqu'à la fermeture).
- `noel_soiree_carnet(p_token)` : la liste des `public_text` (vraies + leurres, ordre aléatoire STABLE par joueur), les autres joueurs,
  mes soupçons. `noel_soiree_guess(p_token, p_target, p_mission, p_on bool)` : ≤ 2 par cible, jamais sur soi.
- `noel_soiree_react(p_token, p_emoji)` : 5 emojis permis (👏 😂 🔥 😮 🎄), liste fermée en double avec la page.
Administrateur seulement (`me.admin`, sinon `denied`) :
- `noel_soiree_setup(p_token, p_group, p_content jsonb)` : importe joueurs, binômes, éléments, missions (remplace ce qui n'a pas servi).
- `noel_soiree_phase(p_token, p_group, p_phase)`, `noel_soiree_control(p_token, p_group, p_action, p_args jsonb)` : TOUTES les actions de
  la télécommande (section 7). Chaque action incrémente `v`.
- `noel_soiree_points_fix(p_token, p_player, p_delta, p_note)` (kind `manual`), `noel_soiree_validate(p_token, p_item, p_step, p_player)`.
- `noel_soiree_assign_missions(p_token, p_mode)` (`hasard` selon le niveau de chaque joueur, ou liste fournie), 
  `noel_soiree_replace_mission(p_token, p_player)`.
- `noel_soiree_admin_view(p_token)` : tout (réponses, missions, qui n'a pas répondu) pour la télécommande et la télé.
- `noel_soiree_reset(p_token, p_group)` : remet à zéro (répétitions). Refusé quand `phase = soiree` sans `p_force`.
- `noel_wrapped(p_token, p_group)` (télé, section 11) et `noel_wrapped_me(p_token)` (carte perso, section 11.4).
- `noel_faces` (ou `noel_home`) renvoie en plus `soiree: {phase, group, teaser_at, label}` pour les groupes de la personne, afin que la
  page bascule. Redéfinir par une COPIE EXACTE de la dernière version + ce champ (ne rien casser ; comparer avant/après).

### 4.3 Essais
- `supabase/tests/soiree.sql` (PGlite, comme les autres) : droits (anon ne lit rien, un joueur ne voit pas la mission d'un autre, ne voit
  pas la réponse avant la révélation, ne peut pas piloter) ; une partie complète de blind test (vitesse, bonus de naissance à deux
  bonnes réponses, remontée) ; demi-seconde (paliers, majorité de réécoute, +2 au plus rapide) ; carnet (≤ 2, plafond +40) ; règle 1 du
  Wrapped (avant `opens_at` : aucune coulisse, après : oui ; jamais d'euros par personne). L'essai doit échouer sans la migration.
- `design/essai/e2e-soiree.mjs` sur le modèle de `e2e-merci.mjs` : vrai serveur Deno + PGlite + faux PostgREST, 10 « robots » joueurs
  qui répondent au hasard avec des délais réalistes, une télé et une télécommande simulées ; joue la soirée entière en accéléré et
  vérifie qu'aucune étape ne bloque, que les scores du registre sont cohérents, qu'aucune réponse ne fuit dans l'état des joueurs.

## 5. Machine à états

### 5.1 Phases (par groupe)
`off` → `teaser` → `soiree` → `wrapped` → `off`. Seul l'administrateur change de phase. Chaque phase est prévisualisable par Dorian
(« Voir le site comme… », `asMode`, existant) sans être ouverte aux autres.

### 5.2 État de la soirée (`noel_soirees.state`), forme
```json
{
  "screen": "antenne | repas | transition | game | classement | reveal | podium | wrapped",
  "vol": "muet | doux | normal",
  "program": [{"key":"blind","title":"Blind test","at":"20:05","done":false,"skipped":false}],
  "game": {"kind":"blind","item":42,"step":"main | answer | bonus | bonus_answer | p0..p7 | drawing | found",
           "opened_at":"…","deadline_at":"…","replays":0},
  "carnet_closed": false,
  "reveal": {"player":7,"stage":"mission | result | detectives"},
  "wrapped_scene": 0,
  "x2": false
}
```
Projection pour un joueur : on retire `secret`, les réponses des autres, la mission des autres, les compteurs nominatifs ; on ajoute ce
dont son écran a besoin (choix du QCM, sa propre réponse, le mot à dessiner s'il est dessinateur).
Projection pour la télé : tout SAUF le mot du Pictionary (la télé est dans la pièce) et les missions avant leur révélation.

## 6. Téléphone joueur (`site/soiree.js`)

### 6.1 Bascule de l'application (`index.html`, petit ajout)
- Si `faces.soiree.phase` vaut `soiree` pour un groupe de la personne et qu'elle n'est pas administrateur : `render()` n'affiche plus
  QUE la soirée (chargement à la demande de `soiree.js`, comme `fete.js`). Barre du bas remplacée : Jouer · Ma mission · Carnet ·
  Classement. Les adresses `#liste`, `#offre`, `#ajout`… redirigent vers `#soiree`.
- Désactiver pendant `soiree` : fenêtres d'arrivée (`arriveMaybe` : Quoi de neuf, Depuis ta dernière visite, bêta), musique des listes,
  conseils (`nudgeMaybe`), rafraîchissement `tick` des listes. `tick` continue pour la soirée via sa propre boucle.
- `teaser` : le site reste normal ; l'accueil affiche une carte en haut (« 🎉 Ce soir : la Soirée TUC », compte à rebours vers
  `teaser_at`, « 🔒 Ta mission arrive à l'apéro », 2-3 indices tournants). Bandeau « 🎉 Rejoindre la soirée » en haut du site quand la
  phase est `soiree` et que la personne est sur un autre écran.
- `wrapped` : barre du bas = Ma carte · Classement final · Revenir aux listes (le reste du site revient).
- Mode simple : la soirée s'affiche aussi, en gros caractères (police ≥ 20 px, boutons ≥ 64 px), sans animation superflue.

### 6.2 Écrans « Jouer » (suivent l'état, sans action de la personne)
- Antenne / repas : ma place, mon écart (« 5e · à 4 points de Mathis »), ma flamme, la prochaine épreuve, les 5 boutons de réaction.
- Transition : « Prochaine épreuve : … 📱 Prépare-toi ! ».
- Blind test : champ libre « Titre, artiste, ou les deux », essais illimités, badges Titre / Artiste qui s'allument aussitôt (jamais la réponse) ; bonus naissance :
  grille des prénoms (photos des visages), 1 choix.
- Demi-seconde : champ texte avec suggestions dès 2 lettres (liste `payload.suggest` : titres du jeu + leurres, normalisés),
  « Envoyer », « 🔁 Réécouter » (vote, une fois par palier), état du palier (« 0,25 s · réponse envoyée »).
- Stars : grille des prénoms. « Qui dans la famille » : grille des prénoms (je peux me choisir), pas de points.
- Pictionary : si je dessine : le mot, un canvas plein écran (`touch-action:none`, 3 couleurs, 2 épaisseurs, « ↶ Annuler », « 🗑 Effacer »),
  chrono ; sinon : champ texte (« Ta réponse ») ; je ne vois PAS le dessin sur mon téléphone (on regarde la télé).
- Révélations / podium / wrapped : boutons de réaction + « Regarde la télé 📺 ».
- Toujours : ne jamais redessiner un champ pendant la saisie (`typing()` existant) ; reconnexion silencieuse ; état « Hors ligne,
  je réessaie… » discret.

### 6.3 « Ma mission »
- Carte à révéler en restant appuyé (500 ms, carte floutée sinon ; se refloute à 10 s ou en quittant l'écran).
- « ✅ C'est fait ! » + petite phrase facultative ; « Je me suis trompé » pour annuler. Rappel : « Personne ne doit voir ton écran ».

### 6.4 « Carnet d'enquête »
- Une ligne par autre joueur (visage, prénom) ; toucher → liste des missions possibles (`public_text`), cocher jusqu'à 2.
- « Tes soupçons restent secrets jusqu'aux révélations. » Après `carnet_closed` : lecture seule, « Carnet fermé ».

### 6.5 « Classement »
- Le classement complet en direct, ma ligne surlignée, flammes 🔥, écarts. Pas de détail des points des autres.

## 7. Télécommande (vue administrateur de `soiree.js`, `#soiree` sur le téléphone de Dorian)

Barre fixe en haut : écran en cours, « ⏭ Suivant », « ⏸ Antenne », volume (Muet/Doux/Normal), « 7/10 ont répondu » + prénoms des
retardataires (jamais sur la télé). Menu ☰ :
- Programme : réordonner, SAUTER un jeu ou une manche, décaler (les heures prévues se recalculent).
- Jeu en cours : ouvrir / fermer la réponse, révéler, « Réécouter », « Palier suivant », « Valider la réponse de X » (liste des réponses
  reçues, utile en demi-seconde et Pictionary), passer l'élément.
- Points : « + / − » sur un joueur avec une note (kind `manual`), historique du registre.
- Missions : liste complète (qui a quoi, accomplie ?), « Remplacer la mission de X » (discret : le joueur reçoit une nouvelle carte),
  « Fermer le carnet », lancer les révélations (joueur par joueur, 3 étapes).
- Phases : teaser / soirée / wrapped / off, avec confirmation ; « Remettre à zéro » (répétitions seulement, double confirmation).
- Toutes les actions passent par `noel_soiree_control` ; boutons ≥ 56 px ; aucune action destructive sans confirmation.

### 7.1 Écran « Préparation » (télécommande ou ordinateur, administrateur)
- Importer `contenu.json` (format section 12), afficher les contrôles : joueurs sans compte, morceaux sans fichier, stars sans date,
  missions sans cible possible. Bouton « Attribuer les missions » (hasard par niveau / liste de Dorian), aperçu de qui a quoi.
- Prévisualiser chaque jeu sur la télé sans compter de points (`state.preview = true`).

## 8. Télé (`site/tv.html`, `site/tv.js`)

- Scène fixe 1920×1080 mise à l'échelle (reprendre `fit()` de la démo), polices du site (Fraunces, Figtree), festif mais lisible de loin
  (texte ≥ 40 px, réponses ≥ 64 px). Fond animé discret (flocons, grain), `prefers-reduced-motion` respecté.
- Démarrage : connexion (session de Dorian), « Préparation audio » (3.4), « 🔊 Tester le son et démarrer la soirée ».
- Écrans pilotés par `state.screen` :
  - Antenne : cartes qui tournent toutes les ~15 s : programme (fait ✓, prochaine épreuve, heures), compte à rebours (prochaine
    épreuve, minuit), surprises verrouillées 🔒 avec indice, classement en direct (podium, flammes), qui est connecté, compteurs des
    missions (globaux), mises en bouche anodines du Wrapped (jamais de coulisses), petit QR code « Rejoindre » dans un coin.
  - Repas : même chose en plus sombre et lent (horloge, flocons, compte à rebours vers minuit, compteur discret des missions).
  - Transition : titre de l'épreuve en grand, règles en 2 lignes, « 📱 Préparez vos téléphones ! ».
  - Jeux : section 9. Classement : après CHAQUE question, 3-4 s : barres qui glissent, flèches ↑↓, « +12 », couronne 👑, flammes 🔥.
  - Révélations, podium (top 3 + un titre pour chacun), Wrapped : sections 10 et 11.
- Réactions : les emojis reçus (`noel_soiree_reacts`) flottent depuis le bas avec le visage de l'envoyeur (voir `react()` de la démo),
  pendant antenne, repas, révélations, podium, Wrapped ; jamais pendant une question (distraction).
- Résilience : si la lecture de l'état échoue, la télé garde le dernier écran et réessaie ; un rechargement de la page reprend au bon
  endroit (l'état est en base, l'audio en IndexedDB).

## 9. Les jeux : règles et points (implémentés EN BASE)

Constantes (une seule source : la migration, recopiées dans `soiree.js` pour l'affichage) :
`BASE = 10`, `SPEED_MAX = 5`, `X2` après le plat (multiplie base + vitesse), `REMONTEE = 0.5` sur la base (pas la vitesse),
appliquée aux 3 derniers du classement AU MOMENT de l'ouverture de la question (ex æquo inclus ; jamais plus de 4 joueurs).
Simulation de référence (PLAN.md) : le plus faible ne gagne jamais, un bon joueur parti en retard revient sur le podium 31 % du temps.

### 9.1 Blind test (`blind`)
- Élément : `payload {}`, `secret {title, artist, titles[], artists[], year, born:[member ids], file, start, len, art}` (`titles` / `artists` = noms acceptés).
- Déroulé : `main` (30 s, texte libre, plusieurs essais) → `answer` (pochette, titre, artiste SANS l'année ; le morceau tourne en boucle jusqu'à « Suivant ») → si `born` non
  vide : `bonus` (« 🎂 Quelqu'un est né l'année de sortie de cette chanson… Qui ? », 15 s) → `bonus_answer` (la ou les personnes + l'année).
- Reconnaissance : `noel_soiree_has` (groupes de mots du texte, tolérance selon la longueur). `game.finders [{player,title,artist}]` : qui a trouvé quoi, jamais la réponse ; `game.mine`.
- Points : titre 5 + artiste 5, vitesse 3 + 2 au plus ; bonus naissance `BASE` sans vitesse. Accepter à la main : `noel_soiree_validate(…, 'title'|'artist', joueur)`, même après la révélation.
- `next` avec `{"chain":true}` : enchaîne sur le morceau suivant, classement tous les 5.
- Ne jamais afficher l'année avant `bonus_answer`, ni combien d'éléments ont un bonus.

### 9.2 0,1 seconde (`demi`)
Règles actuelles : `PLAN.md`, « 0,1 seconde » (refait le 23 décembre 2026 : six paliers `p0` à `p5`). Ce qui suit ailleurs dans ce cahier sur les 8 paliers, le vote de
réécoute (`noel_soiree_replay_vote`), `payload.suggest` et « Palier suivant » (`next_palier`) est dépassé.

### 9.3 « Cette star est née le même jour que… » (`stars`, après le plat ×2)
- `payload {name, clues:[2-3 indices], date_fr:"12 mars"}` (date affichée ou non : réglage `show_date`), `secret {members:[ids]}`.
  Pas de photo de star (choix de conception). Vote 20 s, points base + vitesse ×2.

### 9.4 « Qui dans la famille… ? » (`qdlf`, sans points)
- Question drôle, vote 15 s (on peut se choisir), résultats en barres animées avec visages. Résultats gardés pour les Lutins d'Or.

### 9.5 Pictionary (`picto`, ×2)
- 5-6 manches ; le dessinateur est tiré parmi ceux qui n'ont pas encore dessiné (ou choisi par Dorian) ; mot de `secret.word`.
- Chrono 50 s. Le téléphone du dessinateur envoie les traits par paquets toutes les ~150 ms ; la télé les dessine en direct en grand.
- Les autres tapent : correspondance comme 9.2. Points : `BASE` + vitesse sur 50 s pour chaque joueur qui trouve ; le dessinateur
  gagne 4 points par joueur qui trouve, 20 au plus (avant ×2). Dorian peut valider une réponse à la main.
- La télé n'affiche JAMAIS le mot avant la fin de la manche.

### 9.6 Le plus proche (`proche`) et Tous pareil (`pareil`) (23 décembre)
Étapes `main` → `answer` → fini. Réponse `noel_soiree_answer` : `{"n": nombre}` ou `{"text": "…"}` (40 car.), toujours `{"ok":true}` (jamais juste / faux). En `main`, l'état ne donne que `in` (qui a
répondu), `left` et `mine`. En `answer` : `pts`, `solution` {answer, fact, rows} ou `groups` [{label, players, hide}]. Télécommande : `merge` {from, to}, `regroup`, `hide_group` {k, on} (clés `k`
visibles dans `noel_soiree_admin_view` seulement). Télé : `site/tv-q.js`. Le téléphone attend la fin de la révélation de la télé avant de dire le résultat. Essai : `supabase/tests/soiree-nombres.sql`.
Contenu (§12) : `"proche": [{"q","answer","unit","fact","year"}]` (`year` vrai = affiché sans espace), `"pareil": [{"q","groups":[["Libellé","synonyme",…]]}]`.

## 10. Missions, carnet, révélations

- Attribution avant l'arrivée (préparation) : chaque joueur une mission adaptée à son niveau ; les cibles `{cible}` sont tirées parmi les
  joueurs présents, chaque joueur au plus une fois cible, jamais sa propre cible. Bouba : mission en portugais possible (texte libre).
- Carnet : vraies `public_text` + ~6 leurres, ordre aléatoire stable par joueur ; 2 soupçons au plus par cible ; fermeture par Dorian
  (au dessert) ou automatiquement à `carnet_close_at`.
- Points (calculés à la clôture, avant les révélations, mais révélés au fil des révélations) : mission accomplie +30 ; accomplie et
  aucun soupçon juste sur ce joueur +15 ; carnet +8 par bonne réponse, plafonné à +40. Pas de remontée sur ces points. À la confiance :
  « accomplie » déclarée suffit (aucune preuve, aucun vote).
- Révélations (télé, pilotées) pour chaque joueur, 3 étapes : 1. sa mission (texte avec la cible) ; 2. accomplie ✅ ou non ❌ + sa petite
  phrase ; 3. qui l'avait démasqué (visages qui apparaissent un par un) ou « 🕵️ Personne ! +15 ». Ordre : du moins bien classé au mieux
  classé (suspense). Puis classement final animé, podium : top 3 et un titre pour CHACUN (calculés : Meilleur enquêteur, Agent fantôme,
  Éclair du buzzer (vitesse moyenne), Picasso de la soirée (dessinateur le plus trouvé), Roi du 0,1 s, Remontée de la soirée…).

## 11. Wrapped

### 11.1 Données (`noel_wrapped(p_token, p_group)`, administrateur, calculé en base)
Période : saison en cours (depuis `noel_season_start(now())`, ou depuis le 1er novembre). Membres : ceux du groupe.
- On rembobine : idées ajoutées (non retirées), photos, stickers posés (taille de `style.s`), réactions (`noel_list_reactions` +
  `noel_style_likes`), commentaires ; première idée de la saison (qui, quoi, date-heure) et dernière avant le 24 ; mot le plus fréquent
  dans les noms de cadeaux (mots vides français exclus, ≥ 4 lettres) ; idée la plus chère et la plus modeste (prix indicatif).
- Usage (`noel_usage`, disponible depuis le 8 décembre, À AFFICHER honnêtement « depuis le 8 décembre ») : heure de pointe de la famille
  (visites par heure, heure de Paris) ; 🦉 couche-tard (visite la plus tardive entre 0 h et 5 h, sinon la plus tardive) ; 🐓 lève-tôt ;
  🏃 marathonien (somme des secondes d'écran). Jamais QUELLE liste a été regardée.
- 🔁 L'indécis : nombre de modifications de ses propres cadeaux (`noel_journal`, `tbl = 'noel_gifts'`, `op = 'update'`, regroupé par
  propriétaire ; JAMAIS les tables de prises). 🗑️ Le grand ménage : idées retirées (`removed_at`).
- Les artistes : liste la plus décorée (score = nombre de stickers + clés de style remplies), thème le plus choisi, sticker emoji le plus
  posé, emoji de réaction le plus envoyé, musiques des listes (`style.mu` : titre seulement ; la télé ne joue PAS YouTube pendant le
  Wrapped : afficher le titre).
- Juke-box : depuis le contenu importé (chansons de naissance + prénoms).
- Coulisses, SEULEMENT pour les listes dont le propriétaire a passé son heure d'ouverture (11.3) : course des lutins (nombre de prises
  et participations par jour et par LISTE), premier cadeau pris de la saison (cadeau, liste, qui, quand), prise la plus rapide après
  l'ajout, prise la plus tardive, nombre de participations à plusieurs. Des nombres, jamais d'euros.
- Soirée : champion, titres, « Qui dans la famille » marquants, « 🤯 trouvé à 0,1 s ».

### 11.2 Scènes (télé, pilotées par « Suivant »)
Reprendre le moteur et le style de `design/wrapped/soiree.html` (scènes, `H()`, `countUp`, confettis). Ordre : On rembobine (3-4 scènes)
→ Les artistes → Juke-box (frise des années) → Coulisses (course des lutins, premières/dernières prises) → Lutins d'Or → Merci / fin.
~20 minutes. Les missions et le podium ont déjà eu lieu au dessert : le Wrapped peut y faire un clin d'œil, pas les rejouer.
Groupe Jura : même fonction, version courte (On rembobine + Artistes + Coulisses après son `opens_at`), sans jeux.

### 11.3 Garde-fou de la règle 1 (obligatoire, en base)
`noel_wrapped_open(owner)` = vrai si `now() >=` le PLUS TARDIF des `opens_at` des groupes du propriétaire (null ⇒ faux, sauf après le
26 décembre où la règle « Liste toute l'année » s'applique déjà). Toute coulisse sur la liste d'un propriétaire passe par ce test. Essai
dédié dans `soiree.sql`. Ne jamais compter « combien de cadeaux X a pris » pour une personne dont la liste n'est pas encore ouverte.

### 11.4 Carte perso (`noel_wrapped_me(p_token)`, phase `wrapped` et après)
Mes chiffres (idées, déco, stickers, réactions reçues, mon titre de la soirée, ma place, ma chanson de naissance), et, seulement si ma liste
est ouverte (11.3), « Cette année, Léa, Hugo et Papi t'ont gâté » (prénoms, sans montants). Écran vertical type « story », 5-6 cartes,
boutons ← →, « Garder » (capture via canvas, facultatif).

## 12. Format du contenu importé (`design/soiree/contenu/contenu.json`, hors git)
```json
{
  "group": "TUC",
  "opens_at": "2026-12-25T00:00:00+01:00",
  "players": [{"label":"Bouba & Emma","members":["bouba","emma"]}, {"label":"Mathis","members":["mathis"]}],
  "levels": {"bouba":"facile","lilly":"facile","stephane":"difficile"},
  "program": [{"key":"blind","at":"20:00"},{"key":"demi","at":"20:20"},{"key":"repas"},
              {"key":"stars","at":"22:15","x2":true},{"key":"qdlf","x2":true},{"key":"picto","x2":true},
              {"key":"reveal","at":"23:30"},{"key":"cadeaux","at":"00:00"},{"key":"wrapped"}],
  "blind": [{"file":"https://audio-ssl.itunes.apple.com/…m4a (ou un fichier local)","start":0,"len":30,"title":"Le pénitencier","artist":"Johnny Hallyday",
             "titles":[],"artists":["johnny"],"art":"https://…mzstatic.com/…","year":1970,"born":["prenom1","prenom2"]}],
  "demi": [{"file":"d1-alexandrie.mp3","offset":null,"title":"Alexandrie Alexandra","artist":"Claude François",
            "aliases":["alexandrie alexandra","claude francois","cloclo"]}],
  "suggest_decoys": ["Le Lac du Connemara", "…"],
  "stars": [{"for":"johanne","name":"…","clues":["…","…"],"date":"12-11"}],
  "qdlf": ["Qui a le plus de chances de se perdre avec un GPS ?"],
  "picto": ["bonhomme de neige", "renne", "…"],
  "missions": [{"text":"Faire dire « bûche » à {cible}","public":"Faire dire « bûche » à quelqu'un","level":"moyen"},
               {"text":"…","public":"…","level":"facile","decoy":true}],
  "ambiance": ["a1.mp3","a2.mp3"]
}
```
Les membres sont désignés par leur identifiant de connexion ; l'import les résout et signale les inconnus.

## 13. Accessibilité et confort
- Téléphone : texte ≥ 18 px (≥ 20 en mode simple), zones de toucher ≥ 48 px (≥ 64 en mode simple), contraste AA, une action par écran.
- Télé : lisible à 4 mètres ; jamais d'information qui ne passe que par la couleur.
- Animations : `prefers-reduced-motion` ⇒ fondus seulement.

## 14. Découpage en lots (un agent par lot)

| Lot | Contenu | Dépend de | Fichiers |
|---|---|---|---|
| A. Base | migration complète (4), `noel_faces` + soiree, essais SQL, `schema.sql`, MSG | — | `supabase/migrations/2027-01-29-noel-soiree.sql`, `supabase/tests/soiree.sql`, `supabase/schema.sql` |
| B. Moteur client | boucle d'état, projection, reconnexion, bascule de l'app (6.1), squelette des écrans joueur et télécommande | A (signatures) | `site/soiree.js`, petit ajout `site/index.html` |
| C. Télé | `tv.html`/`tv.js` : scène, préparation audio, Web Audio, antenne, repas, transitions, classement animé, réactions, QR | A, B | `site/tv.html`, `site/tv.js`, `server/main.ts` (CSP si besoin) |
| D. Blind test + Demi-seconde | 9.1, 9.2 (base, téléphone, télé, télécommande) | A, B, C | les trois |
| E. Missions | 6.3, 6.4, 10 (attribution, carnet, révélations, podium, titres) | A, B, C | les trois |
| F. Après le plat | 9.3, 9.4, 9.5 (Pictionary en direct) | A, B, C | les trois |
| G. Wrapped | 11 (données + scènes + carte perso + Jura) | A, C | migration (fonctions wrapped), `tv.js`, `soiree.js` |
| H. Essais et répétition | `e2e-soiree.mjs`, robots, contrôle 390 px clair/sombre, essai de charge, check-list du 23 | tous | `design/essai/` |

Ordre conseillé : 20 décembre A puis B et C en parallèle ; 21 décembre D et E ; 22 décembre F et G ; 23 décembre H + répétition générale.
Si le temps manque, sauter dans cet ordre : F (Pictionary, puis qdlf), carte perso de G, mode repas, QR code. Ne jamais sauter A, B, C,
D (blind test), E, et le garde-fou 11.3.

## 15. Définition de « fini » (par lot)
- Essais SQL qui passent sur PGlite et ÉCHOUENT sans la migration ; `deno check server/main.ts` ; essais existants de « Vérifier avant de
  pousser » (CLAUDE.md) toujours verts.
- Page contrôlée à 390 px en clair et en sombre (téléphone), et à 1920×1080 (télé), sans erreur de console ni défilement horizontal.
- Aucune réponse, mission d'un autre ou coulisse non ouverte visible dans les réponses réseau d'un joueur (vérifié par `e2e-soiree.mjs`).
- Note dans `JOURNAL-LOTS.md`.

## 16. Répétition générale (23 décembre, sur le dev)
1. Copie fraîche des données de production sur le dev (procédure CLAUDE.md, sessions effacées).
2. Import du vrai contenu, chargement des vrais fichiers audio sur l'ordinateur de la télé, test du son sur la vraie télé.
3. 3 ou 4 vrais téléphones + robots pour compléter à 10 : une manche de chaque jeu, une mission, une révélation, 3 scènes du Wrapped.
4. Mesurer : délai télé → téléphone (< 1,5 s), précision du palier 0,1 s (à l'oreille + enregistrement), batterie, Wi-Fi.
5. Remise à zéro (`noel_soiree_reset`), puis message aux joueurs pour se connecter au site avant le 24 (texte proposé à Dorian).

## 17. Mise en production (24 décembre au matin, avec l'accord de Dorian)
`vps_overview` → sauvegarde `pg_dump -Fc` + `--column-inserts` relue → répétition de la migration et de `soiree.sql` sur une copie
`noel_essai` → migration en `noel_owner` → page (`git push origin main:vps-migration`, redéploiement) → `/healthz` → import du contenu en
production → phase `teaser` quand Dorian le décide → entrée en haut de `~/Developer/vps-infra/JOURNAL.md`. Mettre à jour `CLAUDE.md`
(section « Soirée du 24 ») avec ce qui a été réellement fait.

## 18. Encore à fournir par Dorian
Dates d'anniversaire (jour, mois) ; fichiers audio + liste finale ; chanson de naissance de Bouba ; liste des missions ;
questions de « Qui dans la famille… ? » ; mots du Pictionary ; heures prévues du programme.
