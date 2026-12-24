-- Essai de la migration 2027-02-06-noel-soiree-carnet sur une COPIE jetable (jamais la production). Échoue sans elle.
reset role;
begin;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; k int; vv bigint; grp bigint; tb text; tk text[] := '{}'; r jsonb; sid bigint; pid bigint[] := '{}'; seen bigint[]; cur bigint; sc int; tot int; idx int;
begin
  insert into noel_members(name, login, is_admin) values ('Ca Chef', 'cachef', true) returning id into boss; tb := noel_new_session(boss);
  for i in 1..5 loop insert into noel_members(name, login) values ('Ca ' || i, 'cam' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m); end loop;
  insert into noel_groups(name) values ('Ca TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  r := noel_soiree_setup(tb, grp, jsonb_build_object(
    'players', (select jsonb_agg(jsonb_build_object('label', chr(64 + n), 'members', jsonb_build_array('cam' || n))) from generate_series(1, 5) n),
    'levels', '{"cam1":"facile"}'::jsonb, 'program', '[{"key":"qdlf"},{"key":"reveal"}]'::jsonb, 'qdlf', '["Qui ?"]'::jsonb,
    'missions', (select jsonb_agg(jsonb_build_object('text', case when n = 1 then 'FACILE 1' else 'SECRET ' || n end, 'public', 'Pub ' || n, 'level', case when n = 1 then 'facile' else 'moyen' end, 'decoy', n > 6)) from generate_series(1, 8) n)));
  select id into sid from noel_soirees where group_id = grp; assert sid is not null, r::text;
  perform noel_soiree_phase(tb, grp, 'soiree');
  for i in 1..5 loop pid := pid || (noel_soiree_state(tk[i])#>>'{me,player}')::bigint; end loop;
  assert noel_soiree_assign_missions(tb, '"hasard"')->>'assigned' = '5';
  assert noel_soiree_mission(tk[1])->>'text' = 'FACILE 1', 'chacun son niveau';

  -- Missions ajoutées en pleine soirée : rien d'effacé, pas de doublon
  assert noel_soiree_missions_add(tk[1], grp, '[]')->>'error' = 'denied';
  assert noel_soiree_missions_add(tb, grp, '[{"text":""}]')->>'error' = 'invalid';
  r := noel_soiree_missions_add(tb, grp, '[{"text":"FACILE 2","level":"facile"},{"text":"FACILE 3","level":"facile"},{"text":"SECRET 2"},{"text":"NEUVE {cible}"},{"text":"NEUVE {cible}"}]');
  assert r->>'added' = '3', r::text;
  perform noel_soiree_missions_add(tb, grp, (select jsonb_agg(jsonb_build_object('text', 'NEUVE ' || n)) from generate_series(1, 8) n));
  assert (select count(*) from noel_soiree_assign a join noel_soiree_players p on p.id = a.player_id where p.soiree_id = sid) = 5, 'les missions données restent';

  -- Deux changements, jamais une mission déjà quittée, jamais celle d'un autre
  assert noel_soiree_mission(tk[1])->>'left' = '2';
  r := noel_soiree_mission_change(tk[1], 2); assert r->>'left' = '1' and r->>'text' in ('FACILE 2', 'FACILE 3'), r::text;
  assert noel_soiree_mission_change(tk[1], 2)->>'text' = r->>'text', 'envoi répété : aucun changement en plus';
  r := noel_soiree_mission_change(tk[1], 1); assert r->>'left' = '0' and r->>'text' like 'FACILE%' and r->>'text' <> 'FACILE 1', r::text;
  assert noel_soiree_mission_change(tk[1], 0)->>'error' = 'limit', 'deux fois, pas trois';
  for i in 2..5 loop
    seen := '{}';
    for k in reverse 2..1 loop
      select mission_id into cur from noel_soiree_assign where player_id = pid[i]; seen := seen || cur;
      r := noel_soiree_mission_change(tk[i], k); assert r ? 'ok' and r->>'text' not like '%{cible}%', r::text;
      select mission_id into cur from noel_soiree_assign where player_id = pid[i]; assert not cur = any(seen), 'jamais en arrière';
    end loop;
  end loop;
  assert (select count(distinct mission_id) from noel_soiree_assign where player_id = any(pid)) = 5, 'cinq missions différentes';
  -- le changement fait par l'animateur ne revient pas en arrière non plus, et ne coûte rien
  for k in 1..20 loop
    exit when noel_soiree_replace_mission(tb, pid[2]) ? 'error';
    select mission_id into cur from noel_soiree_assign where player_id = pid[2]; assert not exists (select 1 from noel_soiree_mission_past where player_id = pid[2] and mission_id = cur), 'jamais en arrière';
  end loop;
  assert (select replaced from noel_soiree_assign where player_id = pid[2]) > 0 and noel_soiree_mission(tk[2])->>'left' = '0';

  -- Carnet : aucune mission envoyée, texte libre, seulement le sien
  r := noel_soiree_carnet(tk[3]);
  assert not r ? 'missions' and r::text not like '%Pub %' and r::text not like '%SECRET%', 'aucune mission dans le carnet';
  assert noel_soiree_note(tk[3], pid[4], '  Il parle tout seul <b>☃️</b>  ')->>'ok' = 'true';
  assert noel_soiree_carnet(tk[3])#>>'{notes,0,text}' = 'Il parle tout seul <b>☃️</b>';
  assert noel_soiree_carnet(tk[4])->'notes' = '[]'::jsonb and noel_soiree_state(tk[4])::text not like '%parle tout seul%', 'les autres ne lisent rien';
  assert noel_soiree_note(tk[3], pid[3], 'x')->>'error' = 'invalid' and noel_soiree_note(tk[3], pid[4], repeat('x', 501))->>'error' = 'invalid';
  assert noel_soiree_note(tk[2], pid[4], 'x')->>'ok' = 'true' and noel_soiree_note(tk[2], pid[4], ' ')->>'ok' = 'true' and noel_soiree_carnet(tk[2])->'notes' = '[]'::jsonb, 'vidé = effacé';
  perform noel_soiree_note(tk[5], pid[4], 'Au hasard');
  assert noel_soiree_state(tb)->>'guesses' = '2';
  assert noel_soiree_judge(tk[3], pid[3], pid[4], true)->>'error' = 'denied' and noel_soiree_judge(tb, pid[2], pid[4], true)->>'error' = 'invalid';
  assert noel_soiree_judge(tb, pid[3], pid[4], true)->>'ok' = 'true' and not exists (select 1 from noel_soiree_points where kind = 'carnet'), 'pas de points avant la fermeture';
  perform noel_soiree_note(tk[3], pid[4], 'Autre idée');
  assert not (select ok from noel_soiree_notes where guesser_id = pid[3]), 'texte changé : à relire';

  -- Révélations : validé pendant, points à la bonne étape, annulation et correction
  -- +30 dès « C'est fait », une seule fois, repris si on s'est trompé, gardés après « Annuler », la mission changée ou la fermeture
  vv := (select v from noel_soirees where id = sid);
  perform noel_soiree_mission_done(tk[4], true, null); perform noel_soiree_mission_done(tk[4], true, 'encore');
  assert noel_soiree_score(pid[4]) = 30 and (select count(*) from noel_soiree_points where kind = 'mission') = 1, 'trente points, une fois';
  assert (select v from noel_soirees where id = sid) > vv and (select (b->>'score')::int from jsonb_array_elements(noel_soiree_state(tk[1])->'board') b where (b->>'player')::bigint = pid[4]) = 30, 'au classement de tous';
  assert noel_soiree_state(tk[1])::text not like '%SECRET%' and noel_soiree_state(tk[1])::text not like '%NEUVE%', 'jamais la mission';
  perform noel_soiree_mission_done(tk[4], false, null); assert noel_soiree_score(pid[4]) = 0, 'je me suis trompé';
  perform noel_soiree_mission_done(tk[5], true, null); perform noel_soiree_replace_mission(tb, pid[5]);
  assert noel_soiree_score(pid[5]) = case when (select done_at is null from noel_soiree_assign where player_id = pid[5]) then 0 else 30 end, 'mission remplacée';
  perform noel_soiree_mission_done(tk[5], false, null);
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"classement"}');
  perform noel_soiree_mission_done(tk[4], true, null);
  assert noel_soiree_control(tb, grp, 'undo')->>'ok' = 'true' and noel_soiree_score(pid[4]) = 30, 'annuler un écran ne reprend pas la mission';
  assert noel_soiree_mission_change(tk[4], 0)->>'error' = 'invalid', 'mission faite : on ne change plus';
  perform noel_soiree_control(tb, grp, 'reveal_begin');
  assert noel_soiree_score(pid[4]) = 30, 'toujours trente, pas soixante';
  assert noel_soiree_note(tk[3], pid[4], 'tard')->>'error' = 'closed' and noel_soiree_mission_change(tk[3], 0)->>'error' = 'closed';
  for i in 1..20 loop
    exit when noel_soiree_state(tb)#>>'{state,reveal,player}' = pid[4]::text and noel_soiree_state(tb)#>>'{state,reveal,stage}' = 'result';
    perform noel_soiree_control(tb, grp, 'reveal_next');
  end loop;
  assert noel_soiree_score(pid[4]) = 30 and noel_soiree_score(pid[3]) = 0;
  assert noel_soiree_judge(tb, pid[3], pid[4], true)->>'ok' = 'true' and noel_soiree_score(pid[3]) = 0, 'validé, encore caché';
  perform noel_soiree_control(tb, grp, 'reveal_next');
  assert noel_soiree_state(tk[1])#>'{state,reveal,detectives}' = jsonb_build_array(pid[3]) and noel_soiree_score(pid[3]) = 8 and noel_soiree_score(pid[4]) = 30, 'démasqué : +8, pas de +15';
  perform noel_soiree_judge(tb, pid[3], pid[4], false);
  assert noel_soiree_score(pid[3]) = 0 and noel_soiree_score(pid[4]) = 45, 'corrigé en direct : +15';
  perform noel_soiree_judge(tb, pid[3], pid[4], true);
  perform noel_soiree_control(tb, grp, 'undo');
  assert noel_soiree_state(tb)#>>'{state,reveal,stage}' = 'result' and noel_soiree_score(pid[3]) = 0 and noel_soiree_score(pid[4]) = 30, 'annulé : de nouveau caché';
  assert exists (select 1 from noel_soiree_points where kind = 'carnet' and hidden), 'mais pas perdu';
  for i in 1..20 loop exit when noel_soiree_control(tb, grp, 'reveal_next')->>'end' = 'true'; end loop;
  assert noel_soiree_score(pid[3]) = 8 and noel_soiree_score(pid[4]) = 30 and not exists (select 1 from noel_soiree_points where hidden);
  perform noel_soiree_judge(tb, pid[5], pid[4], true);
  assert noel_soiree_score(pid[5]) = 8, 'validé après coup : compte aussitôt';

  assert jsonb_array_length(noel_soiree_admin_view(tb)->'notes') = 2 and noel_soiree_admin_view(tk[1])->>'error' = 'denied';
  perform noel_soiree_reset(tb, grp, true);
  assert not exists (select 1 from noel_soiree_notes) and not exists (select 1 from noel_soiree_mission_past where player_id = any(pid)) and not exists (select 1 from noel_soiree_assign where player_id = any(pid) and changes > 0), 'remise à zéro';
  assert not has_table_privilege('anon', 'noel_soiree_notes', 'select') and not has_function_privilege('anon', 'noel_soiree_mission_swap(bigint,bigint)', 'execute')
     and not has_function_privilege('anon', 'noel_soiree_control_plus(text,bigint,text,jsonb)', 'execute') and not has_function_privilege('anon', 'noel_soiree_admin_view_base(text)', 'execute'), 'outils internes fermés';
  raise notice 'carnet libre et changements de mission : tout passe';
end $$;
rollback;
