-- Essai de la migration 2027-01-15-noel-messages sur une COPIE jetable (jamais sur la production).
reset role;
do $$
declare adm bigint; a bigint; b bigint; tadm text; ta text; tb text; r jsonb; m1 bigint; m2 bigint;
begin
  insert into noel_members(name, login, is_admin) values ('Msg Adm', 'msg-adm', true) returning id into adm;
  insert into noel_members(name, login, beta) values ('Msg Testeur', 'msg-testeur', true) returning id into a;
  insert into noel_members(name, login) values ('Msg Autre', 'msg-autre') returning id into b;
  tadm := noel_new_session(adm); ta := noel_new_session(a); tb := noel_new_session(b);

  -- 1. Écrire : administrateur seulement, 1 à 500 caractères, retours à la ligne permis
  assert noel_message_send('x', 'Coucou')->>'error' = 'session';
  assert noel_message_send(ta, 'Coucou')->>'error' = 'denied', 'un bêta-testeur n''écrit pas';
  assert noel_message_send(tadm, E'  \n ')->>'error' = 'invalid', 'vide';
  assert noel_message_send(tadm, repeat('x', 501))->>'error' = 'invalid', 'trop long';
  assert noel_message_send(tadm, 'bon' || chr(7) || 'jour')->>'error' = 'invalid', 'caractère de contrôle';
  r := noel_message_send(tadm, E'  Salut les testeurs !\r\nMerci de votre aide.\n');
  assert r->>'ok' = 'true', 'envoi ' || r::text; m1 := (r->>'id')::bigint;
  m2 := (noel_message_send(tadm, 'Deuxième')->>'id')::bigint;

  -- 2. Lire : le bêta-testeur oui (plus ancien d'abord), les autres rien
  r := noel_messages(ta);
  assert (r->'list'->0->>'id')::bigint = m1 and (r->'list'->1->>'id')::bigint = m2, 'ordre : ' || r::text;
  assert r->'list'->0->>'body' = E'Salut les testeurs !\nMerci de votre aide.' and r->'list'->0->>'by' = 'Msg Adm', 'texte nettoyé : ' || r::text;
  assert r->'testers' is null, 'les prénoms des testeurs : administrateur seulement';
  assert jsonb_array_length(noel_messages(tb)->'list') = 0, 'pas bêta-testeur : rien';
  assert noel_messages('x')->>'error' = 'session';
  assert noel_messages(tadm)->'testers' ? 'Msg Testeur' and not noel_messages(tadm)->'testers' ? 'Msg Autre';

  -- 3. Retirer : administrateur seulement ; gardé en base
  assert noel_message_remove(ta, m1)->>'error' = 'denied';
  assert noel_message_remove(tadm, 999999)->>'error' = 'invalid';
  assert noel_message_remove(tadm, m1)->>'ok' = 'true';
  assert not exists (select 1 from jsonb_array_elements(noel_messages(ta)->'list') x where (x->>'id')::bigint = m1), 'retiré : plus montré';
  assert exists (select 1 from noel_messages where id = m1 and removed_at is not null), 'gardé en base';

  -- 4. Table fermée, jamais effacée
  assert not has_table_privilege('anon', 'public.noel_messages', 'select') and not has_table_privilege('authenticated', 'public.noel_messages', 'select'), 'table fermée';
  assert has_function_privilege('anon', 'public.noel_messages(text)', 'execute');
  begin delete from noel_messages where id = m2; assert false, 'delete accepté'; exception when others then assert sqlerrm not like 'delete accepté', 'delete refusé'; end;
end $$;
