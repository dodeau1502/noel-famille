-- Essai de la migration 2026-12-31-noel-stickers-plus sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f stickers-plus.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare a bigint; ta text; r jsonb; st jsonb;
begin
  insert into noel_members(name, login) values ('Plus A', 'plus-a') returning id into a;
  ta := noel_new_session(a);

  -- 1. Les nouveaux stickers emoji sont acceptés, avec les anciens et les accroches
  r := noel_style_save(ta, null, '{"s":[{"e":"🐮","x":10,"y":4,"z":2,"r":0,"a":"cv"},{"e":"⭐","x":20,"y":4,"z":2,"r":0},{"e":"🚂","x":30,"y":4,"z":2,"r":0,"a":"g12"},{"e":"⬛","x":40,"y":4,"z":2,"r":0}]}');
  assert r->>'ok' = 'true', r::text;
  st := (select style from noel_members where id = a);
  assert st->'s'->0->>'e' = '🐮' and st->'s'->2->>'e' = '🚂' and st->'s'->3->>'e' = '⬛', st::text;

  -- 2. Ils ne valent QUE pour les stickers : signature, emoji de la fiche, avatar gardent l'ancienne liste
  assert noel_style_save(ta, null, '{"sg":"🐮"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"te":"🐮"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"av":"🐮"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"sg":"⭐"}')->>'ok' = 'true';

  -- 3. Toujours refusés : emoji hors liste, deux points de code, pas du texte
  assert noel_style_save(ta, null, '{"s":[{"e":"🫠","x":1,"y":1,"z":1}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"🐮🐮","x":1,"y":1,"z":1}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"❤️","x":1,"y":1,"z":1}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":12,"x":1,"y":1,"z":1}]}')->>'error' = 'invalid';
  raise notice 'stickers-plus : tout est bon';
end $$;
rollback;
