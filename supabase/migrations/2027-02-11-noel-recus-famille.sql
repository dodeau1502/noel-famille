-- Après Noël, famille par famille (25 décembre 2026, demande de Dorian : « il faut que TOUTES les personnes de la deuxième famille n'aient pas à le
-- faire tant que je n'ai pas activé »).
-- À appliquer APRÈS 2027-02-10-noel-recus, en tant que noel_owner, AVANT la page. Aucune donnée de liste touchée.
-- 1. noel_groups.recus_held_at : famille « en attente » (null = la question se pose normalement, le 25 décembre à midi) ; recus_at : quand elle a été activée.
-- 2. noel_season_of(personne) : début de la saison pour CETTE personne. Une seule de ses familles en attente suffit : pour elle, Noël n'est pas
--    encore passé (rien à valider, pas de notification ; ses cadeaux restent « pris » et dans « J'offre » de ceux qui offrent). À l'activation :
--    tout ce qui a été pris jusque-là, même entre le 25 décembre et ce jour-là, est à valider.
-- 3. noel_multi_open(date, cadeau) et les fonctions qui s'en servent : copies exactes, avec la saison de la personne à la place de la date commune.
-- 4. noel_admin_recus(token, groupe, activer) : lire et régler, administrateur seul.
-- 5. noel_wrapped_open : les coulisses du Wrapped restent fermées pour une famille en attente (règle 1).

alter table public.noel_groups add column if not exists recus_held_at timestamptz, add column if not exists recus_at timestamptz;

-- « - 60 jours » : une mise en attente faite juste APRÈS le 25 décembre à midi vaut pour ce Noël-là
create or replace function public.noel_season_of(p_owner bigint)
returns timestamptz language sql stable set search_path = public as $$
  select greatest(public.noel_season_start(z.at),
                  (select max(g.recus_at) from public.noel_group_members gm join public.noel_groups g on g.id = gm.group_id
                    where gm.member_id = p_owner and g.recus_at <= z.at))
    from (select coalesce(min(g.recus_held_at) - interval '60 days', now()) as at
            from public.noel_group_members gm join public.noel_groups g on g.id = gm.group_id where gm.member_id = p_owner) z
$$;
create or replace function public.noel_multi_open(p_claimed timestamptz, p_gift bigint)
returns boolean language sql stable set search_path = public as $$
  select p_claimed >= public.noel_season_of((select g.owner_id from public.noel_gifts g where g.id = p_gift))
$$;

-- À valider : pris avant la saison de la personne, et pas de réponse depuis. L'année ne dépasse jamais celle du dernier Noël (activation en janvier).
create or replace function public.noel_pending(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select y.year
    from public.noel_gifts g
    cross join lateral (
      select max(x.at) as at, least(extract(year from public.noel_season_start(max(x.at) + interval '1 year') at time zone 'Europe/Paris'),
                                    extract(year from public.noel_season_start() at time zone 'Europe/Paris'))::int as year
        from (select c.claimed_at as at from public.noel_claims c where c.gift_id = g.id
              union all select s.created_at from public.noel_shares s where s.gift_id = g.id
              union all select mc.claimed_at from public.noel_multi_claims mc where mc.gift_id = g.id) x
       where x.at < public.noel_season_of(g.owner_id)) y
   where g.id = p_gift and g.removed_at is null and g.received_at is null and y.at is not null
     and not exists (select 1 from public.noel_received_answers a where a.gift_id = g.id and a.answer is not null and a.at >= y.at)
$$;

create or replace function public.noel_list(p_token text, p_member bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb; recv jsonb := '[]'::jsonb; v_occ date;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  -- Occasion ouverte (naissance, crémaillère…) : ses idées sont montrées à part, en haut de la liste
  v_occ := case when public.noel_occasion_of(who.id) is not null then who.occasion_date end;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco, 'multi', g.multi,
             'used', g.used, 'occ', coalesce(g.occasion_on = v_occ, false), 'added', to_char(greatest(g.created_at, g.kept_at) at time zone 'Europe/Paris', 'YYYY-MM-DD'))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco, 'multi', g.multi,
             'used', g.used, 'occ', coalesce(g.occasion_on = v_occ, false), 'added', to_char(greatest(g.created_at, g.kept_at) at time zone 'Europe/Paris', 'YYYY-MM-DD'),
             -- Idée pour plusieurs (multi) : jamais « prise », on montre qui l'offre déjà cette saison (givers)
             'taken', not g.multi and (c.gift_id is not null or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at, mc.gift_id))),
             'mine', coalesce(c.member_id = me.id, false)
                     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id)),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', case when not g.multi then coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end,
                            (select string_agg(m.name, ', ' order by mc.claimed_at) from public.noel_multi_claims mc join public.noel_members m on m.id = mc.member_id
                              where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at, mc.gift_id))) end,
             'givers', case when g.multi then coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'mine', m.id = me.id) order by mc.claimed_at)
                              from public.noel_multi_claims mc join public.noel_members m on m.id = mc.member_id
                             where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at, mc.gift_id)), '[]'::jsonb) end,
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  end if;
  -- Cadeaux reçus aux Noëls passés : montrés à la personne (et à qui gère sa liste) une fois ce Noël passé, jamais avant (règle 1).
  if v_mine or public.noel_manages(me.id, who.id) then
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', g.note,
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'year', public.noel_received(g.id),
             -- Remis en cours d'année (« Marquer comme offert ») : le mois, pour « Offert en mai 2027 »
             'given', to_char(public.noel_given_at(g.id) at time zone 'Europe/Paris', 'YYYY-MM'))
           order by public.noel_received(g.id) desc, g.title), '[]'::jsonb)
      into recv from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is not null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name, 'birth', case when who.birth_month is null then null else jsonb_build_array(who.birth_month, who.birth_day) end,
                            'occasion', public.noel_occasion_of(who.id), 'fete', who.parent), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res, 'received', recv);
