-- « Ce que j'offre » amélioré (lot 2, 2 décembre 2026, demande de Dorian).
-- 1. Vrai prix payé : noel_claims.paid existait déjà (jamais lu) ; noel_paid le pose ou l'efface. Les totaux de la page le préfèrent au prix indicatif.
-- 2. Participation à plusieurs : un seul acheteur par cadeau (noel_buyer, index unique partiel), qui coche « C'est acheté » (noel_bought) et note
--    le prix payé (noel_paid) ; chaque autre participant coche « Ma part est réglée » (noel_settled).
-- Règle 1 : tout cela n'est renvoyé que par noel_home (« offering »), à l'offrant et aux participants du même cadeau, jamais au propriétaire
-- (offering exclut sa propre liste) ni dans noel_list. noel_shares est déjà journalisée (mise à jour et suppression).
-- Aucune donnée modifiée : trois colonnes ajoutées avec une valeur par défaut, une colonne facultative.
-- Mise en ligne : migration AVANT la page (la page appelle noel_paid, noel_buyer, noel_settled).

alter table public.noel_shares
  add column buyer boolean not null default false,
  add column bought boolean not null default false,
  add column settled boolean not null default false,
  add column paid numeric check (paid is null or (paid > 0 and paid < 100000));   -- prix payé par l'acheteur, jamais renvoyé au propriétaire
create unique index noel_shares_one_buyer on public.noel_shares (gift_id) where buyer;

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
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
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
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled
                from public.noel_shares s where s.member_id = me.id) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and public.noel_received(g.id) is null), '[]'::jsonb));
end $$;

-- Prix réellement payé : sur ma prise, ou sur ma participation si je suis l'acheteur. null l'efface.
create or replace function public.noel_paid(p_token text, p_gift bigint, p_paid numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_paid is not null and not (p_paid > 0 and p_paid < 100000) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_claims set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_shares set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id and buyer;
    if not found then return jsonb_build_object('error', 'denied'); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- « C'est acheté » : sur ma prise, ou sur ma participation si je suis l'acheteur
create or replace function public.noel_bought(p_token text, p_gift bigint, p_bought boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_claims set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_shares set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id and buyer;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- « Je m'occupe de l'acheter » : un seul acheteur parmi les participants (taken si un autre l'est déjà).
-- Ne plus l'être efface aussi « acheté » et le prix payé.
create or replace function public.noel_buyer(p_token text, p_gift bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not exists (select 1 from public.noel_shares where gift_id = p_gift and member_id = me.id) then return jsonb_build_object('error', 'denied'); end if;
  if coalesce(p_on, false) then
    if exists (select 1 from public.noel_shares where gift_id = p_gift and buyer and member_id <> me.id) then return jsonb_build_object('error', 'taken'); end if;
    update public.noel_shares set buyer = true, settled = false where gift_id = p_gift and member_id = me.id;
  else
    update public.noel_shares set buyer = false, bought = false, paid = null where gift_id = p_gift and member_id = me.id;
  end if;
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
end $$;

-- « Ma part est réglée » : pour un participant qui n'est pas l'acheteur
create or replace function public.noel_settled(p_token text, p_gift bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_shares set settled = coalesce(p_on, false) where gift_id = p_gift and member_id = me.id and not buyer;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_paid(text,bigint,numeric), public.noel_buyer(text,bigint,boolean), public.noel_settled(text,bigint,boolean),
  public.noel_bought(text,bigint,boolean) from public;
grant execute on function public.noel_paid(text,bigint,numeric), public.noel_buyer(text,bigint,boolean), public.noel_settled(text,bigint,boolean),
  public.noel_bought(text,bigint,boolean) to anon, authenticated;

notify pgrst, 'reload schema';
