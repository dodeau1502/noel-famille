-- Essai de la migration 2027-01-23-noel-prix sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f prix.sql
reset role;
do $$
declare a bigint; b bigint; c bigint; d bigint; kid bigint; grp bigint; g1 bigint; g2 bigint; gk bigint;
        ta text; tb text; tc text; td text; r jsonb; i int;
begin
  insert into noel_members(name, login) values ('Prix A', 'prix-a') returning id into a;
  insert into noel_members(name, login) values ('Prix B', 'prix-b') returning id into b;
  insert into noel_members(name, login) values ('Prix C', 'prix-c') returning id into c;
  insert into noel_members(name, login) values ('Prix D', 'prix-d') returning id into d;          -- hors du groupe
  insert into noel_members(name, login) values ('Prix Kid', 'prix-kid') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai prix') returning id into grp;
  insert into noel_group_members(group_id, member_id) values (grp, a), (grp, b), (grp, c), (grp, kid);
  insert into noel_gifts(owner_id, title, price) values (a, 'Casque', 45) returning id into g1;
  insert into noel_gifts(owner_id, title) values (a, 'Livre') returning id into g2;
  insert into noel_gifts(owner_id, title, price) values (kid, 'Puzzle', 20) returning id into gk;
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);

  -- 1. Refus : son propre cadeau, une liste gérée, hors du groupe, prix faux, session inconnue
  assert noel_price_tip(ta, g1, 39)->>'error' = 'denied', 'pas son cadeau';
  assert noel_price_tip(ta, gk, 18)->>'error' = 'denied', 'pas une liste gérée';
  assert noel_price_tip(td, g1, 39)->>'error' = 'denied', 'hors du groupe';
  assert noel_price_tip(tb, g1, 0)->>'error' = 'invalid', 'prix nul';
  assert noel_price_tip(tb, g1, 100000)->>'error' = 'invalid', 'prix trop grand';
  assert noel_price_tip('x', g1, 39)->>'error' = 'session';
  assert noel_price_tips('x')->>'error' = 'session';
  assert noel_price_tip_answer(tb, g1, 39)->>'error' = 'denied', 'B ne répond pas pour A';

  -- 2. Règle 1 : même réponse pour un cadeau libre ou pris
  assert noel_take(tc, g2) ? 'ok', 'C prend le livre';
  assert noel_price_tip(tb, g1, 39) = noel_price_tip(tc, g2, 12), 'même réponse libre ou pris';
  assert noel_price_tip(tb, gk, 18)->>'ok' = 'true', 'liste de Kid';

  -- 3. A voit les suggestions de sa liste et de Kid, sans prénom ; B voit les siennes
  update noel_price_tips set tipped_at = now() - interval '1 minute' where member_id = b and gift_id = g1;
  assert noel_price_tip(tc, g1, 40)->>'ok' = 'true', 'C aussi, autre prix (plus récent)';
  r := noel_price_tips(ta);
  assert jsonb_array_length(r->'lists') = 3, '3 cadeaux à vérifier, reçu ' || r::text;
  assert r::text not like '%Prix B%' and r::text not like '%Prix C%', 'anonyme : aucun prénom';
  assert r->'lists' @> jsonb_build_array(jsonb_build_object('gift', g1, 'old', 45, 'price', 40, 'n', 2)), 'le plus récent, 2 suggestions ; reçu ' || r::text;
  assert r->'lists' @> jsonb_build_array(jsonb_build_object('gift', gk, 'owner', kid, 'price', 18, 'n', 1)), 'liste gérée';
  assert r->'lists'->0->>'owner' = a::text, 'sa liste d''abord';
  assert not (r::text like '%taken%' or r::text like '%by%'), 'rien sur les réservations';
  r := noel_price_tips(tb);
  assert r->'lists' = '[]'::jsonb and r->'mine' = jsonb_build_object(g1::text, 39, gk::text, 18), 'B : ses suggestions, reçu ' || r::text;
  assert noel_price_tips(td)->'lists' = '[]'::jsonb, 'D ne voit rien';

  -- 4. « Mettre à jour » : le prix change, sans compter comme une modification ; plus rien en cours
  assert noel_price_tip_answer(ta, g1, 40)->>'ok' = 'true';
  assert (select price from noel_gifts where id = g1) = 40, 'prix posé';
  assert (select changed_at from noel_gifts where id = g1) is null, 'pas une modification';
  assert not noel_price_tips(ta)->'lists' @> jsonb_build_array(jsonb_build_object('gift', g1)), 'g1 réglé';
  assert noel_price_tips(tb)->'mine' = jsonb_build_object(gk::text, 18), 'B : g1 n''est plus en cours';

  -- 5. « Non » : rien ne change ; une nouvelle suggestion après la réponse compte de nouveau
  assert noel_price_tip_answer(ta, g2, null)->>'ok' = 'true';
  assert (select price from noel_gifts where id = g2) is null, 'Non : prix inchangé';
  assert not noel_price_tips(ta)->'lists' @> jsonb_build_array(jsonb_build_object('gift', g2)), 'g2 réglé';
  update noel_price_tip_seen set seen_at = now() - interval '1 minute' where gift_id = g2;   -- (une seule transaction : now() ne bouge pas)
  assert noel_price_tip(tc, g2, 14)->>'ok' = 'true';
  assert noel_price_tips(ta)->'lists' @> jsonb_build_array(jsonb_build_object('gift', g2, 'price', 14, 'n', 1)), 'nouvelle suggestion';

  -- 6. Le prix déjà égal ferme la suggestion ; retirer (null) aussi ; le gestionnaire répond pour Kid
  update noel_gifts set price = 14 where id = g2;
  assert not noel_price_tips(ta)->'lists' @> jsonb_build_array(jsonb_build_object('gift', g2)), 'prix déjà à jour';
  assert noel_price_tip(tb, gk, null)->>'ok' = 'true', 'B retire sa suggestion';
  assert not noel_price_tips(ta)->'lists' @> jsonb_build_array(jsonb_build_object('gift', gk)), 'retirée';
  assert noel_price_tip(tb, gk, 17)->>'ok' = 'true';
  assert noel_price_tip_answer(ta, gk, 17)->>'ok' = 'true', 'le gestionnaire met à jour';
  assert (select price from noel_gifts where id = gk) = 17;

  -- 7. Plafond : 20 par heure
  for i in 1..30 loop
    insert into noel_gifts(owner_id, title) values (a, 'Idée ' || i) returning id into g2;
    r := noel_price_tip(tb, g2, 10 + i);
    exit when r ? 'error';
  end loop;
  assert r->>'error' = 'throttled', 'plafond, reçu ' || r::text;

  -- 8. Usage : jamais les suggestions de prix
  assert noel_usage_deny('noel_price_tip') and noel_usage_deny('ptip'), 'usage refusé';
  raise notice 'prix : tous les essais passent';
end $$;
