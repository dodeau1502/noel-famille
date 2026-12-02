-- Essai de la migration 2026-12-14-noel-multi (idées « plusieurs personnes peuvent l'offrir ») sur une COPIE jetable (jamais la production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; d bigint; adm bigint; ta text; tb text; tc text; td text; tadm text;
        g1 bigint; g2 bigint; g3 bigint; g4 bigint; r jsonb; x jsonb; avant timestamptz := noel_season_start() - interval '5 days';
begin
  insert into noel_groups(name) values ('Essai multi') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_members(name, login, pin_hash) values ('Essai C', 'essaic', 'x') returning id into c;
  insert into noel_members(name, login, pin_hash) values ('Essai D', 'essaid', 'x') returning id into d;
  insert into noel_members(name, login, pin_hash, is_admin) values ('Essai Admin', 'essaiadm', 'x', true) returning id into adm;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, d), (g, adm);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d); tadm := noel_new_session(adm);

  -- Ajout avec la case, l'id est renvoyé ; l'ancienne page (sans p_multi) marche toujours
  r := noel_gift_save(ta, null, 'Chaussettes', null, null, null, null, null, null, null, false, null, true); g1 := (r->>'id')::bigint;
  assert g1 is not null and (select multi from noel_gifts where id = g1), 'multi à l''ajout';
  r := noel_gift_save(ta, null, 'Ordinaire', null, null, null, null, null, null, null, false); g2 := (r->>'id')::bigint;
  assert not (select multi from noel_gifts where id = g2), 'ordinaire par défaut';

  -- Plusieurs offrants, jamais grisé ; pas de participation
  assert noel_take(tb, g1) ? 'ok' and noel_take(tc, g1) ? 'ok', 'deux offrants';
  r := noel_take(tb, g1); assert r ? 'ok', 'reprendre deux fois ne double pas';
  assert (select count(*) from noel_multi_claims where gift_id = g1) = 2, 'une ligne par offrant';
  assert noel_share(td, g1, 10)->>'error' = 'denied', 'pas de participation sur une idée multi';
  x := (select e from jsonb_array_elements(noel_list(td, a)->'gifts') e where (e->>'id')::bigint = g1);
  assert x->>'taken' = 'false' and x->>'mine' = 'false' and jsonb_array_length(x->'givers') = 2 and x->'givers'->0->>'name' = 'Essai B', 'vu par D ' || x::text;
  x := (select e from jsonb_array_elements(noel_list(tb, a)->'gifts') e where (e->>'id')::bigint = g1);
  assert x->>'mine' = 'true', 'vu par B';

  -- Règle 1 : le propriétaire ne voit que la case, la réponse de noel_take est la même
  r := noel_list(ta, a);
  assert not exists (select 1 from jsonb_array_elements(r->'gifts') e where e ? 'taken' or e ? 'givers' or e ? 'by' or e ? 'mine'), 'règle 1 ' || r::text;
  assert (select (e->>'multi')::boolean from jsonb_array_elements(r->'gifts') e where (e->>'id')::bigint = g1), 'la case seulement';
  assert noel_take(ta, g1)->>'error' = 'denied' and noel_take(ta, g2)->>'error' = 'denied', 'même réponse chez soi';
  assert r->'received' = '[]'::jsonb, 'rien dans Déjà reçus';

  -- J'offre : chacun son statut, son prix
  x := (select e from jsonb_array_elements(noel_home(tb)->'offering') e where (e->>'id')::bigint = g1);
  assert x->>'multi' = 'true' and x->'amount' = 'null'::jsonb, 'dans J''offre ' || x::text;
  r := noel_bought(tb, g1, true); r := noel_paid(tb, g1, 12); assert r ? 'ok', 'acheté et prix';
  assert (select bought and paid = 12 from noel_multi_claims where gift_id = g1 and member_id = b), 'enregistré';
  assert not (select bought from noel_multi_claims where gift_id = g1 and member_id = c), 'pas pour C';
  assert noel_gift_received(tb, g1)->>'error' = 'denied', 'l''offrant ne déclare rien reçu';
  r := noel_release(tc, g1); assert r ? 'ok', 'C annule';
  assert not exists (select 1 from noel_multi_claims where gift_id = g1 and member_id = c), 'annulée';

  -- Noël passé : les offres d'avant le 26 décembre ne comptent plus, l'idée reste sur la liste
  update noel_multi_claims set claimed_at = avant where gift_id = g1;
  assert noel_received(g1) is null and exists (select 1 from jsonb_array_elements(noel_list(ta, a)->'gifts') e where (e->>'id')::bigint = g1), 'reste après Noël';
  x := (select e from jsonb_array_elements(noel_list(td, a)->'gifts') e where (e->>'id')::bigint = g1);
  assert x->'givers' = '[]'::jsonb, 'offrants remis à zéro';
  r := noel_take(tb, g1); assert r ? 'ok', 'B le réoffre l''année suivante';
  assert (select claimed_at > avant and not bought and paid is null from noel_multi_claims where gift_id = g1 and member_id = b), 'repart à zéro';
  -- Le propriétaire peut quand même la mettre dans « Déjà reçus » : elle quitte la liste ; dans J'offre, B est prévenu (received,
  -- 2026-12-19-noel-corrections) et peut la retirer
  r := noel_gift_received(ta, g1); assert r ? 'ok', 'reçue';
  assert noel_received(g1) is not null and (select e->>'received' from jsonb_array_elements(noel_home(tb)->'offering') e where (e->>'id')::bigint = g1) = 'true', 'archivée';
  assert noel_take(tc, g1)->>'error' = 'denied', 'ne se reprend plus';

  -- Idée prise passée en « plusieurs » : la prise devient une offre multi
  assert noel_take(tb, g2) ? 'ok', 'prise ordinaire';
  r := noel_gift_save(ta, g2, 'Ordinaire', null, null, null, null, null, null, null, false, null, true);
  assert r ? 'ok' and r->>'id' = g2::text, 'même réponse';
  assert not exists (select 1 from noel_claims where gift_id = g2) and exists (select 1 from noel_multi_claims where gift_id = g2 and member_id = b), 'prise convertie';
  assert noel_take(tc, g2) ? 'ok', 'C offre aussi';
  -- Repassée en ordinaire : « Prise par Essai B, Essai C », plus personne ne peut la prendre
  r := noel_gift_save(ta, g2, 'Ordinaire', null, null, null, null, null, null, null, false, null, false);
  x := (select e from jsonb_array_elements(noel_list(td, a)->'gifts') e where (e->>'id')::bigint = g2);
  assert x->>'taken' = 'true' and x->>'by' = 'Essai B, Essai C' and x->'givers' = 'null'::jsonb, 'prise par les deux ' || x::text;
  assert noel_take(td, g2)->>'error' = 'taken' and noel_share(td, g2, 5)->>'error' = 'taken', 'bloquée';
