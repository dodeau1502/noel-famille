-- États dans « J'offre » : À commander, Commandé, Livré (5 décembre 2026, demande de Dorian : « qu'on gère manuellement + que le lien gère »).
-- À appliquer après 2027-01-02-noel-suivi, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Migration AVANT la page.
-- Aucune migration de données.
-- - « Commandé » = « C'est acheté » coché (colonne `bought` de la prise, de l'offre multi ou de la participation de l'acheteur), comme avant.
-- - Le choix fait à la main est gardé dans noel_tracks.state ('todo', 'ordered', 'delivered') avec sa date (state_at) ; la ligne peut
--   maintenant exister sans lien ni numéro. noel_offer_state(token, gift, state) le pose, et coche ou décoche « C'est acheté ».
-- - Le lien gère aussi : poser un lien ou un numéro de suivi coche « C'est acheté » (et efface un « À commander ») ; 17TRACK qui dit
--   « livré » coche aussi « C'est acheté ». La page montre le choix manuel, sauf si une livraison annoncée par le transporteur est plus récente.
-- - Règle 1 : comme le reste de noel_tracks, seulement pour celui qui offre (noel_tracks) ; rien pour le propriétaire.
-- - Les changements d'état ne sont pas journalisés (pas une donnée de liste ; le déclencheur ne suit que le numéro et le lien).
-- noel_track_save, noel_track_result, noel_tracks : copies de 2027-01-02-noel-suivi avec les changements ci-dessus.

alter table public.noel_tracks
  add column state text check (state in ('todo', 'ordered', 'delivered')),
  add column state_at timestamptz,
  drop constraint noel_tracks_check,
  add constraint noel_tracks_quoi check (number is not null or url is not null or state is not null);

-- Cocher « C'est acheté » de ce que la personne offre (prise seule, offre multi ouverte, participation dont elle est l'acheteur)
create or replace function public.noel_mark_bought(p_member bigint, p_gift bigint, p_on boolean default true)
returns void language plpgsql security definer set search_path = public as $$
begin
  update public.noel_claims set bought = p_on where gift_id = p_gift and member_id = p_member and bought is distinct from p_on;
  update public.noel_multi_claims mc set bought = p_on where mc.gift_id = p_gift and mc.member_id = p_member
     and public.noel_multi_open(mc.claimed_at) and mc.bought is distinct from p_on;
  update public.noel_shares set bought = p_on where gift_id = p_gift and member_id = p_member and buyer and bought is distinct from p_on;
end $$;
revoke all on function public.noel_mark_bought(bigint, bigint, boolean) from public, anon, authenticated;

create or replace function public.noel_offer_state(p_token text, p_gift bigint, p_state text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_state is null or p_state not in ('todo', 'ordered', 'delivered') then return jsonb_build_object('error', 'invalid'); end if;
  if not public.noel_i_offer(me.id, p_gift) then return jsonb_build_object('error', 'denied'); end if;
  perform public.noel_mark_bought(me.id, p_gift, p_state <> 'todo');
  insert into public.noel_tracks(gift_id, member_id, state, state_at) values (p_gift, me.id, p_state, now())
  on conflict (gift_id, member_id) do update set state = excluded.state, state_at = excluded.state_at;
  return jsonb_build_object('ok', true);
end $$;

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
    if prev.state is not null then
      update public.noel_tracks set number = null, url = null, registered = false, status = null, event = null, place = null,
             event_at = null, checked_at = null, delivered_at = null where gift_id = p_gift and member_id = me.id;
    else
      delete from public.noel_tracks where gift_id = p_gift and member_id = me.id;
    end if;
    return jsonb_build_object('ok', true);
  end if;
  if not public.noel_i_offer(me.id, p_gift) then return jsonb_build_object('error', 'denied'); end if;
  if n is distinct from prev.number and
     (select count(*) from public.noel_journal j where j.tbl = 'noel_tracks' and j.at > now() - interval '1 day' and (j.data ->> 'member_id')::bigint = me.id)
     + (select count(*) from public.noel_tracks t where t.member_id = me.id and t.added_at > now() - interval '1 day') >= 20 then
    return jsonb_build_object('error', 'throttled');
  end if;
  -- Un lien ou un numéro de suivi : le cadeau est commandé (« C'est acheté » coché ; un « À commander » choisi à la main s'efface)
  perform public.noel_mark_bought(me.id, p_gift);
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
  update public.noel_tracks set state = null, state_at = now() where gift_id = p_gift and member_id = me.id and state = 'todo';
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_tracks(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('tracks', coalesce((select jsonb_object_agg(t.gift_id, jsonb_strip_nulls(jsonb_build_object(
      'number', t.number, 'url', t.url, 'status', t.status, 'event', t.event, 'place', t.place, 'at', t.event_at,
      'checked', t.checked_at, 'delivered', t.delivered_at, 'added', t.added_at, 'state', t.state, 'stateAt', t.state_at)))
    from public.noel_tracks t where t.member_id = me.id), '{}'::jsonb));
end $$;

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
  -- Livré : forcément acheté
  if s = 'Delivered' then perform public.noel_mark_bought(p_member, p_gift); end if;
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

revoke all on function public.noel_offer_state(text,bigint,text) from public, anon, authenticated;
grant execute on function public.noel_offer_state(text,bigint,text) to anon, authenticated;
