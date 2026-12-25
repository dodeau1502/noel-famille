-- Essai du classement censuré de la soirée. Après la migration 2027-02-12-noel-soiree-censure. Échoue sans elle.
reset role;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; sid bigint; pl bigint[]; a jsonb; v0 bigint; x text;
begin
  insert into noel_members(name, login, is_admin) values ('Ce Chef', 'cechef', true) returning id into boss;
  for i in 1..6 loop insert into noel_members(name, login) values ('Ce ' || i, 'cem' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m); end loop;
  tb := noel_new_session(boss);
  insert into noel_groups(name) values ('Ce TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, y from unnest(ms) y;
  perform noel_soiree_setup(tb, grp, jsonb_build_object('players', (select jsonb_agg(jsonb_build_object('label', 'P' || g, 'members', jsonb_build_array('cem' || g))) from generate_series(1, 6) g),
    'program', '[{"key":"qdlf"}]'::jsonb, 'qdlf', '["Qui se perd avec un GPS ?"]'::jsonb));
  select id into sid from noel_soirees where group_id = grp;
  perform noel_soiree_phase(tb, grp, 'soiree');
  select array_agg(id order by id) into pl from noel_soiree_players where soiree_id = sid;
  for i in 1..6 loop insert into noel_soiree_points(player_id, delta, kind) values (pl[i], 700 + i, 'manual'); end loop;   -- le dernier mène
  perform noel_soiree_control(tb, grp, 'teams_draw', '{"n":2}'::jsonb);
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"classement"}'::jsonb);
  a := noel_soiree_state(tk[6], null);
  assert (a #>> '{me,score}')::int = 706 and (a #>> '{board,0,player}')::bigint = pl[6], 'visible : les vrais scores';

  -- Censuré : ni la télé (compte de l'animateur) ni les téléphones ne reçoivent un seul vrai nombre
  assert noel_soiree_control(tk[1], grp, 'hide_board', '{"on":true}'::jsonb)->>'error' = 'denied', 'un joueur ne peut pas';
  select v into v0 from noel_soirees where id = sid;
  assert noel_soiree_control(tb, grp, 'hide_board', '{"on":true}'::jsonb)->>'ok' = 'true';
  assert (select v from noel_soirees where id = sid) > v0, 'les écrans sont prévenus';
  foreach x in array tk || tb loop
    a := noel_soiree_state(x, null);
    assert a #>> '{state,hide}' = 'true', 'la page sait que c''est caché';
    assert a::text !~ '70[1-6]', 'un vrai score passe : ' || a::text;
    assert (select array_agg((b ->> 'player')::bigint order by o) from jsonb_array_elements(a -> 'board') with ordinality t(b, o)) = pl, 'ordre fixe';
    assert (select bool_and(b ->> 'rank' = '0' and b ->> 'label' is not null) from jsonb_array_elements(a -> 'board') b), 'ni place, mais toujours les prénoms (pour jouer)';
    assert (select bool_and(b ->> 'rank' = '0' and b ->> 'score' = '0') from jsonb_array_elements(a #> '{state,teams,list}') b), 'équipes aussi';
    if x <> tb then assert a #>> '{me,ahead}' is null and a #>> '{me,gap}' is null and a #>> '{me,boost}' = 'false' and a #>> '{me,rank}' = '0', 'mon en-tête : ' || (a -> 'me')::text; end if;
  end loop;
  assert noel_soiree_admin_view(tb)::text ~ '706', 'la télécommande garde les vrais scores';

  -- « Annuler » ne montre pas le classement par surprise ; les points continuent de compter
  assert noel_soiree_control(tb, grp, 'undo')->>'ok' = 'true';
  assert noel_soiree_state(tk[1], null) #>> '{state,hide}' = 'true', 'toujours caché après Annuler';
  perform noel_soiree_points_fix(tb, pl[1], 100, 'essai');

  -- Le podium montre tout et lève la censure ; annuler le podium la remet
  assert noel_soiree_control(tb, grp, 'screen', '{"screen":"podium"}'::jsonb)->>'ok' = 'true';
  a := noel_soiree_state(tb, null);
  assert (a #>> '{board,0,player}')::bigint = pl[1] and (a #>> '{board,0,score}')::int = 801 and a #>> '{state,hide}' = 'false', 'podium : tout est vrai';
  perform noel_soiree_control(tb, grp, 'undo');
  assert noel_soiree_state(tk[1], null) #>> '{state,hide}' = 'true', 'podium annulé : caché de nouveau';
  assert noel_soiree_control(tb, grp, 'hide_board', '{"on":false}'::jsonb)->>'ok' = 'true';
  assert (noel_soiree_state(tk[1], null) #>> '{me,score}')::int = 801, 'montré de nouveau';
  assert not has_function_privilege('anon', 'public.noel_soiree_censor(jsonb)', 'execute'), 'fonction fermée';
  raise notice 'soiree-censure.sql : tout est passé';
end $$;
