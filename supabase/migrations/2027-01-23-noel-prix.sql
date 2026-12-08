-- « Le prix a changé ? » (8 décembre 2026, demande de Dorian ; choix de Dorian : le PROPRIÉTAIRE valide, suggestion ANONYME).
-- À appliquer après 2027-01-22-noel-colis, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- Sur la liste d'un autre (ou dans « J'offre »), chacun peut indiquer le nouveau prix d'un cadeau. La personne (ou qui gère sa liste) voit
-- « Prix à vérifier : 45 € → 39 € » et choisit « Mettre à jour » ou « Non ». Jamais qui l'a indiqué.
-- Règle 1 : possible sur TOUS les cadeaux d'une liste qu'on voit (libres, pris, offerts par soi), même réponse dans tous les cas ;
-- le propriétaire ne reçoit que le cadeau, l'ancien et le nouveau prix, et le nombre de suggestions. Limite acceptée : une suggestion montre
-- que quelqu'un s'est intéressé à CE cadeau.
-- 1. Table noel_price_tips (fermée) : une ligne par cadeau et par personne, jamais effacée ; retirer = price null. Pas une donnée de liste
--    (comme noel_idea_asks) : non journalisée. Le changement de prix accepté, lui, passe par noel_gifts (journalisé par son déclencheur).
--    Table noel_price_tip_seen : réponse du propriétaire (une ligne par cadeau, date de la dernière réponse).
-- 2. Suggestion « en cours » : faite après la dernière réponse, sur un cadeau ni retiré ni reçu, d'un autre prix que le prix actuel, et de
--    moins de 60 jours.
-- 3. noel_price_tip(p_token, p_gift, p_price) : sur une liste que je vois (noel_sees), ni la mienne ni une que je gère ; prix de 0,01 à 99 999,99 ;
--    null = retirer ma suggestion. 20 par heure.
-- 4. noel_price_tips(p_token) : `lists` = [{gift, owner, title, image, old, price, n, at}] pour ma liste et celles que je gère (prix proposé = le plus
--    récent) ; `mine` = {cadeau: prix} de mes suggestions en cours (pour « Envoyé »).
-- 5. noel_price_tip_answer(p_token, p_gift, p_price) : p_price = le prix à poser (celui qui était proposé), null = « Non ». Ne compte pas comme une
--    modification (changed_at), comme un prix changé dans le formulaire.
-- 6. noel_usage_deny refuse aussi price_tip / ptip (copie de 2027-01-22-noel-colis) : l'usage ne doit pas dire qui a suggéré.

create table public.noel_price_tips (
  gift_id bigint not null references public.noel_gifts(id),
  member_id bigint not null references public.noel_members(id),
  price numeric(8,2) check (price > 0 and price < 100000),
  tipped_at timestamptz not null default now(),
  primary key (gift_id, member_id)
);
alter table public.noel_price_tips enable row level security;
revoke all on public.noel_price_tips from public, anon, authenticated;

create table public.noel_price_tip_seen (
  gift_id bigint primary key references public.noel_gifts(id),
  seen_at timestamptz not null default now()
);
alter table public.noel_price_tip_seen enable row level security;
revoke all on public.noel_price_tip_seen from public, anon, authenticated;

