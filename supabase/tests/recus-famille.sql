-- Essai de la migration 2027-02-11-noel-recus-famille (question « Qu'as-tu reçu ? » famille par famille) sur une COPIE jetable.
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f recus-famille.sql
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
delete from public.noel_push_subs;
create or replace function public.noel_season_start(p_at timestamptz default now())
returns timestamptz language sql stable set search_path = public as $$
  select b + make_interval(years => floor(extract(epoch from p_at - b) / 31536000)::int)
    from (select now() + make_interval(days => current_setting('noel.essai_j')::int) as b) t
$$;
do $$
declare a bigint; b bigint; d bigint; kid bigint; adm bigint; g1 bigint; g2 bigint; ta text; tb text; td text; tadm text; ga bigint; gd bigint; gk bigint; gdm bigint; gaf bigint;
        r jsonb; h0 jsonb; l0 jsonb; av timestamptz := now() - interval '5 days'; ap timestamptz := now() - interval '1 hour';
begin
  perform set_config('noel.essai_j', '1', true);     -- la bascule est demain
  insert into noel_members(name, login) values ('RF A', 'rf-a') returning id into a;        -- famille 1 seulement
  insert into noel_members(name, login) values ('RF B', 'rf-b') returning id into b;        -- celui qui offre, famille 1
  insert into noel_members(name, login) values ('RF D', 'rf-d') returning id into d;        -- dans les DEUX familles
  insert into noel_members(name, login) values ('RF Kid', 'rf-kid') returning id into kid;  -- famille 2, géré par D
  insert into noel_members(name, login, is_admin) values ('RF Adm', 'rf-adm', true) returning id into adm;
  insert into noel_member_managers(child_id, manager_id) values (kid, d);
  insert into noel_groups(name) values ('RF un') returning id into g1; insert into noel_groups(name) values ('RF deux') returning id into g2;
  insert into noel_group_members(group_id, member_id) values (g1, a), (g1, b), (g1, d), (g2, d), (g2, kid), (g2, b);
  delete from noel_group_members where group_id = g2 and member_id = b; insert into noel_member_managers(child_id, manager_id) values (kid, b);
  ta := noel_new_session(a); tb := noel_new_session(b); td := noel_new_session(d); tadm := noel_new_session(adm);
  insert into noel_gifts(owner_id, title) values (a, 'Casque') returning id into ga;
  insert into noel_gifts(owner_id, title) values (d, 'Montre') returning id into gd;
  insert into noel_gifts(owner_id, title, multi) values (d, 'Chaussettes', true) returning id into gdm;
  insert into noel_gifts(owner_id, title) values (d, 'Pris après') returning id into gaf;
  insert into noel_gifts(owner_id, title) values (kid, 'Puzzle') returning id into gk;
  insert into noel_claims(gift_id, claimed_by, member_id, claimed_at) values (ga, 'RF B', b, av), (gd, 'RF B', b, av), (gk, 'RF B', b, av);
  insert into noel_multi_claims(gift_id, member_id, claimed_at) values (gdm, b, av);
  insert into noel_push_subs(member_id, endpoint, p256dh, auth) values (a, 'https://essai/a', repeat('x', 87), repeat('y', 22)), (d, 'https://essai/d', repeat('x', 87), repeat('y', 22));

  assert noel_admin_recus(ta, g2, false)->>'error' = 'denied' and noel_admin_recus('x')->>'error' = 'denied', 'administrateur seul';
  r := noel_admin_recus(tadm, g2, false);
  assert (select (x->>'held')::boolean from jsonb_array_elements(r->'groups') x where (x->>'id')::bigint = g2), 'en attente ' || r::text;
  h0 := noel_home(tb)->'offering'; l0 := noel_list(tb, d)->'gifts';

  -- La bascule est passée : A (famille 1) répond ; D (dans les deux familles) et Kid : RIEN n'a changé, pour eux ni pour ceux qui offrent
  perform set_config('noel.essai_j', '-1', true);
  assert (select jsonb_agg(x->'id') from jsonb_array_elements(noel_received_ask(ta)->'ask') x) = to_jsonb(array[ga]), 'A répond';
  r := noel_received_ask(td); assert r->'ask' = '[]'::jsonb and r->'done' = '[]'::jsonb, 'D : rien à faire ' || r::text;
  assert noel_received_answer(td, gd, 'yes')->>'error' = 'denied' and noel_pending(gk) is null, 'pas de réponse possible';
  r := noel_received_ask(tb);
  assert (select jsonb_agg(x->'id') from jsonb_array_elements(r->'given') x) = to_jsonb(array[ga]) and not exists (select 1 from jsonb_array_elements(r->'wait') x where (x->>'owner')::bigint in (d, kid)), 'B : seulement A ' || r::text;
  assert noel_home(tb)->'offering' = h0, '« J''offre » de B inchangé';
  assert noel_list(tb, d)->'gifts' = l0 and l0::text like '%RF B%', 'liste de D inchangée, « plusieurs fois » compris';
  assert noel_i_offer(b, gdm) and noel_share(ta, gd, 10)->>'error' = 'taken', 'toujours pris';
  assert not exists (select 1 from jsonb_array_elements(noel_list(td, d)->'gifts') x where x ? 'taken' or x ? 'by' or x ? 'mine'), 'règle 1';
  assert not noel_wrapped_open(d) and not noel_wrapped_open(kid), 'coulisses fermées';
  r := noel_received_push(); assert jsonb_array_length(r) = 1 and r->0->>'endpoint' = 'https://essai/a', 'notification : A seulement ' || r::text;

  -- Un cadeau pris entre-temps, puis Dorian active : tout est à valider, y compris celui-là
  insert into noel_claims(gift_id, claimed_by, member_id, claimed_at) values (gaf, 'RF B', b, ap);
  assert noel_admin_recus(tadm, g2, true) ? 'ok';
  r := noel_received_ask(td);
  assert (select jsonb_agg(x->'id' order by (x->>'id')::bigint) from jsonb_array_elements(r->'ask') x) = to_jsonb(array[gd, gdm, gaf, gk]), 'D après activation ' || r::text;
  assert not exists (select 1 from jsonb_array_elements(r->'ask') x where (x->>'year')::int <> (r->>'year')::int), 'toujours ce Noël';
  r := noel_received_push(); assert jsonb_array_length(r) = 1 and r->0->>'endpoint' = 'https://essai/d', 'notification : D ' || r::text;
  assert jsonb_array_length(noel_received_ask(tb)->'given') = 5, 'B attend les réponses';
  assert noel_received_answer(td, gaf, 'no') ? 'ok';
  assert not exists (select 1 from noel_claims where gift_id = gaf), 'pas reçu : libre';
  assert noel_received_answer(td, gaf, null) ? 'ok';
  assert exists (select 1 from noel_claims where gift_id = gaf and claimed_at = ap), 'annulé';
  assert noel_received_answer(td, gd, 'yes') ? 'ok';
  assert noel_received(gd) = extract(year from noel_season_start() at time zone 'Europe/Paris')::int, 'reçu';
  assert noel_received_answer(td, gdm, 'again') ? 'ok';
  assert noel_pending(gdm) is null and noel_take(tb, gdm) ? 'ok', '« plusieurs fois »';
  assert jsonb_array_length(noel_received_ask(td)->'done') = 2, 'à corriger';

  -- Attente posée APRÈS la bascule : elle vaut aussi ; ce qui est déjà répondu reste répondu
  assert noel_admin_recus(tadm, g2, false) ? 'ok';
  assert noel_received_ask(td)->'ask' = '[]'::jsonb and noel_received(gd) is not null, 'remis en attente';
  assert noel_admin_recus(tadm, g2, true) ? 'ok';

  -- Activer AVANT la bascule : rien avant midi, puis comme tout le monde
  update noel_groups set recus_at = null, recus_held_at = null where id = g2;
  perform set_config('noel.essai_j', '1', true);
  assert noel_admin_recus(tadm, g2, false) ? 'ok';
  assert noel_admin_recus(tadm, g2, true) ? 'ok';
  assert noel_received_ask(td)->'ask' = '[]'::jsonb and (select recus_at is null from noel_groups where id = g2), 'rien avant midi';

  assert not has_function_privilege('anon', 'public.noel_season_of(bigint)', 'execute') and not has_function_privilege('anon', 'public.noel_multi_open(timestamptz, bigint)', 'execute')
     and has_function_privilege('anon', 'public.noel_admin_recus(text, bigint, boolean)', 'execute') and has_function_privilege('service_role', 'public.noel_push_due()', 'execute'), 'droits';
end $$;
rollback;
select 'recus-famille : OK';
