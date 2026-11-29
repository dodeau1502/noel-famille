-- 5 décembre 2026 : profils enfants gérés par d'autres comptes, et listes cachées à des personnes choisies (demande de Dorian).
-- À appliquer en tant que noel_owner (`set role noel_owner;`, psql --single-transaction), après un pg_dump -Fc, d'abord sur une copie.
--
-- Profil enfant = un compte sans code qui a au moins un gestionnaire. Le gestionnaire remplit la liste, voit qui a pris quoi et peut
--   prendre (l'enfant ne se connecte pas : la surprise est gardée). Un compte activé ne peut JAMAIS être géré, sinon son gestionnaire
--   verrait des réservations que la personne pourrait lui demander. Gestionnaires retirés = compte ordinaire, à inviter.
-- Liste cachée : la personne nommée ne voit plus cette liste, même si elle voit « toutes les listes de ses groupes ». Les gestionnaires
--   et l'administrateur la voient toujours. Ce qu'elle avait déjà pris reste dans « J'offre ».
-- Réglages faits par l'administrateur seul. Règle 1 inchangée : sur SA liste, aucune donnée de réservation.

create table public.noel_member_managers (
  child_id bigint not null references public.noel_members(id),
  manager_id bigint not null references public.noel_members(id),
  primary key (child_id, manager_id),
  check (child_id <> manager_id)
);
create table public.noel_member_hidden (
  owner_id bigint not null references public.noel_members(id),
  viewer_id bigint not null references public.noel_members(id),
  primary key (owner_id, viewer_id),
  check (owner_id <> viewer_id)
);
alter table public.noel_member_managers enable row level security;
alter table public.noel_member_hidden enable row level security;
revoke all on public.noel_member_managers, public.noel_member_hidden from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_member_managers for each row execute function public.noel_log();
create trigger noel_journal_trg after update or delete on public.noel_member_hidden for each row execute function public.noel_log();

-- p_me gère-t-il la liste de p_child ? (faux si p_child est null ou supprimé)
create or replace function public.noel_manages(p_me bigint, p_child bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.noel_member_managers x join public.noel_members c on c.id = x.child_id
                  where x.manager_id = p_me and x.child_id = p_child and c.removed_at is null)
$$;
revoke all on function public.noel_manages(bigint,bigint) from public, anon, authenticated;

create or replace function public.noel_sees(p_me bigint, p_other bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select p_me = p_other
      or exists (select 1 from public.noel_members m where m.id = p_me and m.is_admin)
      or public.noel_manages(p_me, p_other)
      or (exists (select 1 from public.noel_members o where o.id = p_other and o.has_list)
          and not exists (select 1 from public.noel_member_hidden h where h.owner_id = p_other and h.viewer_id = p_me)
          and exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                       where a.member_id = p_me and b.member_id = p_other)
          and (exists (select 1 from public.noel_members m where m.id = p_me and m.sees_all)
               or exists (select 1 from public.noel_member_sees v where v.member_id = p_me and v.owner_id = p_other)))
$$;

-- Accueil : « managed » = les listes que je gère (retirées des groupes pour ne pas apparaître deux fois) ; les listes cachées disparaissent.
create or replace function public.noel_home(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null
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
       where g.owner_id <> me.id), '[]'::jsonb));
end $$;

-- « manage » : je gère cette liste (jamais la mienne).
create or replace function public.noel_list(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top,
             'taken', c.gift_id is not null,
             'mine', coalesce(c.member_id = me.id, false),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end),
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res);
end $$;

-- Ajouter, modifier, retirer, remettre : sa liste, celles qu'on gère, ou toutes pour l'administrateur.
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint;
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
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false));
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false),
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts set removed_at = now()
   where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id)) and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_restore(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts set removed_at = null
   where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id)) and removed_at is not null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_trash(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is distinct from me.id and not me.is_admin and not public.noel_manages(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  return jsonb_build_object('gifts', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url) order by g.removed_at desc)
    from public.noel_gifts g where g.owner_id = p_member and g.removed_at is not null), '[]'::jsonb));
end $$;

