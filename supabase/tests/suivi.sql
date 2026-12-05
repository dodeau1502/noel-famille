-- Essai de la migration 2027-01-02-noel-suivi (suivi de colis dans « J'offre ») sur une COPIE jetable (jamais sur la base de production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; d bigint; ta text; tb text; tc text; td text; g1 bigint; g2 bigint; g3 bigint; r jsonb; n int;
begin
  insert into noel_groups(name) values ('Essai suivi') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_members(name, login, pin_hash) values ('Essai C', 'essaic', 'x') returning id into c;
  insert into noel_members(name, login, pin_hash) values ('Essai D', 'essaid', 'x') returning id into d;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, d);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);
  insert into noel_gifts(title, owner_id, price) values ('Pris seul', a, 40) returning id into g1;
  insert into noel_gifts(title, owner_id, price) values ('À plusieurs', a, 90) returning id into g2;
  insert into noel_gifts(title, owner_id, price) values ('Libre', a, 10) returning id into g3;
  assert noel_take(tb, g1) ? 'ok', 'prise';
  assert noel_share(tc, g2, 30) ? 'ok' and noel_share(td, g2, 30) ? 'ok', 'participations';

  -- Seulement sur un cadeau que j'offre ; numéro et lien vérifiés
  assert noel_track_save(ta, g1, '6A12345678901', null)->>'error' = 'denied', 'le propriétaire ne pose rien';
  assert noel_track_save(tc, g1, '6A12345678901', null)->>'error' = 'denied', 'pas sur la prise d''un autre';
  assert noel_track_save(tb, g3, '6A12345678901', null)->>'error' = 'denied', 'pas sur un cadeau libre';
  assert noel_track_save(tb, g1, 'ABCDEFGH', null)->>'error' = 'invalid', 'numéro sans chiffre';
  assert noel_track_save(tb, g1, '12', null)->>'error' = 'invalid', 'numéro trop court';
  assert noel_track_save(tb, g1, null, 'javascript:alert(1)')->>'error' = 'invalid', 'lien http(s) seulement';
  r := noel_track_save(tb, g1, ' 6a 1234 5678 901 ', 'https://www.laposte.fr/outils/suivre-vos-envois?code=6A12345678901');
  assert r ? 'ok', 'suivi posé ' || r::text;
  assert (select number from noel_tracks where gift_id = g1 and member_id = b) = '6A12345678901', 'numéro nettoyé';
  r := noel_track_save(tc, g2, null, 'https://www.amazon.fr/progress-tracker/package?orderId=1'); assert r ? 'ok', 'participant, lien seul';
  r := noel_track_save(td, g2, 'CB123456789FR', null); assert r ? 'ok', 'chaque participant a le sien';

  -- Mes suivis seulement
  r := noel_tracks(tb)->'tracks'; assert r ? g1::text and not r ? g2::text, 'B voit le sien ' || r::text;
  assert (r -> g1::text ->> 'number') = '6A12345678901', 'numéro rendu';
  assert noel_tracks(ta)->'tracks' = '{}'::jsonb, 'règle 1 : rien au propriétaire';
  assert (noel_tracks(tc)->'tracks' -> g2::text ->> 'url') like 'https://www.amazon.fr/%', 'C voit son lien';
  -- Règle 1 : ni la liste ni l'accueil du propriétaire ne parlent de suivi
  assert noel_list(ta, a)::text not like '%6A12345678901%' and noel_home(ta)::text not like '%6A12345678901%', 'rien dans noel_list ni noel_home du propriétaire';

  -- Le serveur : à relire (le lien seul n'est pas relu)
  r := noel_track_due()->'items';
  assert (select count(*) from jsonb_array_elements(r) x where (x->>'gift')::bigint in (g1, g2)) = 2, 'deux numéros à relire ' || r::text;
  -- Premier état : en route, pas de notification
  insert into noel_push_subs(endpoint, member_id, p256dh, auth) values ('https://push.example/b', b, repeat('A', 60), repeat('B', 16));
  r := noel_track_result(g1, b, '6A12345678901', true, 'InTransit', 'Pris en charge', 'Lyon', '2026-12-05T10:00:00Z');
  assert r->'items' = '[]'::jsonb, 'en route : pas de notification';
  assert (select registered and status = 'InTransit' and place = 'Lyon' and checked_at is not null from noel_tracks where gift_id = g1 and member_id = b), 'état écrit';
  assert not exists (select 1 from jsonb_array_elements(noel_track_due()->'items') x where (x->>'gift')::bigint = g1 and (x->>'member')::bigint = b), 'pas relu avant 15 min';
  -- Mauvais numéro (changé entre-temps) : rien
  r := noel_track_result(g1, b, 'AUTRE123', true, 'Delivered', 'x', null, null);
  assert r->'items' = '[]'::jsonb and (select status from noel_tracks where gift_id = g1 and member_id = b) = 'InTransit', 'numéro périmé ignoré';
  -- Livré : notification à B seulement, une seule fois
  r := noel_track_result(g1, b, '6A12345678901', true, 'Delivered', 'Votre colis est livré', 'Paris', '2026-12-06T09:00:00Z');
  assert jsonb_array_length(r->'items') = 1 and r->'items'->0->>'endpoint' = 'https://push.example/b', 'notification à B ' || r::text;
  assert r->'items'->0->>'body' like 'Pris seul (pour Essai A)%', 'message ' || r::text;
  assert (select delivered_at = '2026-12-06T09:00:00Z' from noel_tracks where gift_id = g1 and member_id = b), 'date de livraison';
  r := noel_track_result(g1, b, '6A12345678901', true, 'Delivered', 'Votre colis est livré', 'Paris', '2026-12-06T09:00:00Z');
  assert r->'items' = '[]'::jsonb, 'pas deux fois';
  assert not exists (select 1 from jsonb_array_elements(noel_track_due()->'items') x where (x->>'gift')::bigint = g1 and (x->>'member')::bigint = b), 'livré : plus relu';
  -- État inconnu : ignoré, rien de cassé
  r := noel_track_result(g2, d, 'CB123456789FR', true, 'Bizarre', null, null, null);
  assert (select status is null and registered from noel_tracks where gift_id = g2 and member_id = d), 'état inconnu ignoré';

  -- Nouveau numéro : on repart de zéro ; le journal garde l'ancien
  r := noel_track_save(tb, g1, 'CB999999999FR', null); assert r ? 'ok', 'changer';
  assert (select status is null and not registered and delivered_at is null from noel_tracks where gift_id = g1 and member_id = b), 'remis à zéro';
  assert exists (select 1 from noel_journal where tbl = 'noel_tracks' and data->>'number' = '6A12345678901'), 'ancien numéro journalisé';
  -- Retirer (les deux vides)
  r := noel_track_save(tb, g1, '', ''); assert r ? 'ok', 'retirer';
  assert not exists (select 1 from noel_tracks where gift_id = g1 and member_id = b), 'retiré';
  -- Les relectures du serveur ne remplissent pas le journal
  n := (select count(*) from noel_journal where tbl = 'noel_tracks' and (data->>'member_id')::bigint = d);
  assert n = 0, 'relectures non journalisées ' || n;
  -- 20 changements par jour au plus
  for i in 1..25 loop r := noel_track_save(td, g2, 'CB' || lpad(i::text, 9, '0') || 'FR', null); exit when r ? 'error'; end loop;
  assert r->>'error' = 'throttled', 'limite par jour ' || r::text;
  raise notice 'suivi.sql : tout est bon';
end $$;
rollback;
