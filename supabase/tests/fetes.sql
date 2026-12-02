-- Essai de la migration 2026-12-23-noel-fetes sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f fetes.sql
reset role;
do $$
declare a bigint; b bigint; c bigint; d bigint; kid bigint; ta text; tb text; tc text; td text; g bigint; g1 bigint; g2 bigint; r jsonb;
        today date := (now() at time zone 'Europe/Paris')::date; ph text := repeat('ab', 12); ph2 text := repeat('cd', 12);
begin
  insert into noel_members(name, login) values ('Fête A', 'fete-a') returning id into a;
  insert into noel_members(name, login) values ('Fête B', 'fete-b') returning id into b;
  insert into noel_members(name, login) values ('Fête C', 'fete-c') returning id into c;
  insert into noel_members(name, login) values ('Fête D', 'fete-d') returning id into d;      -- hors du groupe
  insert into noel_members(name, login) values ('Fête Kid', 'fete-kid') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai fêtes') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, kid);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);

  -- 1. Style : nouveaux fonds, ouvertures, stickers dessinés ; un dessin inconnu ou une clé en trop est refusé
  assert noel_style_save(ta, null, '{"f":"automne","ou":"enveloppe","s":[{"k":"v","v":"houx","x":10,"y":5,"z":2,"r":0}]}')->>'ok' = 'true', 'style des fêtes';
  assert (select style from noel_members where id = a) = '{"f":"automne","ou":"enveloppe","s":[{"k":"v","v":"houx","x":10,"y":5,"z":2,"r":0}]}'::jsonb;
  assert noel_style_save(ta, null, '{"ou":"gratter"}')->>'ok' = 'true';
  assert noel_style_save(ta, null, '{"f":"fete","ou":"rideaux"}')->>'ok' = 'true';
  assert noel_style_save(ta, null, '{"ou":"neige","f":"printemps"}')->>'ok' = 'true';
  assert noel_style_save(ta, null, '{"f":"ete"}')->>'ok' = 'true';
  assert noel_style_save(ta, null, '{"s":[{"k":"v","v":"licorne","x":1,"y":1,"z":1}]}')->>'error' = 'invalid', 'dessin inconnu';
  assert noel_style_save(ta, null, '{"s":[{"k":"v","x":1,"y":1,"z":1}]}')->>'error' = 'invalid', 'dessin sans nom';
  assert noel_style_save(ta, null, '{"s":[{"k":"v","v":"houx","e":"🎄","x":1,"y":1,"z":1}]}')->>'error' = 'invalid', 'clé en trop';
  assert noel_style_save(ta, null, '{"ou":"feu"}')->>'error' = 'invalid', 'ouverture inconnue';

  -- 2. Vœux : pas le bon jour → invalid
  update noel_members set birth_month = extract(month from today + 3)::int, birth_day = extract(day from today + 3)::int where id = a;
  assert noel_birthday_wish(tb, a)->>'error' = 'invalid', 'pas son anniversaire';
  assert noel_birthday_wishes(tb, a)->>'today' = 'false';
  -- le bon jour
  update noel_members set birth_month = extract(month from today)::int, birth_day = extract(day from today)::int where id in (a, kid);
  assert noel_birthday_wish(ta, a)->>'error' = 'denied', 'à soi-même';
  assert noel_birthday_wish(ta, kid)->>'error' = 'denied', 'une liste qu''on gère';
  assert noel_birthday_wish(td, a)->>'error' = 'denied', 'quelqu''un qu''on ne voit pas';
  assert noel_birthday_wishes(td, a)->>'error' = 'denied';
  assert noel_birthday_wish(tb, a)->>'ok' = 'true';
  assert noel_birthday_wish(tb, a)->>'ok' = 'true', 'deux fois : sans effet';
  assert noel_birthday_wish(tc, a)->>'ok' = 'true';
  r := noel_birthday_wishes(ta, a);
  assert r->>'today' = 'true' and (r->>'count')::int = 2 and r->'names' = '["Fête B", "Fête C"]'::jsonb and r->'mine' is null, 'la personne voit les prénoms';
  r := noel_birthday_wishes(tb, a);
  assert (r->>'count')::int = 2 and r->>'mine' = 'true' and r->'names' is null, 'les autres : leur vœu et le nombre';
  assert noel_birthday_wish(tb, kid)->>'ok' = 'true';
  assert noel_birthday_wishes(ta, kid)->'names' = '["Fête B"]'::jsonb, 'qui gère voit les prénoms';
  update noel_members set removed_at = now() where id = c;
  assert (noel_birthday_wishes(ta, a)->>'count')::int = 1, 'compte supprimé : ne compte plus';
  update noel_members set removed_at = null where id = c;
  -- jamais effacé
  begin
    delete from noel_birthday_wishes where owner_id = a;
    assert false, 'delete accepté';
  exception when others then
    if sqlerrm = 'delete accepté' then raise; end if;
  end;

  -- 3. Souvenirs : seulement sur un cadeau reçu, par la personne ou qui gère sa liste
  insert into noel_gifts(title, owner_id) values ('Reçu', a) returning id into g1;
  insert into noel_gifts(title, owner_id) values ('Pas encore reçu', a) returning id into g2;
  insert into noel_photos(id, member_id, data) values (ph, a, decode(repeat('ff', 200), 'hex')), (ph2, b, decode(repeat('ff', 200), 'hex'));
  assert noel_souvenir_save(ta, g2, 'Trop tôt', null)->>'error' = 'invalid', 'cadeau pas encore reçu';
  update noel_gifts set received_at = now() where id = g1;
  assert noel_souvenir_save(tb, g1, 'Pas à moi', null)->>'error' = 'denied', 'quelqu''un qui offre';
  assert noel_souvenirs(tb, a)->>'error' = 'denied', 'les autres ne lisent rien';
  assert noel_souvenir_save(ta, g1, 'Offert par Mamie, j''adore !', ph2)->>'error' = 'invalid', 'photo d''un autre';
  assert noel_souvenir_save(ta, g1, repeat('x', 201), null)->>'error' = 'invalid', 'mot trop long';
  assert noel_souvenir_save(ta, g1, '  Offert   par Mamie, j''adore !  ', ph)->>'ok' = 'true';
  r := noel_souvenirs(ta, null)->'souvenirs';
  assert r->(g1::text) = jsonb_build_object('n', 'Offert par Mamie, j''adore !', 'i', ph), 'souvenir gardé, texte nettoyé';
  assert r->(g2::text) is null;
  -- l'autre gestionnaire d'un enfant garde la photo déjà là
  insert into noel_member_managers(child_id, manager_id) values (kid, b);
  insert into noel_gifts(title, owner_id, received_at) values ('Reçu Kid', kid, now()) returning id into g2;
  assert noel_souvenir_save(ta, g2, 'Pour Kid', ph)->>'ok' = 'true';
  assert noel_souvenir_save(tb, g2, 'Pour Kid, modifié', ph)->>'ok' = 'true', 'photo déjà sur le souvenir';
  assert noel_souvenirs(tb, kid)->'souvenirs'->(g2::text)->>'n' = 'Pour Kid, modifié';
  -- vider : plus rien à montrer, la ligne reste (journalisée)
  assert noel_souvenir_save(ta, g1, '', '')->>'ok' = 'true';
  assert noel_souvenirs(ta, null)->'souvenirs'->(g1::text) is null;
  assert exists (select 1 from noel_souvenirs where gift_id = g1);
  begin
    delete from noel_souvenirs where gift_id = g1;
    assert false, 'delete accepté';
  exception when others then
    if sqlerrm = 'delete accepté' then raise; end if;
  end;
  raise notice 'fêtes : tous les essais passent';
end $$;
