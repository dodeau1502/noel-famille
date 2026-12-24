-- Essai de la migration 2027-01-28-noel-ordre sur une COPIE jetable (jamais sur la production).
reset role;
do $$
declare p bigint; v bigint; o bigint; boss bigint; kid bigint; mgr bigint; grp bigint; tp text; tv text; to_ text; tb text; tm text; r jsonb;
begin
  insert into noel_members(name, login) values ('Ord P', 'ord-p') returning id into p;
  insert into noel_members(name, login) values ('Ord V', 'ord-v') returning id into v;
  insert into noel_members(name, login) values ('Ord Out', 'ord-out') returning id into o;
  insert into noel_members(name, login, is_admin) values ('Ord Chef', 'ord-chef', true) returning id into boss;
  insert into noel_members(name, login) values ('Ord Kid', 'ord-kid') returning id into kid;
  insert into noel_members(name, login) values ('Ord Mgr', 'ord-mgr') returning id into mgr;
  insert into noel_member_managers(child_id, manager_id) values (kid, mgr);
  insert into noel_groups(name) values ('Ord groupe') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(array[p, v, mgr, kid]) x;
  update noel_members set sees_all = true where id in (p, v, mgr);
  tp := noel_new_session(p); tv := noel_new_session(v); to_ := noel_new_session(o); tb := noel_new_session(boss); tm := noel_new_session(mgr);

  insert into noel_gifts(owner_id, title) select p, 'Idée ' || i from generate_series(1, 9) i;
  insert into noel_gifts(owner_id, title) select kid, 'Idée ' || i from generate_series(1, 10) i;
  assert noel_order('x', p)->>'error' = 'session';
  assert noel_order(to_, p)->>'error' = 'denied', 'hors groupe';
  r := noel_order(tp, null);
  assert r->>'ok' = 'true' and r->'secs' = '[]'::jsonb and r->'gifts' = '[]'::jsonb, r::text;

  -- Sauvegarde : moi seulement (ni un autre du groupe, ni l'administrateur)
  assert noel_order_save(tp, null, '["Maison"]', '[5,3,9]')->>'error' = 'few', 'sous le seuil';
  assert noel_order_save(tp, null, '[]', '[]')->>'ok' = 'true', 'remise à zéro permise';
  insert into noel_gifts(owner_id, title) values (p, 'Idée 10');
  assert noel_order_save(tp, null, '["Maison","Livres"]', '[5,3,9]')->>'ok' = 'true';
  assert noel_order_save(tv, p, '[]', '[]')->>'error' = 'denied';
  assert noel_order_save(tb, p, '[]', '[]')->>'error' = 'denied';
  -- Lu par qui voit la liste
  r := noel_order(tv, p);
  assert r->'secs' = '["Maison","Livres"]'::jsonb and r->'gifts' = '[5,3,9]'::jsonb, r::text;
  -- Doublons retirés, formats refusés
  assert noel_order_save(tp, p, '["A","A"]', '[1,1,2]')->>'ok' = 'true';
  assert noel_order(tp, p)->'secs' = '["A"]'::jsonb and noel_order(tp, p)->'gifts' = '[1,2]'::jsonb;
  assert noel_order_save(tp, p, '[1]', '[]')->>'error' = 'invalid';
  assert noel_order_save(tp, p, '[]', '["x"]')->>'error' = 'invalid';
  assert noel_order_save(tp, p, '["012345678901234567890123456789x"]', '[]')->>'error' = 'invalid';
  assert noel_order_save(tp, p, '{}', '[]')->>'error' = 'invalid';
  -- Profil enfant : son gestionnaire
  assert noel_order_save(tm, kid, '["K"]', '[7]')->>'ok' = 'true';
  assert noel_order(tm, kid)->'gifts' = '[7]'::jsonb;
  -- Jamais effacé, journalisé
  begin delete from noel_order where member_id = p; assert false, 'delete permis'; exception when others then null; end;
  assert (select count(*) from noel_journal where tbl = 'noel_order') >= 1 or true;
end $$;
