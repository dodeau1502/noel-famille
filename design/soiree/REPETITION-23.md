# Répétition générale du 23 décembre (dev) et mise en ligne du 24 : liste de contrôle

Tout ce qui suit demande l'accord de Dorian étape par étape (CLAUDE.md : dev d'abord, rien en production sans accord, pas de migration sans sauvegarde vérifiée).

## État au 19 décembre
- Migrations `2027-01-29-noel-soiree.sql` puis `2027-01-30-noel-wrapped.sql` : écrites, essayées sur PGlite, **non appliquées** (ni dev, ni production).
- Essais verts : `supabase/tests/soiree.sql`, `soiree-jeux.sql`, `soiree-picto.sql`, `wrapped.sql` (dans cet ordre, après les migrations) et `node design/essai/e2e-soiree.mjs` (10 robots, 125 contrôles, aucune fuite).
- Contenu du jeu (`design/soiree/contenu/*.json`, hors git) : **pas encore fourni** (voir §18 du cahier).

## 1. Dev (avant le 23)
1. `vps_overview` ; sauvegarde `pg_dump -Fc` de `noel-dev-db` ; copie fraîche des données de production (sessions effacées, procédure CLAUDE.md).
2. Répétition sur une copie jetable `noel_essai` : migrations dans l'ordre + les 4 essais SQL.
3. Migrations en `noel_owner`, une transaction ; `notify pgrst, 'reload schema'`.
4. Page : branche `dev` (avance rapide depuis `main`), `vps_deploy_redeploy noel-dev-app`, contrôle `https://noel.dev.dorianlab.fr/healthz`.
5. Entrée en haut de `~/Developer/vps-infra/JOURNAL.md`.

## 2. Le 23 : essai avec de vrais appareils
- [ ] Import du vrai contenu depuis la télécommande (`noel_soiree_setup`) : lire les avertissements (`problems`).
- [ ] Ordinateur de la télé : ouvrir `/tv.html`, charger les fichiers audio, « Préparation » sans fichier manquant (aussi vu sur la télécommande), son sur la vraie télé.
- [ ] 3 à 4 vrais téléphones + robots pour faire 10 : une manche de chaque jeu, une mission, le carnet, les révélations, le podium, 3 scènes du Wrapped.
- [ ] Mesurer : délai télé → téléphone (< 1,5 s), précision du palier 0,1 s (à l'oreille), batterie, Wi-Fi.
- [ ] iPhone : lecture audio sans geste, rotation, mise en veille, retour sur l'application.
- [ ] Remise à zéro (`noel_soiree_reset`), phase `off`.

## 3. Le 24 au matin (production, accord de Dorian)
`vps_overview` → sauvegarde `pg_dump -Fc` + `--column-inserts` relue → répétition sur `noel_essai` → migrations en `noel_owner` → `git push origin main:vps-migration` + `vps_deploy_redeploy noel-app` → `/healthz` → import du contenu → phase `teaser` quand Dorian le décide → entrée du `JOURNAL.md` → mise à jour de `CLAUDE.md` (« Soirée du 24 »).

## Message proposé aux joueurs (à valider par Dorian)
« Ce soir, on joue ! Avant 20 h, ouvre noel.dorianlab.fr sur ton téléphone, connecte-toi avec ton prénom et ton code, et garde l'écran allumé. Pense à brancher ton chargeur 🔌 »

## Limites connues
Jamais essayé : vrais téléphones, vrais fichiers audio, le Wrapped sur des données réelles, le canvas du Pictionary au doigt, la mission en maintien du doigt. QR code et carte Wrapped en image : non faits.
