-- Essai de la migration 2026-12-13-noel-anniversaire (anniversaire, « Déjà reçu » par le propriétaire) sur une COPIE jetable (jamais la production).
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

  -- « Déjà reçu » : le propriétaire (ou qui gère la liste) seulement, jamais ceux qui offrent
  insert into noel_gifts(title, owner_id) values ('Pris', a) returning id into g1;
  insert into noel_gifts(title, owner_id) values ('Libre', a) returning id into g2;
  insert into noel_gifts(title, owner_id) values ('Partagé', a) returning id into g3;
  assert noel_take(tb, g1) ? 'ok' and noel_share(tc, g3, 20) ? 'ok', 'prise et participation';
  assert noel_gift_received(tb, g1)->>'error' = 'denied', 'l''offrant ne peut pas';
  assert noel_gift_received(tc, g3)->>'error' = 'denied', 'le participant ne peut pas';
  assert noel_list(ta, a)->'received' = '[]'::jsonb, 'rien avant';
  -- Règle 1 : même réponse pour un cadeau pris ou libre, même affichage
  r := noel_gift_received(ta, g1); assert r = '{"ok": true}'::jsonb, 'pris : ' || r::text;
  r := noel_gift_received(ta, g2); assert r = '{"ok": true}'::jsonb, 'libre : ' || r::text;
  r := noel_list(ta, a);
  select jsonb_agg(x->'id' order by (x->>'id')::bigint) into ids from jsonb_array_elements(r->'gifts') x;
  assert ids = jsonb_build_array(g3), 'quittent la liste ' || ids::text;
  assert (select count(*) from jsonb_array_elements(r->'received') x where x->>'given' = to_char(now() at time zone 'Europe/Paris', 'YYYY-MM')) = 2, 'déjà reçus ' || r::text;
  assert (select jsonb_agg(x - 'id' - 'title' order by x->>'id') from jsonb_array_elements(r->'received') x) ->0 = (select jsonb_agg(x - 'id' - 'title' order by x->>'id') from jsonb_array_elements(r->'received') x) ->1, 'pris et libre identiques';
  -- Celui qui l'offrait est prévenu dans J'offre (2026-12-19-noel-corrections)
  assert (select x->>'received' from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g1) = 'true', 'prévenu dans J''offre';
  -- Ne se reprend plus ; celui qui l'offrait peut le retirer de son J'offre, le cadeau reste reçu (2026-12-19-noel-corrections)
  assert noel_take(tc, g2)->>'error' = 'denied', 'figés';
  assert noel_release(tb, g1)->>'ok' = 'true' and noel_received(g1) is not null, 'retiré de J''offre, toujours reçu';
  -- Enfant géré : son gestionnaire peut, un autre non
  insert into noel_gifts(title, owner_id) values ('Pour l''enfant', k) returning id into g1;
  assert noel_gift_received(tc, g1)->>'error' = 'denied', 'pas gestionnaire';
  r := noel_gift_received(tb, g1); assert r ? 'ok', 'gestionnaire';
  -- La participation encore en cours reste, et l'acheteur ne peut plus se retirer d'un cadeau reçu
  r := noel_buyer(tc, g3, true); assert r ? 'ok', 'C achète';
  r := noel_gift_received(ta, g3); assert noel_buyer(tc, g3, false)->>'error' = 'denied', 'acheteur figé';
end $$;
rollback;
select 'anniversaire : OK';
