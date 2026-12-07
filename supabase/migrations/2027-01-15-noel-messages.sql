-- Messages aux bêta-testeurs (7 décembre 2026, demande de Dorian) : l'administrateur écrit un message libre dans le sanctuaire du créateur,
-- les bêta-testeurs le voient dans une fenêtre à l'ouverture du site.
-- 1. Table noel_messages (fermée : RLS, aucune policy, revoke ; jamais effacée : retirer = removed_at). Pas une donnée de liste : pas de journal.
--    Texte de 1 à 500 caractères, retours à la ligne permis.
-- 2. noel_message_send(p_token, p_body) et noel_message_remove(p_token, p_id) : administrateur seulement.
-- 3. noel_messages(p_token) : les messages non retirés, du plus ancien au plus récent (20 derniers), pour un bêta-testeur ; liste vide pour les autres.
--    L'administrateur reçoit en plus les prénoms des bêta-testeurs (`testers`).
-- « Déjà lu » est retenu sur l'appareil (la page), pas dans la base.
-- Mise en ligne : migration AVANT la page.

create table public.noel_messages (
  id bigserial primary key,
  author_id bigint not null references public.noel_members(id),
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now(),
  removed_at timestamptz
);
alter table public.noel_messages enable row level security;
revoke all on public.noel_messages from public, anon, authenticated;
revoke all on sequence public.noel_messages_id_seq from public, anon, authenticated;
create trigger noel_keep_row before delete on public.noel_messages for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_messages for each statement execute function public.noel_no_delete();

create or replace function public.noel_message_send(p_token text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); t text; v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  t := btrim(replace(coalesce(p_body, ''), chr(13), ''), E' \n\t');
  -- aucun caractère de contrôle, sauf le retour à la ligne
  if t = '' or char_length(t) > 500 or replace(t, chr(10), '') ~ '[[:cntrl:]]' then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_messages(author_id, body) values (me.id, t) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.noel_message_remove(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_messages set removed_at = coalesce(removed_at, now()) where id = p_id;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_messages(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_admin boolean; r jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_admin := public.noel_is_admin(p_token);
  r := jsonb_build_object('list', case when me.beta or v_admin then coalesce((
    select jsonb_agg(jsonb_build_object('id', z.id, 'body', z.body, 'at', z.created_at, 'by', z.name) order by z.id) from (
      select m.id, m.body, m.created_at, a.name from public.noel_messages m
        join public.noel_members a on a.id = m.author_id
       where m.removed_at is null order by m.id desc limit 20) z), '[]'::jsonb) else '[]'::jsonb end);
  if v_admin then
    r := r || jsonb_build_object('testers', coalesce((select jsonb_agg(m.name order by m.name) from public.noel_members m
      where m.beta and m.removed_at is null and m.id <> me.id), '[]'::jsonb));
  end if;
  return r;
end $$;

revoke all on function public.noel_message_send(text, text), public.noel_message_remove(text, bigint), public.noel_messages(text) from public;
grant execute on function public.noel_message_send(text, text), public.noel_message_remove(text, bigint), public.noel_messages(text) to anon, authenticated;

notify pgrst, 'reload schema';
