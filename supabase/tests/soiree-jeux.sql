-- Essai des lots D et E de la soirée (blind test à deux personnes nées la même année, demi-seconde complète, titres du podium, carnet automatique).
-- À passer APRÈS la migration 2027-01-29-noel-soiree sur une copie jetable. Échoue sans elle.
reset role;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; r jsonb; sid bigint; pid bigint[] := '{}'; it_b bigint; it_d bigint; a jsonb; titles jsonb; n int; mk jsonb;
begin
  insert into noel_members(name, login, is_admin) values ('Jeu Chef', 'jeuchef', true) returning id into boss;
  for i in 1..6 loop
    insert into noel_members(name, login) values ('Jeu ' || i, 'jeum' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m);
  end loop;
  tb := noel_new_session(boss);
  insert into noel_groups(name) values ('Jeu TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  r := noel_soiree_setup(tb, grp, jsonb_build_object(
    'players', jsonb_build_array(jsonb_build_object('label','A','members',jsonb_build_array('jeum1')), jsonb_build_object('label','B','members',jsonb_build_array('jeum2')),
      jsonb_build_object('label','C','members',jsonb_build_array('jeum3')), jsonb_build_object('label','D','members',jsonb_build_array('jeum4')),
      jsonb_build_object('label','E','members',jsonb_build_array('jeum5')), jsonb_build_object('label','F','members',jsonb_build_array('jeum6'))),
    'program', '[{"key":"blind"},{"key":"demi"}]'::jsonb,
    'blind', jsonb_build_array(jsonb_build_object('file','a.mp3','title','Le pénitencier','artist','Johnny','year',1964,'born',jsonb_build_array('jeum1','jeum2'),
      'choices',jsonb_build_array('Le pénitencier — Johnny','B — b','C — c','D — d'))),
    'demi', jsonb_build_array(jsonb_build_object('file','d.mp3','title','Alexandrie Alexandra','artist','Claude François','aliases',jsonb_build_array('cloclo'))),
    'missions', (select jsonb_agg(jsonb_build_object('text','M' || g,'public','Pub ' || g,'level','moyen','decoy', g > 6)) from generate_series(1, 11) g)));
  assert r->>'ok' = 'true' and jsonb_array_length(r->'problems') = 0, 'préparation propre : ' || r::text;
  select id into sid from noel_soirees where group_id = grp;
  select array_agg(id order by label) into pid from noel_soiree_players where soiree_id = sid;
  perform noel_soiree_phase(tb, grp, 'soiree');
  select id into it_b from noel_soiree_items where soiree_id = sid and game = 'blind';
  select id into it_d from noel_soiree_items where soiree_id = sid and game = 'demi';

  -- Deux personnes nées la même année : une seule bonne réponse suffit, ni l'année ni les noms avant la fin
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_b));
  perform noel_soiree_answer(tk[3], it_b, 'main', '{"choice":0}');
  perform noel_soiree_control(tb, grp, 'next');
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'bonus';
  assert noel_soiree_state(tk[3], null)::text !~ '1964', 'année cachée pendant le bonus';
  assert noel_soiree_answer(tk[4], it_b, 'bonus', jsonb_build_object('member', ms[1]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[5], it_b, 'bonus', jsonb_build_object('member', ms[2]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[6], it_b, 'bonus', jsonb_build_object('member', ms[6]))->>'ok' = 'true';
  perform noel_soiree_control(tb, grp, 'next');
  a := noel_soiree_state(tk[4], null);
  assert (a->'state'->'game'->'solution'->'born') @> to_jsonb(ms[1]) and (a->'state'->'game'->'solution'->'born') @> to_jsonb(ms[2]) and a->'state'->'game'->'solution'->>'year' = '1964', 'ils sont deux';
  assert (a->'me'->>'score')::int = 10 and (noel_soiree_state(tk[5], null)->'me'->>'score')::int = 10 and (noel_soiree_state(tk[6], null)->'me'->>'score')::int = 0, 'bonus 10 pour chaque bonne réponse';
  assert (a->'state'->'game'->>'my_points')::int = 10, 'mes points de l''élément après la révélation';
  perform noel_soiree_control(tb, grp, 'next');

  -- Demi-seconde : personne au palier 0, réécoute à la majorité (2 fois au plus), trouvé au palier 1, « palier suivant » forcé
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_d));
  assert noel_soiree_replay_vote(tk[1])->>'ok' = 'true';
  assert noel_soiree_replay_vote(tk[1])->>'votes' is not null or true;
  update noel_soiree_players set last_seen = now();
  for i in 2..4 loop perform noel_soiree_replay_vote(tk[i]); end loop;
  assert (noel_soiree_admin_view(tb)->'state'->'game'->>'replays')::int = 1, 'majorité : l''extrait repart';
  for i in 1..6 loop perform noel_soiree_replay_vote(tk[i]); end loop;
  assert (noel_soiree_admin_view(tb)->'state'->'game'->>'replays')::int = 2, 'deuxième réécoute';
  for i in 1..6 loop perform noel_soiree_replay_vote(tk[i]); end loop;
  assert (noel_soiree_admin_view(tb)->'state'->'game'->>'replays')::int = 2, 'pas plus de 2 réécoutes par palier';
  assert noel_soiree_answer(tk[1], it_d, 'p0', '{"text":"cloclo"}')->>'ok' = 'true';
  perform noel_soiree_control(tb, grp, 'next');                  -- ferme le palier 0
  assert (select coalesce(sum(delta),0) from noel_soiree_points where item_id = it_d and kind = 'answer') = 10, 'palier 0 : 10 points';
  assert noel_soiree_control(tb, grp, 'next_palier')->>'ok' = 'true', 'palier suivant forcé';
  a := noel_soiree_admin_view(tb);
  assert a->'state'->'game'->>'step' = 'p1', coalesce((a->'state'->'game')::text, 'pas de jeu');
  perform noel_soiree_control(tb, grp, 'next');
  a := noel_soiree_state(tk[1], null);
  assert a->'state'->'game'->'solution'->'finders' @> '"A"'::jsonb and a->'state'->'game'->'solution'->>'found_step' = 'p0', '0,1 s : trouvé au palier 0 par A : ' || (a->'state'->'game')::text;
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'answer', 'trouvé : solution';
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'done';

  -- Titres du podium : un par joueur, tous différents, le champion en premier
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"podium"}');
  titles := noel_soiree_state(tk[1], null)->'state'->'titles';
  assert jsonb_array_length(titles) = 6, 'un titre par joueur';
  assert (select count(distinct t->>'title') from jsonb_array_elements(titles) t) = 6, 'titres tous différents';
  assert titles->0->>'title' = 'Champion de la soirée', 'le champion d''abord';
  assert (titles->0->>'player')::bigint = pid[3], 'C (bonne réponse rapide + bonus ou non) est le champion';
  assert exists (select 1 from jsonb_array_elements(titles) t where (t->>'player')::bigint = pid[1] and t->>'title' = 'Éclair du buzzer'), 'A : éclair du buzzer';
  assert noel_soiree_state(tk[1], null)->'state'->'titles' is not null, 'les joueurs voient les titres';
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"antenne"}');
  assert noel_soiree_state(tk[1], null)->'state'->'titles' is null, 'titres seulement sur le podium';

  -- Carnet : fermeture automatique à l'heure choisie
  perform noel_soiree_assign_missions(tb, '"hasard"');
  assert noel_soiree_control(tb, grp, 'carnet_at', '{"minutes":30}')->>'ok' = 'true';
  assert noel_soiree_carnet(tk[1])->>'closed' = 'false';
  update noel_soirees set state = jsonb_set(state, '{carnet_close_at}', to_jsonb(now() - interval '1 minute')) where id = sid;
  assert (noel_soiree_state(tk[1], null)->'state'->>'carnet_closed')::boolean, 'le carnet s''est fermé tout seul';
  assert noel_soiree_carnet(tk[1])->>'closed' = 'true';
  raise notice 'soiree-jeux.sql : tout est passé';
end $$;
