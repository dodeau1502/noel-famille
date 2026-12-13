-- Essai de la migration 2027-01-26-noel-personne sur une COPIE jetable (jamais sur la production).
reset role;
do $$
declare p bigint; v bigint; w bigint; z bigint; out_ bigint; boss bigint; kid bigint; mgr bigint; g1 bigint; g2 bigint; g3 bigint; g4 bigint; g5 bigint;
        tp text; tv text; tw text; tz text; tb text; tm text; to_ text; r jsonb; grp bigint; grp2 bigint;
begin
  insert into noel_members(name, login) values ('Pers P', 'per-p') returning id into p;      -- celui qui offre
  insert into noel_members(name, login) values ('Pers V', 'per-v') returning id into v;      -- regarde le profil de P ; a SA liste
  insert into noel_members(name, login) values ('Pers W', 'per-w') returning id into w;      -- autre, a une liste
  insert into noel_members(name, login) values ('Pers Z', 'per-z') returning id into z;      -- liste que V ne voit pas
  insert into noel_members(name, login) values ('Pers Out', 'per-out') returning id into out_;  -- hors de tout groupe commun
  insert into noel_members(name, login, is_admin) values ('Pers Chef', 'per-chef', true) returning id into boss;
  insert into noel_members(name, login) values ('Pers Kid', 'per-kid') returning id into kid;
  insert into noel_members(name, login) values ('Pers Mgr', 'per-mgr') returning id into mgr;
  insert into noel_member_managers(child_id, manager_id) values (kid, mgr);
  insert into noel_groups(name) values ('Pers groupe') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(array[p, v, w, mgr, kid]) x;
  insert into noel_groups(name) values ('Pers groupe 2') returning id into grp2;
  insert into noel_group_members(group_id, member_id) select grp2, x from unnest(array[p, z]) x;
  update noel_members set sees_all = true where id in (p, v, w, z, mgr);
  tp := noel_new_session(p); tv := noel_new_session(v); tw := noel_new_session(w); tz := noel_new_session(z); tb := noel_new_session(boss); tm := noel_new_session(mgr);

  insert into noel_gifts(owner_id, title, price) values (v, 'Cadeau de V', 10) returning id into g1;     -- sur la liste de V
  insert into noel_gifts(owner_id, title, price) values (w, 'Cadeau de W', 20) returning id into g2;
  insert into noel_gifts(owner_id, title, price) values (z, 'Cadeau de Z', 30) returning id into g3;     -- liste que V ne voit pas
  insert into noel_gifts(owner_id, title, price) values (w, 'Cadeau W partagé', 40) returning id into g4;
  insert into noel_gifts(owner_id, title, price) values (w, 'Cadeau W retiré', 50) returning id into g5;
  insert into noel_claims(gift_id, claimed_by, member_id) values (g1, 'Pers P', p), (g2, 'Pers P', p), (g3, 'Pers P', p), (g5, 'Pers P', p);
  insert into noel_shares(gift_id, member_id, amount) values (g4, p, 15);
  update noel_gifts set removed_at = now() where id = g5;

  assert noel_person_offers('x', p)->>'error' = 'session';
  assert noel_person_offers(tv, null)->>'error' = 'denied';
  -- Hors groupe : refusé
  to_ := noel_new_session(out_);
  assert noel_person_offers(to_, p)->>'error' = 'denied', 'hors groupe : ' || noel_person_offers(to_, p)::text;

  -- V regarde P : voit W (Cadeau de W, partagé), jamais sa propre liste (règle 1), jamais Z (liste qu'il ne voit pas), jamais le retiré
  r := noel_person_offers(tv, p);
  assert r->>'ok' = 'true', r::text;
  assert jsonb_array_length(r->'offers') = 1, r::text;
  assert (r->'offers'->0->>'id')::bigint = w, r::text;
  assert jsonb_array_length(r->'offers'->0->'gifts') = 2, r::text;
  assert r::text not like '%Cadeau de V%' and r::text not like '%Cadeau de Z%' and r::text not like '%retiré%', 'fuite : ' || r::text;
  -- Aucun nombre ni total sur ce qui est caché (déduction par soustraction)
  assert not (r ? 'count') and not (r ? 'total') and not (r->'member' ? 'count'), r::text;

  -- W regarde P : voit la liste de V (pas la sienne)
  r := noel_person_offers(tw, p);
  assert r::text like '%Cadeau de V%' and r::text not like '%Cadeau de W%' and r::text not like '%Cadeau W partagé%', 'W : ' || r::text;

  -- Z (autre groupe, voit sa propre liste cachée à V) : ne doit pas voir sa propre liste
  assert noel_person_offers(tz, p)->>'error' = 'denied' or noel_person_offers(tz, p)::text not like '%Cadeau de Z%', 'Z voit sa liste';

  -- Administrateur : toutes les listes sauf la sienne ; ici il n'en a pas, il voit tout
  r := noel_person_offers(tb, p);
  assert r::text like '%Cadeau de V%' and r::text like '%Cadeau de W%' and r::text like '%Cadeau de Z%', 'admin : ' || r::text;

  -- Un cadeau reçu disparaît
  update noel_gifts set received_at = now() where id = g2;
  assert noel_person_offers(tv, p)::text not like '%Cadeau de W%' or noel_person_offers(tv, p)::text like '%partagé%';
  assert noel_person_offers(tv, p)::text not like '%"Cadeau de W"%';
  update noel_gifts set received_at = null where id = g2;

  -- Petit mot et réglage : soi seulement (ou qui gère)
  assert noel_person_save(tv, p, 'pirate', true)->>'error' = 'denied';
  assert noel_person_save(tb, p, 'pirate', true)->>'error' = 'denied', 'pas même l''administrateur';
  assert noel_person_save(tp, null, repeat('x', 161), true)->>'error' = 'invalid';
  assert noel_person_save(tp, null, '  J''aime les surprises  ', true)->>'ok' = 'true';
  assert noel_person_offers(tv, p)->>'bio' = 'J''aime les surprises';
  assert (noel_person_offers(tp, p)->>'canEdit')::boolean and not (noel_person_offers(tv, p)->>'canEdit')::boolean;

  -- « Montrer ce que j'offre » coupé : plus rien pour les autres (même l'administrateur), toujours pour lui
  assert noel_person_save(tp, null, 'J''aime les surprises', false)->>'ok' = 'true';
  r := noel_person_offers(tv, p);
  assert (r->>'hidden')::boolean and jsonb_array_length(r->'offers') = 0, r::text;
  assert jsonb_array_length(noel_person_offers(tb, p)->'offers') = 0, 'admin et réglage coupé';
  assert jsonb_array_length(noel_person_offers(tp, p)->'offers') >= 1, 'lui garde sa vue';
  assert noel_person_save(tp, null, 'J''aime les surprises', true)->>'ok' = 'true';

  -- Profil enfant : le gestionnaire le règle
  assert noel_person_save(tm, kid, 'Petit mot du bébé', true)->>'ok' = 'true';
  assert noel_person_offers(tv, kid)->>'bio' = 'Petit mot du bébé';
  assert noel_person_save(tv, kid, 'x', true)->>'error' = 'denied';

  -- Journal : le texte d'avant est gardé, jamais effacé
  assert exists (select 1 from noel_journal where tbl = 'noel_person'), 'journal';
  begin delete from noel_person where member_id = p; assert false, 'delete permis'; exception when others then null; end;

  -- Base fermée : la table n'est pas lisible par la page
  set local role anon;
  begin perform 1 from public.noel_person; assert false, 'table ouverte'; exception when insufficient_privilege then null; end;
  reset role;
  -- L'usage du site refuse ces noms (offer)
  assert noel_usage_deny('noel_person_offers'), 'usage';

  raise notice 'personne.sql : ok';
end $$;
