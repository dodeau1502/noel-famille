-- Essai de la migration 2026-12-17-noel-fiche sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f fiche.sql
reset role;
do $$
declare a bigint; ta text; r jsonb;
begin
  insert into noel_members(name, login) values ('Fiche A', 'fiche-a') returning id into a;
  ta := noel_new_session(a);
  -- Couleur et emoji de la fiche, avec le reste du style
  assert noel_style_save(ta, null, '{"c":"rouge","tc":"bleu","te":"🦄","av":"🐻","fr":"couronne","s":[{"e":"⭐","x":90,"y":500,"z":2,"r":0}]}')->>'ok' = 'true';
  r := (select style from noel_members where id = a);
  assert r->>'tc' = 'bleu' and r->>'te' = '🦄' and r->>'c' = 'rouge' and r->'s'->0->>'y' = '500';
  -- tc garde « sapin » (contrairement à c) ; valeurs inconnues refusées
  assert noel_style_save(ta, null, '{"tc":"sapin"}')->>'ok' = 'true';
  assert (select style->>'tc' from noel_members where id = a) = 'sapin';
  assert noel_style_save(ta, null, '{"tc":"noir"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"te":"🫏"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"te":5}')->>'error' = 'invalid';
  -- Stickers : la borne de y (2026-12-15) est gardée
  assert noel_style_save(ta, null, '{"s":[{"e":"⭐","x":1,"y":1001,"z":1}]}')->>'error' = 'invalid';
  raise notice 'fiche : tous les essais passent';
end $$;
