# Audit : profil, réglages et administration (14 décembre 2026)

Demande de Dorian : « remodeler toutes les pages admin, réglages et profil pour que ce soit plus simple, plus clair, plus logique ».
Méthode : lecture du code de chaque écran (`profileView`, `ficheView`, `personPageView`, `codeView`, `merciView`, `aideView`, `ideeView`,
`gestionView`, `familyView`, `personView`, `addPersonView`, `groupsView`, `invitesView`, `betaView`, `createurView`, `statsView`, `usageView`)
et passage sur chaque écran à 375 px avec `design/essai/serve.mjs` (compte administrateur, une liste gérée : Jules).

Écrans concernés : 17 adresses (`#profil`, `#profil/fiche`, `#personne/<id>`, `#code`, `#merci`, `#aide`, `#idee`, `#ecran`, `#gerer`,
`#famille`, `#famille/<id>`, `#famille/ajouter`, `#famille/groupes`, `#invites`, `#beta`, `#createur`, `#createur/stats`, `#createur/usage`).

---

## 1. Diagnostic : ce qui ne va pas

### 1.1 Trois « profils » qui ne sont pas la même chose
- L'onglet **Profil** ouvre une page titrée **« Mon profil »**… qui est en fait la page des **réglages**.
- Dedans, la première ligne s'appelle aussi **« 👤 Mon profil »** et mène ailleurs : `#personne/<moi>`, la page que voit la famille.
- Sur cette page-là, la partie modifiable s'appelle encore **« Mon profil »**.
- La même chose porte deux noms : « 🏠 Ma fiche sur l'accueil » (depuis le profil) et « Couleur, emoji et cadre » (depuis `#personne`).

Résultat : on ne sait pas où l'on est, ni où se règle quoi.

### 1.2 La page Profil fait tout, sur 3 écrans de haut
Environ 2 500 px sur téléphone, 6 sections, 20 lignes : identité, décor de la liste, affichage, appli, aide, bêta, administration.
- **« Ma liste vue par la famille »** mélange la fiche de l'accueil, « Mon merci » (une ligne par liste gérée), et « 🎨 Décorer ma liste ».
  **Contradiction** : `CLAUDE.md` dit « Décorer n'est PLUS dans le profil (choix de Dorian) », or la ligne y est (`profileView`).
- **« Être prévenu »** ne contient parfois que « Sur l'écran d'accueil », qui n'est pas une façon d'être prévenu.
- **« Aide et nouveautés »** contient aussi l'interrupteur **Bêta-testeur**, qui est un réglage.
- **« Couleurs du site »** est la seule ligne sans pastille ni sous-titre : elle casse le rythme du bloc.
- « Listes des autres sans décor » : tournure négative, difficile à lire pour un interrupteur.
- L'identifiant de connexion n'apparaît que si l'on ouvre la modification du prénom.

### 1.3 Les listes gérées (profil enfant) sont réglées de trois façons différentes
Pour Jules, sur le profil :
- son anniversaire = une ligne dans « Mon compte » (« Anniversaire de Jules ») ;
- son merci = une ligne de plus (« Mon merci : Jules ») ;
- sa fiche = un interrupteur Moi / Jules en haut de `#profil/fiche` ;
- son petit mot = sur `#personne/<Jules>`, joignable seulement par le menu ⋯ de sa liste.

Il n'y a pas un endroit « tout ce qui concerne la liste de Jules ».

### 1.4 Les boutons « Retour » ne ramènent pas d'où l'on vient
| Écran | Venu de | Le retour mène à |
|---|---|---|
| `#idee` (administrateur) | Gestion → Suggestions | **Profil** |
| `#personne/<moi>` | Profil → Mon profil | **Accueil** |
| `#beta` (administrateur) | Salle des machines (tuile) | Gestion |
| `#famille/ajouter` | Gestion → Ajouter | La famille |
| `#invites` → « Voir son compte » | Invitations | La famille |

### 1.5 Administration : des doublons et un faux ami
- **Groupes** : 3 entrées (Gestion, ligne « Les groupes » de La famille, cases de chaque fiche).
- **Ajouter une personne** : 2 entrées (Gestion et gros bouton de La famille).
- **« Inviter quelqu'un »** veut dire deux choses : sur La famille, c'est le message générique pour un membre de la famille ;
  dans Gestion, « Invitations » et le menu ⋯ « Inviter quelqu'un », c'est l'invité **hors** de la famille.
- Les invités hors famille ne sont pas dans la liste des personnes : il faut passer par Invitations pour les voir.
- **Le sanctuaire du créateur mélange décor et vrais outils.** Les messages aux bêta-testeurs, « Voir le site comme… » et la
  Salle des machines sont sous 5 sections d'aura, de titre, d'entrée, de fond et d'auréole. L'Usage est à 4 niveaux de profondeur
  (Profil → Gestion → Sanctuaire → Salle des machines → Usage).
