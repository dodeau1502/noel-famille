-- Colis : doublons regroupés, e-mails pas compris retentés, numéro de suivi saisi à la main raccroché (8 décembre 2026, revue des colis de Dorian).
-- Constat sur le dev : un même achat donnait deux colis quand les e-mails écrivaient le magasin ou la commande autrement (« Kidsmood France » /
-- « Kidsmood.de », « euw20372791333 » / « #20372791333 », panier puis commande Hardloop) ; un numéro « #9L37… » était refusé ; un colis avec
-- numéro de suivi restait « commandé » ; un colis rangé puis retiré laissait son numéro sur le cadeau.
-- - noel_parcels.merged_into : un doublon n'est jamais effacé (noel_no_delete) ; il pointe vers le colis gardé et n'est plus montré.
-- - noel_parcel_absorb(gardé, doublon) : réunit tout (empreintes des e-mails, détails, état le plus avancé) ; un choix de la personne
--   (« C'est pour ce cadeau », « Pas un cadeau ») l'emporte toujours sur un rapprochement automatique.
-- - noel_parcel_dedupe(id) : regroupe un colis avec ses jumeaux : même numéro de suivi ; même commande (chiffres seuls, 6 au moins, ou même
--   référence et même magasin) ; même magasin et même cadeau ; ou, pour un e-mail de transporteur (numéro, sans commande), le SEUL colis en cours
--   du même magasin sans numéro (30 jours). Puis : un numéro de suivi = au moins « expédié ».
-- - noel_parcel_ingest : numéros nettoyés (« # », espaces), doublons regroupés à chaque e-mail, cadeau trouvé par le numéro de suivi saisi à la main.
-- - noel_parcel_set : retirer un colis d'un cadeau retire aussi son numéro du suivi de ce cadeau.
-- - noel_mail_skips / noel_mail_skip : un e-mail pas compris est relu une fois au passage suivant, plus ensuite (noel_parcel_seen).
-- Règle 1 inchangée : rien de tout cela n'est montré au propriétaire du cadeau. Les colis existants sont regroupés à la fin.

alter table public.noel_parcels add column if not exists merged_into bigint references public.noel_parcels(id);

create table if not exists public.noel_mail_skips (
  member_id bigint not null references public.noel_members(id) on delete cascade,
  msg_key text not null check (msg_key ~ '^[a-f0-9]{16,64}$'),
  tries integer not null default 1,
  at timestamptz not null default now(),
  primary key (member_id, msg_key)
);
alter table public.noel_mail_skips enable row level security;
revoke all on public.noel_mail_skips from public, anon, authenticated;

-- Numéros : seulement lettres, chiffres et tirets, en capitales (« #9l37 4567 » → « 9L374567 »)
create or replace function public.noel_parcel_num(p text)
returns text language sql immutable as $$
  select nullif(upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9-]', '', 'g')), '')
$$;
-- Commande : ses chiffres s'il y en a 6 ou plus (« euw20372791333 » = « #20372791333 »), sinon lettres et chiffres
create or replace function public.noel_parcel_ord(p text)
returns text language sql immutable as $$
  select case when char_length(regexp_replace(coalesce(p, ''), '\D', '', 'g')) >= 6 then regexp_replace(p, '\D', '', 'g')
              else nullif(upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g')), '') end
$$;
-- Magasin : sans domaine ni forme juridique (« Kidsmood.de » = « Kidsmood France »), comme shop() dans la page
create or replace function public.noel_parcel_shop(p text)
returns text language sql immutable as $$
  select nullif(regexp_replace(regexp_replace(regexp_replace(lower(coalesce(p, '')), '\.(fr|de|com|co\.uk|es|it|be|eu|nl|pl)\M', '', 'g'),
         '\m(france|sas|shop|store|s\.?a)\M', '', 'g'), '[^a-z0-9]+', '', 'g'), '')
$$;
create or replace function public.noel_parcel_live(p public.noel_parcels)
returns boolean language sql immutable as $$
  select p.picked_at is null and p.status in ('ordered', 'shipped', 'out', 'problem')
$$;

create or replace function public.noel_parcel_absorb(p_keep bigint, p_drop bigint)
returns void language plpgsql security definer set search_path = public as $$
declare k public.noel_parcels; d public.noel_parcels; n public.noel_parcels; o public.noel_parcels; c public.noel_parcels;
begin
  select * into k from public.noel_parcels where id = p_keep and merged_into is null for update;
  select * into d from public.noel_parcels where id = p_drop and merged_into is null for update;
  if k.id is null or d.id is null or k.id = d.id or k.member_id <> d.member_id then return; end if;
  -- Le plus récent donne les détails qui changent (date prévue, lieu…), l'autre complète
  if coalesce(d.source_at, '-infinity') > coalesce(k.source_at, '-infinity') then n := d; o := k; else n := k; o := d; end if;
  -- Le rangement : un choix de la personne (le plus récent des deux), sinon l'automatique, sinon une question
  c := case when k.match in ('mine', 'ignored') and (d.match not in ('mine', 'ignored') or k.updated_at >= d.updated_at) then k
            when d.match in ('mine', 'ignored') then d
            when k.match = 'auto' then k when d.match = 'auto' then d
            when k.match = 'ask' then k when d.match = 'ask' then d else k end;
  update public.noel_parcels set
      msg_keys = (select coalesce(array_agg(x), '{}') from (select distinct x from unnest(k.msg_keys || d.msg_keys) x limit 60) q),
      store = coalesce(n.store, o.store), order_ref = coalesce(k.order_ref, d.order_ref), items = coalesce(n.items, o.items),
      mode = coalesce(n.mode, o.mode),
      status = case when public.noel_parcel_rank(d.status) > public.noel_parcel_rank(k.status) then d.status else k.status end,
      place_name = coalesce(n.place_name, o.place_name), place_addr = coalesce(n.place_addr, o.place_addr),
      pickup_code = coalesce(n.pickup_code, o.pickup_code), pickup_until = coalesce(n.pickup_until, o.pickup_until),
      eta = coalesce(n.eta, o.eta), carrier = coalesce(n.carrier, o.carrier),
      track_number = coalesce(n.track_number, o.track_number),
      track_url = case when n.track_number is not null then coalesce(n.track_url, o.track_url) else coalesce(o.track_url, n.track_url) end,
      source_at = greatest(k.source_at, d.source_at), picked_at = least(k.picked_at, d.picked_at), created_at = least(k.created_at, d.created_at),
      gift_id = c.gift_id, match = c.match, suggest = c.suggest, updated_at = now()
   where id = k.id;
  update public.noel_parcels set merged_into = k.id, updated_at = now() where id = d.id;
  perform public.noel_parcel_apply(k.id);
end $$;

create or replace function public.noel_parcel_dedupe(p_id bigint)
returns bigint language plpgsql security definer set search_path = public as $$
declare p public.noel_parcels; s public.noel_parcels; i integer := 0;
begin
  select * into p from public.noel_parcels where id = p_id;
  if p.id is null then return p_id; end if;
  if p.merged_into is not null then return p.merged_into; end if;
  loop
    i := i + 1; exit when i > 20;
    select q.* into s from public.noel_parcels q
     where q.member_id = p.member_id and q.id <> p.id and q.merged_into is null and q.created_at > now() - interval '120 days'
       and ((p.track_number is not null and q.track_number = p.track_number)
         or (public.noel_parcel_ord(p.order_ref) is not null and public.noel_parcel_ord(q.order_ref) = public.noel_parcel_ord(p.order_ref)
             and (public.noel_parcel_ord(p.order_ref) ~ '^\d+$' or public.noel_parcel_shop(q.store) = public.noel_parcel_shop(p.store)))
         or (public.noel_parcel_shop(p.store) is not null and public.noel_parcel_shop(q.store) = public.noel_parcel_shop(p.store)
             and p.gift_id is not null and q.gift_id = p.gift_id and p.match in ('auto', 'mine') and q.match in ('auto', 'mine')))
     order by q.id limit 1;
    if s.id is null then
      -- E-mail de transporteur (numéro, sans commande) : le seul colis en cours du même magasin (ou du même cadeau : le transporteur ne
      -- nomme pas toujours le magasin), sans numéro, des 30 derniers jours
      select q.* into s from public.noel_parcels q
       where q.member_id = p.member_id and q.id <> p.id and q.merged_into is null and q.created_at > now() - interval '30 days'
         and ((public.noel_parcel_shop(p.store) is not null and public.noel_parcel_shop(q.store) = public.noel_parcel_shop(p.store))
           or (p.gift_id is not null and q.gift_id = p.gift_id and p.match in ('auto', 'mine') and q.match in ('auto', 'mine')))
         and public.noel_parcel_live(q) and public.noel_parcel_live(p)
         and ((p.track_number is not null and p.order_ref is null and q.track_number is null)
           or (q.track_number is not null and q.order_ref is null and p.track_number is null))
         and (select count(*) from public.noel_parcels r
               where r.member_id = p.member_id and r.id <> p.id and r.merged_into is null and r.created_at > now() - interval '30 days'
                 and ((public.noel_parcel_shop(p.store) is not null and public.noel_parcel_shop(r.store) = public.noel_parcel_shop(p.store))
                   or (p.gift_id is not null and r.gift_id = p.gift_id and p.match in ('auto', 'mine') and r.match in ('auto', 'mine')))
                 and public.noel_parcel_live(r)
                 and (case when p.track_number is not null then r.track_number is null else r.track_number is not null and r.order_ref is null end)) = 1
       order by q.id limit 1;
    end if;
    exit when s.id is null;
    if s.id < p.id then perform public.noel_parcel_absorb(s.id, p.id); select * into p from public.noel_parcels where id = s.id;
    else perform public.noel_parcel_absorb(p.id, s.id); select * into p from public.noel_parcels where id = p.id; end if;
  end loop;
  -- Un numéro de suivi : le colis est au moins parti
  update public.noel_parcels set status = 'shipped', updated_at = now() where id = p.id and status = 'ordered' and track_number is not null;
  return p.id;
end $$;

-- Copie de 2027-01-22-noel-colis, avec : numéro nettoyé, doublons écartés de la recherche, cadeau trouvé par un suivi saisi à la main,
-- regroupement après chaque e-mail
create or replace function public.noel_parcel_ingest(p_member bigint, p_source text, p_key text, p_data jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare d jsonb := coalesce(p_data, '{}'::jsonb); p public.noel_parcels; isnew boolean := false;
        v_store text := left(nullif(trim(d->>'store'), ''), 80); v_order text := left(nullif(trim(d->>'order'), ''), 60);
        v_num text := public.noel_parcel_num(d->>'number');
        v_url text := nullif(trim(coalesce(d->>'url', '')), '');
        v_status text := d->>'status'; v_mode text := d->>'mode'; v_gift bigint; v_sug bigint[]; v_at timestamptz;
        v_until date; v_eta date; prev_status text; prev_match text; title text; body text; who text; what text; v_keep bigint;
begin
  if p_source not in ('gmail', 'imap', 'paste') or coalesce(p_key, '') !~ '^[a-f0-9]{16,64}$' then return jsonb_build_object('error', 'invalid'); end if;
  if exists (select 1 from public.noel_parcels where member_id = p_member and msg_keys @> array[p_key]) then return jsonb_build_object('ok', true, 'dup', true, 'items', '[]'::jsonb); end if;
  if v_num is not null and (v_num !~ '^[A-Z0-9-]{5,50}$' or v_num !~ '[0-9]') then v_num := null; end if;
  if v_url is not null and (v_url !~* '^https?://[^\s]+$' or char_length(v_url) > 1000) then v_url := null; end if;
  if v_status is null or v_status not in ('ordered', 'shipped', 'out', 'ready', 'delivered', 'picked', 'problem', 'cancelled') then v_status := 'ordered'; end if;
  if v_mode is not null and v_mode not in ('home', 'relay', 'store', 'locker') then v_mode := null; end if;
  begin v_until := (d->>'until')::date; exception when others then v_until := null; end;
  begin v_eta := (d->>'eta')::date; exception when others then v_eta := null; end;
  begin v_at := coalesce((d->>'at')::timestamptz, now()); exception when others then v_at := now(); end;
  if v_at > now() + interval '1 day' then v_at := now(); end if;
  if jsonb_typeof(d->'gift') = 'number' then
    v_gift := (d->>'gift')::bigint;
    if not public.noel_i_offer(p_member, v_gift) or exists (select 1 from public.noel_gifts g where g.id = v_gift and g.owner_id = p_member) then v_gift := null; end if;
  end if;
  -- Le numéro de suivi que j'ai collé moi-même sous un cadeau
  if v_gift is null and v_num is not null then
    select t.gift_id into v_gift from public.noel_tracks t
     where t.member_id = p_member and public.noel_parcel_num(t.number) = v_num and public.noel_i_offer(p_member, t.gift_id)
       and not exists (select 1 from public.noel_gifts g where g.id = t.gift_id and g.owner_id = p_member) limit 1;
  end if;
  select coalesce(array_agg(x), '{}') into v_sug from (
    select (e #>> '{}')::bigint x from jsonb_array_elements(case when jsonb_typeof(d->'suggest') = 'array' then d->'suggest' else '[]'::jsonb end) e
     where jsonb_typeof(e) = 'number' limit 5) s
   where public.noel_i_offer(p_member, x) or public.noel_parcel_gift_ok(p_member, x);

  select * into p from public.noel_parcels
   where member_id = p_member and merged_into is null and created_at > now() - interval '120 days'
     and ((v_num is not null and track_number = v_num)
       or (public.noel_parcel_ord(v_order) is not null and public.noel_parcel_ord(order_ref) = public.noel_parcel_ord(v_order)
           and (public.noel_parcel_ord(v_order) ~ '^\d+$' or public.noel_parcel_shop(store) = public.noel_parcel_shop(v_store))))
   order by (v_num is not null and track_number = v_num) desc, updated_at desc limit 1 for update;

  if coalesce((d->>'own')::boolean, false) then
    if p.id is null then
      insert into public.noel_parcels(member_id, match, source, msg_keys, track_number, order_ref, store)
      values (p_member, 'ignored', p_source, array[p_key], v_num, v_order, v_store);
    else
      update public.noel_parcels set match = 'ignored', gift_id = null, suggest = '{}', msg_keys = msg_keys || p_key, updated_at = now() where id = p.id;
    end if;
    return jsonb_build_object('ok', true, 'items', '[]'::jsonb);
  end if;

  if p.id is null then
    isnew := true;
    insert into public.noel_parcels(member_id, source, msg_keys, status, created_at)
    values (p_member, p_source, array[p_key], v_status, now()) returning * into p;
  end if;
  prev_status := case when isnew then null else p.status end; prev_match := case when isnew then null else p.match end;
  update public.noel_parcels set
      msg_keys = case when isnew then msg_keys else (msg_keys || p_key)[greatest(1, cardinality(msg_keys) - 48):] end,
      store = coalesce(store, v_store), order_ref = coalesce(order_ref, v_order),
      items = coalesce(left(nullif(trim(d->>'items'), ''), 300), items),
      mode = coalesce(v_mode, mode),
      status = case when isnew then v_status
                    when public.noel_parcel_rank(v_status) >= public.noel_parcel_rank(status) then v_status
                    when status = 'problem' and v_status in ('shipped', 'out', 'ready') and v_at >= coalesce(source_at, v_at) then v_status
                    else status end,
      place_name = coalesce(left(nullif(trim(d->>'place'), ''), 120), place_name),
      place_addr = coalesce(left(nullif(trim(d->>'addr'), ''), 200), place_addr),
      pickup_code = coalesce(left(nullif(trim(d->>'code'), ''), 40), pickup_code),
      pickup_until = coalesce(v_until, pickup_until), eta = coalesce(v_eta, eta),
      carrier = coalesce(left(nullif(trim(d->>'carrier'), ''), 40), carrier),
      track_number = coalesce(v_num, track_number), track_url = coalesce(track_url, v_url),
      source_at = greatest(coalesce(source_at, v_at), v_at),
      picked_at = case when v_status = 'picked' or (v_status = 'delivered' and coalesce(v_mode, mode) is distinct from 'relay' and coalesce(v_mode, mode) is distinct from 'store' and coalesce(v_mode, mode) is distinct from 'locker')
                       then coalesce(picked_at, v_at) else picked_at end,
      gift_id = case when match in ('mine', 'ignored') then gift_id when v_gift is not null then v_gift else gift_id end,
      match = case when match in ('mine', 'ignored', 'auto') then match when v_gift is not null then 'auto'
                   when cardinality(v_sug) > 0 then 'ask' else match end,
      suggest = case when match in ('mine', 'ignored', 'auto') or v_gift is not null then suggest
                     when cardinality(v_sug) > 0 then v_sug else suggest end,
      updated_at = now()
   where id = p.id returning * into p;
  perform public.noel_parcel_apply(p.id);
  -- Un autre e-mail du même achat (autre nom du magasin, panier puis commande, transporteur) : un seul colis
  v_keep := public.noel_parcel_dedupe(p.id);
  select * into p from public.noel_parcels where id = v_keep;

  if p.match = 'ignored' then return jsonb_build_object('ok', true, 'id', p.id, 'items', '[]'::jsonb); end if;
  select o.name into who from public.noel_gifts g join public.noel_members o on o.id = g.owner_id where g.id = p.gift_id and p.match in ('auto', 'mine');
  what := coalesce((select left(g.title, 70) from public.noel_gifts g where g.id = p.gift_id and p.match in ('auto', 'mine')), left(p.items, 70), p.store, 'Ton colis');
  if p.status is distinct from prev_status and ((p.status in ('ready', 'out', 'problem') and p.picked_at is null) or p.status = 'delivered') then
    title := case p.status
               when 'ready' then case p.mode when 'store' then '🏬 Prêt en magasin' when 'locker' then '📍 Colis en consigne' else '📍 Colis à retirer' end
               when 'out' then '🚚 Colis en livraison aujourd''hui' when 'delivered' then '📦 Colis livré' else '⚠️ Souci de livraison' end;
    body := what || coalesce(' (pour ' || who || ')', '') ||
            case when p.status = 'ready' then coalesce(' : ' || p.place_name, '') || coalesce(' · code ' || p.pickup_code, '')
                      || coalesce(' · avant le ' || to_char(p.pickup_until, 'DD/MM'), '') else '' end || '.';
  elsif p.match = 'ask' and prev_match is distinct from 'ask' then
    title := '📦 C''est pour quel cadeau ?';
    body := what || coalesce(' (' || p.store || ')', '') || ' : touche pour le ranger.';
  else
    return jsonb_build_object('ok', true, 'id', p.id, 'items', '[]'::jsonb);
  end if;
  return jsonb_build_object('ok', true, 'id', p.id, 'items', coalesce((select jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', title, 'body', left(body, 200), 'url', '/#offre', 'tag', 'parcel-' || p.id))
      from public.noel_push_subs s where s.member_id = p_member), '[]'::jsonb));
end $$;

-- Copie de 2027-01-22-noel-colis, sans les doublons regroupés
create or replace function public.noel_parcels(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('parcels', coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
      'id', p.id, 'gift', case when p.match in ('auto', 'mine') then p.gift_id end, 'match', p.match,
      'giftTitle', case when p.match in ('auto', 'mine') then g.title end, 'for', case when p.match in ('auto', 'mine') then o.name end,
      'suggest', (select jsonb_agg(jsonb_build_object('id', sg.id, 'title', sg.title, 'for', so.name, 'mine', public.noel_i_offer(me.id, sg.id)))
                    from public.noel_gifts sg join public.noel_members so on so.id = sg.owner_id
                   where p.match = 'ask' and sg.id = any(p.suggest) and (public.noel_i_offer(me.id, sg.id) or public.noel_parcel_gift_ok(me.id, sg.id))),
      'store', p.store, 'order', p.order_ref, 'items', p.items, 'mode', p.mode, 'status', p.status,
      'place', p.place_name, 'addr', p.place_addr, 'code', p.pickup_code, 'until', p.pickup_until, 'eta', p.eta,
      'carrier', p.carrier, 'number', p.track_number, 'url', p.track_url, 'source', p.source, 'at', p.source_at,
      'picked', p.picked_at, 'updated', p.updated_at)) order by p.updated_at desc)
    from public.noel_parcels p
    left join public.noel_gifts g on g.id = p.gift_id
    left join public.noel_members o on o.id = g.owner_id
   where p.member_id = me.id and p.match <> 'ignored' and p.merged_into is null
     and (p.picked_at is null or p.picked_at > now() - interval '20 days')
     and not (p.status = 'cancelled' and p.updated_at < now() - interval '20 days')
     and p.updated_at > now() - interval '120 days'), '[]'::jsonb));
end $$;

-- Copie de 2027-01-22-noel-colis : un doublon regroupé ne se règle plus ; retirer un colis d'un cadeau retire aussi son numéro de ce cadeau
create or replace function public.noel_parcel_set(p_token text, p_parcel bigint, p_action text, p_gift bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); p public.noel_parcels;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into p from public.noel_parcels where id = p_parcel and member_id = me.id and merged_into is null for update;
  if p.id is null then return jsonb_build_object('error', 'denied'); end if;
  if p_action = 'gift' and (p_gift is null or not public.noel_i_offer(me.id, p_gift) or exists (select 1 from public.noel_gifts g where g.id = p_gift and g.owner_id = me.id)) then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_action not in ('gift', 'ignore', 'unlink', 'picked', 'unpicked') then return jsonb_build_object('error', 'invalid'); end if;
  -- Le colis quitte son cadeau : son numéro ne reste pas dans le suivi de ce cadeau
  if p_action in ('gift', 'ignore', 'unlink') and p.gift_id is not null and p.gift_id is distinct from p_gift and p.match in ('auto', 'mine') and p.track_number is not null then
    update public.noel_tracks t set number = null, registered = false, status = null, event = null, place = null, event_at = null, delivered_at = null,
           url = case when t.url = p.track_url then null else t.url end
     where t.gift_id = p.gift_id and t.member_id = me.id and public.noel_parcel_num(t.number) = p.track_number;
  end if;
  if p_action = 'gift' then
    update public.noel_parcels set gift_id = p_gift, match = 'mine', suggest = '{}', updated_at = now() where id = p.id;
    perform public.noel_parcel_apply(p.id);
  elsif p_action = 'ignore' then
    update public.noel_parcels set gift_id = null, match = 'ignored', suggest = '{}', updated_at = now() where id = p.id;
  elsif p_action = 'unlink' then
    update public.noel_parcels set gift_id = null, match = 'none', suggest = '{}', updated_at = now() where id = p.id;
  elsif p_action = 'picked' then
    update public.noel_parcels set picked_at = now(), status = case when status = 'cancelled' then status else 'picked' end, updated_at = now() where id = p.id;
    perform public.noel_parcel_apply(p.id);
  else
    update public.noel_parcels set picked_at = null, status = case when status = 'picked' then 'ready' else status end, updated_at = now() where id = p.id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Serveur : un e-mail lu mais pas compris (ou pas un colis). Relu une fois au passage suivant, plus ensuite.
create or replace function public.noel_mail_skip(p_member bigint, p_key text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if coalesce(p_key, '') !~ '^[a-f0-9]{16,64}$' then return jsonb_build_object('error', 'invalid'); end if;
  delete from public.noel_mail_skips where at < now() - interval '30 days';
  insert into public.noel_mail_skips(member_id, msg_key) values (p_member, p_key)
  on conflict (member_id, msg_key) do update set tries = noel_mail_skips.tries + 1, at = now();
  return jsonb_build_object('ok', true);
end $$;

-- Copie de 2027-01-22-noel-colis + les e-mails déjà retentés
create or replace function public.noel_parcel_seen(p_member bigint, p_keys text[])
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('keys', coalesce(jsonb_agg(distinct k), '[]'::jsonb)) from (
    select k from public.noel_parcels p, unnest(p.msg_keys) k
     where p.member_id = p_member and p.msg_keys && p_keys and k = any(p_keys)
    union
    select s.msg_key from public.noel_mail_skips s where s.member_id = p_member and s.tries >= 2 and s.msg_key = any(p_keys)) q
$$;

revoke all on function public.noel_parcel_num(text), public.noel_parcel_ord(text), public.noel_parcel_shop(text), public.noel_parcel_live(public.noel_parcels),
  public.noel_parcel_absorb(bigint, bigint), public.noel_parcel_dedupe(bigint), public.noel_parcel_ingest(bigint, text, text, jsonb),
  public.noel_parcels(text), public.noel_parcel_set(text, bigint, text, bigint), public.noel_mail_skip(bigint, text), public.noel_parcel_seen(bigint, text[])
  from public, anon, authenticated;
grant execute on function public.noel_parcels(text), public.noel_parcel_set(text, bigint, text, bigint) to anon, authenticated;
grant execute on function public.noel_parcel_ingest(bigint, text, text, jsonb), public.noel_parcel_seen(bigint, text[]), public.noel_mail_skip(bigint, text) to service_role;

-- Les colis déjà lus : doublons regroupés, numéro = au moins expédié
do $$ declare r record; begin
  for r in select id from public.noel_parcels where merged_into is null order by id loop perform public.noel_parcel_dedupe(r.id); end loop;
end $$;

notify pgrst, 'reload schema';
