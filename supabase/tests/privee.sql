-- Essai de la migration 2027-01-16-noel-privee sur une COPIE jetable (jamais sur la production).
reset role;
do $$
declare a bigint; b bigint; boss bigint; kid bigint; g bigint; ta text; tb text; tz text; i1 bigint; i2 bigint; gid bigint; r jsonb; n int;
begin
  insert into noel_members(name, login) values ('Priv A', 'priv-a') returning id into a;
  insert into noel_members(name, login) values ('Priv B', 'priv-b') returning id into b;
  insert into noel_members(name, login, is_admin) values ('Priv Chef', 'priv-chef', true) returning id into boss;
  insert into noel_members(name, login) values ('Priv Kid', 'priv-kid') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai privée') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, kid);
  ta := noel_new_session(a); tb := noel_new_session(b); tz := noel_new_session(boss);

  assert noel_private('x')->>'error' = 'session';
  assert noel_private_save(ta, null, null, '{"title":""}')->>'error' = 'invalid';
  assert noel_private_save(ta, null, null, '{"title":"x","url":"javascript:1"}')->>'error' = 'invalid';
  assert noel_private_save(ta, null, null, '{"title":"x","price":"abc"}')->>'error' = 'invalid';
  r := noel_private_save(ta, null, null, '{"title":"Vélo","price":120,"port":4.9,"url":"https://ex.fr/v","top":true}');
  assert r->>'ok' = 'true', r::text; i1 := (r->>'id')::bigint;

  -- Personne d'autre : ni la famille, ni l'administrateur
  assert noel_private(tb, a)->>'error' = 'denied';
  assert noel_private(tz, a)->>'error' = 'denied', 'pas même l''administrateur';
  assert noel_private_save(tb, null, i1, '{"title":"pirate"}')->>'error' = 'denied';
  assert noel_private_remove(tz, i1, true)->>'error' = 'denied';
  assert noel_private_move(tb, i1)->>'error' = 'denied';
  assert noel_private_save(tb, a, null, '{"title":"pirate"}')->>'error' = 'denied';
  -- Invisible partout ailleurs tant qu'elle n'est pas passée sur la liste
  assert jsonb_array_length(noel_list(tb, a)->'gifts') = 0;
  assert noel_list(ta, a)::text not like '%Vélo%';

  assert noel_private_save(ta, null, i1, '{"title":"Vélo bleu","price":130,"port":4.9,"url":"https://ex.fr/v","top":true}')->>'ok' = 'true';
  assert noel_private(ta)->'ideas'->0->>'title' = 'Vélo bleu';

  -- Retirer puis remettre
  assert noel_private_remove(ta, i1, true)->>'ok' = 'true';
  assert jsonb_array_length(noel_private(ta)->'ideas') = 0 and jsonb_array_length(noel_private(ta)->'trash') = 1;
  assert noel_private_move(ta, i1)->>'error' = 'denied', 'pas depuis la corbeille';
  assert noel_private_remove(ta, i1, false)->>'ok' = 'true';

  -- Passer sur la liste : un seul cadeau, même touché deux fois
  r := noel_private_move(ta, i1); assert r->>'ok' = 'true', r::text; gid := (r->>'id')::bigint;
  assert (noel_private_move(ta, i1)->>'id')::bigint = gid;
  select count(*) into n from noel_gifts where owner_id = a; assert n = 1, 'un seul cadeau';
  assert (select title = 'Vélo bleu' and price = 130 and ship_cost = 4.9 and top from noel_gifts where id = gid);
  assert noel_list(tb, a)::text like '%Vélo bleu%';
  assert jsonb_array_length(noel_private(ta)->'ideas') = 0;
  assert noel_private_save(ta, null, i1, '{"title":"x"}')->>'error' = 'denied', 'plus modifiable une fois passée';

  -- Profil enfant : qui le gère
  r := noel_private_save(ta, kid, null, '{"title":"Puzzle"}'); assert r->>'ok' = 'true'; i2 := (r->>'id')::bigint;
  assert noel_private(tb, kid)->>'error' = 'denied';
  assert noel_private_move(ta, i2)->>'ok' = 'true';
  assert (select count(*) = 1 from noel_gifts where owner_id = kid and title = 'Puzzle');

  -- Jamais effacée, journalisée
  begin delete from noel_private_ideas where id = i1; assert false, 'delete permis'; exception when raise_exception then null; end;
  assert exists (select 1 from noel_journal where tbl = 'noel_private_ideas');
  assert not has_table_privilege('anon', 'public.noel_private_ideas', 'select');
  assert not has_function_privilege('anon', 'public.noel_private_ok(bigint,bigint)', 'execute');
  raise notice 'privée : OK';
end $$;