-- Un compte supprimé ou un profil enfant ne reçoit pas de lien
create or replace function public.noel_admin_invite(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = p_member and pin_hash is null and reset_until is null and removed_at is null)
     or exists (select 1 from public.noel_member_managers where child_id = p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  return jsonb_build_object('ok', true, 'invite', public.noel_invite_new(p_member));
end $$;

-- Qui gère ce compte (liste vide : plus personne). Seul un compte sans code peut être géré ; un gestionnaire n'est pas lui-même géré.
create or replace function public.noel_admin_member_managers(p_token text, p_member bigint, p_managers bigint[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare v bigint[] := array(select distinct x from unnest(coalesce(p_managers, '{}')) x where x is not null);
        m public.noel_members;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  select * into m from public.noel_members where id = p_member and removed_at is null for update;
  if m.id is null or cardinality(v) > 20 then return jsonb_build_object('error', 'invalid'); end if;
  if cardinality(v) > 0 then
    if m.is_admin or m.pin_hash is not null or m.reset_until is not null then return jsonb_build_object('error', 'activated'); end if;
    if m.id = any(v) or exists (select 1 from public.noel_member_managers where manager_id = m.id)
       or (select count(*) from public.noel_members a where a.id = any(v) and a.removed_at is null
             and not exists (select 1 from public.noel_member_managers x where x.child_id = a.id)) <> cardinality(v) then
      return jsonb_build_object('error', 'invalid');
    end if;
    update public.noel_members set invite_hash = null where id = m.id;   -- un lien déjà envoyé ne marche plus
  end if;
  delete from public.noel_member_managers where child_id = m.id and not (manager_id = any(v));
  insert into public.noel_member_managers(child_id, manager_id) select m.id, x from unnest(v) x on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- Nouveau profil enfant : un compte sans code ni lien, avec au moins un gestionnaire. L'identifiant (tiré du prénom) servira
-- seulement si l'enfant reçoit un jour son propre accès.
create or replace function public.noel_admin_child_add(p_token text, p_name text, p_groups bigint[], p_managers bigint[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_name text := trim(coalesce(p_name, '')); v_base text; v_login text; v_id bigint; n int := 1; r jsonb;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if char_length(v_name) not between 1 and 40 or cardinality(coalesce(p_managers, '{}')) = 0 then
    return jsonb_build_object('error', 'invalid');
  end if;
  -- Vérifié avant l'insertion : un compte ne se supprime pas
  if exists (select 1 from unnest(p_managers) x where not exists (select 1 from public.noel_members a where a.id = x and a.removed_at is null
               and not exists (select 1 from public.noel_member_managers y where y.child_id = a.id)))
     or cardinality(p_managers) > 20 then
    return jsonb_build_object('error', 'invalid');
  end if;
  v_base := left(public.noel_login_key(v_name), 26);
  if char_length(v_base) < 2 then v_base := 'enfant'; end if;
  v_login := v_base;
  while exists (select 1 from public.noel_members where login = v_login) loop n := n + 1; v_login := v_base || n; end loop;
  insert into public.noel_members(name, login) values (v_name, v_login) returning id into v_id;
  insert into public.noel_group_members(group_id, member_id) select id, v_id from public.noel_groups where id = any(coalesce(p_groups, '{}'));
  r := public.noel_admin_member_managers(p_token, v_id, p_managers);
  if r ->> 'ok' is null then raise exception 'gestionnaires refusés'; end if;
  return jsonb_build_object('ok', true, 'id', v_id);
exception when unique_violation then
  return jsonb_build_object('error', 'exists');
end $$;

create or replace function public.noel_admin_views(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'hasList', m.has_list, 'seesAll', m.sees_all,
      'sees', coalesce((select jsonb_agg(v.owner_id order by v.owner_id) from public.noel_member_sees v where v.member_id = m.id), '[]'::jsonb),
      'hiddenFrom', coalesce((select jsonb_agg(h.viewer_id order by h.viewer_id) from public.noel_member_hidden h where h.owner_id = m.id), '[]'::jsonb),
      'managers', coalesce((select jsonb_agg(x.manager_id order by x.manager_id) from public.noel_member_managers x where x.child_id = m.id), '[]'::jsonb)))
    from public.noel_members m where m.removed_at is null), '[]'::jsonb));
end $$;

-- p_hidden_from (en dernier, facultatif ; null = inchangé) : la page précédente, qui ne l'envoie pas, continue de marcher.
drop function public.noel_admin_member_view(text,bigint,boolean,boolean,bigint[]);
create or replace function public.noel_admin_member_view(p_token text, p_member bigint, p_has_list boolean, p_sees_all boolean, p_sees bigint[],
                                                         p_hidden_from bigint[] default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_has_list is null or p_sees_all is null or cardinality(coalesce(p_sees, '{}')) > 200 or cardinality(coalesce(p_hidden_from, '{}')) > 200
     or not exists (select 1 from public.noel_members where id = p_member and removed_at is null) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_members set has_list = p_has_list, sees_all = p_sees_all where id = p_member;
  delete from public.noel_member_sees where member_id = p_member and not (owner_id = any(coalesce(p_sees, '{}')));
  insert into public.noel_member_sees(member_id, owner_id)
    select p_member, o.id from public.noel_members o where o.id = any(coalesce(p_sees, '{}')) and o.id <> p_member
    on conflict do nothing;
  if p_hidden_from is not null then
    delete from public.noel_member_hidden where owner_id = p_member and not (viewer_id = any(p_hidden_from));
    insert into public.noel_member_hidden(owner_id, viewer_id)
      select p_member, o.id from public.noel_members o where o.id = any(p_hidden_from) and o.id <> p_member
      on conflict do nothing;
  end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_admin_member_managers(text,bigint,bigint[]), public.noel_admin_child_add(text,text,bigint[],bigint[]),
  public.noel_admin_member_view(text,bigint,boolean,boolean,bigint[],bigint[]) from public;
grant execute on function public.noel_admin_member_managers(text,bigint,bigint[]), public.noel_admin_child_add(text,text,bigint[],bigint[]),
  public.noel_admin_member_view(text,bigint,boolean,boolean,bigint[],bigint[]) to anon, authenticated;

notify pgrst, 'reload schema';