end $$;

create or replace function public.noel_bought(p_token text, p_gift bigint, p_bought boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_claims set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_multi_claims mc set bought = coalesce(p_bought, false) where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id);
  end if;
  if not found then
    update public.noel_shares set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id and buyer;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_paid(p_token text, p_gift bigint, p_paid numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_paid is not null and not (p_paid > 0 and p_paid < 100000) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_claims set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_multi_claims mc set paid = round(p_paid, 2) where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id);
  end if;
  if not found then
    update public.noel_shares set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id and buyer;
    if not found then return jsonb_build_object('error', 'denied'); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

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
           or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id)))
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

create or replace function public.noel_i_offer(p_member bigint, p_gift bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.noel_claims c where c.gift_id = p_gift and c.member_id = p_member)
      or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = p_member and public.noel_multi_open(mc.claimed_at, mc.gift_id))
      or exists (select 1 from public.noel_shares s where s.gift_id = p_gift and s.member_id = p_member)
$$;

create or replace function public.noel_mark_bought(p_member bigint, p_gift bigint, p_on boolean default true)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.noel_claims set bought = p_on where gift_id = p_gift and member_id = p_member and bought is distinct from p_on;
  update public.noel_multi_claims mc set bought = p_on where mc.gift_id = p_gift and mc.member_id = p_member
     and public.noel_multi_open(mc.claimed_at, mc.gift_id) and mc.bought is distinct from p_on;
  update public.noel_shares set bought = p_on where gift_id = p_gift and member_id = p_member and buyer and bought is distinct from p_on;
end $$;

create or replace function public.noel_paid_port(p_token text, p_gift bigint, p_port numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_port is not null and not (p_port >= 0 and round(p_port, 2) < 1000) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_claims set paid_port = round(p_port, 2) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_multi_claims mc set paid_port = round(p_port, 2) where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id);
  end if;
  if not found then
    update public.noel_shares set paid_port = round(p_port, 2) where gift_id = p_gift and member_id = me.id and buyer;
    if not found then return jsonb_build_object('error', 'denied'); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_ports(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('ports', coalesce((
    select jsonb_object_agg(g.id, g.ship_cost) from public.noel_gifts g
     where g.ship_cost is not null and (public.noel_sees(me.id, g.owner_id) or public.noel_i_offer(me.id, g.id))), '{}'::jsonb),
   'paid', coalesce((
    select jsonb_object_agg(x.gift_id, x.paid_port) from (
      select c.gift_id, c.paid_port from public.noel_claims c where c.member_id = me.id
      union all select s.gift_id, s.paid_port from public.noel_shares s where s.member_id = me.id and s.buyer
      union all select mc.gift_id, mc.paid_port from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id)) x
     where x.paid_port is not null), '{}'::jsonb));
