-- Accueil « 2 idées restantes » et suggestions pour le site (2 décembre 2026, demandes de Dorian).
-- 1. noel_home : chaque personne de mes groupes et chaque liste que je gère gagne `free` (idées encore libres : la règle de `taken`
--    de noel_list ; une idée pour plusieurs reste libre). Jamais pour moi-même (règle 1 : `me` garde seulement `count`).
--    Copie de noel_home de 2026-12-14-noel-multi, `free` ajouté.
-- 2. Table noel_suggestions (fermée : RLS, aucune policy, revoke ; jamais effacée, `done_at` pour « Lu ») :
--    noel_suggest (tout membre, 1 000 caractères, 10 par heure), noel_suggestions (administrateur : toutes, les plus récentes d'abord),
--    noel_suggestion_done (administrateur : marquer lue, ou non lue).
-- Mise en ligne : migration AVANT la page.

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled, 'multi', x.multi,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled, false as multi
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled, false
                from public.noel_shares s where s.member_id = me.id
              union all
              -- Mes offres sur une idée pour plusieurs, encore en cours (ni remise, ni d'un Noël passé)
              select mc.gift_id, mc.claimed_at, mc.bought, null, mc.paid, false, false, true
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and public.noel_received(g.id) is null), '[]'::jsonb));
end $$;


create table public.noel_suggestions (
  id bigserial primary key,
  member_id bigint not null references public.noel_members(id),
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now(),
  done_at timestamptz
);
alter table public.noel_suggestions enable row level security;
revoke all on public.noel_suggestions from public, anon, authenticated;
revoke all on sequence public.noel_suggestions_id_seq from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_suggestions for each row execute function public.noel_log();
create trigger noel_suggestions_nodelete before delete on public.noel_suggestions for each row execute function public.noel_no_delete();

create or replace function public.noel_suggest(p_token text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v text := btrim(coalesce(p_body, ''));
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if v = '' or char_length(v) > 1000 then return jsonb_build_object('error', 'invalid'); end if;
  if (select count(*) from public.noel_suggestions where member_id = me.id and created_at > now() - interval '1 hour') >= 10 then
    return jsonb_build_object('error', 'throttled');
  end if;
  insert into public.noel_suggestions(member_id, body) values (me.id, v);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_suggestions(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('suggestions', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', m.name, 'body', s.body,
           'at', to_char(s.created_at at time zone 'Europe/Paris', 'YYYY-MM-DD'), 'done', s.done_at is not null) order by s.done_at is not null, s.created_at desc)
         from public.noel_suggestions s join public.noel_members m on m.id = s.member_id), '[]'::jsonb));
end $$;

create or replace function public.noel_suggestion_done(p_token text, p_id bigint, p_done boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_suggestions set done_at = case when p_done then coalesce(done_at, now()) end where id = p_id;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_suggest(text,text), public.noel_suggestions(text), public.noel_suggestion_done(text,bigint,boolean) from public;
grant execute on function public.noel_suggest(text,text), public.noel_suggestions(text), public.noel_suggestion_done(text,bigint,boolean) to anon, authenticated;

notify pgrst, 'reload schema';
