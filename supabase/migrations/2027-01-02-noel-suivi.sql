-- Suivi de colis dans « J'offre » (5 décembre 2026, demande de Dorian : « la version automatique directement »).
-- À appliquer après 2027-01-01-noel-angle, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. Table fermée noel_tracks : une ligne par cadeau et par personne qui l'offre (prise seule, offre « plusieurs fois », ou participation).
--    Le numéro et le lien collés par celui qui offre, et le dernier état lu chez 17TRACK par le serveur (server/track.ts).
--    Journalisée (noel_log : changements de numéro ou de lien, suppressions ; pas les relectures du serveur), jamais vidée. Règle 1 : RIEN n'en sort vers le propriétaire de la liste ni vers ceux qui gèrent sa liste ;
--    seul celui qui a posé le suivi le relit (noel_tracks), et seul lui reçoit les notifications.
-- 2. noel_track_save(token, gift, number, url) : poser, changer ou retirer (les deux vides) son suivi. Seulement sur un cadeau que j'offre.
--    20 changements par jour au plus (le service extérieur compte chaque nouveau numéro).
-- 3. noel_tracks(token) : mes suivis, par cadeau.
-- 4. noel_track_due() / noel_track_result(...) : clé de service SEULEMENT (jamais relayées : server/main.ts). Le serveur demande les
--    numéros à relire (pas livrés, posés il y a moins de 60 jours, pas relus depuis 15 min) et écrit ce qu'il a lu. Quand l'état passe à
--    « en livraison », « livré », « en point relais » ou « problème », noel_track_result renvoie les appareils abonnés de celui qui offre
--    (noel_push_subs) et le message à leur envoyer.

create table public.noel_tracks (
  gift_id bigint not null references public.noel_gifts(id) on delete cascade,
  member_id bigint not null references public.noel_members(id) on delete cascade,
  number text check (number ~ '^[A-Z0-9-]{5,50}$'),
  url text check (url ~* '^https?://[^\s]+$' and char_length(url) <= 1000),
  added_at timestamptz not null default now(),     -- date du numéro actuel (remise à zéro quand il change)
  registered boolean not null default false,       -- déjà annoncé à 17TRACK
  status text check (status in ('NotFound', 'InfoReceived', 'InTransit', 'Expired', 'AvailableForPickup', 'OutForDelivery',
                                'DeliveryFailure', 'Delivered', 'Exception', 'Invalid')),
  event text check (char_length(event) <= 300),     -- dernier événement, tel que le transporteur l'écrit
  place text check (char_length(place) <= 120),
  event_at timestamptz,
  checked_at timestamptz,
  delivered_at timestamptz,
  primary key (gift_id, member_id),
  check (number is not null or url is not null)
);
create index noel_tracks_due on public.noel_tracks (checked_at nulls first) where number is not null and delivered_at is null;
alter table public.noel_tracks enable row level security;
revoke all on public.noel_tracks from public, anon, authenticated;
-- Journal : les changements faits par la personne (numéro, lien) et les suppressions ; pas chaque relecture du serveur (toutes les 15 min)
create trigger noel_journal_trg after update on public.noel_tracks for each row
  when (old.number is distinct from new.number or old.url is distinct from new.url) execute function public.noel_log();
create trigger noel_journal_del after delete on public.noel_tracks for each row execute function public.noel_log();
create trigger noel_keep_all before truncate on public.noel_tracks for each statement execute function public.noel_no_delete();

-- J'offre ce cadeau : prise seule, offre multi encore ouverte, ou participation
create or replace function public.noel_i_offer(p_member bigint, p_gift bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.noel_claims c where c.gift_id = p_gift and c.member_id = p_member)
      or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = p_member and public.noel_multi_open(mc.claimed_at))
      or exists (select 1 from public.noel_shares s where s.gift_id = p_gift and s.member_id = p_member)
$$;
revoke all on function public.noel_i_offer(bigint, bigint) from public, anon, authenticated;

