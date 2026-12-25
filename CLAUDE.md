# Liste de Noël famille : consignes pour l'IA

Site d'une seule page pour les listes de cadeaux de la famille de Dorian : `https://noel.dorianlab.fr` (Coolify sur son VPS, serveur Deno + PostgreSQL).
Public : famille, y compris peu à l'aise avec le numérique, surtout sur téléphone. Langue : français. Demande constante de Dorian : TRÈS simple,
pour créer sa liste comme pour choisir sur celles des autres ; festif mais discret.

Ce fichier décrit l'état actuel (2 décembre 2026). L'ancienne version (code famille / propriétaire, prix vérifiés, comparateurs, radar Dealabs,
balayage Google, extension de navigateur) est supprimée : elle reste dans l'historique git (commit `e7f3826` et avant) et dans `archive/`
(`archive/index-v1-prix.html`, `archive/extension/`). Ne pas la remettre sans demande de Dorian.

## Règles à ne jamais enfreindre
1. **La surprise.** Sur SA propre liste, aucune donnée de réservation ni de participation : ni champ, ni compteur, ni ordre, ni réponse différente
   (`noel_take` répond pareil pour un cadeau libre ou pris). Seules exceptions, voulues par Dorian : à partir du 25 décembre à
   midi (Paris), la personne valide elle-même ce qu'elle a reçu parmi ce qui avait été pris AVANT (`#recus`, voir « Après Noël ») : les titres lui sont alors
   montrés, jamais qui l'offrait, jamais ce qui a été pris depuis. « Je l'ai déjà reçu » est fait par la personne elle-même
   (ou qui gère sa liste), jamais par ceux qui offrent, et répond pareil pour un cadeau libre ou pris. Rien d'autre sur la saison en cours.
2. **Ne jamais perdre une liste.** Jamais de `delete` sur `noel_gifts` ni `noel_members` (des déclencheurs le refusent) ; retirer = `removed_at`
   (corbeille dans la page), supprimer un compte = `removed_at` (restaurable). `noel_journal` garde l'état d'avant (jamais exposé : règle 1).
   Toute nouvelle table de données de liste doit être journalisée. Sauvegarde : `--column-inserts` obligatoire. Procédures : `deploy/RESTAURER.md`.
3. **Base fermée.** Toute table : RLS, aucune policy, `revoke all` pour `anon` et `authenticated`. Toute fonction : `revoke` de `public`, puis `grant`
   explicite si la page l'appelle. Le serveur ne relaie que `POST /rest/v1/rpc/noel_*` (`/rest/v1/<table>` → 403) et refuse `noel_photo_get`, `noel_push_due`,
   `noel_push_due_on`, `noel_push_result`, `noel_received_push`, `noel_track_due`, `noel_track_result` (clé de service seulement).
4. **Secrets.** Aucun code, jeton, clé ni mot de passe dans le dépôt, un commit, une issue ou un message. Les secrets (`GEMINI_API_KEY`,
   `SERPAPI_KEY`, JWT…) se posent dans Coolify par Dorian. La clé « anon » est injectée dans la page par le serveur (publique par conception).
5. **Texte et liens.** Échapper tout texte venant de la base (`esc()`) ; liens `http(s)` seulement, images `https` seulement.
6. **Pas de contournement.** Un site qui bloque (mur anti-robots, 403, 429) n'est jamais contourné : ni faux navigateur, ni navigateur sans tête,
   ni service tiers. En-tête honnête `NoelFamille/1.0`. Fnac refuse : on n'insiste pas. Outil « URL context » de Gemini : REFUSÉ par Dorian.
7. **Noms d'œuvres et de marques permis** (3 décembre 2026, choix de Dorian : usage 100 % privé, famille seulement). Les thèmes peuvent citer
   marques, films, personnages (« Reine des neiges », « Côté obscur »…).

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
  « Pris par X ». Les cadeaux pris passent en bas de chaque section (tri dans `listView`, jamais sur sa propre liste). Pris par moi (6 décembre 2026, demande de Dorian : « on ne voit pas
  assez la différence ») : il quitte le milieu de la liste et descend, comme ceux des autres, dans son propre bloc vert « Tu offres · N » (`offerRowHtml`,
  `.offerblock`, toujours ouvert, au-dessus de « Déjà pris » ; ligne avec photo, « ✓ C'est toi qui l'offres », « Je ne l'offre plus »), y compris une idée
  « plusieurs fois » que j'ai offerte ; « N encore libres » ne le compte plus. Pris par un autre : grisé, replié dans « Déjà pris ». Une participation à plusieurs
  reste sur la liste (d'autres peuvent encore participer). Pour tous, sans clé bêta (amélioration de l'existant).
- Idée « à offrir plusieurs fois » (migration `2026-12-14-noel-multi` ; textes refaits le 3 décembre : « à plusieurs » se lisait « se cotiser »,
  qui est « Participer » ; nouveaux textes derrière la clé bêta `plusieurs-fois`, anciens sinon) : case « 🔁 Peut être offert plusieurs fois » (`noel_gifts.multi`,
  `noel_gift_save` paramètre `p_multi`, qui renvoie aussi `id`). Chacun l'offre de son côté (`noel_multi_claims`, une ligne par offrant, journalisée) :
  jamais grisée, « 🔁 Peut être offert plusieurs fois : déjà offert par Léa, Hugo », « J'en offre un aussi » ; pas de participation (`noel_share` refuse). Le propriétaire ne voit que la case.
  Après le 26 décembre les offres d'avant ne comptent plus et l'idée reste sur la liste (`noel_multi_open`) ; elle n'en sort que par « Je l'ai déjà reçu ».
  Passer une idée prise en « plusieurs » convertit la prise ; revenir en ordinaire donne « Pris par B, C ». « Le remettre sur la liste » ne garde pas la
  case. Supprimer / restaurer un compte retire / remet ses offres multi. Essai : `supabase/tests/multi.sql`.
- « J'offre » (`#offre`) : un volet par personne (nombre, montant, achetés), alerte si un cadeau a changé (`changed_at`) ou a été retiré. En bas,
  « Rien encore pris pour : » (personnes de mes groupes et listes gérées avec au moins une idée libre et `offered` à 0, d'après `noel_home`).
  Cadeau modifié après ma prise (migration `2026-12-30-noel-modifie`, demande de Dorian) : sous « Ce cadeau a été modifié », ce qui a changé,
  avant → maintenant (nom, prix, taille, couleur, précisions, lien ; `wasHtml`). `noel_home.offering.was` = `noel_gift_was(gift, date de ma prise)` :
  la ligne du journal AVANT la première modification qui suit ma prise, comparée à l'état actuel ; chaque champ changé en [avant, maintenant].
  Seul usage du journal hors restauration : celui qui offre seulement, jamais le propriétaire (règle 1). Derrière la clé bêta `modifie` (`wasHtml` seulement ; la base renvoie `was` à tous).
  Essai : `supabase/tests/modifie.sql` (passé sur PGlite et sur une copie de la production). Appliquée sur le dev et en production le 3 décembre (page `8f47dfb`).
  « Je ne l'offre plus » / « Retirer ma participation » / « Annuler » : toast « Annuler » 8 s qui remet tout (`releaseUndo` : prise ou part,
  acheteur, « C'est acheté », prix payé, part réglée). Le rafraîchissement (`tick`) ne redessine jamais pendant une saisie (`typing()`).
- Prix payé (migration `2026-12-12-noel-offre`) : champ facultatif par cadeau dans `#offre` (`noel_paid` ; `noel_claims.paid`, ou `noel_shares.paid` de
  l'acheteur). Les totaux le préfèrent au prix indicatif. Participation à plusieurs : un seul acheteur (`noel_buyer`, index unique partiel
  `noel_shares_one_buyer`), qui coche « C'est acheté » (`noel_bought`) ; les autres cochent « Ma part est réglée » (`noel_settled`). Tout cela n'est
  renvoyé que par `noel_home.offering` (offrant et participants), jamais au propriétaire ni dans `noel_list`. Essai : `supabase/tests/offre.sql`.
- Nouvelles idées (`noel_list_seen`, `noel_news`) : « ● 2 nouvelles idées » sur l'accueil, « ● Nouveau » sur la liste. Seuls les ajouts comptent ;
  jamais sur sa propre liste ; liste jamais ouverte : rien.
- Total de sa liste (6 décembre 2026, demande de Dorian ; clé bêta `total`, NEWS n° 14) : en bas de sa liste ou d'une liste gérée, hors du cadre décoré
  (`sumHtml`) : « 💶 Ta liste : 467 € en tout », « dont 89 € en ★ très envie » (`top`), « 2 idées sans prix ». Somme des prix indicatifs des idées
  affichées (sans « Déjà reçus »), jamais rien sur les réservations (règle 1). Sur la liste de TOUT le monde (10 décembre 2026, demande de Dorian ;
  clé bêta `total-tous`, NEWS n° 32) : « 💶 La liste de Léa : 199 € en tout », cadeaux pris compris (même somme que chez la personne), et dans
  « Ce que voit ma famille » (même somme que sur sa liste).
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
  libre ou pris) ; `noel_received` le compte aussitôt. Pas d'annulation (« Le remettre sur la liste » crée une copie). Celui qui l'offrait
  n'est pas laissé sans rien : jusqu'au 26 décembre suivant, `noel_home.offering` le garde avec `received` (« X a indiqué l'avoir déjà reçu »
  dans `#offre`, hors des totaux) et `noel_release` permet de le retirer (migration `2026-12-19-noel-corrections`). « Déjà reçus » affiche
  « Reçu en mai 2027 » (`given`) ou « Noël 2026 ».
- Livre des cadeaux (`#livre`, `#livre/<id>` pour une liste gérée ; migration `2026-12-23-noel-fetes`) : les « Déjà reçus » en album (`bookView`) :
  couverture avec sommaire, un chapitre par Noël ou par mois, une page par cadeau (photo scotchée, titre manuscrit), page de fin ; flèches, glisser
  le doigt, touches ← →. Souvenir par cadeau reçu : petit mot (200 car.) et photo (`noel_souvenir_save`, table fermée `noel_souvenirs` journalisée,
  jamais effacée ; `noel_souvenirs` pour la personne et qui gère sa liste seulement). Le mot apparaît aussi dans « Déjà reçus ». Essai : `supabase/tests/fetes.sql`.
- Anniversaire facultatif (même migration) : jour et mois sans année, `noel_members.birth_month` / `birth_day` (contrainte, 29 février permis),
  réglé dans `#profil` pour soi et les listes qu'on gère (`noel_birthday`). `birth` ([mois, jour]) dans `noel_home` et `noel_list` ;
  « 🎂 Anniversaire dans 12 jours » sur la carte et sous le titre de la liste dans les 30 jours (`birthIn`). Essai : `supabase/tests/anniversaire.sql`.
- Le jour J (migration `2026-12-23-noel-fetes`) : confettis doux qui tombent sur sa tuile (`.bdtoday`) et à l'ouverture de sa liste (une fois par
  jour et par appareil, `o_bd…`), « Joyeux anniversaire X ! » sur son propre accueil. Bouton « 🎉 Souhaiter bon anniversaire à X » sous le cadre
  (`wishHtml`, comme « Bravo pour la déco » : sans texte, porte sur la personne, jamais sur un cadeau) : `noel_birthday_wish` (le jour même, heure
  de Paris, `noel_birthday_today`), `noel_birthday_wishes` (la personne et qui gère : prénoms ; les autres : `mine` et le nombre). Table fermée
  `noel_birthday_wishes` (une ligne par personne, liste et année, jamais effacée).

## Après Noël (24 décembre 2026, demande de Dorian ; migration `2027-02-10-noel-recus` ; pour tous, sans clé bêta, NEWS n° 37)
Remplace la règle « disparaît tout seul le 26 décembre » de la section précédente : plus rien n'est « reçu » sans réponse.
- À partir du 25 décembre à 12 h (Paris, `noel_season_start`), ce qui était pris avant est À VALIDER, cadeau par cadeau, par la personne ou qui gère sa liste
  (l'administrateur aussi, en « Mode gestion », sur la liste d'un autre). Reçu → « Déjà reçus » (« Noël 2026 »). Pas reçu → reste sur la liste et redevient libre.
  Sans réponse → reste sur la liste, « Offert à Noël par X · en attente de sa réponse » pour les autres. « Plusieurs fois » : aussi « Oui, et j'en veux bien encore ».
- Page : `recs` (`noel_received_ask`, lu par `load()`), fenêtre d'arrivée une fois par jour (`recOpen`, avant toutes les autres), ligne dans « Pour toi », `recBar`
  au-dessus de sa liste, écran `#recus` (`recusView`, `recAct`). Rien n'est nommé avant « Tout est ouvert » (`store rqok`) : on ne gâche pas la surprise de qui
  ouvre ses cadeaux plus tard. « Annuler » dans le message, « Pas reçu » / « Reçu » pour corriger pendant 60 jours. Les autres restent libres de prendre les
  autres idées. `recsApply` retire de « J'offre » (total, pastille, alertes) ce qui a été offert à Noël ; volet « 🎁 Offerts à Noël » (`givenHtml`) : en attente,
  bien reçu, pas reçu (« Je l'offre quand même »). « Rien encore pris pour… » : seulement si une date approche (`soonFor`, 45 jours).
- Base : table fermée `noel_received_answers` (cadeau × année, journalisée), `noel_received_ask`, `noel_received_answer(p_token, p_gift, p_answer)` (`yes`, `no`, `again`,
  null = annuler, 10 min), `noel_pending(gift)`. « Non » libère les prises (gardées dans `was`). Un « non » corrigé après une nouvelle prise répond pareil (règle 1).
  Notification « 🎁 As-tu reçu tes cadeaux ? » (`noel_received_push`, ajoutée par `noel_push_due`, un seul rappel 3 jours après). Essai : `supabase/tests/recus.sql`
  (passé sur PGlite ; échoue sans la migration), `annee.sql` mis à jour. Banc : `GET /_s?recus=1&date=2026-12-27` (et `hour=13`).
  Appliquée après le 25 : rien n'est perdu (tout est calculé), les cadeaux redeviennent « à valider ».
- Limite acceptée : la question ne s'affiche que s'il y avait des cadeaux pris sur la liste.
- **Famille par famille** (25 décembre 2026, demande de Dorian : « TOUTES les personnes de la deuxième famille n'ont pas à le faire tant que je n'ai pas activé » ;
  migration `2027-02-11-noel-recus-famille`) : Gestion → « 🎁 Cadeaux reçus » (`#famille/recus`, `recusFamView`, `noel_admin_recus`, administrateur seul). Famille en attente =
  `noel_groups.recus_held_at` ; une seule famille en attente suffit pour que la personne n'ait RIEN à valider, même pour ses autres familles : pour elle Noël n'est pas passé
  (`noel_season_of(personne)`) : cadeaux toujours « pris », toujours dans « J'offre » (offres « plusieurs fois » comprises : `noel_multi_open(date, cadeau)`), pas de notification,
  coulisses du Wrapped fermées. Activer (`recus_at`) : tout ce qui a été pris jusque-là est à valider. Toute nouvelle fonction qui dépend de la saison d'une liste :
  `noel_season_of(owner_id)`, jamais `noel_season_start()` seul. Essai : `supabase/tests/recus-famille.sql`.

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
- Photo d'un magasin gardée chez nous (2 décembre 2026, choix de Dorian : les boutiques changent leurs images, les listes durent toute l'année) :
  à « Enregistrer » (et « Le remettre sur la liste »), `keepPhoto` envoie l'adresse à `POST /functions/v1/noel-image` (`noel-link/image.ts` :
  membre connecté, 40 par heure, `assertPublic` à chaque redirection, JPEG/PNG/WebP/AVIF/GIF seulement, jamais SVG, 6 Mo, 10 s ; renvoie l'image
  sans rien garder), la page la réduit (`sendPhoto`) et la range dans `noel_photos`. Échec (site qui refuse, 15 s) : l'adresse du magasin est gardée,
  sans message. Changer la photo ne compte pas comme une modification (`changed_at`). Les cadeaux déjà enregistrés gardent l'adresse du magasin
  jusqu'à leur prochain « Enregistrer » (pas de migration de données).
- Photo choisie : « Galerie », « Coller » (image ou adresse https ; Ctrl+V), « Lien ». Photos envoyées (`noel_photos`) : JPEG ≤ 300 Ko dans la base,
  `noel_photo_add` (40 par heure), jamais effacées, servies à `/photo/<id>.jpg` (adresse absolue `https://<site>/photo/…` : un changement de domaine
  les casserait).
- Favori « 🎁 Ma liste » (`#favori`, ordinateur seulement : jamais proposé sur écran tactile) : `site/favori.txt` s'exécute sur la page du
  magasin déjà affichée et ouvre `/#ajout=<JSON>` ; `fromPage` filtre (https, prix 0 à 100 000, texte échappé). Notre serveur ne lit rien.
