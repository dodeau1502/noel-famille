-- 30 novembre 2026 : « nouvelles idées » depuis la dernière ouverture d'une liste (demande de Dorian), sur tous les appareils.
-- Jamais pour sa propre liste. Ne lit ni les réservations ni les participations (règle 1). Une liste jamais ouverte n'annonce rien.
-- À appliquer AVANT la page, en tant que noel_owner, après un pg_dump -Fc.

create table public.noel_list_seen (
  member_id bigint not null references public.noel_members(id) on delete cascade,   -- celui qui regarde
  owner_id bigint not null references public.noel_members(id) on delete cascade,    -- la liste ouverte
  seen_at timestamptz not null default now(),
  primary key (member_id, owner_id)
);
alter table public.noel_list_seen enable row level security;
revoke all on public.noel_list_seen from anon, authenticated;

-- Accueil : nombre d'idées ajoutées par liste depuis ma dernière ouverture
create or replace function public.noel_news(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('news', coalesce((select jsonb_object_agg(x.owner_id, x.n) from (
      select s.owner_id, count(*) as n from public.noel_list_seen s
        join public.noel_gifts g on g.owner_id = s.owner_id and g.removed_at is null and g.created_at > s.seen_at
       where s.member_id = me.id and s.owner_id <> me.id and public.noel_sees(me.id, s.owner_id)
       group by s.owner_id) x), '{}'::jsonb));
end $$;

-- Ouverture d'une liste : renvoie les idées nouvelles depuis la fois d'avant, puis note la visite
create or replace function public.noel_seen(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_at timestamptz; v_ids jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member = me.id then return jsonb_build_object('ids', '[]'::jsonb); end if;
  if not exists (select 1 from public.noel_members where id = p_member) or not public.noel_sees(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  select seen_at into v_at from public.noel_list_seen where member_id = me.id and owner_id = p_member;
  select coalesce(jsonb_agg(g.id), '[]'::jsonb) into v_ids from public.noel_gifts g
   where g.owner_id = p_member and g.removed_at is null and g.created_at > v_at;
  insert into public.noel_list_seen(member_id, owner_id) values (me.id, p_member)
    on conflict (member_id, owner_id) do update set seen_at = now();
  return jsonb_build_object('ids', v_ids);
end $$;

revoke all on function public.noel_news(text), public.noel_seen(text,bigint) from public;
grant execute on function public.noel_news(text), public.noel_seen(text,bigint) to anon, authenticated;
