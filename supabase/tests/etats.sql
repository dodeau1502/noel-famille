-- Essai de la migration 2027-01-03-noel-etats (À commander, Commandé, Livré dans « J'offre ») sur une COPIE jetable (jamais la production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; d bigint; ta text; tb text; tc text; td text; g1 bigint; g2 bigint; g3 bigint; r jsonb;
begin
  insert into noel_groups(name) values ('Essai états') returning id into g;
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
  assert noel_share(tc, g2, 30) ? 'ok' and noel_share(td, g2, 30) ? 'ok' and noel_buyer(tc, g2, true) ? 'ok', 'participations, C achète';

  -- Choix à la main : seulement sur ce que j'offre, valeurs fermées
  assert noel_offer_state(ta, g1, 'ordered')->>'error' = 'denied', 'pas le propriétaire';
  assert noel_offer_state(tb, g3, 'ordered')->>'error' = 'denied', 'pas un cadeau libre';
  assert noel_offer_state(tb, g1, 'envoye')->>'error' = 'invalid', 'état inconnu';
  r := noel_offer_state(tb, g1, 'ordered'); assert r ? 'ok', 'commandé ' || r::text;
  assert (select bought from noel_claims where gift_id = g1), 'commandé = acheté';
  assert (noel_tracks(tb)->'tracks'->g1::text->>'state') = 'ordered', 'état rendu';
  r := noel_offer_state(tb, g1, 'delivered'); assert (select bought from noel_claims where gift_id = g1), 'livré = acheté';
  r := noel_offer_state(tb, g1, 'todo'); assert not (select bought from noel_claims where gift_id = g1), 'à commander = pas acheté';
  assert noel_tracks(ta)->'tracks' = '{}'::jsonb, 'règle 1 : rien au propriétaire';

  -- Le lien gère : poser un suivi coche « acheté » et efface « à commander »
  r := noel_track_save(tb, g1, '6A12345678901', null); assert r ? 'ok', 'suivi';
  assert (select bought from noel_claims where gift_id = g1), 'suivi = acheté';
  assert (select state is null from noel_tracks where gift_id = g1 and member_id = b), '« à commander » effacé';
  -- Livré par le transporteur : acheté (participation : seulement l'acheteur)
  r := noel_offer_state(tb, g1, 'todo');
  r := noel_track_result(g1, b, '6A12345678901', true, 'Delivered', 'Livré', null, now());
  assert (select bought from noel_claims where gift_id = g1), 'livré par 17TRACK = acheté';
  r := noel_track_save(td, g2, 'CB123456789FR', null); assert r ? 'ok', 'participant non acheteur';
  assert not (select bought from noel_shares where gift_id = g2 and member_id = d), 'non acheteur : rien coché';
  r := noel_offer_state(tc, g2, 'ordered');
  assert (select bought from noel_shares where gift_id = g2 and member_id = c), 'acheteur : coché';

  -- Retirer le suivi garde l'état choisi à la main ; sans état, la ligne part
  r := noel_offer_state(tb, g1, 'delivered');
  r := noel_track_save(tb, g1, '', ''); assert r ? 'ok', 'retirer le suivi';
  assert (select number is null and url is null and state = 'delivered' from noel_tracks where gift_id = g1 and member_id = b), 'état gardé';
  assert not exists (select 1 from jsonb_array_elements(noel_track_due()->'items') x where (x->>'gift')::bigint = g1), 'plus rien à relire';
  r := noel_track_save(td, g2, '', ''); assert not exists (select 1 from noel_tracks where gift_id = g2 and member_id = d), 'sans état : supprimée';
  raise notice 'etats.sql : tout est bon';
end $$;
rollback;
