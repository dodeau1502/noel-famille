-- Liste toute l'année (2 décembre 2026, demande de Dorian) : après Noël, la liste devient une liste d'idées pour toute l'année.
-- Règle (choix de Dorian) : un cadeau pris (ou avec une participation) AVANT le dernier 26 décembre à 0 h (heure de Paris) est « reçu » :
--   il disparaît de la liste pour tout le monde, propriétaire compris, et de « J'offre ». La personne le retrouve dans « Déjà reçus »
--   (`received` de noel_list, avec l'année du Noël). Ce qui est pris pendant l'année reste « Pris par X » jusqu'au 26 décembre suivant.
--   Exception assumée à la règle 1 : le propriétaire apprend ce qui a été pris, mais seulement une fois ce Noël passé.
-- Aucune tâche planifiée ni colonne : tout est calculé (noel_season_start, noel_received). Aucune table touchée, aucune donnée modifiée.
-- Une prise d'un Noël passé ne peut plus être annulée (noel_release), ni le cadeau repris ou rejoint (noel_take, noel_share).
-- Mise en ligne : migration AVANT la page (la page lit `received`, absent sinon : rien ne casse, la section est simplement vide).

-- Début de la saison en cours : le dernier 26 décembre à 0 h (Paris) passé à la date donnée.
create or replace function public.noel_season_start(p_at timestamptz default now())
returns timestamptz language sql stable set search_path = public as $$
  select case when p_at >= make_timestamptz(y, 12, 26, 0, 0, 0, 'Europe/Paris') then make_timestamptz(y, 12, 26, 0, 0, 0, 'Europe/Paris')
              else make_timestamptz(y - 1, 12, 26, 0, 0, 0, 'Europe/Paris') end
    from (select extract(year from p_at at time zone 'Europe/Paris')::int as y) t
$$;

-- Année du Noël où le cadeau a été offert (2026 pour une prise avant le 26 décembre 2026), ou null s'il n'est pas (encore) reçu.
-- La première prise ou participation compte ; une prise annulée (supprimée) avant le 26 décembre ne compte pas.
create or replace function public.noel_received(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select case when t < public.noel_season_start() then extract(year from public.noel_season_start(t + interval '1 year') at time zone 'Europe/Paris')::int end
    from (select least((select c.claimed_at from public.noel_claims c where c.gift_id = p_gift),
                       (select min(s.created_at) from public.noel_shares s where s.gift_id = p_gift)) as t) x
$$;
revoke all on function public.noel_season_start(timestamptz) from public, anon, authenticated;
revoke all on function public.noel_received(bigint) from public, anon, authenticated;

create or replace function public.noel_list(p_token text, p_member bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb; recv jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco,
             'taken', c.gift_id is not null,
             'mine', coalesce(c.member_id = me.id, false),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end),
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  end if;
  -- Cadeaux reçus aux Noëls passés : montrés à la personne (et à qui gère sa liste) une fois ce Noël passé, jamais avant (règle 1).
  if v_mine or public.noel_manages(me.id, who.id) then
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', g.note,
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'year', public.noel_received(g.id))
           order by public.noel_received(g.id) desc, g.title), '[]'::jsonb)
      into recv from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is not null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res, 'received', recv);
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
          'bought', x.bought, 'amount', x.amount,
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, false, s.amount from public.noel_shares s where s.member_id = me.id) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and public.noel_received(g.id) is null), '[]'::jsonb));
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
  if exists (select 1 from public.noel_shares where gift_id = p_gift) then return jsonb_build_object('error', 'shared'); end if;
  insert into public.noel_claims(gift_id, claimed_by, member_id) values (p_gift, me.name, me.id);
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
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
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_amount is null or p_amount < 1 or p_amount >= 100000 then return jsonb_build_object('error', 'invalid'); end if;
  if exists (select 1 from public.noel_claims where gift_id = p_gift) then return jsonb_build_object('error', 'taken'); end if;
  insert into public.noel_shares(gift_id, member_id, amount) values (p_gift, me.id, round(p_amount, 2))
    on conflict (gift_id, member_id) do update set amount = excluded.amount;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_release(p_token text, p_gift bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if public.noel_received(p_gift) is not null then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  return jsonb_build_object('ok', true);
end $$;

notify pgrst, 'reload schema';