- Attente : étapes cochées et barre (`STEPS`, `progStart`), au temps écoulé (« même si c'est un peu faux », accepté).
- Idée proche (ajout seulement) : bandeau « Tu as déjà une idée proche… » si le lien nettoyé (`normUrl` : sans `#`, sans paramètres de suivi,
  numéro Amazon) ou les mots du titre (`wordsOf`) ressemblent à un cadeau de la liste ou de « Déjà reçus » (`loadPool`). Ne bloque jamais.
- Rien n'est enregistré sans « Enregistrer ». Le « Décor du cadeau » changé part aussi avec ce bouton (`decoOf`) ; les cœurs « Envie » (`w`)
  ne sont plus proposés (doublon de « ★ J'en ai très envie ») : affichés seulement pour un cadeau qui en a déjà, pour pouvoir les retirer.
- Lien dans un texte partagé : `urlIn` (sans la ponctuation collée à la fin). Capture : 90 s au plus, une à la fois (`d.capturing`, attendue par
  « Enregistrer »). Plafond de 100 idées : les « Déjà reçus » ne comptent pas.

## Personnaliser une liste (migrations `2026-12-08-noel-style`, `2026-12-09-noel-galaxie`)
- Décor seulement, jamais lié aux réservations : `noel_members.style` et `noel_gifts.deco` (jsonb). `noel_style_save` (moi, ou un enfant que je gère),
  `noel_gift_deco` (ne compte PAS comme une modification du cadeau), `noel_style_clean` (validation), `noel_faces` renvoie `styles`.
- Clés du style : `c` couleur (8), `k` / `d` couleur libre et dégradé (hex minuscule, contraste réglé à l'affichage, `readableMain`), `f` fond, `p` police,
  `fm` forme des cartes, `ds` disposition, `sp` séparateur, `sd` stickers derrière, `an` stickers animés, `ou` ouverture (paquet, confettis, hyperespace ;
  une fois par 24 h et par appareil, `localStorage` `o_…`), `ti` titre, `m` petit mot, `h` humeur, `ca` carte de vœux, `cd` compte à rebours, `sg` signature,
  `fr` cadre de photo, `av` emoji, `tc` couleur et `te` emoji de la fiche de l'accueil, `cv` couverture, `s` jusqu'à 12 stickers `{k, x, y, z, r, fl, …}` (emoji `e`, bulle `b` 24 car., post-it `p` 40 car.
  et 3 au plus, ruban `r`, scotch `w`, photo `i` 3 au plus). Les photos doivent avoir été envoyées par celui qui enregistre.
- Photos du style (`cv`, stickers `i`) : une NOUVELLE photo doit être à celui qui enregistre ; une photo déjà dans le style actuel de la liste
  est gardée (`noel_style_clean(p_me, p_style, p_keep)`, `noel_style_save` passe le style actuel ; migration `2026-12-19-noel-corrections`),
  pour qu'un second gestionnaire d'un profil enfant puisse modifier la liste décorée par l'autre.
- Stickers : `x` en % de la largeur ; `y` (0 à 1000, `STK_YMAX`, migration `2026-12-15-noel-stickers`) en points de 6 px depuis le haut de la liste,
  pas en % de sa hauteur, pour qu'ils ne glissent pas sur une longue liste ; posables sur TOUTE la liste (CSS `.sp` : `min(y × 6 px, 100 % − 16 px)` ;
  le glisser et `spotForNew` s'arrêtent au bas de la liste, `yMax`).
- (Anciens stickers sans accroche seulement, voir « Revue UI v2 ») Pour que les stickers tombent au même endroit pour tous (refait le 2 décembre, Dorian voyait un décalage après « Enregistrer ») :
  dans le cadre décoré (`.pal`), rien qui dépende de qui regarde (boutons « Ajouter » / « Personnaliser », texte d'aide et erreurs sont AU-DESSUS ou
  en dessous) ; une liste avec stickers (`.pal.fixe`, posé par `palOpen`) a la même mise en page sur téléphone et ordinateur (une colonne de 420 px
  au plus, cartes compactes) ; la zone des boutons d'une carte a une hauteur fixe (« Modifier » chez soi = « Je l'offre » + « Participer » chez les autres).
  « Modifier ce cadeau » de l'administrateur (en « Mode gestion ») ou du gestionnaire sur la liste d'un autre : crayon ✏️ posé sur le coin de la photo (`admEdit`), hors du flux.
  Avec des stickers, le titre est « La liste de X » pour tous, propriétaire compris (pas « Ma liste »). Écart restant, voulu (règle 1) : l'ordre des
  cadeaux diffère chez le propriétaire (ni « Déjà pris » en bas, ni tri « Très envie »).
- 20 thèmes prêts à l'emploi ; deux thèmes ne doivent jamais avoir la même apparence (`themeOn` coche le thème en cours). Fonds sombres `espace`,
  `neon` (`data-night`, `NIGHT()`). Polices décoratives chargées seulement si une liste vue ou l'éditeur s'en sert (`loadFont`).
- Listes fermées EN DOUBLE (page : `PAL`, `FONDS`, `PACKS`… ; base : `noel_style_clean`, `noel_gift_deco`) :
  `node supabase/functions/style-parity.test.mjs` compare la page à la migration `2026-12-17-noel-fiche` (et vérifie que
  `2026-12-19-noel-corrections`, qui redéfinit `noel_style_clean`, garde les mêmes listes) ; avant elle `2026-12-15-noel-stickers` (copie de `2026-12-09-noel-galaxie`
  avec la borne de `y`) et vérifie `schema.sql`.
  Ajouter une valeur = migration AVANT la page (sinon « invalid »).
- Écran `#style` (`#style/<id>` pour un enfant) : son code est dans `site/editeur.js`, chargé à la demande (`needEditor()` dans `load()`). Script
  classique qui partage les variables globales de la page (`sdraft`, `home`, `render`…) et pose ses propres écouteurs sur `app` ; il ne doit rien
  exécuter au chargement. Servi en `no-cache` (le serveur revalide les `.js`). Décor d'un cadeau (et sa section) : DANS le formulaire de `#modifier/<id>` ET de l'ajout (6 décembre 2026 : `ddraft.id` = 0, envoyé par `noel_gift_deco` avec l'`id` renvoyé par `noel_gift_save`), avant l'unique « Enregistrer » (`decoCard`, bloc `.decobox`, sections d'après `decoSecs`).
  L'éditeur affiche la VRAIE liste en entier (`listView(style, sel)` : classes `edit fixe`, seuls les stickers réagissent ; `canvasHtml`, deux cadeaux
  d'exemple si la liste n'a pas pu être lue), barre du haut (retour avec « Quitter sans enregistrer ? » si le style diffère, annuler, rétablir,
  Enregistrer) et tiroir du bas (`sheetHtml`, onglets Thèmes, Stickers, Couleurs, Textes, Plus ; `sdraft.tab`). Sticker choisi : ses outils
  remplacent le tiroir (« C'est bon », ou toucher la liste ailleurs). Un nouveau sticker se pose dans la partie visible (`spotForNew`) ; la page
  défile seule quand on glisse près du bord. Barre du bas de l'appli cachée sur `#style`.
- Stickers dessinés (`k:"v"`, clé `v` dans `SVGS`, dessins dans `SVG_ART` de la page, migration `2026-12-23-noel-fetes`) : tampon Pôle Nord,
  étiquette kraft, houx, couronne, étoile, fleur, soleil, feuille, ballons. Créations originales en SVG en ligne, sans `id`. Fonds de saison
  `printemps`, `ete`, `automne`, `fete` ; thèmes « Pôle Nord », « Printemps », « Été », « Automne », « Anniversaire ».
- Ouvertures : `paquet`, `enveloppe` (cachet de cire à l'initiale), `gratter` (carte à gratter au doigt sur le titre, `scratchInit`, « Tout découvrir
  d'un coup ») cachent la liste jusqu'au geste (`GATES`, `gateHtml`) ; `confettis`, `hyperespace`, `rideaux`, `neige` se jouent par-dessus (`playEffect`).
- Effet d'ouverture : le toucher dans l'éditeur (Plus → « À l'ouverture de la liste ») le joue aussitôt (`playOpening` ; paquet = fenêtre d'aperçu
  avec la porte, puis confettis). Ne touche pas au « une fois par 24 h » (`o_…`).
- « 👀 Voir ce que voit ma famille » (lien discret en bas de sa liste, sous « Tu ne vois pas ce qui est pris » ; bouton 👀 dans la barre de l'éditeur, sur le style non
  enregistré) : `famView`, remis à faux à chaque changement d'écran. La liste est rendue comme chez les autres (titre « La liste de X », tri « Très envie »,
  boutons « Je l'offre » visibles mais `inert`), TOUS les cadeaux montrés libres : l'aperçu ne doit jamais rien dire des réservations (règle 1).
- Fiche de l'accueil (migration `2026-12-17-noel-fiche`, choix de Dorian : réglée dans le PROFIL, plus dans « Décorer ») : `ficheHtml`, section
  « Ma fiche sur l'accueil » (moi et les listes que je gère), aperçu en direct, chaque choix enregistré au toucher (`ficheSet`, `noel_style_save` avec tout
  le style). Clés `tc` (couleur), `te` (emoji du coin), `av`, `fr` (`FICHE_KEYS`). Sans `tc` / `te` : la couleur et le premier emoji de la liste, comme avant.
  « Tout effacer » de l'éditeur garde la fiche. `toPayload` est dans la page (partagé avec l'éditeur).
- Réglage de lecture : « Masquer les styles des autres listes » (`localStorage` `plain`).
- Fond Auto / Clair / Sombre (`themeMode`, profil) : gardé sur le COMPTE (8 décembre 2026, « ça le retire tout seul des fois quand ils relancent » ; migration
  `2027-01-19-noel-theme`) : sur iPhone, Safari et l'icône de l'écran d'accueil ont chacun leur mémoire, et Safari l'efface. `noel_members.theme`, `noel_theme_save`,
  `noel_faces.theme` (l'emporte sur l'appareil ; null = jamais choisi : la page y envoie le choix de l'appareil). Copie dans `localStorage` `theme` pour l'ouverture ;
  `themePend` empêche une relecture d'écraser un choix en cours d'envoi. Pour tous, sans clé. Essai : `supabase/tests/theme.sql` (passé sur PGlite ; échoue sans la migration).
  Rappel : une liste avec photo de fond impose clair ou sombre tant qu'elle est à l'écran (`phTone`), sans toucher au réglage.
- « Bravo pour la déco » (migration `2026-12-21-noel-bravo`, choix de Dorian) : un seul bouton « 🤍 Bravo pour la déco ! » / « 💚 Tu as dit bravo »,
  sans texte libre, SOUS le cadre `.pal` d'une liste décorée d'un autre (`likeHtml`, `isStyled` ; rien avec `plain` ni dans « Ce que voit ma famille »).
  Porte sur la liste, jamais sur un cadeau (règle 1). Table fermée `noel_style_likes` (une ligne par personne et par liste, jamais effacée :
  retirer = `liked_at` null, journalisée). `noel_style_like` (qui voit la liste, ni le propriétaire ni qui la gère, liste décorée),
  `noel_style_likes` (propriétaire et gestionnaires : prénoms, « 💚 Léa et Papi aiment ta déco » ; les autres : `mine` et le nombre).
  Limite acceptée : une réaction montre au propriétaire que la personne a ouvert sa liste. Essai : `supabase/tests/bravo.sql`.

## Habillage
**Toute l'année (24 décembre 2026, demande de Dorian : « la DA ne doit plus du tout être Noël ») :** couleurs par défaut de `:root` = bleu encre (action principale),
mimosa et corail en décor ; `BG_L` / `BG_D` (JS) suivent ; « Commandé » (`--blue`) en turquoise hors saison ; petite scène paquets et ballons (`SCENE`). Logo permanent
sans rien de Noël : `design/logo.svg` → `node design/logo.mjs` ; manifeste « Listes de la famille » / « Listes ». Les décors choisis par chacun ne changent pas : la personne
voit « 🎨 Ta liste est encore habillée pour Noël » (`xdecoBar`). Hors saison, un thème « sapin » pose sa couleur verte en couleur libre (`thK`, `editeur.js`).
**En saison :** Festif mais DISCRET (une version chargée a été refusée « trop ») : vert sapin = action principale, rouge et or en décor, guirlande immobile, flocons
discrets, liseré sucre d'orge sur la barre du bas, sapins avec cadeaux. `--err` réservé aux erreurs et suppressions.
Saison : ce décor (et le titre « Listes de Noël », « Noël dans N jours ») seulement du 1er novembre au 25 décembre inclus, date de l'appareil (`seasonNow`, `NOEL`, même règle dans le script de tête ;
`data-season="noel"` sur `<html>`, règles CSS préfixées) ; le reste de l'année page sobre, « Listes de la famille ». Les styles des listes ne changent pas. Thème sombre, clair ou
automatique, texte agrandi. Gros boutons, téléphone d'abord.

## Mise en page (refonte du 2 décembre 2026, choix de Dorian)
- Titres en Fraunces (`--f-display` par défaut), texte en Figtree ; intertitres `h2` en petites capitales. Les polices des listes décorées
  (`data-font`) gardent la main sur titre, noms de cadeaux et prix.
- Accueil : bonjour + compte à rebours + petite scène (`SCENE`, saison seulement), filtre par groupe si plus d'un (`hgroup`, `localStorage` `hg` ; pastilles
  sur une ligne qui défile depuis le 3 décembre, choix en cours plein avec ✓),
  UNE grille en 2 colonnes sans doublon (listes gérées d'abord, « Tu gères sa liste » ; personnes sans aucune idée en dernier), une seule indication par tuile (nouveautés, sinon
  anniversaire dans les 30 jours, sinon « N idées restantes » d'après `free` de `noel_home`, « Tout est déjà pris », « Pas encore d'idée »), « ✓ N » si j'offre déjà quelque chose. REFUSÉ : accueil type tableau de bord.
- Carte de cadeau : photo à gauche (92 px), tout le haut ouvre le produit (pas de fiche : refusé), « Je l'offre » + « Participer » côte à côte ;
  pris par un autre → bloc « Déjà pris · N » en bas, lignes compactes (`miniHtml`) ; après « Je l'offre », message avec « Annuler » (`toast(text, undo)`).
  Liste décorée avec stickers (`.pal.fixe`) : ancienne géométrie gardée (photo 112 px, boutons empilés, zone de 124 px) pour ne pas déplacer les stickers.
- Ma liste : « Ajouter une idée » + « 🎨 Décorer » sur une ligne ; « Décorer » n'est PLUS dans le profil (choix de Dorian).
- Profil en lignes groupées (Moi, Affichage avec fond Auto / Clair / Sombre `themeMode`, Le site, Administration). « Moi » (3 décembre, demande de Dorian) :
  prénom et anniversaires (le mien, puis ceux des listes gérées) se LISENT d'abord (`vrow` : libellé, valeur, « ✏️ Modifier ») ; le toucher ouvre la modification
  sur place (`pedit` = `name` ou `bd:<id>`, `peditSet`), « Enregistrer » / « Annuler » / Échap ; refermée après l'enregistrement et à chaque changement d'écran.
- « 💡 Une suggestion pour le site » (`#idee`, migration `2026-12-16-noel-suggestions`) : chacun écrit (`noel_suggest`, 1 000 caractères,
  10 par heure, table `noel_suggestions` fermée, jamais effacée) ; l'administrateur les lit sous le formulaire (`noel_suggestions`) et coche « ✓ Lu »
  (`noel_suggestion_done`). Réponses (migration `2026-12-20-noel-reponses`) : l'administrateur répond sous chaque suggestion
  (`noel_suggestion_reply`, texte vide = effacer, répondre marque lu) ; chacun voit SES suggestions et la réponse (`noel_my_suggestions`,
  section « Tes suggestions » de `#idee`) ; « ● Dorian t'a répondu » dans le profil tant que `#idee` n'a pas été ouvert (`localStorage` `rep`).
  Essai : `supabase/tests/reponses.sql`. Pastille de « J'offre » = ce qui reste à acheter.
- « Quoi de neuf ? » (`NEWS`, `newsOpen`, `newsMaybe` dans la page) : après une mise en ligne, la première ouverture montre un diaporama des nouveautés
  pas encore vues sur cet appareil (`localStorage` `vu` = dernier numéro vu) : une diapo colorée par nouveauté (gros emoji `e` qui flotte avec trois petits `o`,
  ou `v:"tile"` = la vraie fiche de la personne), points, « Suivant », « C'est parti ! 🎉 » (confettis). Plusieurs mises à jour manquées : fusionnées, 5 diapos
  au plus (`big` d'abord), le reste sur une diapo « Et aussi… ». Jamais pendant une saisie ni dans l'éditeur. Nouvelle connexion : rien d'ancien (`signedIn` pose `vu`).
  Profil → « ✨ Quoi de neuf ? » : tout l'historique par date. **À chaque mise en ligne visible par la famille : ajouter une entrée EN HAUT de `NEWS`**
  (`n` + 1, mots simples, une phrase par point, `go` vers l'écran à essayer, `who` `list`/`admin` si besoin ; rien sur les réservations de sa liste).
- Ordinateur (≥ 900 px ; refait le 3 décembre, « la meilleure version PC », champ libre de Dorian) : barre du haut (nom du site, Listes, Ma liste,
  J'offre, bouton Ajouter, avatar), présente aussi sur « Ajouter » / « Modifier » (classe `pc`, cachée sur téléphone). Une largeur de page `--pcw`
  (1160 px) ; mise en page par écran d'après `main[data-r]` (posé par `render`) : accueil large (tuiles de 176 px), listes en grille (cartes de
  320 px ; en-tête de « Ma liste » sur une ligne), « J'offre » en deux colonnes (total collé à gauche), profil en deux colonnes, éditeur avec le
  tiroir en panneau à droite (Thèmes ouvert par défaut, `edWide`), anciennes listes figées `.pal.fixe` agrandies par `zoom` (pas dans l'éditeur).
  Survol des tuiles, cartes et boutons ; sapins des côtés seulement à partir de 1640 px. Le téléphone ne change pas.

## « Depuis ta dernière visite » (2 décembre 2026, choix de Dorian : fenêtre à l'arrivée, PAS une page ; migration `2026-12-22-noel-depuis`)
- Fenêtre (style de « Quoi de neuf ? », `sinceOpen`) montrée à l'arrivée seulement s'il s'est passé quelque chose ; après « Quoi de neuf ? »
  s'il est montré ; jamais pendant une saisie, dans l'éditeur, la gestion, ni sans réseau (`sinceMaybe`, `sinceOk`). Au retour après 1 h sur
  un site resté ouvert, on refait le point. Profil → « 👋 Depuis ta dernière visite » relit la dernière (`localStorage` `off:depuis`).
- Date de la dernière visite sur le SERVEUR (table fermée `noel_since`, une ligne par compte, non journalisée : pas une donnée de liste).
  `noel_since` : la première fois, note la date et ne renvoie rien ; ensuite `people` (listes de mes groupes et listes gérées, jamais la mienne :
  idées ajoutées, sauf sur une liste que je gère ; cadeaux pris, participations, offres multi par d'autres que moi, avec les prénoms),
  `offers` (ce que j'offre : modifié, retiré, déjà reçu), `likes` (bravos sur ma déco ou celle d'une liste gérée), `replies`.
  `noel_since_done(p_token, p_at)` (avec le `now` renvoyé, la date ne recule jamais) dès que la fenêtre s'affiche, ou tout de suite s'il n'y a rien.
- Page (6 décembre 2026, demande de Dorian : « laisse juste les trucs vraiment intéressants ») : plus de « cadeaux pris par… » dans la fenêtre ; elle garde les nouvelles idées, ce que j'offre
  (modifié, retiré, déjà reçu), les anniversaires, les bravos et les réponses. La base renvoie toujours `taken` / `by` (pas de migration) : la page les ignore.
- Règle 1 : TOUJOURS compté par liste (« Papi : 2 cadeaux pris par Léa »), jamais par personne qui offre (« Léa a pris 2 cadeaux » laisserait
  deviner par élimination ce qui est sur sa propre liste, surtout pour l'administrateur qui voit tout). Les listes vues seulement comme
  administrateur n'y sont pas. Anniversaires : côté page, d'après `noel_home`, quand le « J − 7 » est passé depuis la dernière visite.
  Essai : `supabase/tests/depuis.sql`.

## Mode simple, aide, bienvenue (3 décembre 2026, choix de Dorian ; migration `2026-12-24-noel-simple`)
- Mode simple (grands-parents) : `noel_members.simple`, sur le COMPTE (suit la personne d'un appareil à l'autre ; copie dans `localStorage` `simple`
  pour s'appliquer dès l'ouverture). Réglé dans le profil (« 👓 Mode simple », `noel_simple_save`), au premier accueil, ou par l'administrateur
  (fiche `#famille/<id>` et « Ajouter une personne », `noel_admin_simple`). Rendu par `noel_faces.simple` et `noel_admin_views`. Page : `simpleMode`,
  `setSimple`, `data-simple` sur `<html>` (contraste renforcé, contours de 2 px). Effets : aucun décor ni sticker (pas même les siens, `styleOf`),
  pas de « Décorer », de fiche de l'accueil, de « Ce que voit ma famille », de décor du cadeau, de prix payé, de case « à plusieurs » (sauf déjà cochée),
  de « Participer » (sauf participation déjà commencée) ; bouton « 🔗 Voir l'article » ; phrases à la place des pastilles (« ✓ Tu lui offres déjà
  2 cadeaux », « Nouvelle idée ») ; « Quoi de neuf ? » sans les nouveautés marquées `deco:1` (à mettre sur toute nouveauté de déco).
- « ❓ Besoin d'aide ? » (`#aide`, `aideView`) : 4 réponses dépliables en gros caractères ; « 🙋 Prévenir Dorian » (un toucher) ou un petit texte,
  envoyés par `noel_suggest` (préfixes « 🙋 », « ❓ Aide : »), lus dans `#idee`. Liens : profil (Le site) et bas de l'accueil.
- Bienvenue (`welcomeOpen`) : à la toute première connexion (activation, ou premier code par le prénom ; pas après un code oublié), 3 écrans
  (« Ajoute tes idées », « Choisis en secret », « La surprise est gardée ») puis le choix « Tout simple » / « Avec les décorations »
  (le choix pré-réglé par l'administrateur est proposé en premier). Rien sur les réservations de sa liste (règle 1).
- Notifications et icône d'écran d'accueil proposées au bon moment (`nudgeMaybe`), plus dès l'arrivée : après avoir ouvert la liste de quelqu'un,
  ou sa liste une fois qu'elle a une idée ; une seule à la fois (notifications d'abord), au plus une tous les 3 jours (`nudgeAt`) ; « Non merci »
  ne la repropose plus (`tipPush`, `tip`). L'accueil ne propose plus que la photo de profil (`tip`).

## Grand tri, seconde main, occasions, fêtes (3 décembre 2026, idées de Dorian ; migration `2026-12-25-noel-occasions`)
- « ♻️ Seconde main bienvenue » : case du formulaire (`noel_gifts.used`, `noel_gift_save` paramètre `p_used`), puce sur la carte pour tous. Pas une
  modification (`changed_at`). Mode simple : case cachée sauf déjà cochée.
- Grand tri (`triBar`, `triView`) : d'octobre au 24 décembre, sur sa liste ou une liste gérée, si des idées ont plus d'un an (`added` de `noel_list` =
  date d'ajout ou du dernier « Je le veux toujours »). Une idée à la fois : « 💚 Je le veux toujours » (`noel_gift_keep`, pose `kept_at`, même réponse
  libre ou pris) / « Retirer » (`noel_gift_delete`, corbeille). Une fois par an et par liste sur l'appareil (`localStorage` `tri<id>`). Jamais basé
  sur les réservations (règle 1).
- Occasions spéciales (🍼 naissance, 🏡 crémaillère, 💍 mariage, 🎓 diplôme, 🎉 fête ; choix d'implémentation : une PARTIE de la liste de la personne,
  pas une liste à part, pour garder toutes les mécaniques et la surprise) : l'administrateur l'ouvre dans `#famille/<id>` (`occasionCard`,
  `noel_admin_occasion` : genre, date, titre 40 car. ; `p_kind` null = fermer). `noel_members.occasion_kind/date/title` ; `noel_occasion_of` = ouverte
  jusqu'à 15 jours après la date. Idée « pour l'occasion » : case du formulaire, cochée par défaut à l'ajout (`p_occasion` ; `noel_gifts.occasion_on`
  = date de l'occasion). `noel_list` : `occ` par cadeau, `member.occasion` ; section en haut de la liste (`listView`), « Les autres idées » ensuite.
  `noel_home` : `occasion` (moi, gérées, groupes) → indication de la tuile (après les nouveautés) et bandeau sur son propre accueil. Occasion passée
  ou fermée : les idées redeviennent ordinaires. Naissance : sur le profil enfant du bébé.
- Fête des mères / des pères : `noel_members.parent` (`mere` / `pere`, `noel_admin_parent`, boutons radio de la fiche), `fete` dans `noel_home` et
  `noel_list`. Bandeau `feteHtml` sur l'accueil 14 jours avant jusqu'au jour (dernier dimanche de mai, ou premier de juin si Pentecôte ; 3e dimanche
  de juin), vers la liste de chaque maman ou papa, jamais à soi-même.
- Accueil : « Joyeux Noël X ! » le 25 décembre, « Bonne année X ! » le 1er janvier (confettis doux une fois, `o_jour`), comme l'anniversaire. Hors
  saison (`!NOEL`) : les 2 prochains anniversaires de la famille (`bdnext`, vers leur liste) à la place du compte à rebours.
- Liens pièges (`trapText`, écran « Ajouter ») : panier, compte, recherche (Google, Amazon `/s`, `/search`…), suivi de colis → message doux
  `[data-trap]` ; un second « Continuer » passe quand même (`trapSeen`).
- Éditeur : « 🎲 Décore pour moi ! » (sous le texte d'aide et dans Thèmes, `data-dice`) : `randomLook` tire une des `AMBIANCES` (couleur, fond,
  police, forme, séparateur et 3 stickers d'une même famille, aux coins), jamais deux fois de suite la même.
- Essai : `supabase/tests/occasions.sql` (passé sur PGlite avec `multi`, `simple`, `annee`, `anniversaire`, `offre`, `fetes`, `depuis`,
  `corrections`, `notifications`, `bravo`, `reponses`).

## Délai de livraison, aimant, textes des stickers (3 décembre 2026, idées de Dorian ; migration `2026-12-26-noel-livraison`)
- Délai lu à l'ajout (jamais réactualisé) : `findShip` (schema.org `shippingDetails`, `parse.js`), sinon Gemini sur la page (`delivery_min/max`, gardé seulement
  si la page parle de livraison), sinon la recherche Google du produit (`delivery`), sinon une recherche du délai du magasin (`storeShip`, mise en cache
  7 jours par site, sources obligatoires). `ship: [min, max]` en jours (0 à 60, `cleanShip`). Enregistré par `noel_gift_save` (`p_ship_min`, `p_ship_max` ;
  null = garder, sauf si le lien change : effacé), colonnes `noel_gifts.ship_min/max`, pas une modification. Rendu SEULEMENT à celui qui offre
  (`noel_home.offering` : `ship`, et `at` = date de sa prise), jamais dans `noel_list` (règle 1).
- « J'offre » (`lateOf`, `dueOf`) : pas encore acheté et date (Noël, anniversaire ou occasion de la personne, dans les 60 jours) à moins de `max + 3`
  jours → « ⏰ Attention : le site annonce entre X et Y jours de livraison (Noël dans N jours). » et « ⏰ À commander bientôt » volet fermé ;
  sans date en vue : après 10 jours de prise. Formulaire : « 🚚 Livraison annoncée : … » dans le message sous le lien.
- Aimant des stickers (`dragTo` de `editeur.js`) : à moins de 2,5 % (x) ou 2 points (y) du milieu ou d'un autre sticker, il s'y colle, fine ligne
  guide (`.edguide`) et petite vibration.
- Textes : bulle 60 caractères, post-it 120 (`STK_TXT_B`, `STK_TXT_P` ; `noel_style_clean` redéfinie, vérifiée par `style-parity.test.mjs`).
  Post-it long : classe `long` (texte plus petit). Essai : `supabase/tests/livraison.sql`.

## Stickers en plus et recherche (3 décembre 2026, demande de Dorian ; migration `2026-12-31-noel-stickers-plus`, appliquée sur le dev et en production le 3 décembre, page `d9ff555`)
- 555 stickers emoji de plus (711 en tout), en 22 paquets (`PACKS_PLUS` dans le bloc des tables de la page : chaînes séparées par des espaces ;
  un paquet peut reprendre un emoji d'`EMOJIS`). `STK_EMOJIS` = `EMOJIS` + `PACKS_PLUS` : accepté SEULEMENT pour les stickers (`k:"e"`, `cleanStyle`) ;
  signature, emoji de la fiche, avatar et décor d'un cadeau gardent `EMOJIS`. Base : tableau `plus` de `noel_style_clean` (nouveaux seulement),
  `noel_gift_deco` inchangée. Chaque emoji : un seul point de code avec `Emoji_Presentation` (affiché en couleur partout), rien d'Unicode 14+.
- Recherche dans l'onglet Stickers de l'éditeur (`editeur.js` : `STK_MOTS` = mots-clés français sans accents de CHAQUE sticker, nom du paquet en plus ;
  `stkFind` : chaque mot doit commencer un mot-clé, pluriel simple retiré, mots entiers d'abord ; trouve aussi les dessins `SVGS`). Le champ `[data-stkq]`
  ne redessine que `[data-stkres]` (il garde la main pendant la saisie). Derrière la clé bêta `stickers-plus` (paquets en plus ET recherche) ; NEWS n° 11.
- `style-parity.test.mjs` vérifie : `plus` = `STK_EMOJIS` moins `EMOJIS`, un point de code coloré par sticker, des mots-clés pour chacun.
  Essai : `supabase/tests/stickers-plus.sql` (passé sur PGlite avec `accroches` et `fetes` ; échoue bien sans la migration).
  Nouveau sticker emoji : l'ajouter à `PACKS_PLUS`, au tableau `plus` d'une NOUVELLE migration, et à `STK_MOTS`.

## Molette d'angle des stickers (3 décembre 2026, demande de Dorian ; migration `2027-01-01-noel-angle`, appliquée sur le dev et en production le 3 décembre, page `96e4fd0`)
- Sticker choisi dans l'éditeur : une molette (`rotHtml`, `rotTo`, `[data-rot]` dans `editeur.js`) remplace « ↻ Pencher » ; on tourne la poignée,
  le sticker suit en direct, angle exact de -180 à 180° (`STK_RMAX` de la page ; `noel_style_clean` : copie exacte de `2026-12-31-noel-stickers-plus`
  avec la borne de `r` élargie, vérifiée par `style-parity.test.mjs`). Aimant à 0, ±45, ±90, ±135, 180° ; flèches du clavier (Maj : 15°) ;
  « ⬆ Tout droit ». Avec la clé, les outils du sticker sont compacts (`.edtools.mini` : molette, petits boutons à icône avec leur nom en
  `aria-label` / `title`, « ✓ OK » ; ~113 px de haut sur téléphone au lieu de ~340) pour laisser voir le placement.
  Clé bêta `molette` (sans elle : l'ancien bouton et l'ancien volet) ; NEWS n° 12. Migration AVANT la page.

## Suivi de colis (5 décembre 2026, demande de Dorian : « la version automatique directement » ; migration `2027-01-02-noel-suivi`, appliquée en production le 5 décembre, page `4644a4f`, et sur le dev le 6 décembre)
- Dans « J'offre », sous chaque cadeau que j'offre (prise seule, offre multi, participation) : « 📦 Ajouter le suivi du colis » → on colle le lien reçu par
  e-mail ou le numéro (`trackParse` : numéro trouvé dans le lien, `?code=`, `#nums=`, chemin ; Amazon = lien seul, son suivi demande d'être connecté).
  Carte `.trk` (`trackHtml`) : état (`TRK` : en route, en livraison aujourd'hui, point relais, livré le…, souci, numéro inconnu), dernier événement, lieu,
  « Vérifié … · mis à jour tout seul », « Ouvrir le suivi » (lien collé, sinon `t.17track.net`), Modifier, Retirer. Volet fermé : « 🚚 Un colis arrive ».
  Rafraîchi par `tick` (20 s) sur `#offre`. Clé bêta `suivi` ; NEWS n° 13 ; mode simple : rien tant qu'aucun suivi n'est posé.
- Base : table fermée `noel_tracks` (une ligne par cadeau et par personne qui offre ; journalisée sur les changements de numéro ou de lien et les
  suppressions, pas sur les relectures). `noel_track_save(token, gift, number, url)` (deux vides = retirer ; seulement sur un cadeau que j'offre,
  `noel_i_offer` ; 20 changements par jour), `noel_tracks(token)` (les miens seulement). Règle 1 : rien dans `noel_list`, `noel_home`, ni pour qui gère la liste.
  `noel_track_due()` / `noel_track_result(...)` : clé de service seule (jamais relayées). Essai : `supabase/tests/suivi.sql` (passé sur PGlite ; échoue sans la migration).
- Serveur `server/track.ts` (`startTrack`) : toutes les 15 min de 9 h à 21 h (Paris), 17TRACK API v2.4 (`/register` une fois par numéro, `/gettrackinfo`
  par paquets de 40, 3 demandes/s). Passage à « en livraison », « point relais », « livré » ou « souci » → notification à celui qui offre seulement
  (appareils renvoyés par `noel_track_result`, envoi par `push.ts`). Clé `TRACK17_API_KEY` dans Coolify (par Dorian) ; sans elle rien ne tourne,
  `GET /functions/v1/noel-track` répond `{"on":false}` et la page garde le lien (« Ouvrir le suivi »). Offre gratuite de 17TRACK : 200 numéros
  une seule fois pour un nouveau compte (puis payant) ; les relectures d'un numéro déjà annoncé ne recomptent pas. Les numéros partent chez 17TRACK
  (service extérieur). Essai : `deno test --allow-env --allow-read server/track.test.ts`.
- Jamais essayé avec la vraie API 17TRACK (format de réponse pris dans sa documentation v2.4).
- États « À commander / Commandé / Livré » (5 décembre, demande de Dorian : « qu'on gère manuellement + que le lien gère » ; migration
  `2027-01-03-noel-etats`, appliquée en production le 5 décembre, page `5dab790`, sur le dev le 6 décembre ; même clé bêta `suivi`) : trois boutons (`stateBox`, `.seg.ostate`) à la place de « C'est acheté »
  (prise seule, offre multi, acheteur d'une participation). « Commandé » = `bought` coché, comme avant. Choix manuel dans `noel_tracks.state`
  (`todo`, `ordered`, `delivered`) + `state_at`, posé par `noel_offer_state` (coche ou décoche `bought` via `noel_mark_bought`) ; une ligne de
  `noel_tracks` peut n'avoir qu'un état (contrainte `noel_tracks_quoi`). Le lien gère : poser un suivi coche `bought` et efface un « À commander » ;
  17TRACK « livré » coche `bought`. Page (`stateOf`) : le choix manuel, sauf si la livraison annoncée par le transporteur est plus récente ; sinon
  livré (transporteur), commandé (`bought` ou suivi), à commander. Bilan du haut : « 1 à commander · 3 commandés · 2 livrés ». Retirer le suivi garde
  l'état choisi. Changements d'état non journalisés. Essai : `supabase/tests/etats.sql` (passé sur PGlite avec `suivi`, `offre`, `multi`, `annee`).
- « Emballé » (8 décembre 2026, demande de Dorian : « ajoute une partie emballé » ; migration `2027-01-18-noel-emballe`, appliquée sur le dev et en production le 8 décembre, page `0180dd5` ; clé bêta `emballe`,
  NEWS n° 28) : quatrième bouton après « Livré » (`noel_tracks.state` = `wrapped`, coche `bought` comme « Commandé » ; `nStates()`, `.ostate.four`, 2 × 2 sur
  téléphone). Une livraison annoncée par le transporteur ne remplace jamais « Emballé » (`stateOf`). Les cadeaux emballés restent dans le volet de la personne,
  rangés en bas (`wrapped`), « · 🎀 N emballés » sous son nom ; bilan du haut : « · 🎀 N emballés ». REFUSÉ par Dorian : une partie « Emballés » à part en bas de
  la page (« ce serait le bordel »). Sans la clé, un « Emballé » déjà posé s'affiche « Livré ».
  Essai : `supabase/tests/emballe.sql` (passé sur PGlite avec `etats` et `suivi` ; échoue sans la migration). Migration AVANT la page.

## Réactions sous une liste (6 décembre 2026, demande de Dorian ; migration `2027-01-06-noel-reactions`, appliquée sur le dev et en production le 6 décembre, page `b0f1b8e` ; clé bêta `reactions`, NEWS n° 17)
- Remplace le seul « 🤍 Bravo pour la déco ! » (sans la clé : l'ancien bouton) par six réactions 💚 😍 🎉 👏 😂 🔥, chacune avec son compteur EN DESSOUS (`rxHtml`, `.rx`) :
  on en met plusieurs, on les retire d'un toucher (affiché tout de suite, la base confirme ; refus = tout relu). Mêmes règles que « Bravo » : sur la LISTE, jamais un cadeau
  (règle 1) ; liste décorée seulement ; ni la sienne ni une liste gérée. Ordre sous la liste : vœux d'anniversaire, réactions, « Demander plus d'idées ».
- La personne (et qui gère) voit les compteurs et « Léa, Papi et Hugo ont réagi à ta liste » (prénoms, sans dire qui a mis quoi) ; les autres, les compteurs et leurs propres choix.
- Base : le 💚 reste dans `noel_style_likes` (aucune migration de données, « Depuis ta dernière visite » le compte toujours) ; les cinq autres dans la table fermée
  `noel_list_reactions` (journalisée, jamais effacée : retirer = `reacted_at` null). `noel_react(p_token, p_member, p_emoji, p_on)`, `noel_reactions(p_token, p_member)`.
  Liste des six EN DOUBLE : page (`REACTS`) et `noel_react`. Essai : `supabase/tests/reactions.sql` (passé sur PGlite ; échoue sans la migration).
  Pas encore : les nouvelles réactions (hors 💚) ne figurent pas dans « Depuis ta dernière visite ».

## Qui est en ligne (6 décembre 2026, demande de Dorian ; migration `2027-01-04-noel-enligne`, appliquée sur le dev et en production le 6 décembre, page `f3b18bf` ; clé bêta `enligne`, NEWS n° 15)
- Accueil : pastille « 🟢 3 en ligne » (3 avatars, `hereHtml`) à côté du compte à rebours (`.hrow`), aussi quand on est seul (« Seulement toi », « Tu es seul en ligne » en mode simple ; 6 décembre, demande de Dorian), cachée tant que la première réponse n'est pas arrivée ; mode simple :
  « 3 personnes en ligne », sans avatars. Le toucher ouvre une fenêtre (`hereOpen`, style de « Depuis ta dernière visite ») : chaque personne, « Voir sa liste »
  si je peux l'ouvrir (`hereList`), « Et toi 👋 ». Pastille et fenêtre se mettent à jour sur place (`hereSync`), jamais de `render`.
- Page : `herePing` toutes les 25 s tant que le site est à l'écran, « je pars » (`p_away`) quand l'onglet est caché, fermé ou à la déconnexion.
- Base : table fermée `noel_presence` (une ligne par compte, non journalisée : pas une donnée de liste), `noel_here(p_token, p_away)` : les personnes
  de mes groupes vues depuis moins de 75 s (tout le monde pour l'administrateur), moi exclu, prénom et `hasList` seulement, jamais ce qu'elles regardent (règle 1).
  Les personnes qui offrent seulement (`has_list` faux) y apparaissent (sans « Voir sa liste »). Essai : `supabase/tests/enligne.sql` (passé sur PGlite ; échoue sans la migration).

## Demander plus d'idées (6 décembre 2026, demande de Dorian ; choix de Dorian : ANONYME ; migration `2027-01-05-noel-demande`, appliquée sur le dev et en production le 6 décembre, page `f3b18bf` ; clé bêta `demande`, NEWS n° 16)
- Liste d'un autre : sous le cadre décoré, avant « Bravo » (`askHtml`) : « 🙏 Demander plus d'idées » + « Léa ne saura pas que c'est toi » ; envoyée :
  « ✓ Demande envoyée · Annuler ». TOUJOURS proposé (même si rien n'est pris, même liste vide) : une demande ne doit pas dire « tes cadeaux sont pris » (règle 1).
- Chez soi (et listes gérées) : ligne `askLine` (motif du grand tri, `.tribar.askbar`) sur l'accueil (`askHome`) et au-dessus de sa liste (`askBar`) :
  « 🙏 Encore des idées ? · 2 demandes, sans dire qui » → Ajouter ; ✕ = « C'est noté » (`noel_idea_asks_seen`). Jamais de prénom.
  Demande Dorian : textes courts, rien d'inutile.
- Base : tables fermées `noel_idea_asks` (liste × personne, jamais effacée, annuler = `asked_at` null) et `noel_idea_ask_seen` ; non journalisées (pas des
  données de liste). En cours = moins de 30 jours et aucune idée ajoutée depuis (`noel_ask_open`) : ajouter une idée y répond. `noel_ask_ideas(p_token, p_member, p_on)`
  (ni sa liste, ni une liste gérée, `noel_sees`, `has_list`), `noel_idea_asks(p_token)` (`lists` : [{id, n}] ; `asked` : mes demandes en cours).
  Essai : `supabase/tests/demande.sql` (passé sur PGlite ; échoue sans la migration). Pas encore : notification à la personne, ni dans « Depuis ta dernière visite ».

## Mon merci (6 décembre 2026, demande de Dorian ; migration `2027-01-07-noel-merci`, appliquée sur le dev et en production le 6 décembre, page `b0f1b8e` ; clé bêta `merci`, NEWS n° 18)
- Chacun enregistre à l'avance un petit mot vocal (20 s) et choisit un GIF pour SA liste (ou celle d'un enfant qu'il gère) : Profil → « 🎙️ Mon merci » (`#merci`,
  `#merci/<id>`, `merciView`). Quand quelqu'un prend un cadeau (« Je l'offre », « J'en offre un aussi »), CELUI QUI OFFRE entend et voit le merci aussitôt
  (`thxAfterTake`, `thxShow`, bouton « 🔊 Écouter le merci » si le téléphone refuse la lecture automatique). Le propriétaire n'est prévenu de rien (règle 1) :
  il ne relit que ce qu'il a enregistré (`noel_thanks_mine`). Aperçu : « 👀 Voir ce que verra celui qui offre ». Pas de merci sur « Participer » (pas encore).
- Base : table fermée `noel_thanks` (une ligne par liste, jamais effacée, journalisée ; retirer = colonnes à null). Audio 500 o à 250 Ko (webm, mp4, ogg, mpeg),
  GIF 500 o à 700 Ko (signature `GIF8`) : le serveur relaie 1 Mo au plus, donc deux envois séparés (`noel_thanks_save(p_member, p_kind, p_data, p_mime)`,
  20 par heure et par liste). Chaque version a un identifiant au hasard ; `noel_thanks(p_member)` ne le donne qu'à qui OFFRE quelque chose sur cette liste
  (`noel_i_offer`), sinon réponse vide, comme une liste sans merci. `noel_thanks_get(id)` : clé de service seule, jamais relayée ; le serveur sert `/merci/<id>`
  (`serveThanks`). La CSP autorise `media-src 'self' blob:`. La page télécharge le son et le joue depuis la mémoire (Safari lit mal un son sans « Range »).
- Recherche de GIF (6 décembre 2026, demande de Dorian : « choisir DEPUIS le site ») : dans `#merci`, « 🔎 Chercher un GIF » ouvre un champ et une grille de 12 résultats ; un toucher
  enregistre (`gifPanel`, `gifSearch`, `gifPick`, `thxSave`). La galerie reste en « Ou depuis ma galerie ». Serveur `server/gifs.ts` (`/functions/v1/noel-gif`, API Giphy, clé `GIPHY_API_KEY`
  posée dans Coolify par Dorian ; sans elle `GET` répond `{"on":false}` et la page ne propose que la galerie). La page n'envoie JAMAIS d'adresse : elle envoie l'identifiant d'un résultat,
  le serveur télécharge le GIF (`media*.giphy.com` seulement, https, sans redirection, signature GIF8, 700 Ko au plus) et le renvoie. Contenu « g » seulement. Plafonds : 30 recherches
  et 20 choix par membre et par heure, 80 appels Giphy par heure pour le site (la clé bêta Giphy en permet 100). « Propulsé par GIPHY » affiché. Le GIF choisi est gardé chez nous
  (`noel_thanks`), pas relié à Giphy. Essai : `deno test --allow-env --allow-read server/gifs.test.ts`. Jamais essayé avec la vraie clé Giphy.
- (Ancien choix, remplacé par la recherche quand la clé est posée) GIF pris dans la galerie du téléphone.
  Le format d'enregistrement dépend du navigateur (`MediaRecorder` : webm sur Android et ordinateur, mp4 sur iPhone). Essai : `supabase/tests/merci.sql` (passé sur PGlite).
  Jamais essayé sur un vrai téléphone (micro, lecture automatique, GIF de la galerie).

## Diagnostics et droits des fonctions « clé de service » (6 décembre 2026, demande de Dorian : « que TOUT fonctionne à coup sûr, intègre une récolte de données si nécessaire »)
- Panne trouvée : `noel_thanks_get` (lue par le serveur avec la clé de service pour `/merci/<id>`) n'avait pas `grant execute … to service_role` ; elle répondait 404, donc GIF cassé et son muet.
  Migration `2027-01-09-noel-merci-droits`. **Toute nouvelle fonction lue par le serveur seul : `grant execute … to service_role` ET `revoke` de `public`, `anon`, `authenticated`.**
- Essai de bout en bout `node design/essai/e2e-merci.mjs` (vrai serveur Deno + vraie base PGlite reliés par un faux PostgREST qui applique le rôle de la clé reçue ; `sans-droits` reproduit la panne).
- Récolte : la page signale ce qui échoue (`diag(kind, info)`, une fois par type et texte) à `POST /functions/v1/noel-diag` (`server/diag.ts`) : types fixes (`music-error`, `music-muted`, `music-blocked`,
  `music-search`, `gif-search`, `gif-pick`, `gif-img`, `thx-save`, `thx-audio`, `thx-img`, `rec-format`, `rec-mic`), texte court nettoyé, navigateur abrégé, 30 par heure et par membre, une ligne `[diag] …` dans les journaux
  du serveur (Coolify). Jamais de donnée de liste ni de réservation (règle 1). Pas de table, pas d'écran : à ajouter si Dorian veut les lire dans la page.
- Vocal en WAV (migration `2027-01-10-noel-merci-wav`, 6 décembre : « on n'entend que la première seconde » sur iPhone, le MP4 de `MediaRecorder` ne se relit pas en entier) : la page enregistre elle-même (`thxStart`, `wavOf` : AudioContext + ScriptProcessor,
  mono, 11 025 Hz, 16 bits, ~441 Ko pour 20 s, `audio/wav`) ; la base accepte `audio/wav` (RIFF…WAVE) jusqu'à 480 Ko. `MediaRecorder` reste en repli seulement. Les vocaux MP4/WebM déjà enregistrés restent permis.
- Merci avec du son (vocal ou effet sonore) : la musique de la liste se met en pause pendant la fenêtre du merci et reprend à sa fermeture (`musHold`, 8 décembre 2026, demande de Dorian).
- Musique : jamais de volume 0 au départ (le lecteur restait muet) ; `unMute()` toujours ; sur iPhone le volume du lecteur est ignoré (`MUS_IOS`). Diagnostic `music-state` 4 s après le départ (muet ? volume ?).
- iPhone : la musique peut démarrer en sourdine sans geste ; le premier toucher rend le son (`musUnmute`), la pastille affiche 🔇 en attendant. Le GIF du merci cassé n'efface plus la carte (`document` « error »).

## Musique de la liste (6 décembre 2026, demande de Dorian : « n'importe quoi depuis YouTube », avec le moment où ça démarre ; migration `2027-01-08-noel-musique`, appliquée sur le dev et en production le 6 décembre, page `6c65246` ; clé bêta `musique`, NEWS n° 19)
- Dans « Décorer » → Plus → « 🎵 Musique de la liste » (`musicPanel`, `editeur.js`) : on cherche sur YouTube (si `GET /functions/v1/noel-music` répond `{"on":true}`) ou on colle un lien
  (`ytParse` : youtu.be, watch, shorts, embed, music.youtube.com ; un `?t=1m30s` du lien donne la seconde de départ), on règle la seconde de départ avec une jauge (la durée
  vient du lecteur après la première écoute), « ▶ Écouter d'ici » joue depuis là. Enregistré dans le style : `mu` = `{v: identifiant YouTube (11 car.), t: seconde, n: titre ≤ 60}`
  (`noel_style_clean` : copie exacte de `2027-01-01-noel-angle` + la clé `mu` ; essai `supabase/tests/musique.sql`, passé sur PGlite). Rien d'enregistré sans « Enregistrer ».
- Lecture (`musicSync`, appelé à chaque `paint`) : en ouvrant la liste, la musique démarre toute seule à la seconde choisie, volume bas (22 %, fondu), reprend à cette seconde
  quand le morceau finit, s'arrête en quittant la liste ou l'onglet caché. Si le navigateur refuse le son sans geste (iPhone surtout), une petite pastille ronde 🎵 en haut à droite
  (`#musbtn`, barres animées quand ça joue) : un toucher COUPE LE SON ou le remet (6 décembre, demande de Dorian : la musique démarre toute seule par défaut ; `musmute` dans `localStorage`, valable sur toutes les listes ; icône 🔇 quand c'est coupé). Si le navigateur refuse le son sans geste (iPhone), elle démarre au tout premier toucher sur la liste (`pointerdown`, une fois par liste), sans rien demander. Profil → « 🎵 Musique sur les listes » (`localStorage` `musoff`)
  la coupe partout. Jamais en mode simple (comme les décors) ; la lecture est AUSSI derrière `feat("musique")` : la famille n'entend rien avant la validation dans `#beta`.
- Démarrage plus rapide (8 décembre 2026, demande de Dorian : « que ce soit instantané ») : sur l'accueil, s'il y a une liste avec musique, connexion à YouTube
  et API chargées d'avance (`musWarmUp`) ; toucher, survoler ou viser une tuile `data-go="liste/<id>"` met le morceau en attente (`musPrep`, `cueVideoById`, rien
  n'est joué). Télécharger les morceaux (yt-dlp) : écarté, contraire aux conditions de YouTube et à la règle 6. Mesuré sur ordinateur, fichiers déjà en cache :
  0,47 s au lieu de 0,67 s ; le gain doit être plus grand sur téléphone (pas encore mesuré).
- Lecteur officiel YouTube (IFrame API, `host` = youtube-nocookie.com) dans `#musbox`, invisible (1 px de zone utile, opacité 0). Réserve connue : les règles de YouTube demandent un lecteur
  visible d'au moins 200 × 200 px ; c'est un usage privé en famille, à revoir si Dorian veut être strict (lecteur visible dans la pastille). Certaines vidéos refusent l'intégration
  (erreur 101/150) : l'éditeur le dit (« Cette vidéo ne peut pas être lue ici »), la pastille disparaît. La recherche n'ajoute que des vidéos « intégrables » (`videoEmbeddable`).
- Serveur : `server/music.ts` (API officielle YouTube Data v3 `search.list`, clé `YOUTUBE_API_KEY` posée dans Coolify par Dorian ; sans elle la recherche est éteinte et la page ne propose
  que « coller un lien »). Membres connectés seulement, 30 recherches par heure et par membre, 90 par jour pour le site (le quota gratuit de Google : 10 000 unités par jour, 100 par recherche),
  mêmes recherches gardées 24 h en mémoire. CSP : `script-src` ajoute `https://www.youtube.com`, `frame-src` `https://www.youtube-nocookie.com https://www.youtube.com`
  (toute nouvelle source externe passe par `CSP`). Vie privée : lire une musique charge YouTube chez chaque personne qui ouvre la liste (Google voit son adresse IP).
  Essai : `deno test --allow-env --allow-read server/music.test.ts`. Jamais essayé avec la vraie clé de recherche ni sur un vrai téléphone.

## Fond en photo, bannière, recadrage (6 décembre 2026, demande de Dorian ; migration `2027-01-12-noel-photos-fond`, PAS encore appliquée ; clés bêta `fond-photo` et `cadrage`, NEWS n° 21)
- Style : `bg` (photo de fond, mêmes règles que `cv`, gardée si déjà dans le style : `p_keep`), `cp` (`b` = bannière en bas de la liste, sinon en haut), `cs` (taille de la bannière :
  `f` fine 84 px, `m` moyenne 116, `h` haute 220, sinon grande 150 comme avant). `noel_style_clean` : copie exacte de `2027-01-08-noel-musique` + ces trois clés. Essai : `supabase/tests/photos-fond.sql`
  (passé sur PGlite). Migration AVANT la page. `style-parity.test.mjs` échoue déjà avant ce changement (« migration de l'angle … schema.sql » : les migrations `2027-01-01` à `-06` ne sont pas dans `schema.sql`).
- Fond photo : `#pagebg > .bgph` (calque fixe de 480 px au plus, centré, léger voile de la couleur du fond), posé par `syncBg` d'après `data-bgphoto` du cadre `.pal`. Rendu SEULEMENT avec `feat("fond-photo")`
  (bannière en bas, taille et fond : `coverHtml(st, bottom)`, `palOpen`). Éditeur : plis « Bannière » et « Fond de la liste » (Plus).
- Lisibilité (7 décembre, demande de Dorian) : sur un fond photo (`data-palphoto` sur `<html>`), tout texte posé directement sur la photo a une plaque
  unie automatique (CSS près de `.bgph` ; marge en `box-shadow`, sans changer la géométrie ; pour tous, sans réglage ni clé). Nouveau texte hors
  carte sur une liste : l'ajouter à ce sélecteur. Pas de choix de couleur du texte (inutile sur un motif chargé).
- Système « beau sur n'importe quel fond » (8 décembre, demande de Dorian sur la liste d'Emma ; plaques puis halo essayés et REFUSÉS : « les gros blocs, c'est
  pas terrible ») : rien n'est posé sur les textes. `phToneOf(id)` mesure la photo une fois (32 × 32 points : moyenne → clair ou sombre, `pht<id>` ; 10e et
  90e centiles de luminance, `phs<id>`). Tant que la photo est à l'écran, `phTone` impose le thème de la page (`applyTheme`). `phLegible` calcule (en sRGB,
  comme `color-mix`) le voile juste nécessaire (`--veila` de `.bgph::after`, blanc sur photo claire, noir sur sombre) pour que le texte courant ait 4,5:1
  sur les 10 % de points les pires, et fonce ou éclaircit la couleur de la liste (`--phmain` sur `.pal`) pour 3:1 (titre, intertitres, compte à rebours,
  anniversaire). Le texte gris hors cartes passe en couleur d'encre ; l'humeur reste une pastille en verre. Sans effet sur la géométrie. Attention : `paint`
  ignore un HTML identique, d'où `syncBg()` (et non `render`) après la mesure. Banc : photos de test locales (hors git) `design/essai/photos/<id>.jpg`, captures `fond-photo-*`.
- Recadrage (`cropAsk(fichier, {title, ratios, max})` dans la page, partagé avec `editeur.js`) : fenêtre où l'on glisse, pince, molette, barre de zoom (dézoom permis : marges blanches) ; rend un JPEG recadré,
  rien n'est envoyé par elle. Utilisé pour la photo de profil, la bannière (format selon la taille), le fond (9:16), les stickers photo ; « ✂️ Recadrer » sur le cadeau, la bannière et le fond
  (`photoBlob` reprend la photo : la nôtre, ou celle d'un magasin via `noel-image`). Souvenirs du livre : pas recadrés. Jamais essayé sur un vrai téléphone (pincer, glisser).

## Commentaires sous une liste (6 décembre 2026, demande de Dorian : « pas anonyme le tout » ; migration `2027-01-11-noel-commentaires` ; clé bêta `commentaires`, NEWS n° 20)
- En bas de la liste d'un autre : « 💬 Commentaires » (`cmtHtml`), un petit mot (300 car.) avec le PRÉNOM de l'auteur (jamais anonyme). Le propriétaire (ou qui gère sa liste)
  répond sous chaque commentaire (une réponse par commentaire, modifiable, retirable) ; l'auteur ou le propriétaire (ou l'administrateur) supprime (`cmtDo`, confirmation en deux temps).
  Le propriétaire voit sur sa liste la ligne « 💬 N commentaires attendent ta réponse » (`cmtBar`). Texte d'aide : « ne dis pas ce que tu offres » (règle 1 : rien sur les réservations).
- Base : table fermée `noel_comments` (journalisée, jamais effacée : supprimer = `removed_at`). `noel_comment_add` (qui voit la liste, ni le propriétaire ni qui la gère ; 20 par heure),
  `noel_comment_reply`, `noel_comment_remove`, `noel_comments(p_token, p_list)` (100 derniers, `can_write`, `owner`, `unanswered`, `mine`, `can_remove` ; comptes supprimés exclus).
  Essai : `supabase/tests/commentaires.sql` (passé sur PGlite). Pas encore : notification ni ligne dans « Depuis ta dernière visite ».

## Frais de port (7 décembre 2026, demande de Dorian ; migration `2027-01-13-noel-port` ; clé bêta `frais-port`, NEWS n° 22)
- Champ facultatif « Frais de port (€) » sous le prix (ajout et modification ; mode simple : seulement s'il y en a déjà). 0 = « livraison gratuite ». Saisi à la main, jamais lu sur le magasin.
- Affiché à côté du prix sur la carte et dans « J'offre » (`portOf`, `portText`) ; ajouté au total de « J'offre » (pas à une participation ni à un prix payé) et signalé à part sous « Ta liste : … en tout ».
  Pas montré sur les lignes compactes « Tu offres » / « Déjà pris ».
- « Port payé » dans « J'offre », sous « Prix payé » (offrant seul ou acheteur d'une participation) : colonnes `paid_port` des trois tables de prise, `noel_paid_port`,
  `noel_ports.paid` (les miens seulement, règle 1). Total : prix payé + port payé ; sans prix payé, prix indicatif + port payé (sinon port de la liste).
  Remis par « Annuler » (`releaseUndo`). Limite : passer une idée prise en « plusieurs » perd le port payé.
- Base : `noel_gifts.ship_cost`, `noel_gift_port(p_token, p_id, p_port)` (appelée après `noel_gift_save`, pas une modification), `noel_ports(p_token)` (listes que je vois et cadeaux que j'offre).
  `noel_gift_save`, `noel_list`, `noel_home` inchangés. Essai : `supabase/tests/port.sql` (passé sur PGlite).

## Stickers figés, texte après la pose (7 décembre 2026, demande de Dorian ; migration `2027-01-14-noel-cadenas`)
- Cadenas (clé bêta `cadenas`, NEWS n° 23) : « 🔒 Figer » dans les outils du sticker choisi ; clé `lk` du sticker (`cleanStyle`, `toPayload`, `noel_style_clean`). Figé : ni glissé, ni tourné,
  ni enlevé ; le doigt fait défiler la page par-dessus ; un toucher le choisit pour « 🔓 Libérer ». Un thème ou « Décore pour moi » remplace quand même les stickers.
- Bulle et post-it (pour tous) : posés vides (« … »), le texte s'écrit ensuite dans les outils du sticker ; sans texte à l'enregistrement, ils ne sont pas gardés.
- Essai : `supabase/tests/cadenas.sql` (passé sur PGlite).

## Effets sonores du merci (7 décembre 2026, demande de Dorian : de vrais sons « comme sur les sites de boutons » ; clé bêta `sons`, NEWS n° 24 ; aucune migration)
- Dans « Mon merci » : « 🔊 Chercher un effet sonore » (les sons du moment en France, puis recherche) ou « 📁 Un son de mon téléphone ». Toucher = écouter, « 💚 Garder ce son » : il remplace la voix
  (`noel_thanks_save` type audio) ; celui qui offre l'entend comme le vocal. MP3 gardé tel quel (≤ 480 Ko et ≤ 20 s), sinon les 20 premières secondes en WAV (`sndPrepare`). Il faut aussi la clé `merci`.
- Serveur `server/sounds.ts` (`/functions/v1/noel-sound`) : source myinstants.com, SANS API officielle (page de recherche publique lue avec un en-tête honnête ; robots.txt ne l'interdit pas ;
  aucune condition d'utilisation trouvée). Peut casser si le site change ; s'il refuse, on n'insiste pas (règle 6). La page n'envoie jamais d'adresse. 40 recherches et 80 écoutes par membre et par heure.
  Sons ajoutés par des internautes (extraits parfois protégés ou grossiers) : usage privé. Essai : `deno test --allow-env --allow-read server/sounds.test.ts`.
- Une première version avec 18 sons fabriqués par calcul a été REFUSÉE par Dorian (voir commit `ca99a65`).

**7 décembre 2026 : migrations `2027-01-13-noel-port` et `2027-01-14-noel-cadenas` appliquées sur le dev et en production, page `2c6ceeb` en ligne** (frais de port, cadenas, effets sonores ; clés bêta à valider par Dorian).

## Liste privée (7 décembre 2026, demande de Dorian ; migration `2027-01-16-noel-privee`, appliquée sur le dev le 7 décembre (page `9e42131`), en production le 8 décembre ; clé bêta `privee`, NEWS n° 25)
- En haut de « Ma liste » (et d'une liste gérée) : interrupteur « Ma liste / 🔒 Privée · N » (`listTabs`) ; écran `#privee`, `#privee/<id>` (`privateView`). Mode simple : seulement s'il y a déjà des idées privées.
- Le formulaire habituel (lien, capture, photo) avec « Où la mettre ? » (`draft.priv`) ; ouvert depuis la liste privée, « En privé » est déjà choisi. Modification : `#modifier/p<idée>/<personne>`.
  Pas d'occasion, de section ni de décor tant que l'idée est privée.
- « 🎁 Mettre sur ma liste » (une confirmation) : `noel_private_move` crée le cadeau par `noel_gift_save` (mêmes contrôles, plafond de 100), une seule fois. Pas de retour d'un cadeau vers la liste privée (pas demandé).
- Base : table fermée `noel_private_ideas`, À PART de `noel_gifts` (aucun écran, compteur ni notification existant ne peut la montrer), journalisée, jamais effacée (retirer = `removed_at`, corbeille).
  Accès : la personne ou qui gère sa liste, PAS l'administrateur. Essai : `supabase/tests/privee.sql` (passé sur PGlite ; échoue sans la migration). Migration AVANT la page.
- Brouillon (8 décembre 2026, demande de Dorian ; migration `2027-01-21-noel-brouillon`, appliquée sur le dev et en production le 8 décembre, page `c86a9a1` ; clé bêta `brouillon`, NEWS n° 29) : en HAUT de la liste privée, un texte libre
  (`pnHtml`, `pnote`) pour noter des idées en vrac, une par ligne. Enregistré tout seul 1,2 s après la dernière frappe, en quittant le champ, l'écran ou l'onglet (`pnFlush`),
  « ✓ Enregistré » ; jamais de `render` pendant la frappe (état et lignes mis à jour sur place). Chaque ligne : « ➕ » ouvre l'ajout privé prérempli avec le nom (`noteSeed`, `fromPage`).
  Base : table fermée `noel_private_notes` (une ligne par liste, journalisée, jamais effacée : le texte vide reste une ligne ; 5 000 caractères ; 600 enregistrements par heure),
  `noel_private_note(p_token, p_member)`, `noel_private_note_save(p_token, p_member, p_text)` (même texte : rien ne change). Même accès que les idées privées (`noel_private_ok` :
  pas l'administrateur). Deux gestionnaires qui écrivent en même temps : le dernier gagne. Écran (8 décembre, « cohérent avec TOUT le site ») : même ordre que « Ma liste » (qui, onglets, « Ajouter une idée privée », en-tête `.privhead` avec avatar et « 🔒 Rien que pour toi · N idées »), brouillon, « Mes idées privées » ; cartes à deux boutons (« Mettre sur ma liste » + « Modifier », le lien du magasin dans la ligne du prix) ; lignes du brouillon dans un volet (`.pnfold`) ; sur ordinateur, même grille que « Ma liste » (`main[data-r="privee"]`). L'onglet ouvert est toujours visible dans `.ltabs` (`paint`). Essai : `supabase/tests/brouillon.sql` (passé sur PGlite ; échoue sans la migration).

## Plusieurs listes (7 décembre 2026, demande de Dorian ; migration `2027-01-17-noel-listes`, appliquée sur le dev le 7 décembre (page `9e42131`), en production le 8 décembre ; clé bêta `listes`, NEWS n° 26)
- Choix de Dorian : chacun crée ses listes (et celles d'un enfant qu'il gère) ; on les ouvre seulement (pas de fermeture / réouverture) ; elles REMPLACENT les occasions (`occOk` est faux avec la clé ;
  les idées d'une occasion restent sur la principale ; la carte « occasion » de la gestion disparaît quand `listes` est validée pour tous). Limite : « Chacun une seule liste » plus haut est dépassé.
- La liste principale = les idées sans `list_id`. Onglets en haut (`listTabs` : Principale, les autres, 🔒 Privée, + Liste) ; adresse `#liste/<personne>/<liste>`. Genres (`KINDS`, EN DOUBLE avec la migration),
  nom (30 car.) et date facultatifs, 8 au plus. Date : « Dans N jours », tuile de l'accueil (45 jours), alerte de livraison. Accueil : toucher une personne qui a plusieurs listes ouvre un menu (`wlMenu`).
- « Où la mettre ? » du formulaire (`whereHtml`) ; depuis la liste privée, « Mettre sur ma liste » demande laquelle. « Déjà reçus », corbeille et grand tri : sur la principale. Stickers et style : ceux de la personne.
  Supprimer une liste (`removed_at`) renvoie ses idées sur la principale.
- Base : table fermée `noel_wishlists` (journalisée, jamais effacée), colonne `noel_gifts.list_id` ; `noel_wishlists`, `noel_wishlist_save`, `noel_wishlist_remove`, `noel_gift_wishlist`. `noel_list`, `noel_home`, `noel_gift_save`
  inchangées : sans la clé, tout est sur une seule liste. Réservations et surprise inchangées. Essai : `supabase/tests/listes.sql` (passé sur PGlite ; échoue sans la migration). Pas encore : compteurs, notifications et « Depuis ta dernière visite » par liste.

## Le prix a changé ? (8 décembre 2026, demande de Dorian ; choix de Dorian : le PROPRIÉTAIRE valide, ANONYME ; migration `2027-01-23-noel-prix`, appliquée sur le dev le 8 décembre et en production le 9 décembre (page `9a362df`) ; clé bêta `prix`, NEWS n° 31)
- Sur la liste d'un autre : menu ⋯ → « 💶 Un prix a changé ? » (`ptipPick` : tous les cadeaux de la liste, puis `ptipOpen`) ; dans « J'offre », bouton « 💶 Le prix a changé ? » sous chaque
  cadeau (« Prix indiqué : 39 € » une fois envoyé ; « Retirer ma suggestion »). Rien dans les cartes (géométrie des stickers inchangée).
- La personne (et qui gère sa liste) : ligne « 💶 Un prix à vérifier » au-dessus de sa liste (`ptipBar`, après `cmtBar`) et dans « Pour toi » ; fenêtre `ptipAnswerOpen` : « 45 € → 39,90 € (2 personnes
  l'ont signalé) », « Mettre à jour » / « Non ». Jamais de prénom. Mettre à jour ne compte pas comme une modification (`changed_at`), comme un prix changé dans le formulaire.
- Règle 1 : proposé pour TOUS les cadeaux (libres, pris, offerts par moi), même réponse de la base. Limite acceptée : une suggestion montre que quelqu'un s'est intéressé à CE cadeau.
  `noel_usage_deny` et `USG_DENY` refusent `price_tip` / `ptip`.
- Base : tables fermées `noel_price_tips` (cadeau × personne, jamais effacée, retirer = `price` null, non journalisée) et `noel_price_tip_seen` (dernière réponse par cadeau). En cours = après la dernière
  réponse, moins de 60 jours, cadeau ni retiré ni reçu, prix différent du prix actuel. `noel_price_tip(p_token, p_gift, p_price)` (20 par heure), `noel_price_tips(p_token)` (`lists`, `mine`),
  `noel_price_tip_answer(p_token, p_gift, p_price)` (null = « Non »). Essai : `supabase/tests/prix.sql` (passé sur PGlite ; échoue sans la migration). Migration AVANT la page.

## Mes colis (8 décembre 2026, demande de Dorian : « que ma mère sache quoi aller chercher et où » ; migrations `2027-01-22-noel-colis` et `2027-01-24-noel-colis-fusion`, appliquées sur le dev le 8 décembre et en production le 9 décembre, page `9a362df` ; clé bêta `colis`, NEWS n° 30)
- Dans « J'offre », en haut (`colisHtml`) : la boîte mail se relie une fois, puis les colis arrivent tout seuls. Sections : « À aller chercher » (groupé par lieu,
  code de retrait, date limite, « Y aller »), « En route », « À ranger » (« C'est pour quel cadeau ? » : suggestions, prendre le cadeau si besoin), « Commandés », « Récupérés ».
  Boutons « ✓ Récupéré » (toast « Annuler »), « Pas un cadeau ».
- Relier : Gmail en 2 touchers (OAuth `gmail.readonly`, appli Google non vérifiée « en production », 100 personnes au plus) ; Yahoo, Orange, iCloud, autres : IMAP avec un
  mot de passe d'application (guide Yahoo dans la page, `IMAP_HOSTS`) ; ou « Coller un e-mail ». 3 boîtes au plus par personne. Secrets chiffrés (AES-GCM, `MAIL_KEY`), jamais renvoyés à la page.
- Serveur `server/mail.ts` (`/functions/v1/noel-mail`, `startMail` toutes les 10 min de 7 h à 23 h ; première lecture : 45 jours ; 40 e-mails à Gemini par boîte et par tour ;
  `MAIL_DAY_MAX` 500) ; `server/mail-read.ts` (pur : tri des sujets, texte nettoyé, consigne Gemini, `parseMail` : numéro, code et lien gardés seulement s'ils sont ÉCRITS dans l'e-mail).
  Notifications (8 h à 22 h) : prêt à retirer, en livraison, livré, souci, colis à ranger. Variables Coolify (par Dorian) : `MAIL_KEY` (32 octets en base64), `GOOGLE_CLIENT_ID`,
  `GOOGLE_CLIENT_SECRET` (redirection `https://<site>/functions/v1/noel-mail/google`), `GEMINI_API_KEY` ; sans elles, `GET` répond `{gmail:false…}` et la page ne propose pas le moyen.
  Le serveur a besoin de `--allow-sys=hostname` (bibliothèque `imapflow`, Dockerfile).
- Règle 1 : un colis n'est vu que par celui qui le reçoit ; jamais rattaché ni proposé pour un cadeau de SA liste ; un colis qui ressemble à un cadeau de sa liste est gardé
  « ignoré » sans détail (`own`). `noel_usage_deny` refuse aussi `parcel|colis|mail` (`USG_DENY`).
- Base : tables fermées `noel_mail_links` (jamais effacées, retirer = secret effacé + `removed_at`) et `noel_parcels` (journalisée sur le cadeau). Page : `noel_parcels`, `noel_parcel_set`,
  `noel_mail_links`, `noel_mail_unlink`. Clé de service seule (jamais relayées) : `noel_mail_link_save`, `noel_mail_due`, `noel_mail_result`, `noel_mail_context`, `noel_parcel_ingest`,
  `noel_parcel_seen`. Un colis rattaché remplit le suivi (`noel_tracks`) et l'état « Commandé » / « Livré ».
- Essais : `supabase/tests/colis.sql` (passé sur PGlite ; échoue sans la migration), `deno test --allow-env --allow-read server/mail-read.test.ts`. Jamais essayé avec un vrai Gmail,
  un vrai Yahoo ni la vraie API Gemini.
- Revue du 8 décembre (migration `2027-01-24-noel-colis-fusion`, appliquée sur le dev le 8 décembre) : e-mails sans version texte (Colissimo) lus depuis leur HTML
  (`htmlText`, `bodyText` : avant, Gemini recevait un texte vide) ; numéro « #9L37… » gardé sans le « # » ; doublons regroupés (`noel_parcel_dedupe` : même numéro,
  même commande en chiffres, même magasin et même cadeau, e-mail de transporteur sur le seul colis en cours du magasin ; `merged_into`, jamais effacé ; un choix de la
  personne l'emporte) ; numéro = au moins « expédié » ; cadeau trouvé par un numéro collé à la main ; retirer un colis d'un cadeau retire son numéro ; e-mail pas compris
  retenté une fois (`noel_mail_skips`, 3 derniers jours relus). Page (`pView`) : « Livré » / « Emballé » choisi à la main ferme le colis ; « en livraison » depuis 36 h
  sans nouvel e-mail = livré. Essai : `supabase/tests/colis-fusion.sql` (passé sur une copie du dev).

## Usage du site (8 décembre 2026, demande de Dorian : « récupérer le maximum d'informations » ; migration `2027-01-20-noel-usage`, appliquée sur le dev et en production le 8 décembre avec `2027-01-19-noel-theme`, page `ba74187`)
- Choix de Dorian : par PRÉNOM ; une liste ouverte notée par son TYPE seulement (`liste:moi`, `liste:geree`, `liste:autre`), jamais QUI est regardé ; gardé 1 an ;
  lu dans Salle des machines → « 📊 Usage » (`#createur/usage`, `usageView`, périodes 7 j / 30 j / 3 mois / 1 an). Pas de clé bêta (invisible pour la famille).
- Page (bloc « Usage du site » juste avant `feat`) : `usgStart` (visite : téléphone / tablette / ordinateur, système, navigateur, icône de l'écran d'accueil ou navigateur,
  taille, sombre, mode simple, bêta, notifications, « Voir comme »), `usgScreen` (appelé par `render` : écran `usgRoute` sans chiffres, secondes VISIBLES), boutons
  (`usgTapName` : `go:<écran>` ou le premier `data-…`), fonctions (`rpc` : tout ce qui n'est pas dans `USG_READS`, réussie 1 / refusée 0), nouveautés en test affichées
  (`feat` pendant le PREMIER dessin d'un écran seulement, `usg.cap`). Envoi groupé (`usgFlush` : toutes les 60 s, à 60 événements, à la sortie en `keepalive`) ;
  nouvelle visite après 30 min cachée.
- **Règle 1** : rien de ce qui touche à offrir, même en compteur (l'administrateur voit les « Pris par X » chez les autres : un total de prises par personne laisserait
  deviner par soustraction ce qui est pris sur SA liste). `USG_DENY` (page) en double avec `noel_usage_deny` (base, refuse aussi) ; sur la liste d'un autre, dans
  « J'offre », dans les cartes, les feuilles et le merci : seuls les boutons de `USG_SAFE`. Nouveau bouton ou fonction qui touche à offrir : vérifier qu'il tombe sous `USG_DENY`.
- Base : table fermée `noel_usage` (non journalisée, pas une donnée de liste, effacée après 1 an par `noel_usage_send`), `noel_usage_send(p_token, p_sess, p_events)`
  (100 par lot, 1 500 par heure et par compte, noms sans nombre de 2 chiffres, appareil : clés fixes), `noel_usage_stats(p_token, p_days)` (administrateur seul).
  Essai : `supabase/tests/usage.sql` (passé sur PGlite ; échoue sans la migration). `design/essai/serve.mjs` : `GET /_usage` montre les lots reçus.

## Profil d'une personne (13 décembre 2026, demande de Dorian : « un profil sur chaque personne, qu'on puisse personnaliser, et voir tous les cadeaux que la personne a pris, sauf sur la liste » ; migration `2027-01-26-noel-personne`, PAS encore appliquée ; clé bêta `personne`, NEWS n° 34)
- Écran `#personne/<id>` (`personView`, `prof`) : avatar, prénom, petit mot (160 car.), anniversaire, « 🎁 Voir sa liste », puis « Ce que X offre » regroupé par liste (nom du cadeau, photo, prix indicatif, « Participe »). Entrées : menu ⋯ d'une liste (« Son profil » / « Mon profil »),
  Profil → « 👤 Mon profil ». Réglages (la personne, ou qui gère un profil enfant) sur le même écran : petit mot, « 👀 Montrer ce que j'offre » (vrai par défaut), lien vers « Couleur, emoji et cadre » (la fiche existante `tc` / `te` / `av`, qui colore aussi le haut du profil).
- **Règle 1 (le point délicat)** : `noel_person_offers(token, member)` ne renvoie JAMAIS un cadeau de la liste de celui qui regarde (`g.owner_id <> me.id`), seulement des listes qu'il peut ouvrir (`noel_sees`), ni retiré ni déjà reçu (`noel_received`), et AUCUN nombre ni total
  (la page n'en ajoute pas non plus) : sinon « 5 cadeaux pris, 4 affichés » trahirait ce qui est sur sa liste. Aucun montant de participation, aucune date. Réglage coupé : rien pour personne, même l'administrateur ; la personne (et qui gère) garde sa vue.
  Qui peut ouvrir un profil : soi, l'administrateur, qui gère la personne, un groupe commun (`noel_knows`). Nom en « offer » : `noel_usage_deny` le refuse dans l'usage du site (la page : `USG_DENY` et l'écran `personne` traité comme `liste:autre`).
- Base : table fermée `noel_person` (journalisée, jamais effacée), `noel_person_save(token, member, bio, show)` (soi ou profil enfant géré ; pas l'administrateur). Essai : `supabase/tests/personne.sql` (passé sur PGlite ; la règle 1 vérifiée : retirer `g.owner_id <> me.id` le fait échouer).
  Migration AVANT la page. Pas encore : notification ni « Depuis ta dernière visite », photo ou bannière propre au profil, entrée depuis une tuile de l'accueil ou un « Pris par X ».
- Piège (14 décembre) : la page se nomme `personPageView` ; elle s'appelait `personView`, déjà prise par la fiche de gestion `#famille/<id>` (la seconde écrasait la première : « Ce profil ne s'ouvre pas » partout dans la gestion). Les fonctions de la page sont globales : vérifier qu'un nom est libre (`grep -n "function nom"`).

## Ranger sa liste (14 décembre 2026, demande de Dorian ; migration `2027-01-28-noel-ordre`, appliquée sur le dev et en production le 14 décembre, page `b529858` ; clé bêta `ordre`, NEWS n° 36)
- Menu ⋯ de « Ma liste » (ou liste gérée) → `#ordre` (`ordreView`) : on GLISSE une idée ou une section par sa poignée ⠿ (`ordDrag`, pointer events : la ligne suit le doigt, les autres s'écartent,
  défilement automatique près du bord, animation `ordFlip`) ; toucher la poignée sans glisser montre ▲ ▼ ⤒ ⤓ ; clavier : ↑ ↓ sur la poignée. Jamais de numéros ni de rang affichés (choix de Dorian).
  Chaque déplacement est enregistré (`ordApply`, `noel_order_save`) ; « Remettre l'ordre d'origine ». Les autres ouvrent la liste dans cet ordre (`ordSortG`, `ordGroups`, `ordOn`) ;
  quand un ordre existe, le tri « ★ très envie » ne s'applique plus. « Sans section » reste en premier, fixe.
- Seuil (choix de Dorian : un classement sur une liste courte dirait « je veux ça, dans cet ordre » et trahirait ce qu'on recevra) : à partir de `ORD_MIN` = 10 idées seulement ;
  en dessous, ni entrée, ni écran, ni ordre appliqué ; la base refuse aussi (`noel_order_save` → `few`, remise à zéro toujours permise). Valeur EN DOUBLE (page et migration).
- Base : table fermée `noel_order` (une ligne par personne, journalisée, jamais effacée), `noel_order(token, member)` (qui voit la liste), `noel_order_save` (la personne ou qui gère
  sa liste, pas l'administrateur). L'ordre ne dépend jamais des réservations (règle 1). Essai : `supabase/tests/ordre.sql` (passé sur PGlite). Migration AVANT la page.

## Inviter hors de la famille (10 décembre 2026, demande de Dorian, refait le 13 décembre ; migration `2027-01-27-noel-invites`, appliquée en production le 13 décembre, page `eedf384` (pas sur le dev) ; clé bêta `invites`, NEWS n° 35)
- Parcours (choix de Dorian, 13 décembre : « je ne veux pas avoir à envoyer le lien, je fais confiance ») : la personne (ou qui gère sa liste) DEMANDE un prénom
  (menu ⋯ → « 💌 Inviter quelqu'un », `#inviter`, plus de numéro) ; Dorian VALIDE seulement (`#invites`, « Accepter » / « Refuser », notification) ; ensuite
  c'est la PERSONNE qui prend le lien (`noel_guest_link`, « Prendre le lien » / « Nouveau lien ») et l'envoie elle-même (SMS, WhatsApp, copie ; message avec
  le nom du site). Lien à usage unique, 7 jours ; expiré : la personne en reprend un sans repasser par Dorian. Elle ou Dorian peuvent annuler.
  Dorian invitant pour sa propre liste : accepté et lien pris tout de suite.
- Règle 1, écart voulu par Dorian : celui qui a le lien pourrait s'en servir pour entrer dans le compte invité et voir « Pris par X » sur sa propre liste. Limite acceptée (confiance).
- Invité = compte limité (`noel_members.guest`, `has_list` et `sees_all` faux, `noel_member_sees` = la liste), dans un groupe « Invités · prénom »
  (`noel_groups.guest_of`). `noel_sees`, `noel_home` et les réservations ne changent pas. Jamais « nouveau » (`noel_is_new`) : son prénom ne suffit pas à prendre le compte.
  Identifiant libre (« sophie2 »). Retirer un invité accepté : suppression de compte ordinaire. États d'une demande (`noel_guest_state`) : asked, approved, sent, expired, joined, refused.
- Notification à l'administrateur (`noel_guest_push`, ajoutée par `noel_push_due`, jamais relayée). Limite acceptée : la personne peut inviter son propre second compte, à Dorian de vérifier à la validation.
  Essai : `supabase/tests/invites.sql` (passé sur PGlite). Migration AVANT la page.

## Mode bêta-testeur (3 décembre 2026, choix de Dorian ; migration `2026-12-27-noel-beta`)
- Chacun l'active dans son profil (« 🧪 Bêta-testeur », `noel_beta_save`, `noel_members.beta`, sur le COMPTE ; caché en mode simple sauf s'il est déjà
  actif). Les nouveautés non validées ne sont visibles QUE des bêta-testeurs. L'administrateur les valide une par une (ou « Tout valider ») dans
  Profil → Administration → « 🧪 Nouveautés en test » (`#beta`, `betaView`, `noel_feature_release(p_key, p_on)`, « Remettre en test » possible ;
  `noel_features` donne les clés validées et les prénoms des bêta-testeurs). Table fermée `noel_features` (une ligne par clé, jamais effacée).
- Page : `FEATURES` (clé, emoji, titre), `feat("clé")` = bêta-testeur OU clé validée. `noel_faces` renvoie `beta` et `feats` ; copie sur l'appareil
  (store `beta`, `feats`). Seule la PAGE montre ou cache : la base répond pareil à tous. Ce qu'un bêta-testeur a déjà créé (sticker dessiné,
  ouverture, case « seconde main ») reste affiché comme avant pour les stickers et ouvertures ; seul le fait de le créer est caché
  (la puce « Seconde main », la section « occasion », le délai de livraison suivent `feat` de qui regarde).
- « Quoi de neuf ? » (choix de Dorian, revu le 3 décembre) : VALIDER ne publie rien. Une nouveauté en bêta n'a de diapo (pour tous, bêta-testeurs
  compris) que quand Dorian l'a mise dans « Quoi de neuf ? » depuis `#beta` (« 📣 Mettre dans « Quoi de neuf ? » », « Tout mettre… », « Retirer »),
  et qu'elle est validée. Stocké sans migration : clé `n-<clé>` validée dans `noel_features` (même `noel_feature_release`, administrateur seul ;
  `told(f)` dans la page). L'historique du profil suit la même règle. Mise en ligne du 3 décembre sans diaporama (choix de Dorian) : `NEWS_QUIET` = 7, les entrées sans `f`
  jusqu'à ce numéro comptent comme vues (toujours dans l'historique du profil). Entrée de `NEWS` avec `f:"clé"` ; vue = clé dans store `vuf` (pas `vu`). Nouvelle connexion : `vuf` = `*`,
  remplacé par les clés déjà publiées (`n-…`) à la réponse de `noel_faces` (rien d'ancien).
- Premier lot (19 clés) : tout ce qui est arrivé après la page `f5ae3aa` (production du 2 décembre), migrations 18 à 26 : `livraison`, `occasions`,
  `seconde-main`, `tri`, `anniv-proches`, `fetes-parents`, `liens-pieges`, `decore-moi`, `simple` (aussi les cases de l'administrateur, et
  `noel_faces.simple` n'est appliqué que si `feat("simple")`), `aide`, `bienvenue`, `livre`, `anniv` (vœux, confettis, « Joyeux anniversaire »),
  `deco-fetes` (dans `editeur.js` : `NEW_F`, `NEW_OU`, `NEW_TH`, dessins), `depuis`, `notifs`, `ecran`, `reponses`, `bravo`. Pas derrière le
  mode bêta (corrections ou améliorations) : sans réseau, « Annuler » complet, « déjà reçu » dans « J'offre », photos gardées, aimant et textes
  plus longs des stickers, « Joyeux Noël » / « Bonne année ».
- Deuxième lot (3 décembre, page `fcad9b6`) : `plein-ecran` (fond de page = thème de la liste, `syncBg`), `accroches` (l'éditeur accroche
  les stickers et en pose de nouveaux accrochés ; sans la clé, éditeur figé `edit fixe` comme avant ; les stickers déjà accrochés s'affichent pour tous).
  Pour tous : revue UI v2 (corrections et écrans), « Mode gestion ». `createur` était déjà une clé.
- Fenêtre « 🧪 Nouveautés à tester » (6 décembre 2026, demande de Dorian) : à l'ouverture, chaque VRAI bêta-testeur voit les entrées de `FEATURES` pas encore
  validées et pas encore montrées sur cet appareil (`betaPending`, `localStorage` `bvu` = `clé:v`), avec le texte de leur entrée de `NEWS` (`d`) et un bouton
  « 💬 Faire un retour » qui ouvre `#idee` prérempli (`ideeTxt`). Avant « Quoi de neuf ? » et « Depuis ta dernière visite ». Une nouveauté en test modifiée
  Le « ← » de `#idee` revient à l'accueil si on y est venu de la pastille (`ideeFrom`), sinon au profil. Les bêta-testeurs ont aussi sur l'accueil une pastille « 🧪 Suggestion / retour » (`.betapill`, à côté du compte à rebours, discrète pour ne pas ajouter un bandeau de plus) vers `#idee`.
  après coup : mettre `v:2` (puis 3…) sur son entrée de `FEATURES` pour la remontrer. Pas en « Voir le site comme… ».
- **Toute nouveauté visible par la famille : une clé EN HAUT de `FEATURES`, `feat("clé")` sur CHACUN de ses points d'entrée, et son entrée
  de `NEWS` avec `f:"clé"`.** Une nouveauté qui change la base (migration) est en production pour tous côté serveur : elle ne doit rien
  changer pour ceux qui ne la voient pas. Essai : `supabase/tests/beta.sql`.

## Messages aux bêta-testeurs (7 décembre 2026, demande de Dorian ; migration `2027-01-15-noel-messages`, appliquée sur le dev et en production le 7 décembre)
- Sanctuaire (`#createur`) → « Message aux bêta-testeurs » (`msgSection`) : texte libre (500 car., retours à la ligne), « 👀 Aperçu », « 💌 Envoyer »,
  liste des messages avec « Retirer ». Les bêta-testeurs les voient dans une fenêtre (`msgOpen`) avant « Nouveautés à tester », à l'arrivée ou au
  rafraîchissement : « C'est lu » ou « 💬 Répondre » (`#idee` prérempli). Lu = par appareil (`localStorage` `msgvu`) ; pas d'accusé de lecture.
  Pas de clé dans `FEATURES` (seuls les bêta-testeurs les reçoivent), pas d'entrée de `NEWS`.
- Base : table fermée `noel_messages` (jamais effacée : retirer = `removed_at`), `noel_message_send` / `noel_message_remove` (administrateur),
  `noel_messages` (liste vide pour qui n'est pas bêta-testeur). Essai : `supabase/tests/messages.sql` (passé sur PGlite ; échoue sans la migration).
  Migration AVANT la page.

## Profil du créateur (3 décembre 2026, demande de Dorian ; migration `2026-12-28-noel-createur`)
- L'administrateur seul a un « Sanctuaire du créateur » (`#createur`, `createurView`, Profil → Administration) : aura animée autour de sa photo
  (`a` : or, aurore, cosmos, braise, givre, prisme, eclipse), titre sous son prénom (`t` : createur, gardien, maitre, architecte, lutin, oracle),
  entrée sur sa liste chez les autres une fois par 24 h et par appareil (`e` : rayons, portail, pluie ; `divine`, `opened_` `dv…`), auréole (`h`),
  étincelles qui suivent le doigt sur sa liste (`x`, `trailOn`). Chaque choix est enregistré au toucher (`auraSet`, `noel_aura_save`).
- `noel_members.aura` (jsonb, listes fermées dans `noel_aura_clean`, pas de texte libre) ; `noel_faces.auras` pour les administrateurs que je vois.
  Page : `AURAS`, `TITRES`, `ENTREES`, `auraOf` (rien en mode simple, avec « Masquer les styles des autres », ni sans `feat("createur")`).
  Tuile légendaire sur l'accueil (`.person.legend`), titre en dégradé (`h1.dname`, `.dtitle`). Décor seulement (règle 1).
- Fond exclusif de sa liste (`f` : constellation, atelier, aube ; `FONDS_DV`, `dvPal`) : remplace le fond du style, garde le reste ; pas dans l'éditeur.
- Badge ✦ à côté de son prénom (`vb(prénom)`, `noel_faces.creators` = {id: prénom} des administrateurs que je vois, même sans aura) : tuile,
  « Pris par », « Offert par », participations, « J'offre », « Depuis ta dernière visite », bravos et vœux. Pas en mode simple.
- Salle des machines (`#createur/stats`, `statsView`, `noel_admin_stats`) : actifs de la semaine, dernière activité de chacun (estimée :
  « Depuis ta dernière visite », listes ouvertes, connexions, idées ajoutées ; jamais QUELLE liste), « pas venus depuis un mois », idées, cadeaux
  pris de la semaine SANS ceux de sa propre liste (règle 1), suggestions, nouveautés en test, photos, taille de la base, état du serveur et dernière
  mise en ligne (`/healthz` renvoie toujours « ok », plus l'en-tête `X-Started` = démarrage du serveur).
- « Voir le site comme… » (sanctuaire, `AS_MODES`, `asMode`, `setAs`, `asBar`) : mode simple, la famille (sans les nouveautés en test),
  bêta-testeur, sans les décorations. Page seulement, avec SES données (rien de plus sur sa liste), dans cet onglet (`sessionStorage` `as`) ;
  `applySimple` ne touche pas au réglage du compte (`realSimple`). Barre « Revenir » en haut. Ce qu'il touche compte pour de vrai.
  Listes en double : `node supabase/functions/aura-parity.test.mjs`. Essai : `supabase/tests/createur.sql` (passé sur PGlite). Appliquée sur le dev et en production le 3 décembre (page `bbd6688`).

## Revue UI v2 (3 décembre 2026, revue critique validée par Dorian : « fais le tout » ; `design/proposition-ui-v2.md`)
- Choix de Dorian : « 🧪 Bêta-testeur » reste ouvert à tous ; effets du créateur ADOUCIS mais gardés (animations plus lentes, moins de particules,
  entrée à 70 % d'opacité, étincelles espacées) ; « Participer » garde son nom ; « + Ajouter un cadeau pour X » et les crayons ✏️ de l'administrateur
  sur la liste d'un autre sont derrière « 🛠️ Mode gestion » (lien en bas de la liste, `gestion`, `sessionStorage`, `admOn()`). Qui gère la liste
  (profil enfant) les voit toujours.
- Corrections : « J'offre » (cadeau reçu ou retiré : ni « C'est acheté » ni « Prix payé », bouton « Retirer de ma liste », volet « 1 cadeau déjà reçu »
  au lieu d'une alerte ; vrai changement = « ⚠ 1 cadeau modifié »), `[hidden]{display:none !important}`, « Annuler » → « Je ne l'offre plus »,
  textes de l'éditeur (limites réelles, « Encore une fois » après le premier dé, « ← Retour »), bulle vidable (vide = pas enregistrée, `toPayload`),
  zones à toucher ≥ 44 px, barre du bas 13 px (13,5 en mode simple), « ✓ N » toujours de la même couleur (`--ok`), « Pas encore d'idée » d'abord sur la tuile,
  `app.inert` derrière toute fenêtre (`.wn`, `.ouvprev`), `prefers-reduced-motion` global, pas de confettis en mode simple, œillet d'étiquette,
  « Couleurs du site » (profil), phrase d'accueil sur « Ton prénom », « Je l'ai déjà reçu » en haut de `#modifier/<id>`, « Section » hors du repli.
- Écrans : accueil compact (tuiles 112 px, avatar 50 px, filtres sur une ligne qui défile, occasion en une ligne `.occline`, tuile sans idée en
  pointillés) ; « Depuis ta dernière visite » en lignes (`.wn-row`) ; liste d'un autre : « N encore libres » (`freeText`, JAMAIS sur la sienne ni dans
  l'aperçu famille), barre des participations (`.sbar`), « Déjà pris · N » replié (`.donefold`) ; Ma liste : interrupteur Moi / Jules (`.wseg`),
  « Décorer » à côté de « Ajouter une idée », « Comme ma famille » en bas de la liste, grand tri en une ligne (`.tribar`), petit « ✏️ Modifier » ; Ajouter : photo en vignette
  (`.phrow`), Nom, Prix, Lien, « Pour quand ? » (radio `when` ; Noël par défaut en saison, l'occasion hors saison si elle est dans 45 jours, `occSoon`),
  précisions repliées (`.prec`), « Enregistrer » collé en bas (`.savebtn`) ; J'offre : barre des achats, « À commander bientôt » en premier.
- Stickers accrochés (migration `2026-12-29-noel-accroches`, appliquée sur le dev et en production le 3 décembre (page `bbd6688`) ; essai `supabase/tests/accroches.sql` passé sur PGlite) :
  clé `a` d'un sticker = `cv` (couverture `.cvz` : titre, petit mot, carte de vœux), `s:<nom de section>`, `so` (titre de l'occasion), `sa`
  (« Les autres idées »), `g<id>` (partie haute d'une carte, `.top`). x en % de l'élément, y en points de 6 px depuis son haut ;
  placement libre (3 décembre, demande de Dorian) : un point est accroché à l'élément le plus bas qui commence au-dessus de lui dans sa colonne
  (`ancPick`, `ancPos` de la page, partagés avec l'éditeur et `legRun`) ; le sticker déborde sous l'élément (entre les cartes, à côté des boutons,
  jusqu'en bas de la liste ; `.stz .sp` sans plafond, l'élément porteur en `z-index:1`, les boutons restent devant). Élément plein : celui d'au-dessus. Sans migration ;
  calque `.stz` posé sur l'élément (`stkAt`) ; post-its accrochés = blocs dans le fil (`postits`, `.pblock`). Au plus 4 sur la couverture, 2 par
  section ou carte (`ANC_MAX`, en double avec `noel_style_clean` : `style-parity.test.mjs`). Élément absent (cadeau retiré, reçu, occasion fermée) :
  sticker caché ; l'éditeur le signale (« Les remettre en haut »). Les stickers suivent les cartes : l'ordre différent chez le propriétaire ne gêne plus.
  Sans `a` (anciens) : ancienne mise en page figée `.pal.fixe` (`legacy(st)`). L'éditeur accroche tout seul les stickers sans `a` à la première
  peinture (`edAfterPaint`, appelé par `render`), d'après la mise en page dans l'ordre du propriétaire (mode édition : ni « Déjà pris » ni tri,
  rien sur les réservations), y compris ceux d'un thème, du dé ou d'une copie ; enregistrer les garde. Aucune migration de données. À l'affichage (`legView`, `legRun`, derrière `feat("accroches")`), la page accroche
  elle-même les stickers sans `a` : calcul dans un cadre caché de 390 px (`iframe` srcdoc, texte normal, ordre du propriétaire, tous les cadeaux libres :
  règle 1), même résultat sur tout appareil, gardé en `localStorage` `leg<id>` ; rien n'est enregistré tant que le propriétaire n'a pas rouvert l'éditeur. Glisser (`dragAnc`) : le sticker suit le doigt, l'accroche visée
  est entourée (`.edanc`), il s'y pose au lâcher ; aimant au milieu et aux stickers de la même accroche.
  Mise en ligne : migration AVANT la page (sinon « invalid » à l'enregistrement d'un style).
- Fond plein écran (choix de Dorian, 3 décembre) : le thème de la liste décorée affichée couvre toute la page (calque fixe `#pagebg`, rempli par
  `syncBg()` après chaque `paint` et `refreshPreview` d'après la première `.pal.styled` de l'écran ; `data-palbg`, `data-palnight` sur `<html>`).
  Le cadre `.pal` garde son retrait et sa bordure (transparente) : même géométrie, les anciens stickers ne bougent pas. Le fond exclusif du créateur
  (`data-dvfond`) aussi (`aube`, clair : `data-pallight`). Fond sombre (`espace`, `neon`) : toute la page passe en couleurs de nuit.

## Audit téléphone du 3 décembre (`design/audit-mobile-2026-12-03.md`, « corrige tout ça »)
- Le texte passe devant les stickers accrochés (titre, petit mot, carte de vœux, nom et prix d'une carte, boutons : `z-index:3`, halo `text-shadow`
  sur une carte ou une couverture avec stickers). Stickers derrière (`sd`) : les bulles restent devant (`stkAt`, calque `.stz.front`).
- Nouveau sticker de l'éditeur (`spotForNew`) : posé dans l'accroche à un endroit sans texte ni autre sticker (bords d'abord, coins de la photo sur une carte).
- `syncBg` pose `data-palnight` AVANT de lire `--bg` (le fond sombre d'une liste restait sur la suivante). Effets d'ouverture retirés au
  changement d'écran ; rideaux, neige, hyperespace jamais en mode simple. Qui gère la liste n'a jamais la porte d'ouverture (`!manage`).
- Cartes : nom sur 3 lignes, précisions sur 2 (`-webkit-line-clamp`) ; « Grandes photos » en 16/10 sur téléphone ; prix 0 jamais affiché.
- « Quitter sans enregistrer ? » de l'éditeur : question dans la barre (`exitAsk`), plus de `confirm()`. Barre : 👀 Aperçu, ↶ Annuler, ↷ Rétablir
  avec leur nom ; thèmes avec un aperçu (couleur, fond de nuit, 3 stickers). Bienvenue : « Passer » (et Échap) mène au choix ; se ferme si l'écran change.
- Corbeille de la liste d'un autre : seulement pour qui gère, ou l'administrateur en « Mode gestion ». « Pour quand ? » : l'occasion par défaut si elle
  est dans 45 jours et avant Noël (`occSoon`). Tuile : l'occasion seulement dans les 45 jours, en court (`occIn`).

## Retours d'action, erreurs, formulaires (7 décembre 2026, revue UX demandée par Dorian ; pour tous, sans clé ; NEWS n° 27 dans l'historique seulement)
- Bouton touché pendant une action (`run`) : classe `.working` + `aria-busy` (petite roue après 0,25 s, « … » si animations réduites) ; les autres boutons
  pâlissent à peine. Le dernier bouton touché est noté par `tapped` (clic ou `submitter`, en capture sur `app`).
- Erreurs : `errHtml()` = encadré `.errbox` (⚠️). `fail()` montre AUSSI l'erreur en bas (`toast(text, null, "err")`, rouge, `role=alert`, 7 s) quand
  l'encadré est hors de vue ou absent (action touchée en bas d'une longue liste). Messages : 4 s, 8 s avec « Annuler ».
- Chargement : `.loading` (🎁 « Un instant, j'ouvre les listes… ») ; sans réponse ni copie : « Les listes ne s'ouvrent pas » + Réessayer.
- `data-autofocus="<clé unique>"` : le champ d'un petit formulaire qui vient de s'ouvrir reçoit le curseur UNE fois (`afKey` dans `paint`), jamais
  à chaque rafraîchissement (montant de « Participer », `.money` avec le signe €, rappel « X ne le verra pas »).
- Formulaires : `optLbl("…")` pour un champ facultatif (prix, port, lien) ; « Retirer » du formulaire d'un cadeau dans `.dzone` (séparé
  d'« Enregistrer », « Il ira dans la corbeille ») ; `scroll-padding-bottom` quand `.savebtn` est collé en bas. États vides : `.emptyl`.
- Volets (`details.fold`, `.prec`) : flèche dans une pastille. Boutons des cartes : `aria-label` avec le nom du cadeau (« Je l'offre : … »).

## Refonte v4 (8 décembre 2026, choix de Dorian ; EN PRODUCTION depuis le 8 décembre, page `054436e`, avec les migrations `2027-01-16-noel-privee` et `2027-01-17-noel-listes` ; sans clé bêta)
- Choix : couleurs « Auto » par défaut (un choix déjà fait est gardé) ; « Profil » garde son nom ; sur SA liste, toucher une carte n'ouvre jamais le magasin
  (« ✏️ Modifier » + « Voir le produit ↗ » à part, même texte que l'ancien lien pour ne pas déplacer les stickers) ; rien en production avant validation.
- Lot 1 : une seule fenêtre à l'arrivée (message bêta > « Depuis » si j'offre > Quoi de neuf > nouveautés à tester : `arriveMaybe`) ; bloc « Pour toi » de l'accueil
  (`ptLines`, 2 lignes, ✕ = store `ptx`). Lot 2 : menu ⋯ (`moreBtn`, `moreOpen`, feuille commune `sheet()`) avec « Voir comme ma famille », mode gestion, déjà reçus, corbeille ;
  « Participer » en feuille (`partOpen`) ; carte « Pour X » (`forBox`). Lot 3 : « J'offre » en lignes compactes (`details.ogift`), filtre par état (`ofilt`).
  Lot 4 : fondations hors `.pal` (échelle `--t-xs` … `--t-3xl`, `--r-s/m/l`, `--h-btn` 48 / 56 en mode simple, `--blue` pour « Commandé »). Lot 5 : « Ajouter » / « Modifier »
  (photo + nom + prix en tête `.gtop`, lien en pastille `[data-urlpill]` / « Changer », « ★ très envie » `label.check.star`, « Plus de détails » = `.prec`, lecture dès
  qu'on colle un lien `[data-qpaste]`). Lot 6 : Profil en groupes, fiche de l'accueil sur `#profil/fiche` (`ficheView`), espace administrateur `#gerer` (`gestionView` ;
  PAS `#gestion` : l'ancienne adresse est effacée au démarrage). Lot 7 : code en 4 cases (`.pinbox`, vrai champ invisible posé dessus, `pinSync`, champ suivant ou envoi
  au 4e chiffre), formes grisées au chargement (`.skel`), éditeur en 6 onglets (Photos `ph`, Ambiance `am` ; cartes et police sous Couleurs, « S'inspirer » et
  « Tout effacer » sous Thèmes).
- Banc d'essai : `design/essai/controles.mjs` (géométrie des listes décorées comparée à `geometrie-ref.json`, 216 cas, et règle 1 ; `--regle1` seul), `captures.mjs`
  (captures avant/après dans `design/captures/v4/`, hors git), `serve.mjs` (lecture de lien simulée).
- Finitions (8 décembre, d'après des captures iPhone de Dorian, « option A ») : fond sombre vert sapin (`--bg:#102019`, `--surface:#182d24`, `theme-color` et manifeste) ;
  « J'offre » : bilan `.osum` (≈ total, nombre, barre, « X sur Y commandés »), une ligne d'état par personne ; « Ajouter » étape 1 avec la barre du bas, sans retour ;
  pastilles d'emoji `.pico` (`picoOf`) dans les lignes du profil et de la gestion, textes courts ; photo de profil derrière « Changer ma photo » ; flocon doré dessiné
  devant les `h2` en saison ; guirlande seulement sur l'accueil et l'entrée ; un seul chevron « › » pour tous les volets. États de la gestion en pastilles (`statusOf`, `.stpill`).
  Le merci joue aussi à la première participation. `schema.sql` : `notify pgrst` manquant ajouté (`style-parity.test.mjs` repasse).
- Pas fait : ajout d'une personne en 3 étapes, aperçu à gauche sur ordinateur pour « Ajouter ».

## Refonte v3 (7 décembre 2026, revue d'ensemble demandée par Dorian ; pour tous, sans clé ; NEWS n° 27 « Un site plus clair », historique seulement)
- Une couche commune en fin de feuille de style (« Refonte v3 ») : profondeur douce `--shadow` / `--shadow-hi` sur ce qui se touche (cartes, tuiles,
  lignes, pastilles ; rien en mode simple), réponse au toucher (`:active`, sauf animations réduites), champs avec un état « en cours de saisie »,
  liens soulignés fins, volets `details.card` avec le même chevron que `.fold`. **Ne change jamais la géométrie de `.pal` / `.gift`** (bordures,
  marges, tailles) : les stickers des listes décorées en dépendent.
- Retour : `backBtn` = pastille en haut à gauche (`.back`, icône `ICONS.back`), même place sur chaque écran secondaire (plus de lien souligné « ← »).
- Accueil : « Bonjour X » + sapin sur une ligne (`.hello`), pastilles (compte à rebours, en ligne, retour bêta) dessous sur toute la largeur (`.hrow`).
  Compte à rebours : pastille rouge tendre (`--chip-red`), plus de rouge plein.
- Entrée (prénom, code, premier code) : `.entry`, `entryHero` (petite scène de la saison), carte centrée ; « Ensuite, ton code secret à 4 chiffres. »
- Fiche d'une personne (`#famille/<id>`) : groupes, puis « Qui voit sa liste ? », « Ce que X voit », profil enfant, puis « Réglages » (sa liste + mode simple
  réunis), occasions, connexion.
- « J'offre » : « Prix payé » et « Port payé » côte à côte (`.paidrow`, signe € dans le champ comme partout) ; « Rien encore pris pour… » en titre.
- Ma liste : les réglages du haut (qui, quelle liste, ajouter) resserrés en un bloc sur téléphone.
- Essai : `design/essai/serve.mjs` simule aussi la gestion (`noel_admin`, `noel_admin_views`).

## Notifications et sans réseau (2 décembre 2026, choix de Dorian ; migration `2026-12-18-noel-notifications`)
- Notifications (Web Push, une par appareil) : « 🎁 Léa a ajouté 2 idées » (listes des AUTRES qui partagent un groupe avec moi, pas celles que je
  gère ; 15 min après l'ajout, 6 h au plus entre deux par liste ; plusieurs listes = un message) et « 🎂 Anniversaire de X dans 7 jours » (une fois
  par an). Migration `2026-12-24-noel-simple` : « ⚠️ Léa a modifié un cadeau que tu offres » (ou retiré, ou déjà reçu ; à celui qui offre,
  15 min après, une fois par changement, table fermée `noel_push_offer`) et « 🎄 Noël approche : il te reste N cadeaux à acheter » (une fois par an,
  du 12 au 23 décembre, même compte que la pastille de « J'offre »). `noel_push_due()` appelle `noel_push_due_on(date)` (les essais passent une date).
  Limite acceptée : qui modifie un cadeau qu'il offre lui-même reçoit aussi l'alerte. JAMAIS rien sur sa propre liste (règle 1) : c'est `noel_push_due` qui choisit. Tables fermées `noel_push_subs` (appareils, se suppriment)
  et `noel_push_sent` (déjà annoncé). `noel_push_save` / `noel_push_delete` (page) ; `noel_push_due` / `noel_push_result` : clé de service seule,
  jamais relayées. `server/push.ts` : toutes les 10 min, de 9 h à 21 h (Paris), `npm:web-push`. Clés VAPID dans Coolify par Dorian
  (`VAPID_PUBLIC_KEY`, injectée dans la page à la place de `__VAPID_PUBLIC_KEY__`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT` facultatif) ; sans elles,
  rien ne tourne et la page ne propose rien. Page : interrupteur « 🔔 Notifications » du profil (`pushRow`, états `pushState`), conseil de l'accueil,
  désabonnement à la déconnexion. iPhone : seulement le site ouvert depuis l'écran d'accueil (iOS 16.4+). Essais : `supabase/tests/notifications.sql`,
  `deno test --allow-env --allow-read server/push.test.ts`.
- Sans réseau : `site/sw.js` (service worker) garde la page, les polices, les icônes (réseau d'abord) et les photos `/photo/` (copie d'abord).
  La page garde les dernières réponses de `noel_home`, `noel_faces`, `noel_list` (`localStorage` `off:…`, effacées à la connexion et à la
  déconnexion) et les rend si le réseau ou le serveur manque (`e.net`), avec le bandeau « 📴 Pas de réseau » ; rien ne peut être changé.
- Maintenance (page d'attente en 503) ou redémarrage (502, 504, « 404 » en texte de Traefik) : `sw.js` (`pause`) rend la dernière copie de la
  page au lieu de la page d'attente, et `post` marque l'erreur `pause` : bandeau « 🛠️ Petite mise à jour du site » (`offline = "pause"`,
  `offlineHtml`), actions refusées avec « Le site se met à jour. Réessaie dans une minute. » ; `tick` (20 s) fait revenir le site tout seul.
  Sans copie sur l'appareil (toute première visite), la page d'attente reste visible. Essai : `design/essai/serve.mjs`, `GET /_maint?on=1` / `on=0`.
- Rapidité (3 décembre, demande de Dorian) : `load()` lance ses lectures EN MÊME TEMPS (`Promise.all` : accueil, visages, liste ouverte et
  nouveautés, puis ce qui dépend de la liste), jamais à la suite. `noel_faces` n'est relu qu'au plus une fois par minute (`facesAt`), et
  après toute fonction hors de `READS` (lectures et actions sur les cadeaux) ; nouvelle fonction qui change photos, prénoms, styles ou réglages
  du compte : ne PAS l'ajouter à `READS`. `tick` saute un tour si un chargement est en cours (`loading`). `checkCapture` part avec `load()`,
  réponse gardée 10 min. Serveur : fichiers de `site/` lus, préparés et compressés une fois (Brotli 11 et gzip, `prepare`), servis de la
  mémoire avec un ETag (304 au rechargement) ; photos `/photo/` gardées en mémoire (24 Mo). `sw.js` : la copie de la page s'affiche si le réseau
  met plus de 5 s (`WAIT`), et n'est réécrite que si l'ETag change.
- Délai : 20 s pour la base, 90 s pour la lecture d'un lien (`post(path, body, ms)`) et d'une capture.
- Sécurité du serveur : la page est servie avec une `Content-Security-Policy` (`CSP` de `server/main.ts` : scripts et styles en ligne, polices
  Google, images https, requêtes vers notre serveur seulement ; pas sur `sw.js`) ; `noel-link` et `noel-capture` reçoivent les en-têtes `SEC`
  et un corps limité AVANT lecture (`capped` : 16 Ko et 2,6 Mo, sinon 413 `{"error":"big"}`). Une nouvelle source externe (police, image, API
  appelée par la page) doit être ajoutée à `CSP`.

## La fête d'un jour : anniversaire de Johanne (11 décembre 2026, demande de Dorian ; pour qui voit sa liste, sans clé, sans migration)
- Le 11 décembre 2026 seulement (`FETE` dans la page), une fois connecté : spectacle plein écran `site/fete.js` (chargé à la demande) à la première ouverture
  sur l'appareil (cadeau à toucher, décompte, prénom en feux d'artifice, chanson en WebAudio, ballons, bougies, vœux par `noel_birthday_wish`), puis
  bandeau d'accueil pour le revoir et tuile couronnée. Mode simple et animations réduites : carte fixe, sans son.
- La personne est trouvée par l'identifiant de connexion (pour elle-même), sinon par sa date d'anniversaire (11 décembre), le prénom en dernier recours ;
  le bouton de vœux demande que cette date soit notée sur son compte. Vœux et livre d'or sont proposés dès le premier écran.
- Seulement pour qui voit sa liste (`feteOn`, d'après `noel_home` : ses groupes, qui la gère, elle) ; pas d'entrée de `NEWS`.
- TOUT le site ce jour-là (`feteTheme`) : couleurs de fête, fanions, ballons, confettis à la place du décor de Noël, sauf les listes des autres et l'éditeur.
- Sa liste ce jour-là (`feteList`) : habillage posé par-dessus (fond de fête, fanions, feux d'artifice, affiche couronnée, vœux, livre d'or), musique
  d'anniversaire en boucle (`feteBand`, WebAudio ; sa musique YouTube attend le lendemain ; respecte « couper la musique »). Le style enregistré n'est pas modifié.
- Livre d'or (`feteBook`) : les commentaires de la liste de la personne (`noel_comments`, aucune migration) datés du jour de la fête ; chacun signe, la personne
  répond. Ouvert depuis la fête et l'accueil le jour J ; ensuite, jusqu'au 31 décembre 2026, la personne seule le retrouve sur son accueil. Qui ne voit pas sa liste
  ne peut pas écrire. Ces mots apparaissent aussi dans les commentaires sous la liste (clé bêta `commentaires`).
- Une autre fête : changer `FETE` (date, prénom). Après le 11 décembre, rien ne s'affiche.

## Soirée du 24 décembre 2026 (demande de Dorian ; plan et règles : `design/soiree/PLAN.md` ; migrations `2027-01-29-noel-soiree`, `2027-01-30-noel-wrapped`, `2027-01-31-noel-soiree-plus`, `2027-02-01-noel-wrapped-plus`, `2027-02-02-noel-soiree-titres`, `2027-02-03-noel-soiree-paroles`)
- Jeux sur la télé (`/tv.html`, `tv.js`, `tv-fx.js`, `tv-q.js`, `tv-p.js`, `tv-w.js`) et les téléphones (`site/soiree.js`, chargé à la demande), pilotés par Dorian depuis `#soiree`
  (accueil les 23 et 24, ou Gestion → « La soirée »). Phases : Éteinte, En cours, Après. JAMAIS d'annonce aux joueurs avant l'ouverture (choix de Dorian, 24 décembre) ; qui ne joue pas garde le site normal (`soiMay`, `noel_soiree_of`).
- « Les paroles » (24 décembre) : départ au début ou au refrain, coupure nette à la phrase, une minute (réglée par la télé, `timer`), reprise trois phrases avant. Tout le texte
  défile à la télé d'après `paroles-texte.json`, choisi avec le dossier des morceaux (jamais sur le serveur ni dans git ; écrit par `design/soiree/contenu/pret.py`).
- « En cours » : le site de chaque joueur devient SEULEMENT la soirée, tout seul (`soiLook`, `soiEnter`) ; aucune liste ni réservation à l'écran (règle 1).
- Contenu (réponses, missions) importé par Dorian dans la télécommande, JAMAIS dans git : le dépôt est PUBLIC (ni années de naissance, ni vraies statistiques, ni `design/wrapped/`).
- REFUSÉS : Pictionary (retiré), joker ×2, hold-up du dernier, « bébé », « emojis », propositions affichées au blind test. Daphné : Wrapped seulement, pas joueuse.
- Carnet et missions (24 décembre, soirée en cours ; migration `2027-02-06-noel-soiree-carnet`) : le carnet n'envoie plus AUCUNE mission ; un texte libre par personne (`noel_soiree_note`, enregistré tout seul),
  lu par l'animateur seul, qui touche « Trouvé ? » (`noel_soiree_judge`, onglet Missions ou pendant les révélations) ; les points du carnet se recalculent (`noel_soiree_carnet_points`).
  Chacun change de mission 2 fois au plus (`noel_soiree_mission_change`), jamais de retour à une mission quittée (`noel_soiree_mission_past`). Un fichier qui ne contient que `missions`
  s'ajoute sans rien effacer (`noel_soiree_missions_add`) ; l'import complet, lui, efface tout.
- Essais : `supabase/tests/soiree*.sql`, `wrapped.sql`, `node design/essai/e2e-soiree.mjs`, `node design/essai/vieux.mjs`, banc `design/essai/soiree-lan.mjs` et `design/essai/telecommande.js`.
- `site/index.html` et `soiree.js` doivent se lire dès ES2018 (vieux téléphones) : ni `?.` ni `??` (`vieux.mjs` le contrôle).

## Vote du prochain jeu et équipes (24 décembre 2026, demande de Dorian ; migration `2027-02-04-noel-soiree-vote`)
- Entre deux jeux (classement, programme, attente), le gros bouton de la télécommande est « 🗳️ Voter pour le prochain jeu » dès qu'il reste deux jeux : la télé montre les
  jeux et les voix, chaque joueur en touche un (peut changer). Fermé quand tous les connectés ont voté ou par « Fermer le vote » ; le plus de voix gagne, sinon au sort.
  L'animateur lance le gagnant d'un toucher et peut toujours lancer un autre jeu par ses tuiles.
- Équipes (onglet « Joueurs ») : tirage équilibré d'après le niveau des joueurs ; points = moyenne des joueurs.
- Base : table fermée `noel_soiree_choices`, `noel_soiree_poll` (animateur), `noel_soiree_pick` (joueur). Essai : `supabase/tests/soiree-vote.sql`.

## Structure
- `site/index.html` : la page (HTML, CSS, JS, sans build, ~310 Ko, ~67 Ko compressée). `site/fonts/` : Fraunces et Figtree servies par notre serveur
  (woff2, licence OFL ; les polices décoratives des listes restent chargées chez Google à la demande). `site/manifest.webmanifest` : installation
  sur l'écran d'accueil (`#ecran` : bouton « Ajouter » sur Android, gestes expliqués sur iPhone, où Apple ne permet aucun bouton). `site/editeur.js` : éditeur de style. `site/favori.txt` : favori.
  `site/ucp-agent.json` : profil lu par les boutiques Shopify (doit rester en ligne). `site/gestion.html` : ancienne adresse, redirige.
- `server/push.ts` : envoi des notifications. `server/track.ts` : suivi de colis (17TRACK). `server/mail.ts` : lecture des e-mails de colis. `deno.json` (`nodeModulesDir: none`) : évite qu'un `package.json` d'un dossier parent gêne Deno.
- `server/main.ts` : serveur Deno (fichiers de `site/`, relais PostgREST, `/functions/v1/noel-link`, `/functions/v1/noel-capture`, `/functions/v1/noel-image`, `/photo/<id>.jpg`,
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
- `2026-12-18-noel-notifications`, `2026-12-19-noel-corrections`, `2026-12-20-noel-reponses`, `2026-12-21-noel-bravo` puis `2026-12-22-noel-depuis` : PAS encore
  appliquées (ni dev, ni production) ; `reponses.sql`, `bravo.sql` et `depuis.sql` passés sur PGlite. Essai de
  `corrections.sql` passé sur PGlite (structure de `schema.sql`) ; `multi.sql` et `anniversaire.sql` ont été mis à jour pour le nouveau
  comportement de « Déjà reçu » dans « J'offre ».
- `2026-12-23-noel-fetes` (stickers dessinés, fonds et ouvertures, vœux d'anniversaire, souvenirs) : PAS encore appliquée ; `fetes.sql` passé
  sur PGlite (structure de `schema.sql` sans `pg_cron` / `pg_net`). `style-parity.test.mjs` compare désormais la page à cette migration.
- `2026-12-24-noel-simple` (mode simple, alertes sur ce que j'offre, rappel avant Noël) : PAS encore appliquée ; `simple.sql` passé sur PGlite
  (avec `notifications.sql`, `depuis.sql`, `fetes.sql`). `notifications.sql` marque sa prise « achetée » pour ne pas dépendre de la date.
- `2026-12-26-noel-livraison` (délai de livraison, textes des stickers) : PAS encore appliquée ; remplace `noel_gift_save` (17 paramètres),
  `noel_home`, `noel_style_clean`. `livraison.sql` passé sur PGlite.
- `2026-12-25-noel-occasions` (seconde main, grand tri, occasions, fêtes des parents) : PAS encore appliquée ; remplace `noel_gift_save` (deux
  paramètres de plus, l'ancienne signature est supprimée), `noel_list`, `noel_home`, `noel_admin_views`. `occasions.sql` passé sur PGlite.
- `2026-12-27-noel-beta` (mode bêta-testeur) : redéfinit `noel_faces` (copie de `2026-12-24-noel-simple`). Essai `beta.sql`.
- **3 décembre, ~0 h 50 : les migrations 18 à 27 sont appliquées en production et sur le dev, page `0a73297` en ligne** (répétition sur une copie
  de la production, 14 essais passés). Les « PAS encore appliquée » ci-dessus et dans `schema.sql` sont donc dépassés. Avant cela :
  toutes les migrations étaient appliquées en production jusqu'à `2026-12-17-noel-fiche` (le 2 décembre au soir, page `f5ae3aa`). Après une migration :
  `notify pgrst, 'reload schema'`. Essais sur une copie : `comptes.sql` bute sur les données réelles ; `enfants.sql` et `vues.sql` laissent des
  comptes d'essai (pas de `rollback`), passer `prenom.sql` avant eux. Les anciennes tables (`noel_prices`, `noel_signals`, `noel_observations`, `noel_sources`, `noel_serp_usage`, `noel_blocked`,
  `noel_domains`, `noel_feed_seen`, `noel_config`) restent en base, fermées. `noel-dev-db` est à jour jusqu'à `2026-12-26-noel-livraison` (3 décembre, 0 h 25 ; la production reste à `2026-12-17-noel-fiche`) et contient une COPIE des données de la production du 3 décembre à 0 h 30 (sessions effacées ; ancienne base du dev gardée sous `noel_avant_copie`). **Nouvelle copie le 8 décembre à 0 h 10** (15 comptes, 150 cadeaux ; sessions, essais de connexion et abonnements aux notifications effacés ; migrations `2027-01-16` et `-17` réappliquées dessus ; base d'avant gardée sous `noel_avant_copie_1207`). Les migrations 18 à 26 sont passées sans erreur sur cette copie ;
  Dev sans authentification basique depuis le 8 décembre (`DEV_OPEN=1` dans Coolify, demande de Dorian) : seule l'entrée du site protège.
  `noel-dev-app` suit la branche `dev` (avance rapide depuis `main`, puis `vps_deploy_redeploy noel-dev-app`). Toute nouvelle migration : dev d'abord.

## Publier
**Procédé normal de mise en production (choix de Dorian, 3 décembre 2026, « comme d'hab ») :**
- Toute nouveauté visible part en **mode bêta-testeur** : clé EN HAUT de `FEATURES`, `feat("clé")` sur chacun de ses points d'entrée (page ET
  `editeur.js`), entrée de `NEWS` avec `f:"clé"`. Dorian la valide ensuite lui-même dans `#beta`. Les corrections et améliorations de l'existant
  (mise en page, textes, accessibilité) passent pour tous, sans clé.
- **Aucun « Quoi de neuf ? » à la mise en ligne** : `NEWS_QUIET` = le `n` de l'entrée du haut de `NEWS` (les entrées sans `f` comptent comme vues ;
  celles avec `f` n'apparaissent que quand Dorian les met dans « Quoi de neuf ? » depuis `#beta`, pas à leur validation).
- Ordre : dev d'abord (migrations puis page, branche `dev`), puis production : `vps_overview`, sauvegarde `pg_dump -Fc` + `--column-inserts`
  relue, répétition des migrations et des essais sur une copie jetable `noel_essai`, migrations en `noel_owner` (une transaction), page, `/healthz`,
  entrée du `JOURNAL.md`.

Coolify (projet `noel`, ressource `noel-app`) suit la branche `vps-migration`, PAS `main`. Après un commit sur `main` :
`git push origin main:vps-migration` (avance rapide), puis redéployer (`vps_deploy_redeploy`, avec l'accord de Dorian), contrôler que le commit
affiché est le bon, puis `https://noel.dorianlab.fr/healthz`. Après chaque changement sur le serveur : entrée en haut de `~/Developer/vps-infra/JOURNAL.md`.
Page d'attente : ressource Coolify SÉPARÉE (`maintenance/`, nginx, 503, priorité Traefik 1, AUCUN domaine). Ne jamais poser de priorité explicite
sur les routeurs de `noel-app`, ni de domaine sur la page d'attente.

## Vérifier avant de pousser
- `node supabase/functions/favori.test.mjs`, `node supabase/functions/style-parity.test.mjs`, `node supabase/functions/shared/parse.test.mjs`,
  `node supabase/functions/shared/shopify.test.mjs`, `node supabase/functions/noel-link/guess.test.mjs` (et `page.test.mjs`, `photos.test.mjs`),
  `node supabase/functions/noel-capture/gemini.test.mjs`, `node supabase/functions/aura-parity.test.mjs`
- `deno test --allow-env --allow-read supabase/functions/noel-link/index.test.ts supabase/functions/noel-link/image.test.ts supabase/functions/noel-capture/index.test.ts server/push.test.ts server/track.test.ts server/mail-read.test.ts`, `deno check server/main.ts`
- Page : servir `site/` avec des réponses `noel_*` simulées (aucune base réelle), contrôler à 390 px en clair et en sombre, sans défilement horizontal
  ni erreur de console ; pour l'éditeur, ouvrir `#style` (il doit charger `editeur.js`) et glisser un sticker.

## Pas fait, connu
- Jamais essayé sur un vrai téléphone : glisser les stickers au doigt, envoi et collage de photos, écran « Ton prénom ».
- Jamais essayé avec la vraie API Gemini ni SerpAPI images.
- Photo absente sur certains sites (murs anti-robots) : bouton « 📷 Pas de photo ? Ajoute une capture de la page ».
