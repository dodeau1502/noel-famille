-- Essai de la migration 2027-01-18-noel-emballe (« Emballé » dans « J'offre ») sur une COPIE jetable (jamais la production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; ta text; tb text; g1 bigint; r jsonb;
begin
  insert into noel_groups(name) values ('Essai emballé') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b);
  ta := noel_new_session(a); tb := noel_new_session(b);
  insert into noel_gifts(title, owner_id, price) values ('Pris seul', a, 40) returning id into g1;
  assert noel_take(tb, g1) ? 'ok', 'prise';

  assert noel_offer_state(ta, g1, 'wrapped')->>'error' = 'denied', 'pas le propriétaire';
  r := noel_offer_state(tb, g1, 'wrapped'); assert r ? 'ok', 'emballé ' || r::text;
  assert (select bought from noel_claims where gift_id = g1), 'emballé = acheté';
  assert (noel_tracks(tb)->'tracks'->g1::text->>'state') = 'wrapped', 'état rendu';
  assert noel_tracks(ta)->'tracks' = '{}'::jsonb, 'règle 1 : rien au propriétaire';
  -- Un suivi posé ensuite ne fait pas perdre « Emballé »
  r := noel_track_save(tb, g1, '6A12345678901', null); assert r ? 'ok', 'suivi';
  assert (select state from noel_tracks where gift_id = g1 and member_id = b) = 'wrapped', 'emballé gardé';
  r := noel_offer_state(tb, g1, 'todo'); assert not (select bought from noel_claims where gift_id = g1), 'retour à commander';
  assert noel_offer_state(tb, g1, 'emballe')->>'error' = 'invalid', 'état inconnu';
  -- Contrainte de la table
  begin
    update noel_tracks set state = 'perdu' where gift_id = g1 and member_id = b;
    raise exception 'contrainte absente';
  exception when check_violation then null;
  end;
  raise notice 'emballe.sql : tout est passé';
end $$;
rollback;