end $$;

create or replace function public.noel_person_offers(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); p public.noel_members; q public.noel_person;
        v_edit boolean; v_show boolean; v_lists jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not public.noel_knows(me.id, p_member) then return jsonb_build_object('error', 'denied'); end if;
  select * into p from public.noel_members where id = p_member;
  select * into q from public.noel_person where member_id = p_member;
  v_edit := me.id = p.id or public.noel_manages(me.id, p.id);
  v_show := coalesce(q.show_offers, true);
  if v_show or v_edit then
    select coalesce(jsonb_agg(jsonb_build_object('id', x.owner_id, 'name', x.owner_name, 'gifts', x.gifts) order by x.owner_name), '[]'::jsonb) into v_lists
      from (select o.id as owner_id, o.name as owner_name,
                   jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'image', g.image_url,
                                                'part', not (c.gift_id is not null or mc.gift_id is not null)) order by g.id) as gifts
              from public.noel_gifts g
              join public.noel_members o on o.id = g.owner_id and o.removed_at is null
              left join public.noel_claims c on c.gift_id = g.id and c.member_id = p.id
              left join public.noel_multi_claims mc on mc.gift_id = g.id and mc.member_id = p.id and public.noel_multi_open(mc.claimed_at, mc.gift_id)
              left join public.noel_shares s on s.gift_id = g.id and s.member_id = p.id
             where g.removed_at is null
               and (c.gift_id is not null or mc.gift_id is not null or s.gift_id is not null)
               and g.owner_id <> me.id                      -- règle 1 : jamais ma propre liste
               and g.owner_id <> p.id
               and public.noel_sees(me.id, g.owner_id)      -- seulement des listes que je peux ouvrir
               and public.noel_received(g.id) is null
             group by o.id, o.name) x;
  end if;
  return jsonb_build_object('ok', true,
    'member', jsonb_build_object('id', p.id, 'name', p.name, 'hasList', p.has_list),
    'bio', coalesce(q.bio, ''),
    'canEdit', v_edit,
    'show', v_show,
    'canList', p.has_list and p.id <> me.id and public.noel_sees(me.id, p.id),
    'hidden', not v_show and not v_edit,
    'offers', v_lists);
end $$;

create or replace function public.noel_share(p_token text, p_gift bigint, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  -- Idée pour plusieurs : pas de participation, chacun offre sa propre version
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null or g.multi then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_amount is null or p_amount < 1 or p_amount >= 100000 then return jsonb_build_object('error', 'invalid'); end if;
  -- Offert au dernier Noël, la personne n'a pas encore dit si elle l'a reçu
  if public.noel_pending(p_gift) is not null then return jsonb_build_object('error', 'taken'); end if;
  if exists (select 1 from public.noel_claims where gift_id = p_gift)
     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at, mc.gift_id)) then
    return jsonb_build_object('error', 'taken');
  end if;
  insert into public.noel_shares(gift_id, member_id, amount) values (p_gift, me.id, round(p_amount, 2))
    on conflict (gift_id, member_id) do update set amount = excluded.amount;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_take(p_token text, p_gift bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- verrou sur la fiche : « je l'offre » et « je participe » ne peuvent pas se croiser
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  -- Sa propre liste : même réponse pour un cadeau libre ou pris
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null then
    return jsonb_build_object('error', 'denied');
  end if;
  if g.multi then
    -- Plusieurs offrants : une ligne par personne ; une offre d'un Noël passé repart à zéro (l'ancienne reste au journal)
    insert into public.noel_multi_claims(gift_id, member_id) values (p_gift, me.id)
      on conflict (gift_id, member_id) do update set claimed_at = now(), bought = false, paid = null
       where not public.noel_multi_open(noel_multi_claims.claimed_at, noel_multi_claims.gift_id);
    return jsonb_build_object('ok', true);
  end if;
  if exists (select 1 from public.noel_shares where gift_id = p_gift) then return jsonb_build_object('error', 'shared'); end if;
  if exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at, mc.gift_id)) then return jsonb_build_object('error', 'taken'); end if;
  insert into public.noel_claims(gift_id, claimed_by, member_id) values (p_gift, me.name, me.id);
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
end $$;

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
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at, mc.gift_id))))),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at, mc.gift_id))))),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id))))) order by m.name)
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
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and (public.noel_received(g.id) is null
              or (g.received_at >= public.noel_season_of(g.owner_id) and x.at >= public.noel_season_of(g.owner_id)))), '[]'::jsonb));
