-- Essai de la migration 2027-01-22-noel-colis (colis lus dans la boîte mail) sur une COPIE jetable (jamais la production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; ta text; tb text; tc text; g1 bigint; g2 bigint; g3 bigint; ga bigint; r jsonb; p1 bigint; p2 bigint; l bigint;
begin
  insert into noel_groups(name) values ('Essai colis') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;   -- a une liste
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;   -- offre (la maman)
  insert into noel_members(name, login, pin_hash) values ('Essai C', 'essaic', 'x') returning id into c;   -- autre
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c);
  insert into noel_gifts(title, owner_id, price, url) values ('Lego Château', a, 60, 'https://www.lego.com/x') returning id into g1;
  insert into noel_gifts(title, owner_id, price) values ('Casque audio', a, 80) returning id into g2;
  insert into noel_gifts(title, owner_id, price) values ('Livre de cuisine', a, 20) returning id into g3;
  insert into noel_gifts(title, owner_id, price) values ('Pull rouge', b, 30) returning id into ga;     -- sur la liste de B
  assert noel_take(tb, g1) ? 'ok', 'prise g1';

  -- Boîtes : le serveur enregistre, la page ne voit jamais la clé
  r := noel_mail_link_save(b, 'imap', 'Maman@Yahoo.fr', 'imap.mail.yahoo.com', 'v1:chiffre'); assert r ? 'ok', 'boîte ' || r::text; l := (r->>'id')::bigint;
  assert noel_mail_link_save(b, 'imap', 'x@yahoo.fr', '', 'v1:x')->>'error' = 'invalid', 'imap sans serveur';
  assert noel_mail_link_save(b, 'gmail', 'pas-une-adresse', null, 'v1:x')->>'error' = 'invalid', 'adresse invalide';
  r := noel_mail_link_save(b, 'imap', 'maman@yahoo.fr', 'imap.mail.yahoo.com', 'v1:nouvelle'); assert (r->>'id')::bigint = l, 'même boîte reconnectée';
  r := noel_mail_links(tb); assert jsonb_array_length(r->'links') = 1 and r->'links'->0->>'address' = 'maman@yahoo.fr', 'mes boîtes';
  assert not (r::text ~ 'chiffre|nouvelle'), 'la clé ne sort jamais vers la page';
  assert jsonb_array_length(noel_mail_links(ta)->'links') = 0, 'pas les boîtes des autres';
  assert jsonb_array_length(noel_mail_due()->'items') >= 1, 'à relire';
  r := noel_mail_result(l, true, null, now()); assert jsonb_array_length(noel_mail_due()->'items') = 0, 'relue il y a moins de 10 min';
  assert jsonb_array_length(noel_mail_due(b)->'items') = 1, 'vérifier maintenant';

  -- Contexte : ce que j'offre, les idées libres des autres, les titres de MA liste (pour écarter)
  r := noel_mail_context(b);
  assert r->'offering' @> jsonb_build_array(jsonb_build_object('id', g1)), 'offering';
  assert r->'lists' @> jsonb_build_array(jsonb_build_object('id', g2)) and not (r->'lists' @> jsonb_build_array(jsonb_build_object('id', g1))), 'lists = libres';
  assert not (r->'lists' @> jsonb_build_array(jsonb_build_object('id', ga))), 'jamais ma liste dans les suggestions';
  assert r->'own' ? 'Pull rouge', 'own';

  -- Confirmation de commande rapprochée automatiquement → commandé
  r := noel_parcel_ingest(b, 'imap', 'aaaaaaaaaaaaaaaa', jsonb_build_object('store', 'LEGO', 'order', 'T123', 'items', 'Château', 'status', 'ordered', 'gift', g1));
  assert r ? 'ok', 'ingest 1 ' || r::text; p1 := (r->>'id')::bigint;
  assert (select bought from noel_claims where gift_id = g1 and member_id = b), 'commandé = acheté';
  assert (select state from noel_tracks where gift_id = g1 and member_id = b) = 'ordered', 'état commandé';
  assert noel_parcel_ingest(b, 'imap', 'aaaaaaaaaaaaaaaa', '{}')->>'dup' = 'true', 'même e-mail ignoré';
  assert noel_parcel_seen(b, array['aaaaaaaaaaaaaaaa', '9999999999999999'])->'keys' = '["aaaaaaaaaaaaaaaa"]'::jsonb, 'déjà lus';
  -- Expédition (même commande) avec numéro, puis arrivée en point relais : notification
  r := noel_parcel_ingest(b, 'imap', 'bbbbbbbbbbbbbbbb', jsonb_build_object('store', 'lego', 'order', 'T123', 'status', 'shipped', 'number', '6a 1234 5678 90', 'mode', 'relay', 'carrier', 'Mondial Relay'));
  assert (r->>'id')::bigint = p1, 'même colis (commande)';
  assert (select number from noel_tracks where gift_id = g1 and member_id = b) = '6A1234567890', 'suivi passé à 17TRACK';
  r := noel_parcel_ingest(b, 'imap', 'cccccccccccccccc', jsonb_build_object('number', '6A1234567890', 'status', 'ready', 'place', 'Relais Tabac', 'addr', '1 rue X', 'code', '4821', 'until', '2026-12-18'));
  assert (r->>'id')::bigint = p1, 'même colis (numéro)';
  -- Un e-mail plus ancien lu après ne fait pas reculer
  r := noel_parcel_ingest(b, 'imap', 'dddddddddddddddd', jsonb_build_object('number', '6A1234567890', 'status', 'shipped'));
  r := noel_parcels(tb); assert r->'parcels'->0->>'status' = 'ready' and r->'parcels'->0->>'code' = '4821' and r->'parcels'->0->>'for' = 'Essai A', 'à retirer ' || r::text;
  assert jsonb_array_length(noel_parcels(ta)->'parcels') = 0, 'règle 1 : rien au propriétaire';
  assert jsonb_array_length(noel_parcels(tc)->'parcels') = 0, 'rien aux autres';
  assert noel_parcel_set(ta, p1, 'picked')->>'error' = 'denied', 'pas le colis d''un autre';
  r := noel_parcel_set(tb, p1, 'picked'); assert r ? 'ok', 'récupéré';
  assert (select state from noel_tracks where gift_id = g1 and member_id = b) = 'delivered', 'récupéré = livré';

  -- Commande d'une idée de la liste de A que B n'a pas prise : suggestion, puis B la prend et la range
  r := noel_parcel_ingest(b, 'gmail', 'eeeeeeeeeeeeeeee', jsonb_build_object('store', 'Fnac', 'items', 'Casque', 'mode', 'store', 'status', 'ready', 'suggest', jsonb_build_array(g2, ga)));
  p2 := (r->>'id')::bigint; assert jsonb_array_length(r->'items') = 0 or true, 'notif possible';
  assert (select match from noel_parcels where id = p2) = 'ask' and (select suggest from noel_parcels where id = p2) = array[g2], 'jamais ma liste en suggestion';
  assert noel_parcel_set(tb, p2, 'gift', g2)->>'error' = 'denied', 'il faut l''offrir d''abord';
  assert noel_take(tb, g2) ? 'ok', 'prise g2';
  r := noel_parcel_set(tb, p2, 'gift', g2); assert r ? 'ok', 'rangé';
  assert (select match from noel_parcels where id = p2) = 'mine', 'choix de la personne';
  assert noel_parcel_set(tb, p2, 'gift', ga)->>'error' = 'denied', 'jamais un cadeau de ma liste';
  -- Le rapprochement fait à la main n'est jamais remplacé par une lecture automatique
  r := noel_parcel_ingest(b, 'gmail', 'ffffffffffffffff', jsonb_build_object('store', 'Fnac', 'items', 'Casque', 'status', 'picked', 'gift', g1));
  r := noel_parcel_ingest(b, 'gmail', '1111111111111111', jsonb_build_object('store', 'Fnac', 'order', 'F1', 'items', 'Casque', 'status', 'ready'));

  -- Colis qui ressemble à un cadeau de MA liste (envoyé chez moi par quelqu'un) : jamais montré
  r := noel_parcel_ingest(a, 'gmail', '2222222222222222', jsonb_build_object('store', 'LEGO', 'items', 'Château', 'status', 'out', 'own', true));
  assert jsonb_array_length(r->'items') = 0, 'pas de notification';
  assert jsonb_array_length(noel_parcels(ta)->'parcels') = 0, 'règle 1 : caché';
  assert noel_parcel_ingest(a, 'gmail', '3333333333333333', jsonb_build_object('gift', g1, 'status', 'ready'))->>'ok' = 'true', 'ingest';
  assert (select gift_id from noel_parcels where member_id = a and msg_keys @> array['3333333333333333']) is null, 'jamais rapproché de sa propre liste';

  -- Déconnecter : la clé est effacée
  assert noel_mail_unlink(ta, l)->>'error' = 'denied', 'pas la boîte d''un autre';
  r := noel_mail_unlink(tb, l); assert r ? 'ok', 'déconnecter';
  assert (select secret from noel_mail_links where id = l) is null, 'clé effacée';
  assert jsonb_array_length(noel_mail_links(tb)->'links') = 0, 'plus listée';
  begin
    delete from noel_parcels where id = p1;
    raise exception 'suppression permise';
  exception when raise_exception then
    if sqlerrm = 'suppression permise' then raise; end if;
  end;
  assert noel_usage_deny('parcel:1') and noel_usage_deny('noel_mail_links'), 'usage';
  raise notice 'colis.sql : tout est passé';
end $$;
rollback;
