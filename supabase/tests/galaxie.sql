-- Essai de la migration 2026-12-09-noel-galaxie sur une COPIE jetable (jamais sur la base de production), après style.sql.
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f galaxie.sql
reset role;
do $$
declare a bigint; ta text; gi bigint; r jsonb;
begin
  insert into noel_members(name, login) values ('Galaxie A', 'galaxie-a') returning id into a;
  ta := noel_new_session(a);
  -- Les nouvelles valeurs passent
  assert noel_style_save(ta, null, '{"c":"bleu","f":"espace","p":"galactique","fm":"carre","sp":"sabre","ou":"hyperespace","av":"👽",
    "s":[{"e":"🪐","x":90,"y":4,"z":3,"r":12},{"e":"🛸","x":7,"y":2,"z":2,"r":-14}]}')->>'ok' = 'true';
  r := (select style from noel_members where id = a);
  assert r->>'f' = 'espace' and r->>'p' = 'galactique' and r->>'sp' = 'sabre' and r->>'ou' = 'hyperespace' and r->'s'->0->>'e' = '🪐';
  -- Les anciennes aussi ; une valeur inconnue reste refusée
  assert noel_style_save(ta, null, '{"f":"flocons","sp":"guirlande","ou":"paquet"}')->>'ok' = 'true';
  assert noel_style_save(ta, null, '{"f":"galaxie"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"🫏","x":1,"y":1,"z":1}]}')->>'error' = 'invalid';
  -- Décor d'un cadeau : emoji de l'espace
  insert into noel_gifts(owner_id, title) values (a, 'Essai galaxie') returning id into gi;
  assert noel_gift_deco(ta, gi, '{"em":"🤖"}')->>'ok' = 'true';
  assert (select deco->>'em' from noel_gifts where id = gi) = '🤖';
  raise notice 'galaxie : tous les essais passent';
end $$;