end $$;

create or replace function public.noel_release(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- Un cadeau validé à Noël, ou d'un Noël passé, ne se libère pas (il reviendrait sur la liste) ; un cadeau déclaré reçu cette saison, si
  if public.noel_received(p_gift) is not null
     and not exists (select 1 from public.noel_gifts g where g.id = p_gift and g.received_at >= public.noel_season_of(g.owner_id) and public.noel_given_at(g.id) is not null) then
    return jsonb_build_object('error', 'denied');
  end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  -- Offre multi : seulement si elle est de cette saison (une offre d'un Noël passé reste)
  delete from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at, mc.gift_id);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_push_due_on(p_today date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_in7 date := p_today + 7;
  v_rappel boolean := extract(month from p_today) = 12 and extract(day from p_today) between 12 and 23;
  v_msgs jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('noel_push_due'));
  drop table if exists pd_who, pd_pairs, pd_idees, pd_anniv, pd_mine, pd_offre, pd_rappel;   -- appel répété dans la même transaction (essais)

  -- Personnes qui peuvent recevoir : un appareil abonné, un compte actif et au moins une session ouverte
  create temp table pd_who on commit drop as
    select m.id, (select min(s.created_at) from public.noel_push_subs s where s.member_id = m.id) as since
      from public.noel_members m
     where m.removed_at is null
       and exists (select 1 from public.noel_push_subs s where s.member_id = m.id)
       and exists (select 1 from public.noel_sessions x where x.member_id = m.id);

  -- Listes des AUTRES que je vois et avec qui je partage un groupe (jamais la mienne, jamais celles que je gère)
  create temp table pd_pairs on commit drop as
    select w.id as member_id, w.since, o.id as owner_id, o.name as owner_name, o.birth_month, o.birth_day
      from pd_who w join public.noel_members o on o.id <> w.id and o.removed_at is null and o.has_list
     where not public.noel_manages(w.id, o.id)
       and public.noel_sees(w.id, o.id)
       and exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                    where a.member_id = w.id and b.member_id = o.id);

  -- 1. Nouvelles idées : depuis l'abonnement, la dernière visite de la liste et la dernière annonce ; 15 min d'attente ; 6 h entre deux
  create temp table pd_idees on commit drop as
    select p.member_id, p.owner_id, p.owner_name, count(*) as n
      from pd_pairs p join public.noel_gifts g on g.owner_id = p.owner_id
     where g.removed_at is null and public.noel_received(g.id) is null
       and g.created_at < now() - interval '15 minutes'
       and g.created_at > greatest(p.since,
             (select ls.seen_at from public.noel_list_seen ls where ls.member_id = p.member_id and ls.owner_id = p.owner_id),
             (select ps.at from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '6 hours')
     group by p.member_id, p.owner_id, p.owner_name;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'idees', owner_id from pd_idees
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- 2. Anniversaire dans 7 jours (29 février : le 28 les années non bissextiles), une fois par an
  create temp table pd_anniv on commit drop as
    select p.member_id, p.owner_id, p.owner_name from pd_pairs p
     where p.birth_month is not null
       and (( p.birth_month = extract(month from v_in7) and p.birth_day = extract(day from v_in7))
         or ( p.birth_month = 2 and p.birth_day = 29 and extract(month from v_in7) = 2 and extract(day from v_in7) = 28
              and extract(day from (date_trunc('year', v_in7) + interval '1 month 28 days')::date) <> 29))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'anniv' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '300 days');
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'anniv', owner_id from pd_anniv
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Ce que chacun offre en ce moment sur les listes des AUTRES (comme noel_home.offering) : prise seule, participation, offre multi
  create temp table pd_mine on commit drop as
    select w.id as member_id, w.since, x.gift_id, x.at, x.bought
      from pd_who w
      join lateral (
        select c.gift_id, c.claimed_at as at, c.bought from public.noel_claims c where c.member_id = w.id
        union all
        -- À plusieurs : « acheté » ne compte que pour celui qui s'occupe de l'achat ; les autres n'ont rien à acheter (bought vrai)
        select s.gift_id, s.created_at, not s.buyer or s.bought from public.noel_shares s where s.member_id = w.id
        union all
        select mc.gift_id, mc.claimed_at, mc.bought from public.noel_multi_claims mc where mc.member_id = w.id and public.noel_multi_open(mc.claimed_at, mc.gift_id)) x on true
      join public.noel_gifts g on g.id = x.gift_id
     where g.owner_id <> w.id
       -- jamais ce qui était offert à un Noël passé : plus rien à acheter, plus d'alerte
       and x.at >= public.noel_season_of(g.owner_id) and (public.noel_received(g.id) is null or g.received_at >= public.noel_season_of(g.owner_id));

  -- 3. Un cadeau que j'offre a été modifié, retiré ou déclaré reçu : 15 min après, une fois par changement, après mon abonnement
  create temp table pd_offre on commit drop as
    select y.member_id, y.gift_id, y.ev, y.kind, o.id as owner_id, o.name as owner_name, g.title
      from (select m.member_id, m.gift_id, m.since,
                   case when g.removed_at is not null then 'removed' when g.received_at is not null then 'received' else 'changed' end as kind,
                   greatest(case when g.changed_at > m.at then g.changed_at end,
                            case when g.removed_at > m.at then g.removed_at end,
                            case when g.received_at > m.at then g.received_at end) as ev
              from pd_mine m join public.noel_gifts g on g.id = m.gift_id) y
      join public.noel_gifts g on g.id = y.gift_id
      join public.noel_members o on o.id = g.owner_id
     where y.ev is not null and y.ev > y.since and y.ev < now() - interval '15 minutes'
       and y.ev > coalesce((select po.at from public.noel_push_offer po where po.member_id = y.member_id and po.gift_id = y.gift_id), '-infinity');
  insert into public.noel_push_offer(member_id, gift_id, at) select member_id, gift_id, ev from pd_offre
  on conflict (member_id, gift_id) do update set at = excluded.at;

  -- 4. Rappel avant Noël (12 au 23 décembre), une fois par an, s'il reste quelque chose à acheter
  create temp table pd_rappel on commit drop as
    select m.member_id, count(*) as n
      from pd_mine m join public.noel_gifts g on g.id = m.gift_id
     where v_rappel and not m.bought and g.removed_at is null and public.noel_received(g.id) is null
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = m.member_id and ps.kind = 'rappel' and ps.owner_id = m.member_id
                        and ps.at > now() - interval '300 days')
     group by m.member_id;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'rappel', member_id from pd_rappel
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Un message par personne et par type (plusieurs listes : un seul message), puis un envoi par appareil
  with msg as (
    select member_id,
           case when count(*) = 1 then '🎁 ' || min(owner_name) || case when sum(n) > 1 then ' a ajouté ' || sum(n) || ' idées' else ' a ajouté une idée' end
                else '🎁 Nouvelles idées sur ' || count(*) || ' listes' end as title,
           case when count(*) = 1 then 'Touche pour voir sa liste.'
                else string_agg(owner_name, ', ' order by owner_name) || ' ont ajouté des idées.' end as body,
           case when count(*) = 1 then '/#liste/' || min(owner_id) else '/#' end as url,
           'idees' as tag
      from pd_idees group by member_id
    union all
    select member_id, '🎂 Anniversaire de ' || owner_name || ' dans 7 jours', 'Regarde sa liste pour trouver une idée.',
           '/#liste/' || owner_id, 'anniv-' || owner_id
      from pd_anniv
    union all
    select member_id,
           case when count(*) > 1 then '⚠️ ' || count(*) || ' cadeaux que tu offres ont changé'
                when min(kind) = 'removed' then '⚠️ ' || min(owner_name) || ' a retiré un cadeau que tu offrais'
                when min(kind) = 'received' then '⚠️ ' || min(owner_name) || ' a déjà reçu un cadeau que tu offres'
                else '⚠️ ' || min(owner_name) || ' a modifié un cadeau que tu offres' end,
           case when count(*) > 1 then 'Regarde « J''offre » avant d''acheter.'
                else '« ' || left(min(title), 60) || ' » : regarde « J''offre » avant d''acheter.' end,
           '/#offre', 'offre'
      from pd_offre group by member_id
    union all
    select member_id, '🎄 Noël approche',
           case when n > 1 then 'Il te reste ' || n || ' cadeaux à acheter.' else 'Il te reste un cadeau à acheter.' end || ' Touche pour voir « J''offre ».',
           '/#offre', 'rappel'
      from pd_rappel)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', msg.title, 'body', msg.body, 'url', msg.url, 'tag', msg.tag)), '[]'::jsonb)
    into v_msgs
    from msg join public.noel_push_subs s on s.member_id = msg.member_id;
  return jsonb_build_object('items', v_msgs);
