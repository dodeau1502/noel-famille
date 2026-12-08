-- Colis lus dans la boîte mail (8 décembre 2026, demande de Dorian : « une application vraiment intelligente où ils ont le MOINS de choses
-- à faire » ; sa mère a tout commandé et ne sait plus ce qu'elle doit aller chercher en point relais, en magasin, ni ce qui arrive à la maison).
-- À appliquer après 2027-01-21-noel-brouillon, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Migration AVANT la page. Aucune migration de données.
--
-- 1. noel_mail_links : les boîtes mail connectées (Gmail par « Se connecter avec Google », ou IMAP avec un mot de passe d'application :
--    Yahoo, Orange, Free…). La clé d'accès (jeton Google ou mot de passe d'application) est CHIFFRÉE par le serveur (AES-GCM, clé MAIL_KEY
--    posée dans Coolify par Dorian) : la base ne la voit jamais en clair. Lue seulement par le serveur (noel_mail_due, clé de service).
--    Pas une donnée de liste : non journalisée ; déconnecter = removed_at et clé effacée (jamais de delete).
-- 2. noel_parcels : un colis ou une commande trouvés dans les e-mails (ou dans un e-mail collé), pour celui qui OFFRE seulement :
--    magasin, articles, mode (maison, point relais, magasin, consigne), état, lieu de retrait, code, date limite, date prévue, suivi.
--    Les e-mails ne sont jamais gardés : seulement ce qui en a été lu, et une empreinte de chaque e-mail (msg_keys) pour ne pas le relire.
--    Rapproché d'un cadeau que j'offre (`gift_id`, match 'auto' ou 'mine'), ou en attente (« C'est pour quel cadeau ? », match 'ask' avec
--    des suggestions, 'none' sans suggestion), ou 'ignored' (pas un cadeau). Journalisée sur le rapprochement (gift_id, match).
-- 3. Règle 1 (la surprise) : RIEN de tout cela ne sort vers le propriétaire d'une liste ni vers ceux qui la gèrent. Un colis ne peut jamais
--    être rapproché d'un cadeau de SA propre liste (ni suggéré) : un colis envoyé chez moi par quelqu'un qui m'offre un cadeau de ma liste
--    (le transporteur prévient aussi le destinataire) qui ressemble à un cadeau de ma liste est rangé 'ignored' sans détail (p_data.own),
--    et n'est jamais montré ni annoncé.
-- 4. Quand un colis est rapproché d'un cadeau : son numéro de suivi va dans noel_tracks (17TRACK prend la suite, server/track.ts), et
--    « C'est acheté » est coché ; livré ou récupéré : état « Livré » (sauf « Emballé »).
-- 5. Notifications (renvoyées au serveur, qui les envoie, server/push.ts) : prêt à retirer (relais, magasin, consigne), en livraison
--    aujourd'hui, livré, souci, et « C'est pour quel cadeau ? ». Seulement à celui qui offre.
-- Fonctions de la page : noel_mail_links, noel_mail_unlink, noel_parcels, noel_parcel_set. Serveur seul (clé de service, jamais relayées) :
-- noel_mail_link_save, noel_mail_due, noel_mail_result, noel_mail_context, noel_parcel_ingest, noel_parcel_seen.
-- Usage du site : noel_usage_deny refuse aussi parcel, colis, mail (ce qui touche à offrir).

create table public.noel_mail_links (
  id bigserial primary key,
  member_id bigint not null references public.noel_members(id) on delete cascade,
  provider text not null check (provider in ('gmail', 'imap')),
  address text not null check (char_length(address) between 3 and 200 and address ~ '^[^\s@]+@[^\s@]+$'),
  host text check (host ~ '^[a-z0-9.-]{3,80}$'),
  secret text check (char_length(secret) <= 4000),
  state text not null default 'ok' check (state in ('ok', 'error', 'revoked')),
  error text check (char_length(error) <= 200),
  added_at timestamptz not null default now(),
  synced_at timestamptz,           -- dernier passage réussi
  tried_at timestamptz,            -- dernier passage (réussi ou non)
  read_until timestamptz,          -- les e-mails jusqu'à cette date ont été lus
  removed_at timestamptz,
  check (provider = 'gmail' or host is not null)
);
create unique index noel_mail_links_one on public.noel_mail_links (member_id, lower(address)) where removed_at is null;
alter table public.noel_mail_links enable row level security;
revoke all on public.noel_mail_links from public, anon, authenticated;
create trigger noel_keep_row before delete on public.noel_mail_links for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_mail_links for each statement execute function public.noel_no_delete();

