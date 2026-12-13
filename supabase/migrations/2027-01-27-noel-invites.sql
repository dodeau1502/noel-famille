-- Inviter quelqu'un hors de la famille (10 décembre 2026, demande de Dorian ; refait le 13 décembre : « je ne veux pas avoir à envoyer le lien »).
-- La personne (ou qui gère sa liste) demande : un prénom. L'administrateur VALIDE seulement (« Accepter » / « Refuser »). Une fois validée,
-- c'est la personne qui obtient le lien (usage unique, 7 jours) et l'envoie elle-même, avec l'adresse du site (choix de Dorian : il leur fait confiance).
-- Limite assumée : celui qui a le lien peut s'en servir pour entrer dans le compte invité et voir « Pris par X » sur sa propre liste (règle 1).
-- Un invité est un compte ordinaire mais limité : guest, aucune liste (has_list faux), ne voit que la liste cochée (sees_all faux,
-- noel_member_sees), réunie avec lui dans un groupe « Invités · prénom » (noel_groups.guest_of). noel_sees et les réservations ne changent pas.
-- Un invité n'est jamais « nouveau » (noel_is_new) : écrire son prénom ne permet pas de prendre son compte, seul le lien le peut.
-- Retirer un invité accepté : « Gérer la famille » (suppression de compte ordinaire).
-- À appliquer en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord. Migration AVANT la page.

alter table public.noel_members add column guest boolean not null default false;
alter table public.noel_members add column invite_until timestamptz;
alter table public.noel_groups add column guest_of bigint references public.noel_members(id);

create table public.noel_guest_requests (
  id bigint generated always as identity primary key,
  owner_id bigint not null references public.noel_members(id),
  asked_by bigint not null references public.noel_members(id),
  name text not null check (char_length(name) between 1 and 30),
  guest_id bigint references public.noel_members(id),
  created_at timestamptz not null default now(),
  notified_at timestamptz,
  refused_at timestamptz
);
alter table public.noel_guest_requests enable row level security;
revoke all on public.noel_guest_requests from public, anon, authenticated;

-- État d'une demande : asked (à valider), approved (validée, lien pas encore pris), sent (lien pris), expired (7 jours passés), joined (code choisi), refused, removed
create or replace function public.noel_guest_state(r public.noel_guest_requests)
returns text language sql stable security definer set search_path = public as $$
  select case
    when r.refused_at is not null then 'refused'
    when r.guest_id is null then 'asked'
    else (select case when m.removed_at is not null then 'removed'
                      when m.pin_hash is not null or m.reset_until is not null then 'joined'
                      when m.invite_until is null then 'approved'
                      when m.invite_until > now() then 'sent' else 'expired' end
            from public.noel_members m where m.id = r.guest_id) end
$$;

-- Demander à inviter quelqu'un sur MA liste, ou sur celle d'un enfant que je gère
create or replace function public.noel_guest_ask(p_token text, p_owner bigint, p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_name text := trim(coalesce(p_name, ''));
        v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if me.guest or not ((p_owner = me.id and me.has_list) or public.noel_manages(me.id, p_owner)) then
    return jsonb_build_object('error', 'denied');
  end if;
  if char_length(v_name) not between 1 and 30 or char_length(public.noel_login_key(v_name)) < 1
     then
    return jsonb_build_object('error', 'invalid');
  end if;
  -- Même prénom déjà en attente sur cette liste : on garde la demande
  select r.id into v_id from public.noel_guest_requests r
   where r.owner_id = p_owner and public.noel_login_key(r.name) = public.noel_login_key(v_name)
     and public.noel_guest_state(r) = 'asked';
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id);
  end if;
  if (select count(*) from public.noel_guest_requests r where r.asked_by = me.id and r.created_at > now() - interval '1 day') >= 10
     or (select count(*) from public.noel_guest_requests r where r.owner_id = p_owner
           and public.noel_guest_state(r) in ('asked', 'approved', 'sent', 'joined')) >= 20 then
    return jsonb_build_object('error', 'throttled');
  end if;
  insert into public.noel_guest_requests(owner_id, asked_by, name) values (p_owner, me.id, v_name) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Les invitations d'une liste, pour la personne et qui la gère : numéro de demande, prénom et état (le lien s'obtient par noel_guest_link)
create or replace function public.noel_guests(p_token text, p_owner bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not (p_owner = me.id or public.noel_manages(me.id, p_owner)) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('list', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'state', public.noel_guest_state(r)) order by r.id desc)
    from public.noel_guest_requests r where r.owner_id = p_owner and public.noel_guest_state(r) <> 'removed'), '[]'::jsonb));
end $$;

