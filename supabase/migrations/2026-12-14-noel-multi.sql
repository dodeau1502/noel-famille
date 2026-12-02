-- Idées « plusieurs personnes peuvent l'offrir » (lot 4, 2 décembre 2026, demande de Dorian) : un bon livre, des chaussettes, une carte-cadeau…
-- - noel_gifts.multi (case à l'ajout et à la modification, noel_gift_save gagne p_multi et renvoie l'id).
-- - Table noel_multi_claims (une ligne par offrant) : noel_claims garde sa garantie « un seul offrant » pour les cadeaux ordinaires.
--   Fermée (RLS, aucune policy, revoke), journalisée, jamais vidée.
-- - Une offre est « en cours » jusqu'au 26 décembre qui suit (noel_multi_open) ; ensuite l'idée reste sur la liste, prête pour l'année suivante.
--   Les offres multi ne la font jamais passer dans « Déjà reçus » : seul le propriétaire le décide (noel_gift_received, comme pour les autres).
-- - noel_take / noel_release / noel_bought / noel_paid : la même chose pour une offre multi. noel_share refuse une idée multi
--   (chacun offre sa propre version).
-- - Passer une idée prise en multi : la prise ordinaire devient une offre multi. Repasser en ordinaire : les offres en cours la font « Prise par … ».
-- Règle 1 : le propriétaire ne reçoit que `multi` (sa case), jamais qui offre ni combien de fois ; noel_gift_save répond pareil.
-- Corrige aussi noel_admin_member_restore : depuis 2026-12-12-noel-offre, une participation journalisée avant cette migration n'avait pas
-- les colonnes obligatoires buyer / bought / settled (la restauration aurait échoué) ; un ancien acheteur ne redevient acheteur que si la place est libre.
-- Aucune donnée modifiée. Mise en ligne : migration AVANT la page.

alter table public.noel_gifts add column multi boolean not null default false;

create table public.noel_multi_claims (
  gift_id bigint not null references public.noel_gifts(id) on delete cascade,
  member_id bigint not null references public.noel_members(id) on delete cascade,
  claimed_at timestamptz not null default now(),
  bought boolean not null default false,
  paid numeric check (paid is null or (paid > 0 and paid < 100000)),   -- prix payé, jamais renvoyé au propriétaire
  primary key (gift_id, member_id)
);
alter table public.noel_multi_claims enable row level security;
revoke all on public.noel_multi_claims from anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_multi_claims for each row execute function public.noel_log();
create trigger noel_keep_all before truncate on public.noel_multi_claims for each statement execute function public.noel_no_delete();

-- Offre multi en cours : faite depuis le dernier 26 décembre
create or replace function public.noel_multi_open(p_claimed timestamptz)
returns boolean language sql stable set search_path = public as $$
  select p_claimed >= public.noel_season_start()
$$;