create table public.noel_parcels (
  id bigserial primary key,
  member_id bigint not null references public.noel_members(id) on delete cascade,
  gift_id bigint references public.noel_gifts(id) on delete set null,
  match text not null default 'none' check (match in ('auto', 'mine', 'ask', 'none', 'ignored')),
  suggest bigint[] not null default '{}' check (cardinality(suggest) <= 5),
  store text check (char_length(store) <= 80),
  order_ref text check (char_length(order_ref) <= 60),
  items text check (char_length(items) <= 300),
  mode text check (mode in ('home', 'relay', 'store', 'locker')),
  status text not null default 'ordered' check (status in ('ordered', 'shipped', 'out', 'ready', 'delivered', 'picked', 'problem', 'cancelled')),
  place_name text check (char_length(place_name) <= 120),
  place_addr text check (char_length(place_addr) <= 200),
  pickup_code text check (char_length(pickup_code) <= 40),
  pickup_until date,
  eta date,
  carrier text check (char_length(carrier) <= 40),
  track_number text check (track_number ~ '^[A-Z0-9-]{5,50}$'),
  track_url text check (track_url ~* '^https?://[^\s]+$' and char_length(track_url) <= 1000),
  source text not null check (source in ('gmail', 'imap', 'paste')),
  source_at timestamptz,           -- date du dernier e-mail lu pour ce colis
  msg_keys text[] not null default '{}',
  picked_at timestamptz,           -- « Je l'ai récupéré » (ou livré)
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index noel_parcels_member on public.noel_parcels (member_id, updated_at desc);
create index noel_parcels_keys on public.noel_parcels using gin (msg_keys);
alter table public.noel_parcels enable row level security;
revoke all on public.noel_parcels from public, anon, authenticated;
create trigger noel_journal_trg after update on public.noel_parcels for each row
  when (old.gift_id is distinct from new.gift_id or old.match is distinct from new.match) execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_parcels for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_parcels for each statement execute function public.noel_no_delete();

-- Ordre des états : un e-mail plus ancien (lu après coup) ne fait jamais reculer un colis
create or replace function public.noel_parcel_rank(p_status text)
returns integer language sql immutable as $$
  select case p_status when 'ordered' then 1 when 'shipped' then 2 when 'out' then 3 when 'ready' then 4 when 'problem' then 4
                       when 'delivered' then 5 when 'picked' then 6 when 'cancelled' then 7 else 0 end
$$;

-- Un cadeau que je peux me voir proposer : sur une liste que je vois, PAS la mienne (règle 1), pas retiré, pas reçu
create or replace function public.noel_parcel_gift_ok(p_member bigint, p_gift bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.noel_gifts g where g.id = p_gift and g.owner_id <> p_member and g.removed_at is null
                   and g.received_at is null and public.noel_received(g.id) is null and public.noel_sees(p_member, g.owner_id))
$$;

-- Rapprocher un colis d'un cadeau : le suivi va dans noel_tracks, « C'est acheté » coché, « Livré » si livré ou récupéré
create or replace function public.noel_parcel_apply(p_parcel bigint)
returns void language plpgsql security definer set search_path = public as $$
declare p public.noel_parcels;
begin
  select * into p from public.noel_parcels where id = p_parcel;
  if p.gift_id is null or p.match not in ('auto', 'mine') or not public.noel_i_offer(p.member_id, p.gift_id) then return; end if;
  if p.status = 'cancelled' then return; end if;
  perform public.noel_mark_bought(p.member_id, p.gift_id);
  insert into public.noel_tracks(gift_id, member_id, number, url, state, state_at)
  values (p.gift_id, p.member_id, p.track_number, p.track_url,
          case when p.status in ('delivered', 'picked') then 'delivered' else 'ordered' end, now())
  on conflict (gift_id, member_id) do update set
    number = coalesce(excluded.number, noel_tracks.number),
    url = coalesce(noel_tracks.url, excluded.url),
    added_at = case when excluded.number is not null and excluded.number is distinct from noel_tracks.number then now() else noel_tracks.added_at end,
    registered = case when excluded.number is not null and excluded.number is distinct from noel_tracks.number then false else noel_tracks.registered end,
    state = case when noel_tracks.state = 'wrapped' then 'wrapped'
                 when excluded.state = 'delivered' then 'delivered'
                 when noel_tracks.state is null or noel_tracks.state = 'todo' then 'ordered' else noel_tracks.state end,
    state_at = case when noel_tracks.state is distinct from 'wrapped' and (excluded.state = 'delivered' or noel_tracks.state is null or noel_tracks.state = 'todo')
                    then now() else noel_tracks.state_at end;
end $$;

-- Ce qui est montré dans « J'offre » : mes colis, sauf ceux mis de côté ; les récupérés ou annulés depuis plus de 20 jours ne reviennent plus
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
   where p.member_id = me.id and p.match <> 'ignored'
     and (p.picked_at is null or p.picked_at > now() - interval '20 days')
     and not (p.status = 'cancelled' and p.updated_at < now() - interval '20 days')
     and p.updated_at > now() - interval '120 days'), '[]'::jsonb));
