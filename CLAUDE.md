# Liste de Noël famille : consignes pour l'IA

Site d'une seule page pour les listes de cadeaux de la famille de Dorian : `https://noel.dorianlab.fr` (Coolify sur son VPS, serveur Deno + PostgreSQL).
Public : famille, y compris peu à l'aise avec le numérique, surtout sur téléphone. Langue : français. Demande constante de Dorian : TRÈS simple,
pour créer sa liste comme pour choisir sur celles des autres ; festif mais discret.

Ce fichier décrit l'état actuel (2 décembre 2026). L'ancienne version (code famille / propriétaire, prix vérifiés, comparateurs, radar Dealabs,
balayage Google, extension de navigateur) est supprimée : elle reste dans l'historique git (commit `e7f3826` et avant) et dans `archive/`
(`archive/index-v1-prix.html`, `archive/extension/`). Ne pas la remettre sans demande de Dorian.

## Règles à ne jamais enfreindre
1. **La surprise.** Sur SA propre liste, aucune donnée de réservation ni de participation : ni champ, ni compteur, ni ordre, ni réponse différente
   (`noel_take` répond pareil pour un cadeau libre ou pris). Seules exceptions, voulues par Dorian : une fois le 26 décembre passé, ce qui avait été pris
   AVANT disparaît de la liste et passe dans « Déjà reçus » (voir « Liste toute l'année »). « Je l'ai déjà reçu » est fait par la personne elle-même
   (ou qui gère sa liste), jamais par ceux qui offrent, et répond pareil pour un cadeau libre ou pris. Rien d'autre sur la saison en cours.
2. **Ne jamais perdre une liste.** Jamais de `delete` sur `noel_gifts` ni `noel_members` (des déclencheurs le refusent) ; retirer = `removed_at`
   (corbeille dans la page), supprimer un compte = `removed_at` (restaurable). `noel_journal` garde l'état d'avant (jamais exposé : règle 1).
   Toute nouvelle table de données de liste doit être journalisée. Sauvegarde : `--column-inserts` obligatoire. Procédures : `deploy/RESTAURER.md`.
3. **Base fermée.** Toute table : RLS, aucune policy, `revoke all` pour `anon` et `authenticated`. Toute fonction : `revoke` de `public`, puis `grant`
   explicite si la page l'appelle. Le serveur ne relaie que `POST /rest/v1/rpc/noel_*` (`/rest/v1/<table>` → 403) et refuse `noel_photo_get`
   (clé de service seulement).
4. **Secrets.** Aucun code, jeton, clé ni mot de passe dans le dépôt, un commit, une issue ou un message. Les secrets (`GEMINI_API_KEY`,
   `SERPAPI_KEY`, JWT…) se posent dans Coolify par Dorian. La clé « anon » est injectée dans la page par le serveur (publique par conception).
5. **Texte et liens.** Échapper tout texte venant de la base (`esc()`) ; liens `http(s)` seulement, images `https` seulement.
6. **Pas de contournement.** Un site qui bloque (mur anti-robots, 403, 429) n'est jamais contourné : ni faux navigateur, ni navigateur sans tête,
   ni service tiers. En-tête honnête `NoelFamille/1.0`. Fnac refuse : on n'insiste pas. Outil « URL context » de Gemini : REFUSÉ par Dorian.
7. **Créations originales.** Les thèmes « inspirés » (galaxie, sorciers, super-héros…) n'utilisent aucun nom, logo, image ni police d'une œuvre.

## Comptes et accès
- Compte = identifiant créé par l'administrateur (Dorian) + code à 4 chiffres. Session par jeton (`localStorage` `session`). Blocage après
  5 codes faux (15 min, puis 1 h, puis 24 h). Chacun change son code (`#code`).
- Première connexion par prénom (migration `2026-12-06-noel-prenom`) : le même lien `noel.dorianlab.fr` pour tous, écran « Ton prénom ». Compte jamais
  activé (`noel_is_new` : ni administrateur, ni supprimé, ni profil enfant) = choix du code tout de suite ; sinon demande du code. La gestion
  propose un message à envoyer. Limite acceptée et affichée : avant que la personne ait choisi son code, quiconque connaît l'adresse et son prénom
  peut le faire à sa place. Les anciens liens `#inv=` déjà envoyés marchent toujours (`noel_invite_info`, `noel_activate`).
- Code oublié : l'administrateur réinitialise (`noel_admin_reset`), la personne a 48 h pour entrer son identifiant, code vide, et en choisir un
  nouveau. L'administrateur oublie le sien : `#installation` avec l'ancien code propriétaire.
- Groupes (gérés par l'administrateur seul) : on voit les listes des personnes qui partagent un groupe. Chacun une seule liste, la sienne.
- `noel_members.has_list` faux = offre seulement (invisible des autres) ; `sees_all` faux = ne voit que les listes cochées (`noel_member_sees`).
  « Cacher sa liste à » (`noel_member_hidden`) : jamais aux gestionnaires ni à l'administrateur. Tout passe par `noel_sees` et `noel_home`.
- Profils enfants : compte SANS code avec au moins un gestionnaire (`noel_member_managers`), réglé par l'administrateur. Le gestionnaire remplit
  la liste, voit « Pris par X » et peut prendre. Un compte activé ne peut jamais être géré.
- L'administrateur voit toutes les listes et peut y ajouter, modifier, retirer, via « Gérer la famille ». Sur sa propre liste il ne voit rien.
  Limite assumée : il peut entrer dans un compte réinitialisé ou en créer un faux.
- Gestion : `#famille` (personnes), `#famille/<id>` (fiche, chaque réglage enregistré au toucher, `adminChange`), `#famille/ajouter`,
  `#famille/groupes`. Actions sensibles (supprimer un compte ou un groupe, réinitialiser un code) : 3 validations, la dernière en restant appuyé
  5 s (`dangerBox`). Retirer un cadeau : une seule confirmation (corbeille).

## Listes et cadeaux
- Sur la liste d'un autre : « Je l'offre » (`noel_take`) ou « Participer à plusieurs » avec un montant (`noel_shares`, exclusif avec la prise seule),
  « Pris par X ». Les cadeaux pris passent en bas de chaque section (tri dans `listView`, jamais sur sa propre liste). Pris par moi : cadre vert et
  bandeau « C'est toi qui l'offres » ; pris par un autre : grisé.
- Idée « à plusieurs » (migration `2026-12-14-noel-multi`) : case « 👥 Plusieurs personnes peuvent offrir cette idée » (`noel_gifts.multi`,
  `noel_gift_save` paramètre `p_multi`, qui renvoie aussi `id`). Chacun l'offre de son côté (`noel_multi_claims`, une ligne par offrant, journalisée) :
  jamais grisée, « Offert par Léa, Hugo », « Je l'offre aussi » ; pas de participation (`noel_share` refuse). Le propriétaire ne voit que la case.
  Après le 26 décembre les offres d'avant ne comptent plus et l'idée reste sur la liste (`noel_multi_open`) ; elle n'en sort que par « Je l'ai déjà reçu ».
  Passer une idée prise en « plusieurs » convertit la prise ; revenir en ordinaire donne « Pris par B, C ». « Le remettre sur la liste » ne garde pas la
  case. Supprimer / restaurer un compte retire / remet ses offres multi. Essai : `supabase/tests/multi.sql`.
- « J'offre » (`#offre`) : un volet par personne (nombre, montant, achetés), alerte si un cadeau a changé (`changed_at`) ou a été retiré. En bas,
  « Rien encore pris pour : » (personnes de mes groupes et listes gérées avec au moins une idée et `offered` à 0, d'après `noel_home`).
- Prix payé (migration `2026-12-12-noel-offre`) : champ facultatif par cadeau dans `#offre` (`noel_paid` ; `noel_claims.paid`, ou `noel_shares.paid` de
  l'acheteur). Les totaux le préfèrent au prix indicatif. Participation à plusieurs : un seul acheteur (`noel_buyer`, index unique partiel
  `noel_shares_one_buyer`), qui coche « C'est acheté » (`noel_bought`) ; les autres cochent « Ma part est réglée » (`noel_settled`). Tout cela n'est
  renvoyé que par `noel_home.offering` (offrant et participants), jamais au propriétaire ni dans `noel_list`. Essai : `supabase/tests/offre.sql`.
- Nouvelles idées (`noel_list_seen`, `noel_news`) : « ● 2 nouvelles idées » sur l'accueil, « ● Nouveau » sur la liste. Seuls les ajouts comptent ;
  jamais sur sa propre liste ; liste jamais ouverte : rien.
- Précisions par cadeau seulement : taille, couleur, autre info. REFUSÉS par Dorian : profil « tailles et goûts », idée cachée.
- Prix indicatif saisi ou lu une seule fois sur la page du lien. Aucune recherche ni actualisation de prix.
- Profil : chacun change son prénom affiché (jamais son identifiant ; un prénom porté par un autre compte actif est refusé) et met une photo.
  Interface : barre en bas (Listes, Ma liste, Ajouter, J'offre, Profil), cachée pendant une saisie.

## Liste toute l'année (2 décembre 2026, migration `2026-12-11-noel-annee`)
Après Noël, les listes restent ouvertes toute l'année (anniversaires…) : chacun continue d'ajouter, les autres continuent de prendre.
- Règle (choix de Dorian) : un cadeau pris ou avec une participation AVANT le dernier 26 décembre à 0 h (heure de Paris) est « reçu ». Il disparaît
  de la liste pour tout le monde, propriétaire compris, et de « J'offre ». Ce qui est pris pendant l'année reste « Pris par X » jusqu'au
  26 décembre suivant.
- Calculé, sans tâche ni colonne : `noel_season_start(t)` (dernier 26 décembre) et `noel_received(gift)` (année du Noël, ou null). Appliqué dans
  `noel_list`, `noel_home`, `noel_take`, `noel_share`, `noel_release` (une prise d'un Noël passé ne s'annule plus, sinon le cadeau reviendrait).
- `noel_list` renvoie `received` à la personne et à qui gère sa liste : section repliée « 🎁 Déjà reçus » avec « Le remettre sur la liste »
  (crée une copie par `noel_gift_save`). Essai : `supabase/tests/annee.sql`.
- « Je l'ai déjà reçu » (migration `2026-12-13-noel-anniversaire`, choix de Dorian : le propriétaire seul, ou qui gère sa liste ; JAMAIS ceux qui
  offrent) : dans `#modifier/<id>` de sa liste, après une confirmation. `noel_gift_received` pose `noel_gifts.received_at` (même réponse pour un cadeau
  libre ou pris) ; `noel_received` le compte aussitôt. Pas d'annulation (« Le remettre sur la liste » crée une copie). « Déjà reçus » affiche
  « Reçu en mai 2027 » (`given`) ou « Noël 2026 ».
- Anniversaire facultatif (même migration) : jour et mois sans année, `noel_members.birth_month` / `birth_day` (contrainte, 29 février permis),
  réglé dans `#profil` pour soi et les listes qu'on gère (`noel_birthday`). `birth` ([mois, jour]) dans `noel_home` et `noel_list` ;
  « 🎂 Anniversaire dans 12 jours » sur la carte et sous le titre de la liste dans les 30 jours (`birthIn`). Essai : `supabase/tests/anniversaire.sql`.

## Ajouter un cadeau
- Lien collé : `noel-link` lit la page (nom, photo, prix, options ; `noel-link/page.js`, partie commune `supabase/functions/shared/` : `net.ts`
  (lecture protégée contre les adresses internes, SSRF), `parse.js`, `shopify.js` (catalogue officiel des boutiques Shopify, qui répondent 429 aux pages)).
  Murs anti-robots (`BLOCKED` de `net.ts`) : nom deviné d'après l'adresse (`guess.js`, `guessed:true`).
- Avec `GEMINI_API_KEY` : page lisible → contenu envoyé à Gemini (sans outil, JSON) pour nom, prix client ordinaire (gardé seulement s'il est écrit
  dans la page), couleur, taille, photo ; page illisible ou incomplète → Gemini + outil `google_search` (`searched:true`, « vérifie, surtout le prix »).
  Rien n'est gardé si la recherche n'a consulté aucune source ou n'a pas trouvé CE produit ; une image n'est gardée que si notre serveur la
  télécharge comme image (`isImage`, `assertPublic`).
- Capture d'écran → cadeau (`noel-capture`, `gemini.js`) : la page réduit l'image (1600 px) ; Gemini lit nom, prix « client ordinaire » (jamais barré
  ni membre), couleur, taille, magasin, adresse visible et cadre de la photo ; sinon seconde requête avec `google_search`, lien gardé seulement s'il vient
  des sources consultées (`pickLink`). La capture n'est jamais gardée ni journalisée. Bouton visible seulement si `GET /functions/v1/noel-capture`
  répond `{"on":true}`. Modèles : `GEMINI_MODEL` (production : `gemini-3.8-flash`, ne répondait pas le 28 novembre) puis `GEMINI_FALLBACK_MODEL`
  (défaut `gemini-3.5-flash-lite`) sur 404, 429, 5xx ou 20 s ; recherches Google : modèle de secours d'abord, consigne « recherche obligatoire ».
  Limites : 20 captures ou lectures Gemini par membre et par heure, `CAPTURE_DAY_MAX` (300) par jour (en mémoire). Projet Google AVEC facturation.
- Photo automatique (`SERPAPI_KEY`, offre gratuite ~250 par mois) : lien sans photo → `google_images` d'après le nom (`noel-link/photos.js`), jusqu'à 6
  vérifiées par notre serveur, la première mise. 15 recherches par membre et par heure. Images seulement : aucune autre recherche SerpAPI.
- Photo choisie : « Galerie », « Coller » (image ou adresse https ; Ctrl+V), « Lien ». Photos envoyées (`noel_photos`) : JPEG ≤ 300 Ko dans la base,
  `noel_photo_add` (40 par heure), jamais effacées, servies à `/photo/<id>.jpg` (adresse absolue `https://<site>/photo/…` : un changement de domaine
  les casserait).
- Favori « 🎁 Ma liste de Noël » (`#favori`, ordinateur seulement : jamais proposé sur écran tactile) : `site/favori.txt` s'exécute sur la page du
  magasin déjà affichée et ouvre `/#ajout=<JSON>` ; `fromPage` filtre (https, prix 0 à 100 000, texte échappé). Notre serveur ne lit rien.
- Attente : étapes cochées et barre (`STEPS`, `progStart`), au temps écoulé (« même si c'est un peu faux », accepté).
- Idée proche (ajout seulement) : bandeau « Tu as déjà une idée proche… » si le lien nettoyé (`normUrl` : sans `#`, sans paramètres de suivi,
  numéro Amazon) ou les mots du titre (`wordsOf`) ressemblent à un cadeau de la liste ou de « Déjà reçus » (`loadPool`). Ne bloque jamais.
- Rien n'est enregistré sans « Enregistrer ».

## Personnaliser une liste (migrations `2026-12-08-noel-style`, `2026-12-09-noel-galaxie`)
- Décor seulement, jamais lié aux réservations : `noel_members.style` et `noel_gifts.deco` (jsonb). `noel_style_save` (moi, ou un enfant que je gère),
  `noel_gift_deco` (ne compte PAS comme une modification du cadeau), `noel_style_clean` (validation), `noel_faces` renvoie `styles`.
- Clés du style : `c` couleur (8), `k` / `d` couleur libre et dégradé (hex minuscule, contraste réglé à l'affichage, `readableMain`), `f` fond, `p` police,
  `fm` forme des cartes, `ds` disposition, `sp` séparateur, `sd` stickers derrière, `an` stickers animés, `ou` ouverture (paquet, confettis, hyperespace ;
  une fois par 24 h et par appareil, `localStorage` `o_…`), `ti` titre, `m` petit mot, `h` humeur, `ca` carte de vœux, `cd` compte à rebours, `sg` signature,
  `fr` cadre de photo, `av` emoji, `tc` couleur et `te` emoji de la fiche de l'accueil, `cv` couverture, `s` jusqu'à 12 stickers `{k, x, y, z, r, fl, …}` (emoji `e`, bulle `b` 24 car., post-it `p` 40 car.
  et 3 au plus, ruban `r`, scotch `w`, photo `i` 3 au plus). Les photos doivent avoir été envoyées par celui qui enregistre.
- Stickers : `x` en % de la largeur ; `y` (0 à 1000, `STK_YMAX`, migration `2026-12-15-noel-stickers`) en points de 6 px depuis le haut de la liste,
  pas en % de sa hauteur, pour qu'ils ne glissent pas sur une longue liste ; posables sur TOUTE la liste (CSS `.sp` : `min(y × 6 px, 100 % − 16 px)` ;
  le glisser et `spotForNew` s'arrêtent au bas de la liste, `yMax`).
- Pour que les stickers tombent au même endroit pour tous (refait le 2 décembre, Dorian voyait un décalage après « Enregistrer ») :
  dans le cadre décoré (`.pal`), rien qui dépende de qui regarde (boutons « Ajouter » / « Personnaliser », texte d'aide et erreurs sont AU-DESSUS ou
  en dessous) ; une liste avec stickers (`.pal.fixe`, posé par `palOpen`) a la même mise en page sur téléphone et ordinateur (une colonne de 420 px
  au plus, cartes compactes) ; la zone des boutons d'une carte a une hauteur fixe (« Modifier » chez soi = « Je l'offre » + « Participer » chez les autres).
  « Modifier ce cadeau » de l'administrateur ou du gestionnaire sur la liste d'un autre : crayon ✏️ posé sur le coin de la photo (`admEdit`), hors du flux.
  Avec des stickers, le titre est « La liste de X » pour tous, propriétaire compris (pas « Ma liste »). Écart restant, voulu (règle 1) : l'ordre des
  cadeaux diffère chez le propriétaire (ni « Déjà pris » en bas, ni tri « Très envie »).
- 20 thèmes prêts à l'emploi ; deux thèmes ne doivent jamais avoir la même apparence (`themeOn` coche le thème en cours). Fonds sombres `espace`,
  `neon` (`data-night`, `NIGHT()`). Polices décoratives chargées seulement si une liste vue ou l'éditeur s'en sert (`loadFont`).
- Listes fermées EN DOUBLE (page : `PAL`, `FONDS`, `PACKS`… ; base : `noel_style_clean`, `noel_gift_deco`) :
  `node supabase/functions/style-parity.test.mjs` compare la page à la migration `2026-12-15-noel-stickers` (copie de `2026-12-09-noel-galaxie`
  avec la borne de `y`) et vérifie `schema.sql`.
  Ajouter une valeur = migration AVANT la page (sinon « invalid »).
- Écran `#style` (`#style/<id>` pour un enfant) : son code est dans `site/editeur.js`, chargé à la demande (`needEditor()` dans `load()`). Script
  classique qui partage les variables globales de la page (`sdraft`, `home`, `render`…) et pose ses propres écouteurs sur `app` ; il ne doit rien
  exécuter au chargement. Servi en `no-cache` (le serveur revalide les `.js`). Décor d'un cadeau : sous le formulaire de `#modifier/<id>` (dans la page).
  L'éditeur affiche la VRAIE liste en entier (`listView(style, sel)` : classes `edit fixe`, seuls les stickers réagissent ; `canvasHtml`, deux cadeaux
  d'exemple si la liste n'a pas pu être lue), barre du haut (retour avec « Quitter sans enregistrer ? » si le style diffère, annuler, rétablir,
  Enregistrer) et tiroir du bas (`sheetHtml`, onglets Thèmes, Stickers, Couleurs, Textes, Plus ; `sdraft.tab`). Sticker choisi : ses outils
  remplacent le tiroir (« C'est bon », ou toucher la liste ailleurs). Un nouveau sticker se pose dans la partie visible (`spotForNew`) ; la page
  défile seule quand on glisse près du bord. Barre du bas de l'appli cachée sur `#style`.
- Effet d'ouverture : le toucher dans l'éditeur (Plus → « À l'ouverture de la liste ») le joue aussitôt (`playOpening` ; paquet = fenêtre d'aperçu
  avec la porte, puis confettis). Ne touche pas au « une fois par 24 h » (`o_…`).
- « 👀 Voir ce que voit ma famille » (lien discret sous « Ajouter une idée » sur sa liste ; bouton 👀 dans la barre de l'éditeur, sur le style non
  enregistré) : `famView`, remis à faux à chaque changement d'écran. La liste est rendue comme chez les autres (titre « La liste de X », tri « Très envie »,
  boutons « Je l'offre » visibles mais `inert`), TOUS les cadeaux montrés libres : l'aperçu ne doit jamais rien dire des réservations (règle 1).
- Fiche de l'accueil (migration `2026-12-17-noel-fiche`, choix de Dorian : réglée dans le PROFIL, plus dans « Décorer ») : `ficheHtml`, section
  « Ma fiche sur l'accueil » (moi et les listes que je gère), aperçu en direct, chaque choix enregistré au toucher (`ficheSet`, `noel_style_save` avec tout
  le style). Clés `tc` (couleur), `te` (emoji du coin), `av`, `fr` (`FICHE_KEYS`). Sans `tc` / `te` : la couleur et le premier emoji de la liste, comme avant.
  « Tout effacer » de l'éditeur garde la fiche. `toPayload` est dans la page (partagé avec l'éditeur).
- Réglage de lecture : « Masquer les styles des autres listes » (`localStorage` `plain`).

## Habillage
Festif mais DISCRET (une version chargée a été refusée « trop ») : vert sapin = action principale, rouge et or en décor, guirlande immobile, flocons
discrets, liseré sucre d'orge sur la barre du bas, sapins avec cadeaux. `--err` réservé aux erreurs et suppressions.
Saison : ce décor (et le titre « Listes de Noël », « Noël dans N jours ») seulement du 1er novembre au 5 janvier, date de l'appareil (`NOEL`,
`data-season="noel"` sur `<html>`, règles CSS préfixées) ; le reste de l'année page sobre, « Listes de la famille ». Les styles des listes ne changent pas. Thème sombre, clair ou
automatique, texte agrandi. Gros boutons, téléphone d'abord.

## Mise en page (refonte du 2 décembre 2026, choix de Dorian)
- Titres en Fraunces (`--f-display` par défaut), texte en Figtree ; intertitres `h2` en petites capitales. Les polices des listes décorées
  (`data-font`) gardent la main sur titre, noms de cadeaux et prix.
- Accueil : bonjour + compte à rebours + petite scène (`SCENE`, saison seulement), filtre par groupe si plus d'un (`hgroup`, `localStorage` `hg` ; pastilles
  qui passent à la ligne, choix en cours plein avec ✓),
  UNE grille en 2 colonnes sans doublon (listes gérées d'abord, « Tu gères sa liste » ; personnes sans aucune idée en dernier), une seule indication par tuile (nouveautés, sinon
  anniversaire dans les 30 jours, sinon « N idées restantes » d'après `free` de `noel_home`, « Tout est déjà pris », « Pas encore d'idée »), « ✓ N » si j'offre déjà quelque chose. REFUSÉ : accueil type tableau de bord.
