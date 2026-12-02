-- Grand tri, seconde main, occasions spéciales, fêtes des mères et des pères (3 décembre 2026, idées de Dorian).
-- À appliquer après 2026-12-24-noel-simple, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (la page envoie p_used et p_occasion à noel_gift_save).
-- Aucune migration de données : des colonnes nouvelles, vides par défaut.
-- 1. « ♻️ Seconde main bienvenue » : noel_gifts.used, case du formulaire (noel_gift_save gagne p_used). Ne compte pas comme une
--    modification (changed_at). Renvoyé par noel_list (`used`) à tout le monde : c'est une précision du cadeau, pas une réservation.
-- 2. Grand tri annuel : noel_list renvoie `added` (date d'ajout, ou du dernier « Je le veux toujours »). noel_gift_keep pose
--    noel_gifts.kept_at (la personne ou qui gère sa liste ; pas une modification). « Retirer » = le retrait habituel (corbeille).
--    Règle 1 : basé seulement sur ces dates ; noel_gift_keep répond pareil pour un cadeau libre ou pris.
-- 3. Occasions spéciales (🍼 naissance, 🏡 crémaillère, 💍 mariage, 🎓 diplôme, 🎉 autre fête) : l'administrateur ouvre une occasion sur la
--    liste d'une personne (noel_admin_occasion : genre, date, titre facultatif). Les idées cochées « pour l'occasion » (noel_gifts.occasion_on =
--    date de l'occasion, p_occasion de noel_gift_save) sont montrées à part, en haut de SA liste, avec exactement les mêmes mécaniques
--    (« Je l'offre », participation, surprise : la personne ne voit rien, règle 1). Ouverte jusqu'à 15 jours après la date (noel_occasion_of),
--    puis ses idées redeviennent des idées ordinaires de la liste. Naissance : sur le profil enfant du bébé (créé par l'administrateur).
--    `occasion` ({k, d, t}) dans noel_home (moi, listes gérées, groupes) et noel_list (member).
-- 4. Fête des mères / des pères : l'administrateur indique qui est maman ou papa (noel_members.parent, noel_admin_parent). `fete` dans
--    noel_home et noel_list ; la page affiche un petit bandeau deux semaines avant, vers sa liste (jamais à la personne elle-même).
-- noel_list : copie de 2026-12-14-noel-multi ; noel_home et noel_gift_save : copies de 2026-12-19-noel-corrections ; noel_admin_views : copie
-- de 2026-12-24-noel-simple. Seuls les ajouts décrits ci-dessus changent.

alter table public.noel_gifts add column used boolean not null default false;
alter table public.noel_gifts add column kept_at timestamptz;
alter table public.noel_gifts add column occasion_on date;
alter table public.noel_members add column occasion_kind text check (occasion_kind in ('naissance', 'cremaillere', 'mariage', 'diplome', 'fete'));
alter table public.noel_members add column occasion_date date;
alter table public.noel_members add column occasion_title text check (char_length(occasion_title) <= 40);
alter table public.noel_members add constraint noel_members_occasion_ck check ((occasion_kind is null) = (occasion_date is null));
alter table public.noel_members add column parent text check (parent in ('mere', 'pere'));

-- Occasion ouverte d'une personne ({k, d, t}), ou null : jusqu'à 15 jours après sa date (heure de Paris)
create or replace function public.noel_occasion_of(p_member bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select case when m.occasion_kind is not null and m.occasion_date >= (now() at time zone 'Europe/Paris')::date - 15
              then jsonb_build_object('k', m.occasion_kind, 'd', m.occasion_date, 't', m.occasion_title) end
    from public.noel_members m where m.id = p_member;
$$;
revoke all on function public.noel_occasion_of(bigint) from public, anon, authenticated;

-- Grand tri : « Je le veux toujours » (la personne, ou qui gère sa liste). Même réponse pour un cadeau libre ou pris (règle 1).
create or replace function public.noel_gift_keep(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts g set kept_at = now()
   where g.id = p_gift and g.removed_at is null and (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id));
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Ouvrir (ou changer) une occasion sur la liste d'une personne ; p_kind null = la fermer
create or replace function public.noel_admin_occasion(p_token text, p_member bigint, p_kind text, p_date date, p_title text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare t text := nullif(trim(coalesce(p_title, '')), ''); today date := (now() at time zone 'Europe/Paris')::date;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_kind is not null and (p_kind not in ('naissance', 'cremaillere', 'mariage', 'diplome', 'fete') or p_date is null
     or p_date < today - 15 or p_date > today + 400 or char_length(t) > 40) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_members set occasion_kind = p_kind, occasion_date = case when p_kind is not null then p_date end,
         occasion_title = case when p_kind is not null then t end
   where id = p_member and removed_at is null;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Maman / papa (fête des mères, des pères) ; null = ni l'un ni l'autre
create or replace function public.noel_admin_parent(p_token text, p_member bigint, p_parent text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_parent is not null and p_parent not in ('mere', 'pere') then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set parent = p_parent where id = p_member and removed_at is null;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- noel_admin_views : copie de 2026-12-24-noel-simple, plus `parent` et `occasion` (même passée, pour la fiche)
create or replace function public.noel_admin_views(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'hasList', m.has_list, 'seesAll', m.sees_all, 'simple', m.simple,
      'parent', m.parent,
      'occasion', case when m.occasion_kind is not null then jsonb_build_object('k', m.occasion_kind, 'd', m.occasion_date, 't', m.occasion_title,
                     'open', public.noel_occasion_of(m.id) is not null) end,
      'sees', coalesce((select jsonb_agg(v.owner_id order by v.owner_id) from public.noel_member_sees v where v.member_id = m.id), '[]'::jsonb),
      'hiddenFrom', coalesce((select jsonb_agg(h.viewer_id order by h.viewer_id) from public.noel_member_hidden h where h.owner_id = m.id), '[]'::jsonb),
      'managers', coalesce((select jsonb_agg(x.manager_id order by x.manager_id) from public.noel_member_managers x where x.child_id = m.id), '[]'::jsonb)))
    from public.noel_members m where m.removed_at is null), '[]'::jsonb));
end $$;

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
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name, 'birth', case when who.birth_month is null then null else jsonb_build_array(who.birth_month, who.birth_day) end,
                            'occasion', public.noel_occasion_of(who.id), 'fete', who.parent), 'mine', v_mine,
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

drop function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean);
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null,
                                                 p_multi boolean default null,
                                                 p_used boolean default null, p_occasion boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint; v_id bigint; v_occ date;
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
    if (select count(*) from public.noel_gifts g where g.owner_id = v_owner and g.removed_at is null
        and public.noel_received(g.id) is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    v_occ := (select case when public.noel_occasion_of(o.id) is not null then o.occasion_date end from public.noel_members o where o.id = v_owner);
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top, multi, used, occasion_on)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false), coalesce(p_multi, false), coalesce(p_used, false),
            case when p_occasion then v_occ end) returning id into v_id;
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    v_id := prev.id;
    v_occ := (select case when public.noel_occasion_of(o.id) is not null then o.occasion_date end from public.noel_members o where o.id = prev.owner_id);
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
      -- Ni « seconde main », ni l'occasion ne comptent comme une modification (changed_at) : l'objet est le même
      used = coalesce(p_used, prev.used),
      occasion_on = case when p_occasion is null then prev.occasion_on when p_occasion then coalesce(v_occ, prev.occasion_on) end,
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

revoke all on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean,boolean,boolean) from public;
grant execute on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean,boolean,boolean) to anon, authenticated;
revoke all on function public.noel_gift_keep(text,bigint), public.noel_admin_occasion(text,bigint,text,date,text), public.noel_admin_parent(text,bigint,text) from public;
grant execute on function public.noel_gift_keep(text,bigint), public.noel_admin_occasion(text,bigint,text,date,text), public.noel_admin_parent(text,bigint,text) to anon, authenticated;

notify pgrst, 'reload schema';