- **Rien ne dit ce qu'il y a à faire.** Demandes d'invitation à valider, suggestions à lire, personnes à inviter, codes en attente :
  il faut ouvrir chaque écran pour le savoir. Seule la ligne Invitations a un sous-titre « Des demandes à envoyer ».

### 1.6 La fiche d'une personne (`#famille/<id>`) est longue et dans le désordre
Environ 2 300 px pour Papi. Ordre actuel : message, voir sa liste, Groupes, Qui voit sa liste, Ce que X voit, Profil enfant, Réglages,
Occasions et fêtes, Connexion, Supprimer.
- **« A sa propre liste »**, qui change toute la fiche, est enterré dans « Réglages », sous les réglages de visibilité de cette liste.
- **Groupes** et **« Ce que X voit »** parlent de la même chose (qui voit qui) mais sont séparés par « Qui voit sa liste ».
- **Occasions et fêtes** : le formulaire complet (genre, date, titre, bouton) est toujours ouvert, sur chaque fiche, profil enfant
  compris ; il deviendra inutile quand « Plusieurs listes » sera validée.
- Le même paragraphe d'explication du mode simple est répété sur chaque fiche.
- **Quatre façons de cocher** sur le même écran : pastilles (groupes), cases `label.check` (réglages), boutons radio (fête des parents),
  et ailleurs dans le site des interrupteurs (profil).
- **Sa propre fiche** (administrateur) affiche « Dorian pourra le changer dans son profil » et des réglages qui ne le concernent pas.
- **Erreur de texte** : supprimer un profil enfant dit « Jules ne pourra plus se connecter » (il n'a pas de connexion).

### 1.7 Suggestions : la boîte de réception de l'administrateur est sous un formulaire
Sur `#idee`, l'administrateur voit d'abord « Une suggestion pour le site » et un champ pour écrire, puis seulement « Reçues · 1 à lire ».
Le titre ne dit pas que c'est sa boîte de réception.

### 1.8 Nouveautés en test : 49 lignes à la suite
`#beta` fait plus de 5 500 px : chaque nouveauté a sa phrase complète, et la liste « Pour tout le monde » s'y ajoute. Deux actions
différentes (valider, annoncer dans « Quoi de neuf ? ») sont mélangées dans la même liste.

### 1.9 Ce qui marche bien (à garder)
- Les lignes du profil qui se lisent avant de se modifier (`vrow`, « Modifier » sur place).
- Chaque réglage d'administration enregistré au toucher (`adminChange`) avec « Enregistré ✓ ».
- Les pastilles d'état de La famille (Actif, À inviter, Code à choisir, Profil enfant) et « Cachée à Léa ».
- Le message prêt à envoyer en haut de la fiche d'une personne pas encore connectée.
- Les 3 validations + appui de 5 s pour supprimer (règle de Dorian).

---

## 2. Organisation proposée

### 2.1 Un mot = une chose
| Aujourd'hui | Proposé |
|---|---|
| Page de l'onglet Profil, titre « Mon profil » | **Profil** (titre = onglet) |
| `#personne/<moi>` « Mon profil » | **Ma page** (ce que la famille voit de moi) |
| « Ma fiche sur l'accueil » / « Couleur, emoji et cadre » | **Ma tuile** (sur l'accueil) |
| « Inviter quelqu'un » (membre de la famille) | **Envoyer le lien du site** |
| « Inviter quelqu'un » / « Invitations » (hors famille) | **Invités** (inchangé dans le menu ⋯ : « Inviter quelqu'un hors de la famille ») |
| « Gestion de la famille » / « Gestion » | **Gestion** partout |

### 2.2 Profil (tous)
```
[photo]  Dorian                        Ma page ›
         identifiant : dorian

MOI
  Prénom vu par la famille      Dorian        Modifier
  Anniversaire                  2 décembre    Modifier
  🔒 Changer mon code                                  ›

MES LISTES                         (une ligne par liste : moi, puis celles que je gère)
  [D] Ma liste                    Tuile, merci, décor, petit mot   ›
  [J] La liste de Jules           Anniversaire, tuile, merci…      ›

AFFICHAGE
  👓 Mode simple                                      [ ]
  🌗 Couleurs du site             Auto · Clair · Sombre
  🔍 Texte plus grand                                 [ ]
  🎵 Musique sur les listes                           [x]
  🎨 Décor des listes des autres                      [x]   (inverse de « sans décor »)

TÉLÉPHONE
  🔔 Notifications                                    [x]
  📲 Sur l'écran d'accueil                                 ›

AIDE
  ❓ Besoin d'aide ?   ✨ Quoi de neuf ?   👋 Depuis ta dernière visite   💡 Une suggestion

LE SITE
  🧪 Bêta-testeur                                     [x]
  🛠️ Gestion                       3 choses à faire  ›   (administrateur)

[ Se déconnecter ]
```