end $$;

create or replace function public.noel_received_ask(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s0 timestamptz := public.noel_season_start();
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'year', extract(year from s0 at time zone 'Europe/Paris')::int,
    -- À valider : ma liste et celles que je gère. Jamais qui l'offrait.
    'ask', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url, 'price', g.price, 'multi', g.multi,
                              'details', concat_ws(' · ', g.size, g.color), 'owner', o.id, 'name', o.name, 'year', public.noel_pending(g.id))
                            order by o.id <> me.id, o.name, g.top desc, g.rank nulls last, g.created_at, g.id)
        from public.noel_gifts g join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where (o.id = me.id or public.noel_manages(me.id, o.id)) and public.noel_pending(g.id) is not null), '[]'::jsonb),
    -- Réponses déjà données depuis ce Noël, pour les revoir et les corriger
    'done', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url, 'multi', g.multi,
                              'owner', o.id, 'name', o.name, 'answer', a.answer) order by o.id <> me.id, o.name, a.at)
        from public.noel_received_answers a join public.noel_gifts g on g.id = a.gift_id join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where a.answer is not null and a.at >= public.noel_season_of(o.id) and now() < public.noel_season_of(o.id) + interval '60 days' and g.removed_at is null and (o.id = me.id or public.noel_manages(me.id, o.id))), '[]'::jsonb),
    -- Sur les listes des AUTRES que je vois : offert à Noël, en attente de sa réponse (jamais sur la mienne)
    'wait', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'owner', o.id) order by g.id)
        from public.noel_gifts g join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where o.id <> me.id and not g.multi and public.noel_sees(me.id, o.id) and public.noel_pending(g.id) is not null), '[]'::jsonb),
    -- Ce que J'AI offert à Noël : sa réponse. `free` : pas reçu, de nouveau libre
    'given', coalesce((select jsonb_agg(jsonb_build_object('id', z.id, 'title', z.title, 'image', z.image, 'owner', z.owner, 'name', z.name, 'multi', z.multi,
                              'state', z.state, 'free', z.free) order by z.name, z.title)
        from (
          select distinct on (g.id) g.id, g.title, g.image_url as image, o.id as owner, o.name, g.multi,
                 case when g.removed_at is not null then 'removed' when g.received_at is not null then 'yes'
                      when public.noel_pending(g.id) is not null then 'wait'
                      else coalesce((select a.answer from public.noel_received_answers a where a.gift_id = g.id and a.answer is not null order by a.year desc limit 1), 'wait') end as state,
                 g.removed_at is null and g.received_at is null
                   and not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                   and not exists (select 1 from public.noel_shares s where s.gift_id = g.id)
                   and (g.multi or not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at, mc.gift_id))) as free,
                 x.at
            from (select c.gift_id, c.claimed_at as at from public.noel_claims c where c.member_id = me.id
                  union all select s.gift_id, s.created_at from public.noel_shares s where s.member_id = me.id
                  union all select mc.gift_id, mc.claimed_at from public.noel_multi_claims mc where mc.member_id = me.id
                  -- « Pas reçu » : ma prise a été retirée, je l'apprends ici
                  union all select a.gift_id, a.at - interval '1 year' from public.noel_received_answers a
                             where a.answer = 'no' and a.at >= public.noel_season_of((select o2.owner_id from public.noel_gifts o2 where o2.id = a.gift_id)) and exists (select 1
                               from jsonb_array_elements(coalesce(a.was -> 'claims', '[]'::jsonb) || coalesce(a.was -> 'shares', '[]'::jsonb)) w
                              where (w ->> 'member_id')::bigint = me.id)) x
            join public.noel_gifts g on g.id = x.gift_id
            join public.noel_members o on o.id = g.owner_id and o.removed_at is null
           where o.id <> me.id
             -- offert à nouveau depuis : c'est dans « J'offre », pas ici
             and not exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id and c.claimed_at >= public.noel_season_of(o.id))
             and not exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id and s.created_at >= public.noel_season_of(o.id))
             and x.at < public.noel_season_of(o.id)
           order by g.id, x.at desc) z
       -- « en attente » : tant qu'il le faut ; les réponses et les cadeaux retirés : ceux de ce Noël, pendant 60 jours
       where z.state = 'wait' or z.state = 'removed' or (now() < public.noel_season_of(z.owner) + interval '60 days' and z.at >= s0 - interval '1 year')), '[]'::jsonb));
