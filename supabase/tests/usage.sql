-- Essai de la migration 2027-01-20-noel-usage (usage du site) sur une COPIE jetable (jamais la production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare a bigint; b bigint; adm bigint; ta text; tb text; tadm text; r jsonb; s jsonb; p jsonb; c integer;
begin
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_members(name, login, pin_hash, is_admin) values ('Essai Admin', 'essaiadm', 'x', true) returning id into adm;
  ta := noel_new_session(a); tb := noel_new_session(b); tadm := noel_new_session(adm);

  -- Envoi d'un lot : visite (appareil), écrans, boutons, fonctions, nouveauté en test
  r := noel_usage_send(ta, 'abc123def', jsonb_build_array(
    jsonb_build_object('k', 'visit', 'i', jsonb_build_object('f', 'tel', 'os', 'ios', 'br', 'safari', 'app', true, 'w', 390, 'dark', false,
                                                          'pirate', 'x', 'ua', 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0)')),
    jsonb_build_object('k', 'screen', 'v', 'accueil', 'n', 42),
    jsonb_build_object('k', 'screen', 'v', 'liste:autre', 'n', 120),
    jsonb_build_object('k', 'tap', 'v', 'go:liste'),
    jsonb_build_object('k', 'act', 'v', 'noel_gift_save', 'n', 1),
    jsonb_build_object('k', 'feat', 'v', 'musique')));
  assert r->>'kept' = '6', 'lot gardé ' || r::text;
  select info into p from noel_usage where member_id = a and kind = 'visit';
  assert p->>'f' = 'tel' and (p->>'app')::boolean and not p ? 'pirate' and not p ? 'ua', 'appareil nettoyé ' || p::text;

  -- Règle 1 : rien de ce qui touche à offrir, même si une page l'envoie
  r := noel_usage_send(tb, 'zzz999yyy', jsonb_build_array(
    jsonb_build_object('k', 'act', 'v', 'noel_take', 'n', 1),
    jsonb_build_object('k', 'act', 'v', 'noel_share'),
    jsonb_build_object('k', 'act', 'v', 'noel_release'),
    jsonb_build_object('k', 'act', 'v', 'noel_bought'),
    jsonb_build_object('k', 'act', 'v', 'noel_offer_state'),
    jsonb_build_object('k', 'act', 'v', 'noel_track_save'),
    jsonb_build_object('k', 'act', 'v', 'noel_paid_port'),
    jsonb_build_object('k', 'act', 'v', 'noel_thanks'),
    jsonb_build_object('k', 'tap', 'v', 'take'),
    jsonb_build_object('k', 'tap', 'v', 'part'),
    jsonb_build_object('k', 'tap', 'v', 'undo'),
    -- ni identifiant de cadeau ou de liste
    jsonb_build_object('k', 'screen', 'v', 'liste/123', 'n', 5),
    jsonb_build_object('k', 'tap', 'v', 'go:modifier/4567'),
    -- ni texte libre, ni genre inconnu
    jsonb_build_object('k', 'tap', 'v', 'Bonjour <b>'),
    jsonb_build_object('k', 'secret', 'v', 'x')));
  assert r->>'kept' = '0', 'rien gardé ' || r::text;
  select count(*) into c from noel_usage where member_id = b;
  assert c = 0, 'aucune ligne pour B';

  -- Refus
  assert noel_usage_send('faux', 'abc123def', '[]')->>'error' = 'session', 'sans session';
  assert noel_usage_send(ta, 'AB', '[]')->>'error' = 'invalid', 'visite invalide';
  assert noel_usage_send(ta, 'abc123def', '{}')->>'error' = 'invalid', 'pas un tableau';
  assert noel_usage_send(ta, 'abc123def', (select jsonb_agg(jsonb_build_object('k', 'tap', 'v', 'more')) from generate_series(1, 101)))->>'error' = 'invalid', '100 au plus';
  -- Heure de l'appareil : gardée si plausible, sinon celle du serveur
  r := noel_usage_send(ta, 'abc123def', jsonb_build_array(
    jsonb_build_object('k', 'tap', 'v', 'news', 't', extract(epoch from now() - interval '3 hours') * 1000),
    jsonb_build_object('k', 'tap', 'v', 'since', 't', 1)));
  assert (select at < now() - interval '2 hours' from noel_usage where member_id = a and name = 'news'), 'heure de l''appareil';
  assert (select at > now() - interval '1 minute' from noel_usage where member_id = a and name = 'since'), 'heure absurde remplacée';
  -- Débit : 1 500 par heure et par compte
  insert into noel_usage(member_id, sess, kind, name) select b, 'flood000', 'tap', 'more' from generate_series(1, 1499);
  assert noel_usage_send(tb, 'flood000', jsonb_build_array(jsonb_build_object('k', 'tap', 'v', 'more'), jsonb_build_object('k', 'tap', 'v', 'more')))->>'error' = 'throttled', 'débit';
  delete from noel_usage where member_id = b;

  -- La table est fermée
  assert not has_table_privilege('anon', 'noel_usage', 'select'), 'table fermée (anon)';
  assert not has_table_privilege('authenticated', 'noel_usage', 'insert'), 'table fermée (authenticated)';
  assert not has_function_privilege('anon', 'noel_usage_deny(text)', 'execute'), 'noel_usage_deny non exposée';
  assert has_function_privilege('anon', 'noel_usage_send(text,text,jsonb)', 'execute'), 'envoi appelable par la page';

  -- Lecture : administrateur seul
  assert noel_usage_stats(ta)->>'error' = 'denied', 'pas pour les autres';
  assert noel_usage_stats('faux')->>'error' = 'session', 'sans session';
  s := noel_usage_stats(tadm, 30);
  assert (s->>'visits')::int >= 1, 'visites ' || s::text;
  assert jsonb_array_length(s->'hours') = 24 and jsonb_array_length(s->'dows') = 7, 'heures et jours';
  assert (s->'devices'->'f'->>'tel')::int >= 1 and (s->'devices'->'app'->>'icone')::int >= 1, 'appareils';
  assert exists (select 1 from jsonb_array_elements(s->'screens') x where x->>'v' = 'liste:autre' and (x->>'sec')::int = 120), 'écrans et durée';
  assert exists (select 1 from jsonb_array_elements(s->'feats') x where x->>'v' = 'musique' and x->'who' ? 'Essai A'), 'nouveautés en test';
  select x into p from jsonb_array_elements(s->'people') x where (x->>'id')::bigint = a;
  assert p->>'name' = 'Essai A' and (p->>'sec')::int = 162 and (p->>'visits')::int = 1, 'par personne ' || p::text;
  assert not exists (select 1 from jsonb_array_elements(s->'acts') x where x->>'v' ~ 'take|share|release'), 'jamais d''offre';
  raise notice 'usage : tout est bon';
end $$;
rollback;
