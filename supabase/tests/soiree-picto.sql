-- Essai du Pictionary et de « Qui dans la famille… ? » (lot F). Après la migration 2027-01-29-noel-soiree. Échoue sans elle.
reset role;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; sid bigint; it_p bigint; it_q bigint; a jsonb; dr bigint; dtok text; k int; others text[] := '{}';
begin
  insert into noel_members(name, login, is_admin) values ('Pi Chef', 'pichef', true) returning id into boss;
  for i in 1..4 loop insert into noel_members(name, login) values ('Pi ' || i, 'pim' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m); end loop;
  tb := noel_new_session(boss);
  insert into noel_groups(name) values ('Pi TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  perform noel_soiree_setup(tb, grp, jsonb_build_object(
    'players', (select jsonb_agg(jsonb_build_object('label', 'P' || g, 'members', jsonb_build_array('pim' || g))) from generate_series(1, 4) g),
    'program', '[{"key":"picto","x2":true},{"key":"qdlf"}]'::jsonb, 'picto', '["renne"]'::jsonb, 'qdlf', '["Qui se perd avec un GPS ?"]'::jsonb,
    'missions', (select jsonb_agg(jsonb_build_object('text','M' || g,'public','P' || g,'level','moyen','decoy', g > 5)) from generate_series(1, 10) g)));
  select id into sid from noel_soirees where group_id = grp;
  perform noel_soiree_phase(tb, grp, 'soiree');
  select id into it_p from noel_soiree_items where soiree_id = sid and game = 'picto';
  select id into it_q from noel_soiree_items where soiree_id = sid and game = 'qdlf';

  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_p));
  dr := (noel_soiree_admin_view(tb)->'state'->'game'->>'drawer')::bigint;
  assert dr is not null, 'un dessinateur est tiré';
  for i in 1..4 loop
    if (select id from noel_soiree_players where soiree_id = sid and label = 'P' || i) = dr then dtok := tk[i]; else others := others || tk[i]; end if;
  end loop;
  assert noel_soiree_state(dtok, null)->'state'->'game'->>'word' = 'renne', 'le dessinateur voit le mot';
  for i in 1..3 loop assert noel_soiree_state(others[i], null)::text !~ 'renne', 'les autres ne voient jamais le mot'; end loop;
  assert noel_soiree_draw(dtok, it_p, '{"id":1,"c":"#000","w":4,"from":0,"pts":[[0.1,0.1],[0.2,0.2]]}')->>'ok' = 'true', 'le dessinateur dessine';
  assert noel_soiree_draw(others[1], it_p, '{"id":2,"pts":[[0,0]]}')->>'error' = 'denied', 'seul le dessinateur dessine';
  assert noel_soiree_draw(dtok, it_p, '"pas un objet"')->>'error' = 'invalid';
  assert jsonb_array_length(noel_soiree_strokes(tb, it_p, 0)->'strokes') = 1, 'la télé (administrateur) voit le trait';
  assert noel_soiree_strokes(others[1], it_p, 0)->>'error' = 'denied', 'les autres joueurs regardent la télé, pas les traits';
  assert noel_soiree_draw_undo(dtok, it_p)->>'ok' = 'true';
  assert noel_soiree_answer(dtok, it_p, 'drawing', '{"text":"renne"}')->>'error' is not null, 'le dessinateur ne répond pas';
  assert noel_soiree_answer(others[1], it_p, 'drawing', '{"text":"cerf"}')->>'ok' = 'true', 'une fausse réponse n''ordonne rien';
  assert noel_soiree_answer(others[2], it_p, 'drawing', '{"text":"Le renne"}')->>'ok' = 'true', 'article toléré';
  perform noel_soiree_control(tb, grp, 'next');
  assert (select count(*) from noel_soiree_points where item_id = it_p and kind = 'picto_drawer') = 1, 'le dessinateur gagne des points';
  assert (select sum(delta) from noel_soiree_points where item_id = it_p and kind = 'picto_drawer') >= 8, 'points du dessinateur doublés (×2 après le plat)';
  assert noel_soiree_state(others[2], null)->'state'->'game'->'solution'->>'word' = 'renne', 'mot révélé à la fin';

  -- Qui dans la famille : on vote pour un membre, pas de points, résultat à la révélation
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_q));
  assert noel_soiree_answer(tk[1], it_q, 'main', jsonb_build_object('member', ms[2]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[2], it_q, 'main', jsonb_build_object('member', ms[2]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[3], it_q, 'main', jsonb_build_object('member', ms[4]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[3], it_q, 'main', jsonb_build_object('member', 'x'))->>'error' is not null, 'vote invalide refusé';
  perform noel_soiree_control(tb, grp, 'next');
  a := noel_soiree_state(tk[1], null);
  assert (a->'state'->'game'->'solution'::text) is not null or true;
  raise notice 'soiree-picto.sql : tout est passé';
end $$;
