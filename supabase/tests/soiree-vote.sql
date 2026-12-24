-- Essai de la migration 2027-02-04-noel-soiree-vote sur une COPIE jetable (jamais la production). Échoue sans elle.
reset role;
begin;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; r jsonb; sid bigint; w text;
begin
  insert into noel_members(name, login, is_admin) values ('Vo Chef', 'vochef', true) returning id into boss; tb := noel_new_session(boss);
  for i in 1..5 loop insert into noel_members(name, login) values ('Vo ' || i, 'vom' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m); end loop;
  insert into noel_groups(name) values ('Vo TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  r := noel_soiree_setup(tb, grp, jsonb_build_object(
    'players', (select jsonb_agg(jsonb_build_object('label', chr(64 + n), 'members', jsonb_build_array('vom' || n))) from generate_series(1, 5) n),
    'levels', '{"vom1":"facile","vom2":"facile","vom3":"difficile","vom4":"difficile","vom5":"moyen"}'::jsonb,
    'program', '[{"key":"proche"},{"key":"pareil"},{"key":"qdlf"},{"key":"repas"}]'::jsonb,
    'proche', '[{"q":"Un ?","answer":1}]'::jsonb, 'pareil', '[{"q":"Un plat ?"}]'::jsonb, 'qdlf', '["Qui ?"]'::jsonb));
  select id into sid from noel_soirees where group_id = grp; assert sid is not null, r::text;
  assert noel_soiree_pick(tk[1], 'proche')->>'error' is not null, 'pas de vote avant l''ouverture de la soirée';
  perform noel_soiree_phase(tb, grp, 'soiree');
  for i in 1..5 loop perform noel_soiree_state(tk[i]); end loop;

  assert noel_soiree_poll(tk[1], grp, 'open')->>'error' = 'denied', 'animateur seulement';
  assert noel_soiree_pick(tk[1], 'proche')->>'error' = 'closed', 'aucun vote ouvert';
  r := noel_soiree_poll(tb, grp, 'open'); assert r ? 'ok', r::text;
  r := noel_soiree_state(tk[1]);
  assert r#>>'{state,screen}' = 'vote' and r#>'{state,vote,options}' = '["proche","pareil","qdlf"]'::jsonb, r#>>'{state}';
  assert noel_soiree_pick(tk[1], 'repas')->>'error' = 'invalid', 'seulement les jeux proposés';
  assert noel_soiree_pick(tk[1], 'proche') ? 'ok';
  assert noel_soiree_pick(tk[1], 'qdlf') ? 'ok', 'on peut changer';
  r := noel_soiree_state(tk[1]);
  assert r#>>'{state,vote,mine}' = 'qdlf' and r#>'{state,vote,counts}' = '{"qdlf":1}'::jsonb, r#>>'{state,vote}';
  for i in 2..4 loop perform noel_soiree_pick(tk[i], 'qdlf'); end loop;
  assert not (noel_soiree_state(tb)#>>'{state,vote,closed}')::boolean, 'il en manque un';
  perform noel_soiree_pick(tk[5], 'proche');
  r := noel_soiree_state(tb);
  assert (r#>>'{state,vote,closed}')::boolean and r#>>'{state,vote,winner}' = 'qdlf', 'fermé tout seul, le plus de voix : ' || (r#>>'{state,vote}');
  assert noel_soiree_pick(tk[5], 'proche')->>'error' = 'closed';

  -- Nouveau vote : les anciennes voix sont oubliées ; fermeture par l'animateur, sans voix : au sort
  perform noel_soiree_poll(tb, grp, 'open');
  assert noel_soiree_state(tb)#>'{state,vote,counts}' = '{}'::jsonb, 'remis à zéro';
  perform noel_soiree_poll(tb, grp, 'close');
  w := noel_soiree_state(tb)#>>'{state,vote,winner}'; assert w in ('proche','pareil','qdlf'), w;

  -- Un jeu terminé n'est plus proposé ; un seul restant : pas de vote
  update noel_soiree_items set done_at = now() where soiree_id = sid and game in ('proche','pareil');
  assert noel_soiree_poll(tb, grp, 'open')->>'error' = 'nothing';

  -- Équipes équilibrées : les deux « difficiles » séparés
  r := noel_soiree_control(tb, grp, 'teams_draw', '{"n":2}'); assert r ? 'ok', r::text;
  assert (select count(*) = 2 from noel_soirees s, jsonb_array_elements(s.state#>'{teams,list}') t where s.id = sid
     and (select count(*) from jsonb_array_elements_text(t->'players') p join noel_soiree_players q on q.id = p::bigint where q.level = 'difficile') = 1), 'un fort par équipe';
  assert (select string_agg(jsonb_array_length(t->'players')::text, ',' order by jsonb_array_length(t->'players')) from noel_soirees s, jsonb_array_elements(s.state#>'{teams,list}') t where s.id = sid) = '2,3', 'tailles';

  assert not has_table_privilege('anon', 'public.noel_soiree_choices', 'select') and not has_function_privilege('anon', 'public.noel_soiree_state_plus(text,bigint,bigint)', 'execute')
     and not has_function_privilege('anon', 'public.noel_soiree_poll_close(bigint)', 'execute') and has_function_privilege('anon', 'public.noel_soiree_pick(text,text)', 'execute'), 'droits';
end $$;
rollback;
select 'soiree-vote : OK';
