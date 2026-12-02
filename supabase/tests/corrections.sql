-- Essai de la migration 2026-12-19-noel-corrections sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f corrections.sql
reset role;
do $$
declare papa bigint; maman bigint; leo bigint; b bigint; tp text; tm text; tb text; g bigint; i int; r jsonb;
        ph1 text := repeat('a1', 12); ph2 text := repeat('b2', 12); ph3 text := repeat('c3', 12);
begin
  insert into noel_members(name, login) values ('Corr Papa', 'corr-papa') returning id into papa;
  insert into noel_members(name, login) values ('Corr Maman', 'corr-maman') returning id into maman;
  insert into noel_members(name, login) values ('Corr Léo', 'corr-leo') returning id into leo;
  insert into noel_members(name, login) values ('Corr B', 'corr-b') returning id into b;
  insert into noel_member_managers(child_id, manager_id) values (leo, papa), (leo, maman);
  insert into noel_groups(name) values ('Essai corrections') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, papa), (g, b);
  tp := noel_new_session(papa); tm := noel_new_session(maman); tb := noel_new_session(b);
  insert into noel_photos(id, member_id, data) values (ph1, papa, decode(repeat('ff', 200), 'hex')),
                                                     (ph2, papa, decode(repeat('ff', 200), 'hex')),
                                                     (ph3, maman, decode(repeat('ff', 200), 'hex'));

  -- 1. Papa met une couverture et un sticker photo sur la liste de Léo ; Maman change la fiche : accepté, photos gardées
  assert noel_style_save(tp, leo, jsonb_build_object('c', 'rouge', 'cv', ph1, 's', jsonb_build_array(jsonb_build_object('k', 'i', 'i', ph2, 'x', 10, 'y', 10, 'z', 2))))->>'ok' = 'true';
  r := (select style from noel_members where id = leo);
  assert noel_style_save(tm, leo, r || '{"tc":"bleu"}')->>'ok' = 'true', 'co-gestionnaire refusé à cause de la photo de l''autre';
  r := (select style from noel_members where id = leo);
  assert r->>'tc' = 'bleu' and r->>'cv' = ph1 and r->'s'->0->>'i' = ph2;
  -- Maman ajoute SA photo : accepté ; une photo de Papa qui n'est pas déjà sur la liste : refusé
  assert noel_style_save(tm, leo, r || jsonb_build_object('cv', ph3))->>'ok' = 'true';
  assert noel_style_save(tm, leo, (select style from noel_members where id = leo) || jsonb_build_object('cv', ph2))->>'ok' = 'true', 'ph2 est déjà un sticker de la liste';
  assert noel_style_save(tm, leo, jsonb_build_object('cv', ph1))->>'error' = 'invalid', 'photo d''un autre, plus sur la liste';
  -- Sa propre liste : la photo d'un autre reste refusée
  assert noel_style_save(tb, null, jsonb_build_object('cv', ph1))->>'error' = 'invalid';

  -- 2. Plafond de 100 : les cadeaux « Déjà reçus » ne comptent pas
  for i in 1..100 loop
    perform noel_gift_save(tb, null, 'Idée ' || i, null, null, null, null, null, null, null, false);
  end loop;
  assert noel_gift_save(tb, null, 'Idée 101', null, null, null, null, null, null, null, false)->>'error' = 'full';
  update noel_gifts set received_at = now() where owner_id = b and title in ('Idée 1', 'Idée 2');
  assert noel_gift_save(tb, null, 'Idée 101', null, null, null, null, null, null, null, false)->>'ok' = 'true', 'les reçus comptent encore';
  assert noel_gift_save(tb, null, 'Idée 102', null, null, null, null, null, null, null, false)->>'ok' = 'true';
  assert noel_gift_save(tb, null, 'Idée 103', null, null, null, null, null, null, null, false)->>'error' = 'full';

  -- 3. « Je l'ai déjà reçu » pendant que Papa l'offre : il le voit dans J'offre (received), et peut le retirer
  select id into g from noel_gifts where owner_id = b and title = 'Idée 50';
  assert noel_take(tp, g)->>'ok' = 'true';
  assert noel_gift_received(tb, g)->>'ok' = 'true';
  r := (select x from jsonb_array_elements(noel_home(tp)->'offering') x where (x->>'id')::bigint = g);
  assert r is not null and r->>'received' = 'true', 'disparu de J''offre sans prévenir';
  assert noel_release(tp, g)->>'ok' = 'true';
  assert not exists (select 1 from jsonb_array_elements(noel_home(tp)->'offering') x where (x->>'id')::bigint = g);
  assert noel_received(g) is not null, 'toujours dans « Déjà reçus » du propriétaire';
  raise notice 'corrections : tous les essais passent';
end $$;
