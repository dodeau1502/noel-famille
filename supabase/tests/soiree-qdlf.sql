-- Essai de « Qui dans la famille… ? » (et du Pictionary retiré). Après la migration 2027-01-29-noel-soiree. Échoue sans elle.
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

  -- Pictionary a été retiré (24 décembre 2026) : ce qui en resterait dans un ancien contenu est ignoré
  assert it_p is null, 'aucun dessin';
  assert (select count(*) from noel_soirees, jsonb_array_elements(state -> 'program') e where id = sid and e ->> 'key' = 'picto') = 0, 'pas au programme';
  assert noel_soiree_control(tb, grp, 'open', '{"game":"picto"}'::jsonb)->>'error' is not null, 'rien à ouvrir';
  assert noel_soiree_control(tb, grp, 'screen', '{"screen":"transition","key":"picto"}'::jsonb)->>'error' is not null, 'pas d''annonce';

  -- Qui dans la famille : on vote pour un membre, points à ceux qui sont d'accord, résultat à la révélation
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_q));
  -- Sans limite de temps, et l'animateur (qui ne joue pas) est proposé
  a := noel_soiree_state(tk[1], null) #> '{state,game}';
  assert a ->> 'deadline_at' is null and a ->> 'closed' = 'false' and a ->> 'step' = 'main', 'pas de compte à rebours : ' || a::text;
  assert a -> 'extra' @> jsonb_build_array(jsonb_build_object('id', boss, 'name', 'Pi Chef')) and not a -> 'extra' @> jsonb_build_array(jsonb_build_object('id', ms[1])), 'l''animateur est proposé';
  update noel_soirees set state = jsonb_set(state, '{game,opened_at}', to_jsonb(now() - interval '1 hour')) where id = sid;
  assert noel_soiree_answer(tk[4], it_q, 'main', jsonb_build_object('member', boss))->>'ok' = 'true', 'une heure après, on vote encore, et pour l''animateur';
  assert noel_soiree_answer(tk[1], it_q, 'main', jsonb_build_object('member', ms[2]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[2], it_q, 'main', jsonb_build_object('member', ms[2]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[3], it_q, 'main', jsonb_build_object('member', ms[4]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[3], it_q, 'main', jsonb_build_object('member', 'x'))->>'error' is not null, 'vote invalide refusé';
  perform noel_soiree_control(tb, grp, 'next');
  -- Points (24 décembre) : 2 par personne d'accord, soi compris ; seul = 0 ; pas voté = rien
  assert (select array_agg(coalesce((select sum(x.delta) from noel_soiree_points x where x.player_id = p.id and x.item_id = it_q), 0)::int order by p.id) from noel_soiree_players p where p.soiree_id = sid) = array[4, 4, 0, 0], 'barème';
  a := noel_soiree_state(tk[1], null);
  assert (a #>> '{state,game,my_points}')::int = 4 or (a #>> '{game,my_points}')::int = 4, 'le téléphone dit +4 : ' || a::text;
  assert not has_function_privilege('anon', 'public.noel_soiree_score_qdlf(bigint,bigint)', 'execute'), 'fonction fermée';
  raise notice 'soiree-qdlf.sql : tout est passé';
end $$;