end $$;

create or replace function public.noel_received_answer(p_token text, p_gift bigint, p_answer text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; old public.noel_received_answers;
        v_year int; v_was jsonb; s0 timestamptz;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- verrou sur la fiche, comme noel_take et noel_share
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  if g.id is null or g.owner_id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id) or me.is_admin) then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_answer is not null and p_answer not in ('yes', 'no', 'again') or p_answer = 'again' and not g.multi then
    return jsonb_build_object('error', 'invalid');
  end if;
  s0 := public.noel_season_of(g.owner_id);
  v_year := public.noel_pending(p_gift);
  if v_year is null then
    -- Déjà répondu depuis ce Noël : on peut corriger (60 jours), ou annuler tout de suite (10 minutes)
    select * into old from public.noel_received_answers a where a.gift_id = p_gift and a.answer is not null and a.at >= s0
       and now() < s0 + interval '60 days' and (p_answer is not null or a.at > now() - interval '10 minutes') order by a.year desc limit 1;
    if old.gift_id is null then return jsonb_build_object('error', 'denied'); end if;
    v_year := old.year;
    if old.answer = p_answer then return jsonb_build_object('ok', true); end if;
    if old.answer = 'yes' then
      update public.noel_gifts set received_at = null where id = p_gift;
    elsif old.answer = 'no' and not exists (select 1 from public.noel_claims where gift_id = p_gift)
          and not exists (select 1 from public.noel_shares where gift_id = p_gift)
          and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at, mc.gift_id)) then
      insert into public.noel_claims select * from jsonb_populate_recordset(null::public.noel_claims, coalesce(old.was -> 'claims', '[]'::jsonb));
      insert into public.noel_shares select * from jsonb_populate_recordset(null::public.noel_shares, coalesce(old.was -> 'shares', '[]'::jsonb));
    end if;
  end if;
  if p_answer is null then
    if old.gift_id is not null then
      update public.noel_received_answers set answer = null, was = null, member_id = me.id, at = now() where gift_id = p_gift and year = v_year;
    end if;
    return jsonb_build_object('ok', true);
  end if;
  if p_answer = 'yes' then
    update public.noel_gifts set received_at = now() where id = p_gift;
  elsif p_answer = 'no' and not g.multi then
    -- Pas reçu : le cadeau redevient libre. Les prises d'avant Noël sont gardées dans `was` (et au journal)
    v_was := jsonb_build_object(
      'claims', coalesce((select jsonb_agg(to_jsonb(c)) from public.noel_claims c where c.gift_id = p_gift and c.claimed_at < s0), '[]'::jsonb),
      'shares', coalesce((select jsonb_agg(to_jsonb(s)) from public.noel_shares s where s.gift_id = p_gift and s.created_at < s0), '[]'::jsonb));
    delete from public.noel_claims where gift_id = p_gift and claimed_at < s0;
    delete from public.noel_shares where gift_id = p_gift and created_at < s0;
  end if;
  insert into public.noel_received_answers(gift_id, year, answer, member_id, was) values (p_gift, v_year, p_answer, me.id, v_was)
    on conflict (gift_id, year) do update set answer = excluded.answer, member_id = excluded.member_id, at = now(), was = excluded.was;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_received_push()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb; s0 timestamptz := public.noel_season_start();