end $$;

-- « C'est pour ce cadeau » (gift : un cadeau que j'offre), « Pas un cadeau » (ignore), « Je l'ai récupéré » (picked), « Pas encore » (unpicked)
create or replace function public.noel_parcel_set(p_token text, p_parcel bigint, p_action text, p_gift bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); p public.noel_parcels;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into p from public.noel_parcels where id = p_parcel and member_id = me.id for update;
  if p.id is null then return jsonb_build_object('error', 'denied'); end if;
  if p_action = 'gift' then
    if p_gift is null or not public.noel_i_offer(me.id, p_gift) or exists (select 1 from public.noel_gifts g where g.id = p_gift and g.owner_id = me.id) then
      return jsonb_build_object('error', 'denied');
    end if;
    update public.noel_parcels set gift_id = p_gift, match = 'mine', suggest = '{}', updated_at = now() where id = p.id;
    perform public.noel_parcel_apply(p.id);
  elsif p_action = 'ignore' then
    update public.noel_parcels set gift_id = null, match = 'ignored', suggest = '{}', updated_at = now() where id = p.id;
  elsif p_action = 'unlink' then
    update public.noel_parcels set gift_id = null, match = 'none', suggest = '{}', updated_at = now() where id = p.id;
  elsif p_action = 'picked' then
    update public.noel_parcels set picked_at = now(), status = case when status = 'cancelled' then status else 'picked' end, updated_at = now() where id = p.id;
    perform public.noel_parcel_apply(p.id);
  elsif p_action = 'unpicked' then
    update public.noel_parcels set picked_at = null, status = case when status = 'picked' then 'ready' else status end, updated_at = now() where id = p.id;
  else
    return jsonb_build_object('error', 'invalid');
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Mes boîtes connectées (jamais la clé d'accès)
create or replace function public.noel_mail_links(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('links', coalesce((select jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', l.id, 'provider', l.provider,
      'address', l.address, 'state', l.state, 'error', l.error, 'synced', l.synced_at, 'added', l.added_at)) order by l.added_at)
    from public.noel_mail_links l where l.member_id = me.id and l.removed_at is null), '[]'::jsonb));
end $$;

-- Déconnecter : la clé d'accès est effacée tout de suite (le serveur retire aussi l'autorisation chez Google quand il le peut)
create or replace function public.noel_mail_unlink(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_mail_links set secret = null, removed_at = now(), state = 'revoked'
   where id = p_id and member_id = me.id and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Serveur : une boîte vient d'être connectée (ou reconnectée : même adresse, nouvelle clé). 3 boîtes au plus par personne.
create or replace function public.noel_mail_link_save(p_member bigint, p_provider text, p_address text, p_host text, p_secret text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare a text := lower(trim(coalesce(p_address, ''))); prev bigint;
begin
  if not exists (select 1 from public.noel_members m where m.id = p_member and m.removed_at is null) then return jsonb_build_object('error', 'denied'); end if;
  if p_provider not in ('gmail', 'imap') or a !~ '^[^\s@]+@[^\s@]+$' or char_length(a) > 200 or coalesce(p_secret, '') = '' or char_length(p_secret) > 4000
     or (p_provider = 'imap' and coalesce(p_host, '') !~ '^[a-z0-9.-]{3,80}$') then
    return jsonb_build_object('error', 'invalid');
  end if;
  select id into prev from public.noel_mail_links where member_id = p_member and lower(address) = a and removed_at is null for update;
  if prev is not null then
    update public.noel_mail_links set provider = p_provider, host = nullif(p_host, ''), secret = p_secret, state = 'ok', error = null where id = prev;
    return jsonb_build_object('ok', true, 'id', prev);
  end if;
  if (select count(*) from public.noel_mail_links where member_id = p_member and removed_at is null) >= 3 then return jsonb_build_object('error', 'full'); end if;
  insert into public.noel_mail_links(member_id, provider, address, host, secret) values (p_member, p_provider, a, nullif(p_host, ''), p_secret) returning id into prev;
  return jsonb_build_object('ok', true, 'id', prev);
end $$;

-- Serveur : boîtes à relire (pas relues depuis 10 min ; en erreur : toutes les heures ; p_member : seulement les siennes, « Vérifier maintenant »)
create or replace function public.noel_mail_due(p_member bigint default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('items', coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'member', l.member_id, 'provider', l.provider,
           'address', l.address, 'host', l.host, 'secret', l.secret, 'readUntil', l.read_until)), '[]'::jsonb))
    from (select * from public.noel_mail_links l
           where l.removed_at is null and l.secret is not null and l.state <> 'revoked'
             and (case when p_member is not null then l.member_id = p_member
                       else l.tried_at is null or l.tried_at < now() - case when l.state = 'error' then interval '1 hour' else interval '10 minutes' end end)
           order by l.tried_at nulls first limit 40) l
