-- Correctif de « Mon merci » (6 décembre 2026) : le serveur lit le GIF et le son par noel_thanks_get avec la clé de service, mais la migration
-- 2027-01-07-noel-merci n'avait pas accordé ce droit à service_role : /merci/<id> répondait 404 (GIF cassé, son muet).
-- 1. service_role peut exécuter noel_thanks_get (comme noel_push_due et noel_track_due). 2. Jamais appelable depuis l'API publique : on retire aussi
--    anon et authenticated (la migration d'origine n'avait retiré que public). Aucune donnée touchée.
grant execute on function public.noel_thanks_get(text) to service_role;
revoke all on function public.noel_thanks_get(text) from public, anon, authenticated;

notify pgrst, 'reload schema';
