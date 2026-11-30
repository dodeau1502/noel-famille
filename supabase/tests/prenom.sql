-- Essai de la migration 2026-12-06-noel-prenom sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f prenom.sql
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare p bigint; n bigint; r jsonb;
begin
  insert into noel_members(name, login) values ('Essai Zoé', 'essaizoe') returning id into n;
  insert into noel_members(name, login) values ('Essai Parent', 'essaiparent') returning id into p;
  insert into noel_members(name, login) values ('Essai Enfant', 'essaienfant');
  insert into noel_member_managers(child_id, manager_id) select id, p from noel_members where login = 'essaienfant';
  insert into noel_members(name, login, removed_at) values ('Essai Parti', 'essaiparti', now());
  insert into noel_members(name, login, reset_until) values ('Essai Tard', 'essaitard', now() - interval '1 hour');
  insert into noel_members(name, login, is_admin) values ('Essai Chef', 'essaichef', true);

  r := noel_login('Essai Zoé', ''); assert (r->>'reset')::boolean and (r->>'first')::boolean, 'première fois ' || r;
  assert noel_reset_choose('essaizoe', '12')->>'error' = 'invalid';
  assert noel_reset_choose('essaizoe', '1234') ? 'token', 'choix du code';
  assert noel_reset_choose('essaizoe', '9999')->>'error' = 'denied', 'code déjà choisi';
  assert noel_login('essai zoe', '')->>'error' = 'pin';
  assert noel_login('essaizoe', '1234') ? 'token';
  foreach r in array array[to_jsonb('essaienfant'::text), to_jsonb('essaiparti'::text), to_jsonb('essaitard'::text), to_jsonb('essaichef'::text)] loop
    assert noel_login(r #>> '{}', '')->>'error' = 'denied', 'ouvert à tort ' || r;
    assert noel_reset_choose(r #>> '{}', '1234')->>'error' = 'denied', 'code donné à tort ' || r;
    delete from noel_attempts;
  end loop;
end $$;
rollback;
select 'prenom : OK';
