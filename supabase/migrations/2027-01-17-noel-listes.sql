-- Plusieurs listes par personne (7 décembre 2026, demande de Dorian) : Anniversaire, Noël, Mariage… en plus de la liste principale.
-- À appliquer après 2027-01-16-noel-privee, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données : toutes les idées restent sur la liste principale (list_id null).
-- 1. Table noel_wishlists (fermée, journalisée, jamais effacée : retirer = removed_at ; ses idées reviennent alors sur la principale).
-- 2. noel_gifts.list_id : la liste où l'idée est rangée. Ranger n'est pas une modification (changed_at).
-- 3. noel_wishlists(token) : les listes des personnes que je vois, avec leur nombre d'idées, et {cadeau: liste}. Aucune donnée de réservation.
--    noel_wishlist_save / noel_wishlist_remove : la personne ou qui gère sa liste. noel_gift_wishlist : mêmes droits que modifier le cadeau,
--    même réponse pour un cadeau libre ou pris (règle 1).
-- noel_gift_save, noel_list et noel_home ne changent pas : qui n'a pas la nouveauté voit tout sur une seule liste, comme avant.

create table public.noel_wishlists (
  id bigserial primary key,
  owner_id bigint not null references public.noel_members(id),
  kind text not null check (kind in ('anniv', 'noel', 'mariage', 'naissance', 'cremaillere', 'diplome', 'autre')),
  title text not null check (char_length(title) between 1 and 30),
  event_on date check (event_on between date '2000-01-01' and date '2100-12-31'),
  created_at timestamptz not null default now(),
  removed_at timestamptz
);
create index noel_wishlists_owner on public.noel_wishlists (owner_id);
alter table public.noel_wishlists enable row level security;
revoke all on public.noel_wishlists from public, anon, authenticated;
revoke all on sequence public.noel_wishlists_id_seq from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_wishlists for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_wishlists for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_wishlists for each statement execute function public.noel_no_delete();

alter table public.noel_gifts add column list_id bigint references public.noel_wishlists(id);

create or replace function public.noel_wishlists(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'lists', coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'owner', w.owner_id, 'kind', w.kind, 'title', w.title, 'date', w.event_on,
        'n', (select count(*) from public.noel_gifts g where g.list_id = w.id and g.removed_at is null and public.noel_received(g.id) is null)) order by w.id)
        from public.noel_wishlists w where w.removed_at is null and public.noel_sees(me.id, w.owner_id)), '[]'::jsonb),
    'gifts', coalesce((select jsonb_object_agg(g.id, g.list_id) from public.noel_gifts g join public.noel_wishlists w on w.id = g.list_id
        where w.removed_at is null and g.removed_at is null and public.noel_sees(me.id, w.owner_id)), '{}'::jsonb));
end $$;

create or replace function public.noel_wishlist_save(p_token text, p_member bigint, p_id bigint, p_kind text, p_title text, p_date date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner bigint; v_id bigint; t text := trim(coalesce(p_title, ''));
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_id is null then v_owner := coalesce(p_member, me.id);
  else select owner_id into v_owner from public.noel_wishlists where id = p_id and removed_at is null;
  end if;
  if v_owner is null or not (v_owner = me.id or public.noel_manages(me.id, v_owner)) then return jsonb_build_object('error', 'denied'); end if;
  if p_kind is null or p_kind not in ('anniv', 'noel', 'mariage', 'naissance', 'cremaillere', 'diplome', 'autre')
     or char_length(t) not between 1 and 30 or t ~ '[[:cntrl:]]'
     or (p_date is not null and p_date not between date '2000-01-01' and date '2100-12-31') then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    if (select count(*) from public.noel_wishlists where owner_id = v_owner and removed_at is null) >= 8 then return jsonb_build_object('error', 'full'); end if;
    insert into public.noel_wishlists(owner_id, kind, title, event_on) values (v_owner, p_kind, t, p_date) returning id into v_id;
  else
    update public.noel_wishlists set kind = p_kind, title = t, event_on = p_date where id = p_id returning id into v_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.noel_wishlist_remove(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_wishlists set removed_at = now()
   where id = p_id and removed_at is null and (owner_id = me.id or public.noel_manages(me.id, owner_id));
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_wishlist(p_token text, p_gift bigint, p_list bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select owner_id into v_owner from public.noel_gifts
   where id = p_gift and removed_at is null and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id));
  if v_owner is null then return jsonb_build_object('error', 'denied'); end if;
  if p_list is not null and not exists (select 1 from public.noel_wishlists where id = p_list and owner_id = v_owner and removed_at is null) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_gifts set list_id = p_list where id = p_gift;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_wishlists(text), public.noel_wishlist_save(text, bigint, bigint, text, text, date),
  public.noel_wishlist_remove(text, bigint), public.noel_gift_wishlist(text, bigint, bigint) from public;
grant execute on function public.noel_wishlists(text), public.noel_wishlist_save(text, bigint, bigint, text, text, date),
  public.noel_wishlist_remove(text, bigint), public.noel_gift_wishlist(text, bigint, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