create or replace function public.noel_track_save(p_token text, p_gift bigint, p_number text, p_url text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_tracks;
        n text := nullif(upper(regexp_replace(coalesce(p_number, ''), '\s', '', 'g')), '');
        u text := nullif(trim(coalesce(p_url, '')), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if (n is not null and (n !~ '^[A-Z0-9-]{5,50}$' or n !~ '[0-9]')) or (u is not null and (u !~* '^https?://[^\s]+$' or char_length(u) > 1000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  select * into prev from public.noel_tracks where gift_id = p_gift and member_id = me.id for update;
  if n is null and u is null then
    -- Retirer son suivi : toujours permis (même si on n'offre plus le cadeau) ; la ligne d'avant reste dans le journal
    delete from public.noel_tracks where gift_id = p_gift and member_id = me.id;
    return jsonb_build_object('ok', true);
  end if;
  if not public.noel_i_offer(me.id, p_gift) then return jsonb_build_object('error', 'denied'); end if;
  if n is distinct from prev.number and
     (select count(*) from public.noel_journal j where j.tbl = 'noel_tracks' and j.at > now() - interval '1 day' and (j.data ->> 'member_id')::bigint = me.id)
     + (select count(*) from public.noel_tracks t where t.member_id = me.id and t.added_at > now() - interval '1 day') >= 20 then
    return jsonb_build_object('error', 'throttled');
  end if;
  if prev.gift_id is null then
    insert into public.noel_tracks(gift_id, member_id, number, url) values (p_gift, me.id, n, u);
  elsif n is distinct from prev.number then
    -- Nouveau numéro : on repart de zéro
    update public.noel_tracks set number = n, url = u, added_at = now(), registered = false, status = null, event = null, place = null,
           event_at = null, checked_at = null, delivered_at = null
     where gift_id = p_gift and member_id = me.id;
  elsif u is distinct from prev.url then
    update public.noel_tracks set url = u where gift_id = p_gift and member_id = me.id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_tracks(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('tracks', coalesce((select jsonb_object_agg(t.gift_id, jsonb_strip_nulls(jsonb_build_object(
      'number', t.number, 'url', t.url, 'status', t.status, 'event', t.event, 'place', t.place, 'at', t.event_at,
      'checked', t.checked_at, 'delivered', t.delivered_at, 'added', t.added_at)))
    from public.noel_tracks t where t.member_id = me.id), '{}'::jsonb));
end $$;

-- Numéros à relire : pas livrés, posés il y a moins de 60 jours, pas relus depuis 15 minutes ; « introuvable » depuis 15 jours ou numéro
-- refusé : on arrête. 120 au plus par tour (3 demandes de 40 chez 17TRACK).
create or replace function public.noel_track_due()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('items', coalesce(jsonb_agg(jsonb_build_object('gift', t.gift_id, 'member', t.member_id, 'number', t.number,
           'registered', t.registered)), '[]'::jsonb))
    from (select * from public.noel_tracks t
           where t.number is not null and t.delivered_at is null and t.added_at > now() - interval '60 days'
             and coalesce(t.status, '') not in ('Expired', 'Invalid')
             and not (coalesce(t.status, 'NotFound') = 'NotFound' and t.added_at < now() - interval '15 days')
             and (t.checked_at is null or t.checked_at < now() - interval '15 minutes')
           order by t.checked_at nulls first limit 120) t
$$;

-- Ce que le serveur a lu. Renvoie, si l'état vient de passer à un moment qui compte, les appareils de celui qui offre et le message.
create or replace function public.noel_track_result(p_gift bigint, p_member bigint, p_number text, p_registered boolean, p_status text,
                                                    p_event text, p_place text, p_at timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare prev public.noel_tracks; s text := p_status; g public.noel_gifts; owner text; title text; body text;
begin
  if s is not null and s not in ('NotFound', 'InfoReceived', 'InTransit', 'Expired', 'AvailableForPickup', 'OutForDelivery',
                                 'DeliveryFailure', 'Delivered', 'Exception', 'Invalid') then s := null; end if;
  select * into prev from public.noel_tracks where gift_id = p_gift and member_id = p_member and number = p_number for update;
  if prev.gift_id is null then return jsonb_build_object('items', '[]'::jsonb); end if;   -- numéro changé ou retiré entre-temps
  update public.noel_tracks set
      registered = prev.registered or coalesce(p_registered, false),
      status = coalesce(s, status),
      event = coalesce(left(nullif(trim(p_event), ''), 300), case when s is null then event end),
      place = coalesce(left(nullif(trim(p_place), ''), 120), case when s is null then place end),
      event_at = coalesce(p_at, event_at),
      checked_at = now(),
      delivered_at = case when s = 'Delivered' then coalesce(p_at, now()) else delivered_at end
   where gift_id = p_gift and member_id = p_member;
  if s is null or s is not distinct from prev.status or s not in ('OutForDelivery', 'Delivered', 'AvailableForPickup', 'DeliveryFailure', 'Exception') then
    return jsonb_build_object('items', '[]'::jsonb);
  end if;
  select * into g from public.noel_gifts where id = p_gift;
  select m.name into owner from public.noel_members m where m.id = g.owner_id;
  title := case s when 'Delivered' then '📦 Colis livré' when 'OutForDelivery' then '🚚 Colis en livraison aujourd''hui'
                  when 'AvailableForPickup' then '📍 Colis à retirer' else '⚠️ Souci de livraison' end;
  body := left(g.title, 80) || ' (pour ' || coalesce(owner, '?') || ')' || case s when 'AvailableForPickup' then ' : il t''attend en point relais.'
            when 'DeliveryFailure' then ' : la livraison n''a pas pu se faire.' when 'Exception' then ' : le transporteur signale un problème.' else '.' end;
  return jsonb_build_object('items', coalesce((select jsonb_agg(jsonb_build_object('endpoint', p.endpoint, 'p256dh', p.p256dh, 'auth', p.auth,
           'title', title, 'body', body, 'url', '/#offre', 'tag', 'colis-' || p_gift))
      from public.noel_push_subs p where p.member_id = p_member), '[]'::jsonb));
end $$;

revoke all on function public.noel_track_save(text,bigint,text,text), public.noel_tracks(text), public.noel_track_due(),
  public.noel_track_result(bigint,bigint,text,boolean,text,text,text,timestamptz) from public, anon, authenticated;
grant execute on function public.noel_track_save(text,bigint,text,text), public.noel_tracks(text) to anon, authenticated;
grant execute on function public.noel_track_due(), public.noel_track_result(bigint,bigint,text,boolean,text,text,text,timestamptz) to service_role;
