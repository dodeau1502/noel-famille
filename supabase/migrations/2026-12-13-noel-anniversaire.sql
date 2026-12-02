-- Liste vivante toute l'année (lot 3, 2 décembre 2026, demande de Dorian).
-- 1. Anniversaire facultatif (jour et mois, sans année) : noel_members.birth_month / birth_day, posé par la personne ou par qui gère sa liste
--    (noel_birthday). Renvoyé par noel_home et noel_list (`birth` : [mois, jour] ou null) à ceux qui voient la liste ; la page affiche
--    « 🎂 Anniversaire dans 12 jours » dans les 30 jours. Rien à voir avec les réservations.
-- 2. « Marquer comme offert » : l'offrant (ou l'acheteur d'une participation) déclare le cadeau remis (given_at sur noel_claims ou sur la ligne
--    de l'acheteur dans noel_shares, noel_given). noel_received le compte aussitôt comme reçu : il quitte la liste et « J'offre », et passe dans
--    « Déjà reçus » du propriétaire (`given` : mois de la remise). Exception à la règle 1 voulue par Dorian, sur le même principe que le
--    26 décembre : le propriétaire ne l'apprend qu'une fois l'offrant ayant confirmé que le cadeau a été remis. Pas d'annulation (comme le 26 décembre).
-- Aucune donnée modifiée : colonnes facultatives ajoutées. Journal : les colonnes d'anniversaire rejoignent le déclencheur de noel_members ;
-- noel_claims et noel_shares sont déjà journalisées.
-- Mise en ligne : migration AVANT la page (la page appelle noel_birthday et noel_given).

alter table public.noel_members
  add column birth_month smallint,
  add column birth_day smallint,
  add constraint noel_members_birth check ((birth_month is null) = (birth_day is null) and (birth_month is null or
    (birth_month between 1 and 12 and birth_day between 1 and case when birth_month = 2 then 29 when birth_month in (4, 6, 9, 11) then 30 else 31 end)));
drop trigger noel_journal_trg on public.noel_members;
create trigger noel_journal_trg after delete or update of name, login, has_list, sees_all, photo, birth_month, birth_day on public.noel_members
  for each row execute function public.noel_log();

alter table public.noel_claims add column given_at timestamptz;
alter table public.noel_shares add column given_at timestamptz;   -- seulement sur la ligne de l'acheteur

-- Moment où l'offrant (ou l'acheteur) a déclaré le cadeau remis, ou null
create or replace function public.noel_given_at(p_gift bigint)
returns timestamptz language sql stable set search_path = public as $$
  select coalesce((select c.given_at from public.noel_claims c where c.gift_id = p_gift),
                  (select max(s.given_at) from public.noel_shares s where s.gift_id = p_gift and s.buyer))
$$;

-- Année où le cadeau a été reçu, ou null : pris avant le dernier 26 décembre (année de ce Noël), sinon déclaré remis (année de la remise).
create or replace function public.noel_received(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select case when t < public.noel_season_start() then extract(year from public.noel_season_start(t + interval '1 year') at time zone 'Europe/Paris')::int
              when gv is not null then extract(year from gv at time zone 'Europe/Paris')::int end
    from (select least((select c.claimed_at from public.noel_claims c where c.gift_id = p_gift),
                       (select min(s.created_at) from public.noel_shares s where s.gift_id = p_gift)) as t,
                 public.noel_given_at(p_gift) as gv) x
$$;
revoke all on function public.noel_given_at(bigint), public.noel_received(bigint) from public, anon, authenticated;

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
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'year', public.noel_received(g.id),
             -- Remis en cours d'année (« Marquer comme offert ») : le mois, pour « Offert en mai 2027 »
             'given', to_char(public.noel_given_at(g.id) at time zone 'Europe/Paris', 'YYYY-MM'))
           order by public.noel_received(g.id) desc, g.title), '[]'::jsonb)
      into recv from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is not null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name, 'birth', case when who.birth_month is null then null else jsonb_build_array(who.birth_month, who.birth_day) end), 'mine', v_mine,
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
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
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

-- Anniversaire : le mien, ou celui d'une liste que je gère. Mois et jour null tous les deux = effacer.
create or replace function public.noel_birthday(p_token text, p_member bigint, p_month int, p_day int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if v_id <> me.id and not public.noel_manages(me.id, v_id) then return jsonb_build_object('error', 'denied'); end if;
  if (p_month is null) <> (p_day is null) or (p_month is not null and (p_month not between 1 and 12 or p_day not between 1 and
       case when p_month = 2 then 29 when p_month in (4, 6, 9, 11) then 30 else 31 end)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_members set birth_month = p_month, birth_day = p_day where id = v_id;
  return jsonb_build_object('ok', true);
end $$;

-- « Marquer comme offert » : ma prise, ou ma participation si je suis l'acheteur. Une seule fois, sans retour.
create or replace function public.noel_given(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if public.noel_received(p_gift) is not null then return jsonb_build_object('ok', true); end if;
  update public.noel_claims set given_at = now() where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_shares set given_at = now() where gift_id = p_gift and member_id = me.id and buyer;
    if not found then return jsonb_build_object('error', 'denied'); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Ne plus être l'acheteur : impossible une fois le cadeau déclaré remis (il reviendrait sur la liste)
create or replace function public.noel_buyer(p_token text, p_gift bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not exists (select 1 from public.noel_shares where gift_id = p_gift and member_id = me.id) or public.noel_received(p_gift) is not null then
    return jsonb_build_object('error', 'denied');
  end if;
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

revoke all on function public.noel_birthday(text,bigint,int,int), public.noel_given(text,bigint) from public;
grant execute on function public.noel_birthday(text,bigint,int,int), public.noel_given(text,bigint) to anon, authenticated;

notify pgrst, 'reload schema';
