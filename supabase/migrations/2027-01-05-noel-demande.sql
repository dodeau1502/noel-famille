-- « Demander plus d'idées » (6 décembre 2026, demande de Dorian ; choix de Dorian : demande ANONYME).
-- Sur la liste d'un autre, un bouton « 🙏 Demander plus d'idées à Léa » ; Léa voit « 2 personnes de la famille aimeraient plus d'idées sur ta liste »,
-- jamais qui. Règle 1 : le bouton est TOUJOURS proposé (même si rien n'est pris, même sur une liste vide), pour qu'une demande ne dise pas
-- « tes cadeaux sont pris » ; le propriétaire ne reçoit qu'un nombre, sans nom ni date.
-- 1. Table noel_idea_asks (fermée : RLS, aucune policy, revoke) : une ligne par liste et par personne qui demande, jamais effacée ;
--    annuler = asked_at null. Pas une donnée de liste (comme noel_presence) : non journalisée.
--    Table noel_idea_ask_seen : « C'est noté » du propriétaire (ou de qui gère la liste), une ligne par liste.
-- 2. Une demande est « en cours » si elle a moins de 30 jours et qu'aucune idée n'a été ajoutée à la liste depuis : ajouter une idée y répond.
-- 3. noel_ask_ideas(p_token, p_member, p_on) : demander (ou annuler) sur une liste que je vois, qui n'est ni la mienne ni une que je gère,
--    d'une personne qui a une liste. Redemander une demande en cours ne change pas sa date.
-- 4. noel_idea_asks(p_token) : lists = [{id, n}] pour ma liste et celles que je gère (demandes en cours après le dernier « C'est noté ») ;
--    asked = listes où j'ai une demande en cours (pour afficher « Demande envoyée »).
-- 5. noel_idea_asks_seen(p_token, p_member) : « C'est noté » (ma liste ou une liste que je gère).
-- Mise en ligne : migration AVANT la page.

create table public.noel_idea_asks (
  owner_id bigint not null references public.noel_members(id),
  member_id bigint not null references public.noel_members(id),
  asked_at timestamptz,
  primary key (owner_id, member_id)
);
alter table public.noel_idea_asks enable row level security;
revoke all on public.noel_idea_asks from public, anon, authenticated;

create table public.noel_idea_ask_seen (
  owner_id bigint primary key references public.noel_members(id),
  seen_at timestamptz not null default now()
);
alter table public.noel_idea_ask_seen enable row level security;
revoke all on public.noel_idea_ask_seen from public, anon, authenticated;

-- Demande en cours : moins de 30 jours, et aucune idée ajoutée sur la liste depuis
create or replace function public.noel_ask_open(p_owner bigint, p_at timestamptz)
returns boolean language sql stable security definer set search_path = public as $$
  select p_at is not null and p_at > now() - interval '30 days'
     and not exists (select 1 from public.noel_gifts g where g.owner_id = p_owner and g.removed_at is null and g.created_at > p_at)
$$;

create or replace function public.noel_ask_ideas(p_token text, p_member bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; cur timestamptz;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member and removed_at is null;
  if who.id is null or who.id = me.id or not who.has_list or public.noel_manages(me.id, who.id) or not public.noel_sees(me.id, who.id) then
    return jsonb_build_object('error', 'denied');
  end if;
  select asked_at into cur from public.noel_idea_asks where owner_id = who.id and member_id = me.id;
  if coalesce(p_on, false) and public.noel_ask_open(who.id, cur) then return jsonb_build_object('ok', true); end if;
  insert into public.noel_idea_asks as a (owner_id, member_id, asked_at) values (who.id, me.id, case when p_on then now() end)
  on conflict (owner_id, member_id) do update set asked_at = excluded.asked_at;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_idea_asks(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'lists', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.owner_id, 'n', x.n) order by x.owner_id <> me.id, x.owner_id)
        from (select a.owner_id, count(*) as n
                from public.noel_idea_asks a
                join public.noel_members o on o.id = a.owner_id and o.removed_at is null and o.has_list
                join public.noel_members m on m.id = a.member_id and m.removed_at is null
                left join public.noel_idea_ask_seen s on s.owner_id = a.owner_id
               where (a.owner_id = me.id or public.noel_manages(me.id, a.owner_id))
                 and public.noel_ask_open(a.owner_id, a.asked_at) and a.asked_at > coalesce(s.seen_at, '-infinity')
               group by a.owner_id) x), '[]'::jsonb),
    'asked', coalesce((
      select jsonb_agg(a.owner_id order by a.owner_id) from public.noel_idea_asks a
       where a.member_id = me.id and public.noel_ask_open(a.owner_id, a.asked_at)), '[]'::jsonb));
end $$;

create or replace function public.noel_idea_asks_seen(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not (p_member = me.id or public.noel_manages(me.id, p_member)) then return jsonb_build_object('error', 'denied'); end if;
  insert into public.noel_idea_ask_seen as s (owner_id, seen_at) values (p_member, now())
  on conflict (owner_id) do update set seen_at = excluded.seen_at;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_ask_open(bigint, timestamptz), public.noel_ask_ideas(text, bigint, boolean),
  public.noel_idea_asks(text), public.noel_idea_asks_seen(text, bigint) from public;
grant execute on function public.noel_ask_ideas(text, bigint, boolean), public.noel_idea_asks(text), public.noel_idea_asks_seen(text, bigint)
  to anon, authenticated;

notify pgrst, 'reload schema';