begin
  with who as (
    select m.id, (select ps.at from public.noel_push_sent ps where ps.member_id = m.id and ps.owner_id = m.id and ps.kind = 'recus' and ps.at >= s0) as first
      from public.noel_members m
     where m.removed_at is null
       and exists (select 1 from public.noel_push_subs s where s.member_id = m.id)
       and exists (select 1 from public.noel_sessions x where x.member_id = m.id)
       and exists (select 1 from public.noel_gifts g where (g.owner_id = m.id or public.noel_manages(m.id, g.owner_id)) and now() < public.noel_season_of(g.owner_id) + interval '21 days' and public.noel_pending(g.id) is not null)),
  due as (
    insert into public.noel_push_sent(member_id, kind, owner_id)
      select w.id, case when w.first is null then 'recus' else 'recus2' end, w.id from who w
       where w.first is null
          or (w.first < now() - interval '3 days'
              and not exists (select 1 from public.noel_push_sent ps where ps.member_id = w.id and ps.owner_id = w.id and ps.kind = 'recus2' and ps.at >= s0))
      on conflict (member_id, kind, owner_id) do update set at = now()
    returning member_id)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', '🎁 As-tu reçu tes cadeaux ?',
           'body', 'Dis-le en quelques secondes : ce que tu n''as pas reçu reste sur ta liste.',
           'url', '/#recus', 'tag', 'recus')), '[]'::jsonb)
    into v from due d join public.noel_push_subs s on s.member_id = d.member_id;
  return v;
