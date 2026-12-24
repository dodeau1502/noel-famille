-- Essai de la migration 2026-12-11-noel-annee (liste toute l'année) sur une COPIE jetable (jamais sur la base de production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; ta text; tb text; tc text;
        g1 bigint; g2 bigint; g3 bigint; g4 bigint; avant timestamptz := noel_season_start() - interval '5 days';
        an int := extract(year from noel_season_start() at time zone 'Europe/Paris')::int; r jsonb; ids jsonb;
begin
  -- Le 25 décembre à midi (Paris) ouvre la saison suivante (2027-01-28-noel-recus)
  assert noel_season_start('2026-12-25 11:59:59 Europe/Paris') = '2025-12-25 12:00 Europe/Paris'::timestamptz, 'veille de la bascule';
  assert noel_season_start('2026-12-25 12:00 Europe/Paris') = '2026-12-25 12:00 Europe/Paris'::timestamptz, 'bascule';
  assert noel_season_start('2027-03-01 Europe/Paris') = '2026-12-25 12:00 Europe/Paris'::timestamptz, 'pendant l''année';

  insert into noel_groups(name) values ('Essai année') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_members(name, login, pin_hash) values ('Essai C', 'essaic', 'x') returning id into c;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c);
  insert into noel_gifts(title, owner_id) values ('Pris au dernier Noël', a) returning id into g1;
  insert into noel_gifts(title, owner_id) values ('Pris cette année', a) returning id into g2;
  insert into noel_gifts(title, owner_id) values ('Participation au dernier Noël', a) returning id into g3;
  insert into noel_gifts(title, owner_id) values ('Libre', a) returning id into g4;
  insert into noel_claims(gift_id, claimed_by, member_id, claimed_at) values (g1, 'Essai B', b, avant), (g2, 'Essai B', b, now());
  insert into noel_shares(gift_id, member_id, amount, created_at) values (g3, c, 20, avant);

  -- Depuis 2027-01-28-noel-recus, plus rien d'automatique : la personne valide ce qu'elle a reçu (détail : recus.sql)
  assert noel_received(g1) is null and noel_received(g3) is null, 'pas reçus tant que la personne ne l''a pas dit';
  r := noel_received_answer(ta, g1, 'yes'); assert r ? 'ok', 'validation';
  r := noel_received_answer(ta, g3, 'yes'); assert r ? 'ok', 'validation';
  assert noel_received(g1) = an and noel_received(g3) = an, 'reçus au Noël passé';
  assert noel_received(g2) is null and noel_received(g4) is null, 'pas encore reçus';

  -- Propriétaire : les reçus quittent la liste et passent dans « received », sans rien dire de cette saison (règle 1)
  r := noel_list(ta, a);
  select jsonb_agg(x->'id' order by (x->>'id')::bigint) into ids from jsonb_array_elements(r->'gifts') x;
  assert ids = jsonb_build_array(g2, g4), 'liste du propriétaire ' || ids;
  assert not exists (select 1 from jsonb_array_elements(r->'gifts') x where x ? 'taken' or x ? 'by' or x ? 'shares' or x ? 'mine'), 'règle 1';
  select jsonb_agg(x->'id' order by (x->>'id')::bigint) into ids from jsonb_array_elements(r->'received') x;
  assert ids = jsonb_build_array(g1, g3), 'déjà reçus ' || ids;
  assert (r->'received'->0->>'year')::int = an, 'année du Noël';
  assert (noel_home(ta)->'me'->>'count')::int = 2, 'compteur du propriétaire';

  -- Offrant : les reçus disparaissent aussi, la prise de cette année reste
  r := noel_list(tb, a);
  select jsonb_agg(x->'id' order by (x->>'id')::bigint) into ids from jsonb_array_elements(r->'gifts') x;
  assert ids = jsonb_build_array(g2, g4), 'liste vue par B ' || ids;
  assert r->'received' = '[]'::jsonb, 'les reçus ne sont montrés qu''au propriétaire';
  assert (select (x->>'taken')::boolean and (x->>'mine')::boolean from jsonb_array_elements(r->'gifts') x where (x->>'id')::bigint = g2), 'pris par moi';
  r := noel_home(tb);
  assert jsonb_array_length(r->'offering') = 1 and (r->'offering'->0->>'id')::bigint = g2, 'J''offre : cette saison seulement';
  assert (select (m->>'count')::int = 2 and (m->>'offered')::int = 1 from jsonb_array_elements(r->'groups') gr, jsonb_array_elements(gr->'members') m
           where (m->>'id')::bigint = a), 'compteurs de l''accueil';
  assert jsonb_array_length(noel_home(tc)->'offering') = 0, 'participation passée retirée de J''offre';

  -- Un cadeau reçu ne se reprend pas, ne se rejoint pas, ne s'annule pas
  assert noel_take(tc, g1)->>'error' = 'denied', 'reprise';
  assert noel_share(tb, g3, 10)->>'error' = 'denied', 'participation sur un reçu';
  assert noel_share(tc, g1, 10)->>'error' = 'denied', 'participation sur un pris reçu';
  r := noel_release(tb, g1); assert r->>'error' = 'denied', 'annulation d''un Noël passé';
  assert exists (select 1 from noel_claims where gift_id = g1), 'prise passée gardée';
  r := noel_release(tc, g3); assert r->>'error' = 'denied', 'retrait d''une participation passée';
  assert exists (select 1 from noel_shares where gift_id = g3), 'participation passée gardée';
  -- Ce qui est pris pendant l'année s'annule comme avant
  -- (un « and » n'est pas évalué de gauche à droite : l'appel et la vérification sont séparés)
  r := noel_release(tb, g2); assert r ? 'ok', 'annulation de cette saison';
  assert not exists (select 1 from noel_claims where gift_id = g2), 'prise de cette saison retirée';
  assert noel_take(tc, g4) ? 'ok', 'prise pendant l''année';
end $$;
rollback;
select 'annee : OK';
