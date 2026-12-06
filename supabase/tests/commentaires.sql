-- Essai de la migration 2027-01-11-noel-commentaires sur une COPIE jetable (jamais sur la production).
reset role;
do $$
declare a bigint; b bigint; c bigint; d bigint; kid bigint; plain bigint; adm bigint; g bigint; ta text; tb text; tc text; td text; tk text; tadm text; r jsonb; cid bigint; kc bigint; i int;
begin
  insert into noel_members(name, login) values ('Com A', 'com-a') returning id into a;
  insert into noel_members(name, login) values ('Com B', 'com-b') returning id into b;
  insert into noel_members(name, login) values ('Com C', 'com-c') returning id into c;
  insert into noel_members(name, login) values ('Com D', 'com-d') returning id into d;       -- hors du groupe
  insert into noel_members(name, login) values ('Com Kid', 'com-kid') returning id into kid;
  insert into noel_members(name, login, has_list) values ('Com Plain', 'com-plain', false) returning id into plain;
  insert into noel_members(name, login, is_admin) values ('Com Adm', 'com-adm', true) returning id into adm;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai com') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, kid), (g, plain);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d); tk := noel_new_session(plain); tadm := noel_new_session(adm);

  -- 1. Refus : session, sa propre liste, hors du groupe, compte sans liste, texte vide / trop long / avec retour à la ligne
  assert noel_comment_add('x', a, 'Coucou')->>'error' = 'session';
  assert noel_comment_add(ta, a, 'Coucou')->>'error' = 'denied', 'pas sur sa propre liste (il répond)';
  assert noel_comment_add(td, a, 'Coucou')->>'error' = 'denied', 'hors du groupe';
  assert noel_comment_add(tb, plain, 'Coucou')->>'error' = 'denied', 'compte sans liste';
  assert noel_comment_add(ta, kid, 'Coucou')->>'error' = 'denied', 'qui gère la liste répond, ne commente pas';
  assert noel_comment_add(tb, a, '   ')->>'error' = 'invalid', 'vide';
  assert noel_comment_add(tb, a, repeat('x', 301))->>'error' = 'invalid', 'trop long';
  assert noel_comment_add(tb, a, 'bon' || chr(7) || 'jour')->>'error' = 'invalid', 'caractère de contrôle';
  assert noel_comments(td, a)->>'error' = 'denied', 'hors du groupe : rien à lire';

  -- 2. B commente ; tous ceux qui voient la liste lisent, avec le prénom (pas anonyme)
  r := noel_comment_add(tb, a, '  Belle  liste, bravo !  ');
  assert r->>'ok' = 'true', 'ajout ' || r::text; cid := (r->>'id')::bigint;
  r := noel_comments(tc, a);
  assert jsonb_array_length(r->'list') = 1 and r->'list'->0->'by'->>'name' = 'Com B' and r->'list'->0->>'body' = 'Belle liste, bravo !', 'C lit, texte nettoyé : ' || r::text;
  assert (r->'list'->0->>'mine')::boolean = false and (r->'list'->0->>'can_remove')::boolean = false and (r->>'can_write')::boolean = true and (r->>'owner')::boolean = false, 'C : ni à lui ni supprimable';
  r := noel_comments(tb, a);
  assert (r->'list'->0->>'mine')::boolean and (r->'list'->0->>'can_remove')::boolean, 'B : le sien, supprimable';
  r := noel_comments(ta, a);
  assert (r->>'owner')::boolean and not (r->>'can_write')::boolean and (r->>'unanswered')::int = 1 and (r->'list'->0->>'can_remove')::boolean, 'A : propriétaire, 1 sans réponse, peut supprimer';
  assert (noel_comments(tb, a)->>'unanswered')::int = 0, 'les autres ne voient pas le compte';

  -- 3. Réponse : le propriétaire seulement ; texte vide = la retirer
  assert noel_comment_reply(tb, cid, 'Merci !')->>'error' = 'denied', 'l''auteur ne répond pas à lui-même';
  assert noel_comment_reply(tc, cid, 'Merci !')->>'error' = 'denied';
  assert noel_comment_reply(ta, cid, repeat('y', 301))->>'error' = 'invalid';
  assert noel_comment_reply(ta, cid, 'Merci beaucoup, Com B !')->>'ok' = 'true';
  r := noel_comments(tc, a);
  assert r->'list'->0->>'reply' = 'Merci beaucoup, Com B !' and r->'list'->0->>'reply_by' = 'Com A', 'réponse visible de tous, avec son auteur : ' || r::text;
  assert (noel_comments(ta, a)->>'unanswered')::int = 0, 'plus rien sans réponse';
  assert noel_comment_reply(ta, cid, '')->>'ok' = 'true';
  assert (noel_comments(tc, a)->'list'->0->'reply') = 'null'::jsonb and (noel_comments(ta, a)->>'unanswered')::int = 1, 'réponse retirée';
  assert noel_comment_reply(ta, cid, 'Merci !')->>'ok' = 'true';

  -- 4. Liste gérée : qui la gère répond (et voit tout), les autres non
  kc := (noel_comment_add(tb, kid, 'Salut le petit !')->>'id')::bigint;
  assert kc is not null;
  assert noel_comment_reply(tc, kc, 'Merci')->>'error' = 'denied';
  assert noel_comment_reply(ta, kc, 'Merci de sa part')->>'ok' = 'true', 'le gestionnaire répond';
  assert (noel_comments(ta, kid)->>'owner')::boolean and not (noel_comments(ta, kid)->>'can_write')::boolean;

  -- 5. Suppression : l'auteur, le propriétaire, l'administrateur ; pas un autre
  assert noel_comment_remove(tc, cid)->>'error' = 'denied', 'un autre ne supprime pas';
  assert noel_comment_remove(tc, 999999)->>'error' = 'denied';
  assert noel_comment_remove(tadm, kc)->>'ok' = 'true', 'l''administrateur supprime';
  assert jsonb_array_length(noel_comments(ta, kid)->'list') = 0;
  assert noel_comment_remove(tb, cid)->>'ok' = 'true', 'l''auteur supprime le sien';
  assert jsonb_array_length(noel_comments(tc, a)->'list') = 0, 'disparu pour tous';
  assert noel_comment_reply(ta, cid, 'Trop tard')->>'error' = 'denied', 'plus de réponse à un commentaire supprimé';
  assert exists (select 1 from noel_comments where id = cid and removed_at is not null), 'gardé en base (jamais effacé)';
  assert exists (select 1 from noel_journal where tbl = 'noel_comments' and (data->>'id')::bigint = cid), 'l''état d''avant est journalisé';
  cid := (noel_comment_add(tc, a, 'Un autre mot')->>'id')::bigint;
  assert noel_comment_remove(ta, cid)->>'ok' = 'true', 'le propriétaire supprime un commentaire de sa liste';

  -- 6. Compte supprimé : ses commentaires disparaissent, et reviennent si on le restaure
  cid := (noel_comment_add(tb, a, 'Revenir plus tard')->>'id')::bigint;
  update noel_members set removed_at = now() where id = b;
  assert jsonb_array_length(noel_comments(tc, a)->'list') = 0 and (noel_comments(ta, a)->>'unanswered')::int = 0, 'compte supprimé : rien';
  update noel_members set removed_at = null where id = b;
  assert jsonb_array_length(noel_comments(tc, a)->'list') = 1, 'compte restauré : de retour';

  -- 7. Du plus récent au plus ancien ; limite de 20 par heure
  for i in 1..25 loop
    r := noel_comment_add(tc, a, 'Mot numéro ' || i);
    exit when r->>'error' is not null;
  end loop;
  assert r->>'error' = 'throttled', 'limite par heure : ' || r::text;
  assert noel_comments(ta, a)->'list'->0->>'body' like 'Mot numéro %', 'le plus récent en premier';

  -- 8. Table fermée, jamais effacée
  assert not has_table_privilege('anon', 'public.noel_comments', 'select') and not has_table_privilege('authenticated', 'public.noel_comments', 'select'), 'table fermée';
  begin delete from noel_comments where id = cid; assert false, 'delete accepté'; exception when others then assert sqlerrm not like 'delete accepté', 'delete refusé'; end;
end $$;
