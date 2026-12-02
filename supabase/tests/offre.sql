-- Essai de la migration 2026-12-12-noel-offre (prix payé, « Qui l'achète ? ») sur une COPIE jetable (jamais sur la base de production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; d bigint; ta text; tb text; tc text; td text; g1 bigint; g2 bigint; r jsonb; o jsonb;
begin
  insert into noel_groups(name) values ('Essai offre') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_members(name, login, pin_hash) values ('Essai C', 'essaic', 'x') returning id into c;
  insert into noel_members(name, login, pin_hash) values ('Essai D', 'essaid', 'x') returning id into d;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, d);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);
  insert into noel_gifts(title, owner_id, price) values ('Pris seul', a, 40) returning id into g1;
  insert into noel_gifts(title, owner_id, price) values ('À plusieurs', a, 90) returning id into g2;

  -- Prix payé sur une prise : seulement le mien, valeurs bornées, effaçable
  assert noel_take(tb, g1) ? 'ok', 'prise';
  assert noel_paid(tc, g1, 35)->>'error' = 'denied', 'prix payé sur la prise d''un autre';
  assert noel_paid(tb, g1, 0)->>'error' = 'invalid', 'prix nul';
  assert noel_paid(tb, g1, 100000)->>'error' = 'invalid', 'prix trop grand';
  r := noel_paid(tb, g1, 35.456); assert r ? 'ok', 'prix payé';
  o := (select x from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g1);
  assert (o->>'paid')::numeric = 35.46, 'prix payé renvoyé à l''offrant ' || o::text;
  r := noel_paid(tb, g1, null); assert r ? 'ok', 'effacer';
  assert (select paid from noel_claims where gift_id = g1) is null, 'prix effacé';

  -- Participation : un seul acheteur
  assert noel_share(tb, g2, 30) ? 'ok' and noel_share(tc, g2, 30) ? 'ok' and noel_share(td, g2, 30) ? 'ok', 'participations';
  assert noel_buyer(ta, g2, true)->>'error' = 'denied', 'non participant';
  assert noel_paid(tb, g2, 88)->>'error' = 'denied', 'prix payé sans être l''acheteur';
  r := noel_buyer(tb, g2, true); assert r ? 'ok', 'B achète';
  assert noel_buyer(tc, g2, true)->>'error' = 'taken', 'un seul acheteur';
  r := noel_bought(tc, g2, true); assert not (select bought from noel_shares where gift_id = g2 and member_id = c), 'C ne coche pas acheté';
  r := noel_bought(tb, g2, true); r := noel_paid(tb, g2, 88); assert r ? 'ok', 'B : acheté et prix';
  assert noel_settled(tb, g2, true)->>'error' = 'denied', 'l''acheteur ne règle pas sa part';
  r := noel_settled(tc, g2, true); assert r ? 'ok', 'C a réglé';

  -- Vu par D (participant) : qui achète, acheté, prix, qui a réglé
  o := (select x from jsonb_array_elements(noel_home(td)->'offering') x where (x->>'id')::bigint = g2);
  assert (select (s->>'buyer')::boolean and (s->>'bought')::boolean and (s->>'paid')::numeric = 88 from jsonb_array_elements(o->'shares') s where s->>'name' = 'Essai B'), 'acheteur vu ' || o::text;
  assert (select (s->>'settled')::boolean from jsonb_array_elements(o->'shares') s where s->>'name' = 'Essai C'), 'part réglée vue';
  assert not (o->>'buyer')::boolean and o->'paid' = 'null'::jsonb, 'D n''est pas l''acheteur';
  o := (select x from jsonb_array_elements(noel_home(tb)->'offering') x where (x->>'id')::bigint = g2);
  assert (o->>'buyer')::boolean and (o->>'bought')::boolean and (o->>'paid')::numeric = 88, 'B voit son rôle ' || o::text;

  -- Règle 1 : rien pour le propriétaire, ni dans noel_list ni dans noel_home
  r := noel_list(ta, a);
  assert not exists (select 1 from jsonb_array_elements(r->'gifts') x where x ? 'taken' or x ? 'shares' or x ? 'paid' or x ? 'buyer' or x ? 'bought'), 'règle 1 (liste)';
  assert noel_home(ta)->'offering' = '[]'::jsonb, 'règle 1 (accueil)';
  -- Les autres qui voient la liste ne voient pas l'achat (seulement les participations, comme avant)
  r := noel_list(tb, a);
  assert not exists (select 1 from jsonb_array_elements(r->'gifts') x, jsonb_array_elements(x->'shares') s where s ? 'buyer' or s ? 'paid'), 'noel_list inchangée';

  -- Ne plus être l'acheteur efface acheté et prix ; un autre peut alors l'être
  r := noel_buyer(tb, g2, false); assert r ? 'ok', 'B arrête';
  assert (select not bought and paid is null from noel_shares where gift_id = g2 and member_id = b), 'acheté et prix effacés';
  r := noel_buyer(tc, g2, true); assert r ? 'ok', 'C reprend l''achat';
  assert not (select settled from noel_shares where gift_id = g2 and member_id = c), 'l''acheteur n''a pas de part à régler';
  -- Retirer sa participation libère la place d'acheteur
  r := noel_release(tc, g2); assert r ? 'ok', 'C se retire';
  r := noel_buyer(td, g2, true); assert r ? 'ok', 'D achète';
end $$;
rollback;
select 'offre : OK';
