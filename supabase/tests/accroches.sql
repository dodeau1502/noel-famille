-- Essai de la migration 2026-12-29-noel-accroches sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f accroches.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare a bigint; ta text; r jsonb; st jsonb;
begin
  insert into noel_members(name, login) values ('Acc A', 'acc-a') returning id into a;
  ta := noel_new_session(a);

  -- 1. Les anciens stickers (sans accroche) restent valides
  r := noel_style_save(ta, null, '{"s":[{"e":"⭐","x":10,"y":40,"z":2,"r":0}]}');
  assert r->>'ok' = 'true', r::text;
  assert not ((select style->'s'->0 from noel_members where id = a) ? 'a');

  -- 2. Accroches permises : couverture, section, occasion, autres idées, carte ; gardées telles quelles
  r := noel_style_save(ta, null, '{"s":[{"e":"⭐","x":10,"y":4,"z":2,"r":0,"a":"cv"},
    {"k":"b","t":"Coucou","x":50,"y":2,"z":1,"r":0,"a":"s:Pour la maison"},{"e":"🎁","x":90,"y":1,"z":1,"r":0,"a":"so"},
    {"e":"🎄","x":90,"y":1,"z":1,"r":5,"a":"sa"},{"k":"p","t":"Taille M","q":1,"x":80,"y":3,"z":2,"r":-4,"a":"g123"}]}');
  assert r->>'ok' = 'true', r::text;
  st := (select style from noel_members where id = a);
  assert st->'s'->0->>'a' = 'cv' and st->'s'->1->>'a' = 's:Pour la maison' and st->'s'->4->>'a' = 'g123', st::text;

  -- 3. Refusés : accroche inconnue, mal formée, pas du texte, nom de section non nettoyé ou trop long
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"gap:12"}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"gabc"}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":12}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"s:  deux  espaces"}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, jsonb_build_object('s', jsonb_build_array(jsonb_build_object('e', '⭐', 'x', 1, 'y', 1, 'z', 1, 'a', 's:' || repeat('x', 31)))))->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"s:"}]}')->>'error' = 'invalid';

  -- 4. Limites : 4 sur la couverture, 2 par carte ou section
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"cv"},{"e":"⭐","x":2,"y":1,"z":1,"a":"cv"},{"e":"⭐","x":3,"y":1,"z":1,"a":"cv"},{"e":"⭐","x":4,"y":1,"z":1,"a":"cv"}]}')->>'ok' = 'true';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"cv"},{"e":"⭐","x":2,"y":1,"z":1,"a":"cv"},{"e":"⭐","x":3,"y":1,"z":1,"a":"cv"},{"e":"⭐","x":4,"y":1,"z":1,"a":"cv"},{"e":"⭐","x":5,"y":1,"z":1,"a":"cv"}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"g7"},{"e":"⭐","x":2,"y":1,"z":1,"a":"g7"},{"e":"⭐","x":3,"y":1,"z":1,"a":"g8"}]}')->>'ok' = 'true';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"g7"},{"e":"⭐","x":2,"y":1,"z":1,"a":"g7"},{"e":"⭐","x":3,"y":1,"z":1,"a":"g7"}]}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1,"z":1,"a":"s:Maison"},{"e":"⭐","x":2,"y":1,"z":1,"a":"s:Maison"},{"e":"⭐","x":3,"y":1,"z":1,"a":"s:Maison"}]}')->>'error' = 'invalid';
  raise notice 'accroches : tout est bon';
end $$;
rollback;
