-- Essai de la migration 2026-12-25-noel-occasions sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f occasions.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare a bigint; b bigint; adm bigint; grp bigint; g1 bigint; g2 bigint; g3 bigint; ta text; tb text; tadm text; r jsonb; it jsonb;
  today date := (now() at time zone 'Europe/Paris')::date;
begin
  insert into noel_members(name, login) values ('Occ A', 'occ-a') returning id into a;
  insert into noel_members(name, login) values ('Occ B', 'occ-b') returning id into b;
  insert into noel_members(name, login, is_admin) values ('Occ Adm', 'occ-adm', true) returning id into adm;
  insert into noel_groups(name) values ('Groupe occasions') returning id into grp;
  insert into noel_group_members values (grp, a), (grp, b);
  ta := noel_new_session(a); tb := noel_new_session(b); tadm := noel_new_session(adm);

  -- 1. Seconde main : enregistré, montré à tous, ne compte pas comme une modification
  r := noel_gift_save(ta, null, 'Vélo', null, null, null, null, null, null, null, false, null, null, true);
  assert r->>'ok' = 'true', r::text; g1 := (r->>'id')::bigint;
  assert (select used from noel_gifts where id = g1);
  select x into it from jsonb_array_elements(noel_list(tb, a)->'gifts') x where (x->>'id')::bigint = g1;
  assert (it->>'used')::boolean, it::text;
  assert noel_gift_save(ta, g1, 'Vélo', null, null, null, null, null, null, null, false, null, null, false)->>'ok' = 'true';
  assert not (select used from noel_gifts where id = g1);
  assert (select changed_at from noel_gifts where id = g1) is null, 'seconde main : pas une modification';
  -- Sans p_used (ancienne page) : la valeur reste
  update noel_gifts set used = true where id = g1;
  assert noel_gift_save(ta, g1, 'Vélo', null, null, null, null, null, null, null, false)->>'ok' = 'true';
  assert (select used from noel_gifts where id = g1);

  -- 2. Grand tri : date d'ajout, « Je le veux toujours » ; même réponse libre ou pris (règle 1)
  update noel_gifts set created_at = now() - interval '400 days' where id = g1;
  select x into it from jsonb_array_elements(noel_list(ta, a)->'gifts') x where (x->>'id')::bigint = g1;
  assert (it->>'added')::date < today - 365, it::text;
  assert noel_take(tb, g1)->>'ok' = 'true';
  assert noel_gift_keep(ta, g1)->>'ok' = 'true', 'pris : même réponse';
  select x into it from jsonb_array_elements(noel_list(ta, a)->'gifts') x where (x->>'id')::bigint = g1;
  assert (it->>'added')::date = today, it::text;
  assert not (it ? 'taken'), 'rien sur les réservations';
  assert noel_gift_keep(tb, g1)->>'error' = 'denied', 'pas celui qui offre';
  assert noel_gift_keep('faux', g1)->>'error' = 'session';
  assert (select changed_at from noel_gifts where id = g1) is null, 'garder : pas une modification';

  -- 3. Occasion : seul l'administrateur l'ouvre ; idées cochées montrées à part ; fermée = idées ordinaires
  assert noel_admin_occasion(ta, a, 'cremaillere', today + 20, null)->>'error' = 'denied';
  assert noel_admin_occasion(tadm, a, 'bapteme', today + 20, null)->>'error' = 'invalid';
  assert noel_admin_occasion(tadm, a, 'cremaillere', today - 30, null)->>'error' = 'invalid';
  assert noel_admin_occasion(tadm, a, 'cremaillere', null, null)->>'error' = 'invalid';
  assert noel_admin_occasion(tadm, a, 'cremaillere', today + 20, repeat('x', 41))->>'error' = 'invalid';
  assert noel_admin_occasion(tadm, a, 'cremaillere', today + 20, ' Pendaison de crémaillère ')->>'ok' = 'true';
  r := noel_home(tb);
  select x into it from jsonb_array_elements(r->'groups'->0->'members') x where (x->>'id')::bigint = a;
  assert it->'occasion'->>'k' = 'cremaillere' and it->'occasion'->>'t' = 'Pendaison de crémaillère', it::text;
  assert noel_home(ta)->'me'->'occasion'->>'k' = 'cremaillere';
  r := noel_gift_save(ta, null, 'Plaid', null, null, null, null, null, null, null, false, null, null, null, true);
  g2 := (r->>'id')::bigint;
  assert (select occasion_on from noel_gifts where id = g2) = today + 20;
  r := noel_gift_save(ta, null, 'Livre', null, null, null, null, null, null, null, false, null, null, null, false);
  g3 := (r->>'id')::bigint;
  assert (select occasion_on from noel_gifts where id = g3) is null;
  r := noel_list(tb, a);
  assert r->'member'->'occasion'->>'k' = 'cremaillere', r::text;
  select x into it from jsonb_array_elements(r->'gifts') x where (x->>'id')::bigint = g2;
  assert (it->>'occ')::boolean, it::text;
  select x into it from jsonb_array_elements(r->'gifts') x where (x->>'id')::bigint = g3;
  assert not (it->>'occ')::boolean, it::text;
  -- Les mêmes mécaniques : on peut l'offrir, la personne n'en sait rien
  assert noel_take(tb, g2)->>'ok' = 'true';
  select x into it from jsonb_array_elements(noel_list(ta, a)->'gifts') x where (x->>'id')::bigint = g2;
  assert (it->>'occ')::boolean and not (it ? 'taken') and not (it ? 'by'), it::text;
  -- Modifier sans p_occasion garde l'occasion ; décocher la retire
  assert noel_gift_save(ta, g2, 'Plaid', null, null, null, null, null, null, null, false)->>'ok' = 'true';
  assert (select occasion_on from noel_gifts where id = g2) = today + 20;
  assert noel_gift_save(ta, g3, 'Livre', null, null, null, null, null, null, null, false, null, null, null, true)->>'ok' = 'true';
  assert (select occasion_on from noel_gifts where id = g3) = today + 20;
  assert (select changed_at from noel_gifts where id = g3) is null, 'occasion : pas une modification';
  -- Occasion passée de plus de 15 jours : plus rien, les idées redeviennent ordinaires
  update noel_members set occasion_date = today - 16 where id = a;
  r := noel_list(tb, a);
  assert r->'member'->'occasion' = 'null'::jsonb, r::text;
  select x into it from jsonb_array_elements(r->'gifts') x where (x->>'id')::bigint = g2;
  assert not (it->>'occ')::boolean, it::text;
  r := noel_gift_save(ta, null, 'Tasse', null, null, null, null, null, null, null, false, null, null, null, true);
  assert (select occasion_on from noel_gifts where id = (r->>'id')::bigint) is null, 'pas d''occasion ouverte';
  -- Fermer
  update noel_members set occasion_date = today + 20 where id = a;
  assert noel_admin_occasion(tadm, a, null, null, null)->>'ok' = 'true';
  assert (select occasion_kind is null and occasion_date is null and occasion_title is null from noel_members where id = a);
  assert noel_list(tb, a)->'member'->'occasion' = 'null'::jsonb;

  -- 4. Fête des mères / des pères
  assert noel_admin_parent(ta, a, 'mere')->>'error' = 'denied';
  assert noel_admin_parent(tadm, a, 'tante')->>'error' = 'invalid';
  assert noel_admin_parent(tadm, a, 'mere')->>'ok' = 'true';
  select x into it from jsonb_array_elements(noel_home(tb)->'groups'->0->'members') x where (x->>'id')::bigint = a;
  assert it->>'fete' = 'mere', it::text;
  assert noel_list(tb, a)->'member'->>'fete' = 'mere';
  select x into it from jsonb_array_elements(noel_admin_views(tadm)->'members') x where (x->>'id')::bigint = a;
  assert it->>'parent' = 'mere', it::text;
  assert noel_admin_parent(tadm, a, null)->>'ok' = 'true';
  assert (select parent is null from noel_members where id = a);

  -- Droits
  assert has_function_privilege('anon', 'noel_gift_keep(text,bigint)', 'execute');
  assert has_function_privilege('anon', 'noel_admin_occasion(text,bigint,text,date,text)', 'execute');   -- vérifie lui-même l'administrateur
  assert not has_function_privilege('anon', 'noel_occasion_of(bigint)', 'execute');
  raise notice 'occasions : tous les essais passent';
end $$;
rollback;
