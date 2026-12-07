-- Liste privée (7 décembre 2026, demande de Dorian) : un endroit à soi pour garder envies, idées et produits, que la famille ne voit pas,
-- puis les passer sur sa vraie liste.
-- À appliquer après 2027-01-15-noel-messages, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. Table noel_private_ideas À PART de noel_gifts (choix : aucun écran, compteur ni notification existant ne peut la montrer).
--    Fermée (RLS, aucune policy, revoke), journalisée, jamais effacée : retirer = removed_at, passée sur la liste = moved_at.
-- 2. Accès : la personne, ou qui gère sa liste (profil enfant). PAS l'administrateur : « privée » veut dire privée.
-- 3. noel_private(token, member) : idées et corbeille. noel_private_save(token, member, id, data) : ajouter (id null) ou modifier.
--    noel_private_remove(token, id, removed) : retirer / remettre. noel_private_move(token, id) : crée le cadeau avec noel_gift_save
--    (mêmes contrôles, même plafond de 100) et marque l'idée ; en une transaction, une seule fois.
-- Aucune donnée de réservation : le cadeau créé est neuf (règle 1).

create table public.noel_private_ideas (
  id bigserial primary key,
  owner_id bigint not null references public.noel_members(id),
  title text not null check (char_length(title) between 1 and 120),
  url text check (url ~* '^https?://' and char_length(url) <= 2000),
  image_url text check (image_url ~ '^https://' and char_length(image_url) <= 2000),
  price numeric check (price > 0 and price < 100000),
  ship_cost numeric(6,2) check (ship_cost >= 0 and ship_cost < 1000),
  size text check (char_length(size) <= 80),
  color text check (char_length(color) <= 80),
  note text check (char_length(note) <= 500),
  store text check (char_length(store) <= 80),
  top boolean not null default false,
  multi boolean not null default false,
  used boolean not null default false,
  ship_min smallint check (ship_min between 0 and 60),
  ship_max smallint check (ship_max between 0 and 60),
  created_at timestamptz not null default now(),
  removed_at timestamptz,
  moved_at timestamptz,
  gift_id bigint references public.noel_gifts(id)
);
create index noel_private_ideas_owner on public.noel_private_ideas (owner_id);
alter table public.noel_private_ideas enable row level security;
revoke all on public.noel_private_ideas from public, anon, authenticated;
revoke all on sequence public.noel_private_ideas_id_seq from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_private_ideas for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_private_ideas for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_private_ideas for each statement execute function public.noel_no_delete();

create or replace function public.noel_private_ok(p_me bigint, p_owner bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select p_me = p_owner or public.noel_manages(p_me, p_owner)
$$;

create or replace function public.noel_private(p_token text, p_member bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_owner := coalesce(p_member, me.id);
  if not public.noel_private_ok(me.id, v_owner) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'ideas', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'title', p.title, 'url', p.url, 'image', p.image_url, 'price', p.price,
        'port', p.ship_cost, 'size', p.size, 'color', p.color, 'note', p.note, 'store', p.store, 'top', p.top, 'multi', p.multi, 'used', p.used)
        order by p.id desc) from public.noel_private_ideas p where p.owner_id = v_owner and p.removed_at is null and p.moved_at is null), '[]'::jsonb),
    'trash', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'title', p.title, 'image', p.image_url) order by p.removed_at desc)
        from public.noel_private_ideas p where p.owner_id = v_owner and p.removed_at is not null and p.moved_at is null), '[]'::jsonb));
end $$;