$$;

-- Serveur : résultat d'un passage. p_revoked : la clé ne marche plus (mot de passe retiré, accès retiré chez Google)
create or replace function public.noel_mail_result(p_id bigint, p_ok boolean, p_error text, p_read_until timestamptz, p_revoked boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  update public.noel_mail_links set tried_at = now(),
         synced_at = case when p_ok then now() else synced_at end,
         read_until = case when p_ok and p_read_until is not null then greatest(coalesce(read_until, p_read_until), p_read_until) else read_until end,
         state = case when p_revoked then 'revoked' when p_ok then 'ok' else 'error' end,
         error = case when p_ok then null else left(p_error, 200) end
   where id = p_id and removed_at is null;
  return jsonb_build_object('ok', true);
end $$;

-- Serveur : de quoi rapprocher les e-mails. offering = cadeaux que j'offre (encore à recevoir) ; lists = idées libres des listes que je vois
-- (pas la mienne), pour proposer « Tu l'as commandé : c'est celui de la liste de Léa ? » ; own = titres de MA liste (seulement pour écarter
-- un colis qui en est un : jamais montré, règle 1). 400 idées au plus.
create or replace function public.noel_mail_context(p_member bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'url', g.url, 'price', g.price, 'for', o.name))
       from public.noel_gifts g join public.noel_members o on o.id = g.owner_id
      where g.removed_at is null and g.owner_id <> p_member and public.noel_i_offer(p_member, g.id)), '[]'::jsonb),
    'lists', coalesce((select jsonb_agg(x) from (select jsonb_build_object('id', g.id, 'title', g.title, 'url', g.url, 'price', g.price, 'for', o.name) x
       from public.noel_gifts g join public.noel_members o on o.id = g.owner_id
      where g.removed_at is null and g.owner_id <> p_member and o.removed_at is null and o.has_list
        and not public.noel_i_offer(p_member, g.id)
        and not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
        and not exists (select 1 from public.noel_shares s where s.gift_id = g.id)
        and public.noel_parcel_gift_ok(p_member, g.id)
      order by g.id desc limit 400) q), '[]'::jsonb),
    'own', coalesce((select jsonb_agg(g.title) from public.noel_gifts g where g.owner_id = p_member and g.removed_at is null), '[]'::jsonb))
$$;

