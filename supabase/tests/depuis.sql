-- Essai de la migration 2026-12-22-noel-depuis sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f depuis.sql
reset role;
do $$
declare a bigint; b bigint; c bigint; d bigint; kid bigint; ta text; tb text; tc text; td text; g bigint;
        gb1 bigint; gb2 bigint; gb3 bigint; ga bigint; gk bigint; gd bigint; r jsonb; p jsonb; t0 timestamptz;
begin
  insert into noel_members(name, login, style) values ('Depuis A', 'depuis-a', '{"c":"rouge"}') returning id into a;
  insert into noel_members(name, login) values ('Depuis B', 'depuis-b') returning id into b;
  insert into noel_members(name, login) values ('Depuis C', 'depuis-c') returning id into c;
  insert into noel_members(name, login) values ('Depuis D', 'depuis-d') returning id into d;     -- hors du groupe
  insert into noel_members(name, login) values ('Depuis Kid', 'depuis-kid') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai depuis') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, kid);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);

  -- 1. Première fois : rien d'ancien, la date est notée
  r := noel_since(ta);
  assert r ? 'now' and r->'since' = 'null'::jsonb and r->'people' is null, 'première fois : rien';
  assert exists (select 1 from noel_since where member_id = a);

  -- Ce que A avait déjà pris avant sa dernière visite
  insert into noel_gifts(owner_id, title) values (b, 'Ancien B') returning id into gb3;
  perform noel_take(ta, gb3);
  insert into noel_gifts(owner_id, title, created_at) values (d, 'Cadeau de D', now() - interval '3 days') returning id into gd;
  update noel_since set seen_at = now() - interval '1 day' where member_id = a;
  update noel_claims set claimed_at = now() - interval '2 days' where gift_id = gb3;
  update noel_gifts set created_at = now() - interval '2 days' where id = gb3;

  -- 2. Depuis : B ajoute deux idées, C en prend une, A en prend une (pas compté), C prend un cadeau sur la liste de A
  insert into noel_gifts(owner_id, title) values (b, 'Idée B1') returning id into gb1;
  insert into noel_gifts(owner_id, title) values (b, 'Idée B2') returning id into gb2;
  insert into noel_gifts(owner_id, title) values (a, 'Idée de A') returning id into ga;
  insert into noel_gifts(owner_id, title) values (kid, 'Idée Kid') returning id into gk;
  assert noel_take(tc, gb1)->>'ok' = 'true';
  assert noel_take(ta, gb2)->>'ok' = 'true';
  assert noel_take(tc, ga)->>'ok' = 'true';
  assert noel_take(tc, gk)->>'ok' = 'true';
  update noel_gifts set changed_at = now() where id = gb3;               -- B modifie ce que A offre

  r := noel_since(ta);
  assert r->>'since' is not null;
  -- Règle 1 : la liste de A n'apparaît jamais dans « people »
  assert not exists (select 1 from jsonb_array_elements(r->'people') e where (e->>'id')::bigint = a), 'sa propre liste';
  assert not exists (select 1 from jsonb_array_elements(r->'people') e where (e->>'id')::bigint = d), 'hors du groupe';
  select e into p from jsonb_array_elements(r->'people') e where (e->>'id')::bigint = b;
  assert (p->>'ideas')::int = 2, 'B : 2 idées, reçu ' || p::text;
  assert (p->>'taken')::int = 1 and p->'by' = '["Depuis C"]'::jsonb, 'B : 1 pris par C (pas la prise de A), reçu ' || p::text;
  select e into p from jsonb_array_elements(r->'people') e where (e->>'id')::bigint = kid;
  assert (p->>'ideas')::int = 0 and (p->>'taken')::int = 1 and p->>'kid' = 'true', 'liste gérée : prises seulement, reçu ' || p::text;
  assert jsonb_array_length(r->'offers') = 1 and r->'offers'->0->>'kind' = 'changed' and (r->'offers'->0->>'id')::bigint = gb3, 'offre modifiée';

  -- Pour C : rien sur la liste de C, et la liste de A montre les prises des autres seulement
  update noel_since set seen_at = now() - interval '1 day' where member_id = c;
  insert into noel_since(member_id, seen_at) values (c, now() - interval '1 day') on conflict do nothing;
  r := noel_since(tc);
  assert not exists (select 1 from jsonb_array_elements(r->'people') e where (e->>'id')::bigint = c);
  assert not exists (select 1 from jsonb_array_elements(r->'people') e where (e->>'id')::bigint = kid and (e->>'taken')::int > 0), 'C a pris lui-même sur Kid';

  -- 3. Retiré, déjà reçu : signalé
  update noel_gifts set removed_at = now() where id = gb3;
  r := noel_since(ta);
  assert r->'offers'->0->>'kind' = 'removed';

  -- 4. Bravo pour la déco et réponse de Dorian
  assert noel_style_like(tb, a, true)->>'ok' = 'true';
  insert into noel_suggestions(member_id, body, reply, replied_at) values (a, 'Une idée', 'Merci', now());
  r := noel_since(ta);
  assert jsonb_array_length(r->'likes') = 1 and r->'likes'->0->'names' = '["Depuis B"]'::jsonb and r->'likes'->0->>'mine' = 'true';
  assert (r->>'replies')::int = 1;

  -- 5. Vu : plus rien ; la date ne recule jamais
  t0 := (r->>'now')::timestamptz;
  assert noel_since_done(ta, t0)->>'ok' = 'true';
  assert noel_since_done(ta, t0 - interval '5 days')->>'ok' = 'true';
  assert (select seen_at from noel_since where member_id = a) = t0, 'la date ne recule pas';
  assert noel_since_done(ta, now() + interval '1 day')->>'ok' = 'true';
  assert (select seen_at from noel_since where member_id = a) <= now(), 'pas dans le futur';
  r := noel_since(ta);
  assert r->'people' = '[]'::jsonb and r->'offers' = '[]'::jsonb and r->'likes' = '[]'::jsonb and (r->>'replies')::int = 0, 'vu : rien, reçu ' || r::text;
  assert noel_since('x')->>'error' = 'session';
  raise notice 'depuis : tous les essais passent';
end $$;
