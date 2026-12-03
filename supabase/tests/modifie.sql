-- Essai de la migration 2026-12-30-noel-modifie sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f modifie.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare a bigint; b bigint; grp bigint; g1 bigint; g2 bigint; ta text; tb text; r jsonb; it jsonb;
begin
  insert into noel_members(name, login) values ('Mod A', 'mod-a') returning id into a;
  insert into noel_members(name, login) values ('Mod B', 'mod-b') returning id into b;
  insert into noel_groups(name) values ('Groupe modifié') returning id into grp;
  insert into noel_group_members values (grp, a), (grp, b);
  ta := noel_new_session(a); tb := noel_new_session(b);

  r := noel_gift_save(ta, null, 'Pull bleu', 'https://shop.fr/pull', 'M', null, 'Col rond', null, 39, 'shop.fr', false);
  g1 := (r->>'id')::bigint;
  r := noel_gift_save(ta, null, 'Livre', null, null, null, null, null, null, null, false);
  g2 := (r->>'id')::bigint;
  -- Modifié AVANT la prise : ne compte pas
  assert noel_gift_save(ta, g1, 'Pull bleu marine', 'https://shop.fr/pull', 'M', null, 'Col rond', null, 39, 'shop.fr', false)->>'ok' = 'true';
  assert noel_take(tb, g1)->>'ok' = 'true';
  assert noel_take(tb, g2)->>'ok' = 'true';
  -- Dans une seule transaction now() ne bouge pas : la prise est reculée d'une minute, le journal d'avant aussi
  update noel_claims set claimed_at = now() - interval '1 minute' where member_id = b;
  update noel_gifts set changed_at = now() - interval '2 minutes' where id = g1;
  update noel_journal set at = now() - interval '2 minutes' where tbl = 'noel_gifts' and data->>'id' = g1::text;
  select x into it from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g1;
  assert it->>'changed' = 'false' and it->'was' = 'null'::jsonb, it::text;

  -- 1. Nom, taille, précisions, prix changés après la prise : les anciennes valeurs (celles du moment de la prise)
  assert noel_gift_save(ta, g1, 'Pull vert', 'https://shop.fr/pull', 'L', 'Vert', null, null, 45, 'shop.fr', false)->>'ok' = 'true';
  -- Seconde modification : on compare toujours à l'état du moment de la prise
  assert noel_gift_save(ta, g1, 'Pull vert', 'https://shop.fr/pull2', 'L', 'Vert', null, null, 45, 'shop.fr', false)->>'ok' = 'true';
  select x into it from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g1;
  assert it->>'changed' = 'true', it::text;
  assert it->'was' = '{"title": ["Pull bleu marine", "Pull vert"], "size": ["M", "L"], "color": ["", "Vert"], "note": ["Col rond", ""], "price": [39, 45], "url": ["https://shop.fr/pull", "https://shop.fr/pull2"]}'::jsonb, it::text;

  -- 2. Cadeau jamais modifié : ni changed, ni was ; prix ajouté seul : pas une modification
  select x into it from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g2;
  assert it->>'changed' = 'false' and it->'was' = 'null'::jsonb, it::text;
  assert noel_gift_save(ta, g2, 'Livre', null, null, null, null, null, 20, null, false)->>'ok' = 'true';
  select x into it from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g2;
  assert it->>'changed' = 'false', it::text;

  -- 3. Règle 1 : rien au propriétaire ; la page ne peut pas appeler noel_gift_was
  assert jsonb_array_length(noel_home(ta)->'offering') = 0, 'rien au propriétaire';
  assert not (noel_list(ta, a)->'gifts'->0 ? 'was'), 'noel_list ne le renvoie pas';
  assert not has_function_privilege('anon', 'public.noel_gift_was(bigint, timestamptz)', 'execute');
  assert not has_function_privilege('authenticated', 'public.noel_gift_was(bigint, timestamptz)', 'execute');
  raise notice 'modifie : tous les essais passent';
end $$;
rollback;
