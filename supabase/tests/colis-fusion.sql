-- Essai de la migration 2027-01-24-noel-colis-fusion (doublons de colis, e-mails retentés) sur une COPIE jetable (jamais la production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; ta text; tb text; g1 bigint; g2 bigint; g3 bigint; g4 bigint; g5 bigint; r jsonb; p1 bigint; p2 bigint; p3 bigint; p4 bigint;
begin
  insert into noel_groups(name) values ('Essai fusion') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai FA', 'essaifa', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai FB', 'essaifb', 'x') returning id into b;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b);
  ta := noel_new_session(a); tb := noel_new_session(b);
  insert into noel_gifts(title, owner_id, price) values ('Coffret Sakura', a, 25) returning id into g1;
  insert into noel_gifts(title, owner_id, price) values ('Boîte à goûter', a, 30) returning id into g2;
  insert into noel_gifts(title, owner_id, price) values ('Chaussures', a, 90) returning id into g3;
  insert into noel_gifts(title, owner_id, price) values ('Jeu', a, 30) returning id into g4;
  assert noel_take(tb, g1) ? 'ok' and noel_take(tb, g2) ? 'ok' and noel_take(tb, g3) ? 'ok' and noel_take(tb, g4) ? 'ok', 'prises';

  assert noel_parcel_num(' #9l37 4567-68147 ') = '9L374567-68147', 'numéro nettoyé';
  assert noel_parcel_ord('euw20372791333') = noel_parcel_ord('#20372791333'), 'commande : chiffres';
  assert noel_parcel_shop('Kidsmood France') = 'kidsmood' and noel_parcel_shop('Kidsmood.de') = 'kidsmood' and noel_parcel_shop('CSG S.A.') = 'csg', 'magasin';

  -- Même commande écrite autrement, numéro avec « # » : un seul colis, expédié, numéro gardé
  r := noel_parcel_ingest(b, 'gmail', 'a000000000000001', jsonb_build_object('store', 'Rituals', 'order', 'euw20372791333', 'status', 'ordered', 'gift', g1));
  p1 := (r->>'id')::bigint;
  r := noel_parcel_ingest(b, 'gmail', 'a000000000000002', jsonb_build_object('store', 'Rituals', 'order', '#20372791333', 'status', 'shipped', 'number', '#9L37456768147'));
  assert (r->>'id')::bigint = p1, 'même commande (chiffres) ' || r::text;
  assert (select track_number from noel_parcels where id = p1) = '9L37456768147', 'numéro avec #';
  -- E-mail du transporteur : numéro seul + « en livraison »
  r := noel_parcel_ingest(b, 'gmail', 'a000000000000003', jsonb_build_object('store', 'Rituals', 'number', '9L37456768147', 'status', 'out', 'eta', to_char(now(), 'YYYY-MM-DD')));
  assert (r->>'id')::bigint = p1 and (select status from noel_parcels where id = p1) = 'out', 'transporteur, même numéro';

  -- Magasin écrit autrement, même référence : regroupés ; la personne a rangé le second, son choix l'emporte
  r := noel_parcel_ingest(b, 'gmail', 'b000000000000001', jsonb_build_object('store', 'Kidsmood France', 'order', '#Kidsmood-FR3979', 'status', 'ordered', 'gift', g2));
  p2 := (r->>'id')::bigint;
  -- (créé à part, comme avant la migration : magasin différent et référence en lettres)
  insert into noel_parcels(member_id, source, msg_keys, store, order_ref, status, track_number, match, gift_id, source_at)
  values (b, 'gmail', array['b000000000000002'], 'Kidsmood.de', '#Kidsmood-FR3979', 'ordered', 'LE945402074DE', 'mine', g2, now()) returning id into p3;
  assert noel_parcel_dedupe(p3) = p2, 'regroupés sur le plus ancien';
  assert (select merged_into from noel_parcels where id = p3) = p2, 'doublon marqué, jamais effacé';
  assert (select match from noel_parcels where id = p2) = 'mine' and (select status from noel_parcels where id = p2) = 'shipped', 'choix de la personne + numéro = expédié';
  assert (select msg_keys @> array['b000000000000001', 'b000000000000002'] from noel_parcels where id = p2), 'empreintes réunies';
  r := noel_parcels(tb);
  assert not exists (select 1 from jsonb_array_elements(r->'parcels') x where (x->>'id')::bigint = p3), 'doublon caché';
  assert noel_parcel_set(tb, p3, 'ignore')->>'error' = 'denied', 'doublon : plus de réglage';

  -- Panier puis e-mail du transporteur (numéro, sans commande) : le seul colis en cours du magasin sans numéro
  r := noel_parcel_ingest(b, 'gmail', 'c000000000000001', jsonb_build_object('store', 'Hardloop', 'order', 'cart-7798275', 'status', 'ordered', 'gift', g3));
  p4 := (r->>'id')::bigint;
  r := noel_parcel_ingest(b, 'gmail', 'c000000000000002', jsonb_build_object('store', 'HARDLOOP', 'number', '6C21355584908', 'status', 'shipped', 'code', '336127', 'carrier', 'Colissimo'));
  assert (r->>'id')::bigint = p4, 'transporteur rattaché ' || r::text;
  assert (select pickup_code from noel_parcels where id = p4) = '336127', 'code gardé';
  assert (select number from noel_tracks where gift_id = g3 and member_id = b) = '6C21355584908', 'suivi du cadeau';

  -- Numéro collé à la main sous un cadeau : l'e-mail du transporteur trouve le cadeau
  insert into noel_tracks(gift_id, member_id, number) values (g4, b, 'XX12345678FR') on conflict (gift_id, member_id) do update set number = excluded.number;
  r := noel_parcel_ingest(b, 'gmail', 'd000000000000001', jsonb_build_object('store', 'Platonia', 'number', 'xx 1234 5678 fr', 'status', 'shipped'));
  assert (select gift_id from noel_parcels where id = (r->>'id')::bigint) = g4 and (select match from noel_parcels where id = (r->>'id')::bigint) = 'auto', 'cadeau par le numéro saisi';
  -- Le transporteur ne nomme pas le magasin (Colissimo pour Rituals) : rattaché au seul colis en cours de ce cadeau
  insert into noel_gifts(title, owner_id, price) values ('Bougie', a, 20) returning id into g5;
  assert noel_take(tb, g5) ? 'ok', 'prise g5';
  r := noel_parcel_ingest(b, 'gmail', 'd000000000000002', jsonb_build_object('store', 'Bougies & Co', 'order', '7777777', 'status', 'shipped', 'gift', g5));
  p1 := (r->>'id')::bigint;
  insert into noel_tracks(gift_id, member_id, number) values (g5, b, 'ZZ98765432FR') on conflict (gift_id, member_id) do update set number = excluded.number;
  r := noel_parcel_ingest(b, 'gmail', 'd000000000000003', jsonb_build_object('number', 'ZZ98765432FR', 'status', 'shipped', 'carrier', 'Colissimo', 'eta', to_char(now(), 'YYYY-MM-DD')));
  assert (r->>'id')::bigint = p1, 'transporteur sans magasin, même cadeau ' || r::text;
  assert (select track_number from noel_parcels where id = p1) = 'ZZ98765432FR', 'numéro réuni';
  -- Retirer un colis de son cadeau retire son numéro du suivi
  assert noel_parcel_set(tb, p4, 'unlink') ? 'ok', 'unlink';
  assert (select number from noel_tracks where gift_id = g3 and member_id = b) is null, 'numéro retiré du cadeau';

  -- E-mail pas compris : retenté une fois, puis plus
  r := noel_mail_skip(b, 'e000000000000001'); assert r ? 'ok', 'skip';
  assert noel_parcel_seen(b, array['e000000000000001'])->'keys' = '[]'::jsonb, 'retenté une fois';
  r := noel_mail_skip(b, 'e000000000000001');
  assert noel_parcel_seen(b, array['e000000000000001'])->'keys' = '["e000000000000001"]'::jsonb, 'puis plus';
  assert noel_mail_skip(b, 'pas-une-cle')->>'error' = 'invalid', 'clé invalide';

  -- Règle 1 : rien au propriétaire
  assert jsonb_array_length(noel_parcels(ta)->'parcels') = 0, 'règle 1';
  raise notice 'colis-fusion : tout est bon';
end $$;
rollback;
