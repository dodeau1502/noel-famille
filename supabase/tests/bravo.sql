-- Essai de la migration 2026-12-21-noel-bravo sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f bravo.sql
reset role;
do $$
declare a bigint; b bigint; c bigint; d bigint; kid bigint; ta text; tb text; tc text; td text; g bigint; r jsonb;
begin
  insert into noel_members(name, login, style) values ('Bravo A', 'bravo-a', '{"c":"rouge"}') returning id into a;
  insert into noel_members(name, login) values ('Bravo B', 'bravo-b') returning id into b;
  insert into noel_members(name, login) values ('Bravo C', 'bravo-c') returning id into c;
  insert into noel_members(name, login) values ('Bravo D', 'bravo-d') returning id into d;     -- hors du groupe
  insert into noel_members(name, login, style) values ('Bravo Kid', 'bravo-kid', '{"c":"vert"}') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai bravo') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, kid);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);

  -- 1. Qui peut réagir
  assert noel_style_like(ta, a, true)->>'error' = 'denied', 'sa propre liste';
  assert noel_style_like(ta, kid, true)->>'error' = 'denied', 'une liste qu''on gère';
  assert noel_style_like(td, a, true)->>'error' = 'denied', 'une liste qu''on ne voit pas';
  assert noel_style_like(ta, b, true)->>'error' = 'invalid', 'liste non décorée';
  assert noel_style_like(tb, a, true)->>'ok' = 'true';
  assert noel_style_like(tb, a, true)->>'ok' = 'true', 'deux fois : sans effet';
  assert noel_style_like(tc, a, true)->>'ok' = 'true';

  -- 2. Le propriétaire voit les prénoms ; les autres, leur réaction et le nombre
  r := noel_style_likes(ta, a);
  assert (r->>'count')::int = 2 and r->'names' = '["Bravo B", "Bravo C"]'::jsonb and r->'mine' is null;
  r := noel_style_likes(tb, a);
  assert (r->>'count')::int = 2 and r->>'mine' = 'true' and r->'names' is null, 'un autre voit les prénoms';
  assert noel_style_likes(td, a)->>'error' = 'denied';

  -- 3. Retirer : la ligne reste (jamais effacée), le nombre baisse
  assert noel_style_like(tb, a, false)->>'ok' = 'true';
  assert exists (select 1 from noel_style_likes where owner_id = a and member_id = b and liked_at is null);
  r := noel_style_likes(ta, a);
  assert (r->>'count')::int = 1 and r->'names' = '["Bravo C"]'::jsonb;
  assert noel_style_likes(tb, a)->>'mine' = 'false';

  -- 4. Un gestionnaire voit les prénoms pour la liste de l'enfant ; un compte supprimé ne compte plus
  assert noel_style_like(tc, kid, true)->>'ok' = 'true';
  assert noel_style_likes(ta, kid)->'names' = '["Bravo C"]'::jsonb;
  update noel_members set removed_at = now() where id = c;
  assert (noel_style_likes(ta, a)->>'count')::int = 0;
  update noel_members set removed_at = null where id = c;

  -- 5. Jamais effacée
  begin
    delete from noel_style_likes where owner_id = a;
    assert false, 'delete accepté';
  exception when others then
    if sqlerrm = 'delete accepté' then raise; end if;
  end;
  raise notice 'bravo : tous les essais passent';
end $$;
