-- Essai de la migration 2027-01-13-noel-port sur une COPIE jetable (jamais sur la production).
reset role;
do $$
declare a bigint; b bigint; d bigint; kid bigint; g bigint; ta text; tb text; td text; gid bigint; gk bigint; r jsonb; ch timestamptz;
begin
  insert into noel_members(name, login) values ('Port A', 'port-a') returning id into a;
  insert into noel_members(name, login) values ('Port B', 'port-b') returning id into b;
  insert into noel_members(name, login) values ('Port D', 'port-d') returning id into d;       -- hors du groupe
  insert into noel_members(name, login) values ('Port Kid', 'port-kid') returning id into kid;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai port') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, kid);
  ta := noel_new_session(a); tb := noel_new_session(b); td := noel_new_session(d);
  insert into noel_gifts(owner_id, title, price) values (a, 'Casque', 50) returning id into gid;
  insert into noel_gifts(owner_id, title) values (kid, 'Puzzle') returning id into gk;
  select changed_at into ch from noel_gifts where id = gid;

  assert noel_gift_port('x', gid, 4.9)->>'error' = 'session';
  assert noel_gift_port(tb, gid, 4.9)->>'error' = 'denied', 'pas le cadeau d''un autre';
  assert noel_gift_port(ta, gid, -1)->>'error' = 'invalid';
  assert noel_gift_port(ta, gid, 1000)->>'error' = 'invalid';
  assert noel_gift_port(ta, gid, 999.999)->>'error' = 'invalid', 'arrondi à 1000';
  assert noel_gift_port(ta, gid, 'NaN')->>'error' = 'invalid';
  assert noel_gift_port(ta, gid, 4.90)->>'ok' = 'true';
  assert noel_gift_port(ta, gk, 0)->>'ok' = 'true', 'qui gère la liste, livraison gratuite';
  assert (select changed_at is not distinct from ch from noel_gifts where id = gid), 'pas une modification';

  r := noel_ports(tb)->'ports';
  assert (r->>gid::text)::numeric = 4.9 and (r->>gk::text)::numeric = 0, 'B voit les frais : ' || r::text;
  r := noel_ports(td)->'ports';
  assert not r ? gid::text and not r ? gk::text, 'hors du groupe : rien';
  assert noel_ports('x')->>'error' = 'session';

  -- Règle 1 : même réponse libre ou pris
  assert noel_take(tb, gid)->>'ok' = 'true';
  assert noel_gift_port(ta, gid, 5)->>'ok' = 'true';
  assert noel_gift_port(ta, gid, null)->>'ok' = 'true', 'effacer';
  assert not (noel_ports(ta)->'ports') ? gid::text;
  -- Port payé par celui qui offre : à lui seul
  assert noel_paid_port(ta, gid, 3)->>'error' = 'denied', 'le propriétaire n''offre pas son cadeau';
  assert noel_paid_port(tb, gid, -1)->>'error' = 'invalid';
  assert noel_paid_port(tb, gid, 6.5)->>'ok' = 'true';
  assert (noel_ports(tb)->'paid'->>gid::text)::numeric = 6.5;
  assert noel_ports(ta)->'paid' = '{}'::jsonb, 'règle 1 : rien pour le propriétaire';
  assert noel_paid_port(tb, gid, null)->>'ok' = 'true';
  assert noel_ports(tb)->'paid' = '{}'::jsonb, 'port payé effacé';
  raise notice 'port : OK';
end $$;
