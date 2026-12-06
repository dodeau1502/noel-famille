-- Essai de la migration 2027-01-05-noel-demande sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f demande.sql
reset role;
do $$
declare a bigint; b bigint; c bigint; d bigint; o bigint; kid bigint; g bigint;
        ta text; tb text; tc text; td text; r jsonb;
begin
  insert into noel_members(name, login) values ('Demande A', 'demande-a') returning id into a;
  insert into noel_members(name, login) values ('Demande B', 'demande-b') returning id into b;
  insert into noel_members(name, login) values ('Demande C', 'demande-c') returning id into c;
  insert into noel_members(name, login) values ('Demande D', 'demande-d') returning id into d;          -- hors du groupe
  insert into noel_members(name, login, has_list) values ('Demande Offre', 'demande-o', false) returning id into o;
  insert into noel_members(name, login) values ('Demande Kid', 'demande-kid') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai demande') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, o), (g, kid);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);

  -- 1. Refus : sa propre liste, une liste gérée, hors du groupe, une personne sans liste, session inconnue
  assert noel_ask_ideas(ta, a, true)->>'error' = 'denied', 'pas sa liste';
  assert noel_ask_ideas(ta, kid, true)->>'error' = 'denied', 'pas une liste gérée';
  assert noel_ask_ideas(td, a, true)->>'error' = 'denied', 'hors du groupe';
  assert noel_ask_ideas(tb, o, true)->>'error' = 'denied', 'sans liste';
  assert noel_ask_ideas('x', a, true)->>'error' = 'session';
  assert noel_idea_asks('x')->>'error' = 'session';

  -- 2. Rien au départ ; B et C demandent sur la liste de A (même vide), B aussi sur celle de Kid
  r := noel_idea_asks(ta);
  assert r->'lists' = '[]'::jsonb and r->'asked' = '[]'::jsonb, 'rien au départ, reçu ' || r::text;
  assert noel_ask_ideas(tb, a, true)->>'ok' = 'true';
  assert noel_ask_ideas(tb, a, true)->>'ok' = 'true';            -- redemander : une seule demande
  assert noel_ask_ideas(tc, a, true)->>'ok' = 'true';
  assert noel_ask_ideas(tb, kid, true)->>'ok' = 'true';
  r := noel_idea_asks(ta);
  assert r->'lists' = jsonb_build_array(jsonb_build_object('id', a, 'n', 2), jsonb_build_object('id', kid, 'n', 1)), 'A : 2 sur sa liste, 1 sur Kid ; reçu ' || r::text;
  assert r::text not like '%Demande B%' and r::text not like '%Demande C%', 'anonyme : aucun prénom';
  r := noel_idea_asks(tb);
  assert r->'asked' = jsonb_build_array(least(a, kid), greatest(a, kid)), 'B voit ses demandes en cours, reçu ' || r::text;
  assert r->'lists' = '[]'::jsonb, 'B ne voit rien sur les listes des autres';

  -- 3. C annule : plus que B
  assert noel_ask_ideas(tc, a, false)->>'ok' = 'true';
  assert noel_idea_asks(ta)->'lists'->0->>'n' = '1';
  assert noel_idea_asks(tc)->'asked' = '[]'::jsonb;

  -- 4. « C'est noté » : plus de bandeau ; une NOUVELLE demande ensuite le remet
  assert noel_idea_asks_seen(tb, a)->>'error' = 'denied', 'seulement la personne ou qui gère';
  assert noel_idea_asks_seen(ta, a)->>'ok' = 'true';
  assert noel_idea_asks(ta)->'lists' = jsonb_build_array(jsonb_build_object('id', kid, 'n', 1)), 'noté : plus rien sur sa liste';
  assert noel_idea_asks(tb)->'asked' @> jsonb_build_array(a), 'noté : la demande de B reste en cours pour B';
  update noel_idea_ask_seen set seen_at = now() - interval '1 hour' where owner_id = a;
  update noel_idea_asks set asked_at = now() - interval '2 hours' where owner_id = a and member_id = b;
  assert noel_ask_ideas(tc, a, true)->>'ok' = 'true';
  assert noel_idea_asks(ta)->'lists'->0->>'n' = '1', 'nouvelle demande après « noté » : seule celle de C compte';

  -- 5. Ajouter une idée répond aux demandes : plus rien en cours, on peut redemander
  update noel_idea_asks set asked_at = now() - interval '1 minute' where owner_id = a;
  insert into noel_gifts(owner_id, title) values (a, 'Nouvelle idée de A');
  assert noel_idea_asks(ta)->'lists' = jsonb_build_array(jsonb_build_object('id', kid, 'n', 1)), 'idée ajoutée : réponse';
  assert not noel_idea_asks(tb)->'asked' @> jsonb_build_array(a), 'idée ajoutée : B peut redemander';
  assert noel_ask_ideas(tb, a, true)->>'ok' = 'true';
  assert noel_idea_asks(tb)->'asked' @> jsonb_build_array(a);

  -- 6. Une demande de plus de 30 jours n'est plus en cours
  update noel_idea_asks set asked_at = now() - interval '31 days' where owner_id = kid;
  assert not exists (select 1 from jsonb_array_elements(noel_idea_asks(ta)->'lists') e where (e->>'id')::bigint = kid), '30 jours';
  raise notice 'demande : tous les essais passent';
end $$;