end $$;

create or replace function public.noel_wrapped_open(p_owner bigint)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_late timestamptz; v_null boolean; v_n int; v_paris timestamp := now() at time zone 'Europe/Paris';
begin
  -- Une de ses familles n'a pas encore fêté Noël
  if exists (select 1 from public.noel_group_members gm join public.noel_groups g on g.id = gm.group_id where gm.member_id = p_owner and g.recus_held_at is not null) then return false; end if;
  select max(g.opens_at), bool_or(g.opens_at is null), count(*) into v_late, v_null, v_n
    from public.noel_group_members gm join public.noel_groups g on g.id = gm.group_id where gm.member_id = p_owner;
  if coalesce(v_n, 0) = 0 or v_null then
    return not (extract(month from v_paris) in (11) or (extract(month from v_paris) = 12 and extract(day from v_paris) <= 25));
  end if;
  return now() >= v_late;
end $$;

-- Lire (p_ask null) ou régler une famille. Activer avant le 25 décembre à midi : la question viendra à midi, comme pour tout le monde.
create or replace function public.noel_admin_recus(p_token text, p_group bigint default null, p_ask boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_ask is not null then
    if p_ask then
      update public.noel_groups set recus_at = case when public.noel_season_start() > public.noel_season_start(recus_held_at - interval '60 days') then now() else recus_at end,
             recus_held_at = null where id = p_group and recus_held_at is not null;
    else
      update public.noel_groups set recus_held_at = now() where id = p_group and recus_held_at is null;
    end if;
    if not exists (select 1 from public.noel_groups where id = p_group) then return jsonb_build_object('error', 'invalid'); end if;
  end if;
  return jsonb_build_object('ok', true, 'open', now() >= public.noel_season_start() and now() < public.noel_season_start() + interval '60 days',
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'held', g.recus_held_at is not null) order by g.name) from public.noel_groups g), '[]'::jsonb));
end $$;

revoke all on function public.noel_season_of(bigint), public.noel_multi_open(timestamptz, bigint), public.noel_pending(bigint) from public, anon, authenticated;
revoke all on function public.noel_admin_recus(text, bigint, boolean) from public;
grant execute on function public.noel_admin_recus(text, bigint, boolean) to anon, authenticated;

notify pgrst, 'reload schema';
