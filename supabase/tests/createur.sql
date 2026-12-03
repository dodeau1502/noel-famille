-- Essai de la migration 2026-12-28-noel-createur sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f createur.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
reset role;
begin;
do $$
declare a bigint; b bigint; adm bigint; g bigint; ta text; tb text; tadm text; r jsonb;
begin
  insert into noel_members(name, login) values ('Crea A', 'crea-a') returning id into a;
  insert into noel_members(name, login) values ('Crea B', 'crea-b') returning id into b;
  insert into noel_members(name, login, is_admin) values ('Crea Adm', 'crea-adm', true) returning id into adm;
  insert into noel_groups(name) values ('Essai créateur') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, adm);
  ta := noel_new_session(a); tb := noel_new_session(b); tadm := noel_new_session(adm);

  -- 1. Réservé à l'administrateur
  assert noel_aura_save('faux', '{"a":"or"}')->>'error' = 'session';
  assert noel_aura_save(ta, '{"a":"or"}')->>'error' = 'denied', 'pas pour les autres';
  assert (select aura from noel_members where id = a) is null;

  -- 2. Valeurs fermées : clé, valeur, type
  assert noel_aura_save(tadm, '{"a":"licorne"}')->>'error' = 'invalid';
  assert noel_aura_save(tadm, '{"z":"or"}')->>'error' = 'invalid';
  assert noel_aura_save(tadm, '{"t":"<b>dieu</b>"}')->>'error' = 'invalid';
  assert noel_aura_save(tadm, '{"h":2}')->>'error' = 'invalid';
  assert noel_aura_save(tadm, '{"h":"1"}')->>'error' = 'invalid';
  assert noel_aura_save(tadm, '"or"')->>'error' = 'invalid';
  assert noel_aura_save(tadm, '{"a":"cosmos","t":"oracle","e":"portail","h":1,"x":1}')->>'ok' = 'true';
  assert (select aura from noel_members where id = adm) = '{"a":"cosmos","t":"oracle","e":"portail","h":1,"x":1}'::jsonb;

  -- 3. noel_faces : moi, et ceux qui partagent un groupe avec moi ; pas les autres
  assert (noel_faces(tadm)->'auras') ? adm::text, 'le mien';
  r := noel_faces(ta);
  assert r->'auras'->(adm::text)->>'a' = 'cosmos', r::text;
  assert not (noel_faces(tb)->'auras') ? adm::text, 'pas de groupe commun : rien';
  assert not ((noel_faces(ta)->'auras') ? a::text), 'seulement les administrateurs';

  -- 4. Tout éteindre
  assert noel_aura_save(tadm, '{}')->>'ok' = 'true';
  assert (select aura from noel_members where id = adm) is null;
  assert not (noel_faces(ta)->'auras') ? adm::text;
  assert noel_aura_save(tadm, null)->>'ok' = 'true';

  -- 5. Fond exclusif, badge du créateur
  assert noel_aura_save(tadm, '{"f":"constellation"}')->>'ok' = 'true';
  assert noel_aura_save(tadm, '{"f":"espace"}')->>'error' = 'invalid';
  assert noel_faces(ta)->'creators'->>(adm::text) = 'Crea Adm', 'badge visible du groupe';
  assert not ((noel_faces(tb)->'creators') ? adm::text), 'pas de groupe commun : pas de badge';
  assert not ((noel_faces(ta)->'creators') ? a::text);

  -- 6. Salle des machines : administrateur seul ; rien sur les cadeaux de sa propre liste (règle 1)
  assert noel_admin_stats(ta)->>'error' = 'denied';
  assert noel_admin_stats('faux')->>'error' = 'session';
  insert into noel_gifts(owner_id, title) values (adm, 'Idée de l''admin') returning id into g;
  r := noel_admin_stats(tadm);
  insert into noel_claims(gift_id, claimed_by) values (g, 'Crea A');
  assert (noel_admin_stats(tadm)->>'taken_week')::int = (r->>'taken_week')::int, 'prise sur SA liste : jamais comptée';
  insert into noel_gifts(owner_id, title) values (a, 'Idée de A') returning id into g;
  insert into noel_claims(gift_id, claimed_by) values (g, 'Crea B');
  assert (noel_admin_stats(tadm)->>'taken_week')::int = (r->>'taken_week')::int + 1, 'prise sur la liste d''un autre : comptée';
  r := noel_admin_stats(tadm);
  assert jsonb_path_exists(r->'people', '$[*] ? (@.name == "Crea A")'), r::text;
  assert not jsonb_path_exists(r->'people', '$[*] ? (@.name == "Crea Adm")'), 'pas soi-même';
  assert (r->>'ideas_week')::int >= 2;

  -- 7. Base fermée : la fonction de contrôle n'est pas appelable par la page
  assert not has_function_privilege('anon', 'noel_aura_clean(jsonb)', 'execute');
  assert has_function_privilege('anon', 'noel_aura_save(text,jsonb)', 'execute');
  assert has_function_privilege('anon', 'noel_admin_stats(text)', 'execute');
  raise notice 'createur.sql : tout est bon';
end $$;
rollback;
