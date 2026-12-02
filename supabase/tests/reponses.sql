-- Essai de la migration 2026-12-20-noel-reponses sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f reponses.sql
reset role;
do $$
declare adm bigint; a bigint; b bigint; ta text; tb text; tadm text; s1 bigint; r jsonb;
begin
  insert into noel_members(name, login, is_admin) values ('Rép Admin', 'rep-admin', true) returning id into adm;
  insert into noel_members(name, login) values ('Rép A', 'rep-a') returning id into a;
  insert into noel_members(name, login) values ('Rép B', 'rep-b') returning id into b;
  ta := noel_new_session(a); tb := noel_new_session(b); tadm := noel_new_session(adm);

  assert noel_suggest(ta, 'Une idée de A')->>'ok' = 'true';
  assert noel_suggest(tb, 'Une idée de B')->>'ok' = 'true';
  select id into s1 from noel_suggestions where member_id = a;

  -- 1. Chacun ne voit que les siennes, sans réponse au départ
  r := noel_my_suggestions(ta)->'suggestions';
  assert jsonb_array_length(r) = 1 and r->0->>'body' = 'Une idée de A' and r->0->'reply' = 'null'::jsonb;
  assert jsonb_array_length(noel_my_suggestions(tb)->'suggestions') = 1;
  assert noel_my_suggestions('mauvais')->>'error' = 'session';

  -- 2. Seul l'administrateur répond ; la réponse marque lu
  assert noel_suggestion_reply(ta, s1, 'Non')->>'error' = 'denied';
  assert noel_suggestion_reply(tadm, s1, repeat('x', 1001))->>'error' = 'invalid';
  assert noel_suggestion_reply(tadm, -1, 'Oui')->>'error' = 'invalid';
  assert noel_suggestion_reply(tadm, s1, '  Bonne idée, c''est fait !  ')->>'ok' = 'true';
  assert (select done_at is not null and reply = 'Bonne idée, c''est fait !' and replied_at is not null from noel_suggestions where id = s1);
  r := noel_my_suggestions(ta)->'suggestions'->0;
  assert r->>'reply' = 'Bonne idée, c''est fait !' and r->>'replied' is not null;
  assert noel_my_suggestions(tb)->'suggestions'->0->'reply' = 'null'::jsonb, 'B voit la réponse faite à A';
  assert (select x->>'reply' from jsonb_array_elements(noel_suggestions(tadm)->'suggestions') x where (x->>'id')::bigint = s1) = 'Bonne idée, c''est fait !';

  -- 3. Effacer la réponse (texte vide) : plus de réponse, reste lue ; la ligne n'est jamais effacée
  assert noel_suggestion_reply(tadm, s1, '')->>'ok' = 'true';
  assert (select reply is null and replied_at is null and done_at is not null from noel_suggestions where id = s1);
  raise notice 'reponses : tous les essais passent';
end $$;
