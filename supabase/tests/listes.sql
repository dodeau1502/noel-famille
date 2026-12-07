-- Essai de la migration 2027-01-17-noel-listes sur une COPIE jetable (jamais sur la production).
reset role;
do $$
declare a bigint; b bigint; d bigint; kid bigint; g bigint; ta text; tb text; td text; w1 bigint; wk bigint; gid bigint; r jsonb; ch timestamptz;
begin
  insert into noel_members(name, login) values ('List A', 'list-a') returning id into a;
  insert into noel_members(name, login) values ('List B', 'list-b') returning id into b;
  insert into noel_members(name, login) values ('List D', 'list-d') returning id into d;      -- hors du groupe
  insert into noel_members(name, login) values ('List Kid', 'list-kid') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai listes') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, kid);
  ta := noel_new_session(a); tb := noel_new_session(b); td := noel_new_session(d);
  insert into noel_gifts(owner_id, title) values (a, 'Casque') returning id into gid;
  select changed_at into ch from noel_gifts where id = gid;

  assert noel_wishlists('x')->>'error' = 'session';
  assert noel_wishlist_save(ta, null, null, 'zzz', 'X', null)->>'error' = 'invalid';
  assert noel_wishlist_save(ta, null, null, 'anniv', '', null)->>'error' = 'invalid';
  assert noel_wishlist_save(tb, a, null, 'anniv', 'Pirate', null)->>'error' = 'denied';
  r := noel_wishlist_save(ta, null, null, 'anniv', 'Anniversaire', date '2027-03-02'); assert r->>'ok' = 'true', r::text; w1 := (r->>'id')::bigint;
  wk := (noel_wishlist_save(ta, kid, null, 'noel', 'Noël', null)->>'id')::bigint;
  assert wk is not null, 'qui gère';
  assert noel_wishlist_save(tb, null, w1, 'anniv', 'Pirate', null)->>'error' = 'denied';
  assert noel_wishlist_remove(tb, w1)->>'error' = 'denied';

  assert noel_gift_wishlist(tb, gid, w1)->>'error' = 'denied';
  assert noel_gift_wishlist(ta, gid, wk)->>'error' = 'invalid', 'liste d''une autre personne';
  assert noel_take(tb, gid)->>'ok' = 'true';
  assert noel_gift_wishlist(ta, gid, w1)->>'ok' = 'true', 'même réponse pris ou libre';
  assert (select changed_at is not distinct from ch from noel_gifts where id = gid), 'pas une modification';

  r := noel_wishlists(tb);
  assert (r->'gifts'->>gid::text)::bigint = w1, r::text;
  assert exists (select 1 from jsonb_array_elements(r->'lists') x where (x->>'id')::bigint = w1 and (x->>'n')::int = 1 and x->>'date' = '2027-03-02');
  assert noel_wishlists(td)->'lists' = '[]'::jsonb, 'hors du groupe : rien';
  assert jsonb_array_length(noel_list(tb, a)->'gifts') = 1, 'la liste entière ne change pas';

  assert noel_wishlist_remove(ta, w1)->>'ok' = 'true';
  assert not (noel_wishlists(tb)->'gifts') ? gid::text, 'retirée : l''idée revient sur la principale';
  assert jsonb_array_length(noel_list(tb, a)->'gifts') = 1, 'aucune idée perdue';
  assert noel_gift_wishlist(ta, gid, w1)->>'error' = 'invalid';
  begin delete from noel_wishlists where id = w1; assert false, 'delete permis'; exception when raise_exception then null; end;
  assert exists (select 1 from noel_journal where tbl = 'noel_wishlists');
  assert not has_table_privilege('anon', 'public.noel_wishlists', 'select');
  for i in 1..8 loop perform noel_wishlist_save(tb, null, null, 'autre', 'L' || i, null); end loop;
  assert noel_wishlist_save(tb, null, null, 'autre', 'de trop', null)->>'error' = 'full';
  raise notice 'listes : OK';
end $$;
