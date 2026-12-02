-- Ménage (2 décembre 2026, demande de Dorian) : suppression des fonctions SQL de l'ancienne version (code famille, code propriétaire,
-- prix vérifiés, comparateurs, radar, balayage Google, extension). La page n'en appelle plus aucune depuis les comptes (29 novembre).
-- AUCUNE table ni donnée n'est touchée : noel_signals, noel_prices, noel_observations, noel_sources, noel_serp_usage, noel_blocked,
-- noel_domains, noel_feed_seen, noel_config restent en base (fermées : RLS, aucune policy).
-- Pas de « cascade » : si un objet dépendait encore d'une de ces fonctions, la migration échouerait au lieu de le supprimer.
-- Liste vérifiée sur la base de production le 2 décembre : fonctions non atteignables depuis la page, le serveur, les déclencheurs
-- et les fonctions gardées.

drop function public.noel_get(text);
drop function public.noel_add(text,text,text,text,text,numeric,text,jsonb,boolean,text);
drop function public.noel_remove(text,bigint);
drop function public.noel_set_top(text,bigint,boolean);
drop function public.noel_set_offers(text,bigint,numeric,text,jsonb);
drop function public.noel_set_family_code(text,text);
drop function public.noel_claim(text,bigint,text);
drop function public.noel_unclaim(text,bigint,text);
drop function public.noel_set_bought(text,bigint,text,boolean);
drop function public.noel_set_paid(text,bigint,text,numeric);
drop function public.noel_update_gift(text,bigint,text,text,text,text,text);
drop function public.noel_edit_offers(text,bigint,jsonb);
drop function public.noel_set_extras(text,bigint,text,text,text,text);
drop function public.noel_set_pinned(text,bigint,text[]);
drop function public.noel_set_display(text,jsonb,text);
drop function public.noel_key(text);
drop function public.noel_block_merchant(text,text,text);
drop function public.noel_unblock_merchant(text,text);
drop function public.noel_public();
drop function public.noel_set_with(text,bigint,bigint);
drop function public.noel_set_rank(text,bigint[]);
drop function public.noel_job_lease(text,integer,text);
drop function public.noel_signal_decide(text,bigint,boolean);
drop function public.noel_set_aliases(text,bigint,text[]);
drop function public.noel_set_asin(text,bigint,text);
drop function public.noel_set_mpn(text,bigint,text);
drop function public.noel_status(text);
drop function public.noel_radar_purge();
drop function public.noel_serp_bump(text,integer);
drop function public.noel_admin_invite(text,bigint);

notify pgrst, 'reload schema';
