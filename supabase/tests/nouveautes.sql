-- Essai de la migration 2026-12-07-noel-nouveautes sur une COPIE jetable (jamais sur la base de production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare g bigint; a bigint; b bigint; c bigint; ta text; tb text; tc text; k bigint;
begin
  insert into noel_groups(name) values ('Essai neuf') returning id into g;
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  insert into noel_members(name, login, pin_hash) values ('Essai C', 'essaic', 'x') returning id into c;   -- hors groupe
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c);
  -- now() est figé dans une transaction : les dates sont posées à la main
  insert into noel_gifts(title, owner_id, created_at) values ('Ancien', b, now() - interval '2 days');
  assert noel_news(ta)->'news' = '{}'::jsonb, 'liste jamais ouverte';
  assert noel_seen(ta, b)->'ids' = '[]'::jsonb, 'première ouverture';
  update noel_list_seen set seen_at = now() - interval '1 day';
  insert into noel_gifts(title, owner_id, created_at) values ('Neuf', b, now() - interval '1 hour') returning id into k;
  assert (noel_news(ta)->'news'->>(b::text))::int = 1, 'une nouveauté ' || noel_news(ta);
  assert noel_seen(ta, b)->'ids' = jsonb_build_array(k), 'laquelle';
  assert noel_news(ta)->'news' = '{}'::jsonb and noel_seen(ta, b)->'ids' = '[]'::jsonb, 'vue';
  assert noel_seen(tb, b)->'ids' = '[]'::jsonb and noel_news(tb)->'news' = '{}'::jsonb, 'jamais sa propre liste';
  assert noel_seen(tc, b)->>'error' = 'denied', 'hors groupe';
  assert noel_news('faux')->>'error' = 'session';
  assert not has_table_privilege('anon', 'public.noel_list_seen', 'select'), 'table fermée';
end $$;
rollback;
select 'nouveautes : OK';
