-- Essai de la télécommande : écrans d'attente, annonce d'un jeu précis, programme qui se coche tout seul, double toucher.
-- À passer APRÈS les migrations 2027-01-29-noel-soiree et 2027-01-31-noel-soiree-plus sur une copie jetable. Échoue sans elles.
reset role;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; r jsonb; sid bigint; st jsonb; q bigint; prog text;
begin
  insert into noel_members(name, login, is_admin) values ('Te Chef', 'techef', true) returning id into boss; tb := noel_new_session(boss);
  for i in 1..5 loop insert into noel_members(name, login) values ('Te ' || i, 'tem' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m); end loop;
  insert into noel_groups(name) values ('Te TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  r := noel_soiree_setup(tb, grp, jsonb_build_object(
    'players', (select jsonb_agg(jsonb_build_object('label', chr(64 + n), 'members', jsonb_build_array('tem' || n))) from generate_series(1, 5) n),
    'program', '[{"key":"proche"},{"key":"repas"},{"key":"pareil"},{"key":"reveal"}]'::jsonb,
    'proche', '[{"q":"Un ?","answer":1},{"q":"Deux ?","answer":2},{"q":"Trois ?","answer":3}]'::jsonb,
    'pareil', '[{"q":"Un plat ?"},{"q":"Un film ?"}]'::jsonb,
    'missions', (select jsonb_agg(jsonb_build_object('text','M' || n,'public','P' || n,'level','moyen','decoy', n > 5)) from generate_series(1, 10) n)));
  select id into sid from noel_soirees where group_id = grp;
  perform noel_soiree_phase(tb, grp, 'soiree'); perform noel_soiree_assign_missions(tb, '"hasard"');

  -- écrans d'attente : administrateur seulement, listes fermées
  assert noel_soiree_control(tk[1], grp, 'screen', '{"screen":"attente","k":"pause"}')->>'error' = 'denied';
  assert noel_soiree_control(tb, grp, 'screen', '{"screen":"attente"}')->>'error' = 'invalid' and noel_soiree_control(tb, grp, 'screen', '{"screen":"attente","k":"zz"}')->>'error' = 'invalid'
     and noel_soiree_control(tb, grp, 'screen', '{"screen":"attente","k":"pause","mins":"x"}')->>'error' = 'invalid' and noel_soiree_control(tb, grp, 'screen', '{}')->>'error' = 'invalid'
     and noel_soiree_control(tb, grp, 'screen', '{"screen":"transition","key":"zz"}')->>'error' = 'invalid' and noel_soiree_control(tb, grp, 'screen', '{"screen":"podium","key":"proche"}')->>'error' = 'invalid';
  foreach prog in array array['debut','pause','cadeaux','fin','noir'] loop
    assert noel_soiree_control(tb, grp, 'screen', jsonb_build_object('screen', 'attente', 'k', prog))->>'ok' = 'true', prog;
    st := noel_soiree_state(tk[1], null)->'state'; assert st->>'screen' = 'attente' and st->'wait'->>'k' = prog and st->'wait'->>'until' is null, 'écran ' || st::text;
  end loop;
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"attente","k":"pause","mins":10}');
  assert (noel_soiree_state(tk[1], null)->'state'->'wait'->>'until')::timestamptz between now() + interval '9 minutes' and clock_timestamp() + interval '11 minutes', 'fin de la pause';

  -- annoncer un jeu précis, le commencer ; une pause coupe la question, qui revient ensuite
  assert noel_soiree_control(tb, grp, 'screen', '{"screen":"transition","key":"pareil"}')->>'ok' = 'true' and noel_soiree_state(tk[1], null)->'state'->>'next' = 'pareil';
  perform noel_soiree_control(tb, grp, 'open', '{"game":"proche"}');
  st := noel_soiree_state(tb, null)->'state'; q := (st->'game'->>'item')::bigint;
  assert st->>'screen' = 'game' and st->>'last' = 'proche' and st->'next' is null, 'jeu ouvert : ' || st::text;
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"attente","k":"pause"}');
  assert noel_soiree_state(tk[1], null)->'state'->'game' is null, 'les téléphones quittent la question';
  perform noel_soiree_control(tb, grp, 'open', '{"game":"proche"}');
  assert (noel_soiree_state(tb, null)->'state'->'game'->>'item')::bigint = q, 'la même question revient';

  -- double toucher : le second « Suivant » porte l'ancienne étape, il est refusé
  assert noel_soiree_control(tb, grp, 'next', jsonb_build_object('chain', true, 'step', 'main', 'item', q))->>'step' = 'answer';
  assert noel_soiree_control(tb, grp, 'next', jsonb_build_object('chain', true, 'step', 'main', 'item', q))->>'error' = 'closed';
  assert noel_soiree_state(tb, null)->'state'->'game'->>'step' = 'answer';

  -- le programme se coche : le jeu quitté, le repas, puis les révélations ; un jeu repris n'est plus coché
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"repas"}'); perform noel_soiree_control(tb, grp, 'open', '{"game":"pareil"}');
  select string_agg((e->>'key') || ':' || (e->>'done'), ' ' order by o) into prog from jsonb_array_elements(noel_soiree_state(tb, null)->'state'->'program') with ordinality t(e, o);
  assert prog = 'proche:true repas:true pareil:false reveal:false', prog;
  assert noel_soiree_control(tb, grp, 'undo')->>'ok' = 'true' and noel_soiree_state(tb, null)->'state'->>'last' = 'proche', 'annuler remet aussi le programme';
  perform noel_soiree_control(tb, grp, 'open', '{"game":"pareil"}'); perform noel_soiree_control(tb, grp, 'open', '{"game":"proche"}');
  assert noel_soiree_state(tb, null)->'state'->'program'->0->>'done' = 'false' and noel_soiree_state(tb, null)->'state'->'program'->2->>'done' = 'true';
  perform noel_soiree_control(tb, grp, 'reveal_begin');
  st := noel_soiree_state(tb, null)->'state';
  assert st->>'screen' = 'reveal' and st->'game' is null and st->'last' is null and st->>'revealed' = 'true' and st->'program'->3->>'done' = 'true', 'révélations : ' || st::text;
  -- la remise à zéro efface tout cela
  perform noel_soiree_reset(tb, grp, true);
  assert (select not (state ? 'last' or state ? 'revealed' or state ? 'wait' or state ? 'next') from noel_soirees where id = sid);
  assert not has_function_privilege('anon', 'public.noel_soiree_mark(bigint, text, boolean)', 'execute');
  raise notice 'soiree-tele.sql : tout est passé';
end $$;
