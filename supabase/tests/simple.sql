-- Essai de la migration 2026-12-24-noel-simple sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f simple.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
reset role;
begin;
do $$
declare a bigint; b bigint; adm bigint; g bigint; gid bigint; g2 bigint; g3 bigint; ta text; tb text; tadm text; r jsonb; it jsonb;
  ep_a text := 'https://push.example/sa-' || md5(random()::text);
  ep_b text := 'https://push.example/sb-' || md5(random()::text);
  p256 text := repeat('B', 87); au text := repeat('a', 22);
  hors date := date '2026-11-20'; dec12 date := date '2026-12-12';
begin
  insert into noel_members(name, login) values ('Simple A', 'simple-a') returning id into a;
  insert into noel_members(name, login) values ('Simple B', 'simple-b') returning id into b;
  insert into noel_members(name, login, is_admin) values ('Simple Adm', 'simple-adm', true) returning id into adm;
  insert into noel_groups(name) values ('Groupe simple') returning id into g;
  insert into noel_group_members values (g, a), (g, b);
  ta := noel_new_session(a); tb := noel_new_session(b); tadm := noel_new_session(adm);

  -- 1. Mode simple : la personne, ou l'administrateur ; rendu par noel_faces et noel_admin_views
  assert (noel_faces(ta)->>'simple')::boolean = false;
  assert noel_simple_save('faux', true)->>'error' = 'session';
  assert noel_simple_save(ta, true)->>'ok' = 'true';
  assert (noel_faces(ta)->>'simple')::boolean, 'simple enregistré';
  assert (noel_faces(tb)->>'simple')::boolean = false, 'seulement le sien';
  assert noel_admin_simple(tb, a, false)->>'error' = 'denied';
  assert noel_admin_simple(tadm, b, true)->>'ok' = 'true';
  assert (noel_faces(tb)->>'simple')::boolean, 'pré-réglé par l''administrateur';
  select x into it from jsonb_array_elements(noel_admin_views(tadm)->'members') x where (x->>'id')::bigint = b;
  assert (it->>'simple')::boolean, it::text;
  assert noel_admin_simple(tadm, -1, true)->>'error' = 'invalid';
  assert noel_simple_save(ta, false)->>'ok' = 'true';
  assert (noel_faces(ta)->>'simple')::boolean = false;

  -- Abonnements (A offre, B a une liste)
  assert noel_push_save(ta, ep_a, p256, au)->>'ok' = 'true';
  assert noel_push_save(tb, ep_b, p256, au)->>'ok' = 'true';
  update noel_push_subs set created_at = now() - interval '2 days' where endpoint in (ep_a, ep_b);

  -- A prend un cadeau de B il y a 1 jour
  insert into noel_gifts(owner_id, title, created_at) values (b, 'Pull B', now() - interval '3 days') returning id into gid;
  insert into noel_gifts(owner_id, title, created_at) values (b, 'Livre B', now() - interval '3 days') returning id into g2;
  insert into noel_gifts(owner_id, title, created_at) values (a, 'Idée de A', now() - interval '3 days') returning id into g3;
  insert into noel_claims(gift_id, claimed_by, member_id, claimed_at) values (gid, 'Simple A', a, now() - interval '1 day');
  insert into noel_claims(gift_id, claimed_by, member_id, claimed_at) values (g2, 'Simple A', a, now() - interval '1 day');
  -- B prend la seule idée de A
  insert into noel_claims(gift_id, claimed_by, member_id, claimed_at) values (g3, 'Simple B', b, now() - interval '1 day');
  insert into noel_list_seen(member_id, owner_id, seen_at) values (a, b, now()), (b, a, now());
  assert jsonb_array_length(noel_push_due_on(hors)->'items') = 0, 'rien à annoncer';

  -- 2. B modifie le pull que A offre : annoncé à A au bout de 15 minutes, une seule fois
  update noel_gifts set changed_at = now() - interval '5 minutes' where id = gid;
  assert jsonb_array_length(noel_push_due_on(hors)->'items') = 0, 'on laisse finir (15 min)';
  update noel_gifts set changed_at = now() - interval '20 minutes' where id = gid;
  r := noel_push_due_on(hors)->'items';
  assert jsonb_array_length(r) = 1 and r->0->>'endpoint' = ep_a, r::text;
  assert r->0->>'title' = '⚠️ Simple B a modifié un cadeau que tu offres' and r->0->>'url' = '/#offre', r::text;
  assert r->0->>'body' = '« Pull B » : regarde « J''offre » avant d''acheter.', r::text;
  assert jsonb_array_length(noel_push_due_on(hors)->'items') = 0, 'une fois par changement';
  -- Règle 1 : B, propriétaire, n'en sait jamais rien ; A modifie SA propre idée prise par B : rien pour A (c'est sa liste)
  update noel_gifts set changed_at = now() - interval '20 minutes' where id = g3;
  r := noel_push_due_on(hors)->'items';
  assert jsonb_array_length(r) = 1 and r->0->>'endpoint' = ep_b, r::text;   -- c'est B qui offre l'idée de A
  assert r->0->>'title' = '⚠️ Simple A a modifié un cadeau que tu offres', r::text;
  -- Un changement d'avant la prise ne compte pas
  update noel_gifts set changed_at = now() - interval '2 days' where id = g2;
  assert jsonb_array_length(noel_push_due_on(hors)->'items') = 0, 'modifié avant la prise';

  -- Un nouveau changement, puis un retrait : deux cadeaux d'un coup → un seul message groupé
  update noel_gifts set changed_at = now() - interval '16 minutes' where id = gid;
  update noel_gifts set removed_at = now() - interval '16 minutes' where id = g2;
  r := noel_push_due_on(hors)->'items';
  assert jsonb_array_length(r) = 1 and r->0->>'title' = '⚠️ 2 cadeaux que tu offres ont changé', r::text;

  -- 3. Rappel avant Noël : du 12 au 23 décembre, une fois, s'il reste à acheter (le pull de B ; le livre retiré ne compte pas)
  delete from noel_claims where member_id = b;   -- B n'offre plus rien : pas de rappel pour B
  r := noel_push_due_on(dec12)->'items';
  assert jsonb_array_length(r) = 1 and r->0->>'endpoint' = ep_a and r->0->>'title' = '🎄 Noël approche', r::text;
  assert r->0->>'body' = 'Il te reste un cadeau à acheter. Touche pour voir « J''offre ».', r::text;
  assert jsonb_array_length(noel_push_due_on(dec12 + 1)->'items') = 0, 'une fois par an';
  -- Tout acheté : rien
  delete from noel_push_sent where kind = 'rappel';
  update noel_claims set bought = true where gift_id = gid;
  assert jsonb_array_length(noel_push_due_on(dec12)->'items') = 0, 'tout est acheté';
  -- Hors période : rien
  update noel_claims set bought = false where gift_id = gid;
  assert jsonb_array_length(noel_push_due_on(date '2026-12-24')->'items') = 0, 'après le 23';
  assert jsonb_array_length(noel_push_due_on(date '2026-12-11')->'items') = 0, 'avant le 12';

  -- Droits
  assert not has_table_privilege('anon', 'noel_push_offer', 'select');
  assert not has_function_privilege('anon', 'noel_push_due_on(date)', 'execute');
  assert not has_function_privilege('anon', 'noel_push_due()', 'execute');
  assert has_function_privilege('anon', 'noel_admin_simple(text,bigint,boolean)', 'execute');   -- vérifie lui-même l'administrateur
  assert has_function_privilege('anon', 'noel_simple_save(text,boolean)', 'execute');
  assert has_function_privilege('service_role', 'noel_push_due_on(date)', 'execute');
  raise notice 'simple : tous les essais passent';
end $$;
rollback;