create or replace function public.noel_private_save(p_token text, p_member bigint, p_id bigint, p_data jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner bigint; v_id bigint; r public.noel_private_ideas;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_id is null then v_owner := coalesce(p_member, me.id);
  else
    select owner_id into v_owner from public.noel_private_ideas where id = p_id and removed_at is null and moved_at is null;
  end if;
  if v_owner is null or not public.noel_private_ok(me.id, v_owner) then return jsonb_build_object('error', 'denied'); end if;
  begin
    r.title := trim(coalesce(p_data->>'title', ''));
    r.url := nullif(trim(coalesce(p_data->>'url', '')), '');
    r.image_url := nullif(trim(coalesce(p_data->>'image', '')), '');
    r.price := (p_data->>'price')::numeric;
    r.ship_cost := (p_data->>'port')::numeric;
    r.size := nullif(trim(coalesce(p_data->>'size', '')), '');
    r.color := nullif(trim(coalesce(p_data->>'color', '')), '');
    r.note := nullif(trim(coalesce(p_data->>'note', '')), '');
    r.store := nullif(left(trim(coalesce(p_data->>'store', '')), 80), '');
    r.top := coalesce((p_data->>'top')::boolean, false);
    r.multi := coalesce((p_data->>'multi')::boolean, false);
    r.used := coalesce((p_data->>'used')::boolean, false);
    r.ship_min := (p_data->>'ship_min')::smallint;
    r.ship_max := (p_data->>'ship_max')::smallint;
    if (r.ship_min is null) <> (r.ship_max is null) or r.ship_min > r.ship_max then return jsonb_build_object('error', 'invalid'); end if;
    if p_id is null then
      if (select count(*) from public.noel_private_ideas p where p.owner_id = v_owner and p.removed_at is null and p.moved_at is null) >= 200 then
        return jsonb_build_object('error', 'full');
      end if;
      insert into public.noel_private_ideas(owner_id, title, url, image_url, price, ship_cost, size, color, note, store, top, multi, used, ship_min, ship_max)
      values (v_owner, r.title, r.url, r.image_url, r.price, r.ship_cost, r.size, r.color, r.note, r.store, r.top, r.multi, r.used, r.ship_min, r.ship_max)
      returning id into v_id;
    else
      -- Délai de livraison : gardé tant que le lien ne change pas
      update public.noel_private_ideas set title = r.title, url = r.url, image_url = r.image_url, price = r.price, ship_cost = r.ship_cost,
        size = r.size, color = r.color, note = r.note, store = r.store, top = r.top, multi = r.multi, used = r.used,
        ship_min = case when r.ship_min is not null then r.ship_min when r.url is distinct from url then null else ship_min end,
        ship_max = case when r.ship_max is not null then r.ship_max when r.url is distinct from url then null else ship_max end
       where id = p_id returning id into v_id;
    end if;
  exception when check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range then
    return jsonb_build_object('error', 'invalid');
  end;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.noel_private_remove(p_token text, p_id bigint, p_removed boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_private_ideas set removed_at = case when p_removed then now() end
   where id = p_id and moved_at is null and public.noel_private_ok(me.id, owner_id);
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_private_move(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); p public.noel_private_ideas; r jsonb; v_gift bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into p from public.noel_private_ideas where id = p_id for update;
  if p.id is null or not public.noel_private_ok(me.id, p.owner_id) or p.removed_at is not null then return jsonb_build_object('error', 'denied'); end if;
  -- Touché deux fois : la même réponse, un seul cadeau
  if p.moved_at is not null then return jsonb_build_object('ok', true, 'id', p.gift_id); end if;
  r := public.noel_gift_save(p_token => p_token, p_id => null, p_title => p.title, p_url => p.url, p_size => p.size, p_color => p.color,
    p_note => p.note, p_image => p.image_url, p_price => p.price, p_store => p.store, p_top => p.top, p_owner => p.owner_id,
    p_multi => p.multi, p_used => p.used, p_ship_min => p.ship_min, p_ship_max => p.ship_max);
  if r ? 'error' then return r; end if;
  v_gift := (r->>'id')::bigint;
  if p.ship_cost is not null then update public.noel_gifts set ship_cost = p.ship_cost where id = v_gift; end if;
  update public.noel_private_ideas set moved_at = now(), gift_id = v_gift where id = p.id;
  return jsonb_build_object('ok', true, 'id', v_gift);
end $$;

revoke all on function public.noel_private_ok(bigint, bigint) from public, anon, authenticated;
revoke all on function public.noel_private(text, bigint), public.noel_private_save(text, bigint, bigint, jsonb),
  public.noel_private_remove(text, bigint, boolean), public.noel_private_move(text, bigint) from public;
grant execute on function public.noel_private(text, bigint), public.noel_private_save(text, bigint, bigint, jsonb),
  public.noel_private_remove(text, bigint, boolean), public.noel_private_move(text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
