-- Brouillon de la liste privée (8 décembre 2026, demande de Dorian) : en haut de la liste privée, une zone de texte libre pour noter des idées
-- en vrac, sans formulaire. Enregistrée toute seule pendant la frappe.
-- À appliquer après 2027-01-20-noel-usage, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. Table noel_private_notes : une ligne par liste (owner_id), fermée (RLS, aucune policy, revoke), journalisée, jamais effacée
--    (un texte vide reste une ligne). 5 000 caractères au plus.
-- 2. Accès : comme les idées privées (noel_private_ok) : la personne, ou qui gère sa liste. PAS l'administrateur.
-- 3. noel_private_note(token, member) : {text, at}. noel_private_note_save(token, member, text) : enregistre (même texte : rien ne change,
--    rien n'est journalisé). 600 enregistrements par heure et par liste (la page envoie au plus un toutes les 1,2 s pendant la frappe).
-- Aucune donnée de réservation (règle 1).

create table public.noel_private_notes (
  owner_id bigint primary key references public.noel_members(id),
  body text not null default '' check (char_length(body) <= 5000),
  updated_at timestamptz not null default now(),
  hour_at timestamptz not null default now(),
  saves int not null default 0
);
alter table public.noel_private_notes enable row level security;
revoke all on public.noel_private_notes from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_private_notes for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_private_notes for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_private_notes for each statement execute function public.noel_no_delete();

create or replace function public.noel_private_note(p_token text, p_member bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner bigint; n public.noel_private_notes;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_owner := coalesce(p_member, me.id);
  if not public.noel_private_ok(me.id, v_owner) then return jsonb_build_object('error', 'denied'); end if;
  select * into n from public.noel_private_notes where owner_id = v_owner;
  return jsonb_build_object('ok', true, 'text', coalesce(n.body, ''), 'at', n.updated_at);
end $$;

create or replace function public.noel_private_note_save(p_token text, p_member bigint, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner bigint; n public.noel_private_notes; v_text text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_owner := coalesce(p_member, me.id);
  if not public.noel_private_ok(me.id, v_owner) then return jsonb_build_object('error', 'denied'); end if;
  v_text := coalesce(p_text, '');
  if char_length(v_text) > 5000 then return jsonb_build_object('error', 'invalid'); end if;
  select * into n from public.noel_private_notes where owner_id = v_owner for update;
  if n.owner_id is null then
    insert into public.noel_private_notes(owner_id, body, saves) values (v_owner, v_text, 1) returning * into n;
    return jsonb_build_object('ok', true, 'at', n.updated_at);
  end if;
  if n.body = v_text then return jsonb_build_object('ok', true, 'at', n.updated_at); end if;
  if n.hour_at > now() - interval '1 hour' and n.saves >= 600 then return jsonb_build_object('error', 'throttled'); end if;
  update public.noel_private_notes set body = v_text, updated_at = now(),
    hour_at = case when hour_at > now() - interval '1 hour' then hour_at else now() end,
    saves = case when hour_at > now() - interval '1 hour' then saves + 1 else 1 end
   where owner_id = v_owner returning * into n;
  return jsonb_build_object('ok', true, 'at', n.updated_at);
end $$;

revoke all on function public.noel_private_note(text, bigint), public.noel_private_note_save(text, bigint, text) from public;
grant execute on function public.noel_private_note(text, bigint), public.noel_private_note_save(text, bigint, text) to anon, authenticated;

notify pgrst, 'reload schema';
