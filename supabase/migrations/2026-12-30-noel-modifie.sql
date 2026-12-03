-- « Ce cadeau a été modifié » : montrer à celui qui l'offre CE QUI a changé (3 décembre 2026, demande de Dorian).
-- À appliquer après 2026-12-29-noel-accroches (ou seule : elle ne dépend que de 2026-12-26-noel-livraison), en tant que noel_owner
-- (psql --single-transaction), après un pg_dump -Fc. Dev d'abord. Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. noel_gift_was(gift, depuis) : l'état du cadeau au moment de ma prise = la ligne AVANT la première modification qui la suit
--    (noel_journal), comparée à l'état actuel. Renvoie seulement les champs qui ont changé (nom, lien, taille, couleur, précisions, prix),
--    chacun en [avant, maintenant] ("" ou 0 = rien), ou null. Pas appelable par la page : seulement depuis noel_home.
-- 2. noel_home.offering : `was` (ce qui précède), quand `changed` est vrai. Seulement à celui qui offre (règle 1 : rien n'en revient au
--    propriétaire, et seul le cadeau lui-même est montré, jamais une donnée de réservation).
-- noel_home : copie de 2026-12-26-noel-livraison, plus `was`.

create index if not exists noel_journal_gift on public.noel_journal ((data ->> 'id'), at) where tbl = 'noel_gifts';

create or replace function public.noel_gift_was(p_gift bigint, p_since timestamptz)
returns jsonb language sql stable security definer set search_path = public as $$
  select nullif(jsonb_strip_nulls(jsonb_build_object(
      'title', case when o.title is distinct from g.title then jsonb_build_array(o.title, g.title) end,
      'url',   case when o.url   is distinct from g.url   then jsonb_build_array(coalesce(o.url, ''), coalesce(g.url, '')) end,
      'size',  case when o.size  is distinct from g.size  then jsonb_build_array(coalesce(o.size, ''), coalesce(g.size, '')) end,
      'color', case when o.color is distinct from g.color then jsonb_build_array(coalesce(o.color, ''), coalesce(g.color, '')) end,
      'note',  case when nullif(concat_ws(' · ', o.variant, o.note), '') is distinct from nullif(concat_ws(' · ', g.variant, g.note), '')
                    then jsonb_build_array(concat_ws(' · ', o.variant, o.note), concat_ws(' · ', g.variant, g.note)) end,
      'price', case when o.price is distinct from g.price then jsonb_build_array(coalesce(o.price, 0), coalesce(g.price, 0)) end)), '{}'::jsonb)
    from public.noel_gifts g,
         lateral (select r.* from public.noel_journal j, jsonb_populate_record(null::public.noel_gifts, j.data) r
                   where j.tbl = 'noel_gifts' and j.op = 'update' and j.data ->> 'id' = p_gift::text and j.at > p_since
                   order by j.at, j.id limit 1) o
   where g.id = p_gift
$$;
revoke all on function public.noel_gift_was(bigint, timestamptz) from public, anon, authenticated;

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
                             'occasion', public.noel_occasion_of(me.id),
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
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
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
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
          -- « Je l'ai déjà reçu » posé par la personne pendant que je l'offrais : je suis prévenu (rien n'en revient à la personne)
          'received', g.received_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          -- Ce qui a changé depuis ma prise (nom, lien, taille, couleur, précisions, prix : l'ancienne valeur)
          'was', case when g.changed_at > x.at then public.noel_gift_was(g.id, x.at) end,
          -- Délai de livraison annoncé par le site ([min, max] jours) et date de ma prise : alerte « pas encore acheté » dans « J'offre »
          'ship', case when g.ship_min is not null then jsonb_build_array(g.ship_min, g.ship_max) end,
          'at', to_char(x.at at time zone 'Europe/Paris', 'YYYY-MM-DD'),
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
       where g.owner_id <> me.id and (public.noel_received(g.id) is null
              or (g.received_at >= public.noel_season_start() and x.at >= public.noel_season_start()))), '[]'::jsonb));
end $$;
