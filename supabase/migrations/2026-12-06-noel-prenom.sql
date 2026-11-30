-- 30 novembre 2026 : première connexion avec le prénom seul (demande de Dorian). On envoie l'adresse du site à tout le monde ;
-- un compte jamais activé choisit son code dès qu'on écrit son identifiant. Limite assumée : jusque-là, quiconque connaît
-- l'adresse et le prénom peut le faire à sa place. Jamais pour l'administrateur, un compte supprimé ou un profil enfant.
-- Les liens « #inv= » déjà envoyés marchent toujours. À appliquer AVANT la page, en tant que noel_owner, après un pg_dump -Fc.

-- Compte qui n'a encore jamais eu de code
create or replace function public.noel_is_new(m public.noel_members)
returns boolean language sql stable security definer set search_path = public as $$
  select m.pin_hash is null and m.reset_until is null and m.removed_at is null and not m.is_admin
     and not exists (select 1 from public.noel_member_managers x where x.child_id = m.id)
$$;
revoke all on function public.noel_is_new(public.noel_members) from public, anon, authenticated;

create or replace function public.noel_login(p_login text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  select * into m from public.noel_members x
   where x.login = public.noel_login_key(p_login) and (x.pin_hash is not null or x.reset_until > now() or public.noel_is_new(x)) for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'denied'); end if;
  -- Première fois, ou réinitialisation lancée par l'administrateur : la page propose de choisir un code
  if m.pin_hash is null then
    return jsonb_build_object('reset', true, 'first', m.reset_until is null, 'name', m.name, 'login', m.login);
  end if;
  if coalesce(p_pin, '') = '' then return jsonb_build_object('error', 'pin'); end if;
  if m.locked_until > now() then return jsonb_build_object('error', 'locked'); end if;
  if m.pin_hash <> crypt(p_pin, m.pin_hash) then
    perform public.noel_wrong_pin(m.id);
    return jsonb_build_object('error', 'denied');
  end if;
  update public.noel_members set fails = 0, locked_until = null where id = m.id;
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;

create or replace function public.noel_reset_choose(p_login text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'invalid'); end if;
  select * into m from public.noel_members x
   where x.login = public.noel_login_key(p_login) and x.pin_hash is null and (x.reset_until > now() or public.noel_is_new(x)) for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set pin_hash = crypt(p_pin, gen_salt('bf')), invite_hash = null, reset_until = null, fails = 0, locked_until = null
   where id = m.id;
  perform public.noel_attach_claims(m.id, m.name);
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;
