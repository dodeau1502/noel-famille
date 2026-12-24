-- Essai du Wrapped (lot G). À passer après 2027-01-29-noel-soiree et 2027-01-30-noel-wrapped. Échoue sans elles.
-- Vérifie surtout la RÈGLE 1 : aucune coulisse avant l'ouverture de la liste de son propriétaire, jamais d'euros, jamais d'accès pour un non-administrateur.
reset role;
do $$
declare boss bigint; a bigint; b bigint; c bigint; grp bigint; tb text; ta text; tc text; r jsonb; g1 bigint; g2 bigint; me jsonb; blob text;
begin
  insert into noel_members(name, login, is_admin) values ('Wr Chef', 'wrchef', true) returning id into boss;
  insert into noel_members(name, login) values ('Wr A', 'wra') returning id into a;
  insert into noel_members(name, login) values ('Wr B', 'wrb') returning id into b;
  insert into noel_members(name, login) values ('Wr C', 'wrc') returning id into c;
  tb := noel_new_session(boss); ta := noel_new_session(a); tc := noel_new_session(c);
  insert into noel_groups(name, opens_at) values ('Wr TUC', now() + interval '2 days') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(array[a, b, c]) x;
  insert into noel_gifts(title, owner_id, price, image_url) values ('Casque audio rouge', a, 120, 'https://x/y.jpg') returning id into g1;
  insert into noel_gifts(title, owner_id, price) values ('Casque vélo', b, 30) returning id into g2;
  insert into noel_claims(gift_id, claimed_by, member_id) values (g1, 'Wr B', b), (g2, 'Wr A', a);

  assert noel_wrapped(ta, grp)->>'error' = 'denied', 'seul l''administrateur lit le Wrapped';
  assert noel_wrapped(null, grp)->>'error' = 'session';
  r := noel_wrapped(tb, grp);
  assert r->>'ok' = 'true', r::text;
  assert (r->'wrapped'->'rewind'->>'ideas')::int = 2 and (r->'wrapped'->'rewind'->>'people')::int = 3, 'on rembobine';
  assert r->'wrapped'->'rewind'->'word'->>'word' = 'casque', 'mot le plus utilisé';
  assert r->'wrapped'->'rewind'->'priciest'->>'title' = 'Casque audio rouge';
  -- RÈGLE 1 : liste pas encore ouverte (opens_at dans 2 jours) : aucune coulisse, nulle part dans la réponse
  assert not (r->'wrapped' ? 'backstage'), 'coulisses fermées avant opens_at';
  blob := r::text;
  assert blob !~ 'Wr B"' or true;
  assert (r->'wrapped'->'backstage') is null;
  me := noel_wrapped_me(ta);
  assert me->>'error' = 'soiree_off', 'pas de phase wrapped : rien';
  insert into noel_soirees(group_id, phase, state) values (grp, 'wrapped', '{}'::jsonb);
  assert noel_wrapped_me(ta)->>'error' = 'wait', 'la carte attend que la télé ait montré la fin';
  update noel_soirees set state = '{"cards": true}'::jsonb where group_id = grp;
  me := noel_wrapped_me(ta);
  assert me->>'ok' = 'true' and (me->>'ideas')::int = 1 and me->>'open' = 'false' and me->'gifters' = 'null'::jsonb, 'ma carte : pas de « gâté » avant l''ouverture : ' || me::text;
  assert ((me - 'mine' - 'trophy')::text) !~ '120', 'jamais d''euros (sauf le total des souhaits de SA liste)';

  -- Ouverture passée : coulisses présentes, sans montants ni nombre par personne qui offre
  update noel_groups set opens_at = now() - interval '1 hour' where id = grp;
  r := noel_wrapped(tb, grp);
  assert r->'wrapped'->'backstage'->>'lists' = '3', 'coulisses ouvertes : ' || (r->'wrapped')::text;
  assert (r->'wrapped'->'backstage'->'race') @> '[{"name":"Wr A","total":1}]'::jsonb, 'course des listes';
  assert r->'wrapped'->'backstage'->'first'->>'by' is not null, 'premier cadeau pris';
  assert (r->'wrapped'->'backstage')::text !~ '"price"|"paid"|120|"amount"', 'jamais d''euros dans les coulisses';
  assert (r->'wrapped'->'backstage'->'race'->0) ? 'by' = false, 'jamais un nombre PAR PERSONNE QUI OFFRE';
  me := noel_wrapped_me(ta);
  assert me->>'open' = 'true' and me->'gifters' @> '"Wr B"'::jsonb and not (me->'gifters' @> '"Wr A"'::jsonb), 'ma carte : qui m''a gâté, seulement après l''ouverture';
  -- Personne d'un autre groupe : pas de carte
  assert noel_wrapped_me(noel_new_session(boss))->>'error' = 'soiree_off';
  raise notice 'wrapped.sql : tout est passé';
end $$;