-- Reçu (année) ou null : déclaré reçu par le propriétaire, sinon pris avant le dernier 26 décembre. Idée multi : seules d'éventuelles
-- anciennes participations comptent ; les offres multi ne la retirent jamais.
create or replace function public.noel_received(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select case when gv is not null then extract(year from gv at time zone 'Europe/Paris')::int
              when t < public.noel_season_start() then extract(year from public.noel_season_start(t + interval '1 year') at time zone 'Europe/Paris')::int
         end
    from (select case when (select multi from public.noel_gifts where id = p_gift) then
                        (select min(s.created_at) from public.noel_shares s where s.gift_id = p_gift)
                      else least((select c.claimed_at from public.noel_claims c where c.gift_id = p_gift),
                                 (select min(s.created_at) from public.noel_shares s where s.gift_id = p_gift),
                                 (select min(mc.claimed_at) from public.noel_multi_claims mc where mc.gift_id = p_gift)) end as t,
                 public.noel_given_at(p_gift) as gv) x
$$;
revoke all on function public.noel_multi_open(timestamptz), public.noel_received(bigint) from public, anon, authenticated;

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
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco, 'multi', g.multi)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco, 'multi', g.multi,
             -- Idée pour plusieurs (multi) : jamais « prise », on montre qui l'offre déjà cette saison (givers)
             'taken', not g.multi and (c.gift_id is not null or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))),
             'mine', coalesce(c.member_id = me.id, false)
                     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', case when not g.multi then coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end,
                            (select string_agg(m.name, ', ' order by mc.claimed_at) from public.noel_multi_claims mc join public.noel_members m on m.id = mc.member_id
                              where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))) end,
             'givers', case when g.multi then coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'mine', m.id = me.id) order by mc.claimed_at)
                              from public.noel_multi_claims mc join public.noel_members m on m.id = mc.member_id
                             where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at)), '[]'::jsonb) end,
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
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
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
       where not public.noel_multi_open(noel_multi_claims.claimed_at);
    return jsonb_build_object('ok', true);
  end if;
  if exists (select 1 from public.noel_shares where gift_id = p_gift) then return jsonb_build_object('error', 'shared'); end if;
  if exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at)) then return jsonb_build_object('error', 'taken'); end if;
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
  -- Idée pour plusieurs : pas de participation, chacun offre sa propre version
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null or g.multi then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_amount is null or p_amount < 1 or p_amount >= 100000 then return jsonb_build_object('error', 'invalid'); end if;
  if exists (select 1 from public.noel_claims where gift_id = p_gift)
     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at)) then
    return jsonb_build_object('error', 'taken');
  end if;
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
  -- Offre multi : seulement si elle est de cette saison (une offre d'un Noël passé reste)
  delete from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  return jsonb_build_object('ok', true);
end $$;

-- « C'est acheté », prix payé : ma prise, mon offre multi en cours, ou ma participation si je suis l'acheteur
create or replace function public.noel_bought(p_token text, p_gift bigint, p_bought boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_claims set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_multi_claims mc set bought = coalesce(p_bought, false) where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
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
    update public.noel_multi_claims mc set paid = round(p_paid, 2) where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  end if;
  if not found then
    update public.noel_shares set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id and buyer;
    if not found then return jsonb_build_object('error', 'denied'); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Ajouter, modifier : p_multi (null = inchangé, faux à l'ajout) ; renvoie l'id. Même réponse que l'idée soit prise ou non (règle 1).
drop function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint);
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null,
                                                 p_multi boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint; v_id bigint;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    v_owner := coalesce(p_owner, me.id);
    if v_owner <> me.id and not public.noel_manages(me.id, v_owner)
       and not (me.is_admin and exists (select 1 from public.noel_members where id = v_owner)) then
      return jsonb_build_object('error', 'denied');
    end if;
    if (select count(*) from public.noel_gifts where owner_id = v_owner and removed_at is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top, multi)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false), coalesce(p_multi, false)) returning id into v_id;
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    v_id := prev.id;
    -- Passée en « plusieurs » alors qu'elle est prise : la prise devient une offre multi (sans rien en dire)
    if coalesce(p_multi, prev.multi) and not prev.multi and public.noel_received(prev.id) is null then
      insert into public.noel_multi_claims(gift_id, member_id, claimed_at, bought, paid)
        select c.gift_id, c.member_id, c.claimed_at, c.bought, c.paid from public.noel_claims c
         where c.gift_id = prev.id and c.member_id is not null
        on conflict do nothing;
      delete from public.noel_claims where gift_id = prev.id and member_id is not null;
    end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false), multi = coalesce(p_multi, prev.multi),
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Supprimer un compte : ce que la personne offrait est libéré (gardé au journal, à la même heure que removed_at)
create or replace function public.noel_admin_member_remove(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set removed_at = now(), pin_hash = null, invite_hash = null,
      -- date passée : après restauration, l'administrateur propose « Réinitialiser le code »
      reset_until = case when pin_hash is not null or reset_until is not null then now() end
   where id = p_member and not is_admin and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_sessions where member_id = p_member;
  delete from public.noel_group_members where member_id = p_member;
  delete from public.noel_claims where member_id = p_member;
  delete from public.noel_shares where member_id = p_member;
  delete from public.noel_multi_claims where member_id = p_member;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_admin_member_restore(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_at timestamptz;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  select removed_at into v_at from public.noel_members where id = p_member for update;
  if v_at is null then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set removed_at = null where id = p_member;
  insert into public.noel_group_members(group_id, member_id)
    select (j.data ->> 'group_id')::bigint, p_member from public.noel_journal j
     where j.tbl = 'noel_group_members' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and exists (select 1 from public.noel_groups g where g.id = (j.data ->> 'group_id')::bigint)
    on conflict do nothing;
  -- Ses réservations et participations reviennent, sauf si quelqu'un d'autre a pris le cadeau entre-temps
  insert into public.noel_claims
    select r.* from public.noel_journal j, jsonb_populate_record(null::public.noel_claims, j.data) r
     where j.tbl = 'noel_claims' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and not exists (select 1 from public.noel_shares s where s.gift_id = r.gift_id)
    on conflict do nothing;
  -- Colonnes nommées : une ligne journalisée avant 2026-12-12-noel-offre n'a ni buyer, ni bought, ni settled
  insert into public.noel_shares(gift_id, member_id, amount, created_at, buyer, bought, settled, paid)
    select r.gift_id, r.member_id, r.amount, r.created_at,
           coalesce(r.buyer, false) and not exists (select 1 from public.noel_shares b where b.gift_id = r.gift_id and b.buyer),
           coalesce(r.bought, false), coalesce(r.settled, false), r.paid
      from public.noel_journal j, jsonb_populate_record(null::public.noel_shares, j.data) r
     where j.tbl = 'noel_shares' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and not exists (select 1 from public.noel_claims c where c.gift_id = r.gift_id)
    on conflict do nothing;
  insert into public.noel_multi_claims
    select r.* from public.noel_journal j, jsonb_populate_record(null::public.noel_multi_claims, j.data) r
     where j.tbl = 'noel_multi_claims' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
    on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean) from public;
grant execute on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean) to anon, authenticated;

notify pgrst, 'reload schema';