### 2.3 Nouvel écran « Réglages d'une liste » (`#profil/liste/<id>`)
Tout ce qui concerne UNE liste (la mienne ou une gérée), au même endroit :
- Anniversaire (pour une liste gérée ; le mien reste dans « Moi ») ;
- **Ma tuile** : l'actuel `ficheView` (couleur, emoji, cadre, aperçu) sans l'interrupteur Moi / Jules ;
- **Ma page** : petit mot et « Montrer ce que j'offre » (aujourd'hui sur `#personne`) ;
- **Mon merci** → `#merci/<id>` ;
- **Décorer** → `#style/<id>` (si Dorian veut le garder ici ; sinon seulement sur la liste, comme décidé) ;
- **Ranger** → `#ordre` (si 10 idées ou plus), **Invités** → `#inviter/<id>` (raccourcis du menu ⋯).

`#personne/<moi>` redevient une page à regarder : un bouton « Modifier » mène à cet écran.

### 2.4 Gestion (administrateur)
```
À FAIRE                       (n'apparaît que s'il y a quelque chose)
  💌 Sophie (liste de Léa) attend ton accord        Accepter · Refuser
  💡 2 suggestions à lire                                            ›
  🔑 Papi doit choisir son code (lien à renvoyer)                    ›
  👋 Mamie n'est jamais venue                                        ›

LA FAMILLE
  👥 Personnes            7 personnes, 2 invités                    ›
  🏷️ Groupes              Côté maman · Côté papa                    ›
  💌 Invités              hors de la famille                         ›

LE SITE
  💡 Suggestions          1 à lire                                   ›
  🧪 Nouveautés en test   49 en test                                 ›
  💌 Message aux bêta-testeurs                                       ›
  👀 Voir le site comme…                                             ›
  🛠 Salle des machines   serveur, base, activité, usage             ›

POUR LE PLAISIR
  ✨ Le sanctuaire        aura, titre, entrée, fond                  ›
```
Les comptes viennent de `noel_admin`, `noel_guest_requests_all`, `noel_suggestions` (déjà lus par la page) : aucune migration.

### 2.5 Fiche d'une personne, dans l'ordre des questions qu'on se pose
1. **En-tête** : avatar, prénom, état, et UNE action principale selon l'état
   (À inviter → message ; Code à choisir → message ; Actif → « Voir et remplir sa liste »).
2. **Sa liste** : interrupteur « A sa propre liste » ; si oui : « Qui la voit ? » (déplié en pastilles), « Gérée par… » (profil enfant).
3. **Ce qu'il ou elle voit** : Groupes + « Toutes les listes de ses groupes » / certaines listes, ensemble.
4. **Confort** : 👓 Mode simple (interrupteur, phrase d'aide d'une ligne).
5. **Fêtes** : Maman / Papa (pastilles) ; occasion derrière un bouton « Ouvrir une occasion » (et retirée quand `listes` est validée).
6. **Compte** : identifiant, « Code oublié », « Supprimer ce compte » (textes justes pour un profil enfant).
Sur sa propre fiche, l'administrateur ne voit que 2, 3 et « Mon code se change dans Profil ».

---

## 3. Liste des modifications

Aucune ne demande de migration : tout est dans la page (`site/index.html`). Rien ne touche à `.pal` ni aux réservations (règle 1).
Ce sont des améliorations de l'existant : d'après le procédé habituel, elles passent pour tous, sans clé bêta (à confirmer par Dorian).

