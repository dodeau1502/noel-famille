-- Message pour les bêta-testeurs (7 décembre 2026, demande de Dorian) : l'administrateur écrit un mot dans le sanctuaire du créateur,
-- chaque bêta-testeur le voit une fois en fenêtre à son ouverture suivante. Rien à voir avec les listes ni les réservations (règle 1).
-- Table fermée (RLS, aucune policy), jamais effacée : retirer = retired_at. Un seul message actif à la fois.
create table public.noel_beta_msgs (
  id bigint generated always as identity primary key,
  body text not null check (char_length(body) between 1 and 600),
  created_at timestamptz not null default now(),
  retired_at timestamptz
);
create unique index noel_beta_msgs_one on public.noel_beta_msgs ((true)) where retired_at is null;
alter table public.noel_beta_msgs enable row level security;
revoke all on public.noel_beta_msgs from public, anon, authenticated;

-- Publier (texte) ou retirer (texte vide) : administrateur seulement. Un nouveau texte = un nouveau message, vu de nouveau par tous.
create or replace function public.noel_beta_msg_save(p_token text, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare t text := btrim(coalesce(p_text, '')); nid bigint;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if char_length(t) > 600 then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_beta_msgs set retired_at = now() where retired_at is null;
  if t = '' then return jsonb_build_object('ok', true); end if;
  insert into public.noel_beta_msgs(body) values (t) returning id into nid;
  return jsonb_build_object('ok', true, 'id', nid);
end $$;

-- Le message actif : pour les bêta-testeurs et l'administrateur seulement (les autres reçoivent la même réponse que s'il n'y en avait pas)
create or replace function public.noel_beta_msg(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not (me.beta or me.is_admin) then return jsonb_build_object('msg', null); end if;
  return jsonb_build_object('msg', (select jsonb_build_object('id', m.id, 'text', m.body, 'at', m.created_at)
    from public.noel_beta_msgs m where m.retired_at is null));
end $$;

revoke all on function public.noel_beta_msg_save(text,text), public.noel_beta_msg(text) from public;
grant execute on function public.noel_beta_msg_save(text,text), public.noel_beta_msg(text) to anon, authenticated;

notify pgrst, 'reload schema';
