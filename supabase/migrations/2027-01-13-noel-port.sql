-- Frais de port d'un cadeau (7 décembre 2026, demande de Dorian).
-- À appliquer après 2027-01-12-noel-photos-fond, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. noel_gifts.ship_cost : frais de port en euros, facultatif (null = pas indiqué, 0 = livraison gratuite). Journalisé avec le cadeau.
-- 2. noel_gift_port(p_token, p_id, p_port) : même droit que modifier le cadeau (la personne, qui gère sa liste, l'administrateur).
--    Ne compte pas comme une modification (changed_at), comme le prix. Même réponse pour un cadeau libre ou pris (règle 1).
-- 3. noel_ports(p_token) : {"ports": {id du cadeau: frais}} pour les cadeaux des listes que je vois et ceux que j'offre.
--    Rien d'autre que le montant : aucune donnée de réservation.
-- 4. Port payé par celui qui offre (dans « J'offre », à côté du prix payé) : colonne paid_port sur noel_claims, noel_multi_claims et
--    noel_shares (l'acheteur). noel_paid_port(p_token, p_gift, p_port) : mêmes droits que noel_paid. noel_ports renvoie aussi `paid` :
--    MES montants seulement (règle 1 : jamais ceux des autres, jamais au propriétaire).
-- noel_gift_save, noel_list et noel_home ne changent pas.

alter table public.noel_gifts add column if not exists ship_cost numeric(6,2) check (ship_cost >= 0 and ship_cost < 1000);

alter table public.noel_claims       add column if not exists paid_port numeric(6,2) check (paid_port >= 0 and paid_port < 1000);
alter table public.noel_multi_claims add column if not exists paid_port numeric(6,2) check (paid_port >= 0 and paid_port < 1000);
alter table public.noel_shares       add column if not exists paid_port numeric(6,2) check (paid_port >= 0 and paid_port < 1000);

create or replace function public.noel_paid_port(p_token text, p_gift bigint, p_port numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_port is not null and not (p_port >= 0 and round(p_port, 2) < 1000) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_claims set paid_port = round(p_port, 2) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_multi_claims mc set paid_port = round(p_port, 2) where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  end if;
  if not found then
    update public.noel_shares set paid_port = round(p_port, 2) where gift_id = p_gift and member_id = me.id and buyer;
    if not found then return jsonb_build_object('error', 'denied'); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_port(p_token text, p_id bigint, p_port numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_port is not null and not (p_port >= 0 and round(p_port, 2) < 1000) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_gifts set ship_cost = round(p_port, 2)
   where id = p_id and removed_at is null and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id));
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_ports(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('ports', coalesce((
    select jsonb_object_agg(g.id, g.ship_cost) from public.noel_gifts g
     where g.ship_cost is not null and (public.noel_sees(me.id, g.owner_id) or public.noel_i_offer(me.id, g.id))), '{}'::jsonb),
   'paid', coalesce((
    select jsonb_object_agg(x.gift_id, x.paid_port) from (
      select c.gift_id, c.paid_port from public.noel_claims c where c.member_id = me.id
      union all select s.gift_id, s.paid_port from public.noel_shares s where s.member_id = me.id and s.buyer
      union all select mc.gift_id, mc.paid_port from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
     where x.paid_port is not null), '{}'::jsonb));
end $$;

revoke all on function public.noel_gift_port(text, bigint, numeric), public.noel_paid_port(text, bigint, numeric), public.noel_ports(text) from public;
grant execute on function public.noel_gift_port(text, bigint, numeric), public.noel_paid_port(text, bigint, numeric), public.noel_ports(text) to anon, authenticated;

notify pgrst, 'reload schema';
