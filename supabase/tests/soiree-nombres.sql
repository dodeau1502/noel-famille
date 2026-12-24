-- Essai de deux jeux de la soirée : « Le plus proche » (un nombre) et « Tous pareil » (dire comme les autres).
-- À passer APRÈS les migrations 2027-01-29-noel-soiree et 2027-01-31-noel-soiree-plus sur une copie jetable. Échoue sans elles.
reset role;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; r jsonb; sid bigint; pid bigint[]; q1 bigint; q2 bigint; t1 bigint; a jsonb; g jsonb; k1 text; k2 text;
begin
  insert into noel_members(name, login, is_admin) values ('Nb Chef', 'nbchef', true) returning id into boss; tb := noel_new_session(boss);
  for i in 1..6 loop insert into noel_members(name, login) values ('Nb ' || i, 'nbm' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m); end loop;
  insert into noel_groups(name) values ('Nb TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  r := noel_soiree_setup(tb, grp, jsonb_build_object(
    'players', (select jsonb_agg(jsonb_build_object('label', chr(64 + n), 'members', jsonb_build_array('nbm' || n))) from generate_series(1, 6) n),
    'program', '[{"key":"proche"},{"key":"pareil","x2":true}]'::jsonb,
    'proche', '[{"q":"Combien de marches ?","unit":"marches","answer":1665,"fact":"ZZFAIT"},{"q":"Sans nombre"},{"q":"Et encore ?","answer":100}]'::jsonb,
    'pareil', '[{"q":"Un plat de Noël ?","groups":[["Bûche","gâteau roulé"],["Dinde","volaille"]]}]'::jsonb,
    'missions', (select jsonb_agg(jsonb_build_object('text','M' || n,'public','P' || n,'level','moyen','decoy', n > 6)) from generate_series(1, 11) n)));
  assert r->'problems' = '["le plus proche 2 : il manque la question ou le nombre"]'::jsonb, 'question incomplète signalée : ' || r::text;
  select id into sid from noel_soirees where group_id = grp;
  select array_agg(id order by label) into pid from noel_soiree_players where soiree_id = sid;
  assert (select state->'program'->0->>'title' from noel_soirees where id = sid) = 'Le plus proche';
  perform noel_soiree_phase(tb, grp, 'soiree');
  select id into q1 from noel_soiree_items where soiree_id = sid and game = 'proche' order by ord limit 1;
  select id into q2 from noel_soiree_items where soiree_id = sid and game = 'proche' order by ord desc limit 1;
  select id into t1 from noel_soiree_items where soiree_id = sid and game = 'pareil';
  assert (select payload->'choices' = '["Bûche","Dinde"]'::jsonb from noel_soiree_items where id = t1), 'réponses à toucher : par ordre alphabétique, sans les synonymes';

  -- Le plus proche
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', q1));
  update noel_soiree_players set last_seen = now();
  g := noel_soiree_state(tb, null)->'state'->'game';
  assert (g->>'left')::int = 6 and g->'in' = '[]'::jsonb and g->'payload'->>'unit' = 'marches', 'question posée : ' || g::text;
  assert noel_soiree_answer(tk[1], q1, 'main', '{"n":"douze"}')->>'error' = 'invalid' and noel_soiree_answer(tk[1], q1, 'main', '{"n":-4}')->>'error' = 'invalid' and noel_soiree_answer(tk[1], q1, 'main', '{}')->>'error' = 'invalid';
  assert noel_soiree_answer(tk[1], q1, 'main', '{"n":300}')->>'ok' = 'true';
  assert noel_soiree_answer(tk[1], q1, 'main', '{"n":1600}')->>'ok' = 'true', 'on peut changer d''avis';
  perform noel_soiree_answer(tk[2], q1, 'main', '{"n":1665}');
  perform noel_soiree_answer(tk[3], q1, 'main', '{"n":1730}');   -- même écart que A
  perform noel_soiree_answer(tk[4], q1, 'main', '{"n":5}');
  perform noel_soiree_answer(tk[5], q1, 'main', '{"n":900000}');
  a := noel_soiree_state(tk[6], null);
  assert (a->'state'->'game'->>'left')::int = 1 and jsonb_array_length(a->'state'->'game'->'in') = 5, 'qui a répondu';
  assert a::text !~ '1665|1600|1730|900000|ZZFAIT', 'ni la réponse ni celles des autres avant la fin : ' || a::text;
  assert noel_soiree_state(tk[1], null)->'state'->'game'->'mine'->>'n' = '1600.00' or (noel_soiree_state(tk[1], null)->'state'->'game'->'mine'->>'n')::numeric = 1600;
  update noel_soirees set state = jsonb_set(state, '{game,boost}', to_jsonb(array[pid[4]])) where id = sid;   -- D en remontée : +50 %
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'answer';
  g := noel_soiree_state(tk[1], null)->'state'->'game';
  assert g->'solution'->>'answer' = '1665' and g->'solution'->>'fact' = 'ZZFAIT' and jsonb_array_length(g->'solution'->'rows') = 5, 'révélation : ' || g::text;
  assert (g->'pts'->>pid[2]::text)::int = 15 and (g->'pts'->>pid[1]::text)::int = 7 and (g->'pts'->>pid[3]::text)::int = 7, 'pile : 15 ; même écart : mêmes points : ' || (g->'pts')::text;
  assert (g->'pts'->>pid[4]::text)::int = 4 and g->'pts'->>pid[5]::text is null, 'quatrième : 3, + 1 de remontée ; cinquième : rien';
  assert (g->>'my_points')::int = 7 and (g->'mine'->>'rank')::int = 2, 'mes points et ma place';
  assert noel_soiree_answer(tk[6], q1, 'main', '{"n":3}')->>'error' = 'closed';
  -- annuler la révélation reprend les points
  assert noel_soiree_control(tb, grp, 'undo')->>'ok' = 'true', 'annuler';
  assert not exists (select 1 from noel_soiree_points where item_id = q1), 'annuler reprend les points';
  assert noel_soiree_state(tk[1], null)->'state'->'game'->'solution' is null;
  perform noel_soiree_control(tb, grp, 'next');
  assert (select sum(delta) from noel_soiree_points where item_id = q1) = 33, 'mêmes points une seconde fois';
  assert noel_soiree_control(tb, grp, 'next', '{"chain":true}')->>'step' = 'main', 'la question suivante s''enchaîne';
  assert (noel_soiree_state(tb, null)->'state'->'game'->>'item')::bigint = q2;
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'answer', 'personne n''a répondu : pas d''erreur';
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'done';
  assert (select (state->'program'->0->>'done')::boolean from noel_soirees where id = sid), 'jeu terminé';

  -- Tous pareil (×2 dans le programme)
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', t1));
  assert noel_soiree_answer(tk[1], t1, 'main', '{"text":"  !! "}')->>'error' = 'invalid';
  perform noel_soiree_answer(tk[1], t1, 'main', '{"text":"la buche"}');
  perform noel_soiree_answer(tk[2], t1, 'main', '{"text":"Bûches au chocolat"}');
  perform noel_soiree_answer(tk[3], t1, 'main', '{"text":"gateau roulé"}');
  perform noel_soiree_answer(tk[4], t1, 'main', '{"text":"huîtres"}');
  perform noel_soiree_answer(tk[5], t1, 'main', '{"text":"des huitre"}');
  perform noel_soiree_answer(tk[6], t1, 'main', '{"text":"foie gras"}');
  a := noel_soiree_state(tk[6], null);
  assert (a #- '{state,game,payload,choices}')::text !~* 'buche|bûche|hu[iî]tre|dinde|roul', 'rien des autres avant la fin : ' || a::text;
  assert noel_soiree_control(tb, grp, 'merge', '{"from":"a","to":"b"}')->>'error' = 'invalid', 'pas de regroupement avant la révélation';
  perform noel_soiree_control(tb, grp, 'next');
  g := noel_soiree_state(tk[6], null)->'state'->'game';
  assert jsonb_array_length(g->'groups') = 3 and g->'groups'->0->>'label' = 'Bûche' and jsonb_array_length(g->'groups'->0->'players') = 3
     and jsonb_array_length(g->'groups'->1->'players') = 2 and g->'groups'->1->>'label' ilike '%hu%tre%', 'trois groupes : ' || (g->'groups')::text;
  assert (g->'pts'->>pid[1]::text)::int = 12 and (g->'pts'->>pid[4]::text)::int = 8 + coalesce((select sum(delta) from noel_soiree_points where item_id = t1 and player_id = pid[4] and kind = 'remontee'), 0)
     and g->'pts'->>pid[6]::text is null, 'points : 2 par personne, doublés, rien si seul : ' || (g->'pts')::text;
  -- l'animateur réunit deux groupes, puis revient en arrière
  a := noel_soiree_admin_view(tb)->'state'->'game'->'groups'; k1 := a->2->>'k'; k2 := a->1->>'k';
  assert noel_soiree_control(tb, grp, 'merge', jsonb_build_object('from', k1, 'to', k2))->>'ok' = 'true';
  g := noel_soiree_state(tb, null)->'state'->'game';
  assert jsonb_array_length(g->'groups') = 2 and jsonb_array_length(g->'groups'->1->'players') = 3 and (g->'pts'->>pid[6]::text)::int >= 12, 'groupes réunis, points refaits : ' || g::text;
  assert noel_soiree_control(tb, grp, 'regroup')->>'ok' = 'true' and jsonb_array_length(noel_soiree_state(tb, null)->'state'->'game'->'groups') = 3, 'regroupement automatique';
  assert not exists (select 1 from noel_soiree_points where item_id = t1 and player_id = pid[6]), 'seul de nouveau : plus de points';
  assert noel_soiree_control(tb, grp, 'hide_group', jsonb_build_object('k', k1))->>'ok' = 'true' and noel_soiree_state(tk[1], null)::text !~* 'foie', 'mot caché';
  assert noel_soiree_state(tk[1], null)->'state'->'game'->'groups'->0->'k' is null;
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'done';
  -- deux groupes qui se ressemblent peu ne sont pas mélangés
  assert not noel_soiree_same(noel_soiree_key('Père Noël'), noel_soiree_key('Mère Noël')) and noel_soiree_same(noel_soiree_key('Père Noel'), noel_soiree_key('le pere noël'));
  assert noel_soiree_same(noel_soiree_key('Chocolats'), noel_soiree_key('chocolta')) = false and noel_soiree_same(noel_soiree_key('Champagne'), noel_soiree_key('champange'));
  assert noel_soiree_same(noel_soiree_key('des dindes'), noel_soiree_key('Dinde aux marrons')) and not noel_soiree_same(noel_soiree_key('chocolat'), noel_soiree_key('bûche au chocolat')) and noel_soiree_key('le') <> '';
  assert noel_soiree_same(noel_soiree_key('foi gras'), noel_soiree_key('Foie gras')) and not noel_soiree_same(noel_soiree_key('vin blanc'), noel_soiree_key('pain blanc'));
  raise notice 'soiree-nombres.sql : tout est passé';
end $$;
