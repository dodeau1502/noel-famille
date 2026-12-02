-- Réactions sur la déco d'une liste (2 décembre 2026, demande de Dorian) : un seul bouton « 💚 Bravo pour la déco », sans texte libre.
-- Jamais lié aux cadeaux ni aux réservations (règle 1) : la réaction porte sur la LISTE (son style), pas sur un cadeau.
-- Limite acceptée : une réaction montre au propriétaire que la personne a ouvert sa liste.
-- 1. Table noel_style_likes (fermée : RLS, aucune policy, revoke) : une ligne par personne et par liste, jamais effacée ;
--    retirer sa réaction = liked_at null. Journalisée (noel_log) et protégée contre delete / truncate (noel_no_delete).
-- 2. noel_style_like(p_token, p_member, p_on) : quelqu'un qui VOIT la liste (noel_sees), ni le propriétaire ni qui la gère,
--    seulement si la liste est décorée (style non vide).
-- 3. noel_style_likes(p_token, p_member) : propriétaire et gestionnaires → prénoms ; les autres → leur propre réaction et le nombre.
--    Les comptes supprimés ne comptent pas.
-- Mise en ligne : migration AVANT la page.

create table public.noel_style_likes (
  owner_id bigint not null references public.noel_members(id),
  member_id bigint not null references public.noel_members(id),
  liked_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (owner_id, member_id),
  check (owner_id <> member_id)
);
alter table public.noel_style_likes enable row level security;
revoke all on public.noel_style_likes from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_style_likes for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_style_likes for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_style_likes for each statement execute function public.noel_no_delete();

create or replace function public.noel_style_like(p_token text, p_member bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); st jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or p_member = me.id or public.noel_manages(me.id, p_member) or not public.noel_sees(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  select style into st from public.noel_members where id = p_member and removed_at is null;
  if st is null or st = '{}'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_style_likes as l (owner_id, member_id, liked_at) values (p_member, me.id, case when p_on then now() end)
  on conflict (owner_id, member_id) do update
    set liked_at = case when p_on then coalesce(l.liked_at, now()) end
    where l.liked_at is distinct from case when p_on then coalesce(l.liked_at, now()) end;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_style_likes(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not public.noel_sees(me.id, p_member) then return jsonb_build_object('error', 'denied'); end if;
  select count(*) into n from public.noel_style_likes l join public.noel_members m on m.id = l.member_id
   where l.owner_id = p_member and l.liked_at is not null and m.removed_at is null;
  if p_member = me.id or public.noel_manages(me.id, p_member) then
    return jsonb_build_object('count', n, 'names', coalesce((select jsonb_agg(m.name order by l.liked_at)
      from public.noel_style_likes l join public.noel_members m on m.id = l.member_id
     where l.owner_id = p_member and l.liked_at is not null and m.removed_at is null), '[]'::jsonb));
  end if;
  return jsonb_build_object('count', n, 'mine', exists (select 1 from public.noel_style_likes l
    where l.owner_id = p_member and l.member_id = me.id and l.liked_at is not null));
end $$;

revoke all on function public.noel_style_like(text,bigint,boolean), public.noel_style_likes(text,bigint) from public;
grant execute on function public.noel_style_like(text,bigint,boolean), public.noel_style_likes(text,bigint) to anon, authenticated;

notify pgrst, 'reload schema';
