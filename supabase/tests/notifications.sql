-- Essai de la migration 2026-12-18-noel-notifications sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f notifications.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
reset role;
begin;
do $$
declare a bigint; b bigint; c bigint; k bigint; g bigint; ta text; tb text; tc text; r jsonb; it jsonb;
  ep_a text := 'https://push.example/a-' || md5(random()::text);
  ep_b text := 'https://push.example/b-' || md5(random()::text);
  p256 text := repeat('B', 87); au text := repeat('a', 22);
begin
  insert into noel_members(name, login) values ('Notif A', 'notif-a') returning id into a;
  insert into noel_members(name, login) values ('Notif B', 'notif-b') returning id into b;
  insert into noel_members(name, login) values ('Notif C', 'notif-c') returning id into c;     -- hors du groupe
  insert into noel_members(name, login) values ('Notif Kid', 'notif-k') returning id into k;   -- liste gérée par A
  insert into noel_member_managers(manager_id, child_id) values (a, k);
  insert into noel_groups(name) values ('Groupe notif') returning id into g;
  insert into noel_group_members values (g, a), (g, b), (g, k);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c);

  -- Abonnement : contrôle des valeurs, session obligatoire
  assert noel_push_save('faux', ep_a, p256, au)->>'error' = 'session';
  assert noel_push_save(ta, 'http://push.example/x', p256, au)->>'error' = 'invalid';
  assert noel_push_save(ta, ep_a, 'court', au)->>'error' = 'invalid';
  assert noel_push_save(ta, ep_a, p256, au)->>'ok' = 'true';
  assert noel_push_save(tb, ep_b, p256, au)->>'ok' = 'true';
  update noel_push_subs set created_at = now() - interval '2 days' where endpoint in (ep_a, ep_b);

  -- Rien encore à annoncer
  assert jsonb_array_length(noel_push_due()->'items') = 0;

  -- B ajoute 2 idées il y a 30 min, C (hors groupe) 1, le kid (géré par A) 1, A 1 sur SA liste
  insert into noel_gifts(owner_id, title, created_at) values (b, 'Idée B1', now() - interval '30 minutes'), (b, 'Idée B2', now() - interval '20 minutes'),
    (c, 'Idée C', now() - interval '30 minutes'), (k, 'Idée Kid', now() - interval '30 minutes'), (a, 'Idée A', now() - interval '30 minutes');
  -- Une idée de B ajoutée il y a 5 min : pas encore (on attend 15 min)
  insert into noel_gifts(owner_id, title, created_at) values (b, 'Idée B3', now() - interval '5 minutes');

  r := noel_push_due()->'items';
  -- A reçoit « Notif B a ajouté 2 idées » (rien sur C, hors groupe ; rien sur le kid, qu'il gère ; rien sur sa propre liste)
  assert jsonb_array_length(r) = 2, r::text;
  select x into it from jsonb_array_elements(r) x where x->>'endpoint' = ep_a;
  assert it->>'title' = '🎁 Notif B a ajouté 2 idées', it::text;
  assert it->>'url' = '/#liste/' || b;
  -- B partage un groupe avec A et avec le kid (géré par A, pas par B) : un seul message pour les deux listes
  select x into it from jsonb_array_elements(r) x where x->>'endpoint' = ep_b;
  assert it->>'title' = '🎁 Nouvelles idées sur 2 listes' and it->>'body' = 'Notif A, Notif Kid ont ajouté des idées.' and it->>'url' = '/#', it::text;
  -- Règle 1 : B ne reçoit rien sur sa propre liste, même quand A prend un de ses cadeaux
  -- (déjà acheté : pas de « rappel avant Noël » de 2026-12-24-noel-simple si l'essai tourne entre le 12 et le 23 décembre)
  insert into noel_claims(gift_id, claimed_by, member_id, bought) select id, 'Notif A', a, true from noel_gifts where title = 'Idée B1' and owner_id = b;
  -- Pas de répétition dans les 6 h, même avec la 3e idée maintenant prête
  update noel_gifts set created_at = now() - interval '20 minutes' where owner_id = b and title = 'Idée B3';
  assert jsonb_array_length(noel_push_due()->'items') = 0;
  -- 6 h après : seulement la nouvelle idée (depuis la dernière annonce)
  update noel_push_sent set at = now() - interval '7 hours' where member_id = a and kind = 'idees';
  update noel_push_sent set at = now() - interval '25 minutes' where member_id = a and kind = 'idees';
  assert jsonb_array_length(noel_push_due()->'items') = 0, 'moins de 6 h';
  -- On recule le temps : B1 et B2 annoncées il y a 7 h (ajoutées avant), B3 ajoutée après l'annonce
  update noel_gifts set created_at = now() - interval '8 hours' where owner_id = b and title in ('Idée B1', 'Idée B2');
  update noel_push_sent set at = now() - interval '7 hours' where member_id = a and kind = 'idees';
  update noel_gifts set created_at = now() - interval '6 hours' where owner_id = b and title = 'Idée B3';
  r := noel_push_due()->'items';
  assert jsonb_array_length(r) = 1 and r->0->>'title' = '🎁 Notif B a ajouté une idée', r::text;
  -- Liste ouverte après l'ajout : rien à annoncer
  insert into noel_gifts(owner_id, title, created_at) values (b, 'Idée B4', now() - interval '30 minutes');
  update noel_push_sent set at = now() - interval '7 hours' where member_id = a and kind = 'idees';
  insert into noel_list_seen(member_id, owner_id, seen_at) values (a, b, now()) on conflict (member_id, owner_id) do update set seen_at = now();
  assert jsonb_array_length(noel_push_due()->'items') = 0;

  -- Anniversaire de B dans 7 jours : annoncé à A, une seule fois
  update noel_members set birth_month = extract(month from (now() at time zone 'Europe/Paris')::date + 7),
                          birth_day = extract(day from (now() at time zone 'Europe/Paris')::date + 7) where id = b;
  r := noel_push_due()->'items';
  assert jsonb_array_length(r) = 1 and r->0->>'title' = '🎂 Anniversaire de Notif B dans 7 jours' and r->0->>'endpoint' = ep_a, r::text;
  assert jsonb_array_length(noel_push_due()->'items') = 0;

  -- Déconnecté partout (code réinitialisé) : plus rien
  update noel_push_sent set at = now() - interval '400 days' where member_id = a and kind = 'anniv';
  delete from noel_sessions where member_id = a;
  assert jsonb_array_length(noel_push_due()->'items') = 0;

  -- Résultats d'envoi : échec compté, disparu supprimé
  perform noel_push_result(ep_b, false, false);
  assert (select fails from noel_push_subs where endpoint = ep_b) = 1;
  perform noel_push_result(ep_b, true, false);
  assert (select fails from noel_push_subs where endpoint = ep_b) = 0;
  perform noel_push_result(ep_b, false, true);
  assert not exists (select 1 from noel_push_subs where endpoint = ep_b);

  -- Désabonnement : seulement le sien ; un appareil repris par un autre compte change de propriétaire
  assert noel_push_save(tb, ep_a, p256, au)->>'ok' = 'true';
  assert (select member_id from noel_push_subs where endpoint = ep_a) = b;
  assert noel_push_delete(tc, ep_a)->>'ok' = 'true';
  assert exists (select 1 from noel_push_subs where endpoint = ep_a);
  assert noel_push_delete(tb, ep_a)->>'ok' = 'true';
  assert not exists (select 1 from noel_push_subs where endpoint = ep_a);

  -- Droits : tables fermées, fonctions du serveur interdites à anon
  assert not has_table_privilege('anon', 'noel_push_subs', 'select');
  assert not has_function_privilege('anon', 'noel_push_due()', 'execute');
  assert not has_function_privilege('anon', 'noel_push_result(text,boolean,boolean)', 'execute');
  assert has_function_privilege('anon', 'noel_push_save(text,text,text,text)', 'execute');
  assert has_function_privilege('service_role', 'noel_push_due()', 'execute');
  raise notice 'notifications : tous les essais passent';
end $$;
rollback;
