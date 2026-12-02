# Liste de Noël famille

Une page web où chacun publie ses idées de cadeaux et où ses proches choisissent ce qu'ils offrent, sans que
la personne voie ce qui est pris. Ouverte toute l'année (anniversaires).

- Adresse : `https://noel.dorianlab.fr` (Coolify sur le VPS de Dorian : serveur Deno `server/main.ts` + PostgreSQL + PostgREST).
- La page est dans `site/` (sans build) ; la base est décrite par `supabase/schema.sql` et `supabase/migrations/`.
- Chacun se connecte avec son prénom et un code à 4 chiffres ; les comptes sont créés par l'administrateur. Aucun code n'est dans ce dépôt.
- Mise en ligne, sauvegardes et restauration : `deploy/RUNBOOK.md`, `deploy/RESTAURER.md`.
- Le projet est prévu pour être modifié par une IA : lire `CLAUDE.md`.