- Carte de cadeau : photo à gauche (92 px), tout le haut ouvre le produit (pas de fiche : refusé), « Je l'offre » + « Participer » côte à côte ;
  pris par un autre → bloc « Déjà pris · N » en bas, lignes compactes (`miniHtml`) ; après « Je l'offre », message avec « Annuler » (`toast(text, undo)`).
  Liste décorée avec stickers (`.pal.fixe`) : ancienne géométrie gardée (photo 112 px, boutons empilés, zone de 124 px) pour ne pas déplacer les stickers.
- Ma liste : « Ajouter une idée » + « 🎨 Décorer » sur une ligne ; « Décorer » n'est PLUS dans le profil (choix de Dorian).
- Profil en lignes groupées (Moi, Affichage avec fond Auto / Clair / Sombre `themeMode`, Le site, Administration).
- « 💡 Une suggestion pour le site » (`#idee`, migration `2026-12-16-noel-suggestions`) : chacun écrit (`noel_suggest`, 1 000 caractères,
  10 par heure, table `noel_suggestions` fermée, jamais effacée) ; l'administrateur les lit sous le formulaire (`noel_suggestions`) et coche « ✓ Lu »
  (`noel_suggestion_done`). Pastille de « J'offre » = ce qui reste à acheter.
- « Quoi de neuf ? » (`NEWS`, `newsOpen`, `newsMaybe` dans la page) : après une mise en ligne, la première ouverture montre un diaporama des nouveautés
  pas encore vues sur cet appareil (`localStorage` `vu` = dernier numéro vu) : une diapo colorée par nouveauté (gros emoji `e` qui flotte avec trois petits `o`,
  ou `v:"tile"` = la vraie fiche de la personne), points, « Suivant », « C'est parti ! 🎉 » (confettis). Plusieurs mises à jour manquées : fusionnées, 5 diapos
  au plus (`big` d'abord), le reste sur une diapo « Et aussi… ». Jamais pendant une saisie ni dans l'éditeur. Nouvelle connexion : rien d'ancien (`signedIn` pose `vu`).
  Profil → « ✨ Quoi de neuf ? » : tout l'historique par date. **À chaque mise en ligne visible par la famille : ajouter une entrée EN HAUT de `NEWS`**
  (`n` + 1, mots simples, une phrase par point, `go` vers l'écran à essayer, `who` `list`/`admin` si besoin ; rien sur les réservations de sa liste).
- Ordinateur (≥ 900 px) : la barre du bas devient une barre en haut (nom du site, Listes, Ma liste, J'offre, bouton Ajouter, avatar) ; listes en 3 colonnes
  à partir de 1180 px.

## Structure
- `site/index.html` : la page (HTML, CSS, JS, sans build, ~180 Ko). `site/editeur.js` : éditeur de style. `site/favori.txt` : favori.
  `site/ucp-agent.json` : profil lu par les boutiques Shopify (doit rester en ligne). `site/gestion.html` : ancienne adresse, redirige.
- `server/main.ts` : serveur Deno (fichiers de `site/`, relais PostgREST, `/functions/v1/noel-link`, `/functions/v1/noel-capture`, `/photo/<id>.jpg`,
  `/healthz`). `/functions/v1/noel-refresh` répond « désactivé » tant que la tâche Coolify `price-refresh` existe (à supprimer par Dorian).
- `supabase/functions/noel-link/`, `noel-capture/`, `shared/` ; `supabase/migrations/` ; `supabase/schema.sql` (état complet : chaque migration y est
  recopiée à la fin) ; `supabase/tests/*.sql` (essais sur une COPIE jetable `noel_essai`, jamais la production).
- `Dockerfile`, `docker-compose.coolify.yml` (app, PostgREST, `backup`), `deploy/` (`RUNBOOK.md`, `RESTAURER.md`, scripts de base), `maintenance/`
  (page d'attente), `redirect/` (GitHub Pages : redirection vers `noel.dorianlab.fr`).

## Base
- PostgreSQL 17 : production `noel-db` (conteneur `iytbupytjfucaiabhuezrm3g`, base `noel`), dev `vaognnqx0rsscghmbhfkvwsu` (`noel.dev.dorianlab.fr`).
  Accès : `ssh ovh` (utilisateur `debian`, `sudo docker …`). Aucun port publié.
- Conventions : les fonctions `noel_*` renvoient du jsonb `{"ok":true}` ou `{"error":"session|denied|throttled|taken|shared|invalid|…"}` sans lever
  d'exception (sinon l'enregistrement des essais ratés serait annulé). La page les traduit (`MSG`, `rpc()`).
- Changer la base : écrire une migration, `pg_dump -Fc` de la base, répétition sur une copie (`noel_essai`, avec l'essai `supabase/tests/<nom>.sql`),
  puis `psql -U postgres -d noel -v ON_ERROR_STOP=1 --single-transaction` en commençant par `set role noel_owner;` (les fonctions gardent le bon
  propriétaire), puis recopier la migration à la fin de `schema.sql`. Pas de migration de données sans sauvegarde vérifiée et accord de Dorian.
- Mise en ligne : migration AVANT la page quand la page s'en sert.
- Essai rapide hors serveur : PGlite (`@electric-sql/pglite` + `pgcrypto`) sur la structure de la production (`pg_dump --schema-only --no-owner`, rôles
  `anon`, `authenticated`, `service_role`, `noel_owner`, `backup_reader` créés d'abord, puis `set search_path = public, extensions`). `comptes.sql`,
  `enfants.sql` et `vues.sql` ont besoin des données d'une vraie copie : ils échouent sur une base vide.
- Toutes les migrations sont appliquées en production jusqu'à `2026-12-14-noel-multi` (le 2 décembre, page `ae7a222`). `2026-12-15-noel-stickers` et
  `2026-12-16-noel-suggestions` (`noel_home` gagne `free`) et `2026-12-17-noel-fiche` : À APPLIQUER avant la page qui s'en sert. Après une migration :
  `notify pgrst, 'reload schema'`. Essais sur une copie : `comptes.sql` bute sur les données réelles ; `enfants.sql` et `vues.sql` laissent des
  comptes d'essai (pas de `rollback`), passer `prenom.sql` avant eux. Les anciennes tables (`noel_prices`, `noel_signals`, `noel_observations`, `noel_sources`, `noel_serp_usage`, `noel_blocked`,
  `noel_domains`, `noel_feed_seen`, `noel_config`) restent en base, fermées. `noel-dev-db` est en retard de plusieurs migrations (prénom, nouveautés,
  profil, enfants, style, galaxie…).

## Publier
Coolify (projet `noel`, ressource `noel-app`) suit la branche `vps-migration`, PAS `main`. Après un commit sur `main` :
`git push origin main:vps-migration` (avance rapide), puis redéployer (`vps_deploy_redeploy`, avec l'accord de Dorian), contrôler que le commit
affiché est le bon, puis `https://noel.dorianlab.fr/healthz`. Après chaque changement sur le serveur : entrée en haut de `~/Developer/vps-infra/JOURNAL.md`.
Page d'attente : ressource Coolify SÉPARÉE (`maintenance/`, nginx, 503, priorité Traefik 1, AUCUN domaine). Ne jamais poser de priorité explicite
sur les routeurs de `noel-app`, ni de domaine sur la page d'attente.

## Vérifier avant de pousser
- `node supabase/functions/favori.test.mjs`, `node supabase/functions/style-parity.test.mjs`, `node supabase/functions/shared/parse.test.mjs`,
  `node supabase/functions/shared/shopify.test.mjs`, `node supabase/functions/noel-link/guess.test.mjs` (et `page.test.mjs`, `photos.test.mjs`),
  `node supabase/functions/noel-capture/gemini.test.mjs`
- `deno test --allow-env --allow-read supabase/functions/noel-link/index.test.ts supabase/functions/noel-capture/index.test.ts`, `deno check server/main.ts`
- Page : servir `site/` avec des réponses `noel_*` simulées (aucune base réelle), contrôler à 390 px en clair et en sombre, sans défilement horizontal
  ni erreur de console ; pour l'éditeur, ouvrir `#style` (il doit charger `editeur.js`) et glisser un sticker.

## Pas fait, connu
- Jamais essayé sur un vrai téléphone : glisser les stickers au doigt, envoi et collage de photos, écran « Ton prénom ».
- Jamais essayé avec la vraie API Gemini ni SerpAPI images.
- Photo absente sur certains sites (murs anti-robots) : bouton « 📷 Pas de photo ? Ajoute une capture de la page ».
