-- Essai de la migration 2027-01-27-noel-invites sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f invites.sql
reset role;
do $$
declare adm bigint; a bigint; b bigint; grp bigint; g1 bigint; gb bigint; g bigint; rid bigint; rid2 bigint;
        tadm text; ta text; tb text; tg text; r jsonb; inv text; inv2 text; old_admins bigint[];
begin
  select coalesce(array_agg(id), '{}') into old_admins from noel_members where is_admin;
  update noel_members set is_admin = false where is_admin;
  insert into noel_members(name, login, is_admin) values ('Inv Admin', 'inv-admin', true) returning id into adm;
  insert into noel_members(name, login) values ('Inv A', 'inva') returning id into a;
  insert into noel_members(name, login) values ('Inv B', 'invb') returning id into b;
  insert into noel_groups(name) values ('Essai invites') returning id into grp;
  insert into noel_group_members(group_id, member_id) values (grp, a), (grp, b);
  insert into noel_gifts(owner_id, title) values (a, 'Casque') returning id into g1;
  insert into noel_gifts(owner_id, title) values (b, 'Livre') returning id into gb;
  tadm := noel_new_session(adm); ta := noel_new_session(a); tb := noel_new_session(b);

  -- 1. Demander : pour sa liste seulement ; doublon regroupé
  assert noel_guest_ask('x', a, 'Sophie')->>'error' = 'session';
  assert noel_guest_ask(tb, a, 'Sophie')->>'error' = 'denied', 'pas la liste d''un autre';
  assert noel_guest_ask(ta, a, '')->>'error' = 'invalid';
  rid := (noel_guest_ask(ta, a, 'Inv B')->>'id')::bigint;     -- même prénom que B : identifiant différent
  assert (noel_guest_ask(ta, a, 'inv b')->>'id')::bigint = rid, 'doublon';

  -- 2. Seul l'administrateur valide ; avant, pas de lien
  r := noel_guests(ta, a);
  assert r->'list'->0->>'state' = 'asked', r::text;
  assert noel_guests(tb, a)->>'error' = 'denied';
  assert noel_guest_accept(ta, rid)->>'error' = 'denied', 'le propriétaire ne se valide pas lui-même';
  assert noel_guest_requests_all(ta)->>'error' = 'denied';
  assert noel_guest_link(ta, rid)->>'error' = 'denied', 'pas de lien avant la validation';
  assert (noel_guest_accept(tadm, rid)) ? 'ok';
  assert noel_guests(ta, a)->'list'->0->>'state' = 'approved';
  assert noel_guest_accept(tadm, rid)->>'error' = 'denied', 'déjà validée';
  select guest_id into g from noel_guest_requests where id = rid;
  assert (select login from noel_members where id = g) = 'invb2', 'identifiant libre';

  -- 3. Le lien : la personne seule (ou qui gère sa liste) ; le prénom ne suffit pas ; seul le plus récent marche
  assert noel_guest_link(tb, rid)->>'error' = 'denied', 'pas un autre';
  r := noel_guest_link(ta, rid);
  inv := r->>'invite';
  assert inv is not null and r->>'owner' = 'Inv A', r::text;
  assert noel_guests(ta, a)->'list'->0->>'state' = 'sent';
  assert noel_login('invb2', '')->>'error' = 'denied', 'jamais par le prénom';
  assert noel_reset_choose('invb2', '1111')->>'error' = 'denied';
  inv2 := noel_guest_link(ta, rid)->>'invite';
  assert noel_invite_info(inv)->>'error' = 'used', 'ancien lien';
  r := noel_invite_info(inv2);
  assert r->>'guest' = 'true' and r->>'owner' = 'Inv A', r::text;

  -- 4. Lien expiré après 7 jours : la personne en reprend un, sans l'administrateur
  update noel_members set invite_until = now() - interval '1 minute' where id = g;
  assert noel_activate(inv2, '2468')->>'error' = 'used', 'expiré';
  assert noel_guests(ta, a)->'list'->0->>'state' = 'expired';
  inv := noel_guest_link(ta, rid)->>'invite';
  tg := noel_activate(inv, '2468')->>'token';
  assert tg is not null;
  assert noel_guests(ta, a)->'list'->0->>'state' = 'joined';
  assert noel_guest_link(ta, rid)->>'error' = 'denied', 'pas de nouveau lien sur un compte actif';

  -- 5. L'invité voit la liste de A seulement, peut offrir, et A n'en sait rien
  assert noel_sees(g, a), 'voit A';
  assert not noel_sees(g, b), 'ne voit pas B';
  assert noel_list(tg, b)->>'error' = 'denied';
  assert noel_take(tg, gb)->>'error' = 'denied';
  assert noel_take(tg, g1) ? 'ok';
  assert noel_list(ta, a)::text not like '%invb2%' and not (noel_list(ta, a)->'gifts'->0 ? 'by'), 'surprise';
  assert not noel_sees(b, g), 'la famille ne voit pas l''invité comme une liste';
  assert noel_faces(tg)->>'guest' = 'true' and noel_faces(ta)->>'guest' = 'false';
  assert noel_guest_ask(tg, g, 'Zoé')->>'error' = 'denied', 'un invité n''invite pas';

  -- 6. Refuser ou annuler (l'administrateur ou la personne) : le lien ne marche plus
  rid2 := (noel_guest_ask(ta, a, 'Marc')->>'id')::bigint;
  assert noel_guest_refuse(tb, rid2)->>'error' = 'denied';
  perform noel_guest_accept(tadm, rid2);
  inv := noel_guest_link(ta, rid2)->>'invite';
  assert noel_guest_refuse(ta, rid2) ? 'ok';
  assert noel_activate(inv, '1357')->>'error' = 'used';
  assert noel_guest_refuse(tadm, rid)->>'error' = 'denied', 'invité actif : suppression de compte ordinaire';
  rid2 := (noel_guest_ask(ta, a, 'Lou')->>'id')::bigint;
  assert noel_guest_refuse(tadm, rid2) ? 'ok';

  -- 7. Notification à l'administrateur, une seule fois ; fonctions internes fermées
  insert into noel_push_subs(member_id, endpoint, p256dh, auth) values (adm, 'https://push.example/essai-invites', repeat('p', 87), repeat('a', 22));
  perform noel_guest_ask(ta, a, 'Nina');
  r := noel_guest_push();
  assert jsonb_array_length(r) = 1 and r->0->>'url' = '/#invites', r::text;
  assert jsonb_array_length(noel_guest_push()) = 0, 'une seule fois';
  assert jsonb_typeof(noel_push_due()->'items') = 'array';
  assert not has_function_privilege('anon', 'noel_guest_push()', 'execute');
  assert not has_function_privilege('anon', 'noel_push_due()', 'execute');
  assert has_function_privilege('service_role', 'noel_push_due()', 'execute');
  assert not has_table_privilege('anon', 'noel_guest_requests', 'select');

  update noel_members set is_admin = true where id = any(old_admins);
  raise notice 'invites : OK';
end $$;