-- Serveur : ce qui a été lu dans UN e-mail (p_key : empreinte de l'e-mail). Fusionné avec le colis déjà connu (même numéro de suivi,
-- ou même magasin et même commande), sinon nouveau colis. Renvoie les notifications à envoyer à celui qui offre.
-- p_data : store, order, items, mode, status, place, addr, code, until, eta, carrier, number, url, at, gift (cadeau que j'offre),
-- suggest (idées des listes), own (ressemble à un cadeau de MA liste : rangé de côté, sans détail).
create or replace function public.noel_parcel_ingest(p_member bigint, p_source text, p_key text, p_data jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare d jsonb := coalesce(p_data, '{}'::jsonb); p public.noel_parcels; isnew boolean := false;
        v_store text := left(nullif(trim(d->>'store'), ''), 80); v_order text := left(nullif(trim(d->>'order'), ''), 60);
        v_num text := nullif(upper(regexp_replace(coalesce(d->>'number', ''), '\s', '', 'g')), '');
        v_url text := nullif(trim(coalesce(d->>'url', '')), '');
        v_status text := d->>'status'; v_mode text := d->>'mode'; v_gift bigint; v_sug bigint[]; v_at timestamptz;
        v_until date; v_eta date; prev_status text; prev_match text; title text; body text; who text; what text;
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
  -- Cadeau : seulement un cadeau que j'offre (pas de ma liste) ; suggestions : idées des listes que je vois (pas la mienne)
  if jsonb_typeof(d->'gift') = 'number' then
    v_gift := (d->>'gift')::bigint;
    if not public.noel_i_offer(p_member, v_gift) or exists (select 1 from public.noel_gifts g where g.id = v_gift and g.owner_id = p_member) then v_gift := null; end if;
  end if;
  select coalesce(array_agg(x), '{}') into v_sug from (
    select (e #>> '{}')::bigint x from jsonb_array_elements(case when jsonb_typeof(d->'suggest') = 'array' then d->'suggest' else '[]'::jsonb end) e
     where jsonb_typeof(e) = 'number' limit 5) s
   where public.noel_i_offer(p_member, x) or public.noel_parcel_gift_ok(p_member, x);

  -- Le colis déjà connu : même numéro de suivi, sinon même magasin et même commande (des 120 derniers jours)
  select * into p from public.noel_parcels
   where member_id = p_member and created_at > now() - interval '120 days'
     and ((v_num is not null and track_number = v_num)
       or (v_order is not null and order_ref = v_order and lower(coalesce(store, '')) = lower(coalesce(v_store, ''))))
   order by (v_num is not null and track_number = v_num) desc, updated_at desc limit 1 for update;

  if coalesce((d->>'own')::boolean, false) then
    -- Ressemble à un cadeau de ma liste : de côté, sans détail, jamais montré (règle 1)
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
      -- Un e-mail plus ancien ne fait pas reculer l'état ; « souci » remplace « en livraison » ; un nouvel envoi après un souci repart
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
      -- Rapprochement : un choix de la personne (mine, ignored) n'est jamais remplacé
      gift_id = case when match in ('mine', 'ignored') then gift_id when v_gift is not null then v_gift else gift_id end,
      match = case when match in ('mine', 'ignored', 'auto') then match when v_gift is not null then 'auto'
                   when cardinality(v_sug) > 0 then 'ask' else match end,
      suggest = case when match in ('mine', 'ignored', 'auto') or v_gift is not null then suggest
                     when cardinality(v_sug) > 0 then v_sug else suggest end,
      updated_at = now()
   where id = p.id returning * into p;
  perform public.noel_parcel_apply(p.id);

  -- Notifications : seulement à celui qui offre, et seulement pour un moment qui compte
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

-- Serveur : parmi ces empreintes d'e-mails, celles déjà lues (pour ne pas les relire avec Gemini)
create or replace function public.noel_parcel_seen(p_member bigint, p_keys text[])
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('keys', coalesce(jsonb_agg(distinct k), '[]'::jsonb))
    from public.noel_parcels p, unnest(p.msg_keys) k
   where p.member_id = p_member and p.msg_keys && p_keys and k = any(p_keys)
$$;

-- Usage du site : rien de ce qui touche aux colis (copie de 2027-01-20-noel-usage + parcel, colis, mail)
create or replace function public.noel_usage_deny(p_name text)
returns boolean language sql immutable set search_path = public as $$
  select coalesce(p_name, '') ~ '(take|release|share|settle|paid|buyer|bought|ostate|offer|track|trk|thx|thank|multi|part|undo|port|claim|merci|recu|received|parcel|colis|mail)'
$$;

revoke all on function public.noel_parcel_rank(text), public.noel_parcel_gift_ok(bigint, bigint), public.noel_parcel_apply(bigint),
  public.noel_parcels(text), public.noel_parcel_set(text, bigint, text, bigint), public.noel_mail_links(text), public.noel_mail_unlink(text, bigint),
  public.noel_mail_link_save(bigint, text, text, text, text), public.noel_mail_due(bigint), public.noel_mail_result(bigint, boolean, text, timestamptz, boolean),
  public.noel_mail_context(bigint), public.noel_parcel_ingest(bigint, text, text, jsonb), public.noel_parcel_seen(bigint, text[]), public.noel_usage_deny(text) from public, anon, authenticated;
grant execute on function public.noel_parcels(text), public.noel_parcel_set(text, bigint, text, bigint), public.noel_mail_links(text),
  public.noel_mail_unlink(text, bigint) to anon, authenticated;
grant execute on function public.noel_mail_link_save(bigint, text, text, text, text), public.noel_mail_due(bigint),
  public.noel_mail_result(bigint, boolean, text, timestamptz, boolean), public.noel_mail_context(bigint),
  public.noel_parcel_ingest(bigint, text, text, jsonb), public.noel_parcel_seen(bigint, text[]) to service_role;

notify pgrst, 'reload schema';
