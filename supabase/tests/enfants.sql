-- Essai de la migration 2026-12-05-noel-enfants sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f enfants.sql   (il faut un administrateur dans la base)
reset role;
do $$
declare g bigint; p bigint; o bigint; kid bigint; act bigint; adm bigint; tp text; tother text; tadm text; gid bigint; h jsonb; ids bigint[];
begin
  insert into noel_groups(name) values ('Essai enfants') returning id into g;
  insert into noel_members(name, login) values ('Essai Parent', 'essai-parent') returning id into p;
  insert into noel_members(name, login) values ('Essai Autre', 'essai-autre') returning id into o;
  insert into noel_members(name, login, pin_hash) values ('Essai Actif', 'essai-actif', 'x') returning id into act;
  insert into noel_group_members(group_id, member_id) select g, x from unnest(array[p, o, act]) x;
  tp := noel_new_session(p); tother := noel_new_session(o);
  select id into adm from noel_members where is_admin and removed_at is null order by id limit 1;
  tadm := noel_new_session(adm);

  -- Création : refusée sans administrateur, sans gestionnaire, ou avec un gestionnaire inconnu
  assert noel_admin_child_add(tp, 'Zoé', array[g], array[p])->>'error' = 'denied';
  assert noel_admin_child_add(tadm, 'Zoé', array[g], '{}')->>'error' = 'invalid';
  assert noel_admin_child_add(tadm, 'Zoé', array[g], array[-1::bigint])->>'error' = 'invalid';
  kid := (noel_admin_child_add(tadm, 'Essai Enfant', array[g], array[p])->>'id')::bigint;
  assert kid is not null, 'enfant non créé';
  assert (select pin_hash is null and invite_hash is null and reset_until is null from noel_members where id = kid), 'un enfant n''a ni code ni lien';
  assert not public.noel_is_new((select m from noel_members m where m.id = kid)), 'un enfant ne se connecte pas';
  assert noel_admin_member_managers(tadm, act, array[p])->>'error' = 'activated', 'compte activé géré';
  assert noel_admin_member_managers(tadm, p, array[o])->>'error' = 'invalid', 'un gestionnaire ne peut pas être géré';
  assert noel_admin_child_add(tadm, 'Essai Petit', array[g], array[kid])->>'error' = 'invalid', 'un enfant ne gère pas';

  -- Le parent ajoute, modifie, retire, remet ; un autre ne peut pas
  assert noel_gift_save(tp, null, 'Lego', null, null, null, null, null, null, null, false, kid)->>'ok' = 'true';
  select id into gid from noel_gifts where owner_id = kid;
  assert noel_gift_save(tother, null, 'Intrus', null, null, null, null, null, null, null, false, kid)->>'error' = 'denied';
  assert noel_gift_save(tother, gid, 'Intrus', null, null, null, null, null, null, null, false)->>'error' = 'denied';
  assert noel_gift_delete(tother, gid)->>'error' = 'denied';
  assert noel_trash(tother, kid)->>'error' = 'denied';
  assert noel_gift_save(tp, gid, 'Lego bleu', null, null, null, null, null, null, null, false)->>'ok' = 'true';
  assert noel_gift_delete(tp, gid)->>'ok' = 'true';
  assert jsonb_array_length(noel_trash(tp, kid)->'gifts') = 1;
  assert noel_gift_restore(tp, gid)->>'ok' = 'true';

  -- Le parent voit les réservations de la liste de l'enfant, et peut prendre
  assert noel_take(tother, gid)->>'ok' = 'true';
  h := noel_list(tp, kid);
  assert (h->>'manage')::boolean and not (h->>'mine')::boolean and h->'gifts'->0->>'by' = 'Essai Autre', 'le parent doit voir qui offre';
  assert not (noel_list(tother, kid)->>'manage')::boolean;
  assert noel_release(tother, gid)->>'ok' = 'true';
  assert noel_take(tp, gid)->>'ok' = 'true';

  -- Accueil du parent : l'enfant est dans « managed », pas en double dans les groupes
  h := noel_home(tp);
  assert h->'managed'->0->>'id' = kid::text and (h->'managed'->0->>'offered')::int = 1, 'managed';
  assert not exists (select 1 from jsonb_array_elements(h->'groups') gr, jsonb_array_elements(gr->'members') m where (m->>'id')::bigint = kid), 'enfant en double';
  assert jsonb_array_length(noel_home(tother)->'managed') = 0;

  -- Cacher la liste de l'enfant à « Autre » et au parent (le gestionnaire la voit quand même)
  assert noel_admin_member_view(tp, kid, true, true, '{}', array[o])->>'error' = 'denied';
  assert noel_admin_member_view(tadm, kid, true, true, '{}', array[o, p])->>'ok' = 'true';
  h := noel_home(tother);
  assert not exists (select 1 from jsonb_array_elements(h->'groups') gr, jsonb_array_elements(gr->'members') m where (m->>'id')::bigint = kid), 'liste cachée visible';
  assert noel_list(tother, kid)->>'error' = 'denied', 'liste cachée ouverte';
  assert noel_take(tother, gid)->>'error' = 'denied';
  assert noel_share(tother, gid, 5)->>'error' = 'denied';
  assert noel_list(tp, kid)->>'error' is null, 'le gestionnaire doit toujours voir';
  assert noel_list(tadm, kid)->>'error' is null, 'l''administrateur doit toujours voir';
  assert (select v->'hiddenFrom' from jsonb_array_elements(noel_admin_views(tadm)->'members') v where (v->>'id')::bigint = kid) @> jsonb_build_array(o);
  -- La page précédente (sans p_hidden_from) ne touche pas au masquage
  assert noel_admin_member_view(tadm, kid, true, true, '{}')->>'ok' = 'true';
  assert noel_list(tother, kid)->>'error' = 'denied';
  assert noel_admin_member_view(tadm, kid, true, true, '{}', '{}')->>'ok' = 'true';
  assert noel_list(tother, kid)->>'error' is null, 'réaffichage';

  -- Plus de gestionnaire : compte ordinaire, invitable, plus aucun droit pour l'ancien parent
  assert noel_admin_member_managers(tadm, kid, '{}')->>'ok' = 'true';
  assert noel_gift_save(tp, gid, 'Après', null, null, null, null, null, null, null, false)->>'error' = 'denied';
  assert public.noel_is_new((select m from noel_members m where m.id = kid)), 'sans gestionnaire, première connexion possible';
  assert exists (select 1 from noel_journal where tbl = 'noel_member_managers' and op = 'delete'), 'retrait non journalisé';
  assert exists (select 1 from noel_journal where tbl = 'noel_member_hidden' and op = 'delete'), 'réaffichage non journalisé';
  raise notice 'enfants : création, droits du gestionnaire, listes cachées, retour au compte ordinaire OK';
end $$;
set role anon;
do $$
begin
  begin perform 1 from noel_member_managers limit 1; raise exception 'TABLE OUVERTE'; exception when insufficient_privilege then null; end;
  begin perform 1 from noel_member_hidden limit 1; raise exception 'TABLE OUVERTE'; exception when insufficient_privilege then null; end;
  begin perform noel_manages(1, 2); raise exception 'FONCTION OUVERTE'; exception when insufficient_privilege then null; end;
  raise notice 'anon : tables et noel_manages fermées';
end $$;
reset role;