create or replace function public.noel_price_tip(p_token text, p_gift bigint, p_price numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; o public.noel_members;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_price is not null and not (p_price > 0 and round(p_price, 2) < 100000) then return jsonb_build_object('error', 'invalid'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null;
  select * into o from public.noel_members where id = g.owner_id and removed_at is null;
  if g.id is null or o.id is null or o.id = me.id or not o.has_list or public.noel_manages(me.id, o.id) or not public.noel_sees(me.id, o.id)
     or public.noel_received(g.id) is not null then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_price is not null and (select count(*) from public.noel_price_tips where member_id = me.id and tipped_at > now() - interval '1 hour') >= 20 then
    return jsonb_build_object('error', 'throttled');
  end if;
  insert into public.noel_price_tips as t (gift_id, member_id, price, tipped_at) values (g.id, me.id, round(p_price, 2), now())
  on conflict (gift_id, member_id) do update set price = excluded.price, tipped_at = excluded.tipped_at;
  return jsonb_build_object('ok', true);
end $$;

-- Suggestions en cours d'un cadeau (pour le propriétaire et la personne qui l'a faite)
create or replace function public.noel_price_tip_open(p_gift bigint, p_price numeric, p_at timestamptz)
returns boolean language sql stable security definer set search_path = public as $$
  select p_price is not null and p_at > now() - interval '60 days'
     and p_at > coalesce((select s.seen_at from public.noel_price_tip_seen s where s.gift_id = p_gift), '-infinity')
     and exists (select 1 from public.noel_gifts g where g.id = p_gift and g.removed_at is null and g.price is distinct from p_price)
     and public.noel_received(p_gift) is null
$$;

create or replace function public.noel_price_tips(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'lists', coalesce((
      select jsonb_agg(jsonb_build_object('gift', x.gift_id, 'owner', x.owner_id, 'title', x.title, 'image', x.image_url, 'old', x.old,
                                          'price', x.price, 'n', x.n, 'at', x.at) order by x.owner_id <> me.id, x.at desc)
        from (select distinct on (t.gift_id) t.gift_id, g.owner_id, g.title, g.image_url, g.price as old, t.price, t.tipped_at as at,
                     count(*) over (partition by t.gift_id) as n
                from public.noel_price_tips t
                join public.noel_gifts g on g.id = t.gift_id
                join public.noel_members o on o.id = g.owner_id and o.removed_at is null and o.has_list
                join public.noel_members m on m.id = t.member_id and m.removed_at is null
               where (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id))
                 and public.noel_price_tip_open(t.gift_id, t.price, t.tipped_at)
               order by t.gift_id, t.tipped_at desc) x), '[]'::jsonb),
    'mine', coalesce((
      select jsonb_object_agg(t.gift_id, t.price) from public.noel_price_tips t
       where t.member_id = me.id and public.noel_price_tip_open(t.gift_id, t.price, t.tipped_at)), '{}'::jsonb));
end $$;

create or replace function public.noel_price_tip_answer(p_token text, p_gift bigint, p_price numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null;
  if g.id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id)) then return jsonb_build_object('error', 'denied'); end if;
  if p_price is not null then
    if not (p_price > 0 and round(p_price, 2) < 100000) then return jsonb_build_object('error', 'invalid'); end if;
    update public.noel_gifts set price = round(p_price, 2) where id = g.id;
  end if;
  insert into public.noel_price_tip_seen as s (gift_id, seen_at) values (g.id, now())
  on conflict (gift_id) do update set seen_at = excluded.seen_at;
  return jsonb_build_object('ok', true);
end $$;

-- Usage du site : rien des suggestions de prix (copie de 2027-01-22-noel-colis + price_tip, ptip)
create or replace function public.noel_usage_deny(p_name text)
returns boolean language sql immutable set search_path = public as $$
  select coalesce(p_name, '') ~ '(take|release|share|settle|paid|buyer|bought|ostate|offer|track|trk|thx|thank|multi|part|undo|port|claim|merci|recu|received|parcel|colis|mail|price_tip|ptip)'
$$;

revoke all on function public.noel_price_tip(text, bigint, numeric), public.noel_price_tip_open(bigint, numeric, timestamptz),
  public.noel_price_tips(text), public.noel_price_tip_answer(text, bigint, numeric), public.noel_usage_deny(text) from public, anon, authenticated;
grant execute on function public.noel_price_tip(text, bigint, numeric), public.noel_price_tips(text), public.noel_price_tip_answer(text, bigint, numeric)
  to anon, authenticated;

notify pgrst, 'reload schema';
