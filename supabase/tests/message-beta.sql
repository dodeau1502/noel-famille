-- Essai de la migration 2027-01-15-noel-message-beta sur une COPIE jetable (jamais la production). Annule tout (rollback).
reset role;
begin;
do $$
declare a bigint; b bigint; adm bigint; ta text; tb text; tadm text; r jsonb;
begin
  insert into noel_members(name, login, beta) values ('Msg A', 'msg-a', true) returning id into a;
  insert into noel_members(name, login) values ('Msg B', 'msg-b') returning id into b;
  insert into noel_members(name, login, is_admin) values ('Msg Adm', 'msg-adm', true) returning id into adm;
  ta := noel_new_session(a); tb := noel_new_session(b); tadm := noel_new_session(adm);
  assert noel_beta_msg('faux')->>'error' = 'session';
  assert noel_beta_msg(ta)->'msg' = 'null'::jsonb, 'rien au départ';
  assert noel_beta_msg_save(ta, 'x')->>'error' = 'denied', 'administrateur seulement';
  assert noel_beta_msg_save(tadm, repeat('x', 601))->>'error' = 'invalid';
  r := noel_beta_msg_save(tadm, '  Salut les testeurs !  ');
  assert r->>'ok' = 'true' and (r->>'id') is not null, r::text;
  assert noel_beta_msg(ta)->'msg'->>'text' = 'Salut les testeurs !', 'bêta-testeur : texte nettoyé';
  assert noel_beta_msg(tadm)->'msg'->>'text' is not null, 'administrateur : aperçu';
  assert noel_beta_msg(tb)->'msg' = 'null'::jsonb, 'les autres : comme s''il n''y avait rien';
  -- un nouveau texte remplace l'ancien (nouvel identifiant)
  assert (noel_beta_msg_save(tadm, 'Deuxième')->>'id')::bigint > (r->>'id')::bigint;
  assert noel_beta_msg(ta)->'msg'->>'text' = 'Deuxième';
  assert (select count(*) from noel_beta_msgs where retired_at is null) = 1;
  -- texte vide = retirer (l'historique reste)
  assert noel_beta_msg_save(tadm, '  ')->>'ok' = 'true';
  assert noel_beta_msg(ta)->'msg' = 'null'::jsonb;
  assert (select count(*) from noel_beta_msgs) = 2, 'jamais effacés';
end $$;
rollback;
