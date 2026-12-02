-- Essai de la migration 2026-12-26-noel-livraison sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f livraison.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare a bigint; b bigint; grp bigint; g1 bigint; ta text; tb text; r jsonb; it jsonb;
begin
  insert into noel_members(name, login) values ('Liv A', 'liv-a') returning id into a;
  insert into noel_members(name, login) values ('Liv B', 'liv-b') returning id into b;
  insert into noel_groups(name) values ('Groupe livraison') returning id into grp;
  insert into noel_group_members values (grp, a), (grp, b);
  ta := noel_new_session(a); tb := noel_new_session(b);

  -- 1. Délai enregistré avec le cadeau ; valeurs refusées
  r := noel_gift_save(ta, null, 'Pull', 'https://shop.fr/pull', null, null, null, null, 39, 'shop.fr', false, null, null, null, null, 2, 5);
  assert r->>'ok' = 'true', r::text; g1 := (r->>'id')::bigint;
  assert (select (ship_min, ship_max) = (2::smallint, 5::smallint) from noel_gifts where id = g1);
  assert noel_gift_save(ta, null, 'X', null, null, null, null, null, null, null, false, null, null, null, null, 5, 2)->>'error' = 'invalid';
  assert noel_gift_save(ta, null, 'X', null, null, null, null, null, null, null, false, null, null, null, null, 2, null)->>'error' = 'invalid';
  assert noel_gift_save(ta, null, 'X', null, null, null, null, null, null, null, false, null, null, null, null, 0, 61)->>'error' = 'invalid';
  -- Modifier sans délai : gardé ; pas une modification ; autre lien : effacé
  assert noel_gift_save(ta, g1, 'Pull', 'https://shop.fr/pull', null, null, null, null, 39, 'shop.fr', false)->>'ok' = 'true';
  assert (select ship_max from noel_gifts where id = g1) = 5;
  assert noel_gift_save(ta, g1, 'Pull', 'https://shop.fr/pull', null, null, null, null, 39, 'shop.fr', false, null, null, null, null, 3, 4)->>'ok' = 'true';
  assert (select changed_at from noel_gifts where id = g1) is null, 'délai : pas une modification';
  assert noel_gift_save(ta, g1, 'Pull', 'https://autre.fr/pull', null, null, null, null, 39, 'autre.fr', false)->>'ok' = 'true';
  assert (select ship_min is null and ship_max is null from noel_gifts where id = g1), 'autre lien : ancien délai effacé';
  update noel_gifts set ship_min = 3, ship_max = 6 where id = g1;

  -- 2. « J'offre » : le délai et la date de ma prise, à celui qui offre seulement
  assert noel_take(tb, g1)->>'ok' = 'true';
  select x into it from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g1;
  assert it->'ship' = '[3, 6]'::jsonb, it::text;
  assert (it->>'at')::date = (now() at time zone 'Europe/Paris')::date, it::text;
  assert jsonb_array_length(noel_home(ta)->'offering') = 0, 'rien au propriétaire';
  assert not (noel_list(ta, a)->'gifts'->0 ? 'ship'), 'noel_list ne le renvoie pas';

  -- 3. Textes des stickers : bulle 60, post-it 120
  r := noel_style_save(ta, null, jsonb_build_object('s', jsonb_build_array(
         jsonb_build_object('k', 'b', 't', repeat('b', 60), 'x', 10, 'y', 10, 'z', 2, 'r', 0, 'fl', 0),
         jsonb_build_object('k', 'p', 't', repeat('p', 120), 'q', 0, 'x', 50, 'y', 20, 'z', 2, 'r', 0, 'fl', 0))));
  assert r->>'ok' = 'true', r::text;
  assert char_length((select style->'s'->0->>'t' from noel_members where id = a)) = 60;
  assert char_length((select style->'s'->1->>'t' from noel_members where id = a)) = 120;
  r := noel_style_save(ta, null, jsonb_build_object('s', jsonb_build_array(
         jsonb_build_object('k', 'b', 't', repeat('b', 70), 'x', 10, 'y', 10, 'z', 2, 'r', 0, 'fl', 0))));
  assert coalesce(char_length((select style->'s'->0->>'t' from noel_members where id = a)), 0) <= 60, 'bulle trop longue : coupée ou refusée';
  raise notice 'livraison : tous les essais passent';
end $$;
rollback;