end $$;
rollback;

-- Suppression et restauration d'un compte : offres multi et participations d'avant 2026-12-12 (sans buyer) reviennent
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; tb text; tadm text; adm bigint; g1 bigint; g2 bigint; r jsonb;
begin
  insert into noel_groups(name) values ('Essai restauration') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_members(name, login, pin_hash, is_admin) values ('Essai Admin', 'essaiadm', 'x', true) returning id into adm;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, adm);
  tb := noel_new_session(b); tadm := noel_new_session(adm);
  insert into noel_gifts(title, owner_id, multi) values ('Multi', a, true) returning id into g1;
  insert into noel_gifts(title, owner_id) values ('Partagé', a) returning id into g2;
  assert noel_take(tb, g1) ? 'ok' and noel_share(tb, g2, 15) ? 'ok', 'offres de B';
  r := noel_admin_member_remove(tadm, b); assert r ? 'ok', 'suppression';
  assert not exists (select 1 from noel_multi_claims where member_id = b), 'offre multi libérée';
  -- Comme une ligne journalisée avant la migration du lot 2
  update noel_journal set data = data - array['buyer', 'bought', 'settled', 'paid', 'given_at'] where tbl = 'noel_shares' and (data->>'member_id')::bigint = b;
  r := noel_admin_member_restore(tadm, b); assert r ? 'ok', 'restauration ' || r::text;
  assert exists (select 1 from noel_multi_claims where gift_id = g1 and member_id = b), 'offre multi revenue';
  assert exists (select 1 from noel_shares where gift_id = g2 and member_id = b and not buyer), 'participation revenue';
end $$;
rollback;
select 'multi : OK';
