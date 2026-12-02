-- Essai de la migration 2026-12-13-noel-anniversaire (anniversaire, « Marquer comme offert ») sur une COPIE jetable (jamais la production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; d bigint; k bigint; ta text; tb text; tc text; td text; g1 bigint; g2 bigint; g3 bigint; r jsonb; ids jsonb;
begin
  insert into noel_groups(name) values ('Essai anniversaire') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_members(name, login, pin_hash) values ('Essai C', 'essaic', 'x') returning id into c;
  insert into noel_members(name, login, pin_hash) values ('Essai D', 'essaid', 'x') returning id into d;
  insert into noel_members(name, login) values ('Essai Enfant', 'essaik') returning id into k;
  insert into noel_member_managers(child_id, manager_id) values (k, b);
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, d), (g, k);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);

  -- Anniversaire : le mien, celui d'un enfant géré, jamais celui d'un autre ; dates contrôlées
  r := noel_birthday(ta, null, 2, 29); assert r ? 'ok', '29 février';
  assert noel_birthday(ta, null, 2, 30)->>'error' = 'invalid', '30 février';
  assert noel_birthday(ta, null, 4, 31)->>'error' = 'invalid', '31 avril';
  assert noel_birthday(ta, null, 13, 1)->>'error' = 'invalid', 'mois 13';
  assert noel_birthday(ta, null, 5, null)->>'error' = 'invalid', 'jour manquant';
  assert noel_birthday(tc, a, 1, 1)->>'error' = 'denied', 'anniversaire d''un autre';
  r := noel_birthday(tb, k, 6, 15); assert r ? 'ok', 'enfant géré';
  assert noel_birthday(tc, k, 6, 16)->>'error' = 'denied', 'enfant non géré';
  assert noel_home(ta)->'me'->'birth' = '[2, 29]'::jsonb, 'mon anniversaire';
  assert noel_list(tc, a)->'member'->'birth' = '[2, 29]'::jsonb, 'vu sur la liste';
  assert (select m->'birth' from jsonb_array_elements(noel_home(tc)->'groups') gr, jsonb_array_elements(gr->'members') m where (m->>'id')::bigint = k) = '[6, 15]'::jsonb, 'vu à l''accueil';
  r := noel_birthday(ta, null, null, null); assert r ? 'ok', 'effacer';
  assert noel_home(ta)->'me'->'birth' = 'null'::jsonb, 'effacé';
  assert exists (select 1 from noel_journal where tbl = 'noel_members' and (data->>'id')::bigint = a and data->>'birth_month' = '2'), 'journalisé';

  -- Marquer comme offert : prise seule
  insert into noel_gifts(title, owner_id) values ('Pris seul', a) returning id into g1;
  insert into noel_gifts(title, owner_id) values ('À plusieurs', a) returning id into g2;
  insert into noel_gifts(title, owner_id) values ('Pas encore remis', a) returning id into g3;
  assert noel_take(tb, g1) ? 'ok' and noel_take(tb, g3) ? 'ok', 'prises';
  assert noel_given(tc, g1)->>'error' = 'denied', 'pas ma prise';
  -- Règle 1 : avant la remise, rien pour le propriétaire
  assert noel_list(ta, a)->'received' = '[]'::jsonb, 'rien avant la remise';
  r := noel_given(tb, g1); assert r ? 'ok', 'remis';
  r := noel_list(ta, a);
  select jsonb_agg(x->'id' order by (x->>'id')::bigint) into ids from jsonb_array_elements(r->'gifts') x;
  assert ids = jsonb_build_array(g2, g3), 'quitte la liste ' || ids::text;
  assert r->'received'->0->>'id' = g1::text and r->'received'->0->>'given' = to_char(now() at time zone 'Europe/Paris', 'YYYY-MM'), 'déjà reçus ' || r::text;
  assert not exists (select 1 from jsonb_array_elements(r->'gifts') x where x ? 'taken' or x ? 'by'), 'règle 1 inchangée pour le reste';
  assert not exists (select 1 from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g1), 'quitte J''offre';
  assert noel_release(tb, g1)->>'error' = 'denied', 'pas d''annulation';
  assert noel_take(tc, g1)->>'error' = 'denied', 'ne se reprend pas';

  -- Participation : seul l'acheteur déclare la remise
  assert noel_share(tc, g2, 20) ? 'ok' and noel_share(td, g2, 20) ? 'ok', 'participations';
  assert noel_given(tc, g2)->>'error' = 'denied', 'sans acheteur';
  r := noel_buyer(tc, g2, true); assert r ? 'ok', 'C achète';
  assert noel_given(td, g2)->>'error' = 'denied', 'D n''est pas l''acheteur';
  r := noel_given(tc, g2); assert r ? 'ok', 'remis par l''acheteur';
  assert noel_received(g2) is not null, 'reçu';
  assert noel_buyer(tc, g2, false)->>'error' = 'denied', 'l''acheteur ne se retire plus';
  assert noel_release(td, g2)->>'error' = 'denied', 'participation figée';
  assert noel_received(g3) is null, 'l''autre prise reste en cours';
end $$;
rollback;
select 'anniversaire : OK';
