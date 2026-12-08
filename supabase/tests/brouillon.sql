-- Essai de la migration 2027-01-21-noel-brouillon sur une COPIE jetable (jamais sur la production).
reset role;
do $$
declare a bigint; b bigint; boss bigint; kid bigint; ta text; tb text; tz text; r jsonb; n int; j int;
begin
  insert into noel_members(name, login) values ('Brouillon A', 'brou-a') returning id into a;
  insert into noel_members(name, login) values ('Brouillon B', 'brou-b') returning id into b;
  insert into noel_members(name, login, is_admin) values ('Brouillon Chef', 'brou-chef', true) returning id into boss;
  insert into noel_members(name, login) values ('Brouillon Kid', 'brou-kid') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  ta := noel_new_session(a); tb := noel_new_session(b); tz := noel_new_session(boss);

  assert noel_private_note('x')->>'error' = 'session';
  assert noel_private_note_save('x', null, 'a')->>'error' = 'session';
  -- Rien encore : texte vide
  r := noel_private_note(ta); assert r->>'ok' = 'true' and r->>'text' = '', r::text;

  r := noel_private_note_save(ta, null, E'Station d''accueil (~25 € à 38 €)\n\nRuban LED COB');
  assert r->>'ok' = 'true', r::text;
  assert noel_private_note(ta)->>'text' like 'Station d''accueil%Ruban LED COB';
  assert noel_private_note(ta, a)->>'text' like 'Station%';

  -- Personne d'autre : ni la famille, ni l'administrateur
  assert noel_private_note(tb, a)->>'error' = 'denied';
  assert noel_private_note(tz, a)->>'error' = 'denied', 'pas même l''administrateur';
  assert noel_private_note_save(tb, a, 'pirate')->>'error' = 'denied';
  assert noel_private_note_save(tz, a, 'pirate')->>'error' = 'denied';
  assert noel_private_note(ta)->>'text' not like '%pirate%';
  -- Chacun le sien
  assert noel_private_note(tb)->>'text' = '';

  -- Longueur
  assert noel_private_note_save(ta, null, repeat('x', 5001))->>'error' = 'invalid';
  assert noel_private_note_save(ta, null, repeat('x', 5000))->>'ok' = 'true';

  -- Même texte : rien de journalisé
  select count(*) into j from noel_journal where tbl = 'noel_private_notes';
  assert noel_private_note_save(ta, null, repeat('x', 5000))->>'ok' = 'true';
  assert (select count(*) from noel_journal where tbl = 'noel_private_notes') = j, 'même texte journalisé';

  -- Vide : la ligne reste
  assert noel_private_note_save(ta, null, '')->>'ok' = 'true';
  assert (select count(*) = 1 from noel_private_notes where owner_id = a and body = '');
  assert exists (select 1 from noel_journal where tbl = 'noel_private_notes' and data->>'body' = repeat('x', 5000)), 'texte d''avant journalisé';

  -- Profil enfant : qui le gère
  assert noel_private_note_save(ta, kid, 'Puzzle')->>'ok' = 'true';
  assert noel_private_note(ta, kid)->>'text' = 'Puzzle';
  assert noel_private_note(tb, kid)->>'error' = 'denied';

  -- Plafond par heure
  update noel_private_notes set saves = 600, hour_at = now() where owner_id = b;
  if not found then insert into noel_private_notes(owner_id, saves) values (b, 600); end if;
  assert noel_private_note_save(tb, null, 'trop')->>'error' = 'throttled';
  update noel_private_notes set hour_at = now() - interval '2 hours' where owner_id = b;
  assert noel_private_note_save(tb, null, 'ça repart')->>'ok' = 'true';
  assert (select saves = 1 from noel_private_notes where owner_id = b);

  -- Jamais effacé, base fermée
  begin delete from noel_private_notes where owner_id = a; assert false, 'delete permis'; exception when raise_exception then null; end;
  assert not has_table_privilege('anon', 'public.noel_private_notes', 'select');
  assert not has_table_privilege('authenticated', 'public.noel_private_notes', 'update');
  assert has_function_privilege('anon', 'public.noel_private_note_save(text,bigint,text)', 'execute');
  raise notice 'brouillon : OK';
end $$;
