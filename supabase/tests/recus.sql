-- Essai de la migration 2027-02-10-noel-recus (« Qu'as-tu reçu ? ») sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f recus.sql
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$ begin
  -- La bascule : le 25 décembre à midi (Paris)
  assert noel_season_start('2026-12-25 11:59:59 Europe/Paris') = '2025-12-25 12:00 Europe/Paris'::timestamptz, 'juste avant midi';
  assert noel_season_start('2026-12-25 12:00 Europe/Paris') = '2026-12-25 12:00 Europe/Paris'::timestamptz, 'midi';
  assert noel_season_start('2027-03-01 Europe/Paris') = '2026-12-25 12:00 Europe/Paris'::timestamptz, 'pendant l''année';
end $$;

-- Pour l'essai, la bascule est à J jours d'ici (réglage « noel.essai_j »), la vraie fonction revient avec le rollback.
create or replace function public.noel_season_start(p_at timestamptz default now())
returns timestamptz language sql stable set search_path = public as $$
  select b + make_interval(years => floor(extract(epoch from p_at - b) / 31536000)::int)
    from (select now() + make_interval(days => current_setting('noel.essai_j')::int) as b) t
$$;

do $$
declare a bigint; b bigint; c bigint; kid bigint; adm bigint; grp bigint; ta text; tb text; tc text; tadm text;
        g1 bigint; g2 bigint; g3 bigint; g4 bigint; gm bigint; gn bigint; gk bigint; r jsonb; r2 jsonb; av timestamptz := now() - interval '5 days'; n int;
begin
  perform set_config('noel.essai_j', '1', true);          -- la bascule est demain
  insert into noel_members(name, login) values ('Reçu A', 'recu-a') returning id into a;
  insert into noel_members(name, login) values ('Reçu B', 'recu-b') returning id into b;
  insert into noel_members(name, login) values ('Reçu C', 'recu-c') returning id into c;
  insert into noel_members(name, login) values ('Reçu Kid', 'recu-kid') returning id into kid;
  insert into noel_members(name, login, is_admin) values ('Reçu Adm', 'recu-adm', true) returning id into adm;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai reçus') returning id into grp;
  insert into noel_group_members(group_id, member_id) values (grp, a), (grp, b), (grp, c), (grp, kid), (grp, adm);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); tadm := noel_new_session(adm);
  insert into noel_gifts(owner_id, title) values (a, 'Casque') returning id into g1;
  insert into noel_gifts(owner_id, title) values (a, 'Livre') returning id into g2;
  insert into noel_gifts(owner_id, title) values (a, 'Vélo') returning id into g3;
  insert into noel_gifts(owner_id, title) values (a, 'Libre') returning id into g4;
  insert into noel_gifts(owner_id, title, multi) values (a, 'Chaussettes', true) returning id into gm;
  insert into noel_gifts(owner_id, title) values (a, 'Pris après') returning id into gn;
  insert into noel_gifts(owner_id, title) values (kid, 'Puzzle') returning id into gk;
  insert into noel_claims(gift_id, claimed_by, member_id, claimed_at, bought, paid) values (g1, 'Reçu B', b, av, true, 30), (g2, 'Reçu C', c, av, false, null), (gk, 'Reçu B', b, av, false, null);
  insert into noel_shares(gift_id, member_id, amount, created_at) values (g3, b, 20, av), (g3, c, 30, av);
  insert into noel_multi_claims(gift_id, member_id, claimed_at) values (gm, b, av);

  -- 1. AVANT la bascule : rien, et aucune différence entre un cadeau pris et un libre (règle 1)
  r := noel_received_ask(ta);
  assert r->'ask' = '[]'::jsonb and r->'done' = '[]'::jsonb and r->'wait' = '[]'::jsonb and r->'given' = '[]'::jsonb, 'rien avant midi : ' || r::text;
  assert noel_received_answer(ta, g1, 'yes') = noel_received_answer(ta, g4, 'yes'), 'même réponse, pris ou libre';
  assert noel_received_answer(ta, g1, 'yes')->>'error' = 'denied', 'refusé avant midi';
  assert noel_received_push() = '[]'::jsonb;
  assert (noel_received_ask('x'))->>'error' = 'session' and (noel_received_answer('x', g1, 'yes'))->>'error' = 'session', 'session';

  -- 2. APRÈS : A valide sa liste et celle de Kid ; ce qui est pris depuis n'est jamais montré
  perform set_config('noel.essai_j', '-1', true);
  insert into noel_claims(gift_id, claimed_by, member_id) values (gn, 'Reçu C', c);
  r := noel_received_ask(ta);
  assert (select jsonb_agg(x->'id' order by (x->>'id')::bigint) from jsonb_array_elements(r->'ask') x) = to_jsonb(array[g1, g2, g3, gm, gk]), 'à valider ' || r::text;
  assert r::text not like '%Reçu B%' and r::text not like '%Reçu C%', 'jamais qui l''offrait';
  assert r->'wait' = '[]'::jsonb or not exists (select 1 from jsonb_array_elements(r->'wait') x where (x->>'owner')::bigint = a), 'jamais la mienne dans wait';
  assert noel_received_answer(ta, gn, 'yes') = noel_received_answer(ta, g4, 'yes'), 'pris depuis = libre';
  assert noel_received(g1) is null, 'plus rien d''automatique';
  assert jsonb_array_length(noel_list(ta, a)->'gifts') = 6 and jsonb_array_length(noel_list(ta, a)->'received') = 0, 'tout reste sur la liste tant qu''on n''a pas répondu';
  assert not exists (select 1 from jsonb_array_elements(noel_list(ta, a)->'gifts') x where x ? 'taken' or x ? 'by' or x ? 'mine'), 'règle 1';

  -- Les autres : en attente, toujours « pris », pas de doublon possible
  r := noel_received_ask(tc);
  assert r->'ask' = '[]'::jsonb, 'C n''a rien à valider';
  assert (select jsonb_agg(x->'id' order by (x->>'id')::bigint) from jsonb_array_elements(r->'wait') x) = to_jsonb(array[g1, g2, g3, gk]), 'en attente ' || r::text;
  assert (select jsonb_agg(x->>'state') from jsonb_array_elements(r->'given') x) = '["wait", "wait"]'::jsonb, 'ce que C a offert (pas ce qu''il a pris depuis) ' || r::text;
  assert noel_take(tc, g1)->>'error' = 'taken' and noel_share(tb, g3, 10)->>'error' = 'taken', 'pas de doublon';
  assert noel_received_answer(tb, g1, 'yes')->>'error' = 'denied' and noel_received_answer(tb, g2, 'no')->>'error' = 'denied', 'jamais ceux qui offrent';

  -- Reçu : « Déjà reçus », Noël de cette année, plus sur la liste, plus dans « J'offre » ; l'offrant l'apprend
  r := noel_received_answer(ta, g1, 'yes'); assert r ? 'ok', 'reçu ' || r::text;
  r := noel_list(ta, a);
  assert jsonb_array_length(r->'received') = 1 and (r->'received'->0->>'id')::bigint = g1 and r->'received'->0->>'given' is null
     and (r->'received'->0->>'year')::int = extract(year from noel_season_start() at time zone 'Europe/Paris')::int, 'déjà reçus ' || (r->'received')::text;
  assert not exists (select 1 from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g1), 'plus dans J''offre';
  assert (select x->>'state' from jsonb_array_elements(noel_received_ask(tb)->'given') x where (x->>'id')::bigint = g1) = 'yes', 'B sait que c''est reçu';
  assert exists (select 1 from noel_claims where gift_id = g1 and paid = 30), 'la prise est gardée';
  -- Annuler, puis corriger
  r := noel_received_answer(ta, g1, null); assert r ? 'ok';
  assert noel_pending(g1) is not null and noel_received(g1) is null, 'annulé : de nouveau à valider';
  assert noel_received_answer(ta, g1, 'yes') ? 'ok';

  -- Pas reçu : reste sur la liste, libre pour tout le monde ; C l'apprend ; annuler remet la prise
  assert noel_received_answer(ta, g2, 'no') ? 'ok';
  assert not exists (select 1 from noel_claims where gift_id = g2) and noel_pending(g2) is null and noel_received(g2) is null, 'libre';
  assert exists (select 1 from noel_journal where tbl = 'noel_claims' and op = 'delete' and (data->>'gift_id')::bigint = g2), 'journalisé';
  assert (select x->>'state' = 'no' and (x->>'free')::boolean from jsonb_array_elements(noel_received_ask(tc)->'given') x where (x->>'id')::bigint = g2), 'C sait que ce n''est pas reçu';
  assert noel_received_answer(ta, g2, null) ? 'ok';
  assert exists (select 1 from noel_claims where gift_id = g2 and member_id = c and claimed_at = av) and noel_pending(g2) is not null, 'prise remise';
  assert noel_received_answer(ta, g2, 'no') ? 'ok';
  assert noel_take(tb, g2) ? 'ok', 'B le reprend pour l''anniversaire';
  assert not exists (select 1 from jsonb_array_elements(noel_received_ask(ta)->'ask') x where (x->>'id')::bigint = g2), 'pas redemandé';
  -- Corriger un « pas reçu » repris depuis : même réponse (règle 1), la nouvelle prise reste
  r2 := noel_received_answer(ta, g2, 'yes'); assert r2 = '{"ok": true}'::jsonb, 'même réponse';
  assert exists (select 1 from noel_claims where gift_id = g2 and member_id = b), 'prise de B gardée';
  assert exists (select 1 from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g2 and (x->>'received')::boolean), 'B est prévenu';

  -- Participation : pas reçu retire toutes les parts, et les remet si on annule
  assert noel_received_answer(ta, g3, 'no') ? 'ok';
  assert not exists (select 1 from noel_shares where gift_id = g3);
  assert noel_received_answer(ta, g3, null) ? 'ok';
  select count(*) into n from noel_shares where gift_id = g3; assert n = 2, 'parts remises';
  -- « Je l'ai déjà reçu » dans la fiche du cadeau : compte pour ce Noël
  assert noel_gift_received(ta, g3) ? 'ok';
  assert noel_received(g3) = extract(year from noel_season_start() at time zone 'Europe/Paris')::int and noel_given_at(g3) is null, 'Noël, pas un mois';

  -- « Plusieurs fois » : reçu et j'en veux bien encore = reste sur la liste
  assert noel_received_answer(ta, g2, 'again')->>'error' = 'invalid', 'seulement « plusieurs fois »';
  assert noel_received_answer(ta, gm, 'again') ? 'ok';
  assert noel_received(gm) is null and noel_pending(gm) is null, 'reste sur la liste';
  assert noel_take(tb, gm) ? 'ok', 'on peut en offrir un autre';

  -- Kid : son gestionnaire ou l'administrateur ; l'administrateur aussi pour A
  assert noel_received_answer(tadm, gk, 'yes') ? 'ok', 'administrateur';
  assert noel_received(gk) is not null;
  assert noel_received_ask(ta)->'ask' = '[]'::jsonb, 'tout est validé';
  assert jsonb_array_length(noel_received_ask(ta)->'done') = 5, 'réponses à revoir';

  -- 3. Notification : une fois, puis un rappel, à qui a des cadeaux à valider seulement
  update noel_received_answers set answer = null where gift_id = gk; update noel_gifts set received_at = null where id = gk;
  insert into noel_push_subs(member_id, endpoint, p256dh, auth) values (a, 'https://essai/a', repeat('x', 87), repeat('y', 22)), (c, 'https://essai/c', repeat('x', 87), repeat('y', 22));
  r := noel_received_push();
  assert jsonb_array_length(r) = 1 and r->0->>'endpoint' = 'https://essai/a' and r->0->>'url' = '/#recus', 'A seulement ' || r::text;
  assert noel_received_push() = '[]'::jsonb, 'pas deux fois';
  perform set_config('noel.essai_j', '-5', true);
  update noel_gifts set created_at = created_at;  -- (rien) la bascule était il y a 5 jours
  update noel_claims set claimed_at = now() - interval '9 days' where gift_id = gk;
  update noel_push_sent set at = now() - interval '4 days' where kind = 'recus' and member_id = a;
  assert jsonb_array_length(noel_received_push()) = 1, 'rappel';
  assert noel_received_push() = '[]'::jsonb, 'un seul rappel';

  -- 4. Droits : aucune table ni fonction interne ouverte
  assert not has_table_privilege('anon', 'public.noel_received_answers', 'select') and not has_function_privilege('anon', 'public.noel_pending(bigint)', 'execute')
     and not has_function_privilege('anon', 'public.noel_received_push()', 'execute') and not has_function_privilege('anon', 'public.noel_push_due()', 'execute')
     and has_function_privilege('service_role', 'public.noel_push_due()', 'execute') and has_function_privilege('anon', 'public.noel_received_ask(text)', 'execute'), 'droits';
  begin
    delete from noel_received_answers where gift_id = g1; assert false, 'suppression refusée';
  exception when raise_exception then null; end;
end $$;
rollback;
select 'recus : OK';
