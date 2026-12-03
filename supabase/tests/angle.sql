-- Essai de la migration 2027-01-01-noel-angle sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f angle.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare a bigint; ta text; r jsonb; st jsonb;
begin
  insert into noel_members(name, login) values ('Angle A', 'angle-a') returning id into a;
  ta := noel_new_session(a);

  -- 1. Tout l'angle, de -180 à 180, pour un sticker accroché ou non ; arrondi à l'entier
  r := noel_style_save(ta, null, '{"s":[{"e":"⭐","x":10,"y":4,"z":2,"r":121,"a":"cv"},{"e":"🎅","x":20,"y":4,"z":2,"r":-180},{"k":"b","t":"Coucou","x":30,"y":4,"z":2,"r":180,"a":"g12"},{"e":"🐮","x":40,"y":4,"z":2,"r":89.6}]}');
  assert r->>'ok' = 'true', r::text;
  st := (select style from noel_members where id = a);
  assert (st->'s'->0->>'r')::int = 121 and (st->'s'->1->>'r')::int = -180 and (st->'s'->2->>'r')::int = 180 and (st->'s'->3->>'r')::int = 90, st::text;

  -- 2. Au-delà : refusé ; pas un nombre : refusé
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"r":181}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"r":-181}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"r":"45"}]}')->>'error' = 'invalid';

  -- 3. Le reste ne change pas : nouveaux stickers, accroches et leurs limites
  assert noel_style_save(ta, null, '{"s":[{"e":"🚂","x":1,"y":1,"z":1,"r":0,"a":"g1"},{"e":"⭐","x":2,"y":1,"z":1,"a":"g1"},{"e":"⭐","x":3,"y":1,"z":1,"a":"g1"}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"🫠","x":1,"y":1,"z":1}]}')->>'error' = 'invalid';
  raise notice 'angle : tout est bon';
end $$;
rollback;