### Lot A — Corrections rapides (petites, sans risque)
1. Retour : mémoriser l'écran d'origine (comme `ideeFrom`) pour `#idee`, `#personne`, `#beta`, `#famille/ajouter`, `#famille/<id>` ;
   à défaut, le parent logique (tableau `PARENT` d'après la route).
2. Supprimer un profil enfant : texte « Sa liste est gardée et pourra être restaurée » (sans « ne pourra plus se connecter »).
3. Sa propre fiche (administrateur) : masquer Mode simple, Connexion et Supprimer ; lien vers Profil.
4. Retirer « 🎨 Décorer ma liste » du profil (contradiction avec le choix noté) — ou corriger `CLAUDE.md` si Dorian le veut là.
5. `#idee` pour l'administrateur : titre « Suggestions », « Reçues » en premier, formulaire replié « ✏️ Écrire une note ».
6. Profil : déplacer « Bêta-testeur » dans « Le site » ; « Être prévenu » → « Téléphone » ; pastille 🌗 et sous-titre pour « Couleurs du site ».
7. « Listes des autres sans décor » → « 🎨 Décor des listes des autres » (allumé = décor visible ; même réglage `plain`, inversé).
8. Fiche d'une personne : formulaire d'occasion replié derrière « Ouvrir une occasion » ; phrase du mode simple raccourcie.
9. La famille : la carte « Inviter quelqu'un » devient « Envoyer le lien du site » ; retirer la ligne « Les groupes » (déjà dans Gestion).
10. Afficher l'identifiant de connexion sous le prénom, dans l'en-tête du profil.

### Lot B — Profil et « Réglages d'une liste »
11. Renommer la page « Profil » ; en-tête avec lien « Ma page ›».
12. Section « Mes listes » (une ligne par liste) → nouvel écran `#profil/liste/<id>` (2.3), qui reprend `ficheHtml`, le petit mot
    et « Montrer ce que j'offre » de `personPageView`, et les liens Merci, Décorer, Ranger, Invités.
13. Retirer du profil les lignes éparpillées (Anniversaire de Jules, Mon merci : Jules, Ma fiche) : elles sont dans l'écran de la liste.
14. `#personne/<id>` : page à regarder ; « ✏️ Modifier » mène à `#profil/liste/<id>` ; plus de formulaire en bas.
15. Mode simple : seulement « Moi », « Affichage », « Aide » et « Se déconnecter » (Mes listes réduit à l'anniversaire des listes gérées).

### Lot C — Gestion
16. Bloc « À faire » en haut de `#gerer` (2.4) avec les actions directes (Accepter / Refuser une invitation).
17. Badge sur la ligne « Gestion » du profil (« 3 choses à faire »).
18. Sortir du sanctuaire : Message aux bêta-testeurs (`msgSection` → écran `#gerer/messages`), « Voir le site comme… »
    (→ `#gerer/voir`), Salle des machines (→ ligne directe de Gestion). Le sanctuaire ne garde que le décor.
19. Personnes : section « Invités » en bas de la liste (invités acceptés, avec leur liste) ; tri : à faire d'abord, puis par prénom.
20. Un seul accès à « Ajouter une personne » et « Groupes » (dans Personnes, en haut ; Gestion garde Groupes).

### Lot D — Fiche d'une personne
21. Nouvel ordre (2.5) ; action principale dans l'en-tête selon l'état.
22. Un seul langage de contrôle : interrupteur (`toggleRow`) pour oui / non, pastilles pour plusieurs choix, `seg` pour un choix parmi peu
    (Fête : Aucune · Maman · Papa).
23. « Groupes » et « Ce que X voit » réunis dans une seule carte « Ce qu'il ou elle voit ».

### Lot E — Nouveautés en test
24. Trois volets : « À valider · N » (ouvert), « À annoncer · N » (validées pas encore dans « Quoi de neuf ? »), « Pour tout le monde · N » (fermé).
25. Une ligne par nouveauté : emoji + titre court (`FEATURES.t`) ; la phrase longue dans un dépliant.
26. Plus récentes en premier (ordre de `FEATURES`, déjà le cas) et champ de recherche au-delà de 15 lignes.

### Lot F — Facultatif
27. « Ajouter une personne » en 3 étapes (qui, quel genre de compte, ses groupes), déjà noté « pas fait » dans `CLAUDE.md`.
28. Ordinateur : vérifier la mise en page en deux colonnes du profil et de la gestion après les lots B à D (non regardée dans cet audit).

---

## 4. Ordre conseillé et vérifications
- A d'abord (une seule mise en ligne), puis C (le plus utile à Dorian), puis B et D (les plus gros), puis E.
- À chaque lot : écrans à 375 px en clair et en sombre, mode simple, compte non administrateur, profil enfant géré ;
  `node design/essai/controles.mjs --regle1` ; aucune entrée de `NEWS` visible (ou une entrée sans `f` sous `NEWS_QUIET`).
- Points à surveiller : `usgRoute` et `USG_LBL` (nouveaux écrans `#profil/liste/<id>`, `#gerer/…`), la barre du bas (`here` met Profil
  en avant pour ces routes), `KEEP_SCROLL`, les noms de fonctions globales (le piège `personView` du 14 décembre).

## 5. À trancher par Dorian
1. Les noms : « Ma page » et « Ma tuile » vous vont-ils ?
2. « 🎨 Décorer » : garder un accès depuis le profil (dans l'écran de la liste) ou seulement sur la liste ?
3. Ces lots passent-ils pour tous sans clé bêta (amélioration de l'existant), ou derrière une clé ?
