-- « Depuis ta dernière visite » (2 décembre 2026, choix de Dorian : une fenêtre à l'arrivée, pas une page à part).
-- Ce qui s'est passé sur les listes des AUTRES depuis la dernière visite : jamais rien sur les réservations de sa propre liste (règle 1).
-- Compté PAR LISTE (« Sur la liste de Papi : 2 cadeaux pris »), jamais par personne qui offre : « Léa a pris 2 cadeaux » sans dire où
-- laisserait deviner, par élimination, qu'ils sont sur sa propre liste.
-- 1. Table noel_since (fermée : RLS, aucune policy, revoke) : date de la dernière visite, une ligne par compte, sur le serveur
--    (pas sur l'appareil : passer du téléphone à l'ordinateur ne remontre pas les mêmes nouvelles). Pas une donnée de liste : non journalisée.
-- 2. noel_since(p_token) : la première fois, note la date et ne renvoie rien (rien d'ancien). Ensuite, depuis la dernière visite :
--    people  : listes de mes groupes et listes que je gère (pas les listes vues seulement comme administrateur) : idées ajoutées
--              (pas pour une liste que je gère, c'est moi qui les ajoute) et cadeaux pris, participations ou offres « à plusieurs »
--              par d'autres que moi, avec leurs prénoms (déjà visibles sur la liste : « Pris par X ») ;
--    offers  : ce que j'offre et qui a changé, a été retiré ou déclaré déjà reçu (comme l'alerte de « J'offre ») ;
--    likes   : « Bravo pour la déco » reçus sur ma liste ou une liste que je gère (prénoms, déjà visibles sous la liste) ;
--    replies : réponses de Dorian à mes suggestions.
-- 3. noel_since_done(p_token, p_at) : la fenêtre a été vue (ou il n'y avait rien) ; p_at = le `now` renvoyé par noel_since, pour ne
--    rien perdre de ce qui arrive entre les deux appels.
-- Mise en ligne : migration AVANT la page.

create table public.noel_since (
  member_id bigint primary key references public.noel_members(id),
  seen_at timestamptz not null default now()
);
alter table public.noel_since enable row level security;
revoke all on public.noel_since from public, anon, authenticated;

create or replace function public.noel_since(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); t timestamptz; v_now timestamptz := now(); s0 timestamptz := public.noel_season_start();
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select seen_at into t from public.noel_since where member_id = me.id;
  if t is null then
    insert into public.noel_since (member_id, seen_at) values (me.id, v_now) on conflict (member_id) do nothing;
    return jsonb_build_object('now', v_now, 'since', null);
  end if;
  return jsonb_build_object('now', v_now, 'since', t,
    'people', coalesce((
      with o as (
        select m.id, m.name, public.noel_manages(me.id, m.id) as kid
          from public.noel_members m
         where m.id <> me.id and m.removed_at is null and public.noel_sees(me.id, m.id)
           and (public.noel_manages(me.id, m.id)
                or exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                            where a.member_id = me.id and b.member_id = m.id))),
      -- Prises, participations et offres « à plusieurs » faites depuis la dernière visite, par d'autres que moi, sur des cadeaux encore sur la liste
      acts as (
        select g.owner_id, a.gift_id, a.member_id
          from (select c.gift_id, c.member_id, c.claimed_at as at from public.noel_claims c
                union all select s.gift_id, s.member_id, s.created_at from public.noel_shares s
                union all select mc.gift_id, mc.member_id, mc.claimed_at from public.noel_multi_claims mc) a
          join public.noel_gifts g on g.id = a.gift_id
         where a.at > t and a.at >= s0 and a.member_id is distinct from me.id
           and g.removed_at is null and public.noel_received(g.id) is null),
      x as (
        select o.id, o.name, o.kid,
               case when o.kid then 0 else (select count(*) from public.noel_gifts g where g.owner_id = o.id and g.removed_at is null
                                              and g.created_at > t and public.noel_received(g.id) is null) end as ideas,
               (select count(distinct a.gift_id) from acts a where a.owner_id = o.id) as taken,
               (select coalesce(jsonb_agg(n.name order by n.name), '[]'::jsonb) from (select distinct m.name from acts a
                  join public.noel_members m on m.id = a.member_id and m.removed_at is null where a.owner_id = o.id) n) as names
          from o)
      select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'kid', x.kid, 'ideas', x.ideas, 'taken', x.taken, 'by', x.names)
                       order by x.kid desc, x.ideas + x.taken desc, x.name)
        from x where x.ideas > 0 or x.taken > 0), '[]'::jsonb),
    'offers', coalesce((
      select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'ownerId', o.id, 'ownerName', o.name,
               'kind', case when g.removed_at is not null then 'removed' when g.received_at is not null then 'received' else 'changed' end)
             order by o.name, g.title)
        from public.noel_gifts g join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id
         and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
           or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
           or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)))
         and (g.removed_at > t or g.received_at > t
              -- modifié après la dernière visite ET après que je l'ai pris (sinon je l'ai vu tel quel)
              or (g.changed_at > t and g.changed_at > coalesce((select max(z.at) from (
                    select c.claimed_at as at from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id
                    union all select s.created_at from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id
                    union all select mc.claimed_at from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id) z), g.changed_at)))
         and (public.noel_received(g.id) is null or g.received_at > t)), '[]'::jsonb),
    'likes', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name, 'mine', o.id = me.id, 'names', y.names) order by o.id <> me.id, o.name)
        from (select l.owner_id, jsonb_agg(m.name order by l.liked_at) as names
                from public.noel_style_likes l join public.noel_members m on m.id = l.member_id and m.removed_at is null
               where l.liked_at > t and (l.owner_id = me.id or public.noel_manages(me.id, l.owner_id))
               group by l.owner_id) y
        join public.noel_members o on o.id = y.owner_id), '[]'::jsonb),
    'replies', (select count(*) from public.noel_suggestions s where s.member_id = me.id and s.reply is not null and s.replied_at > t));
end $$;

create or replace function public.noel_since_done(p_token text, p_at timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v timestamptz := least(coalesce(p_at, now()), now());
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  insert into public.noel_since as s (member_id, seen_at) values (me.id, v)
  on conflict (member_id) do update set seen_at = greatest(s.seen_at, excluded.seen_at);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_since(text), public.noel_since_done(text,timestamptz) from public;
grant execute on function public.noel_since(text), public.noel_since_done(text,timestamptz) to anon, authenticated;

notify pgrst, 'reload schema';