-- Administrateur : toutes les demandes encore utiles
create or replace function public.noel_guest_requests_all(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('list', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name,
        'owner', o.name, 'ownerId', o.id, 'by', a.name, 'guestId', r.guest_id, 'state', public.noel_guest_state(r)) order by r.id desc)
      from public.noel_guest_requests r
      join public.noel_members o on o.id = r.owner_id
      join public.noel_members a on a.id = r.asked_by
     where o.removed_at is null and public.noel_guest_state(r) in ('asked', 'approved', 'sent', 'expired', 'joined')), '[]'::jsonb));
end $$;

-- Administrateur : valide une demande. Crée le compte invité (sans lien : c'est la personne qui le prendra, noel_guest_link).
create or replace function public.noel_guest_accept(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.noel_guest_requests; o public.noel_members; v_guest bigint; v_group bigint; v_base text; v_login text; v_gname text; i int := 1;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  select * into r from public.noel_guest_requests where id = p_id for update;
  if r.id is null or public.noel_guest_state(r) <> 'asked' then return jsonb_build_object('error', 'denied'); end if;
  select * into o from public.noel_members where id = r.owner_id and removed_at is null and has_list;
  if o.id is null then return jsonb_build_object('error', 'denied'); end if;
  -- Identifiant libre : « sophie », sinon « sophie2 »…
  v_base := left(public.noel_login_key(r.name), 26);
  if char_length(v_base) < 2 then v_base := v_base || 'invite'; end if;
  v_login := v_base;
  while exists (select 1 from public.noel_members where login = v_login) loop i := i + 1; v_login := v_base || i; end loop;
  insert into public.noel_members(name, login, guest, has_list, sees_all) values (r.name, v_login, true, false, false) returning id into v_guest;
  select id into v_group from public.noel_groups where guest_of = o.id limit 1;
  if v_group is null then
    v_gname := left('Invités · ' || o.name, 40);
    if exists (select 1 from public.noel_groups where name = v_gname) then v_gname := left('Invités ' || o.id || ' · ' || o.name, 40); end if;
    insert into public.noel_groups(name, guest_of) values (v_gname, o.id) returning id into v_group;
  end if;
  insert into public.noel_group_members(group_id, member_id) values (v_group, o.id), (v_group, v_guest) on conflict do nothing;
  insert into public.noel_member_sees(member_id, owner_id) values (v_guest, o.id) on conflict do nothing;
  update public.noel_guest_requests set guest_id = v_guest where id = r.id;
  return jsonb_build_object('ok', true);
end $$;

-- La personne (ou qui gère sa liste, ou l'administrateur) prend le lien d'une invitation validée. Rappelée : nouveau lien, l'ancien ne marche plus.
create or replace function public.noel_guest_link(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); r public.noel_guest_requests; v_invite text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into r from public.noel_guest_requests where id = p_id for update;
  if r.id is null or not (r.owner_id = me.id or public.noel_manages(me.id, r.owner_id) or me.is_admin)
     or public.noel_guest_state(r) not in ('approved', 'sent', 'expired') then
    return jsonb_build_object('error', 'denied');
  end if;
  v_invite := public.noel_invite_new(r.guest_id);
  update public.noel_members set invite_until = now() + interval '7 days' where id = r.guest_id;
  return jsonb_build_object('ok', true, 'invite', v_invite, 'name', r.name, 'owner', (select name from public.noel_members where id = r.owner_id));
end $$;

-- Refuser une demande, ou annuler une invitation pas encore acceptée (jamais un invité qui a déjà son code) : l'administrateur, ou la personne
create or replace function public.noel_guest_refuse(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); r public.noel_guest_requests;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into r from public.noel_guest_requests where id = p_id for update;
  if r.id is null or not (me.is_admin or r.owner_id = me.id or public.noel_manages(me.id, r.owner_id))
     or public.noel_guest_state(r) not in ('asked', 'approved', 'sent', 'expired') then return jsonb_build_object('error', 'denied'); end if;
  if r.guest_id is not null then
    update public.noel_members set removed_at = now(), invite_hash = null, invite_until = null where id = r.guest_id;
    delete from public.noel_group_members where member_id = r.guest_id;
  end if;
  update public.noel_guest_requests set refused_at = now() where id = r.id;
  return jsonb_build_object('ok', true);
end $$;

-- Un invité n'ouvre jamais son compte par son prénom : seulement par son lien
create or replace function public.noel_is_new(m public.noel_members)
returns boolean language sql stable security definer set search_path = public as $$
  select m.pin_hash is null and m.reset_until is null and m.removed_at is null and not m.is_admin and not m.guest
     and not exists (select 1 from public.noel_member_managers x where x.child_id = m.id)
$$;

create or replace function public.noel_invite_info(p_invite text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  select * into m from public.noel_members where invite_hash = public.noel_hash(p_invite) and pin_hash is null
     and (not guest or invite_until > now());
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'used'); end if;
  return jsonb_build_object('ok', true, 'name', m.name, 'login', m.login) || case when not m.guest then '{}'::jsonb else
    jsonb_build_object('guest', true,
      'owner', (select o.name from public.noel_member_sees v join public.noel_members o on o.id = v.owner_id where v.member_id = m.id limit 1),
      'ownerId', (select v.owner_id from public.noel_member_sees v where v.member_id = m.id limit 1)) end;
end $$;

create or replace function public.noel_activate(p_invite text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'invalid'); end if;
  select * into m from public.noel_members where invite_hash = public.noel_hash(p_invite) and pin_hash is null
     and (not guest or invite_until > now()) for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'used'); end if;
  update public.noel_members set pin_hash = crypt(p_pin, gen_salt('bf')), invite_hash = null, invite_until = null where id = m.id;
  -- Les vieilles réservations au prénom sont celles de la famille : jamais à un invité qui porte le même prénom (noel_attach_claims seulement hors invités)
  if not m.guest then perform public.noel_attach_claims(m.id, m.name); end if;
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;

-- Notification à l'administrateur : une par nouvelle demande (pas les siennes)
create or replace function public.noel_guest_push()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  with due as (
    update public.noel_guest_requests r set notified_at = now()
     where r.notified_at is null and r.guest_id is null and r.refused_at is null
       and not exists (select 1 from public.noel_members a where a.id = r.asked_by and a.is_admin)
       and exists (select 1 from public.noel_push_subs s join public.noel_members m on m.id = s.member_id where m.is_admin)
    returning r.id, r.owner_id, r.asked_by, r.name)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', '💌 ' || a.name || ' veut inviter ' || d.name,
           'body', 'Sur la liste de ' || o.name || '. Touche pour accepter ou refuser.',
           'url', '/#invites', 'tag', 'invite-' || d.id)), '[]'::jsonb)
    into v
    from due d
    join public.noel_members a on a.id = d.asked_by
    join public.noel_members o on o.id = d.owner_id
    join public.noel_members m on m.is_admin and m.removed_at is null
    join public.noel_push_subs s on s.member_id = m.id;
  return v;
end $$;

create or replace function public.noel_push_due()
returns jsonb language sql security definer set search_path = public as $$
  select jsonb_build_object('items',
    coalesce(public.noel_push_due_on((now() at time zone 'Europe/Paris')::date) -> 'items', '[]'::jsonb) || public.noel_guest_push());
$$;

-- La page doit savoir si je suis un invité, et la gestion qui l'est (copies des versions en cours, avec « guest »)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple, 'beta', me.beta, 'theme', me.theme, 'guest', me.guest,
    'feats', coalesce((select jsonb_agg(f.key order by f.key) from public.noel_features f where f.released_at is not null), '[]'::jsonb),
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'auras', coalesce((select jsonb_object_agg(m.id::text, m.aura) from public.noel_members m
      where m.is_admin and m.aura is not null and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb),
    'creators', coalesce((select jsonb_object_agg(m.id::text, m.name) from public.noel_members m
      where m.is_admin and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb));
end $$;

create or replace function public.noel_admin(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'login', m.login, 'admin', m.is_admin, 'guest', m.guest,
        'active', m.pin_hash is not null,
        'reset', case when m.reset_until is null then null when m.reset_until > now() then 'pending' else 'expired' end,
        'groups', coalesce((select jsonb_agg(x.group_id) from public.noel_group_members x where x.member_id = m.id), '[]'::jsonb)) order by m.name)
      from public.noel_members m where m.removed_at is null), '[]'::jsonb),
    'removed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name)
      from public.noel_members m where m.removed_at is not null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name) order by gr.name) from public.noel_groups gr), '[]'::jsonb),
    'removedGroups', coalesce((select jsonb_agg(jsonb_build_object('entry', j.id, 'name', j.data ->> 'name') order by j.at desc) from public.noel_journal j
      where j.tbl = 'noel_groups' and j.op = 'delete'
        and not exists (select 1 from public.noel_groups g where g.id = (j.data ->> 'id')::bigint or g.name = j.data ->> 'name')
        -- une seule entrée par groupe : la dernière suppression
        and not exists (select 1 from public.noel_journal k where k.tbl = 'noel_groups' and k.op = 'delete' and k.data ->> 'id' = j.data ->> 'id' and k.id > j.id)), '[]'::jsonb));
end $$;

revoke all on function public.noel_guest_state(public.noel_guest_requests), public.noel_guest_push(), public.noel_push_due() from public, anon, authenticated;
grant execute on function public.noel_push_due() to service_role;
revoke all on function public.noel_guest_ask(text,bigint,text), public.noel_guests(text,bigint), public.noel_guest_requests_all(text),
  public.noel_guest_accept(text,bigint), public.noel_guest_link(text,bigint), public.noel_guest_refuse(text,bigint) from public;
grant execute on function public.noel_guest_ask(text,bigint,text), public.noel_guests(text,bigint), public.noel_guest_requests_all(text),
  public.noel_guest_accept(text,bigint), public.noel_guest_link(text,bigint), public.noel_guest_refuse(text,bigint) to anon, authenticated;

notify pgrst, 'reload schema';
