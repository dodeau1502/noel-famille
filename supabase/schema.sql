-- Liste de Noël famille : état actuel complet de la base (v6 : comptes, la fin du fichier ferme les fonctions à code)
-- Les tables ne sont lisibles par personne via l'API ; tout passe par des fonctions
-- qui vérifient un code (propriétaire ou famille). Le propriétaire ne reçoit
-- jamais les informations de réservation (claimed_by, bought, paid).
-- Convention : les fonctions API renvoient du jsonb {"ok":true} ou {"error":"denied|throttled|taken|short|same_as_owner|empty|invalid"}
-- au lieu de lever une exception (sinon l'enregistrement des essais ratés serait annulé).

create extension if not exists pgcrypto with schema extensions;

create table public.noel_config (
  id int primary key default 1 check (id = 1),
  title text not null default 'Ma liste de Noël',
  owner_hash text not null,
  family_hash text not null,
  featured jsonb not null default '[]'::jsonb,                 -- sites mis en avant par le propriétaire : [{key,label}]
  order_mode text not null default 'price' check (order_mode in ('price', 'featured'))   -- ordre des prix proposé par défaut
);

create table public.noel_gifts (
  id bigint generated always as identity primary key,
  title text not null check (char_length(title) between 1 and 120),
  url text check (url is null or char_length(url) <= 500),
  note text check (note is null or char_length(note) <= 500),
  created_at timestamptz not null default now(),
  image_url text,
  price numeric,
  store text,
  offers jsonb,
  offers_at timestamptz,
  top boolean not null default false,
  rank int check (rank is null or rank between 1 and 1000),   -- classement choisi par le propriétaire (1 = en premier), identique pour tous
  gtin text check (gtin is null or gtin ~ '^[0-9]{8,14}$'),   -- code-barres lu sur la page collée
  checked_at timestamptz,                                      -- dernière relecture des pages des marchands
  pinned text[] not null default '{}',                         -- sites mis en avant sur cette fiche (clés de nom normalisées, 3 au plus)
  variant text,                                                -- version souhaitée (120 caractères au plus)
  category text,                                               -- catégorie libre (30 caractères au plus)
  cmp jsonb,                                                   -- liens de fiche {idealo, denicheur}, https, saisis à la main
  with_id bigint references public.noel_gifts(id) on delete set null -- cadeau relié : va avec un autre cadeau (aucun lien avec les réservations)
);

create table public.noel_claims (
  gift_id bigint primary key references public.noel_gifts(id) on delete cascade,
  claimed_by text not null check (char_length(claimed_by) between 1 and 40),
  claimed_at timestamptz not null default now(),
  bought boolean not null default false,
  paid numeric check (paid is null or (paid > 0 and paid < 100000))   -- prix payé, saisi par la famille, jamais renvoyé au propriétaire
);

-- Historique des prix : meilleur prix (livraison comprise si connue), au plus un point par jour ou à chaque changement.
-- Alimenté par noel_add, noel_set_offers et la fonction noel-refresh. Identique pour tous : aucun lien avec les réservations.
create table public.noel_prices (
  id bigint generated always as identity primary key,
  gift_id bigint not null references public.noel_gifts(id) on delete cascade,
  price numeric not null check (price > 0),
  store text,
  verified boolean not null default false,   -- prix lu sur la page du marchand
  at timestamptz not null default now()
);
create index noel_prices_gift_at on public.noel_prices (gift_id, at);

-- Un relevé de prix par marchand (lot O). Identique pour tous : aucun lien avec les réservations (règle 1).
create table public.noel_observations (
  id        bigint generated always as identity primary key,
  gift_id   bigint not null references public.noel_gifts(id) on delete cascade,
  mkey      text not null check (char_length(mkey) between 1 and 60),   -- nom du marchand normalisé (observe.js : mkeyOf)
  merchant  text not null check (char_length(merchant) <= 80),
  price     numeric not null check (price > 0 and price < 100000),
  shipping  numeric check (shipping is null or shipping >= 0),
  total     numeric not null check (total > 0),
  stock     text check (stock in ('in','out','pre','')),
  verified  boolean not null,                                          -- lu sur la page du marchand
  method    text not null check (method in ('page','google','dealabs','keepa','manual','mail')),
  at        timestamptz not null default now()
);
create index noel_observations_gift on public.noel_observations (gift_id, mkey, at desc);

-- Sécurité des marchands. Liste noire du propriétaire (nom normalisé + domaine) et cache de l'âge des domaines (RDAP, 30 jours).
-- Aucun lien avec les réservations. Lus uniquement par la fonction noel-preview (clé de service).
create table public.noel_blocked (
  key   text primary key,
  host  text,
  label text not null,
  at    timestamptz not null default now()
);
create table public.noel_domains (
  domain     text primary key,
  created    timestamptz,
  checked_at timestamptz not null default now()
);

-- Essais de code ratés, pour limiter les devinettes (15 par 10 minutes et par adresse)
create table public.noel_attempts (
  ip text not null,
  at timestamptz not null default now()
);
create index noel_attempts_ip_at on public.noel_attempts (ip, at);

alter table public.noel_config   enable row level security;
alter table public.noel_gifts    enable row level security;
alter table public.noel_claims   enable row level security;
alter table public.noel_attempts enable row level security;
alter table public.noel_prices   enable row level security;
alter table public.noel_blocked  enable row level security;
alter table public.noel_domains  enable row level security;
-- Aucune policy : aucun accès direct via l'API publique.
revoke all on public.noel_config, public.noel_gifts, public.noel_claims, public.noel_attempts, public.noel_prices, public.noel_blocked, public.noel_domains from anon, authenticated;

create or replace function public.noel_client_ip()
returns text language sql stable set search_path = public as $$
  select coalesce(
    nullif(nullif(current_setting('request.headers', true), '')::json ->> 'cf-connecting-ip', ''),
    nullif(trim(regexp_replace(coalesce(nullif(current_setting('request.headers', true), '')::json ->> 'x-forwarded-for', ''), '^.*,', '')), ''),
    'inconnu')
$$;

-- Pistes de prix (radar Dealabs, Keepa, Google, e-mail). Aucune donnée de réservation (règle 1).
create table if not exists public.noel_signals (
  id          bigint generated always as identity primary key,
  gift_id     bigint not null references public.noel_gifts(id) on delete cascade,
  source      text   not null check (source in ('dealabs','keepa','google','idealo','mail')),
  ext_id      text   not null check (char_length(ext_id) <= 300),     -- guid Dealabs, ASIN+date Keepa, Message-ID…
  title       text   not null check (char_length(title) <= 200),
  merchant    text   check (char_length(merchant) <= 80),
  price       numeric check (price is null or (price > 0 and price < 100000)),
  url         text   check (url is null or (url ~ '^https://' and char_length(url) <= 500)),       -- lien marchand nettoyé
  page_url    text   check (page_url is null or (page_url ~ '^https://' and char_length(page_url) <= 500)), -- page Dealabs
  conditions  jsonb  not null default '[]'::jsonb,   -- [{type, label, code?}]
  ref30       numeric,                               -- « prix le plus bas des 30 derniers jours » annoncé
  match       text   not null check (match in ('exact','strict','loose')),
  status      text   not null default 'candidate' check (status in ('candidate','accepted','rejected','expired')),
  verified    boolean not null default false,
  verified_at timestamptz,
  page_price  numeric,                               -- prix lu sur la page du marchand s'il diffère
  seen_at     timestamptz not null,                  -- date de publication à la source
  created_at  timestamptz not null default now(),
  unique (source, ext_id, gift_id)
);
create index if not exists noel_signals_gift on public.noel_signals (gift_id, status, seen_at desc);

-- Dédoublonnage des flux : chaque guid n'est traité qu'une fois (purge au-delà de 14 jours).
create table if not exists public.noel_feed_seen (
  guid    text primary key check (char_length(guid) <= 300),
  feed    text not null,
  seen_at timestamptz not null default now()
);

-- État des sources et verrou des tâches (un seul conteneur exécute une tâche donnée à un instant).
create table if not exists public.noel_sources (
  name          text primary key,              -- 'dealabs:tous', 'dealabs:hot', 'keepa', 'mail', 'google', 'refresh'
  last_ok       timestamptz,
  last_error    text check (char_length(last_error) <= 300),
  last_error_at timestamptz,
  last_item_at  timestamptz,                   -- date du plus récent élément lu
  items_last    int,
  gaps          int not null default 0,        -- trous probables détectés
  etag          text,
  last_modified text,
  backoff_until timestamptz,
  lease_until   timestamptz,
  lease_holder  text
);

-- Compteur SerpAPI (automatique et manuel, par mois de Paris).
create table if not exists public.noel_serp_usage (
  month text not null,                         -- 'YYYY-MM'
  kind  text not null check (kind in ('auto','manual')),
  n     int  not null default 0,
  primary key (month, kind)
);

alter table public.noel_gifts add column if not exists aliases text[] not null default '{}';  -- surnoms (8 au plus, 40 caractères)
alter table public.noel_gifts add column if not exists asin text check (asin is null or asin ~ '^[A-Z0-9]{10}$');
alter table public.noel_gifts add column if not exists mpn text
  check (mpn is null or (char_length(mpn) between 4 and 40 and mpn ~ '^[A-Za-z0-9][A-Za-z0-9 ./_-]*$'));   -- référence constructeur
alter table public.noel_gifts add column if not exists next_check_at timestamptz;                      -- prochaine relecture (lot P : calculée par noel-refresh/schedule.js, données publiques seulement)

alter table public.noel_observations enable row level security;
revoke all on public.noel_observations from anon, authenticated;
alter table public.noel_signals    enable row level security;
alter table public.noel_feed_seen  enable row level security;
alter table public.noel_sources    enable row level security;
alter table public.noel_serp_usage enable row level security;
revoke all on public.noel_signals, public.noel_feed_seen, public.noel_sources, public.noel_serp_usage from anon, authenticated;

create or replace function public.noel_deny(r text)
returns jsonb language sql immutable as $$
  select jsonb_build_object('error', case when r = 'throttled' then 'throttled' else 'denied' end)
$$;

create or replace function public.noel_role(p_code text)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare c public.noel_config; v_ip text := public.noel_client_ip(); n int; v text := coalesce(p_code, '');
begin
  select count(*) into n from public.noel_attempts a where a.ip = v_ip and a.at > now() - interval '10 minutes';
  if n >= 15 then return 'throttled'; end if;
  select * into c from public.noel_config where id = 1;
  if v <> '' and c.owner_hash = crypt(v, c.owner_hash) then return 'owner'; end if;
  if v <> '' and c.family_hash = crypt(v, c.family_hash) then return 'family'; end if;
  insert into public.noel_attempts(ip) values (v_ip);
  delete from public.noel_attempts where at < now() - interval '1 day';
  return null;
end $$;

create or replace function public.noel_get(p_code text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); t text; f jsonb; m text; res jsonb;
begin
  if r is null or r = 'throttled' then return public.noel_deny(r); end if;
  select title, featured, order_mode into t, f, m from public.noel_config where id = 1;
  select coalesce(jsonb_agg(
    jsonb_build_object('id', g.id, 'title', g.title, 'url', g.url, 'note', g.note,
                       'image', g.image_url, 'price', g.price, 'store', g.store,
                       'offers', g.offers, 'offers_at', g.offers_at, 'top', g.top, 'rank', g.rank,
                       'gtin', g.gtin, 'checked_at', g.checked_at, 'pinned', to_jsonb(g.pinned), 'variant', g.variant, 'category', g.category, 'cmp', g.cmp, 'with', g.with_id,
                       'aliases', to_jsonb(g.aliases), 'asin', g.asin, 'mpn', g.mpn,
                       -- Pistes de prix : MÊMES champs pour tous les rôles (aucun lien avec les réservations)
                       'signals', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'source', s.source, 'title', s.title, 'merchant', s.merchant, 'price', s.price,
                                              'url', s.url, 'page_url', s.page_url, 'conditions', s.conditions, 'ref30', s.ref30, 'verified', s.verified,
                                              'verified_at', s.verified_at, 'page_price', s.page_price, 'seen_at', s.seen_at) order by s.price nulls last, s.seen_at desc)
                                              from (select * from public.noel_signals x where x.gift_id = g.id and x.status = 'accepted'
                                                      and (x.seen_at > now() - interval '72 hours' or x.verified_at > now() - interval '24 hours')
                                                    order by x.price nulls last, x.seen_at desc limit 5) s), '[]'::jsonb),
                       -- Plus bas relevé vérifié par marchand sur 30 jours (lot O) : mêmes champs pour tous
                       'low30', coalesce((select jsonb_agg(jsonb_build_object('mkey', l.mkey, 'total', l.total, 'at', l.at))
                                              from (select distinct on (x.mkey) x.mkey, x.total, x.at from public.noel_observations x
                                                    where x.gift_id = g.id and x.verified and x.at > now() - interval '30 days'
                                                    order by x.mkey, x.total, x.at desc) l), '[]'::jsonb),
                       'history', coalesce((select jsonb_agg(jsonb_build_object('d', to_char(h.at at time zone 'Europe/Paris', 'YYYY-MM-DD'), 'p', h.price, 'v', h.verified) order by h.at)
                                              from (select * from public.noel_prices x where x.gift_id = g.id order by x.at desc limit 60) h), '[]'::jsonb))
    || case when r = 'owner' then '{}'::jsonb
            else jsonb_build_object('claimed_by', c.claimed_by, 'bought', coalesce(c.bought, false), 'paid', c.paid) end
    order by g.created_at), '[]'::jsonb)
  into res
  from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id;
  -- Le propriétaire reçoit en plus la liste des marchands qu'il a écartés (aucune donnée de réservation).
  return jsonb_build_object('role', r, 'title', t, 'gifts', res, 'display', jsonb_build_object('featured', f, 'mode', m))
    || case when r = 'owner'
            then jsonb_build_object('blocked', (select coalesce(jsonb_agg(jsonb_build_object('key', b.key, 'label', b.label) order by b.at), '[]'::jsonb) from public.noel_blocked b))
            else '{}'::jsonb end;
end $$;

-- Accès public en lecture seule : aucune donnée de réservation, aucun code requis (14 novembre).
create or replace function public.noel_public()
returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare t text; f jsonb; m text; res jsonb;
begin
  select title, featured, order_mode into t, f, m from public.noel_config where id = 1;
  select coalesce(jsonb_agg(
    jsonb_build_object('id', g.id, 'title', g.title, 'url', g.url, 'note', g.note,
                       'image', g.image_url, 'price', g.price, 'store', g.store,
                       'offers', g.offers, 'offers_at', g.offers_at, 'top', g.top, 'rank', g.rank,
                       'gtin', g.gtin, 'checked_at', g.checked_at, 'pinned', to_jsonb(g.pinned), 'variant', g.variant, 'category', g.category, 'cmp', g.cmp, 'with', g.with_id,
                       'aliases', to_jsonb(g.aliases), 'asin', g.asin, 'mpn', g.mpn,
                       -- Pistes de prix : MÊMES champs pour tous les rôles (aucun lien avec les réservations)
                       'signals', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'source', s.source, 'title', s.title, 'merchant', s.merchant, 'price', s.price,
                                              'url', s.url, 'page_url', s.page_url, 'conditions', s.conditions, 'ref30', s.ref30, 'verified', s.verified,
                                              'verified_at', s.verified_at, 'page_price', s.page_price, 'seen_at', s.seen_at) order by s.price nulls last, s.seen_at desc)
                                              from (select * from public.noel_signals x where x.gift_id = g.id and x.status = 'accepted'
                                                      and (x.seen_at > now() - interval '72 hours' or x.verified_at > now() - interval '24 hours')
                                                    order by x.price nulls last, x.seen_at desc limit 5) s), '[]'::jsonb),
                       -- Plus bas relevé vérifié par marchand sur 30 jours (lot O) : mêmes champs pour tous
                       'low30', coalesce((select jsonb_agg(jsonb_build_object('mkey', l.mkey, 'total', l.total, 'at', l.at))
                                              from (select distinct on (x.mkey) x.mkey, x.total, x.at from public.noel_observations x
                                                    where x.gift_id = g.id and x.verified and x.at > now() - interval '30 days'
                                                    order by x.mkey, x.total, x.at desc) l), '[]'::jsonb),
                       'history', coalesce((select jsonb_agg(jsonb_build_object('d', to_char(h.at at time zone 'Europe/Paris', 'YYYY-MM-DD'), 'p', h.price, 'v', h.verified) order by h.at)
                                              from (select * from public.noel_prices x where x.gift_id = g.id order by x.at desc limit 60) h), '[]'::jsonb))
    order by g.created_at), '[]'::jsonb)
  into res from public.noel_gifts g;
  return jsonb_build_object('role', 'public', 'title', t, 'gifts', res, 'display', jsonb_build_object('featured', f, 'mode', m));
end $$;

create or replace function public.noel_add(p_code text, p_title text, p_url text, p_note text, p_image text,
                                           p_price numeric, p_store text, p_offers jsonb, p_top boolean, p_gtin text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); v_id bigint; v_has boolean;
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  v_has := p_offers is not null and jsonb_typeof(p_offers) = 'array' and jsonb_array_length(p_offers) > 0;
  insert into public.noel_gifts(title, url, note, image_url, price, store, offers, offers_at, checked_at, top, gtin)
  values (trim(p_title), nullif(trim(p_url), ''), nullif(trim(p_note), ''),
          nullif(trim(p_image), ''), p_price, nullif(trim(p_store), ''),
          case when v_has then p_offers end,
          case when v_has then now() end,
          case when v_has then now() end,
          coalesce(p_top, false),
          case when p_gtin ~ '^[0-9]{8,14}$' then p_gtin end)
  returning id into v_id;
  if p_price is not null and p_price > 0 then
    insert into public.noel_prices(gift_id, price, store, verified) values (v_id, p_price, nullif(trim(p_store), ''), false);
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_remove(p_code text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  delete from public.noel_gifts where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_set_top(p_code text, p_id bigint, p_top boolean)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  update public.noel_gifts set top = coalesce(p_top, false) where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Enregistre tout le classement d'un coup : la liste d'identifiants, dans l'ordre (1er, 2e…). Les autres cadeaux n'ont plus de rang.
create or replace function public.noel_set_rank(p_code text, p_ids bigint[])
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if p_ids is null then p_ids := '{}'; end if;
  if coalesce(array_length(p_ids, 1), 0) > 1000 or (select count(distinct x) from unnest(p_ids) x) <> coalesce(array_length(p_ids, 1), 0) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_gifts set rank = null where rank is not null;
  update public.noel_gifts g set rank = o.n from unnest(p_ids) with ordinality as o(id, n) where g.id = o.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_set_offers(p_code text, p_id bigint, p_price numeric, p_store text, p_offers jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if p_offers is null or jsonb_typeof(p_offers) <> 'array' or jsonb_array_length(p_offers) = 0 then
    return jsonb_build_object('error', 'empty');
  end if;
  update public.noel_gifts
     set price = p_price, store = nullif(trim(p_store), ''), offers = p_offers, offers_at = now(), checked_at = now()
   where id = p_id;
  if found and p_price is not null and p_price > 0 then
    insert into public.noel_prices(gift_id, price, store, verified) values (p_id, p_price, nullif(trim(p_store), ''), false);
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_set_family_code(p_code text, p_new text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if p_new is null or char_length(p_new) < 12 or char_length(p_new) > 100 then return jsonb_build_object('error', 'short'); end if;
  if crypt(p_new, (select owner_hash from public.noel_config where id = 1)) = (select owner_hash from public.noel_config where id = 1) then
    return jsonb_build_object('error', 'same_as_owner');
  end if;
  update public.noel_config set family_hash = crypt(p_new, gen_salt('bf')) where id = 1;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_claim(p_code text, p_id bigint, p_name text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'family' then return public.noel_deny(r); end if;
  insert into public.noel_claims(gift_id, claimed_by) values (p_id, trim(p_name));
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
end $$;

create or replace function public.noel_unclaim(p_code text, p_id bigint, p_name text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'family' then return public.noel_deny(r); end if;
  delete from public.noel_claims where gift_id = p_id and lower(claimed_by) = lower(trim(p_name));
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_set_bought(p_code text, p_id bigint, p_name text, p_bought boolean)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'family' then return public.noel_deny(r); end if;
  update public.noel_claims set bought = coalesce(p_bought, false)
   where gift_id = p_id and lower(claimed_by) = lower(trim(p_name));
  return jsonb_build_object('ok', true);
end $$;

-- Prix payé : enregistré par la famille sur le cadeau qu'elle a pris. Jamais renvoyé au propriétaire (voir noel_get).
create or replace function public.noel_set_paid(p_code text, p_id bigint, p_name text, p_paid numeric)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'family' then return public.noel_deny(r); end if;
  if p_paid is not null and (p_paid <= 0 or p_paid >= 100000) then return jsonb_build_object('error', 'empty'); end if;
  update public.noel_claims set paid = p_paid
   where gift_id = p_id and lower(claimed_by) = lower(trim(p_name));
  return jsonb_build_object('ok', true);
end $$;

-- Modification manuelle (propriétaire) : fiche, offres, sites en avant.
create or replace function public.noel_update_gift(p_code text, p_id bigint, p_title text, p_url text, p_note text, p_image text, p_gtin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), '');
        n text := nullif(trim(coalesce(p_note, '')), ''); i text := nullif(trim(coalesce(p_image, '')), '');
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if char_length(t) < 1 or char_length(t) > 120 then return jsonb_build_object('error', 'empty'); end if;
  if u is not null and (u !~* '^https?://' or char_length(u) > 500) then return jsonb_build_object('error', 'invalid'); end if;
  if n is not null and char_length(n) > 500 then return jsonb_build_object('error', 'invalid'); end if;
  if i is not null and (i !~* '^https://' or char_length(i) > 1000) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_gifts
     set title = t, url = u, note = n, image_url = i,
         gtin = case when trim(coalesce(p_gtin, '')) ~ '^[0-9]{8,14}$' then trim(p_gtin) end
   where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Modification manuelle des offres d'une fiche (ajout, correction, retrait). Le prix et le marchand de la fiche sont recalculés.
create or replace function public.noel_edit_offers(p_code text, p_id bigint, p_offers jsonb)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  r text := public.noel_role(p_code); o jsonb; clean jsonb := '[]'::jsonb; bad boolean;
  bs text; bp numeric; bv boolean := false; l record;
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if p_offers is null or jsonb_typeof(p_offers) <> 'array' or jsonb_array_length(p_offers) > 12 then return jsonb_build_object('error', 'invalid'); end if;
  for o in select * from jsonb_array_elements(p_offers) loop
    bad := jsonb_typeof(o) <> 'object'
       or char_length(trim(coalesce(o->>'store', ''))) not between 1 and 60
       or case when coalesce(o->>'price', '') ~ '^[0-9]{1,5}(\.[0-9]{1,2})?$' then (o->>'price')::numeric <= 0 else true end
       or coalesce(o->>'url', '') !~* '^https://' or char_length(o->>'url') > 500
       or (o->>'shipping' is not null and o->>'shipping' !~ '^[0-9]{1,3}(\.[0-9]{1,2})?$');
    if bad then return jsonb_build_object('error', 'invalid'); end if;
    clean := clean || jsonb_build_array(jsonb_build_object(
      'store', trim(o->>'store'), 'price', (o->>'price')::numeric, 'url', o->>'url',
      'shipping', case when o->>'shipping' is not null then (o->>'shipping')::numeric end,
      'verified', coalesce(o->>'verified', '') = 'true',
      'at', case when coalesce(o->>'at', '') ~ '^[0-9T:.+Z-]{10,40}$' then o->>'at' end,
      'stock', case when o->>'stock' in ('in', 'out', 'pre') then o->>'stock' else '' end,
      'via', case when o->>'via' in ('google', 'page', 'manual') then o->>'via' else '' end,
      'trust', case when jsonb_typeof(o->'trust') = 'object' then o->'trust' end));
  end loop;
  select x->>'store', (x->>'price')::numeric + coalesce((x->>'shipping')::numeric, 0), (x->>'verified')::boolean into bs, bp, bv
    from jsonb_array_elements(clean) x where x->>'stock' <> 'out'
   order by (coalesce(x->'trust'->>'l', '') = 'caution'), (x->>'price')::numeric + coalesce((x->>'shipping')::numeric, 0) limit 1;
  update public.noel_gifts
     set offers = case when jsonb_array_length(clean) = 0 then null else clean end,
         offers_at = case when jsonb_array_length(clean) = 0 then null else now() end,
         price = bp, store = bs
   where id = p_id;
  if found and bp is not null then
    select price, at into l from public.noel_prices where gift_id = p_id order by at desc limit 1;
    if l.price is null or l.price <> bp or l.at < now() - interval '20 hours' then
      insert into public.noel_prices(gift_id, price, store, verified) values (p_id, bp, bs, coalesce(bv, false));
    end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Sites mis en avant sur une fiche (3 au plus, clés de nom normalisées)
-- Version souhaitée, catégorie et liens de fiche idealo / Le Dénicheur (propriétaire seulement ; aucun lien avec les réservations)
create or replace function public.noel_set_extras(p_code text, p_id bigint, p_variant text, p_category text, p_idealo text, p_denicheur text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); v text := nullif(trim(coalesce(p_variant, '')), ''); c text := nullif(trim(coalesce(p_category, '')), '');
        i text := nullif(trim(coalesce(p_idealo, '')), ''); d text := nullif(trim(coalesce(p_denicheur, '')), ''); cm jsonb := '{}'::jsonb;
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if v is not null and char_length(v) > 120 then return jsonb_build_object('error', 'invalid'); end if;
  if c is not null and char_length(c) > 30 then return jsonb_build_object('error', 'invalid'); end if;
  if i is not null and (char_length(i) > 500 or i !~* '^https://(www\.)?idealo\.[a-z]{2,3}/') then return jsonb_build_object('error', 'invalid'); end if;
  if d is not null and (char_length(d) > 500 or d !~* '^https://(www\.)?ledenicheur\.fr/') then return jsonb_build_object('error', 'invalid'); end if;
  if i is not null then cm := cm || jsonb_build_object('idealo', i); end if;
  if d is not null then cm := cm || jsonb_build_object('denicheur', d); end if;
  update public.noel_gifts set variant = v, category = c, cmp = case when cm = '{}'::jsonb then null else cm end where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Cadeau relié (« Va avec ») : propriétaire seulement, public, aucun lien avec les réservations
create or replace function public.noel_set_with(p_code text, p_id bigint, p_with bigint)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if p_with is not null and (p_with = p_id or not exists (select 1 from public.noel_gifts where id = p_with)) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_gifts set with_id = p_with where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_set_pinned(p_code text, p_id bigint, p_keys text[])
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); k text; ks text[] := '{}';
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  foreach k in array coalesce(p_keys, '{}') loop
    if k !~ '^[a-z0-9]{1,60}$' then return jsonb_build_object('error', 'invalid'); end if;
    if not (k = any(ks)) then ks := ks || k; end if;
  end loop;
  if coalesce(array_length(ks, 1), 0) > 3 then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_gifts set pinned = ks where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Affichage commun à toute la famille : sites favoris du propriétaire et ordre par défaut (« price » ou « featured »)
create or replace function public.noel_set_display(p_code text, p_featured jsonb, p_mode text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); f jsonb := '[]'::jsonb; x jsonb; k text;
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if p_mode is null or p_mode not in ('price', 'featured') then return jsonb_build_object('error', 'invalid'); end if;
  if p_featured is null or jsonb_typeof(p_featured) <> 'array' or jsonb_array_length(p_featured) > 10 then return jsonb_build_object('error', 'invalid'); end if;
  for x in select * from jsonb_array_elements(p_featured) loop
    k := public.noel_key(x->>'label');
    if jsonb_typeof(x) <> 'object' or k = '' or char_length(x->>'label') > 60 then return jsonb_build_object('error', 'invalid'); end if;
    f := f || jsonb_build_array(jsonb_build_object('key', k, 'label', trim(x->>'label')));
  end loop;
  update public.noel_config set featured = f, order_mode = p_mode where id = 1;
  return jsonb_build_object('ok', true);
end $$;

-- Sécurité des marchands : le propriétaire écarte un marchand (par nom normalisé et domaine) ; il disparaît des offres déjà enregistrées
-- (toutes les fiches, de la même façon) et n'est plus proposé. Ne touche jamais aux réservations.
create or replace function public.noel_key(p text)
returns text language sql immutable set search_path = public as $$
  select regexp_replace(translate(lower(coalesce(p, '')), 'àâäáãåéèêëíìîïóòôöõúùûüýÿçñ', 'aaaaaaeeeeiiiiooooouuuuyycn'), '[^a-z0-9]', '', 'g')
$$;

create or replace function public.noel_block_merchant(p_code text, p_name text, p_host text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  r text := public.noel_role(p_code);
  k text := public.noel_key(p_name);
  h text := lower(coalesce(nullif(trim(p_host), ''), ''));
  g record; nv jsonb; bs text; bp numeric;
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if k = '' then return jsonb_build_object('error', 'empty'); end if;
  if h !~ '^[a-z0-9.-]{0,100}$' or h like 'www.google.%' then h := ''; end if;
  h := regexp_replace(h, '^www\.', '');
  insert into public.noel_blocked(key, host, label) values (k, nullif(h, ''), left(trim(p_name), 60))
  on conflict (key) do update set host = coalesce(excluded.host, public.noel_blocked.host);
  -- Retire ce marchand des offres déjà enregistrées (toutes les fiches, de la même façon)
  for g in select id, offers from public.noel_gifts where offers is not null and jsonb_typeof(offers) = 'array' loop
    select coalesce(jsonb_agg(o), '[]'::jsonb) into nv from jsonb_array_elements(g.offers) o
     where not (public.noel_key(o->>'store') = k
                or (h <> '' and regexp_replace(coalesce(substring(o->>'url' from '^https?://([^/:?#]+)'), ''), '^www\.', '') ~ ('(^|\.)' || replace(h, '.', '\.') || '$')));
    if jsonb_array_length(nv) <> jsonb_array_length(g.offers) then
      bs := null; bp := null;
      select o->>'store', (o->>'price')::numeric + coalesce((o->>'shipping')::numeric, 0) into bs, bp
        from jsonb_array_elements(nv) o where coalesce(o->>'stock', '') <> 'out'
        order by (o->>'price')::numeric + coalesce((o->>'shipping')::numeric, 0) limit 1;
      update public.noel_gifts
         set offers = case when jsonb_array_length(nv) = 0 then null else nv end, price = bp, store = bs
       where id = g.id;
    end if;
  end loop;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_unblock_merchant(p_code text, p_key text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  delete from public.noel_blocked where key = p_key;
  return jsonb_build_object('ok', true);
end $$;

-- Verrou d'une tâche planifiée : vrai si ce conteneur peut l'exécuter (service_role seulement).
create or replace function public.noel_job_lease(p_name text, p_seconds int, p_holder text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare n int;
begin
  if coalesce(p_name, '') = '' or char_length(p_name) > 60 or coalesce(p_holder, '') = '' or char_length(p_holder) > 100 then return false; end if;
  insert into public.noel_sources(name) values (p_name) on conflict (name) do nothing;
  update public.noel_sources
     set lease_until = now() + make_interval(secs => greatest(1, least(coalesce(p_seconds, 60), 7200))), lease_holder = p_holder
   where name = p_name and (lease_until is null or lease_until < now() or lease_holder = p_holder);
  get diagnostics n = row_count;
  return n > 0;
end $$;

-- Le propriétaire accepte ou refuse une piste « à confirmer ».
create or replace function public.noel_signal_decide(p_code text, p_id bigint, p_accept boolean)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code);
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  update public.noel_signals set status = case when coalesce(p_accept, false) then 'accepted' else 'rejected' end
   where id = p_id and status = 'candidate';
  return jsonb_build_object('ok', true);
end $$;

-- Surnoms d'un cadeau (8 au plus, 2 à 40 caractères) : ils servent seulement à reconnaître les promotions.
create or replace function public.noel_set_aliases(p_code text, p_id bigint, p_aliases text[])
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); a text[];
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  select coalesce(array_agg(d.t order by d.o), '{}') into a
    from (select min(s.t) as t, min(s.o) as o
            from (select left(regexp_replace(trim(u.v), '\s+', ' ', 'g'), 40) as t, u.o
                    from unnest(coalesce(p_aliases, '{}')) with ordinality as u(v, o)) s
           where char_length(s.t) >= 2 group by lower(s.t)) d;
  if coalesce(array_length(a, 1), 0) > 8 then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_gifts set aliases = a where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Référence Amazon (ASIN) saisie à la main ; null ou vide pour l'effacer.
create or replace function public.noel_set_asin(p_code text, p_id bigint, p_asin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); a text := upper(trim(coalesce(p_asin, '')));
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if a <> '' and a !~ '^[A-Z0-9]{10}$' then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_gifts set asin = nullif(a, '') where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- Référence constructeur (MPN) saisie à la main ; vide pour l'effacer.
create or replace function public.noel_set_mpn(p_code text, p_id bigint, p_mpn text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); m text := trim(coalesce(p_mpn, ''));
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  if m <> '' and (char_length(m) not between 4 and 40 or m !~ '^[A-Za-z0-9][A-Za-z0-9 ./_-]*$') then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_gifts set mpn = nullif(m, '') where id = p_id;
  return jsonb_build_object('ok', true);
end $$;

-- État des sources et pistes « à confirmer » (propriétaire seulement). Aucune donnée de réservation.
create or replace function public.noel_status(p_code text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_code); mo text := to_char(now() at time zone 'Europe/Paris', 'YYYY-MM');
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  return jsonb_build_object(
    'sources', coalesce((select jsonb_agg(jsonb_build_object('name', s.name, 'last_ok', s.last_ok, 'last_error', s.last_error, 'last_error_at', s.last_error_at,
                          'last_item_at', s.last_item_at, 'items_last', s.items_last, 'gaps', s.gaps, 'backoff_until', s.backoff_until) order by s.name)
                           from public.noel_sources s), '[]'::jsonb),
    'candidates', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'gift_id', c.gift_id, 'gift', g.title, 'source', c.source, 'title', c.title, 'merchant', c.merchant,
                          'price', c.price, 'url', c.url, 'page_url', c.page_url, 'conditions', c.conditions, 'seen_at', c.seen_at) order by c.seen_at desc)
                           from (select * from public.noel_signals where status = 'candidate' order by seen_at desc limit 50) c
                           join public.noel_gifts g on g.id = c.gift_id), '[]'::jsonb),
    'serp', jsonb_build_object('month', mo,
                               'auto', coalesce((select n from public.noel_serp_usage where month = mo and kind = 'auto'), 0),
                               'manual', coalesce((select n from public.noel_serp_usage where month = mo and kind = 'manual'), 0)));
end $$;

-- Nettoyage quotidien (service_role seulement, appelé par le planificateur du serveur).
create or replace function public.noel_radar_purge()
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from public.noel_feed_seen where seen_at < now() - interval '14 days';
  delete from public.noel_observations where at < now() - interval '180 days';
  update public.noel_signals set status = 'expired' where status = 'candidate' and created_at < now() - interval '7 days';
  delete from public.noel_signals where status in ('rejected', 'expired') and created_at < now() - interval '60 days';
  return jsonb_build_object('ok', true);
end $$;

-- Compteur SerpAPI atomique (service_role seulement). p_cap : plafond du mois pour ce type (balayage automatique) ; null = pas de plafond (actions manuelles).
create or replace function public.noel_serp_bump(p_kind text, p_cap int default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare mo text := to_char(now() at time zone 'Europe/Paris', 'YYYY-MM'); v int;
begin
  if p_kind not in ('auto', 'manual') then return jsonb_build_object('ok', false, 'error', 'invalid'); end if;
  insert into public.noel_serp_usage(month, kind, n) values (mo, p_kind, 0) on conflict (month, kind) do nothing;
  update public.noel_serp_usage set n = n + 1 where month = mo and kind = p_kind and (p_cap is null or n < p_cap) returning n into v;
  if v is null then return jsonb_build_object('ok', false, 'error', 'cap'); end if;
  return jsonb_build_object('ok', true, 'n', v);
end $$;

-- Fonctions internes : jamais appelables depuis l'API publique
revoke all on function public.noel_role(text), public.noel_deny(text), public.noel_client_ip() from public, anon, authenticated;

-- Fonctions de l'API
revoke all on function
  public.noel_get(text),
  public.noel_add(text,text,text,text,text,numeric,text,jsonb,boolean,text),
  public.noel_remove(text,bigint),
  public.noel_set_top(text,bigint,boolean),
  public.noel_set_offers(text,bigint,numeric,text,jsonb),
  public.noel_set_family_code(text,text),
  public.noel_claim(text,bigint,text),
  public.noel_unclaim(text,bigint,text),
  public.noel_set_bought(text,bigint,text,boolean),
  public.noel_set_paid(text,bigint,text,numeric),
  public.noel_block_merchant(text,text,text),
  public.noel_unblock_merchant(text,text),
  public.noel_update_gift(text,bigint,text,text,text,text,text),
  public.noel_edit_offers(text,bigint,jsonb),
  public.noel_set_pinned(text,bigint,text[]),
  public.noel_set_extras(text,bigint,text,text,text,text),
  public.noel_set_with(text,bigint,bigint),
  public.noel_set_rank(text,bigint[]),
  public.noel_set_display(text,jsonb,text),
  public.noel_public()
from public;
grant execute on function
  public.noel_get(text),
  public.noel_add(text,text,text,text,text,numeric,text,jsonb,boolean,text),
  public.noel_remove(text,bigint),
  public.noel_set_top(text,bigint,boolean),
  public.noel_set_offers(text,bigint,numeric,text,jsonb),
  public.noel_set_family_code(text,text),
  public.noel_claim(text,bigint,text),
  public.noel_unclaim(text,bigint,text),
  public.noel_set_bought(text,bigint,text,boolean),
  public.noel_set_paid(text,bigint,text,numeric),
  public.noel_block_merchant(text,text,text),
  public.noel_unblock_merchant(text,text),
  public.noel_update_gift(text,bigint,text,text,text,text,text),
  public.noel_edit_offers(text,bigint,jsonb),
  public.noel_set_pinned(text,bigint,text[]),
  public.noel_set_extras(text,bigint,text,text,text,text),
  public.noel_set_with(text,bigint,bigint),
  public.noel_set_rank(text,bigint[]),
  public.noel_set_display(text,jsonb,text),
  public.noel_public()
to anon, authenticated;

revoke all on function public.noel_signal_decide(text,bigint,boolean), public.noel_set_aliases(text,bigint,text[]), public.noel_set_asin(text,bigint,text),
  public.noel_set_mpn(text,bigint,text), public.noel_status(text) from public;
grant execute on function public.noel_signal_decide(text,bigint,boolean), public.noel_set_aliases(text,bigint,text[]), public.noel_set_asin(text,bigint,text),
  public.noel_set_mpn(text,bigint,text), public.noel_status(text) to anon, authenticated;
-- Jamais appelables depuis l'API publique : réservées à service_role (droits accordés dans deploy/db/03-droits.sql)
revoke all on function public.noel_job_lease(text,int,text), public.noel_radar_purge() from public, anon, authenticated;
revoke all on function public.noel_serp_bump(text,int) from public, anon, authenticated;

-- Initialisation (remplacer les deux codes par des phrases longues, différentes l'une de l'autre).
-- Ne jamais écrire les vrais codes dans le dépôt :
-- insert into public.noel_config(title, owner_hash, family_hash)
-- values ('Liste de Noël de Dorian',
--         extensions.crypt('CODE_PROPRIETAIRE', extensions.gen_salt('bf')),
--         extensions.crypt('CODE_FAMILLE',      extensions.gen_salt('bf')));

-- NOTE VPS (novembre 2026) : sur le VPS, pg_cron / pg_net ne sont pas installés (les scripts deploy/db et restore-test les retirent)
-- et le relevé est une tâche planifiée Coolify (`price-refresh`). Le bloc ci-dessous ne sert plus qu'à l'historique de l'ancien hébergement Supabase.
-- Relevé automatique gratuit des prix : toutes les 2 heures, la fonction noel-refresh relit les pages des marchands de 3 fiches au plus
-- (celles dont la dernière lecture est la plus ancienne). Elle ne lit jamais les réservations : toutes les fiches sont traitées de la même façon.
-- Aucune recherche SerpAPI n'est utilisée. La clé « anon » (publique) est celle de index.html ; ne pas la remplacer par une clé secrète.
create extension if not exists pg_cron;
create extension if not exists pg_net;
-- select cron.schedule('noel-refresh', '17 */2 * * *', $job$
--   select net.http_post(
--     url := 'https://pegojglksepcfvispcrs.supabase.co/functions/v1/noel-refresh',
--     headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', 'CLE_ANON_PUBLIQUE', 'Authorization', 'Bearer CLE_ANON_PUBLIQUE'),
--     body := '{"cron":true}'::jsonb) $job$);

-- 29 novembre 2026 : un compte (identifiant + code à 4 chiffres) et une liste par membre de la famille, rangés en groupes.
-- À appliquer en tant que noel_owner (`set role noel_owner;`, psql --single-transaction), après un pg_dump -Fc, d'abord sur noel-dev-db.
-- Les anciennes fonctions à code (noel_get, noel_public, noel_claim…) ne sont plus appelables depuis l'API publique : leur code reste en base.
-- Puis le propriétaire ouvre la page à l'adresse « #installation » et saisit son ancien code propriétaire (noel_setup, une seule fois).
--
-- Règle 1 : personne ne reçoit la moindre information de réservation sur SA PROPRE liste (ni champ, ni compteur, ni ordre).
-- Code oublié : seul l'administrateur peut réinitialiser (48 h pour choisir le nouveau). Limite assumée : l'administrateur pourrait
-- entrer dans un compte (ou en créer un faux) et voir qui a pris ses propres cadeaux.

create table public.noel_members (
  id bigint generated always as identity primary key,
  name text not null check (char_length(name) between 1 and 40),
  login text not null unique check (char_length(login) between 2 and 30),   -- normalisé par noel_login_key
  pin_hash text,                                  -- null tant que le compte n'est pas activé
  invite_hash text,                               -- empreinte du lien d'activation (usage unique)
  reset_until timestamptz,                        -- réinitialisation : le membre choisit un nouveau code avant cette date
  is_admin boolean not null default false,
  fails int not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now()
);

create table public.noel_sessions (
  token_hash text primary key,
  member_id bigint not null references public.noel_members(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table public.noel_groups (
  id bigint generated always as identity primary key,
  name text not null unique check (char_length(name) between 1 and 40)
);

create table public.noel_group_members (
  group_id bigint not null references public.noel_groups(id) on delete cascade,
  member_id bigint not null references public.noel_members(id) on delete cascade,
  primary key (group_id, member_id)
);

alter table public.noel_gifts add column owner_id bigint references public.noel_members(id) on delete cascade;
-- Un cadeau retiré reste en base : celui qui l'avait pris doit le savoir, et son propriétaire ne doit pas pouvoir le déduire.
alter table public.noel_gifts add column removed_at timestamptz;
create index noel_gifts_owner on public.noel_gifts (owner_id);
alter table public.noel_claims add column member_id bigint references public.noel_members(id) on delete cascade;
alter table public.noel_gifts add column size text check (size is null or char_length(size) <= 80);
alter table public.noel_gifts add column color text check (color is null or char_length(color) <= 80);
alter table public.noel_gifts add column changed_at timestamptz;     -- dernière modification de ce qu'il faut acheter
-- Les adresses de produit dépassent souvent 500 caractères
alter table public.noel_gifts drop constraint if exists noel_gifts_url_check;
alter table public.noel_gifts add constraint noel_gifts_url_check check (url is null or char_length(url) <= 2000);

-- Participations à plusieurs. Mêmes règles que noel_claims : jamais lues pour la liste de leur propriétaire.
create table public.noel_shares (
  gift_id bigint not null references public.noel_gifts(id) on delete cascade,
  member_id bigint not null references public.noel_members(id) on delete cascade,
  amount numeric not null check (amount > 0 and amount < 100000),
  created_at timestamptz not null default now(),
  primary key (gift_id, member_id)
);

alter table public.noel_members       enable row level security;
alter table public.noel_sessions      enable row level security;
alter table public.noel_groups        enable row level security;
alter table public.noel_group_members enable row level security;
alter table public.noel_shares        enable row level security;
revoke all on public.noel_members, public.noel_sessions, public.noel_groups, public.noel_group_members, public.noel_shares from anon, authenticated;

---------------------------------------------------------------------------
-- Fonctions internes (jamais appelables depuis l'API publique)
---------------------------------------------------------------------------

-- « Zoé » = « zoe » = « ZOÉ »
create or replace function public.noel_login_key(p text)
returns text language sql immutable set search_path = public as $$
  select regexp_replace(translate(lower(trim(coalesce(p, ''))), 'àâäáãçéèêëíìîïñóòôöõúùûüýÿ', 'aaaaaceeeeiiiinooooouuuuyy'), '[^a-z0-9]', '', 'g')
$$;

create or replace function public.noel_hash(p text)
returns text language sql immutable set search_path = public, extensions as $$
  select encode(digest(coalesce(p, ''), 'sha256'), 'hex')
$$;

create or replace function public.noel_throttled()
returns boolean language sql security definer set search_path = public as $$
  select count(*) >= 15 from public.noel_attempts where ip = public.noel_client_ip() and at > now() - interval '10 minutes'
$$;

create or replace function public.noel_fail()
returns void language plpgsql security definer set search_path = public as $$
begin
  insert into public.noel_attempts(ip) values (public.noel_client_ip());
  delete from public.noel_attempts where at < now() - interval '1 day';
end $$;

create or replace function public.noel_new_session(p_member bigint)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v text := encode(gen_random_bytes(32), 'hex');
begin
  insert into public.noel_sessions(token_hash, member_id) values (public.noel_hash(v), p_member);
  return v;
end $$;

-- Membre de la session, ou null. Un jeton fait 256 bits : pas de limite d'essais à tenir ici.
create or replace function public.noel_auth(p_token text)
returns public.noel_members language sql stable security definer set search_path = public as $$
  select m.* from public.noel_sessions s join public.noel_members m on m.id = s.member_id
   where s.token_hash = public.noel_hash(p_token)
$$;

-- Un membre voit sa liste et celles des membres qui partagent au moins un groupe avec lui.
create or replace function public.noel_sees(p_me bigint, p_other bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select p_me = p_other or exists (
    select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
     where a.member_id = p_me and b.member_id = p_other)
$$;

-- Les réservations d'avant les comptes sont au prénom : elles sont rattachées au compte du même prénom (jamais sur sa propre liste).
create or replace function public.noel_attach_claims(p_member bigint, p_name text)
returns void language sql security definer set search_path = public as $$
  update public.noel_claims c set member_id = p_member
    from public.noel_gifts g
   where g.id = c.gift_id and g.owner_id is distinct from p_member and c.member_id is null
     and public.noel_login_key(c.claimed_by) = public.noel_login_key(p_name)
$$;

---------------------------------------------------------------------------
-- Installation, activation, connexion
---------------------------------------------------------------------------

create or replace function public.noel_invite_new(p_member bigint)
returns text language plpgsql security definer set search_path = public, extensions as $$
declare v text := encode(gen_random_bytes(16), 'hex');
begin
  update public.noel_members set invite_hash = public.noel_hash(v) where id = p_member and pin_hash is null and reset_until is null;
  return v;
end $$;

-- L'ancien code propriétaire crée le compte administrateur et lui donne les cadeaux existants.
-- Relancée plus tard, la fonction sert à l'administrateur qui a oublié son code (même compte, nouveau lien).
create or replace function public.noel_setup(p_owner_code text, p_name text, p_login text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare r text := public.noel_role(p_owner_code); v_name text := trim(coalesce(p_name, ''));
        v_login text := public.noel_login_key(p_login); v_id bigint; v_group bigint;
begin
  if r is distinct from 'owner' then return public.noel_deny(r); end if;
  select id into v_id from public.noel_members where is_admin and pin_hash is not null;
  if v_id is not null then
    update public.noel_members set pin_hash = null, reset_until = null, fails = 0, locked_until = null where id = v_id;
    delete from public.noel_sessions where member_id = v_id;
    return jsonb_build_object('ok', true, 'invite', public.noel_invite_new(v_id));
  end if;
  if char_length(v_name) not between 1 and 40 or char_length(v_login) not between 2 and 30 then return jsonb_build_object('error', 'invalid'); end if;
  select id into v_id from public.noel_members where is_admin;
  if v_id is null then
    insert into public.noel_members(name, login, is_admin) values (v_name, v_login, true) returning id into v_id;
    insert into public.noel_groups(name) values ('Famille') returning id into v_group;
    insert into public.noel_group_members(group_id, member_id) values (v_group, v_id);
    -- Cadeaux existants : lien du magasin le moins cher quand la fiche n'en avait pas
    update public.noel_gifts g set url = (
        select o ->> 'url' from jsonb_array_elements(g.offers) o
         where o ->> 'url' ~ '^https://' and char_length(o ->> 'url') <= 2000 and o ->> 'price' ~ '^[0-9]+(\.[0-9]+)?$'
         order by (o ->> 'price')::numeric limit 1)
     where g.url is null and jsonb_typeof(g.offers) = 'array';
    update public.noel_gifts set owner_id = v_id where owner_id is null;
  else
    update public.noel_members set name = v_name, login = v_login where id = v_id;
  end if;
  return jsonb_build_object('ok', true, 'invite', public.noel_invite_new(v_id));
end $$;

create or replace function public.noel_invite_info(p_invite text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  select * into m from public.noel_members where invite_hash = public.noel_hash(p_invite) and pin_hash is null;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'used'); end if;
  return jsonb_build_object('ok', true, 'name', m.name, 'login', m.login);
end $$;

create or replace function public.noel_activate(p_invite text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'invalid'); end if;
  select * into m from public.noel_members where invite_hash = public.noel_hash(p_invite) and pin_hash is null for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'used'); end if;
  update public.noel_members set pin_hash = crypt(p_pin, gen_salt('bf')), invite_hash = null where id = m.id;
  perform public.noel_attach_claims(m.id, m.name);
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;

create or replace function public.noel_wrong_pin(p_member bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.noel_fail();
  update public.noel_members set fails = fails + 1,
    locked_until = case when (fails + 1) % 5 <> 0 then null
                        when fails + 1 = 5 then now() + interval '15 minutes'
                        when fails + 1 = 10 then now() + interval '1 hour'
                        else now() + interval '24 hours' end
   where id = p_member;
end $$;

-- Code à 4 chiffres : 5 erreurs bloquent le compte 15 minutes, 10 une heure, ensuite 24 heures toutes les 5 erreurs.
create or replace function public.noel_login(p_login text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  select * into m from public.noel_members where login = public.noel_login_key(p_login) and (pin_hash is not null or reset_until > now()) for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'denied'); end if;
  -- Réinitialisation lancée par l'administrateur : la page propose de choisir un nouveau code
  if m.pin_hash is null then return jsonb_build_object('reset', true, 'name', m.name, 'login', m.login); end if;
  if coalesce(p_pin, '') = '' then return jsonb_build_object('error', 'pin'); end if;
  if m.locked_until > now() then return jsonb_build_object('error', 'locked'); end if;
  if m.pin_hash <> crypt(p_pin, m.pin_hash) then
    perform public.noel_wrong_pin(m.id);
    return jsonb_build_object('error', 'denied');
  end if;
  update public.noel_members set fails = 0, locked_until = null where id = m.id;
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;

create or replace function public.noel_reset_choose(p_login text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'invalid'); end if;
  select * into m from public.noel_members where login = public.noel_login_key(p_login) and pin_hash is null and reset_until > now() for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set pin_hash = crypt(p_pin, gen_salt('bf')), reset_until = null, fails = 0, locked_until = null where id = m.id;
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;

-- Changer son propre code : les autres appareils sont déconnectés.
create or replace function public.noel_change_pin(p_token text, p_old text, p_new text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_new is null or p_new !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'invalid'); end if;
  if me.locked_until > now() then return jsonb_build_object('error', 'locked'); end if;
  if me.pin_hash is null or me.pin_hash <> crypt(coalesce(p_old, ''), me.pin_hash) then
    perform public.noel_wrong_pin(me.id);
    return jsonb_build_object('error', 'oldpin');
  end if;
  update public.noel_members set pin_hash = crypt(p_new, gen_salt('bf')), fails = 0, locked_until = null where id = me.id;
  delete from public.noel_sessions where member_id = me.id and token_hash <> public.noel_hash(p_token);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_logout(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  delete from public.noel_sessions where token_hash = public.noel_hash(p_token);
  return jsonb_build_object('ok', true);
end $$;

-- Réservations faites sur cet appareil avant les comptes (prénom mémorisé ou jeton anonyme)
create or replace function public.noel_adopt(p_token text, p_old text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(trim(coalesce(p_old, ''))) between 1 and 40 then perform public.noel_attach_claims(me.id, p_old); end if;
  return jsonb_build_object('ok', true);
end $$;

---------------------------------------------------------------------------
-- Listes
---------------------------------------------------------------------------

-- Menu : les membres par groupe, et « ce que j'offre » (jamais rien sur ma propre liste).
create or replace function public.noel_home(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null)),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount,
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, false, s.amount from public.noel_shares s where s.member_id = me.id) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id), '[]'::jsonb));
end $$;

create or replace function public.noel_list(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top,
             'taken', c.gift_id is not null,
             'mine', coalesce(c.member_id = me.id, false),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end),
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name), 'mine', v_mine, 'gifts', res);
end $$;

-- p_id null : ajout ; sinon modification d'un cadeau de MA liste.
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    if (select count(*) from public.noel_gifts where owner_id = me.id and removed_at is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top)
    values (me.id, t, u, z, k, n, i, p_price, s, coalesce(p_top, false));
  else
    select * into prev from public.noel_gifts where id = p_id and owner_id = me.id and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false),
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Toujours le même geste, qu'il soit réservé ou non : le propriétaire ne peut rien en déduire.
create or replace function public.noel_gift_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts set removed_at = now() where id = p_id and owner_id = me.id and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_take(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- verrou sur la fiche : « je l'offre » et « je participe » ne peuvent pas se croiser
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  -- Sa propre liste : même réponse pour un cadeau libre ou pris
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id) then
    return jsonb_build_object('error', 'denied');
  end if;
  if exists (select 1 from public.noel_shares where gift_id = p_gift) then return jsonb_build_object('error', 'shared'); end if;
  insert into public.noel_claims(gift_id, claimed_by, member_id) values (p_gift, me.name, me.id);
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
end $$;

-- Participer avec un montant (ou le changer).
create or replace function public.noel_share(p_token text, p_gift bigint, p_amount numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id) then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_amount is null or p_amount < 1 or p_amount >= 100000 then return jsonb_build_object('error', 'invalid'); end if;
  if exists (select 1 from public.noel_claims where gift_id = p_gift) then return jsonb_build_object('error', 'taken'); end if;
  insert into public.noel_shares(gift_id, member_id, amount) values (p_gift, me.id, round(p_amount, 2))
    on conflict (gift_id, member_id) do update set amount = excluded.amount;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_release(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_bought(p_token text, p_gift bigint, p_bought boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_claims set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id;
  return jsonb_build_object('ok', true);
end $$;

---------------------------------------------------------------------------
-- Administration (membres et groupes ; aucune donnée de réservation)
---------------------------------------------------------------------------

create or replace function public.noel_is_admin(p_token text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((public.noel_auth(p_token)).is_admin, false)
$$;

create or replace function public.noel_admin(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'login', m.login, 'admin', m.is_admin,
        'active', m.pin_hash is not null,
        'reset', case when m.reset_until is null then null when m.reset_until > now() then 'pending' else 'expired' end,
        'groups', coalesce((select jsonb_agg(x.group_id) from public.noel_group_members x where x.member_id = m.id), '[]'::jsonb)) order by m.name)
      from public.noel_members m), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name) order by gr.name) from public.noel_groups gr), '[]'::jsonb));
end $$;

create or replace function public.noel_admin_member_add(p_token text, p_name text, p_login text, p_groups bigint[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_name text := trim(coalesce(p_name, '')); v_login text := public.noel_login_key(p_login); v_id bigint;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if char_length(v_name) not between 1 and 40 or char_length(v_login) not between 2 and 30 then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_members(name, login) values (v_name, v_login) returning id into v_id;
  insert into public.noel_group_members(group_id, member_id) select id, v_id from public.noel_groups where id = any(coalesce(p_groups, '{}'));
  return jsonb_build_object('ok', true, 'login', v_login, 'invite', public.noel_invite_new(v_id));
exception when unique_violation then
  return jsonb_build_object('error', 'exists');
end $$;

-- Code oublié : le compte est déconnecté partout et le membre a 48 heures pour choisir un nouveau code en entrant son identifiant.
create or replace function public.noel_admin_reset(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set pin_hash = null, invite_hash = null, reset_until = now() + interval '48 hours', fails = 0, locked_until = null
   where id = p_member and not is_admin and (pin_hash is not null or reset_until is not null);
  if not found then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_sessions where member_id = p_member;
  return jsonb_build_object('ok', true);
end $$;

-- Nouveau lien d'activation, seulement pour un compte jamais activé.
create or replace function public.noel_admin_invite(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = p_member and pin_hash is null and reset_until is null) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true, 'invite', public.noel_invite_new(p_member));
end $$;

create or replace function public.noel_admin_member_groups(p_token text, p_member bigint, p_groups bigint[])
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = p_member) then return jsonb_build_object('error', 'invalid'); end if;
  delete from public.noel_group_members where member_id = p_member;
  insert into public.noel_group_members(group_id, member_id) select id, p_member from public.noel_groups where id = any(coalesce(p_groups, '{}'));
  return jsonb_build_object('ok', true);
end $$;

-- Supprime le compte, sa liste et ce qu'il avait pris. Jamais un administrateur.
create or replace function public.noel_admin_member_remove(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_members where id = p_member and not is_admin;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_admin_group_add(p_token text, p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v text := trim(coalesce(p_name, ''));
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if char_length(v) not between 1 and 40 then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_groups(name) values (v);
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'exists');
end $$;

create or replace function public.noel_admin_group_remove(p_token text, p_group bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_groups where id = p_group;
  return jsonb_build_object('ok', true);
end $$;

---------------------------------------------------------------------------
-- Droits
---------------------------------------------------------------------------

-- Anciennes fonctions à code : fermées à l'API publique. Sinon un code famille encore connu d'un appareil permettrait
-- à quelqu'un de voir qui a pris ses propres cadeaux, et noel_public montrerait toutes les listes sans compte.
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname = 'public' and p.proname like 'noel\_%' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
  end loop;
end $$;

grant execute on function
  public.noel_setup(text,text,text),
  public.noel_invite_info(text),
  public.noel_activate(text,text),
  public.noel_login(text,text),
  public.noel_logout(text),
  public.noel_adopt(text,text),
  public.noel_home(text),
  public.noel_list(text,bigint),
  public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean),
  public.noel_gift_delete(text,bigint),
  public.noel_share(text,bigint,numeric),
  public.noel_reset_choose(text,text),
  public.noel_change_pin(text,text,text),
  public.noel_admin_reset(text,bigint),
  public.noel_take(text,bigint),
  public.noel_release(text,bigint),
  public.noel_bought(text,bigint,boolean),
  public.noel_admin(text),
  public.noel_admin_member_add(text,text,text,bigint[]),
  public.noel_admin_invite(text,bigint),
  public.noel_admin_member_groups(text,bigint,bigint[]),
  public.noel_admin_member_remove(text,bigint),
  public.noel_admin_group_add(text,text),
  public.noel_admin_group_remove(text,bigint)
to anon, authenticated;

-- PostgREST relit la liste des fonctions
notify pgrst, 'reload schema';

-- 30 novembre 2026 : l'administrateur peut ajouter, modifier et retirer des cadeaux sur la liste de n'importe qui.
-- À appliquer après 2026-11-29-noel-comptes, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc.
-- Règle 1 inchangée : sur SA propre liste, l'administrateur ne voit rien non plus (noel_list ne lit pas les réservations).

-- Un membre voit sa liste et celles de ses groupes ; l'administrateur les voit toutes (pour les remplir).
create or replace function public.noel_sees(p_me bigint, p_other bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select p_me = p_other
      or exists (select 1 from public.noel_members m where m.id = p_me and m.is_admin)
      or exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                  where a.member_id = p_me and b.member_id = p_other)
$$;

-- p_owner (en dernier, facultatif) : la liste où ajouter. La page précédente, qui ne l'envoie pas, continue de marcher.
drop function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean);
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    v_owner := coalesce(p_owner, me.id);
    if v_owner <> me.id and not (me.is_admin and exists (select 1 from public.noel_members where id = v_owner)) then
      return jsonb_build_object('error', 'denied');
    end if;
    if (select count(*) from public.noel_gifts where owner_id = v_owner and removed_at is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false));
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin) and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false),
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts set removed_at = now() where id = p_id and (owner_id = me.id or me.is_admin) and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint) from public;
grant execute on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- 1er décembre 2026 : ne jamais perdre une liste par erreur.
-- À appliquer après 2026-11-30-noel-admin-listes, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc.
-- 1) Journal : l'état d'avant chaque modification ou suppression est gardé.
-- 2) Aucune suppression physique d'un cadeau ou d'un compte (même par une erreur de code ou de SQL).
-- 3) Corbeille : un cadeau retiré se remet ; un compte supprimé se restaure.
-- Le journal contient des réservations : il n'est jamais lisible par l'API (règle 1).

create table public.noel_journal (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  tbl text not null,
  op text not null,                -- 'update' ou 'delete'
  data jsonb not null              -- la ligne AVANT
);
create index noel_journal_at on public.noel_journal (at);
alter table public.noel_journal enable row level security;
revoke all on public.noel_journal from anon, authenticated;

create or replace function public.noel_log()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  -- Les champs techniques ne comptent pas comme une modification
  if tg_op = 'UPDATE' and (to_jsonb(old) - array['rank','checked_at','next_check_at','fails','locked_until'])
                        = (to_jsonb(new) - array['rank','checked_at','next_check_at','fails','locked_until']) then
    return null;
  end if;
  insert into public.noel_journal(tbl, op, data) values (tg_table_name, lower(tg_op), to_jsonb(old) - array['pin_hash','invite_hash']);
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['noel_gifts','noel_claims','noel_shares','noel_group_members','noel_groups'] loop
    execute format('create trigger noel_journal_trg after update or delete on public.%I for each row execute function public.noel_log()', t);
  end loop;
end $$;
-- Comptes : pas les connexions, seulement le prénom, l'identifiant et la suppression
create trigger noel_journal_trg after delete or update of name, login on public.noel_members for each row execute function public.noel_log();

-- Dernier rempart. Pour une vraie suppression voulue (jamais depuis l'application) : set local noel.allow_delete = 'on';
create or replace function public.noel_no_delete()
returns trigger language plpgsql set search_path = public as $$
begin
  if coalesce(current_setting('noel.allow_delete', true), '') <> 'on' then
    raise exception 'Suppression interdite sur % : les cadeaux et les comptes sont retirés, jamais effacés', tg_table_name;
  end if;
  if tg_level = 'ROW' then return old; end if;
  return null;
end $$;
create trigger noel_keep_row before delete on public.noel_gifts   for each row execute function public.noel_no_delete();
create trigger noel_keep_row before delete on public.noel_members for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_gifts   for each statement execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_members for each statement execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_claims  for each statement execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_shares  for each statement execute function public.noel_no_delete();

alter table public.noel_members add column removed_at timestamptz;

-- Corbeille d'une liste : la sienne, ou n'importe laquelle pour l'administrateur. Aucune donnée de réservation.
create or replace function public.noel_trash(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is distinct from me.id and not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('gifts', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url) order by g.removed_at desc)
    from public.noel_gifts g where g.owner_id = p_member and g.removed_at is not null), '[]'::jsonb));
end $$;

create or replace function public.noel_gift_restore(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts set removed_at = null where id = p_id and (owner_id = me.id or me.is_admin) and removed_at is not null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- « Supprimer un compte » : plus d'accès et plus visible, mais la liste reste en base. Ce que la personne offrait est libéré
-- (gardé au journal, à la même heure que removed_at, pour la restauration).
create or replace function public.noel_admin_member_remove(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set removed_at = now(), pin_hash = null, invite_hash = null,
      -- date passée : après restauration, l'administrateur propose « Réinitialiser le code »
      reset_until = case when pin_hash is not null or reset_until is not null then now() end
   where id = p_member and not is_admin and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_sessions where member_id = p_member;
  delete from public.noel_group_members where member_id = p_member;
  delete from public.noel_claims where member_id = p_member;
  delete from public.noel_shares where member_id = p_member;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_admin_member_restore(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_at timestamptz;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  select removed_at into v_at from public.noel_members where id = p_member for update;
  if v_at is null then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set removed_at = null where id = p_member;
  insert into public.noel_group_members(group_id, member_id)
    select (j.data ->> 'group_id')::bigint, p_member from public.noel_journal j
     where j.tbl = 'noel_group_members' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and exists (select 1 from public.noel_groups g where g.id = (j.data ->> 'group_id')::bigint)
    on conflict do nothing;
  -- Ses réservations et participations reviennent, sauf si quelqu'un d'autre a pris le cadeau entre-temps
  insert into public.noel_claims
    select r.* from public.noel_journal j, jsonb_populate_record(null::public.noel_claims, j.data) r
     where j.tbl = 'noel_claims' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and not exists (select 1 from public.noel_shares s where s.gift_id = r.gift_id)
    on conflict do nothing;
  insert into public.noel_shares
    select r.* from public.noel_journal j, jsonb_populate_record(null::public.noel_shares, j.data) r
     where j.tbl = 'noel_shares' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and not exists (select 1 from public.noel_claims c where c.gift_id = r.gift_id)
    on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_admin(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'login', m.login, 'admin', m.is_admin,
        'active', m.pin_hash is not null,
        'reset', case when m.reset_until is null then null when m.reset_until > now() then 'pending' else 'expired' end,
        'groups', coalesce((select jsonb_agg(x.group_id) from public.noel_group_members x where x.member_id = m.id), '[]'::jsonb)) order by m.name)
      from public.noel_members m where m.removed_at is null), '[]'::jsonb),
    'removed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name)
      from public.noel_members m where m.removed_at is not null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name) order by gr.name) from public.noel_groups gr), '[]'::jsonb),
    'removedGroups', coalesce((select jsonb_agg(jsonb_build_object('entry', j.id, 'name', j.data ->> 'name') order by j.at desc) from public.noel_journal j
      where j.tbl = 'noel_groups' and j.op = 'delete'
        and not exists (select 1 from public.noel_groups g where g.id = (j.data ->> 'id')::bigint or g.name = j.data ->> 'name')
        -- une seule entrée par groupe : la dernière suppression
        and not exists (select 1 from public.noel_journal k where k.tbl = 'noel_groups' and k.op = 'delete' and k.data ->> 'id' = j.data ->> 'id' and k.id > j.id)), '[]'::jsonb));
end $$;

-- Groupe supprimé : il revient avec ses membres (p_entry : sa ligne au journal)
create or replace function public.noel_admin_group_restore(p_token text, p_entry bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare j public.noel_journal; v_id bigint;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  select * into j from public.noel_journal where id = p_entry and tbl = 'noel_groups' and op = 'delete';
  if j.id is null then return jsonb_build_object('error', 'denied'); end if;
  v_id := (j.data ->> 'id')::bigint;
  insert into public.noel_groups(id, name) overriding system value values (v_id, j.data ->> 'name');
  insert into public.noel_group_members(group_id, member_id)
    select v_id, (x.data ->> 'member_id')::bigint from public.noel_journal x
      join public.noel_members m on m.id = (x.data ->> 'member_id')::bigint and m.removed_at is null
     where x.tbl = 'noel_group_members' and x.op = 'delete' and x.at = j.at and (x.data ->> 'group_id')::bigint = v_id
    on conflict do nothing;
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'exists');
end $$;

-- Un compte supprimé ne reçoit pas de nouveau lien
create or replace function public.noel_admin_invite(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = p_member and pin_hash is null and reset_until is null and removed_at is null) then
    return jsonb_build_object('error', 'denied');
  end if;
  return jsonb_build_object('ok', true, 'invite', public.noel_invite_new(p_member));
end $$;

revoke all on function public.noel_log(), public.noel_no_delete() from public, anon, authenticated;
revoke all on function public.noel_trash(text,bigint), public.noel_gift_restore(text,bigint), public.noel_admin_member_restore(text,bigint), public.noel_admin_group_restore(text,bigint) from public;
grant execute on function public.noel_trash(text,bigint), public.noel_gift_restore(text,bigint), public.noel_admin_member_restore(text,bigint), public.noel_admin_group_restore(text,bigint) to anon, authenticated;

-- ===== Migration 2026-12-02-noel-photos (appliquée en production le 28 novembre 2026) =====
-- 2 décembre 2026 : photos envoyées depuis le téléphone (photo du cadeau, ou morceau recadré d'une capture d'écran).
-- À appliquer en tant que noel_owner (`set role noel_owner;`, psql --single-transaction), après un pg_dump -Fc, d'abord sur une copie.
-- Puis deploy/db/03-droits.sql (droit de lecture de service_role).
--
-- Les photos sont DANS la base : elles partent donc dans la sauvegarde quotidienne (pg_dump), comme les listes.
-- Une photo n'est jamais modifiée ni effacée (déclencheur noel_no_delete) : rien à journaliser.
-- Seul un JPEG déjà réduit par la page est accepté (300 Ko au plus). La capture d'écran entière n'est jamais gardée.
-- Aucun lien avec les réservations (règle 1).

create table public.noel_photos (
  id text primary key check (id ~ '^[a-f0-9]{24}$'),
  member_id bigint not null references public.noel_members(id),
  data bytea not null check (octet_length(data) between 100 and 300000),
  created_at timestamptz not null default now()
);
create index noel_photos_member on public.noel_photos(member_id, created_at);
alter table public.noel_photos enable row level security;
revoke all on public.noel_photos from public, anon, authenticated;
create trigger noel_keep_row before delete on public.noel_photos for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_photos for each statement execute function public.noel_no_delete();

-- Ajout d'une photo par un membre connecté. p_data : JPEG en base64. Renvoie {"ok":true,"id":"…"} ou {"error":…}.
create or replace function public.noel_photo_add(p_token text, p_data text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare me public.noel_members := public.noel_auth(p_token); b bytea; v text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_data is null or char_length(p_data) > 410000 then return jsonb_build_object('error', 'invalid'); end if;
  begin b := decode(p_data, 'base64'); exception when others then return jsonb_build_object('error', 'invalid'); end;
  -- JPEG seulement (signature FF D8 FF)
  if octet_length(b) < 100 or octet_length(b) > 300000 or substring(b from 1 for 3) <> '\xffd8ff'::bytea then
    return jsonb_build_object('error', 'invalid');
  end if;
  if (select count(*) from public.noel_photos where member_id = me.id and created_at > now() - interval '1 hour') >= 40 then
    return jsonb_build_object('error', 'throttled');
  end if;
  v := encode(gen_random_bytes(12), 'hex');
  insert into public.noel_photos(id, member_id, data) values (v, me.id, b);
  return jsonb_build_object('ok', true, 'id', v);
end $$;
revoke all on function public.noel_photo_add(text,text) from public;
grant execute on function public.noel_photo_add(text,text) to anon, authenticated;

-- Lecture d'une photo par le serveur (adresse /photo/<id>.jpg). Clé de service seulement, jamais relayée de l'extérieur.
create or replace function public.noel_photo_get(p_id text)
returns text language sql stable security definer set search_path = public as $$
  select encode(data, 'base64') from public.noel_photos where id = p_id and p_id ~ '^[a-f0-9]{24}$'
$$;
revoke all on function public.noel_photo_get(text) from public, anon, authenticated;

-- ===== Migration 2026-12-03-noel-vues (appliquée en production le 28 novembre 2026) =====
-- 3 décembre 2026 : comptes sans liste de Noël, et choix des listes qu'une personne voit dans ses groupes (demande de Dorian).
-- À appliquer en tant que noel_owner (`set role noel_owner;`, psql --single-transaction), après un pg_dump -Fc, d'abord sur une copie.
--
-- has_list = false : la personne se connecte (identifiant + code) et peut prendre ou participer, mais n'a pas de liste :
--   elle n'apparaît pas aux autres et personne ne peut ouvrir sa liste (sauf l'administrateur). Rien n'est effacé si on la décoche.
-- sees_all = false : la personne ne voit, dans ses groupes, que les listes cochées dans noel_member_sees.
-- Réglages faits par l'administrateur seul. Règle 1 inchangée : rien de tout cela ne touche aux réservations.

alter table public.noel_members add column has_list boolean not null default true,
                                add column sees_all boolean not null default true;

create table public.noel_member_sees (
  member_id bigint not null references public.noel_members(id),
  owner_id bigint not null references public.noel_members(id),
  primary key (member_id, owner_id),
  check (member_id <> owner_id)
);
alter table public.noel_member_sees enable row level security;
revoke all on public.noel_member_sees from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_member_sees for each row execute function public.noel_log();
-- Le journal des comptes garde aussi ces deux réglages
drop trigger noel_journal_trg on public.noel_members;
create trigger noel_journal_trg after delete or update of name, login, has_list, sees_all on public.noel_members for each row execute function public.noel_log();

-- Qui voit la liste de qui : soi-même ; l'administrateur (pour remplir) ; sinon une personne qui a une liste, d'un groupe commun,
-- si l'on voit toutes les listes ou si elle est cochée. Utilisée par noel_list, noel_take, noel_share.
create or replace function public.noel_sees(p_me bigint, p_other bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select p_me = p_other
      or exists (select 1 from public.noel_members m where m.id = p_me and m.is_admin)
      or (exists (select 1 from public.noel_members o where o.id = p_other and o.has_list)
          and exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                       where a.member_id = p_me and b.member_id = p_other)
          and (exists (select 1 from public.noel_members m where m.id = p_me and m.sees_all)
               or exists (select 1 from public.noel_member_sees v where v.member_id = p_me and v.owner_id = p_other)))
$$;

-- Accueil : mêmes règles pour la liste des personnes (l'administrateur y voit ses groupes comme tout le monde) ; « hasList » pour la page.
create or replace function public.noel_home(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null)),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount,
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, false, s.amount from public.noel_shares s where s.member_id = me.id) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id), '[]'::jsonb));
end $$;

-- Réglages de visibilité de tous les comptes (administrateur seulement)
create or replace function public.noel_admin_views(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'hasList', m.has_list, 'seesAll', m.sees_all,
      'sees', coalesce((select jsonb_agg(v.owner_id order by v.owner_id) from public.noel_member_sees v where v.member_id = m.id), '[]'::jsonb)))
    from public.noel_members m where m.removed_at is null), '[]'::jsonb));
end $$;

-- A une liste ou non ; voit toutes les listes de ses groupes ou seulement p_sees (administrateur seulement)
create or replace function public.noel_admin_member_view(p_token text, p_member bigint, p_has_list boolean, p_sees_all boolean, p_sees bigint[])
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_has_list is null or p_sees_all is null or cardinality(coalesce(p_sees, '{}')) > 200
     or not exists (select 1 from public.noel_members where id = p_member and removed_at is null) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_members set has_list = p_has_list, sees_all = p_sees_all where id = p_member;
  delete from public.noel_member_sees where member_id = p_member and not (owner_id = any(coalesce(p_sees, '{}')));
  insert into public.noel_member_sees(member_id, owner_id)
    select p_member, o.id from public.noel_members o where o.id = any(coalesce(p_sees, '{}')) and o.id <> p_member
    on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_admin_views(text), public.noel_admin_member_view(text,bigint,boolean,boolean,bigint[]) from public;
grant execute on function public.noel_admin_views(text), public.noel_admin_member_view(text,bigint,boolean,boolean,bigint[]) to anon, authenticated;

notify pgrst, 'reload schema';

-- 4 décembre 2026 : profil (demande de Dorian) : chacun change son prénom affiché (PAS son identifiant) et met sa photo.
-- À appliquer en tant que noel_owner (`set role noel_owner;`, psql --single-transaction), après un pg_dump -Fc, d'abord sur une copie.
--
-- La photo de profil est une ligne de noel_photos (déjà réduite par la page, envoyée avec noel_photo_add). Rien n'est effacé :
-- « retirer » met la colonne à null. Aucun lien avec les réservations (règle 1) ; noel_home et noel_list ne changent pas.

alter table public.noel_members add column photo text references public.noel_photos(id);

-- Le journal des comptes garde aussi la photo d'avant
drop trigger noel_journal_trg on public.noel_members;
create trigger noel_journal_trg after delete or update of name, login, has_list, sees_all, photo on public.noel_members for each row execute function public.noel_log();

-- Mon profil. p_name null : prénom inchangé. p_photo null : photo inchangée ; '' : retirée ; sinon une photo que J'AI envoyée.
-- Un prénom déjà porté par quelqu'un d'autre est refusé : « Pris par X » doit désigner une seule personne.
create or replace function public.noel_profile_save(p_token text, p_name text default null, p_photo text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
        v_name text := trim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_name is not null then
    if char_length(v_name) not between 1 and 40 then return jsonb_build_object('error', 'invalid'); end if;
    if exists (select 1 from public.noel_members m where m.id <> me.id and m.removed_at is null
                and lower(m.name) = lower(v_name)) then
      return jsonb_build_object('error', 'nametaken');
    end if;
  end if;
  if coalesce(p_photo, '') <> '' and not exists (select 1 from public.noel_photos p where p.id = p_photo and p.member_id = me.id) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_members set
    name  = case when p_name is null then name else v_name end,
    photo = case when p_photo is null then photo else nullif(p_photo, '') end
   where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

-- Mon identifiant, et les photos de profil des personnes que je peux voir (la mienne comprise) : {"12":"<id de photo>", …}
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
    where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb));
end $$;

revoke all on function public.noel_profile_save(text,text,text), public.noel_faces(text) from public;
grant execute on function public.noel_profile_save(text,text,text), public.noel_faces(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- 5 décembre 2026 : profils enfants gérés par d'autres comptes, et listes cachées à des personnes choisies (demande de Dorian).
-- À appliquer en tant que noel_owner (`set role noel_owner;`, psql --single-transaction), après un pg_dump -Fc, d'abord sur une copie.
--
-- Profil enfant = un compte sans code qui a au moins un gestionnaire. Le gestionnaire remplit la liste, voit qui a pris quoi et peut
--   prendre (l'enfant ne se connecte pas : la surprise est gardée). Un compte activé ne peut JAMAIS être géré, sinon son gestionnaire
--   verrait des réservations que la personne pourrait lui demander. Gestionnaires retirés = compte ordinaire, à inviter.
-- Liste cachée : la personne nommée ne voit plus cette liste, même si elle voit « toutes les listes de ses groupes ». Les gestionnaires
--   et l'administrateur la voient toujours. Ce qu'elle avait déjà pris reste dans « J'offre ».
-- Réglages faits par l'administrateur seul. Règle 1 inchangée : sur SA liste, aucune donnée de réservation.

create table public.noel_member_managers (
  child_id bigint not null references public.noel_members(id),
  manager_id bigint not null references public.noel_members(id),
  primary key (child_id, manager_id),
  check (child_id <> manager_id)
);
create table public.noel_member_hidden (
  owner_id bigint not null references public.noel_members(id),
  viewer_id bigint not null references public.noel_members(id),
  primary key (owner_id, viewer_id),
  check (owner_id <> viewer_id)
);
alter table public.noel_member_managers enable row level security;
alter table public.noel_member_hidden enable row level security;
revoke all on public.noel_member_managers, public.noel_member_hidden from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_member_managers for each row execute function public.noel_log();
create trigger noel_journal_trg after update or delete on public.noel_member_hidden for each row execute function public.noel_log();

-- p_me gère-t-il la liste de p_child ? (faux si p_child est null ou supprimé)
create or replace function public.noel_manages(p_me bigint, p_child bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.noel_member_managers x join public.noel_members c on c.id = x.child_id
                  where x.manager_id = p_me and x.child_id = p_child and c.removed_at is null)
$$;
revoke all on function public.noel_manages(bigint,bigint) from public, anon, authenticated;

create or replace function public.noel_sees(p_me bigint, p_other bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select p_me = p_other
      or exists (select 1 from public.noel_members m where m.id = p_me and m.is_admin)
      or public.noel_manages(p_me, p_other)
      or (exists (select 1 from public.noel_members o where o.id = p_other and o.has_list)
          and not exists (select 1 from public.noel_member_hidden h where h.owner_id = p_other and h.viewer_id = p_me)
          and exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                       where a.member_id = p_me and b.member_id = p_other)
          and (exists (select 1 from public.noel_members m where m.id = p_me and m.sees_all)
               or exists (select 1 from public.noel_member_sees v where v.member_id = p_me and v.owner_id = p_other)))
$$;

-- Accueil : « managed » = les listes que je gère (retirées des groupes pour ne pas apparaître deux fois) ; les listes cachées disparaissent.
create or replace function public.noel_home(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount,
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, false, s.amount from public.noel_shares s where s.member_id = me.id) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id), '[]'::jsonb));
end $$;

-- « manage » : je gère cette liste (jamais la mienne).
create or replace function public.noel_list(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top,
             'taken', c.gift_id is not null,
             'mine', coalesce(c.member_id = me.id, false),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end),
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res);
end $$;

-- Ajouter, modifier, retirer, remettre : sa liste, celles qu'on gère, ou toutes pour l'administrateur.
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    v_owner := coalesce(p_owner, me.id);
    if v_owner <> me.id and not public.noel_manages(me.id, v_owner)
       and not (me.is_admin and exists (select 1 from public.noel_members where id = v_owner)) then
      return jsonb_build_object('error', 'denied');
    end if;
    if (select count(*) from public.noel_gifts where owner_id = v_owner and removed_at is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false));
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false),
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_delete(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts set removed_at = now()
   where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id)) and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_restore(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts set removed_at = null
   where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id)) and removed_at is not null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_trash(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is distinct from me.id and not me.is_admin and not public.noel_manages(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  return jsonb_build_object('gifts', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url) order by g.removed_at desc)
    from public.noel_gifts g where g.owner_id = p_member and g.removed_at is not null), '[]'::jsonb));
end $$;

-- Un compte supprimé ou un profil enfant ne reçoit pas de lien
create or replace function public.noel_admin_invite(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = p_member and pin_hash is null and reset_until is null and removed_at is null)
     or exists (select 1 from public.noel_member_managers where child_id = p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  return jsonb_build_object('ok', true, 'invite', public.noel_invite_new(p_member));
end $$;

-- Qui gère ce compte (liste vide : plus personne). Seul un compte sans code peut être géré ; un gestionnaire n'est pas lui-même géré.
create or replace function public.noel_admin_member_managers(p_token text, p_member bigint, p_managers bigint[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare v bigint[] := array(select distinct x from unnest(coalesce(p_managers, '{}')) x where x is not null);
        m public.noel_members;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  select * into m from public.noel_members where id = p_member and removed_at is null for update;
  if m.id is null or cardinality(v) > 20 then return jsonb_build_object('error', 'invalid'); end if;
  if cardinality(v) > 0 then
    if m.is_admin or m.pin_hash is not null or m.reset_until is not null then return jsonb_build_object('error', 'activated'); end if;
    if m.id = any(v) or exists (select 1 from public.noel_member_managers where manager_id = m.id)
       or (select count(*) from public.noel_members a where a.id = any(v) and a.removed_at is null
             and not exists (select 1 from public.noel_member_managers x where x.child_id = a.id)) <> cardinality(v) then
      return jsonb_build_object('error', 'invalid');
    end if;
    update public.noel_members set invite_hash = null where id = m.id;   -- un lien déjà envoyé ne marche plus
  end if;
  delete from public.noel_member_managers where child_id = m.id and not (manager_id = any(v));
  insert into public.noel_member_managers(child_id, manager_id) select m.id, x from unnest(v) x on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- Nouveau profil enfant : un compte sans code ni lien, avec au moins un gestionnaire. L'identifiant (tiré du prénom) servira
-- seulement si l'enfant reçoit un jour son propre accès.
create or replace function public.noel_admin_child_add(p_token text, p_name text, p_groups bigint[], p_managers bigint[])
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_name text := trim(coalesce(p_name, '')); v_base text; v_login text; v_id bigint; n int := 1; r jsonb;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if char_length(v_name) not between 1 and 40 or cardinality(coalesce(p_managers, '{}')) = 0 then
    return jsonb_build_object('error', 'invalid');
  end if;
  -- Vérifié avant l'insertion : un compte ne se supprime pas
  if exists (select 1 from unnest(p_managers) x where not exists (select 1 from public.noel_members a where a.id = x and a.removed_at is null
               and not exists (select 1 from public.noel_member_managers y where y.child_id = a.id)))
     or cardinality(p_managers) > 20 then
    return jsonb_build_object('error', 'invalid');
  end if;
  v_base := left(public.noel_login_key(v_name), 26);
  if char_length(v_base) < 2 then v_base := 'enfant'; end if;
  v_login := v_base;
  while exists (select 1 from public.noel_members where login = v_login) loop n := n + 1; v_login := v_base || n; end loop;
  insert into public.noel_members(name, login) values (v_name, v_login) returning id into v_id;
  insert into public.noel_group_members(group_id, member_id) select id, v_id from public.noel_groups where id = any(coalesce(p_groups, '{}'));
  r := public.noel_admin_member_managers(p_token, v_id, p_managers);
  if r ->> 'ok' is null then raise exception 'gestionnaires refusés'; end if;
  return jsonb_build_object('ok', true, 'id', v_id);
exception when unique_violation then
  return jsonb_build_object('error', 'exists');
end $$;

create or replace function public.noel_admin_views(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'hasList', m.has_list, 'seesAll', m.sees_all,
      'sees', coalesce((select jsonb_agg(v.owner_id order by v.owner_id) from public.noel_member_sees v where v.member_id = m.id), '[]'::jsonb),
      'hiddenFrom', coalesce((select jsonb_agg(h.viewer_id order by h.viewer_id) from public.noel_member_hidden h where h.owner_id = m.id), '[]'::jsonb),
      'managers', coalesce((select jsonb_agg(x.manager_id order by x.manager_id) from public.noel_member_managers x where x.child_id = m.id), '[]'::jsonb)))
    from public.noel_members m where m.removed_at is null), '[]'::jsonb));
end $$;

-- p_hidden_from (en dernier, facultatif ; null = inchangé) : la page précédente, qui ne l'envoie pas, continue de marcher.
drop function public.noel_admin_member_view(text,bigint,boolean,boolean,bigint[]);
create or replace function public.noel_admin_member_view(p_token text, p_member bigint, p_has_list boolean, p_sees_all boolean, p_sees bigint[],
                                                         p_hidden_from bigint[] default null)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_has_list is null or p_sees_all is null or cardinality(coalesce(p_sees, '{}')) > 200 or cardinality(coalesce(p_hidden_from, '{}')) > 200
     or not exists (select 1 from public.noel_members where id = p_member and removed_at is null) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_members set has_list = p_has_list, sees_all = p_sees_all where id = p_member;
  delete from public.noel_member_sees where member_id = p_member and not (owner_id = any(coalesce(p_sees, '{}')));
  insert into public.noel_member_sees(member_id, owner_id)
    select p_member, o.id from public.noel_members o where o.id = any(coalesce(p_sees, '{}')) and o.id <> p_member
    on conflict do nothing;
  if p_hidden_from is not null then
    delete from public.noel_member_hidden where owner_id = p_member and not (viewer_id = any(p_hidden_from));
    insert into public.noel_member_hidden(owner_id, viewer_id)
      select p_member, o.id from public.noel_members o where o.id = any(p_hidden_from) and o.id <> p_member
      on conflict do nothing;
  end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_admin_member_managers(text,bigint,bigint[]), public.noel_admin_child_add(text,text,bigint[],bigint[]),
  public.noel_admin_member_view(text,bigint,boolean,boolean,bigint[],bigint[]) from public;
grant execute on function public.noel_admin_member_managers(text,bigint,bigint[]), public.noel_admin_child_add(text,text,bigint[],bigint[]),
  public.noel_admin_member_view(text,bigint,boolean,boolean,bigint[],bigint[]) to anon, authenticated;

notify pgrst, 'reload schema';

-- 30 novembre 2026 : première connexion avec le prénom seul (demande de Dorian). On envoie l'adresse du site à tout le monde ;
-- un compte jamais activé choisit son code dès qu'on écrit son identifiant. Limite assumée : jusque-là, quiconque connaît
-- l'adresse et le prénom peut le faire à sa place. Jamais pour l'administrateur, un compte supprimé ou un profil enfant.
-- Les liens « #inv= » déjà envoyés marchent toujours. À appliquer AVANT la page, en tant que noel_owner, après un pg_dump -Fc.

-- Compte qui n'a encore jamais eu de code
create or replace function public.noel_is_new(m public.noel_members)
returns boolean language sql stable security definer set search_path = public as $$
  select m.pin_hash is null and m.reset_until is null and m.removed_at is null and not m.is_admin
     and not exists (select 1 from public.noel_member_managers x where x.child_id = m.id)
$$;
revoke all on function public.noel_is_new(public.noel_members) from public, anon, authenticated;

create or replace function public.noel_login(p_login text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  select * into m from public.noel_members x
   where x.login = public.noel_login_key(p_login) and (x.pin_hash is not null or x.reset_until > now() or public.noel_is_new(x)) for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'denied'); end if;
  -- Première fois, ou réinitialisation lancée par l'administrateur : la page propose de choisir un code
  if m.pin_hash is null then
    return jsonb_build_object('reset', true, 'first', m.reset_until is null, 'name', m.name, 'login', m.login);
  end if;
  if coalesce(p_pin, '') = '' then return jsonb_build_object('error', 'pin'); end if;
  if m.locked_until > now() then return jsonb_build_object('error', 'locked'); end if;
  if m.pin_hash <> crypt(p_pin, m.pin_hash) then
    perform public.noel_wrong_pin(m.id);
    return jsonb_build_object('error', 'denied');
  end if;
  update public.noel_members set fails = 0, locked_until = null where id = m.id;
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;

create or replace function public.noel_reset_choose(p_login text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'invalid'); end if;
  select * into m from public.noel_members x
   where x.login = public.noel_login_key(p_login) and x.pin_hash is null and (x.reset_until > now() or public.noel_is_new(x)) for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set pin_hash = crypt(p_pin, gen_salt('bf')), invite_hash = null, reset_until = null, fails = 0, locked_until = null
   where id = m.id;
  perform public.noel_attach_claims(m.id, m.name);
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;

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

-- 8 décembre 2026 : personnalisation de sa liste (demande de Dorian) : thème, stickers posés librement, cartes, sections, ouverture.
-- À appliquer en tant que noel_owner (`set role noel_owner;`, psql --single-transaction), après un pg_dump -Fc, d'abord sur une copie.
--
-- Deux endroits, du décor seulement :
--  * noel_members.style (jsonb) : le style de la liste (voir noel_style_clean pour la forme exacte) ;
--  * noel_gifts.deco (jsonb) : le décor d'un cadeau (étiquette, couleur, envie en cœurs, emoji, section, grande carte).
-- Tout vient de listes fermées, de nombres bornés ou de textes courts (échappés à l'affichage). Les photos (couverture, stickers photo)
-- doivent avoir été envoyées par la personne qui enregistre (noel_photos). Chacun règle SA liste ; un gestionnaire règle celle de l'enfant
-- qu'il gère. Visible par les personnes qui voient la liste (comme la photo). Aucun lien avec les réservations (règle 1) :
-- noel_home ne change pas, noel_list ajoute seulement « deco », identique pour tous.
-- Les listes fermées (couleurs, fonds, emojis…) sont aussi dans la page (PAL, FONDS, PACKS…) : supabase/functions/style-parity.test.mjs les compare.

alter table public.noel_members add column style jsonb;
alter table public.noel_members add constraint noel_members_style_chk
  check (style is null or (jsonb_typeof(style) = 'object' and octet_length(style::text) < 4000));
alter table public.noel_gifts add column deco jsonb;
alter table public.noel_gifts add constraint noel_gifts_deco_chk
  check (deco is null or (jsonb_typeof(deco) = 'object' and octet_length(deco::text) < 400));

-- Texte court : null si ce n'est pas du texte, trop long ou avec des caractères de contrôle ; '' si vide
create or replace function public.noel_clean_txt(v jsonb, maxlen int)
returns text language sql immutable as $$
  select case when jsonb_typeof(v) <> 'string' then null
              else (select case when char_length(t) > maxlen or t ~ '[[:cntrl:]]' then null else t end
                      from (select trim(regexp_replace(v #>> '{}', '\s+', ' ', 'g')) as t) x) end
$$;

-- Vérifie et normalise un style. Renvoie null si quelque chose est refusé.
-- p_me : la personne qui enregistre (ses photos seulement).
create or replace function public.noel_style_clean(p_me bigint, p_style jsonb)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points'];
  polices  text[] := array['manuscrite','elegante','ronde'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne'];
  ouvs     text[] := array['paquet','confettis'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵',
                           '🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰','🦋','🐢','🐙','🦉',
                           '🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋',
                           '⚽','🏀','🎾','🏐','🏄','🚴','🥊',
                           '🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧','🚀','🌍','🚗','⛵',
                           '💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 100 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 24 else 40 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

-- Mon style (p_member null), ou celui d'un enfant que je gère. p_style null ou {} : style d'origine.
create or replace function public.noel_style_save(p_token text, p_member bigint, p_style jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_target bigint; v_new jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_target := coalesce(p_member, me.id);
  if v_target <> me.id and not public.noel_manages(me.id, v_target) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = v_target and removed_at is null) then return jsonb_build_object('error', 'denied'); end if;
  if p_style is null or p_style = '{}'::jsonb or p_style = 'null'::jsonb then
    update public.noel_members set style = null where id = v_target;
    return jsonb_build_object('ok', true);
  end if;
  v_new := public.noel_style_clean(me.id, p_style);
  if v_new is null then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set style = nullif(v_new, '{}'::jsonb) where id = v_target;
  return jsonb_build_object('ok', true);
end $$;

-- Décor d'un cadeau : tg étiquette (20), hc couleur, w envie 1 à 3 cœurs, em emoji, sc section (30), bg grande carte (1).
-- Ma liste, celles que je gère, ou toutes pour l'administrateur (comme noel_gift_save). Ne compte pas comme une modification du cadeau.
create or replace function public.noel_gift_deco(p_token text, p_id bigint, p_deco jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; o jsonb := '{}'; k text; v jsonb; s text; t text;
        colors text[] := array['rouge','or','bleu','violet','rose','orange','ardoise','sapin'];
        emojis text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                               '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰','🦋','🐢','🐙','🦉',
                               '🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽','🏀','🎾','🏐','🏄','🚴','🥊',
                               '🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧','🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸'];
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_id and removed_at is null;
  if g.id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id) or me.is_admin) then return jsonb_build_object('error', 'denied'); end if;
  if p_deco is null or p_deco = '{}'::jsonb or p_deco = 'null'::jsonb then
    update public.noel_gifts set deco = null where id = g.id;
    return jsonb_build_object('ok', true);
  end if;
  if jsonb_typeof(p_deco) <> 'object' then return jsonb_build_object('error', 'invalid'); end if;
  for k, v in select key, value from jsonb_each(p_deco) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'tg' or k = 'sc' then
      t := public.noel_clean_txt(v, case k when 'tg' then 20 else 30 end);
      if t is null then return jsonb_build_object('error', 'invalid'); end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'hc' then
      if s is null or not (s = any(colors)) then return jsonb_build_object('error', 'invalid'); end if;
      if s <> 'sapin' then o := o || jsonb_build_object('hc', s); end if;
    elsif k = 'w' then
      if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric not in (1, 2, 3) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('w', (v #>> '{}')::int);
    elsif k = 'em' then
      if s is null or not (s = any(emojis)) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('em', s);
    elsif k = 'bg' then
      if v <> '1'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('bg', 1);
    else
      return jsonb_build_object('error', 'invalid');
    end if;
  end loop;
  update public.noel_gifts set deco = nullif(o, '{}'::jsonb) where id = g.id;
  return jsonb_build_object('ok', true);
end $$;

-- Mon identifiant, les photos de profil et les styles des personnes que je peux voir (la mienne comprise)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login,
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb));
end $$;

-- noel_list : comme avant, avec « deco » (le décor du cadeau, le même pour tous les rôles)
create or replace function public.noel_list(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco,
             'taken', c.gift_id is not null,
             'mine', coalesce(c.member_id = me.id, false),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end),
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res);
end $$;

revoke all on function public.noel_clean_txt(jsonb,int), public.noel_style_clean(bigint,jsonb) from public, anon, authenticated;
revoke all on function public.noel_style_save(text,bigint,jsonb), public.noel_gift_deco(text,bigint,jsonb) from public;
grant execute on function public.noel_style_save(text,bigint,jsonb), public.noel_gift_deco(text,bigint,jsonb) to anon, authenticated;

notify pgrst, 'reload schema';

-- Thèmes inspirés de films, séries et jeux (2 décembre 2026, demandes de Dorian) : nouvelles valeurs des listes fermées de la personnalisation.
-- Créations originales : aucun nom, logo, image ni police d'une œuvre.
-- Fonds espace, magie, bd, pixel, ocean, neon ; polices galactique, magique, bd, pixel, western ; séparateurs sabre, eclair, vagues, pixels ;
-- ouverture hyperespace ; packs de stickers Espace, Magie, Héros, Aventure, Océan, Jeux vidéo, Années 80, Manga.
-- Redéfinit noel_style_clean et noel_gift_deco (identiques à 2026-12-08-noel-style, listes allongées seulement) ; aucune table touchée.
-- Listes générées depuis la page (PAL, FONDS, PACKS…) : supabase/functions/style-parity.test.mjs compare la page à CETTE migration.
-- Mise en ligne : migration AVANT la page (sinon l'enregistrement d'un style qui utilise ces valeurs est refusé : « invalid »).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 100 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 24 else 40 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

create or replace function public.noel_gift_deco(p_token text, p_id bigint, p_deco jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; o jsonb := '{}'; k text; v jsonb; s text; t text;
        colors text[] := array['rouge','or','bleu','violet','rose','orange','ardoise','sapin'];
        emojis text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                               '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                               '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                               '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                               '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                               '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                               '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                               '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                               '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                               '🎏','🏯','🐲'];
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_id and removed_at is null;
  if g.id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id) or me.is_admin) then return jsonb_build_object('error', 'denied'); end if;
  if p_deco is null or p_deco = '{}'::jsonb or p_deco = 'null'::jsonb then
    update public.noel_gifts set deco = null where id = g.id;
    return jsonb_build_object('ok', true);
  end if;
  if jsonb_typeof(p_deco) <> 'object' then return jsonb_build_object('error', 'invalid'); end if;
  for k, v in select key, value from jsonb_each(p_deco) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'tg' or k = 'sc' then
      t := public.noel_clean_txt(v, case k when 'tg' then 20 else 30 end);
      if t is null then return jsonb_build_object('error', 'invalid'); end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'hc' then
      if s is null or not (s = any(colors)) then return jsonb_build_object('error', 'invalid'); end if;
      if s <> 'sapin' then o := o || jsonb_build_object('hc', s); end if;
    elsif k = 'w' then
      if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric not in (1, 2, 3) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('w', (v #>> '{}')::int);
    elsif k = 'em' then
      if s is null or not (s = any(emojis)) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('em', s);
    elsif k = 'bg' then
      if v <> '1'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('bg', 1);
    else
      return jsonb_build_object('error', 'invalid');
    end if;
  end loop;
  update public.noel_gifts set deco = nullif(o, '{}'::jsonb) where id = g.id;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_style_clean(bigint,jsonb) from public, anon, authenticated;
revoke all on function public.noel_gift_deco(text,bigint,jsonb) from public;
grant execute on function public.noel_gift_deco(text,bigint,jsonb) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-10-noel-menage (PAS encore appliquée) =====
-- Ménage (2 décembre 2026, demande de Dorian) : suppression des fonctions SQL de l'ancienne version (code famille, code propriétaire,
-- prix vérifiés, comparateurs, radar, balayage Google, extension). La page n'en appelle plus aucune depuis les comptes (29 novembre).
-- AUCUNE table ni donnée n'est touchée : noel_signals, noel_prices, noel_observations, noel_sources, noel_serp_usage, noel_blocked,
-- noel_domains, noel_feed_seen, noel_config restent en base (fermées : RLS, aucune policy).
-- Pas de « cascade » : si un objet dépendait encore d'une de ces fonctions, la migration échouerait au lieu de le supprimer.
-- Liste vérifiée sur la base de production le 2 décembre : fonctions non atteignables depuis la page, le serveur, les déclencheurs
-- et les fonctions gardées.

drop function public.noel_get(text);
drop function public.noel_add(text,text,text,text,text,numeric,text,jsonb,boolean,text);
drop function public.noel_remove(text,bigint);
drop function public.noel_set_top(text,bigint,boolean);
drop function public.noel_set_offers(text,bigint,numeric,text,jsonb);
drop function public.noel_set_family_code(text,text);
drop function public.noel_claim(text,bigint,text);
drop function public.noel_unclaim(text,bigint,text);
drop function public.noel_set_bought(text,bigint,text,boolean);
drop function public.noel_set_paid(text,bigint,text,numeric);
drop function public.noel_update_gift(text,bigint,text,text,text,text,text);
drop function public.noel_edit_offers(text,bigint,jsonb);
drop function public.noel_set_extras(text,bigint,text,text,text,text);
drop function public.noel_set_pinned(text,bigint,text[]);
drop function public.noel_set_display(text,jsonb,text);
drop function public.noel_key(text);
drop function public.noel_block_merchant(text,text,text);
drop function public.noel_unblock_merchant(text,text);
drop function public.noel_public();
drop function public.noel_set_with(text,bigint,bigint);
drop function public.noel_set_rank(text,bigint[]);
drop function public.noel_job_lease(text,integer,text);
drop function public.noel_signal_decide(text,bigint,boolean);
drop function public.noel_set_aliases(text,bigint,text[]);
drop function public.noel_set_asin(text,bigint,text);
drop function public.noel_set_mpn(text,bigint,text);
drop function public.noel_status(text);
drop function public.noel_radar_purge();
drop function public.noel_serp_bump(text,integer);
drop function public.noel_admin_invite(text,bigint);

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-11-noel-annee (PAS encore appliquée) =====
-- Liste toute l'année (2 décembre 2026, demande de Dorian) : après Noël, la liste devient une liste d'idées pour toute l'année.
-- Règle (choix de Dorian) : un cadeau pris (ou avec une participation) AVANT le dernier 26 décembre à 0 h (heure de Paris) est « reçu » :
--   il disparaît de la liste pour tout le monde, propriétaire compris, et de « J'offre ». La personne le retrouve dans « Déjà reçus »
--   (`received` de noel_list, avec l'année du Noël). Ce qui est pris pendant l'année reste « Pris par X » jusqu'au 26 décembre suivant.
--   Exception assumée à la règle 1 : le propriétaire apprend ce qui a été pris, mais seulement une fois ce Noël passé.
-- Aucune tâche planifiée ni colonne : tout est calculé (noel_season_start, noel_received). Aucune table touchée, aucune donnée modifiée.
-- Une prise d'un Noël passé ne peut plus être annulée (noel_release), ni le cadeau repris ou rejoint (noel_take, noel_share).
-- Mise en ligne : migration AVANT la page (la page lit `received`, absent sinon : rien ne casse, la section est simplement vide).

-- Début de la saison en cours : le dernier 26 décembre à 0 h (Paris) passé à la date donnée.
create or replace function public.noel_season_start(p_at timestamptz default now())
returns timestamptz language sql stable set search_path = public as $$
  select case when p_at >= make_timestamptz(y, 12, 26, 0, 0, 0, 'Europe/Paris') then make_timestamptz(y, 12, 26, 0, 0, 0, 'Europe/Paris')
              else make_timestamptz(y - 1, 12, 26, 0, 0, 0, 'Europe/Paris') end
    from (select extract(year from p_at at time zone 'Europe/Paris')::int as y) t
$$;

-- Année du Noël où le cadeau a été offert (2026 pour une prise avant le 26 décembre 2026), ou null s'il n'est pas (encore) reçu.
-- La première prise ou participation compte ; une prise annulée (supprimée) avant le 26 décembre ne compte pas.
create or replace function public.noel_received(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select case when t < public.noel_season_start() then extract(year from public.noel_season_start(t + interval '1 year') at time zone 'Europe/Paris')::int end
    from (select least((select c.claimed_at from public.noel_claims c where c.gift_id = p_gift),
                       (select min(s.created_at) from public.noel_shares s where s.gift_id = p_gift)) as t) x
$$;
revoke all on function public.noel_season_start(timestamptz) from public, anon, authenticated;
revoke all on function public.noel_received(bigint) from public, anon, authenticated;

create or replace function public.noel_list(p_token text, p_member bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb; recv jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco,
             'taken', c.gift_id is not null,
             'mine', coalesce(c.member_id = me.id, false),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end),
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  end if;
  -- Cadeaux reçus aux Noëls passés : montrés à la personne (et à qui gère sa liste) une fois ce Noël passé, jamais avant (règle 1).
  if v_mine or public.noel_manages(me.id, who.id) then
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', g.note,
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'year', public.noel_received(g.id))
           order by public.noel_received(g.id) desc, g.title), '[]'::jsonb)
      into recv from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is not null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res, 'received', recv);
end $$;

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount,
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, false, s.amount from public.noel_shares s where s.member_id = me.id) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and public.noel_received(g.id) is null), '[]'::jsonb));
end $$;

create or replace function public.noel_take(p_token text, p_gift bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- verrou sur la fiche : « je l'offre » et « je participe » ne peuvent pas se croiser
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  -- Sa propre liste : même réponse pour un cadeau libre ou pris
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null then
    return jsonb_build_object('error', 'denied');
  end if;
  if exists (select 1 from public.noel_shares where gift_id = p_gift) then return jsonb_build_object('error', 'shared'); end if;
  insert into public.noel_claims(gift_id, claimed_by, member_id) values (p_gift, me.name, me.id);
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
end $$;

create or replace function public.noel_share(p_token text, p_gift bigint, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_amount is null or p_amount < 1 or p_amount >= 100000 then return jsonb_build_object('error', 'invalid'); end if;
  if exists (select 1 from public.noel_claims where gift_id = p_gift) then return jsonb_build_object('error', 'taken'); end if;
  insert into public.noel_shares(gift_id, member_id, amount) values (p_gift, me.id, round(p_amount, 2))
    on conflict (gift_id, member_id) do update set amount = excluded.amount;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_release(p_token text, p_gift bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if public.noel_received(p_gift) is not null then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  return jsonb_build_object('ok', true);
end $$;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-12-noel-offre (PAS encore appliquée) =====
-- « Ce que j'offre » amélioré (lot 2, 2 décembre 2026, demande de Dorian).
-- 1. Vrai prix payé : noel_claims.paid existait déjà (jamais lu) ; noel_paid le pose ou l'efface. Les totaux de la page le préfèrent au prix indicatif.
-- 2. Participation à plusieurs : un seul acheteur par cadeau (noel_buyer, index unique partiel), qui coche « C'est acheté » (noel_bought) et note
--    le prix payé (noel_paid) ; chaque autre participant coche « Ma part est réglée » (noel_settled).
-- Règle 1 : tout cela n'est renvoyé que par noel_home (« offering »), à l'offrant et aux participants du même cadeau, jamais au propriétaire
-- (offering exclut sa propre liste) ni dans noel_list. noel_shares est déjà journalisée (mise à jour et suppression).
-- Aucune donnée modifiée : trois colonnes ajoutées avec une valeur par défaut, une colonne facultative.
-- Mise en ligne : migration AVANT la page (la page appelle noel_paid, noel_buyer, noel_settled).

alter table public.noel_shares
  add column buyer boolean not null default false,
  add column bought boolean not null default false,
  add column settled boolean not null default false,
  add column paid numeric check (paid is null or (paid > 0 and paid < 100000));   -- prix payé par l'acheteur, jamais renvoyé au propriétaire
create unique index noel_shares_one_buyer on public.noel_shares (gift_id) where buyer;

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled
                from public.noel_shares s where s.member_id = me.id) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and public.noel_received(g.id) is null), '[]'::jsonb));
end $$;

-- Prix réellement payé : sur ma prise, ou sur ma participation si je suis l'acheteur. null l'efface.
create or replace function public.noel_paid(p_token text, p_gift bigint, p_paid numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_paid is not null and not (p_paid > 0 and p_paid < 100000) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_claims set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_shares set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id and buyer;
    if not found then return jsonb_build_object('error', 'denied'); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- « C'est acheté » : sur ma prise, ou sur ma participation si je suis l'acheteur
create or replace function public.noel_bought(p_token text, p_gift bigint, p_bought boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_claims set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_shares set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id and buyer;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- « Je m'occupe de l'acheter » : un seul acheteur parmi les participants (taken si un autre l'est déjà).
-- Ne plus l'être efface aussi « acheté » et le prix payé.
create or replace function public.noel_buyer(p_token text, p_gift bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not exists (select 1 from public.noel_shares where gift_id = p_gift and member_id = me.id) then return jsonb_build_object('error', 'denied'); end if;
  if coalesce(p_on, false) then
    if exists (select 1 from public.noel_shares where gift_id = p_gift and buyer and member_id <> me.id) then return jsonb_build_object('error', 'taken'); end if;
    update public.noel_shares set buyer = true, settled = false where gift_id = p_gift and member_id = me.id;
  else
    update public.noel_shares set buyer = false, bought = false, paid = null where gift_id = p_gift and member_id = me.id;
  end if;
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
end $$;

-- « Ma part est réglée » : pour un participant qui n'est pas l'acheteur
create or replace function public.noel_settled(p_token text, p_gift bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_shares set settled = coalesce(p_on, false) where gift_id = p_gift and member_id = me.id and not buyer;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_paid(text,bigint,numeric), public.noel_buyer(text,bigint,boolean), public.noel_settled(text,bigint,boolean),
  public.noel_bought(text,bigint,boolean) from public;
grant execute on function public.noel_paid(text,bigint,numeric), public.noel_buyer(text,bigint,boolean), public.noel_settled(text,bigint,boolean),
  public.noel_bought(text,bigint,boolean) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-13-noel-anniversaire (PAS encore appliquée) =====
-- Liste vivante toute l'année (lot 3, 2 décembre 2026, demande de Dorian).
-- 1. Anniversaire facultatif (jour et mois, sans année) : noel_members.birth_month / birth_day, posé par la personne ou par qui gère sa liste
--    (noel_birthday). Renvoyé par noel_home et noel_list (`birth` : [mois, jour] ou null) à ceux qui voient la liste ; la page affiche
--    « 🎂 Anniversaire dans 12 jours » dans les 30 jours. Rien à voir avec les réservations.
-- 2. « Déjà reçu » en cours d'année : SEUL le propriétaire (ou qui gère sa liste) le déclare, jamais ceux qui offrent (choix de Dorian).
--    noel_gifts.received_at, posé par noel_gift_received ; noel_received le compte aussitôt : le cadeau quitte la liste et « J'offre » de tous,
--    et passe dans « Déjà reçus » (`given` : mois). Règle 1 respectée : la réponse est la même que le cadeau soit pris ou non, et l'affichage
--    ne dépend que de received_at (rien sur les réservations). Pour revenir en arrière : « Le remettre sur la liste » (copie), comme après Noël.
-- Aucune donnée modifiée : colonnes facultatives ajoutées. Journal : les colonnes d'anniversaire rejoignent le déclencheur de noel_members ;
-- noel_gifts est déjà journalisée.
-- Mise en ligne : migration AVANT la page (la page appelle noel_birthday et noel_gift_received).

alter table public.noel_members
  add column birth_month smallint,
  add column birth_day smallint,
  add constraint noel_members_birth check ((birth_month is null) = (birth_day is null) and (birth_month is null or
    (birth_month between 1 and 12 and birth_day between 1 and case when birth_month = 2 then 29 when birth_month in (4, 6, 9, 11) then 30 else 31 end)));
drop trigger noel_journal_trg on public.noel_members;
create trigger noel_journal_trg after delete or update of name, login, has_list, sees_all, photo, birth_month, birth_day on public.noel_members
  for each row execute function public.noel_log();

alter table public.noel_gifts add column received_at timestamptz;   -- « Déjà reçu », déclaré par le propriétaire

-- Moment où le propriétaire a déclaré le cadeau reçu, ou null
create or replace function public.noel_given_at(p_gift bigint)
returns timestamptz language sql stable set search_path = public as $$
  select received_at from public.noel_gifts where id = p_gift
$$;

-- Année où le cadeau a été reçu, ou null : déclaré reçu par le propriétaire (année de ce jour), sinon pris avant le dernier 26 décembre
-- (année de ce Noël).
create or replace function public.noel_received(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select case when gv is not null then extract(year from gv at time zone 'Europe/Paris')::int
              when t < public.noel_season_start() then extract(year from public.noel_season_start(t + interval '1 year') at time zone 'Europe/Paris')::int end
    from (select least((select c.claimed_at from public.noel_claims c where c.gift_id = p_gift),
                       (select min(s.created_at) from public.noel_shares s where s.gift_id = p_gift)) as t,
                 public.noel_given_at(p_gift) as gv) x
$$;
revoke all on function public.noel_given_at(bigint), public.noel_received(bigint) from public, anon, authenticated;

create or replace function public.noel_list(p_token text, p_member bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb; recv jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco,
             'taken', c.gift_id is not null,
             'mine', coalesce(c.member_id = me.id, false),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end),
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  end if;
  -- Cadeaux reçus aux Noëls passés : montrés à la personne (et à qui gère sa liste) une fois ce Noël passé, jamais avant (règle 1).
  if v_mine or public.noel_manages(me.id, who.id) then
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', g.note,
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'year', public.noel_received(g.id),
             -- Déclaré reçu par le propriétaire en cours d'année : le mois, pour « Reçu en mai 2027 »
             'given', to_char(public.noel_given_at(g.id) at time zone 'Europe/Paris', 'YYYY-MM'))
           order by public.noel_received(g.id) desc, g.title), '[]'::jsonb)
      into recv from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is not null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name, 'birth', case when who.birth_month is null then null else jsonb_build_array(who.birth_month, who.birth_day) end), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res, 'received', recv);
end $$;

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled
                from public.noel_shares s where s.member_id = me.id) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and public.noel_received(g.id) is null), '[]'::jsonb));
end $$;

-- Anniversaire : le mien, ou celui d'une liste que je gère. Mois et jour null tous les deux = effacer.
create or replace function public.noel_birthday(p_token text, p_member bigint, p_month int, p_day int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if v_id <> me.id and not public.noel_manages(me.id, v_id) then return jsonb_build_object('error', 'denied'); end if;
  if (p_month is null) <> (p_day is null) or (p_month is not null and (p_month not between 1 and 12 or p_day not between 1 and
       case when p_month = 2 then 29 when p_month in (4, 6, 9, 11) then 30 else 31 end)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_members set birth_month = p_month, birth_day = p_day where id = v_id;
  return jsonb_build_object('ok', true);
end $$;

-- « Déjà reçu » : le propriétaire, ou qui gère sa liste (jamais ceux qui offrent). Même réponse que le cadeau soit pris ou non (règle 1).
create or replace function public.noel_gift_received(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts set received_at = coalesce(received_at, now())
   where id = p_id and removed_at is null and (owner_id = me.id or public.noel_manages(me.id, owner_id));
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Ne plus être l'acheteur : impossible une fois le cadeau reçu (comme noel_release)
create or replace function public.noel_buyer(p_token text, p_gift bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not exists (select 1 from public.noel_shares where gift_id = p_gift and member_id = me.id) or public.noel_received(p_gift) is not null then
    return jsonb_build_object('error', 'denied');
  end if;
  if coalesce(p_on, false) then
    if exists (select 1 from public.noel_shares where gift_id = p_gift and buyer and member_id <> me.id) then return jsonb_build_object('error', 'taken'); end if;
    update public.noel_shares set buyer = true, settled = false where gift_id = p_gift and member_id = me.id;
  else
    update public.noel_shares set buyer = false, bought = false, paid = null where gift_id = p_gift and member_id = me.id;
  end if;
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
end $$;

revoke all on function public.noel_birthday(text,bigint,int,int), public.noel_gift_received(text,bigint) from public;
grant execute on function public.noel_birthday(text,bigint,int,int), public.noel_gift_received(text,bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-14-noel-multi (PAS encore appliquée) =====
-- Idées « plusieurs personnes peuvent l'offrir » (lot 4, 2 décembre 2026, demande de Dorian) : un bon livre, des chaussettes, une carte-cadeau…
-- - noel_gifts.multi (case à l'ajout et à la modification, noel_gift_save gagne p_multi et renvoie l'id).
-- - Table noel_multi_claims (une ligne par offrant) : noel_claims garde sa garantie « un seul offrant » pour les cadeaux ordinaires.
--   Fermée (RLS, aucune policy, revoke), journalisée, jamais vidée.
-- - Une offre est « en cours » jusqu'au 26 décembre qui suit (noel_multi_open) ; ensuite l'idée reste sur la liste, prête pour l'année suivante.
--   Les offres multi ne la font jamais passer dans « Déjà reçus » : seul le propriétaire le décide (noel_gift_received, comme pour les autres).
-- - noel_take / noel_release / noel_bought / noel_paid : la même chose pour une offre multi. noel_share refuse une idée multi
--   (chacun offre sa propre version).
-- - Passer une idée prise en multi : la prise ordinaire devient une offre multi. Repasser en ordinaire : les offres en cours la font « Prise par … ».
-- Règle 1 : le propriétaire ne reçoit que `multi` (sa case), jamais qui offre ni combien de fois ; noel_gift_save répond pareil.
-- Corrige aussi noel_admin_member_restore : depuis 2026-12-12-noel-offre, une participation journalisée avant cette migration n'avait pas
-- les colonnes obligatoires buyer / bought / settled (la restauration aurait échoué) ; un ancien acheteur ne redevient acheteur que si la place est libre.
-- Aucune donnée modifiée. Mise en ligne : migration AVANT la page.

alter table public.noel_gifts add column multi boolean not null default false;

create table public.noel_multi_claims (
  gift_id bigint not null references public.noel_gifts(id) on delete cascade,
  member_id bigint not null references public.noel_members(id) on delete cascade,
  claimed_at timestamptz not null default now(),
  bought boolean not null default false,
  paid numeric check (paid is null or (paid > 0 and paid < 100000)),   -- prix payé, jamais renvoyé au propriétaire
  primary key (gift_id, member_id)
);
alter table public.noel_multi_claims enable row level security;
revoke all on public.noel_multi_claims from anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_multi_claims for each row execute function public.noel_log();
create trigger noel_keep_all before truncate on public.noel_multi_claims for each statement execute function public.noel_no_delete();

-- Offre multi en cours : faite depuis le dernier 26 décembre
create or replace function public.noel_multi_open(p_claimed timestamptz)
returns boolean language sql stable set search_path = public as $$
  select p_claimed >= public.noel_season_start()
$$;

-- Reçu (année) ou null : déclaré reçu par le propriétaire, sinon pris avant le dernier 26 décembre. Idée multi : seules d'éventuelles
-- anciennes participations comptent ; les offres multi ne la retirent jamais.
create or replace function public.noel_received(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select case when gv is not null then extract(year from gv at time zone 'Europe/Paris')::int
              when t < public.noel_season_start() then extract(year from public.noel_season_start(t + interval '1 year') at time zone 'Europe/Paris')::int
         end
    from (select case when (select multi from public.noel_gifts where id = p_gift) then
                        (select min(s.created_at) from public.noel_shares s where s.gift_id = p_gift)
                      else least((select c.claimed_at from public.noel_claims c where c.gift_id = p_gift),
                                 (select min(s.created_at) from public.noel_shares s where s.gift_id = p_gift),
                                 (select min(mc.claimed_at) from public.noel_multi_claims mc where mc.gift_id = p_gift)) end as t,
                 public.noel_given_at(p_gift) as gv) x
$$;
revoke all on function public.noel_multi_open(timestamptz), public.noel_received(bigint) from public, anon, authenticated;

create or replace function public.noel_list(p_token text, p_member bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb; recv jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco, 'multi', g.multi)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco, 'multi', g.multi,
             -- Idée pour plusieurs (multi) : jamais « prise », on montre qui l'offre déjà cette saison (givers)
             'taken', not g.multi and (c.gift_id is not null or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))),
             'mine', coalesce(c.member_id = me.id, false)
                     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', case when not g.multi then coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end,
                            (select string_agg(m.name, ', ' order by mc.claimed_at) from public.noel_multi_claims mc join public.noel_members m on m.id = mc.member_id
                              where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))) end,
             'givers', case when g.multi then coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'mine', m.id = me.id) order by mc.claimed_at)
                              from public.noel_multi_claims mc join public.noel_members m on m.id = mc.member_id
                             where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at)), '[]'::jsonb) end,
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  end if;
  -- Cadeaux reçus aux Noëls passés : montrés à la personne (et à qui gère sa liste) une fois ce Noël passé, jamais avant (règle 1).
  if v_mine or public.noel_manages(me.id, who.id) then
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', g.note,
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'year', public.noel_received(g.id),
             -- Remis en cours d'année (« Marquer comme offert ») : le mois, pour « Offert en mai 2027 »
             'given', to_char(public.noel_given_at(g.id) at time zone 'Europe/Paris', 'YYYY-MM'))
           order by public.noel_received(g.id) desc, g.title), '[]'::jsonb)
      into recv from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is not null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name, 'birth', case when who.birth_month is null then null else jsonb_build_array(who.birth_month, who.birth_day) end), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res, 'received', recv);
end $$;

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled, 'multi', x.multi,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled, false as multi
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled, false
                from public.noel_shares s where s.member_id = me.id
              union all
              -- Mes offres sur une idée pour plusieurs, encore en cours (ni remise, ni d'un Noël passé)
              select mc.gift_id, mc.claimed_at, mc.bought, null, mc.paid, false, false, true
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and public.noel_received(g.id) is null), '[]'::jsonb));
end $$;

create or replace function public.noel_take(p_token text, p_gift bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- verrou sur la fiche : « je l'offre » et « je participe » ne peuvent pas se croiser
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  -- Sa propre liste : même réponse pour un cadeau libre ou pris
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null then
    return jsonb_build_object('error', 'denied');
  end if;
  if g.multi then
    -- Plusieurs offrants : une ligne par personne ; une offre d'un Noël passé repart à zéro (l'ancienne reste au journal)
    insert into public.noel_multi_claims(gift_id, member_id) values (p_gift, me.id)
      on conflict (gift_id, member_id) do update set claimed_at = now(), bought = false, paid = null
       where not public.noel_multi_open(noel_multi_claims.claimed_at);
    return jsonb_build_object('ok', true);
  end if;
  if exists (select 1 from public.noel_shares where gift_id = p_gift) then return jsonb_build_object('error', 'shared'); end if;
  if exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at)) then return jsonb_build_object('error', 'taken'); end if;
  insert into public.noel_claims(gift_id, claimed_by, member_id) values (p_gift, me.name, me.id);
  return jsonb_build_object('ok', true);
exception when unique_violation then
  return jsonb_build_object('error', 'taken');
end $$;

create or replace function public.noel_share(p_token text, p_gift bigint, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  -- Idée pour plusieurs : pas de participation, chacun offre sa propre version
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null or g.multi then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_amount is null or p_amount < 1 or p_amount >= 100000 then return jsonb_build_object('error', 'invalid'); end if;
  if exists (select 1 from public.noel_claims where gift_id = p_gift)
     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at)) then
    return jsonb_build_object('error', 'taken');
  end if;
  insert into public.noel_shares(gift_id, member_id, amount) values (p_gift, me.id, round(p_amount, 2))
    on conflict (gift_id, member_id) do update set amount = excluded.amount;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_release(p_token text, p_gift bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if public.noel_received(p_gift) is not null then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  -- Offre multi : seulement si elle est de cette saison (une offre d'un Noël passé reste)
  delete from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  return jsonb_build_object('ok', true);
end $$;

-- « C'est acheté », prix payé : ma prise, mon offre multi en cours, ou ma participation si je suis l'acheteur
create or replace function public.noel_bought(p_token text, p_gift bigint, p_bought boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_claims set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_multi_claims mc set bought = coalesce(p_bought, false) where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  end if;
  if not found then
    update public.noel_shares set bought = coalesce(p_bought, false) where gift_id = p_gift and member_id = me.id and buyer;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_paid(p_token text, p_gift bigint, p_paid numeric)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_paid is not null and not (p_paid > 0 and p_paid < 100000) then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_claims set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id;
  if not found then
    update public.noel_multi_claims mc set paid = round(p_paid, 2) where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  end if;
  if not found then
    update public.noel_shares set paid = round(p_paid, 2) where gift_id = p_gift and member_id = me.id and buyer;
    if not found then return jsonb_build_object('error', 'denied'); end if;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Ajouter, modifier : p_multi (null = inchangé, faux à l'ajout) ; renvoie l'id. Même réponse que l'idée soit prise ou non (règle 1).
drop function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint);
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null,
                                                 p_multi boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint; v_id bigint;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    v_owner := coalesce(p_owner, me.id);
    if v_owner <> me.id and not public.noel_manages(me.id, v_owner)
       and not (me.is_admin and exists (select 1 from public.noel_members where id = v_owner)) then
      return jsonb_build_object('error', 'denied');
    end if;
    if (select count(*) from public.noel_gifts where owner_id = v_owner and removed_at is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top, multi)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false), coalesce(p_multi, false)) returning id into v_id;
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    v_id := prev.id;
    -- Passée en « plusieurs » alors qu'elle est prise : la prise devient une offre multi (sans rien en dire)
    if coalesce(p_multi, prev.multi) and not prev.multi and public.noel_received(prev.id) is null then
      insert into public.noel_multi_claims(gift_id, member_id, claimed_at, bought, paid)
        select c.gift_id, c.member_id, c.claimed_at, c.bought, c.paid from public.noel_claims c
         where c.gift_id = prev.id and c.member_id is not null
        on conflict do nothing;
      delete from public.noel_claims where gift_id = prev.id and member_id is not null;
    end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false), multi = coalesce(p_multi, prev.multi),
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Supprimer un compte : ce que la personne offrait est libéré (gardé au journal, à la même heure que removed_at)
create or replace function public.noel_admin_member_remove(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set removed_at = now(), pin_hash = null, invite_hash = null,
      -- date passée : après restauration, l'administrateur propose « Réinitialiser le code »
      reset_until = case when pin_hash is not null or reset_until is not null then now() end
   where id = p_member and not is_admin and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  delete from public.noel_sessions where member_id = p_member;
  delete from public.noel_group_members where member_id = p_member;
  delete from public.noel_claims where member_id = p_member;
  delete from public.noel_shares where member_id = p_member;
  delete from public.noel_multi_claims where member_id = p_member;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_admin_member_restore(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_at timestamptz;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  select removed_at into v_at from public.noel_members where id = p_member for update;
  if v_at is null then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set removed_at = null where id = p_member;
  insert into public.noel_group_members(group_id, member_id)
    select (j.data ->> 'group_id')::bigint, p_member from public.noel_journal j
     where j.tbl = 'noel_group_members' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and exists (select 1 from public.noel_groups g where g.id = (j.data ->> 'group_id')::bigint)
    on conflict do nothing;
  -- Ses réservations et participations reviennent, sauf si quelqu'un d'autre a pris le cadeau entre-temps
  insert into public.noel_claims
    select r.* from public.noel_journal j, jsonb_populate_record(null::public.noel_claims, j.data) r
     where j.tbl = 'noel_claims' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and not exists (select 1 from public.noel_shares s where s.gift_id = r.gift_id)
    on conflict do nothing;
  -- Colonnes nommées : une ligne journalisée avant 2026-12-12-noel-offre n'a ni buyer, ni bought, ni settled
  insert into public.noel_shares(gift_id, member_id, amount, created_at, buyer, bought, settled, paid)
    select r.gift_id, r.member_id, r.amount, r.created_at,
           coalesce(r.buyer, false) and not exists (select 1 from public.noel_shares b where b.gift_id = r.gift_id and b.buyer),
           coalesce(r.bought, false), coalesce(r.settled, false), r.paid
      from public.noel_journal j, jsonb_populate_record(null::public.noel_shares, j.data) r
     where j.tbl = 'noel_shares' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
       and not exists (select 1 from public.noel_claims c where c.gift_id = r.gift_id)
    on conflict do nothing;
  insert into public.noel_multi_claims
    select r.* from public.noel_journal j, jsonb_populate_record(null::public.noel_multi_claims, j.data) r
     where j.tbl = 'noel_multi_claims' and j.op = 'delete' and j.at = v_at and (j.data ->> 'member_id')::bigint = p_member
    on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean) from public;
grant execute on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean) to anon, authenticated;

notify pgrst, 'reload schema';

-- Stickers sur toute la liste (2 décembre 2026, demande de Dorian) : y passe de 0..100 (600 px au plus) à 0..1000 (6 000 px).
-- y reste en points de 6 px depuis le haut de la liste. Les styles déjà enregistrés restent valides (0..100 est inclus).
-- Redéfinit noel_style_clean et noel_gift_deco, copie EXACTE de 2026-12-09-noel-galaxie sauf la borne de y ; aucune table touchée.
-- supabase/functions/style-parity.test.mjs compare désormais la page à CETTE migration.
-- Mise en ligne : migration AVANT la page (sinon un sticker posé sous 600 px est refusé : « invalid »).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 24 else 40 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

create or replace function public.noel_gift_deco(p_token text, p_id bigint, p_deco jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; o jsonb := '{}'; k text; v jsonb; s text; t text;
        colors text[] := array['rouge','or','bleu','violet','rose','orange','ardoise','sapin'];
        emojis text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                               '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                               '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                               '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                               '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                               '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                               '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                               '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                               '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                               '🎏','🏯','🐲'];
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_id and removed_at is null;
  if g.id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id) or me.is_admin) then return jsonb_build_object('error', 'denied'); end if;
  if p_deco is null or p_deco = '{}'::jsonb or p_deco = 'null'::jsonb then
    update public.noel_gifts set deco = null where id = g.id;
    return jsonb_build_object('ok', true);
  end if;
  if jsonb_typeof(p_deco) <> 'object' then return jsonb_build_object('error', 'invalid'); end if;
  for k, v in select key, value from jsonb_each(p_deco) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'tg' or k = 'sc' then
      t := public.noel_clean_txt(v, case k when 'tg' then 20 else 30 end);
      if t is null then return jsonb_build_object('error', 'invalid'); end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'hc' then
      if s is null or not (s = any(colors)) then return jsonb_build_object('error', 'invalid'); end if;
      if s <> 'sapin' then o := o || jsonb_build_object('hc', s); end if;
    elsif k = 'w' then
      if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric not in (1, 2, 3) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('w', (v #>> '{}')::int);
    elsif k = 'em' then
      if s is null or not (s = any(emojis)) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('em', s);
    elsif k = 'bg' then
      if v <> '1'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('bg', 1);
    else
      return jsonb_build_object('error', 'invalid');
    end if;
  end loop;
  update public.noel_gifts set deco = nullif(o, '{}'::jsonb) where id = g.id;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_style_clean(bigint,jsonb) from public, anon, authenticated;
revoke all on function public.noel_gift_deco(text,bigint,jsonb) from public;
grant execute on function public.noel_gift_deco(text,bigint,jsonb) to anon, authenticated;

notify pgrst, 'reload schema';

-- Accueil « 2 idées restantes » et suggestions pour le site (2 décembre 2026, demandes de Dorian).
-- 1. noel_home : chaque personne de mes groupes et chaque liste que je gère gagne `free` (idées encore libres : la règle de `taken`
--    de noel_list ; une idée pour plusieurs reste libre). Jamais pour moi-même (règle 1 : `me` garde seulement `count`).
--    Copie de noel_home de 2026-12-14-noel-multi, `free` ajouté.
-- 2. Table noel_suggestions (fermée : RLS, aucune policy, revoke ; jamais effacée, `done_at` pour « Lu ») :
--    noel_suggest (tout membre, 1 000 caractères, 10 par heure), noel_suggestions (administrateur : toutes, les plus récentes d'abord),
--    noel_suggestion_done (administrateur : marquer lue, ou non lue).
-- Mise en ligne : migration AVANT la page.

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled, 'multi', x.multi,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled, false as multi
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled, false
                from public.noel_shares s where s.member_id = me.id
              union all
              -- Mes offres sur une idée pour plusieurs, encore en cours (ni remise, ni d'un Noël passé)
              select mc.gift_id, mc.claimed_at, mc.bought, null, mc.paid, false, false, true
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and public.noel_received(g.id) is null), '[]'::jsonb));
end $$;


create table public.noel_suggestions (
  id bigserial primary key,
  member_id bigint not null references public.noel_members(id),
  body text not null check (char_length(body) between 1 and 1000),
  created_at timestamptz not null default now(),
  done_at timestamptz
);
alter table public.noel_suggestions enable row level security;
revoke all on public.noel_suggestions from public, anon, authenticated;
revoke all on sequence public.noel_suggestions_id_seq from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_suggestions for each row execute function public.noel_log();
create trigger noel_suggestions_nodelete before delete on public.noel_suggestions for each row execute function public.noel_no_delete();

create or replace function public.noel_suggest(p_token text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v text := btrim(coalesce(p_body, ''));
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if v = '' or char_length(v) > 1000 then return jsonb_build_object('error', 'invalid'); end if;
  if (select count(*) from public.noel_suggestions where member_id = me.id and created_at > now() - interval '1 hour') >= 10 then
    return jsonb_build_object('error', 'throttled');
  end if;
  insert into public.noel_suggestions(member_id, body) values (me.id, v);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_suggestions(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('suggestions', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', m.name, 'body', s.body,
           'at', to_char(s.created_at at time zone 'Europe/Paris', 'YYYY-MM-DD'), 'done', s.done_at is not null) order by s.done_at is not null, s.created_at desc)
         from public.noel_suggestions s join public.noel_members m on m.id = s.member_id), '[]'::jsonb));
end $$;

create or replace function public.noel_suggestion_done(p_token text, p_id bigint, p_done boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_suggestions set done_at = case when p_done then coalesce(done_at, now()) end where id = p_id;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_suggest(text,text), public.noel_suggestions(text), public.noel_suggestion_done(text,bigint,boolean) from public;
grant execute on function public.noel_suggest(text,text), public.noel_suggestions(text), public.noel_suggestion_done(text,bigint,boolean) to anon, authenticated;

notify pgrst, 'reload schema';

-- Fiche de l'accueil réglée dans le profil (2 décembre 2026, demande de Dorian) : deux clés de style en plus,
-- tc (couleur de la fiche, une des 8 couleurs) et te (emoji du coin, un des emojis). av et fr existaient déjà.
-- Redéfinit noel_style_clean et noel_gift_deco, copie EXACTE de 2026-12-15-noel-stickers plus ces deux clés ; aucune table touchée.
-- supabase/functions/style-parity.test.mjs compare désormais la page à CETTE migration.
-- Mise en ligne : migration AVANT la page (sinon « invalid » au premier réglage de la fiche).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 24 else 40 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

create or replace function public.noel_gift_deco(p_token text, p_id bigint, p_deco jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; o jsonb := '{}'; k text; v jsonb; s text; t text;
        colors text[] := array['rouge','or','bleu','violet','rose','orange','ardoise','sapin'];
        emojis text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                               '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                               '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                               '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                               '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                               '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                               '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                               '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                               '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                               '🎏','🏯','🐲'];
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_id and removed_at is null;
  if g.id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id) or me.is_admin) then return jsonb_build_object('error', 'denied'); end if;
  if p_deco is null or p_deco = '{}'::jsonb or p_deco = 'null'::jsonb then
    update public.noel_gifts set deco = null where id = g.id;
    return jsonb_build_object('ok', true);
  end if;
  if jsonb_typeof(p_deco) <> 'object' then return jsonb_build_object('error', 'invalid'); end if;
  for k, v in select key, value from jsonb_each(p_deco) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'tg' or k = 'sc' then
      t := public.noel_clean_txt(v, case k when 'tg' then 20 else 30 end);
      if t is null then return jsonb_build_object('error', 'invalid'); end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'hc' then
      if s is null or not (s = any(colors)) then return jsonb_build_object('error', 'invalid'); end if;
      if s <> 'sapin' then o := o || jsonb_build_object('hc', s); end if;
    elsif k = 'w' then
      if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric not in (1, 2, 3) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('w', (v #>> '{}')::int);
    elsif k = 'em' then
      if s is null or not (s = any(emojis)) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('em', s);
    elsif k = 'bg' then
      if v <> '1'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('bg', 1);
    else
      return jsonb_build_object('error', 'invalid');
    end if;
  end loop;
  update public.noel_gifts set deco = nullif(o, '{}'::jsonb) where id = g.id;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_style_clean(bigint,jsonb) from public, anon, authenticated;
revoke all on function public.noel_gift_deco(text,bigint,jsonb) from public;
grant execute on function public.noel_gift_deco(text,bigint,jsonb) to anon, authenticated;

notify pgrst, 'reload schema';

-- Notifications sur le téléphone (2 décembre 2026, demande de Dorian).
-- À appliquer après 2026-12-17-noel-fiche, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- 1. noel_push_subs : un abonnement par appareil (adresse du service de notifications du navigateur + ses deux clés publiques).
--    Rien de secret : sans la clé privée du serveur (VAPID_PRIVATE_KEY, dans Coolify), personne ne peut rien y envoyer.
--    Pas des données de liste : pas de journal, un abonnement se supprime (désactivation, déconnexion, appareil disparu).
-- 2. noel_push_sent : ce qui a déjà été annoncé, pour ne jamais répéter (une ligne par personne, type et liste).
-- 3. Ce qui est annoncé (noel_push_due, appelée par le serveur toutes les 10 minutes, de 9 h à 21 h, heure de Paris : l'heure est
--    décidée par le serveur, server/push.ts) :
--    - « 🎁 Léa a ajouté 2 idées » : ajouts sur une liste que je vois et qui partage un groupe avec moi (pas les listes que je gère),
--      au moins 15 minutes après l'ajout (on laisse finir), au plus une fois toutes les 6 heures par liste. Plusieurs listes : un seul message.
--    - « 🎂 Anniversaire de Papi dans 7 jours » : une fois par an.
--    Règle 1 : JAMAIS rien sur sa propre liste (ni réservation, ni participation, ni rien d'autre) : seules les listes des AUTRES sont annoncées.
-- Les fonctions noel_push_due et noel_push_result sont réservées à la clé de service (jamais relayées de l'extérieur : server/main.ts).
-- Mise en ligne : migration AVANT la page.

create table public.noel_push_subs (
  endpoint text primary key check (endpoint ~ '^https://[^\s]+$' and char_length(endpoint) <= 1000),
  member_id bigint not null references public.noel_members(id),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{40,200}$'),
  auth text not null check (auth ~ '^[A-Za-z0-9_-]{10,100}$'),
  created_at timestamptz not null default now(),
  fails int not null default 0
);
create index noel_push_subs_member on public.noel_push_subs (member_id);
alter table public.noel_push_subs enable row level security;
revoke all on public.noel_push_subs from public, anon, authenticated;

create table public.noel_push_sent (
  member_id bigint not null references public.noel_members(id),
  kind text not null check (kind in ('idees', 'anniv')),
  owner_id bigint not null references public.noel_members(id),
  at timestamptz not null default now(),
  primary key (member_id, kind, owner_id)
);
alter table public.noel_push_sent enable row level security;
revoke all on public.noel_push_sent from public, anon, authenticated;

-- Abonner cet appareil (le compte connecté le reprend s'il appartenait à un autre compte). 10 appareils au plus par personne.
create or replace function public.noel_push_save(p_token text, p_endpoint text, p_p256dh text, p_auth text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if coalesce(p_endpoint, '') !~ '^https://[^\s]+$' or char_length(p_endpoint) > 1000
     or coalesce(p_p256dh, '') !~ '^[A-Za-z0-9_-]{40,200}$' or coalesce(p_auth, '') !~ '^[A-Za-z0-9_-]{10,100}$' then
    return jsonb_build_object('error', 'invalid');
  end if;
  insert into public.noel_push_subs(endpoint, member_id, p256dh, auth) values (p_endpoint, me.id, p_p256dh, p_auth)
  on conflict (endpoint) do update set member_id = excluded.member_id, p256dh = excluded.p256dh, auth = excluded.auth,
    created_at = case when noel_push_subs.member_id = excluded.member_id then noel_push_subs.created_at else now() end, fails = 0;
  delete from public.noel_push_subs where member_id = me.id and endpoint in
    (select endpoint from public.noel_push_subs where member_id = me.id order by created_at desc offset 10);
  return jsonb_build_object('ok', true);
end $$;

-- Désabonner cet appareil (bouton, ou déconnexion)
create or replace function public.noel_push_delete(p_token text, p_endpoint text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  delete from public.noel_push_subs where endpoint = p_endpoint and member_id = me.id;
  return jsonb_build_object('ok', true);
end $$;

-- Ce qu'il faut envoyer maintenant, déjà noté comme envoyé (un seul serveur à la fois : verrou). Clé de service seulement.
-- Renvoie {items:[{endpoint, p256dh, auth, title, body, url, tag}]}, une entrée par appareil.
create or replace function public.noel_push_due()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_in7 date := (now() at time zone 'Europe/Paris')::date + 7;
  v_msgs jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('noel_push_due'));
  drop table if exists pd_who, pd_pairs, pd_idees, pd_anniv;   -- appel répété dans la même transaction (essais)

  -- Personnes qui peuvent recevoir : un appareil abonné, un compte actif et au moins une session ouverte
  create temp table pd_who on commit drop as
    select m.id, (select min(s.created_at) from public.noel_push_subs s where s.member_id = m.id) as since
      from public.noel_members m
     where m.removed_at is null
       and exists (select 1 from public.noel_push_subs s where s.member_id = m.id)
       and exists (select 1 from public.noel_sessions x where x.member_id = m.id);

  -- Listes des AUTRES que je vois et avec qui je partage un groupe (jamais la mienne, jamais celles que je gère)
  create temp table pd_pairs on commit drop as
    select w.id as member_id, w.since, o.id as owner_id, o.name as owner_name, o.birth_month, o.birth_day
      from pd_who w join public.noel_members o on o.id <> w.id and o.removed_at is null and o.has_list
     where not public.noel_manages(w.id, o.id)
       and public.noel_sees(w.id, o.id)
       and exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                    where a.member_id = w.id and b.member_id = o.id);

  -- 1. Nouvelles idées : depuis l'abonnement, la dernière visite de la liste et la dernière annonce ; 15 min d'attente ; 6 h entre deux
  create temp table pd_idees on commit drop as
    select p.member_id, p.owner_id, p.owner_name, count(*) as n
      from pd_pairs p join public.noel_gifts g on g.owner_id = p.owner_id
     where g.removed_at is null and public.noel_received(g.id) is null
       and g.created_at < now() - interval '15 minutes'
       and g.created_at > greatest(p.since,
             (select ls.seen_at from public.noel_list_seen ls where ls.member_id = p.member_id and ls.owner_id = p.owner_id),
             (select ps.at from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '6 hours')
     group by p.member_id, p.owner_id, p.owner_name;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'idees', owner_id from pd_idees
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- 2. Anniversaire dans 7 jours (29 février : le 28 les années non bissextiles), une fois par an
  create temp table pd_anniv on commit drop as
    select p.member_id, p.owner_id, p.owner_name from pd_pairs p
     where p.birth_month is not null
       and (( p.birth_month = extract(month from v_in7) and p.birth_day = extract(day from v_in7))
         or ( p.birth_month = 2 and p.birth_day = 29 and extract(month from v_in7) = 2 and extract(day from v_in7) = 28
              and extract(day from (date_trunc('year', v_in7) + interval '1 month 28 days')::date) <> 29))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'anniv' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '300 days');
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'anniv', owner_id from pd_anniv
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Un message par personne et par type (plusieurs listes : un seul message), puis un envoi par appareil
  with msg as (
    select member_id,
           case when count(*) = 1 then '🎁 ' || min(owner_name) || case when sum(n) > 1 then ' a ajouté ' || sum(n) || ' idées' else ' a ajouté une idée' end
                else '🎁 Nouvelles idées sur ' || count(*) || ' listes' end as title,
           case when count(*) = 1 then 'Touche pour voir sa liste.'
                else string_agg(owner_name, ', ' order by owner_name) || ' ont ajouté des idées.' end as body,
           case when count(*) = 1 then '/#liste/' || min(owner_id) else '/#' end as url,
           'idees' as tag
      from pd_idees group by member_id
    union all
    select member_id, '🎂 Anniversaire de ' || owner_name || ' dans 7 jours', 'Regarde sa liste pour trouver une idée.',
           '/#liste/' || owner_id, 'anniv-' || owner_id
      from pd_anniv)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', msg.title, 'body', msg.body, 'url', msg.url, 'tag', msg.tag)), '[]'::jsonb)
    into v_msgs
    from msg join public.noel_push_subs s on s.member_id = msg.member_id;
  return jsonb_build_object('items', v_msgs);
end $$;

-- Résultat d'un envoi : appareil disparu (404, 410) → supprimé ; autre échec → compté, supprimé après 20 ; réussite → compteur remis à 0.
create or replace function public.noel_push_result(p_endpoint text, p_ok boolean, p_gone boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_gone then delete from public.noel_push_subs where endpoint = p_endpoint; return; end if;
  if p_ok then update public.noel_push_subs set fails = 0 where endpoint = p_endpoint and fails <> 0; return; end if;
  update public.noel_push_subs set fails = fails + 1 where endpoint = p_endpoint;
  delete from public.noel_push_subs where endpoint = p_endpoint and fails >= 20;
end $$;

revoke all on function public.noel_push_save(text,text,text,text), public.noel_push_delete(text,text),
  public.noel_push_due(), public.noel_push_result(text,boolean,boolean) from public, anon, authenticated;
grant execute on function public.noel_push_save(text,text,text,text), public.noel_push_delete(text,text) to anon, authenticated;
grant execute on function public.noel_push_due(), public.noel_push_result(text,boolean,boolean) to service_role;

-- Corrections (2 décembre 2026).
-- À appliquer après 2026-12-18-noel-notifications, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- 1. Profil enfant géré par deux personnes : si Papa a mis une photo (couverture ou sticker photo) sur la liste de Léo, Maman recevait
--    « invalid » à chaque changement de style de Léo (noel_style_clean exigeait que TOUTES les photos soient à celui qui enregistre).
--    Désormais, une photo déjà présente dans le style actuel de la liste est acceptée ; une NOUVELLE photo doit toujours être à soi.
--    noel_style_clean prend un 3e paramètre (p_keep, le style actuel) ; sinon copie EXACTE de 2026-12-17-noel-fiche.
-- 2. Plafond de 100 idées : les cadeaux de « Déjà reçus » ne comptent plus (noel_received non nul).
--    noel_gift_save : copie EXACTE de 2026-12-14-noel-multi sauf ce compte.
-- 3. « Je l'ai déjà reçu » pendant qu'un proche l'offrait : le cadeau disparaissait sans un mot de son « J'offre ».
--    noel_home.offering le garde jusqu'au 26 décembre suivant, avec `received` (alerte dans la page) ; noel_release permet alors
--    de le retirer de « J'offre » (le cadeau reste dans « Déjà reçus » du propriétaire : received_at ne bouge pas).
--    noel_home : copie EXACTE de 2026-12-16-noel-suggestions sauf `received` et le filtre ; noel_release : copie de 2026-12-14-noel-multi.
-- Aucune table touchée. supabase/functions/style-parity.test.mjs compare désormais la page à CETTE migration.

drop function public.noel_style_clean(bigint, jsonb);
create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 24 else 40 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

create or replace function public.noel_style_save(p_token text, p_member bigint, p_style jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_target bigint; v_new jsonb; v_old jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_target := coalesce(p_member, me.id);
  if v_target <> me.id and not public.noel_manages(me.id, v_target) then return jsonb_build_object('error', 'denied'); end if;
  select style into v_old from public.noel_members where id = v_target and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  if p_style is null or p_style = '{}'::jsonb or p_style = 'null'::jsonb then
    update public.noel_members set style = null where id = v_target;
    return jsonb_build_object('ok', true);
  end if;
  v_new := public.noel_style_clean(me.id, p_style, v_old);
  if v_new is null then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set style = nullif(v_new, '{}'::jsonb) where id = v_target;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null,
                                                 p_multi boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint; v_id bigint;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    v_owner := coalesce(p_owner, me.id);
    if v_owner <> me.id and not public.noel_manages(me.id, v_owner)
       and not (me.is_admin and exists (select 1 from public.noel_members where id = v_owner)) then
      return jsonb_build_object('error', 'denied');
    end if;
    if (select count(*) from public.noel_gifts g where g.owner_id = v_owner and g.removed_at is null
        and public.noel_received(g.id) is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top, multi)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false), coalesce(p_multi, false)) returning id into v_id;
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    v_id := prev.id;
    -- Passée en « plusieurs » alors qu'elle est prise : la prise devient une offre multi (sans rien en dire)
    if coalesce(p_multi, prev.multi) and not prev.multi and public.noel_received(prev.id) is null then
      insert into public.noel_multi_claims(gift_id, member_id, claimed_at, bought, paid)
        select c.gift_id, c.member_id, c.claimed_at, c.bought, c.paid from public.noel_claims c
         where c.gift_id = prev.id and c.member_id is not null
        on conflict do nothing;
      delete from public.noel_claims where gift_id = prev.id and member_id is not null;
    end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false), multi = coalesce(p_multi, prev.multi),
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          -- « Je l'ai déjà reçu » posé par la personne pendant que je l'offrais : je suis prévenu (rien n'en revient à la personne)
          'received', g.received_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled, 'multi', x.multi,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled, false as multi
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled, false
                from public.noel_shares s where s.member_id = me.id
              union all
              -- Mes offres sur une idée pour plusieurs, encore en cours (ni remise, ni d'un Noël passé)
              select mc.gift_id, mc.claimed_at, mc.bought, null, mc.paid, false, false, true
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and (public.noel_received(g.id) is null
              or (g.received_at >= public.noel_season_start() and x.at >= public.noel_season_start()))), '[]'::jsonb));
end $$;

create or replace function public.noel_release(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- Un cadeau d'un Noël passé ne se libère pas (il reviendrait sur la liste) ; un cadeau déclaré reçu cette saison, si
  if public.noel_received(p_gift) is not null
     and not exists (select 1 from public.noel_gifts g where g.id = p_gift and g.received_at >= public.noel_season_start()) then
    return jsonb_build_object('error', 'denied');
  end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  -- Offre multi : seulement si elle est de cette saison (une offre d'un Noël passé reste)
  delete from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_style_clean(bigint,jsonb,jsonb) from public, anon, authenticated;
revoke all on function public.noel_style_save(text,bigint,jsonb) from public;
grant execute on function public.noel_style_save(text,bigint,jsonb) to anon, authenticated;
revoke all on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean) from public;
grant execute on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean) to anon, authenticated;

notify pgrst, 'reload schema';
-- Réponses aux suggestions (2 décembre 2026, demande de Dorian).
-- Chacun voit ses propres suggestions envoyées, avec la réponse de l'administrateur en dessous ; l'administrateur répond depuis #idee.
-- 1. noel_suggestions gagne `reply` (1 000 caractères au plus) et `replied_at`. Table toujours fermée, jamais effacée, journalisée
--    (déclencheur noel_journal_trg de 2026-12-16-noel-suggestions : chaque réponse modifiée garde l'état d'avant).
-- 2. noel_suggestions (administrateur) renvoie aussi la réponse.
-- 3. noel_suggestion_reply (administrateur) : pose, change ou efface (texte vide) la réponse ; répondre marque la suggestion lue.
-- 4. noel_my_suggestions (tout membre) : SES suggestions seulement, les plus récentes d'abord (50 au plus), avec la réponse.
-- Aucun lien avec les listes ni les réservations (règle 1). Mise en ligne : migration AVANT la page.

alter table public.noel_suggestions
  add column reply text check (reply is null or char_length(reply) between 1 and 1000),
  add column replied_at timestamptz;

create or replace function public.noel_suggestions(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('suggestions', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', m.name, 'body', s.body,
           'at', to_char(s.created_at at time zone 'Europe/Paris', 'YYYY-MM-DD'), 'done', s.done_at is not null, 'reply', s.reply) order by s.done_at is not null, s.created_at desc)
         from public.noel_suggestions s join public.noel_members m on m.id = s.member_id), '[]'::jsonb));
end $$;

create or replace function public.noel_suggestion_reply(p_token text, p_id bigint, p_reply text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v text := nullif(btrim(coalesce(p_reply, '')), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  if char_length(v) > 1000 then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_suggestions
     set reply = v,
         replied_at = case when v is null then null when v is distinct from reply then now() else replied_at end,
         done_at = case when v is null then done_at else coalesce(done_at, now()) end
   where id = p_id;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_my_suggestions(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('suggestions', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'body', x.body,
           'at', to_char(x.created_at at time zone 'Europe/Paris', 'YYYY-MM-DD'), 'reply', x.reply,
           'replied', to_char(x.replied_at at time zone 'Europe/Paris', 'YYYY-MM-DD"T"HH24:MI:SS')) order by x.created_at desc)
         from (select * from public.noel_suggestions s where s.member_id = me.id order by s.created_at desc limit 50) x), '[]'::jsonb));
end $$;

revoke all on function public.noel_suggestion_reply(text,bigint,text), public.noel_my_suggestions(text) from public;
grant execute on function public.noel_suggestion_reply(text,bigint,text), public.noel_my_suggestions(text) to anon, authenticated;

notify pgrst, 'reload schema';
-- Réactions sur la déco d'une liste (2 décembre 2026, demande de Dorian) : un seul bouton « 💚 Bravo pour la déco », sans texte libre.
-- Jamais lié aux cadeaux ni aux réservations (règle 1) : la réaction porte sur la LISTE (son style), pas sur un cadeau.
-- Limite acceptée : une réaction montre au propriétaire que la personne a ouvert sa liste.
-- 1. Table noel_style_likes (fermée : RLS, aucune policy, revoke) : une ligne par personne et par liste, jamais effacée ;
--    retirer sa réaction = liked_at null. Journalisée (noel_log) et protégée contre delete / truncate (noel_no_delete).
-- 2. noel_style_like(p_token, p_member, p_on) : quelqu'un qui VOIT la liste (noel_sees), ni le propriétaire ni qui la gère,
--    seulement si la liste est décorée (style non vide).
-- 3. noel_style_likes(p_token, p_member) : propriétaire et gestionnaires → prénoms ; les autres → leur propre réaction et le nombre.
--    Les comptes supprimés ne comptent pas.
-- Mise en ligne : migration AVANT la page.

create table public.noel_style_likes (
  owner_id bigint not null references public.noel_members(id),
  member_id bigint not null references public.noel_members(id),
  liked_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (owner_id, member_id),
  check (owner_id <> member_id)
);
alter table public.noel_style_likes enable row level security;
revoke all on public.noel_style_likes from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_style_likes for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_style_likes for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_style_likes for each statement execute function public.noel_no_delete();

create or replace function public.noel_style_like(p_token text, p_member bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); st jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or p_member = me.id or public.noel_manages(me.id, p_member) or not public.noel_sees(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  select style into st from public.noel_members where id = p_member and removed_at is null;
  if st is null or st = '{}'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_style_likes as l (owner_id, member_id, liked_at) values (p_member, me.id, case when p_on then now() end)
  on conflict (owner_id, member_id) do update
    set liked_at = case when p_on then coalesce(l.liked_at, now()) end
    where l.liked_at is distinct from case when p_on then coalesce(l.liked_at, now()) end;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_style_likes(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not public.noel_sees(me.id, p_member) then return jsonb_build_object('error', 'denied'); end if;
  select count(*) into n from public.noel_style_likes l join public.noel_members m on m.id = l.member_id
   where l.owner_id = p_member and l.liked_at is not null and m.removed_at is null;
  if p_member = me.id or public.noel_manages(me.id, p_member) then
    return jsonb_build_object('count', n, 'names', coalesce((select jsonb_agg(m.name order by l.liked_at)
      from public.noel_style_likes l join public.noel_members m on m.id = l.member_id
     where l.owner_id = p_member and l.liked_at is not null and m.removed_at is null), '[]'::jsonb));
  end if;
  return jsonb_build_object('count', n, 'mine', exists (select 1 from public.noel_style_likes l
    where l.owner_id = p_member and l.member_id = me.id and l.liked_at is not null));
end $$;

revoke all on function public.noel_style_like(text,bigint,boolean), public.noel_style_likes(text,bigint) from public;
grant execute on function public.noel_style_like(text,bigint,boolean), public.noel_style_likes(text,bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- « Depuis ta dernière visite » (2 décembre 2026, choix de Dorian : une fenêtre à l'arrivée, pas une page à part).
-- Ce qui s'est passé sur les listes des AUTRES depuis la dernière visite : jamais rien sur les réservations de sa propre liste (règle 1).
-- Compté PAR LISTE (« Sur la liste de Papi : 2 cadeaux pris »), jamais par personne qui offre : « Léa a pris 2 cadeaux » sans dire où
-- laisserait deviner, par élimination, qu'ils sont sur sa propre liste.
-- 1. Table noel_since (fermée : RLS, aucune policy, revoke) : date de la dernière visite, une ligne par compte, sur le serveur
--    (pas sur l'appareil : passer du téléphone à l'ordinateur ne remontre pas les mêmes nouvelles). Pas une donnée de liste : non journalisée.
-- 2. noel_since(p_token) : la première fois, note la date et ne renvoie rien (rien d'ancien). Ensuite, depuis la dernière visite :
--    people  : listes de mes groupes et listes que je gère (pas les listes vues seulement comme administrateur) : idées ajoutées
--              (pas pour une liste que je gère, c'est moi qui les ajoute) et cadeaux pris, participations ou offres « à plusieurs »
--              par d'autres que moi, avec leurs prénoms (déjà visibles sur la liste : « Pris par X ») ;
--    offers  : ce que j'offre et qui a changé, a été retiré ou déclaré déjà reçu (comme l'alerte de « J'offre ») ;
--    likes   : « Bravo pour la déco » reçus sur ma liste ou une liste que je gère (prénoms, déjà visibles sous la liste) ;
--    replies : réponses de Dorian à mes suggestions.
-- 3. noel_since_done(p_token, p_at) : la fenêtre a été vue (ou il n'y avait rien) ; p_at = le `now` renvoyé par noel_since, pour ne
--    rien perdre de ce qui arrive entre les deux appels.
-- Mise en ligne : migration AVANT la page.

create table public.noel_since (
  member_id bigint primary key references public.noel_members(id),
  seen_at timestamptz not null default now()
);
alter table public.noel_since enable row level security;
revoke all on public.noel_since from public, anon, authenticated;

create or replace function public.noel_since(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); t timestamptz; v_now timestamptz := now(); s0 timestamptz := public.noel_season_start();
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select seen_at into t from public.noel_since where member_id = me.id;
  if t is null then
    insert into public.noel_since (member_id, seen_at) values (me.id, v_now) on conflict (member_id) do nothing;
    return jsonb_build_object('now', v_now, 'since', null);
  end if;
  return jsonb_build_object('now', v_now, 'since', t,
    'people', coalesce((
      with o as (
        select m.id, m.name, public.noel_manages(me.id, m.id) as kid
          from public.noel_members m
         where m.id <> me.id and m.removed_at is null and public.noel_sees(me.id, m.id)
           and (public.noel_manages(me.id, m.id)
                or exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                            where a.member_id = me.id and b.member_id = m.id))),
      -- Prises, participations et offres « à plusieurs » faites depuis la dernière visite, par d'autres que moi, sur des cadeaux encore sur la liste
      acts as (
        select g.owner_id, a.gift_id, a.member_id
          from (select c.gift_id, c.member_id, c.claimed_at as at from public.noel_claims c
                union all select s.gift_id, s.member_id, s.created_at from public.noel_shares s
                union all select mc.gift_id, mc.member_id, mc.claimed_at from public.noel_multi_claims mc) a
          join public.noel_gifts g on g.id = a.gift_id
         where a.at > t and a.at >= s0 and a.member_id is distinct from me.id
           and g.removed_at is null and public.noel_received(g.id) is null),
      x as (
        select o.id, o.name, o.kid,
               case when o.kid then 0 else (select count(*) from public.noel_gifts g where g.owner_id = o.id and g.removed_at is null
                                              and g.created_at > t and public.noel_received(g.id) is null) end as ideas,
               (select count(distinct a.gift_id) from acts a where a.owner_id = o.id) as taken,
               (select coalesce(jsonb_agg(n.name order by n.name), '[]'::jsonb) from (select distinct m.name from acts a
                  join public.noel_members m on m.id = a.member_id and m.removed_at is null where a.owner_id = o.id) n) as names
          from o)
      select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'kid', x.kid, 'ideas', x.ideas, 'taken', x.taken, 'by', x.names)
                       order by x.kid desc, x.ideas + x.taken desc, x.name)
        from x where x.ideas > 0 or x.taken > 0), '[]'::jsonb),
    'offers', coalesce((
      select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'ownerId', o.id, 'ownerName', o.name,
               'kind', case when g.removed_at is not null then 'removed' when g.received_at is not null then 'received' else 'changed' end)
             order by o.name, g.title)
        from public.noel_gifts g join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id
         and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
           or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
           or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)))
         and (g.removed_at > t or g.received_at > t
              -- modifié après la dernière visite ET après que je l'ai pris (sinon je l'ai vu tel quel)
              or (g.changed_at > t and g.changed_at > coalesce((select max(z.at) from (
                    select c.claimed_at as at from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id
                    union all select s.created_at from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id
                    union all select mc.claimed_at from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id) z), g.changed_at)))
         and (public.noel_received(g.id) is null or g.received_at > t)), '[]'::jsonb),
    'likes', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.name, 'mine', o.id = me.id, 'names', y.names) order by o.id <> me.id, o.name)
        from (select l.owner_id, jsonb_agg(m.name order by l.liked_at) as names
                from public.noel_style_likes l join public.noel_members m on m.id = l.member_id and m.removed_at is null
               where l.liked_at > t and (l.owner_id = me.id or public.noel_manages(me.id, l.owner_id))
               group by l.owner_id) y
        join public.noel_members o on o.id = y.owner_id), '[]'::jsonb),
    'replies', (select count(*) from public.noel_suggestions s where s.member_id = me.id and s.reply is not null and s.replied_at > t));
end $$;

create or replace function public.noel_since_done(p_token text, p_at timestamptz)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v timestamptz := least(coalesce(p_at, now()), now());
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  insert into public.noel_since as s (member_id, seen_at) values (me.id, v)
  on conflict (member_id) do update set seen_at = greatest(s.seen_at, excluded.seen_at);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_since(text), public.noel_since_done(text,timestamptz) from public;
grant execute on function public.noel_since(text), public.noel_since_done(text,timestamptz) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-23-noel-fetes (PAS encore appliquée) =====
-- Fêtes et souvenirs (2 décembre 2026, idées 21 à 25 de Dorian).
-- À appliquer après 2026-12-22-noel-depuis, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (sinon « invalid » au premier sticker dessiné, nouveau fond ou nouvel effet).
-- 1. noel_style_clean : copie EXACTE de 2026-12-19-noel-corrections plus
--    - 4 fonds de saison : printemps, ete, automne, fete ;
--    - 4 effets d'ouverture : enveloppe (cachet de cire), rideaux, neige, gratter (carte à gratter sur le titre) ;
--    - un 7e genre de sticker, k = 'v' : dessin fait maison (SVG de la page), clé v dans la liste fermée svgs.
--    supabase/functions/style-parity.test.mjs compare désormais la page à CETTE migration.
-- 2. « 🎉 Souhaiter bon anniversaire » (le jour même, heure de Paris) : table fermée noel_birthday_wishes, une ligne par personne,
--    par liste et par année, jamais effacée. Porte sur la personne, jamais sur un cadeau (règle 1). Même logique que « Bravo pour la déco » :
--    noel_birthday_wish (qui voit la liste, ni le propriétaire ni qui la gère), noel_birthday_wishes (propriétaire et gestionnaires :
--    les prénoms ; les autres : mine et le nombre). Limite acceptée : un vœu montre que la personne a ouvert la liste.
-- 3. Livre des cadeaux : table fermée noel_souvenirs (une ligne par cadeau reçu : petit mot de 200 caractères, photo), journalisée,
--    jamais effacée. noel_souvenir_save : le propriétaire ou qui gère sa liste, seulement pour un cadeau « reçu » (noel_received non nul) ;
--    une NOUVELLE photo doit être à celui qui enregistre. noel_souvenirs : mêmes personnes, souvenirs des cadeaux reçus.
--    Rien n'est montré à ceux qui offrent (règle 1 : seule la personne écrit, sur ce qu'elle a déjà reçu).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 24 else 40 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;
revoke all on function public.noel_style_clean(bigint,jsonb,jsonb) from public, anon, authenticated;

-- 2. Vœux d'anniversaire
create table public.noel_birthday_wishes (
  owner_id bigint not null references public.noel_members(id),
  member_id bigint not null references public.noel_members(id),
  year int not null check (year between 2026 and 2200),
  wished_at timestamptz not null default now(),
  primary key (owner_id, member_id, year),
  check (owner_id <> member_id)
);
alter table public.noel_birthday_wishes enable row level security;
revoke all on public.noel_birthday_wishes from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_birthday_wishes for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_birthday_wishes for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_birthday_wishes for each statement execute function public.noel_no_delete();

-- C'est son anniversaire aujourd'hui (heure de Paris) ? 29 février : le 28 les autres années.
create or replace function public.noel_birthday_today(p_member bigint)
returns boolean language sql stable set search_path = public as $$
  select coalesce((select m.birth_month = extract(month from d)::int
                      and (m.birth_day = extract(day from d)::int
                           or (m.birth_month = 2 and m.birth_day = 29 and extract(day from d)::int = 28
                               and extract(day from (date_trunc('year', d) + interval '1 month 28 days'))::int <> 29))
                     from public.noel_members m, (select (now() at time zone 'Europe/Paris')::date as d) t
                    where m.id = p_member and m.removed_at is null and m.birth_month is not null), false)
$$;
revoke all on function public.noel_birthday_today(bigint) from public, anon, authenticated;

create or replace function public.noel_birthday_wish(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or p_member = me.id or public.noel_manages(me.id, p_member) or not public.noel_sees(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  if not public.noel_birthday_today(p_member) then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_birthday_wishes (owner_id, member_id, year)
  values (p_member, me.id, extract(year from now() at time zone 'Europe/Paris')::int)
  on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_birthday_wishes(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); y int := extract(year from now() at time zone 'Europe/Paris')::int; n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not (p_member = me.id or public.noel_sees(me.id, p_member)) then return jsonb_build_object('error', 'denied'); end if;
  if not public.noel_birthday_today(p_member) then return jsonb_build_object('today', false, 'count', 0); end if;
  select count(*) into n from public.noel_birthday_wishes w join public.noel_members m on m.id = w.member_id
   where w.owner_id = p_member and w.year = y and m.removed_at is null;
  if p_member = me.id or public.noel_manages(me.id, p_member) then
    return jsonb_build_object('today', true, 'count', n, 'names', coalesce((select jsonb_agg(m.name order by w.wished_at)
      from public.noel_birthday_wishes w join public.noel_members m on m.id = w.member_id
     where w.owner_id = p_member and w.year = y and m.removed_at is null), '[]'::jsonb));
  end if;
  return jsonb_build_object('today', true, 'count', n, 'mine', exists (select 1 from public.noel_birthday_wishes w
    where w.owner_id = p_member and w.member_id = me.id and w.year = y));
end $$;

revoke all on function public.noel_birthday_wish(text,bigint), public.noel_birthday_wishes(text,bigint) from public;
grant execute on function public.noel_birthday_wish(text,bigint), public.noel_birthday_wishes(text,bigint) to anon, authenticated;

-- 3. Livre des cadeaux : souvenirs des cadeaux reçus
create table public.noel_souvenirs (
  gift_id bigint primary key references public.noel_gifts(id),
  note text check (note is null or char_length(note) <= 200),
  photo text check (photo is null or photo ~ '^[a-f0-9]{24}$'),
  by_id bigint not null references public.noel_members(id),
  updated_at timestamptz not null default now()
);
alter table public.noel_souvenirs enable row level security;
revoke all on public.noel_souvenirs from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_souvenirs for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_souvenirs for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_souvenirs for each statement execute function public.noel_no_delete();

create or replace function public.noel_souvenir_save(p_token text, p_gift bigint, p_note text, p_photo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; v_note text; v_photo text; old public.noel_souvenirs;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null;
  if g.id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id)) then return jsonb_build_object('error', 'denied'); end if;
  if public.noel_received(g.id) is null then return jsonb_build_object('error', 'invalid'); end if;
  v_note := public.noel_clean_txt(to_jsonb(coalesce(p_note, '')), 200);
  if v_note is null then return jsonb_build_object('error', 'invalid'); end if;
  v_photo := nullif(coalesce(p_photo, ''), '');
  select * into old from public.noel_souvenirs where gift_id = g.id;
  if v_photo is not null and (v_photo !~ '^[a-f0-9]{24}$' or not (v_photo is not distinct from old.photo
     or exists (select 1 from public.noel_photos p where p.id = v_photo and p.member_id = me.id))) then
    return jsonb_build_object('error', 'invalid');
  end if;
  insert into public.noel_souvenirs as s (gift_id, note, photo, by_id) values (g.id, nullif(v_note, ''), v_photo, me.id)
  on conflict (gift_id) do update set note = excluded.note, photo = excluded.photo, by_id = excluded.by_id, updated_at = now()
    where s.note is distinct from excluded.note or s.photo is distinct from excluded.photo;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_souvenirs(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if v_id <> me.id and not public.noel_manages(me.id, v_id) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('souvenirs', coalesce((select jsonb_object_agg(s.gift_id::text, jsonb_strip_nulls(jsonb_build_object('n', s.note, 'i', s.photo)))
    from public.noel_souvenirs s join public.noel_gifts g on g.id = s.gift_id
   where g.owner_id = v_id and g.removed_at is null and public.noel_received(g.id) is not null
     and (s.note is not null or s.photo is not null)), '{}'::jsonb));
end $$;

revoke all on function public.noel_souvenir_save(text,bigint,text,text), public.noel_souvenirs(text,bigint) from public;
grant execute on function public.noel_souvenir_save(text,bigint,text,text), public.noel_souvenirs(text,bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- Mode simple, alertes sur ce que j'offre, rappel avant Noël (2 décembre 2026, demande de Dorian).
-- À appliquer après 2026-12-23-noel-fetes, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
-- 1. Mode « simple » enregistré sur le COMPTE (pas seulement sur l'appareil), pour qu'il suive la personne d'un téléphone à une tablette :
--    noel_members.simple. La personne le règle (noel_simple_save, profil et premier accueil) ; l'administrateur peut le pré-régler
--    (noel_admin_simple, fiche de #famille) en créant le compte d'un grand-parent. Rendu par noel_faces (`simple`) et noel_admin_views.
--    Réglage d'affichage seulement : rien sur les listes ni les réservations, pas de journal (comme la photo de profil n'en a pas besoin ici :
--    l'ancien état n'a aucune valeur à restaurer).
-- 2. Deux nouvelles notifications dans noel_push_due (copie de 2026-12-18-noel-notifications, plus deux parties) :
--    - « ⚠️ Léa a modifié un cadeau que tu lui offres » (ou retiré, ou déjà reçu) : à celui qui offre, 15 minutes après le changement
--      (on laisse finir), une fois par changement. Table fermée noel_push_offer (une ligne par personne et par cadeau : date du dernier
--      changement annoncé). Ne concerne que les cadeaux des AUTRES que j'offre (comme noel_home.offering) : rien sur sa propre liste.
--    - « 🎄 Noël approche : il te reste 3 cadeaux à acheter » : une fois par an, à partir du 12 décembre (jusqu'au 23), seulement s'il reste
--      des cadeaux que J'offre pas encore cochés « C'est acheté » (même compte que la pastille de « J'offre » : ce que j'offre seul,
--      mes offres sur une idée pour plusieurs, et les cadeaux à plusieurs dont je m'occupe de l'achat). Basé sur mes propres offres seulement.
--    Règle 1 : ces deux messages partent vers celui qui OFFRE et ne parlent que de ses offres ; rien ne revient jamais au propriétaire.
--    Limite acceptée : l'administrateur (ou un gestionnaire) qui modifie un cadeau qu'il offre lui-même reçoit aussi l'alerte
--    (la base ne note pas qui a modifié).
-- 3. noel_push_due() appelle noel_push_due_on(date du jour à Paris) : les essais passent une date (supabase/tests/simple.sql).
--    Les deux restent réservées à la clé de service.

alter table public.noel_members add column simple boolean not null default false;

create or replace function public.noel_simple_save(p_token text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_members set simple = coalesce(p_on, false) where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_admin_simple(p_token text, p_member bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set simple = coalesce(p_on, false) where id = p_member and removed_at is null;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- noel_faces : copie de 2026-12-08-noel-style, plus `simple` (le mien)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple,
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb));
end $$;

-- noel_admin_views : copie de 2026-12-05-noel-enfants, plus `simple`
create or replace function public.noel_admin_views(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'hasList', m.has_list, 'seesAll', m.sees_all, 'simple', m.simple,
      'sees', coalesce((select jsonb_agg(v.owner_id order by v.owner_id) from public.noel_member_sees v where v.member_id = m.id), '[]'::jsonb),
      'hiddenFrom', coalesce((select jsonb_agg(h.viewer_id order by h.viewer_id) from public.noel_member_hidden h where h.owner_id = m.id), '[]'::jsonb),
      'managers', coalesce((select jsonb_agg(x.manager_id order by x.manager_id) from public.noel_member_managers x where x.child_id = m.id), '[]'::jsonb)))
    from public.noel_members m where m.removed_at is null), '[]'::jsonb));
end $$;

-- Ce qui a déjà été annoncé sur ce que j'offre : la date du dernier changement annoncé, par cadeau
create table public.noel_push_offer (
  member_id bigint not null references public.noel_members(id),
  gift_id bigint not null references public.noel_gifts(id),
  at timestamptz not null,
  primary key (member_id, gift_id)
);
alter table public.noel_push_offer enable row level security;
revoke all on public.noel_push_offer from public, anon, authenticated;

alter table public.noel_push_sent drop constraint noel_push_sent_kind_check;
alter table public.noel_push_sent add constraint noel_push_sent_kind_check check (kind in ('idees', 'anniv', 'rappel'));

drop function public.noel_push_due();

create or replace function public.noel_push_due_on(p_today date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_in7 date := p_today + 7;
  v_rappel boolean := extract(month from p_today) = 12 and extract(day from p_today) between 12 and 23;
  v_msgs jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('noel_push_due'));
  drop table if exists pd_who, pd_pairs, pd_idees, pd_anniv, pd_mine, pd_offre, pd_rappel;   -- appel répété dans la même transaction (essais)

  -- Personnes qui peuvent recevoir : un appareil abonné, un compte actif et au moins une session ouverte
  create temp table pd_who on commit drop as
    select m.id, (select min(s.created_at) from public.noel_push_subs s where s.member_id = m.id) as since
      from public.noel_members m
     where m.removed_at is null
       and exists (select 1 from public.noel_push_subs s where s.member_id = m.id)
       and exists (select 1 from public.noel_sessions x where x.member_id = m.id);

  -- Listes des AUTRES que je vois et avec qui je partage un groupe (jamais la mienne, jamais celles que je gère)
  create temp table pd_pairs on commit drop as
    select w.id as member_id, w.since, o.id as owner_id, o.name as owner_name, o.birth_month, o.birth_day
      from pd_who w join public.noel_members o on o.id <> w.id and o.removed_at is null and o.has_list
     where not public.noel_manages(w.id, o.id)
       and public.noel_sees(w.id, o.id)
       and exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                    where a.member_id = w.id and b.member_id = o.id);

  -- 1. Nouvelles idées : depuis l'abonnement, la dernière visite de la liste et la dernière annonce ; 15 min d'attente ; 6 h entre deux
  create temp table pd_idees on commit drop as
    select p.member_id, p.owner_id, p.owner_name, count(*) as n
      from pd_pairs p join public.noel_gifts g on g.owner_id = p.owner_id
     where g.removed_at is null and public.noel_received(g.id) is null
       and g.created_at < now() - interval '15 minutes'
       and g.created_at > greatest(p.since,
             (select ls.seen_at from public.noel_list_seen ls where ls.member_id = p.member_id and ls.owner_id = p.owner_id),
             (select ps.at from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '6 hours')
     group by p.member_id, p.owner_id, p.owner_name;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'idees', owner_id from pd_idees
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- 2. Anniversaire dans 7 jours (29 février : le 28 les années non bissextiles), une fois par an
  create temp table pd_anniv on commit drop as
    select p.member_id, p.owner_id, p.owner_name from pd_pairs p
     where p.birth_month is not null
       and (( p.birth_month = extract(month from v_in7) and p.birth_day = extract(day from v_in7))
         or ( p.birth_month = 2 and p.birth_day = 29 and extract(month from v_in7) = 2 and extract(day from v_in7) = 28
              and extract(day from (date_trunc('year', v_in7) + interval '1 month 28 days')::date) <> 29))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'anniv' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '300 days');
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'anniv', owner_id from pd_anniv
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Ce que chacun offre en ce moment sur les listes des AUTRES (comme noel_home.offering) : prise seule, participation, offre multi
  create temp table pd_mine on commit drop as
    select w.id as member_id, w.since, x.gift_id, x.at, x.bought
      from pd_who w
      join lateral (
        select c.gift_id, c.claimed_at as at, c.bought from public.noel_claims c where c.member_id = w.id
        union all
        -- À plusieurs : « acheté » ne compte que pour celui qui s'occupe de l'achat ; les autres n'ont rien à acheter (bought vrai)
        select s.gift_id, s.created_at, not s.buyer or s.bought from public.noel_shares s where s.member_id = w.id
        union all
        select mc.gift_id, mc.claimed_at, mc.bought from public.noel_multi_claims mc where mc.member_id = w.id and public.noel_multi_open(mc.claimed_at)) x on true
      join public.noel_gifts g on g.id = x.gift_id
     where g.owner_id <> w.id
       and (public.noel_received(g.id) is null or (g.received_at >= public.noel_season_start() and x.at >= public.noel_season_start()));

  -- 3. Un cadeau que j'offre a été modifié, retiré ou déclaré reçu : 15 min après, une fois par changement, après mon abonnement
  create temp table pd_offre on commit drop as
    select y.member_id, y.gift_id, y.ev, y.kind, o.id as owner_id, o.name as owner_name, g.title
      from (select m.member_id, m.gift_id, m.since,
                   case when g.removed_at is not null then 'removed' when g.received_at is not null then 'received' else 'changed' end as kind,
                   greatest(case when g.changed_at > m.at then g.changed_at end,
                            case when g.removed_at > m.at then g.removed_at end,
                            case when g.received_at > m.at then g.received_at end) as ev
              from pd_mine m join public.noel_gifts g on g.id = m.gift_id) y
      join public.noel_gifts g on g.id = y.gift_id
      join public.noel_members o on o.id = g.owner_id
     where y.ev is not null and y.ev > y.since and y.ev < now() - interval '15 minutes'
       and y.ev > coalesce((select po.at from public.noel_push_offer po where po.member_id = y.member_id and po.gift_id = y.gift_id), '-infinity');
  insert into public.noel_push_offer(member_id, gift_id, at) select member_id, gift_id, ev from pd_offre
  on conflict (member_id, gift_id) do update set at = excluded.at;

  -- 4. Rappel avant Noël (12 au 23 décembre), une fois par an, s'il reste quelque chose à acheter
  create temp table pd_rappel on commit drop as
    select m.member_id, count(*) as n
      from pd_mine m join public.noel_gifts g on g.id = m.gift_id
     where v_rappel and not m.bought and g.removed_at is null and public.noel_received(g.id) is null
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = m.member_id and ps.kind = 'rappel' and ps.owner_id = m.member_id
                        and ps.at > now() - interval '300 days')
     group by m.member_id;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'rappel', member_id from pd_rappel
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Un message par personne et par type (plusieurs listes : un seul message), puis un envoi par appareil
  with msg as (
    select member_id,
           case when count(*) = 1 then '🎁 ' || min(owner_name) || case when sum(n) > 1 then ' a ajouté ' || sum(n) || ' idées' else ' a ajouté une idée' end
                else '🎁 Nouvelles idées sur ' || count(*) || ' listes' end as title,
           case when count(*) = 1 then 'Touche pour voir sa liste.'
                else string_agg(owner_name, ', ' order by owner_name) || ' ont ajouté des idées.' end as body,
           case when count(*) = 1 then '/#liste/' || min(owner_id) else '/#' end as url,
           'idees' as tag
      from pd_idees group by member_id
    union all
    select member_id, '🎂 Anniversaire de ' || owner_name || ' dans 7 jours', 'Regarde sa liste pour trouver une idée.',
           '/#liste/' || owner_id, 'anniv-' || owner_id
      from pd_anniv
    union all
    select member_id,
           case when count(*) > 1 then '⚠️ ' || count(*) || ' cadeaux que tu offres ont changé'
                when min(kind) = 'removed' then '⚠️ ' || min(owner_name) || ' a retiré un cadeau que tu offrais'
                when min(kind) = 'received' then '⚠️ ' || min(owner_name) || ' a déjà reçu un cadeau que tu offres'
                else '⚠️ ' || min(owner_name) || ' a modifié un cadeau que tu offres' end,
           case when count(*) > 1 then 'Regarde « J''offre » avant d''acheter.'
                else '« ' || left(min(title), 60) || ' » : regarde « J''offre » avant d''acheter.' end,
           '/#offre', 'offre'
      from pd_offre group by member_id
    union all
    select member_id, '🎄 Noël approche',
           case when n > 1 then 'Il te reste ' || n || ' cadeaux à acheter.' else 'Il te reste un cadeau à acheter.' end || ' Touche pour voir « J''offre ».',
           '/#offre', 'rappel'
      from pd_rappel)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', msg.title, 'body', msg.body, 'url', msg.url, 'tag', msg.tag)), '[]'::jsonb)
    into v_msgs
    from msg join public.noel_push_subs s on s.member_id = msg.member_id;
  return jsonb_build_object('items', v_msgs);
end $$;

create or replace function public.noel_push_due()
returns jsonb language sql security definer set search_path = public as $$
  select public.noel_push_due_on((now() at time zone 'Europe/Paris')::date);
$$;

revoke all on function public.noel_simple_save(text,boolean), public.noel_admin_simple(text,bigint,boolean),
  public.noel_push_due(), public.noel_push_due_on(date) from public, anon, authenticated;
grant execute on function public.noel_simple_save(text,boolean), public.noel_admin_simple(text,bigint,boolean) to anon, authenticated;
grant execute on function public.noel_push_due(), public.noel_push_due_on(date) to service_role;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-25-noel-occasions (PAS encore appliquée) =====
-- Grand tri, seconde main, occasions spéciales, fêtes des mères et des pères (3 décembre 2026, idées de Dorian).
-- À appliquer après 2026-12-24-noel-simple, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (la page envoie p_used et p_occasion à noel_gift_save).
-- Aucune migration de données : des colonnes nouvelles, vides par défaut.
-- 1. « ♻️ Seconde main bienvenue » : noel_gifts.used, case du formulaire (noel_gift_save gagne p_used). Ne compte pas comme une
--    modification (changed_at). Renvoyé par noel_list (`used`) à tout le monde : c'est une précision du cadeau, pas une réservation.
-- 2. Grand tri annuel : noel_list renvoie `added` (date d'ajout, ou du dernier « Je le veux toujours »). noel_gift_keep pose
--    noel_gifts.kept_at (la personne ou qui gère sa liste ; pas une modification). « Retirer » = le retrait habituel (corbeille).
--    Règle 1 : basé seulement sur ces dates ; noel_gift_keep répond pareil pour un cadeau libre ou pris.
-- 3. Occasions spéciales (🍼 naissance, 🏡 crémaillère, 💍 mariage, 🎓 diplôme, 🎉 autre fête) : l'administrateur ouvre une occasion sur la
--    liste d'une personne (noel_admin_occasion : genre, date, titre facultatif). Les idées cochées « pour l'occasion » (noel_gifts.occasion_on =
--    date de l'occasion, p_occasion de noel_gift_save) sont montrées à part, en haut de SA liste, avec exactement les mêmes mécaniques
--    (« Je l'offre », participation, surprise : la personne ne voit rien, règle 1). Ouverte jusqu'à 15 jours après la date (noel_occasion_of),
--    puis ses idées redeviennent des idées ordinaires de la liste. Naissance : sur le profil enfant du bébé (créé par l'administrateur).
--    `occasion` ({k, d, t}) dans noel_home (moi, listes gérées, groupes) et noel_list (member).
-- 4. Fête des mères / des pères : l'administrateur indique qui est maman ou papa (noel_members.parent, noel_admin_parent). `fete` dans
--    noel_home et noel_list ; la page affiche un petit bandeau deux semaines avant, vers sa liste (jamais à la personne elle-même).
-- noel_list : copie de 2026-12-14-noel-multi ; noel_home et noel_gift_save : copies de 2026-12-19-noel-corrections ; noel_admin_views : copie
-- de 2026-12-24-noel-simple. Seuls les ajouts décrits ci-dessus changent.

alter table public.noel_gifts add column used boolean not null default false;
alter table public.noel_gifts add column kept_at timestamptz;
alter table public.noel_gifts add column occasion_on date;
alter table public.noel_members add column occasion_kind text check (occasion_kind in ('naissance', 'cremaillere', 'mariage', 'diplome', 'fete'));
alter table public.noel_members add column occasion_date date;
alter table public.noel_members add column occasion_title text check (char_length(occasion_title) <= 40);
alter table public.noel_members add constraint noel_members_occasion_ck check ((occasion_kind is null) = (occasion_date is null));
alter table public.noel_members add column parent text check (parent in ('mere', 'pere'));

-- Occasion ouverte d'une personne ({k, d, t}), ou null : jusqu'à 15 jours après sa date (heure de Paris)
create or replace function public.noel_occasion_of(p_member bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select case when m.occasion_kind is not null and m.occasion_date >= (now() at time zone 'Europe/Paris')::date - 15
              then jsonb_build_object('k', m.occasion_kind, 'd', m.occasion_date, 't', m.occasion_title) end
    from public.noel_members m where m.id = p_member;
$$;
revoke all on function public.noel_occasion_of(bigint) from public, anon, authenticated;

-- Grand tri : « Je le veux toujours » (la personne, ou qui gère sa liste). Même réponse pour un cadeau libre ou pris (règle 1).
create or replace function public.noel_gift_keep(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_gifts g set kept_at = now()
   where g.id = p_gift and g.removed_at is null and (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id));
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Ouvrir (ou changer) une occasion sur la liste d'une personne ; p_kind null = la fermer
create or replace function public.noel_admin_occasion(p_token text, p_member bigint, p_kind text, p_date date, p_title text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare t text := nullif(trim(coalesce(p_title, '')), ''); today date := (now() at time zone 'Europe/Paris')::date;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_kind is not null and (p_kind not in ('naissance', 'cremaillere', 'mariage', 'diplome', 'fete') or p_date is null
     or p_date < today - 15 or p_date > today + 400 or char_length(t) > 40) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.noel_members set occasion_kind = p_kind, occasion_date = case when p_kind is not null then p_date end,
         occasion_title = case when p_kind is not null then t end
   where id = p_member and removed_at is null;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Maman / papa (fête des mères, des pères) ; null = ni l'un ni l'autre
create or replace function public.noel_admin_parent(p_token text, p_member bigint, p_parent text)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_parent is not null and p_parent not in ('mere', 'pere') then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set parent = p_parent where id = p_member and removed_at is null;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- noel_admin_views : copie de 2026-12-24-noel-simple, plus `parent` et `occasion` (même passée, pour la fiche)
create or replace function public.noel_admin_views(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'hasList', m.has_list, 'seesAll', m.sees_all, 'simple', m.simple,
      'parent', m.parent,
      'occasion', case when m.occasion_kind is not null then jsonb_build_object('k', m.occasion_kind, 'd', m.occasion_date, 't', m.occasion_title,
                     'open', public.noel_occasion_of(m.id) is not null) end,
      'sees', coalesce((select jsonb_agg(v.owner_id order by v.owner_id) from public.noel_member_sees v where v.member_id = m.id), '[]'::jsonb),
      'hiddenFrom', coalesce((select jsonb_agg(h.viewer_id order by h.viewer_id) from public.noel_member_hidden h where h.owner_id = m.id), '[]'::jsonb),
      'managers', coalesce((select jsonb_agg(x.manager_id order by x.manager_id) from public.noel_member_managers x where x.child_id = m.id), '[]'::jsonb)))
    from public.noel_members m where m.removed_at is null), '[]'::jsonb));
end $$;

create or replace function public.noel_list(p_token text, p_member bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb; recv jsonb := '[]'::jsonb; v_occ date;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  -- Occasion ouverte (naissance, crémaillère…) : ses idées sont montrées à part, en haut de la liste
  v_occ := case when public.noel_occasion_of(who.id) is not null then who.occasion_date end;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco, 'multi', g.multi,
             'used', g.used, 'occ', coalesce(g.occasion_on = v_occ, false), 'added', to_char(greatest(g.created_at, g.kept_at) at time zone 'Europe/Paris', 'YYYY-MM-DD'))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco, 'multi', g.multi,
             'used', g.used, 'occ', coalesce(g.occasion_on = v_occ, false), 'added', to_char(greatest(g.created_at, g.kept_at) at time zone 'Europe/Paris', 'YYYY-MM-DD'),
             -- Idée pour plusieurs (multi) : jamais « prise », on montre qui l'offre déjà cette saison (givers)
             'taken', not g.multi and (c.gift_id is not null or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))),
             'mine', coalesce(c.member_id = me.id, false)
                     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', case when not g.multi then coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end,
                            (select string_agg(m.name, ', ' order by mc.claimed_at) from public.noel_multi_claims mc join public.noel_members m on m.id = mc.member_id
                              where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))) end,
             'givers', case when g.multi then coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'mine', m.id = me.id) order by mc.claimed_at)
                              from public.noel_multi_claims mc join public.noel_members m on m.id = mc.member_id
                             where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at)), '[]'::jsonb) end,
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is null;
  end if;
  -- Cadeaux reçus aux Noëls passés : montrés à la personne (et à qui gère sa liste) une fois ce Noël passé, jamais avant (règle 1).
  if v_mine or public.noel_manages(me.id, who.id) then
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', g.note,
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'year', public.noel_received(g.id),
             -- Remis en cours d'année (« Marquer comme offert ») : le mois, pour « Offert en mai 2027 »
             'given', to_char(public.noel_given_at(g.id) at time zone 'Europe/Paris', 'YYYY-MM'))
           order by public.noel_received(g.id) desc, g.title), '[]'::jsonb)
      into recv from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null and public.noel_received(g.id) is not null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name, 'birth', case when who.birth_month is null then null else jsonb_build_array(who.birth_month, who.birth_day) end,
                            'occasion', public.noel_occasion_of(who.id), 'fete', who.parent), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res, 'received', recv);
end $$;

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'occasion', public.noel_occasion_of(me.id),
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          -- « Je l'ai déjà reçu » posé par la personne pendant que je l'offrais : je suis prévenu (rien n'en revient à la personne)
          'received', g.received_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled, 'multi', x.multi,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled, false as multi
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled, false
                from public.noel_shares s where s.member_id = me.id
              union all
              -- Mes offres sur une idée pour plusieurs, encore en cours (ni remise, ni d'un Noël passé)
              select mc.gift_id, mc.claimed_at, mc.bought, null, mc.paid, false, false, true
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and (public.noel_received(g.id) is null
              or (g.received_at >= public.noel_season_start() and x.at >= public.noel_season_start()))), '[]'::jsonb));
end $$;

drop function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean);
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null,
                                                 p_multi boolean default null,
                                                 p_used boolean default null, p_occasion boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint; v_id bigint; v_occ date;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    v_owner := coalesce(p_owner, me.id);
    if v_owner <> me.id and not public.noel_manages(me.id, v_owner)
       and not (me.is_admin and exists (select 1 from public.noel_members where id = v_owner)) then
      return jsonb_build_object('error', 'denied');
    end if;
    if (select count(*) from public.noel_gifts g where g.owner_id = v_owner and g.removed_at is null
        and public.noel_received(g.id) is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    v_occ := (select case when public.noel_occasion_of(o.id) is not null then o.occasion_date end from public.noel_members o where o.id = v_owner);
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top, multi, used, occasion_on)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false), coalesce(p_multi, false), coalesce(p_used, false),
            case when p_occasion then v_occ end) returning id into v_id;
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    v_id := prev.id;
    v_occ := (select case when public.noel_occasion_of(o.id) is not null then o.occasion_date end from public.noel_members o where o.id = prev.owner_id);
    -- Passée en « plusieurs » alors qu'elle est prise : la prise devient une offre multi (sans rien en dire)
    if coalesce(p_multi, prev.multi) and not prev.multi and public.noel_received(prev.id) is null then
      insert into public.noel_multi_claims(gift_id, member_id, claimed_at, bought, paid)
        select c.gift_id, c.member_id, c.claimed_at, c.bought, c.paid from public.noel_claims c
         where c.gift_id = prev.id and c.member_id is not null
        on conflict do nothing;
      delete from public.noel_claims where gift_id = prev.id and member_id is not null;
    end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false), multi = coalesce(p_multi, prev.multi),
      -- Ni « seconde main », ni l'occasion ne comptent comme une modification (changed_at) : l'objet est le même
      used = coalesce(p_used, prev.used),
      occasion_on = case when p_occasion is null then prev.occasion_on when p_occasion then coalesce(v_occ, prev.occasion_on) end,
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

revoke all on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean,boolean,boolean) from public;
grant execute on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean,boolean,boolean) to anon, authenticated;
revoke all on function public.noel_gift_keep(text,bigint), public.noel_admin_occasion(text,bigint,text,date,text), public.noel_admin_parent(text,bigint,text) from public;
grant execute on function public.noel_gift_keep(text,bigint), public.noel_admin_occasion(text,bigint,text,date,text), public.noel_admin_parent(text,bigint,text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-26-noel-livraison (PAS encore appliquée) =====
-- Délai de livraison annoncé, alerte dans « J'offre », textes des stickers plus longs (3 décembre 2026, idées de Dorian).
-- À appliquer après 2026-12-25-noel-occasions, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (la page envoie p_ship_min / p_ship_max et des textes de stickers plus longs).
-- Aucune migration de données.
-- 1. noel_gifts.ship_min / ship_max (jours, 0 à 60) : délai de livraison standard lu à l'ajout (données structurées de la page, Gemini sur la page,
--    recherche Google, ou délai habituel du magasin). noel_gift_save gagne p_ship_min / p_ship_max : null = garder, sauf si le lien change.
--    Ne compte pas comme une modification (changed_at). Pas une donnée de réservation.
-- 2. noel_home.offering : `ship` ([min, max]) et `at` (date de ma prise, heure de Paris) : la page prévient celui qui offre quand il n'a pas
--    encore coché « C'est acheté » et que la date approche (Noël, anniversaire, occasion) ou que sa prise date. Seulement à celui qui offre (règle 1).
-- 3. noel_style_clean : bulle 60 caractères (au lieu de 24), post-it 120 (au lieu de 40). Copie EXACTE de 2026-12-23-noel-fetes sauf ces deux nombres.
-- noel_home et noel_gift_save : copies de 2026-12-25-noel-occasions, plus ce qui est décrit ci-dessus.

alter table public.noel_gifts add column ship_min smallint check (ship_min between 0 and 60);
alter table public.noel_gifts add column ship_max smallint check (ship_max between 0 and 60);
alter table public.noel_gifts add constraint noel_gifts_ship_ck check ((ship_min is null) = (ship_max is null) and (ship_min is null or ship_min <= ship_max));

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 60 else 120 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;


create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'occasion', public.noel_occasion_of(me.id),
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          -- « Je l'ai déjà reçu » posé par la personne pendant que je l'offrais : je suis prévenu (rien n'en revient à la personne)
          'received', g.received_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          -- Délai de livraison annoncé par le site ([min, max] jours) et date de ma prise : alerte « pas encore acheté » dans « J'offre »
          'ship', case when g.ship_min is not null then jsonb_build_array(g.ship_min, g.ship_max) end,
          'at', to_char(x.at at time zone 'Europe/Paris', 'YYYY-MM-DD'),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled, 'multi', x.multi,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled, false as multi
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled, false
                from public.noel_shares s where s.member_id = me.id
              union all
              -- Mes offres sur une idée pour plusieurs, encore en cours (ni remise, ni d'un Noël passé)
              select mc.gift_id, mc.claimed_at, mc.bought, null, mc.paid, false, false, true
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and (public.noel_received(g.id) is null
              or (g.received_at >= public.noel_season_start() and x.at >= public.noel_season_start()))), '[]'::jsonb));
end $$;


drop function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean,boolean,boolean);
create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null,
                                                 p_multi boolean default null,
                                                 p_used boolean default null, p_occasion boolean default null,
                                                 p_ship_min int default null, p_ship_max int default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint; v_id bigint; v_occ date;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000))
     or (p_ship_min is null) <> (p_ship_max is null) or p_ship_min < 0 or p_ship_max > 60 or p_ship_min > p_ship_max then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    v_owner := coalesce(p_owner, me.id);
    if v_owner <> me.id and not public.noel_manages(me.id, v_owner)
       and not (me.is_admin and exists (select 1 from public.noel_members where id = v_owner)) then
      return jsonb_build_object('error', 'denied');
    end if;
    if (select count(*) from public.noel_gifts g where g.owner_id = v_owner and g.removed_at is null
        and public.noel_received(g.id) is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    v_occ := (select case when public.noel_occasion_of(o.id) is not null then o.occasion_date end from public.noel_members o where o.id = v_owner);
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top, multi, used, occasion_on, ship_min, ship_max)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false), coalesce(p_multi, false), coalesce(p_used, false),
            case when p_occasion then v_occ end, p_ship_min, p_ship_max) returning id into v_id;
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    v_id := prev.id;
    v_occ := (select case when public.noel_occasion_of(o.id) is not null then o.occasion_date end from public.noel_members o where o.id = prev.owner_id);
    -- Passée en « plusieurs » alors qu'elle est prise : la prise devient une offre multi (sans rien en dire)
    if coalesce(p_multi, prev.multi) and not prev.multi and public.noel_received(prev.id) is null then
      insert into public.noel_multi_claims(gift_id, member_id, claimed_at, bought, paid)
        select c.gift_id, c.member_id, c.claimed_at, c.bought, c.paid from public.noel_claims c
         where c.gift_id = prev.id and c.member_id is not null
        on conflict do nothing;
      delete from public.noel_claims where gift_id = prev.id and member_id is not null;
    end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false), multi = coalesce(p_multi, prev.multi),
      -- Ni « seconde main », ni l'occasion ne comptent comme une modification (changed_at) : l'objet est le même
      used = coalesce(p_used, prev.used),
      occasion_on = case when p_occasion is null then prev.occasion_on when p_occasion then coalesce(v_occ, prev.occasion_on) end,
      -- Délai de livraison : celui du lien relu, sinon celui d'avant ; un autre lien efface l'ancien délai (il était celui d'un autre site)
      ship_min = case when p_ship_min is not null then p_ship_min when u is distinct from prev.url then null else prev.ship_min end,
      ship_max = case when p_ship_max is not null then p_ship_max when u is distinct from prev.url then null else prev.ship_max end,
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;


revoke all on function public.noel_style_clean(bigint,jsonb,jsonb) from public, anon, authenticated;
revoke all on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean,boolean,boolean,integer,integer) from public;
grant execute on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean,boolean,boolean,integer,integer) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-27-noel-beta (PAS encore appliquée) =====
-- Mode bêta-testeur (3 décembre 2026, demande de Dorian).
-- À appliquer après 2026-12-26-noel-livraison, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
-- 1. Chacun peut devenir bêta-testeur dans son profil (noel_beta_save) : noel_members.beta, renvoyé par noel_faces (`beta`).
--    Réglage d'affichage, sans valeur à restaurer : pas de journal (comme `simple`).
-- 2. Les nouveautés sont rangées sous une clé (`occasions`, `livre`…) dans la page (FEATURES). Une nouveauté non validée n'apparaît
--    qu'aux bêta-testeurs. L'administrateur la valide (noel_feature_release) : elle passe à tout le monde, et son « Quoi de neuf ? »
--    s'affiche à ce moment-là. Table fermée noel_features (une ligne par clé validée ; « Remettre en test » = released_at null,
--    jamais effacée). noel_faces renvoie `feats` (clés validées) ; noel_features (administrateur) renvoie aussi les bêta-testeurs.
--    Rien ne touche aux listes ni aux réservations (règle 1) : c'est la PAGE qui montre ou cache.

alter table public.noel_members add column beta boolean not null default false;

create table public.noel_features (
  key text primary key check (key ~ '^[a-z0-9-]{1,30}$'),
  released_at timestamptz,
  changed_at timestamptz not null default now()
);
alter table public.noel_features enable row level security;
revoke all on public.noel_features from public, anon, authenticated;

create or replace function public.noel_beta_save(p_token text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_members set beta = coalesce(p_on, false) where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

-- Valider (p_on vrai) ou remettre en test (p_on faux) une nouveauté
create or replace function public.noel_feature_release(p_token text, p_key text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_key is null or p_key !~ '^[a-z0-9-]{1,30}$' then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_features(key, released_at) values (p_key, case when p_on then now() end)
    on conflict (key) do update set released_at = case when p_on then coalesce(noel_features.released_at, now()) end, changed_at = now();
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_features(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'released', coalesce((select jsonb_object_agg(f.key, f.released_at) from public.noel_features f where f.released_at is not null), '{}'::jsonb),
    'testers', coalesce((select jsonb_agg(m.name order by m.name) from public.noel_members m where m.beta and m.removed_at is null), '[]'::jsonb));
end $$;

-- noel_faces : copie de 2026-12-24-noel-simple, plus `beta` (le mien) et `feats` (clés validées)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple, 'beta', me.beta,
    'feats', coalesce((select jsonb_agg(f.key order by f.key) from public.noel_features f where f.released_at is not null), '[]'::jsonb),
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb));
end $$;

revoke all on function public.noel_beta_save(text,boolean), public.noel_feature_release(text,text,boolean), public.noel_features(text) from public;
grant execute on function public.noel_beta_save(text,boolean), public.noel_feature_release(text,text,boolean), public.noel_features(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- Profil du créateur (3 décembre 2026, demande de Dorian : « vu que je suis le créateur du site, j'ai plus de choses, plus stylées »).
-- À appliquer après 2026-12-27-noel-beta, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
-- 1. noel_members.aura (jsonb) : l'apparence réservée à l'administrateur, réglée dans #createur (noel_aura_save, administrateur seul,
--    sur son propre compte). Clés fermées (la page a les mêmes listes : AURAS, TITRES, ENTREES) :
--      a  aura autour de la photo : or, aurore, cosmos, braise, givre, prisme, eclipse
--      t  titre sous le prénom : createur, gardien, maitre, architecte, lutin, oracle
--      e  entrée sur sa liste (une fois par 24 h et par appareil) : rayons, portail, pluie
--      f  fond exclusif de sa liste (remplace le fond du style) : constellation, atelier, aube
--      h  auréole au-dessus de la photo (1)      x  étincelles qui suivent le doigt sur sa liste (1)
--    Pas de texte libre. Une valeur inconnue = « invalid ». {} ou null = tout éteindre.
-- 2. noel_faces renvoie `auras` ({id: aura}) pour les comptes administrateurs que je vois (noel_sees) et pour moi, et `creators`
--    ({id: prénom}) pour le badge ✦ à côté de son prénom (« Offert par Dorian ✦ »), même sans aura réglée.
-- 3. noel_admin_stats (« Salle des machines », #createur/stats, administrateur seul) : comptes, dernière activité de chacun (d'après
--    « Depuis ta dernière visite », les listes ouvertes, les connexions et les idées ajoutées), idées, suggestions, photos, taille de la base.
--    Règle 1 : les cadeaux pris de la semaine ne comptent JAMAIS ceux de la liste de qui demande (sinon il devinerait par soustraction).
--    Aucune liste vue par personne : seulement la date de la dernière activité.
--    Décor seulement : rien ne touche aux listes ni aux réservations (règle 1). Réglage d'apparence : pas de journal (comme `style`).

alter table public.noel_members add column aura jsonb;

create or replace function public.noel_aura_clean(p_aura jsonb)
returns jsonb language plpgsql immutable set search_path = public as $$
declare k text; v jsonb; s text; o jsonb := '{}';
begin
  if p_aura is null or p_aura = 'null'::jsonb then return '{}'; end if;
  if jsonb_typeof(p_aura) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_aura) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'a' then
      if s is null or not (s = any(array['or','aurore','cosmos','braise','givre','prisme','eclipse'])) then return null; end if;
    elsif k = 't' then
      if s is null or not (s = any(array['createur','gardien','maitre','architecte','lutin','oracle'])) then return null; end if;
    elsif k = 'e' then
      if s is null or not (s = any(array['rayons','portail','pluie'])) then return null; end if;
    elsif k = 'f' then
      if s is null or not (s = any(array['constellation','atelier','aube'])) then return null; end if;
    elsif k in ('h', 'x') then
      if v <> '1'::jsonb then return null; end if;
    else
      return null;      -- clé inconnue
    end if;
    o := o || jsonb_build_object(k, v);
  end loop;
  return o;
end $$;

create or replace function public.noel_aura_save(p_token text, p_aura jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  v := public.noel_aura_clean(p_aura);
  if v is null then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set aura = case when v = '{}'::jsonb then null else v end where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

-- noel_faces : copie de 2026-12-27-noel-beta, plus `auras` (administrateurs que je vois, et moi)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple, 'beta', me.beta,
    'feats', coalesce((select jsonb_agg(f.key order by f.key) from public.noel_features f where f.released_at is not null), '[]'::jsonb),
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'auras', coalesce((select jsonb_object_agg(m.id::text, m.aura) from public.noel_members m
      where m.is_admin and m.aura is not null and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb),
    'creators', coalesce((select jsonb_object_agg(m.id::text, m.name) from public.noel_members m
      where m.is_admin and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb));
end $$;

-- Salle des machines : administrateur seul. Rien sur les cadeaux de SA liste (règle 1).
create or replace function public.noel_admin_stats(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); wk timestamptz := now() - interval '7 days';
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
        'child', exists (select 1 from public.noel_member_managers x where x.child_id = m.id),
        'active', m.pin_hash is not null,
        'at', greatest((select max(s.seen_at) from public.noel_since s where s.member_id = m.id),
                       (select max(l.seen_at) from public.noel_list_seen l where l.member_id = m.id),
                       (select max(t.created_at) from public.noel_sessions t where t.member_id = m.id),
                       (select max(g.created_at) from public.noel_gifts g where g.owner_id = m.id)))
        order by m.name) from public.noel_members m where m.removed_at is null and m.id <> me.id), '[]'::jsonb),
    'ideas', (select count(*) from public.noel_gifts g join public.noel_members o on o.id = g.owner_id
               where g.removed_at is null and g.received_at is null and o.removed_at is null),
    'ideas_week', (select count(*) from public.noel_gifts g where g.removed_at is null and g.created_at >= wk),
    'lists', (select count(distinct g.owner_id) from public.noel_gifts g join public.noel_members o on o.id = g.owner_id
               where g.removed_at is null and g.received_at is null and o.removed_at is null),
    'taken_week', (select count(distinct g.id) from public.noel_gifts g
                    where g.owner_id <> me.id and g.removed_at is null
                      and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.claimed_at >= wk)
                        or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.created_at >= wk)
                        or exists (select 1 from public.noel_multi_claims u where u.gift_id = g.id and u.claimed_at >= wk))),
    'suggestions_open', (select count(*) from public.noel_suggestions where done_at is null),
    'suggestions_week', (select count(*) from public.noel_suggestions where created_at >= wk),
    'photos', (select count(*) from public.noel_photos),
    'photos_mb', (select round(coalesce(sum(octet_length(data)), 0) / 1e6, 1) from public.noel_photos),
    'db_mb', round(pg_database_size(current_database()) / 1e6, 1),
    'now', now());
end $$;

revoke all on function public.noel_aura_clean(jsonb), public.noel_aura_save(text,jsonb), public.noel_admin_stats(text) from public;
grant execute on function public.noel_aura_save(text,jsonb), public.noel_admin_stats(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- Stickers accrochés (3 décembre 2026, revue UI validée par Dorian : « fais le tout »).
-- À appliquer après 2026-12-28-noel-createur (ou seule : elle ne dépend que de 2026-12-26-noel-livraison), en tant que noel_owner
-- (psql --single-transaction), après un pg_dump -Fc. Dev d'abord. Mise en ligne : migration AVANT la page.
-- Aucune migration de données : les stickers déjà posés (sans « a ») restent valides et gardent l'ancienne mise en page figée ;
-- ils sont accrochés quand leur propriétaire ouvre l'éditeur et enregistre.
-- noel_style_clean : copie EXACTE de 2026-12-26-noel-livraison, plus la clé facultative « a » de chaque sticker (accroche) :
--   'cv' (couverture), 's:<nom de section>' (30 caractères, texte propre), 'so' (titre de l'occasion), 'sa' (« Les autres idées »), 'g<id>' (carte d'un cadeau).
--   Au plus 4 stickers sur la couverture, 2 par section, 2 par carte. Décor seulement : rien sur les réservations (règle 1).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  anc text; per_a jsonb := '{}';   -- stickers accrochés : nombre par élément
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl','a'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        -- Accroche (facultative) : couverture « cv », titre d'une section « s:<nom> », « so » (occasion), « sa » (les autres idées), carte « g<id> ».
        -- Au plus 4 sur la couverture, 2 par section, 2 par carte. Sans accroche : ancienne position sur toute la liste.
        if el ? 'a' then
          if jsonb_typeof(el->'a') <> 'string' then return null; end if;
          anc := el->>'a';
          if anc !~ '^(cv|so|sa|g[0-9]{1,12}|s:.{1,30})$' or (anc like 's:%' and public.noel_clean_txt(to_jsonb(substr(anc, 3)), 30) is distinct from substr(anc, 3)) then return null; end if;
          per_a := per_a || jsonb_build_object(anc, coalesce((per_a->>anc)::int, 0) + 1);
          if (per_a->>anc)::int > (case when anc = 'cv' then 4 else 2 end) then return null; end if;
          one := one || jsonb_build_object('a', anc);
        end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 60 else 120 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-30-noel-modifie (appliquée sur le dev et en production le 3 décembre 2026, page 8f47dfb) =====
-- « Ce cadeau a été modifié » : montrer à celui qui l'offre CE QUI a changé (3 décembre 2026, demande de Dorian).
-- À appliquer après 2026-12-29-noel-accroches (ou seule : elle ne dépend que de 2026-12-26-noel-livraison), en tant que noel_owner
-- (psql --single-transaction), après un pg_dump -Fc. Dev d'abord. Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. noel_gift_was(gift, depuis) : l'état du cadeau au moment de ma prise = la ligne AVANT la première modification qui la suit
--    (noel_journal), comparée à l'état actuel. Renvoie seulement les champs qui ont changé (nom, lien, taille, couleur, précisions, prix),
--    chacun en [avant, maintenant] ("" ou 0 = rien), ou null. Pas appelable par la page : seulement depuis noel_home.
-- 2. noel_home.offering : `was` (ce qui précède), quand `changed` est vrai. Seulement à celui qui offre (règle 1 : rien n'en revient au
--    propriétaire, et seul le cadeau lui-même est montré, jamais une donnée de réservation).
-- noel_home : copie de 2026-12-26-noel-livraison, plus `was`.

create index if not exists noel_journal_gift on public.noel_journal ((data ->> 'id'), at) where tbl = 'noel_gifts';

create or replace function public.noel_gift_was(p_gift bigint, p_since timestamptz)
returns jsonb language sql stable security definer set search_path = public as $$
  select nullif(jsonb_strip_nulls(jsonb_build_object(
      'title', case when o.title is distinct from g.title then jsonb_build_array(o.title, g.title) end,
      'url',   case when o.url   is distinct from g.url   then jsonb_build_array(coalesce(o.url, ''), coalesce(g.url, '')) end,
      'size',  case when o.size  is distinct from g.size  then jsonb_build_array(coalesce(o.size, ''), coalesce(g.size, '')) end,
      'color', case when o.color is distinct from g.color then jsonb_build_array(coalesce(o.color, ''), coalesce(g.color, '')) end,
      'note',  case when nullif(concat_ws(' · ', o.variant, o.note), '') is distinct from nullif(concat_ws(' · ', g.variant, g.note), '')
                    then jsonb_build_array(concat_ws(' · ', o.variant, o.note), concat_ws(' · ', g.variant, g.note)) end,
      'price', case when o.price is distinct from g.price then jsonb_build_array(coalesce(o.price, 0), coalesce(g.price, 0)) end)), '{}'::jsonb)
    from public.noel_gifts g,
         lateral (select r.* from public.noel_journal j, jsonb_populate_record(null::public.noel_gifts, j.data) r
                   where j.tbl = 'noel_gifts' and j.op = 'update' and j.data ->> 'id' = p_gift::text and j.at > p_since
                   order by j.at, j.id limit 1) o
   where g.id = p_gift
$$;
revoke all on function public.noel_gift_was(bigint, timestamptz) from public, anon, authenticated;

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'occasion', public.noel_occasion_of(me.id),
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'occasion', public.noel_occasion_of(m.id), 'fete', m.parent,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          -- « Je l'ai déjà reçu » posé par la personne pendant que je l'offrais : je suis prévenu (rien n'en revient à la personne)
          'received', g.received_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          -- Ce qui a changé depuis ma prise (nom, lien, taille, couleur, précisions, prix : l'ancienne valeur)
          'was', case when g.changed_at > x.at then public.noel_gift_was(g.id, x.at) end,
          -- Délai de livraison annoncé par le site ([min, max] jours) et date de ma prise : alerte « pas encore acheté » dans « J'offre »
          'ship', case when g.ship_min is not null then jsonb_build_array(g.ship_min, g.ship_max) end,
          'at', to_char(x.at at time zone 'Europe/Paris', 'YYYY-MM-DD'),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled, 'multi', x.multi,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled, false as multi
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled, false
                from public.noel_shares s where s.member_id = me.id
              union all
              -- Mes offres sur une idée pour plusieurs, encore en cours (ni remise, ni d'un Noël passé)
              select mc.gift_id, mc.claimed_at, mc.bought, null, mc.paid, false, false, true
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and (public.noel_received(g.id) is null
              or (g.received_at >= public.noel_season_start() and x.at >= public.noel_season_start()))), '[]'::jsonb));
end $$;

notify pgrst, 'reload schema';

-- ===== Migration 2026-12-31-noel-stickers-plus (appliquée sur le dev et en production le 3 décembre 2026, page d9ff555) =====
-- Stickers en plus (3 décembre 2026, demande de Dorian : « rajoute ÉNORMÉMENT de stickers et une recherche »).
-- À appliquer après 2026-12-30-noel-modifie (ne dépend que de 2026-12-29-noel-accroches), en tant que noel_owner
-- (psql --single-transaction), après un pg_dump -Fc. Dev d'abord. Mise en ligne : migration AVANT la page.
-- noel_style_clean : copie EXACTE de 2026-12-29-noel-accroches, plus le tableau « plus » (PACKS_PLUS de la page, sans les emojis déjà
-- dans « emojis ») accepté pour les stickers emoji (k = 'e') SEULEMENT : signature, emoji de la fiche et décor d'un cadeau gardent
-- la liste « emojis » (noel_gift_deco n'est pas touchée). Aucune table touchée, aucune migration de données. Décor seulement (règle 1).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  plus     text[] := array['😀','😃','😄','😁','😆','😅','🤣','😂','🙂','🙃','😉','😊','😇','🥰','😍','🤩','😘','😋',
                           '😜','🤪','😝','🤑','🤗','🤭','🤫','🤔','😏','🙄','😬','😌','😴','🥳','😎','🤓','🧐','😮',
                           '😳','🥺','😢','😭','😱','😤','😡','😈','💀','💩','🤡','👻','🎃','🥶','🥵','🤯','👶','🧒',
                           '👧','👦','👩','👨','👵','👴','🤶','👼','🤴','👰','🤵','🤰','🧝','🧛','🧞','🧟','👮','👷',
                           '💂','💃','🕺','🧘','🏃','🚶','🧗','🤸','🤹','🏊','🚣','🏇','👍','👎','👌','🤞','🤟','🤘',
                           '🤙','👋','👏','🙌','👐','🤲','🙏','🤝','✋','🤚','🖖','👆','👇','👈','👉','💅','🤳','👀',
                           '👂','👃','👄','👅','💋','🧠','🦷','🦴','🦵','🦶','🖤','🤍','🤎','💔','💕','💞','💓','💗',
                           '💘','💝','💟','💌','💯','💤','💦','💨','💬','💭','🔴','🟠','🟡','🟢','🔵','🟣','🟤','⚫',
                           '⚪','🟥','🟧','🟨','🟦','🟪','⬛','⬜','🔶','🔷','🔺','💠','🐮','🐄','🐖','🐑','🐐','🐓',
                           '🐔','🐣','🐤','🐥','🦆','🦃','🐇','🐭','🐁','🐹','🐸','🐕','🐩','🐈','🐎','🐾','🦮','🐵',
                           '🙈','🙉','🙊','🐒','🦍','🦧','🐯','🐅','🦁','🐆','🦓','🦒','🐘','🦏','🦛','🐪','🐫','🦙',
                           '🦘','🦥','🦦','🦨','🦡','🦔','🐺','🐗','🐊','🐍','🦎','🐧','🐦','🦅','🦚','🦩','🦤','🐝',
                           '🐛','🐌','🐞','🐜','🦗','🦂','🦟','🦐','🦞','🦭','🐋','🐟','🦪','🌷','🥀','🌺','🌼','💐',
                           '🌱','🪴','🌳','🌾','🌿','🍃','🍂','🌰','🎋','🪵','🌞','🌝','🌛','🌚','🌓','🌗','🌎','🌏',
                           '🌐','⛅','☔','🌂','🌀','🌁','💧','🌅','🌄','🌇','🌆','🌃','🌉','🗻','⛺','🍎','🍏','🍐',
                           '🍊','🍋','🍌','🍍','🥭','🍇','🍈','🍑','🥝','🍅','🥥','🥑','🍆','🥔','🥕','🌽','🥒','🥬',
                           '🥦','🧄','🧅','🥜','🫐','🍞','🥖','🥨','🥞','🧀','🍖','🍗','🥩','🥓','🌭','🥪','🌮','🌯',
                           '🥙','🍳','🥘','🍲','🥣','🥗','🍿','🧈','🧂','🍱','🍚','🍛','🍝','🍣','🍤','🥟','🫕','🍦',
                           '🍧','🍨','🎂','🧁','🥧','🍮','🍭','🍯','🍡','🍼','🥛','🍵','🫖','🧃','🥤','🍺','🍻','🍸',
                           '🍹','🍾','🥃','🍶','🎈','🪅','🎆','🎇','🧨','🎐','🏮','🎎','🪆','🎫','🧧','🛷','🎿','🏂',
                           '🥌','🧣','🧤','🧥','🥾','👢','⛪','🏈','⚾','🥎','🏉','🎳','🏏','🏑','🏒','🏓','🏸','🥅',
                           '⛳','🎣','🤿','🥋','🤺','🚵','🛶','🛼','🪁','🥇','🥈','🥉','🏅','🎤','🎼','🎶','🎷','🎺',
                           '🎻','🥁','🪕','🪗','🎭','🩰','🎪','🎠','🎡','🎢','🃏','🎴','🀄','🎱','🪀','🧶','🧵','🪡',
                           '🎰','👓','🥽','👔','👕','👖','👗','👘','👙','👚','👛','👜','🎒','👟','👞','👠','👡','🩴',
                           '🧢','🎩','👒','🎓','💄','💍','💼','🧳','🏠','🏡','🏢','🏥','🏫','🗼','🗽','🗿','⛲','🛁',
                           '🚿','🪑','🚪','🪟','🧺','🧹','🧼','🧽','🪥','🔑','🔒','📦','📮','📫','🛒','💡','🔋','📱',
                           '💻','⌚','⏰','⌛','📸','📹','🎥','💿','📀','📡','📞','📣','📢','🔊','🔍','🔨','🪛','🔧',
                           '🪚','🧰','🧲','🪜','🔬','🧬','🧮','🩺','💉','💊','🩹','📖','📕','📗','📘','📙','📓','📒',
                           '📝','📎','📏','📐','📌','📍','🔖','🚂','🚄','🚆','🚇','🚊','🚌','🚐','🚑','🚒','🚓','🚕',
                           '🚙','🚚','🚜','🛵','🛴','🚁','🛫','🛬','🪂','🚢','🚤','🚡','🚠','🚦','🚧','⛽','✅','❌',
                           '❓','❗','⭕','➕','🆗','🆒','🆕','🆓','🔝','🔆','🚫','⛔','🚩','🏴','🔅'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  anc text; per_a jsonb := '{}';   -- stickers accrochés : nombre par élément
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl','a'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        -- Accroche (facultative) : couverture « cv », titre d'une section « s:<nom> », « so » (occasion), « sa » (les autres idées), carte « g<id> ».
        -- Au plus 4 sur la couverture, 2 par section, 2 par carte. Sans accroche : ancienne position sur toute la liste.
        if el ? 'a' then
          if jsonb_typeof(el->'a') <> 'string' then return null; end if;
          anc := el->>'a';
          if anc !~ '^(cv|so|sa|g[0-9]{1,12}|s:.{1,30})$' or (anc like 's:%' and public.noel_clean_txt(to_jsonb(substr(anc, 3)), 30) is distinct from substr(anc, 3)) then return null; end if;
          per_a := per_a || jsonb_build_object(anc, coalesce((per_a->>anc)::int, 0) + 1);
          if (per_a->>anc)::int > (case when anc = 'cv' then 4 else 2 end) then return null; end if;
          one := one || jsonb_build_object('a', anc);
        end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis) or (el->>'e') = any(plus)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 60 else 120 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-01-noel-angle (appliquée sur le dev et en production le 3 décembre 2026, page 96e4fd0) =====
-- Angle libre des stickers (3 décembre 2026, demande de Dorian : « glisser l'angle avec une sorte de molette, vraiment l'angle qu'on veut »).
-- À appliquer après 2026-12-31-noel-stickers-plus, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc.
-- Dev d'abord. Mise en ligne : migration AVANT la page (sinon un angle au-delà de 45° est refusé : « invalid »).
-- noel_style_clean : copie EXACTE de 2026-12-31-noel-stickers-plus ; seule la borne de « r » (angle d'un sticker, en degrés) passe
-- de -45..45 à -180..180 (STK_RMAX de la page). Aucune table touchée, aucune migration de données. Décor seulement (règle 1).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  plus     text[] := array['😀','😃','😄','😁','😆','😅','🤣','😂','🙂','🙃','😉','😊','😇','🥰','😍','🤩','😘','😋',
                           '😜','🤪','😝','🤑','🤗','🤭','🤫','🤔','😏','🙄','😬','😌','😴','🥳','😎','🤓','🧐','😮',
                           '😳','🥺','😢','😭','😱','😤','😡','😈','💀','💩','🤡','👻','🎃','🥶','🥵','🤯','👶','🧒',
                           '👧','👦','👩','👨','👵','👴','🤶','👼','🤴','👰','🤵','🤰','🧝','🧛','🧞','🧟','👮','👷',
                           '💂','💃','🕺','🧘','🏃','🚶','🧗','🤸','🤹','🏊','🚣','🏇','👍','👎','👌','🤞','🤟','🤘',
                           '🤙','👋','👏','🙌','👐','🤲','🙏','🤝','✋','🤚','🖖','👆','👇','👈','👉','💅','🤳','👀',
                           '👂','👃','👄','👅','💋','🧠','🦷','🦴','🦵','🦶','🖤','🤍','🤎','💔','💕','💞','💓','💗',
                           '💘','💝','💟','💌','💯','💤','💦','💨','💬','💭','🔴','🟠','🟡','🟢','🔵','🟣','🟤','⚫',
                           '⚪','🟥','🟧','🟨','🟦','🟪','⬛','⬜','🔶','🔷','🔺','💠','🐮','🐄','🐖','🐑','🐐','🐓',
                           '🐔','🐣','🐤','🐥','🦆','🦃','🐇','🐭','🐁','🐹','🐸','🐕','🐩','🐈','🐎','🐾','🦮','🐵',
                           '🙈','🙉','🙊','🐒','🦍','🦧','🐯','🐅','🦁','🐆','🦓','🦒','🐘','🦏','🦛','🐪','🐫','🦙',
                           '🦘','🦥','🦦','🦨','🦡','🦔','🐺','🐗','🐊','🐍','🦎','🐧','🐦','🦅','🦚','🦩','🦤','🐝',
                           '🐛','🐌','🐞','🐜','🦗','🦂','🦟','🦐','🦞','🦭','🐋','🐟','🦪','🌷','🥀','🌺','🌼','💐',
                           '🌱','🪴','🌳','🌾','🌿','🍃','🍂','🌰','🎋','🪵','🌞','🌝','🌛','🌚','🌓','🌗','🌎','🌏',
                           '🌐','⛅','☔','🌂','🌀','🌁','💧','🌅','🌄','🌇','🌆','🌃','🌉','🗻','⛺','🍎','🍏','🍐',
                           '🍊','🍋','🍌','🍍','🥭','🍇','🍈','🍑','🥝','🍅','🥥','🥑','🍆','🥔','🥕','🌽','🥒','🥬',
                           '🥦','🧄','🧅','🥜','🫐','🍞','🥖','🥨','🥞','🧀','🍖','🍗','🥩','🥓','🌭','🥪','🌮','🌯',
                           '🥙','🍳','🥘','🍲','🥣','🥗','🍿','🧈','🧂','🍱','🍚','🍛','🍝','🍣','🍤','🥟','🫕','🍦',
                           '🍧','🍨','🎂','🧁','🥧','🍮','🍭','🍯','🍡','🍼','🥛','🍵','🫖','🧃','🥤','🍺','🍻','🍸',
                           '🍹','🍾','🥃','🍶','🎈','🪅','🎆','🎇','🧨','🎐','🏮','🎎','🪆','🎫','🧧','🛷','🎿','🏂',
                           '🥌','🧣','🧤','🧥','🥾','👢','⛪','🏈','⚾','🥎','🏉','🎳','🏏','🏑','🏒','🏓','🏸','🥅',
                           '⛳','🎣','🤿','🥋','🤺','🚵','🛶','🛼','🪁','🥇','🥈','🥉','🏅','🎤','🎼','🎶','🎷','🎺',
                           '🎻','🥁','🪕','🪗','🎭','🩰','🎪','🎠','🎡','🎢','🃏','🎴','🀄','🎱','🪀','🧶','🧵','🪡',
                           '🎰','👓','🥽','👔','👕','👖','👗','👘','👙','👚','👛','👜','🎒','👟','👞','👠','👡','🩴',
                           '🧢','🎩','👒','🎓','💄','💍','💼','🧳','🏠','🏡','🏢','🏥','🏫','🗼','🗽','🗿','⛲','🛁',
                           '🚿','🪑','🚪','🪟','🧺','🧹','🧼','🧽','🪥','🔑','🔒','📦','📮','📫','🛒','💡','🔋','📱',
                           '💻','⌚','⏰','⌛','📸','📹','🎥','💿','📀','📡','📞','📣','📢','🔊','🔍','🔨','🪛','🔧',
                           '🪚','🧰','🧲','🪜','🔬','🧬','🧮','🩺','💉','💊','🩹','📖','📕','📗','📘','📙','📓','📒',
                           '📝','📎','📏','📐','📌','📍','🔖','🚂','🚄','🚆','🚇','🚊','🚌','🚐','🚑','🚒','🚓','🚕',
                           '🚙','🚚','🚜','🛵','🛴','🚁','🛫','🛬','🪂','🚢','🚤','🚡','🚠','🚦','🚧','⛽','✅','❌',
                           '❓','❗','⭕','➕','🆗','🆒','🆕','🆓','🔝','🔆','🚫','⛔','🚩','🏴','🔅'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  anc text; per_a jsonb := '{}';   -- stickers accrochés : nombre par élément
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl','a'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -180 and 180 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        -- Accroche (facultative) : couverture « cv », titre d'une section « s:<nom> », « so » (occasion), « sa » (les autres idées), carte « g<id> ».
        -- Au plus 4 sur la couverture, 2 par section, 2 par carte. Sans accroche : ancienne position sur toute la liste.
        if el ? 'a' then
          if jsonb_typeof(el->'a') <> 'string' then return null; end if;
          anc := el->>'a';
          if anc !~ '^(cv|so|sa|g[0-9]{1,12}|s:.{1,30})$' or (anc like 's:%' and public.noel_clean_txt(to_jsonb(substr(anc, 3)), 30) is distinct from substr(anc, 3)) then return null; end if;
          per_a := per_a || jsonb_build_object(anc, coalesce((per_a->>anc)::int, 0) + 1);
          if (per_a->>anc)::int > (case when anc = 'cv' then 4 else 2 end) then return null; end if;
          one := one || jsonb_build_object('a', anc);
        end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis) or (el->>'e') = any(plus)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 60 else 120 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-02-noel-suivi (appliquée en production le 5 décembre 2026, page 4644a4f ; pas sur le dev) =====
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

-- ===== Migration 2027-01-03-noel-etats (appliquée en production le 5 décembre 2026, page 5dab790 ; pas sur le dev) =====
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

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-04-noel-enligne (appliquée sur le dev et en production le 6 décembre 2026, page f3b18bf) =====
-- Qui est en ligne (6 décembre 2026, demande de Dorian : « voir sur l'accueil le nombre de personnes en ligne, et qui en touchant »).
-- 1. Table noel_presence (fermée : RLS, aucune policy, revoke) : dernier signe de vie de chaque compte, une ligne par compte.
--    Pas une donnée de liste : non journalisée (comme noel_since). La page n'envoie un signe que quand le site est affiché à l'écran.
-- 2. noel_here(p_token, p_away) : note « je suis là » (ou « je pars » avec p_away, quand l'onglet est caché ou fermé) et renvoie les
--    personnes en ligne (signe depuis moins de 75 s), MOI EXCLU, parmi celles que je côtoie : qui partage un groupe avec moi
--    (même une personne qui offre seulement) ; tout le monde pour l'administrateur. Ni supprimés, ni profils enfants (jamais connectés).
--    Rien sur les listes ni sur ce que chacun regarde (règle 1) : un prénom, c'est tout ; hasList dit si la page peut ouvrir sa liste.
--    Écriture au plus toutes les 10 s par compte.
-- Mise en ligne : migration AVANT la page.

create table public.noel_presence (
  member_id bigint primary key references public.noel_members(id),
  seen_at timestamptz not null default now()
);
alter table public.noel_presence enable row level security;
revoke all on public.noel_presence from public, anon, authenticated;

create or replace function public.noel_here(p_token text, p_away boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_now timestamptz := now();
        v_at timestamptz := case when coalesce(p_away, false) then now() - interval '1 hour' else now() end;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  insert into public.noel_presence as p (member_id, seen_at) values (me.id, v_at)
  on conflict (member_id) do update set seen_at = excluded.seen_at
   where coalesce(p_away, false) or p.seen_at < v_now - interval '10 seconds';
  if coalesce(p_away, false) then return jsonb_build_object('ok', true); end if;
  return jsonb_build_object('people', coalesce((
    select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'hasList', m.has_list) order by m.name)
      from public.noel_presence p join public.noel_members m on m.id = p.member_id
     where p.seen_at > v_now - interval '75 seconds' and m.id <> me.id and m.removed_at is null
       and (me.is_admin or exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                                    where a.member_id = me.id and b.member_id = m.id))), '[]'::jsonb));
end $$;

revoke all on function public.noel_here(text, boolean) from public;
grant execute on function public.noel_here(text, boolean) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-05-noel-demande (appliquée sur le dev et en production le 6 décembre 2026, page f3b18bf) =====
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

-- ===== Migration 2027-01-06-noel-reactions (PAS encore appliquée) =====
-- Réactions sous une liste (6 décembre 2026, demande de Dorian : « au lieu de juste un coeur, plus de réactions et un compteur en dessous »).
-- Remplace le seul bouton « 🤍 Bravo pour la déco » par une rangée de 6 réactions : 💚 😍 🎉 👏 😂 🔥, chacune avec son compteur.
-- Comme « Bravo pour la déco » : porte sur la LISTE, jamais sur un cadeau, sans texte libre (règle 1). Même conditions : liste décorée,
-- ni la sienne ni une liste que je gère. Chacun peut mettre plusieurs réactions et les retirer.
-- 1. Le 💚 reste dans noel_style_likes (déjà là, déjà journalisée : aucune migration de données, « Depuis ta dernière visite » continue de le compter).
--    Les cinq autres vont dans la table noel_list_reactions (fermée : RLS, aucune policy, revoke ; journalisée ; jamais effacée : retirer = reacted_at null).
-- 2. noel_react(p_token, p_member, p_emoji, p_on) : réagir ou retirer. Liste fermée des six réactions (en double dans la page : REACTS).
-- 3. noel_reactions(p_token, p_member) : counts {emoji: n}, mine [emoji] ; pour la personne et qui gère sa liste, names (prénoms, sans
--    dire qui a mis quoi), comme les prénoms de « Bravo pour la déco ». Les autres : seulement les nombres et leurs propres réactions.
-- Mise en ligne : migration AVANT la page.

create table public.noel_list_reactions (
  owner_id bigint not null references public.noel_members(id),
  member_id bigint not null references public.noel_members(id),
  emoji text not null,
  reacted_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (owner_id, member_id, emoji),
  check (owner_id <> member_id),
  check (emoji in ('😍', '🎉', '👏', '😂', '🔥'))
);
alter table public.noel_list_reactions enable row level security;
revoke all on public.noel_list_reactions from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_list_reactions for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_list_reactions for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_list_reactions for each statement execute function public.noel_no_delete();

create or replace function public.noel_react(p_token text, p_member bigint, p_emoji text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); st jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_emoji is null or p_emoji <> all (array['💚', '😍', '🎉', '👏', '😂', '🔥']) then return jsonb_build_object('error', 'invalid'); end if;
  if p_emoji = '💚' then return public.noel_style_like(p_token, p_member, p_on); end if;
  if p_member is null or p_member = me.id or public.noel_manages(me.id, p_member) or not public.noel_sees(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  select style into st from public.noel_members where id = p_member and removed_at is null;
  if st is null or st = '{}'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_list_reactions as r (owner_id, member_id, emoji, reacted_at) values (p_member, me.id, p_emoji, case when p_on then now() end)
  on conflict (owner_id, member_id, emoji) do update
    set reacted_at = case when p_on then coalesce(r.reacted_at, now()) end
    where r.reacted_at is distinct from case when p_on then coalesce(r.reacted_at, now()) end;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_reactions(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner boolean; res jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not public.noel_sees(me.id, p_member) then return jsonb_build_object('error', 'denied'); end if;
  v_owner := p_member = me.id or public.noel_manages(me.id, p_member);
  with r as (
    select '💚'::text as e, l.member_id, l.liked_at as at from public.noel_style_likes l where l.owner_id = p_member and l.liked_at is not null
    union all
    select x.emoji, x.member_id, x.reacted_at from public.noel_list_reactions x where x.owner_id = p_member and x.reacted_at is not null),
  a as (select r.e, r.member_id, r.at, m.name from r join public.noel_members m on m.id = r.member_id and m.removed_at is null)
  select jsonb_build_object(
    'counts', coalesce((select jsonb_object_agg(e, n) from (select e, count(*) as n from a group by e) c), '{}'::jsonb),
    'mine', coalesce((select jsonb_agg(e order by e) from a where member_id = me.id), '[]'::jsonb))
    || case when v_owner then jsonb_build_object('names', coalesce((select jsonb_agg(n order by f) from (select name as n, min(at) as f from a group by name) z), '[]'::jsonb)) else '{}'::jsonb end
    into res;
  return res;
end $$;

revoke all on function public.noel_react(text, bigint, text, boolean), public.noel_reactions(text, bigint) from public;
grant execute on function public.noel_react(text, bigint, text, boolean), public.noel_reactions(text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== 2027-01-07-noel-merci =====
-- « Mon merci » (6 décembre 2026, demande de Dorian) : chacun peut enregistrer à l'avance un petit mot vocal et choisir un GIF de remerciement
-- pour SA liste. Quand quelqu'un prend un cadeau sur cette liste, c'est CELUI QUI OFFRE qui entend et voit le merci, tout de suite.
-- Règle 1 : le propriétaire n'est jamais prévenu de rien ; il ne voit que ce qu'il a lui-même enregistré. Aucune réponse du propriétaire ne
-- dépend d'une réservation.
-- 1. Table noel_thanks (fermée : RLS, aucune policy, revoke ; jamais effacée : retirer = colonnes à null ; journalisée) : une ligne par liste,
--    un audio (500 octets à 250 Ko : webm, mp4, ogg ou mpeg) et un GIF (500 octets à 700 Ko, signature GIF8). Chaque version a un identifiant
--    au hasard (adresse /merci/<id>) : un nouvel enregistrement change l'identifiant, les anciennes adresses ne servent plus.
--    Taille : le serveur relaie 1 Mo au plus par demande, l'audio et le GIF partent donc séparément.
-- 2. noel_thanks_save(p_token, p_member, p_kind, p_data, p_mime) : p_member null = moi ; ou une liste que je gère. p_data vide = retirer.
--    20 changements par heure et par liste.
-- 3. noel_thanks_mine(p_token, p_member) : ce que j'ai enregistré (identifiants), pour moi ou une liste que je gère.
-- 4. noel_thanks(p_token, p_member) : pour celui qui OFFRE quelque chose sur la liste de p_member (prise, offre « plusieurs fois » ou
--    participation) : les identifiants du merci. Rien sinon (même réponse « vide » qu'une liste sans merci).
-- 5. noel_thanks_get(p_id) : lecture par le serveur (adresse /merci/<id>), clé de service seulement, jamais relayée.
-- Mise en ligne : migration AVANT la page.

create table public.noel_thanks (
  member_id bigint primary key references public.noel_members(id),
  audio bytea check (audio is null or octet_length(audio) between 500 and 250000),
  audio_mime text check (audio_mime is null or audio_mime in ('audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg')),
  audio_id text check (audio_id is null or audio_id ~ '^[a-f0-9]{24}$'),
  gif bytea check (gif is null or octet_length(gif) between 500 and 700000),
  gif_id text check (gif_id is null or gif_id ~ '^[a-f0-9]{24}$'),
  updated_at timestamptz not null default now(),
  hour_at timestamptz,
  hour_n int not null default 0,
  check ((audio is null) = (audio_mime is null and audio_id is null)),
  check ((gif is null) = (gif_id is null))
);
alter table public.noel_thanks enable row level security;
revoke all on public.noel_thanks from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_thanks for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_thanks for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_thanks for each statement execute function public.noel_no_delete();

create or replace function public.noel_thanks_save(p_token text, p_member bigint, p_kind text, p_data text, p_mime text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare me public.noel_members := public.noel_auth(p_token); who bigint; b bytea; v text; cur public.noel_thanks; n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  who := coalesce(p_member, me.id);
  if not (who = me.id or public.noel_manages(me.id, who)) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = who and removed_at is null and has_list) then return jsonb_build_object('error', 'denied'); end if;
  if p_kind not in ('audio', 'gif') then return jsonb_build_object('error', 'invalid'); end if;
  if nullif(p_data, '') is not null then
    if char_length(p_data) > 960000 then return jsonb_build_object('error', 'invalid'); end if;
    begin b := decode(p_data, 'base64'); exception when others then return jsonb_build_object('error', 'invalid'); end;
    if p_kind = 'gif' and (octet_length(b) not between 500 and 700000 or substring(b from 1 for 4) <> '\x47494638'::bytea) then
      return jsonb_build_object('error', 'invalid');
    end if;
    if p_kind = 'audio' and (octet_length(b) not between 500 and 250000
        or p_mime is null or p_mime not in ('audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg')) then
      return jsonb_build_object('error', 'invalid');
    end if;
    v := encode(gen_random_bytes(12), 'hex');
  end if;
  insert into public.noel_thanks(member_id) values (who) on conflict (member_id) do nothing;
  select * into cur from public.noel_thanks where member_id = who for update;
  n := case when cur.hour_at is not null and cur.hour_at > now() - interval '1 hour' then cur.hour_n else 0 end;
  if n >= 20 then return jsonb_build_object('error', 'throttled'); end if;
  if p_kind = 'gif' then
    update public.noel_thanks set gif = b, gif_id = v, updated_at = now(),
           hour_at = case when n = 0 then now() else hour_at end, hour_n = n + 1 where member_id = who;
  else
    update public.noel_thanks set audio = b, audio_mime = case when b is null then null else p_mime end, audio_id = v, updated_at = now(),
           hour_at = case when n = 0 then now() else hour_at end, hour_n = n + 1 where member_id = who;
  end if;
  return jsonb_build_object('ok', true, 'id', v);
end $$;

create or replace function public.noel_thanks_mine(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); who bigint; t public.noel_thanks;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  who := coalesce(p_member, me.id);
  if not (who = me.id or public.noel_manages(me.id, who)) then return jsonb_build_object('error', 'denied'); end if;
  select * into t from public.noel_thanks where member_id = who;
  return jsonb_build_object('audio', t.audio_id, 'gif', t.gif_id, 'mime', t.audio_mime);
end $$;

create or replace function public.noel_thanks(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); t public.noel_thanks;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or p_member = me.id or public.noel_manages(me.id, p_member) or not public.noel_sees(me.id, p_member)
     or not exists (select 1 from public.noel_gifts g where g.owner_id = p_member and g.removed_at is null and public.noel_i_offer(me.id, g.id)) then
    return jsonb_build_object('audio', null, 'gif', null, 'mime', null);
  end if;
  select * into t from public.noel_thanks where member_id = p_member;
  return jsonb_build_object('audio', t.audio_id, 'gif', t.gif_id, 'mime', t.audio_mime);
end $$;

create or replace function public.noel_thanks_get(p_id text)
returns jsonb language sql stable security definer set search_path = public as $$
  select case when t.audio_id = p_id then jsonb_build_object('mime', t.audio_mime, 'data', encode(t.audio, 'base64'))
              else jsonb_build_object('mime', 'image/gif', 'data', encode(t.gif, 'base64')) end
    from public.noel_thanks t where p_id ~ '^[a-f0-9]{24}$' and (t.audio_id = p_id or t.gif_id = p_id) limit 1
$$;

revoke all on function public.noel_thanks_save(text, bigint, text, text, text), public.noel_thanks_mine(text, bigint),
  public.noel_thanks(text, bigint), public.noel_thanks_get(text) from public;
grant execute on function public.noel_thanks_save(text, bigint, text, text, text), public.noel_thanks_mine(text, bigint),
  public.noel_thanks(text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== 2027-01-08-noel-musique =====
-- Musique sur une liste (6 décembre 2026, demande de Dorian : « n'importe quoi depuis YouTube », avec la seconde où ça démarre).
-- À appliquer après 2027-01-07-noel-merci, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (sinon « invalid » à l'enregistrement d'un style avec musique).
-- noel_style_clean : copie EXACTE de 2027-01-01-noel-angle, plus la clé `mu` = {v: identifiant YouTube (11 caractères), t: seconde de départ
-- (0 à 43 200), n: titre, 60 caractères, facultatif}. Aucune table touchée, aucune donnée migrée. Décor seulement (règle 1).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  plus     text[] := array['😀','😃','😄','😁','😆','😅','🤣','😂','🙂','🙃','😉','😊','😇','🥰','😍','🤩','😘','😋',
                           '😜','🤪','😝','🤑','🤗','🤭','🤫','🤔','😏','🙄','😬','😌','😴','🥳','😎','🤓','🧐','😮',
                           '😳','🥺','😢','😭','😱','😤','😡','😈','💀','💩','🤡','👻','🎃','🥶','🥵','🤯','👶','🧒',
                           '👧','👦','👩','👨','👵','👴','🤶','👼','🤴','👰','🤵','🤰','🧝','🧛','🧞','🧟','👮','👷',
                           '💂','💃','🕺','🧘','🏃','🚶','🧗','🤸','🤹','🏊','🚣','🏇','👍','👎','👌','🤞','🤟','🤘',
                           '🤙','👋','👏','🙌','👐','🤲','🙏','🤝','✋','🤚','🖖','👆','👇','👈','👉','💅','🤳','👀',
                           '👂','👃','👄','👅','💋','🧠','🦷','🦴','🦵','🦶','🖤','🤍','🤎','💔','💕','💞','💓','💗',
                           '💘','💝','💟','💌','💯','💤','💦','💨','💬','💭','🔴','🟠','🟡','🟢','🔵','🟣','🟤','⚫',
                           '⚪','🟥','🟧','🟨','🟦','🟪','⬛','⬜','🔶','🔷','🔺','💠','🐮','🐄','🐖','🐑','🐐','🐓',
                           '🐔','🐣','🐤','🐥','🦆','🦃','🐇','🐭','🐁','🐹','🐸','🐕','🐩','🐈','🐎','🐾','🦮','🐵',
                           '🙈','🙉','🙊','🐒','🦍','🦧','🐯','🐅','🦁','🐆','🦓','🦒','🐘','🦏','🦛','🐪','🐫','🦙',
                           '🦘','🦥','🦦','🦨','🦡','🦔','🐺','🐗','🐊','🐍','🦎','🐧','🐦','🦅','🦚','🦩','🦤','🐝',
                           '🐛','🐌','🐞','🐜','🦗','🦂','🦟','🦐','🦞','🦭','🐋','🐟','🦪','🌷','🥀','🌺','🌼','💐',
                           '🌱','🪴','🌳','🌾','🌿','🍃','🍂','🌰','🎋','🪵','🌞','🌝','🌛','🌚','🌓','🌗','🌎','🌏',
                           '🌐','⛅','☔','🌂','🌀','🌁','💧','🌅','🌄','🌇','🌆','🌃','🌉','🗻','⛺','🍎','🍏','🍐',
                           '🍊','🍋','🍌','🍍','🥭','🍇','🍈','🍑','🥝','🍅','🥥','🥑','🍆','🥔','🥕','🌽','🥒','🥬',
                           '🥦','🧄','🧅','🥜','🫐','🍞','🥖','🥨','🥞','🧀','🍖','🍗','🥩','🥓','🌭','🥪','🌮','🌯',
                           '🥙','🍳','🥘','🍲','🥣','🥗','🍿','🧈','🧂','🍱','🍚','🍛','🍝','🍣','🍤','🥟','🫕','🍦',
                           '🍧','🍨','🎂','🧁','🥧','🍮','🍭','🍯','🍡','🍼','🥛','🍵','🫖','🧃','🥤','🍺','🍻','🍸',
                           '🍹','🍾','🥃','🍶','🎈','🪅','🎆','🎇','🧨','🎐','🏮','🎎','🪆','🎫','🧧','🛷','🎿','🏂',
                           '🥌','🧣','🧤','🧥','🥾','👢','⛪','🏈','⚾','🥎','🏉','🎳','🏏','🏑','🏒','🏓','🏸','🥅',
                           '⛳','🎣','🤿','🥋','🤺','🚵','🛶','🛼','🪁','🥇','🥈','🥉','🏅','🎤','🎼','🎶','🎷','🎺',
                           '🎻','🥁','🪕','🪗','🎭','🩰','🎪','🎠','🎡','🎢','🃏','🎴','🀄','🎱','🪀','🧶','🧵','🪡',
                           '🎰','👓','🥽','👔','👕','👖','👗','👘','👙','👚','👛','👜','🎒','👟','👞','👠','👡','🩴',
                           '🧢','🎩','👒','🎓','💄','💍','💼','🧳','🏠','🏡','🏢','🏥','🏫','🗼','🗽','🗿','⛲','🛁',
                           '🚿','🪑','🚪','🪟','🧺','🧹','🧼','🧽','🪥','🔑','🔒','📦','📮','📫','🛒','💡','🔋','📱',
                           '💻','⌚','⏰','⌛','📸','📹','🎥','💿','📀','📡','📞','📣','📢','🔊','🔍','🔨','🪛','🔧',
                           '🪚','🧰','🧲','🪜','🔬','🧬','🧮','🩺','💉','💊','🩹','📖','📕','📗','📘','📙','📓','📒',
                           '📝','📎','📏','📐','📌','📍','🔖','🚂','🚄','🚆','🚇','🚊','🚌','🚐','🚑','🚒','🚓','🚕',
                           '🚙','🚚','🚜','🛵','🛴','🚁','🛫','🛬','🪂','🚢','🚤','🚡','🚠','🚦','🚧','⛽','✅','❌',
                           '❓','❗','⭕','➕','🆗','🆒','🆕','🆓','🔝','🔆','🚫','⛔','🚩','🏴','🔅'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  anc text; per_a jsonb := '{}';   -- stickers accrochés : nombre par élément
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'mu' then
      -- Musique de la liste (YouTube) : identifiant de vidéo (11 caractères), seconde de départ, titre facultatif
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('v', 't', 'n')) then return null; end if;
      if coalesce(jsonb_typeof(v->'v'), '') <> 'string' or (v->>'v') !~ '^[A-Za-z0-9_-]{11}$' then return null; end if;
      if v ? 't' and (jsonb_typeof(v->'t') <> 'number' or (v->>'t') !~ '^[0-9]{1,5}$' or (v->>'t')::int > 43200) then return null; end if;
      t := null;
      if v ? 'n' then
        t := public.noel_clean_txt(v->'n', 60);
        if t is null then return null; end if;
      end if;
      o := o || jsonb_build_object('mu', jsonb_build_object('v', v->>'v', 't', coalesce((v->>'t')::int, 0)) || case when coalesce(t, '') <> '' then jsonb_build_object('n', t) else '{}'::jsonb end);
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl','a'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -180 and 180 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        -- Accroche (facultative) : couverture « cv », titre d'une section « s:<nom> », « so » (occasion), « sa » (les autres idées), carte « g<id> ».
        -- Au plus 4 sur la couverture, 2 par section, 2 par carte. Sans accroche : ancienne position sur toute la liste.
        if el ? 'a' then
          if jsonb_typeof(el->'a') <> 'string' then return null; end if;
          anc := el->>'a';
          if anc !~ '^(cv|so|sa|g[0-9]{1,12}|s:.{1,30})$' or (anc like 's:%' and public.noel_clean_txt(to_jsonb(substr(anc, 3)), 30) is distinct from substr(anc, 3)) then return null; end if;
          per_a := per_a || jsonb_build_object(anc, coalesce((per_a->>anc)::int, 0) + 1);
          if (per_a->>anc)::int > (case when anc = 'cv' then 4 else 2 end) then return null; end if;
          one := one || jsonb_build_object('a', anc);
        end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis) or (el->>'e') = any(plus)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 60 else 120 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

notify pgrst, 'reload schema';

-- ===== 2027-01-09-noel-merci-droits =====
-- Correctif de « Mon merci » (6 décembre 2026) : le serveur lit le GIF et le son par noel_thanks_get avec la clé de service, mais la migration
-- 2027-01-07-noel-merci n'avait pas accordé ce droit à service_role : /merci/<id> répondait 404 (GIF cassé, son muet).
-- 1. service_role peut exécuter noel_thanks_get (comme noel_push_due et noel_track_due). 2. Jamais appelable depuis l'API publique : on retire aussi
--    anon et authenticated (la migration d'origine n'avait retiré que public). Aucune donnée touchée.
grant execute on function public.noel_thanks_get(text) to service_role;
revoke all on function public.noel_thanks_get(text) from public, anon, authenticated;

notify pgrst, 'reload schema';

-- ===== 2027-01-10-noel-merci-wav =====
-- « Mon merci » : le vocal en WAV (6 décembre 2026, demande de Dorian : « le vocal ne s'entend que la première seconde »).
-- Sur iPhone, MediaRecorder produit un MP4 fragmenté que Safari ne relit pas en entier. La page enregistre donc elle-même un WAV (mono, 11 025 Hz,
-- 16 bits, 20 s au plus : ~441 Ko, lisible partout). La base l'accepte : 'audio/wav' (signature RIFF…WAVE), audio jusqu'à 480 Ko (le serveur relaie 1 Mo
-- au plus : 480 Ko en base64 = 640 Ko). Les anciens types restent permis. Aucune donnée touchée. Mise en ligne : migration AVANT la page.
alter table public.noel_thanks drop constraint if exists noel_thanks_audio_check;
alter table public.noel_thanks add constraint noel_thanks_audio_check check (audio is null or octet_length(audio) between 500 and 480000);
alter table public.noel_thanks drop constraint if exists noel_thanks_audio_mime_check;
alter table public.noel_thanks add constraint noel_thanks_audio_mime_check check (audio_mime is null or audio_mime in ('audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg', 'audio/wav'));

create or replace function public.noel_thanks_save(p_token text, p_member bigint, p_kind text, p_data text, p_mime text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare me public.noel_members := public.noel_auth(p_token); who bigint; b bytea; v text; cur public.noel_thanks; n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  who := coalesce(p_member, me.id);
  if not (who = me.id or public.noel_manages(me.id, who)) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = who and removed_at is null and has_list) then return jsonb_build_object('error', 'denied'); end if;
  if p_kind not in ('audio', 'gif') then return jsonb_build_object('error', 'invalid'); end if;
  if nullif(p_data, '') is not null then
    if char_length(p_data) > 960000 then return jsonb_build_object('error', 'invalid'); end if;
    begin b := decode(p_data, 'base64'); exception when others then return jsonb_build_object('error', 'invalid'); end;
    if p_kind = 'gif' and (octet_length(b) not between 500 and 700000 or substring(b from 1 for 4) <> '\x47494638'::bytea) then
      return jsonb_build_object('error', 'invalid');
    end if;
    if p_kind = 'audio' and (octet_length(b) not between 500 and 480000
        or p_mime is null or p_mime not in ('audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg', 'audio/wav')
        or (p_mime = 'audio/wav' and (substring(b from 1 for 4) <> '\x52494646'::bytea or substring(b from 9 for 4) <> '\x57415645'::bytea))) then
      return jsonb_build_object('error', 'invalid');
    end if;
    v := encode(gen_random_bytes(12), 'hex');
  end if;
  insert into public.noel_thanks(member_id) values (who) on conflict (member_id) do nothing;
  select * into cur from public.noel_thanks where member_id = who for update;
  n := case when cur.hour_at is not null and cur.hour_at > now() - interval '1 hour' then cur.hour_n else 0 end;
  if n >= 20 then return jsonb_build_object('error', 'throttled'); end if;
  if p_kind = 'gif' then
    update public.noel_thanks set gif = b, gif_id = v, updated_at = now(),
           hour_at = case when n = 0 then now() else hour_at end, hour_n = n + 1 where member_id = who;
  else
    update public.noel_thanks set audio = b, audio_mime = case when b is null then null else p_mime end, audio_id = v, updated_at = now(),
           hour_at = case when n = 0 then now() else hour_at end, hour_n = n + 1 where member_id = who;
  end if;
  return jsonb_build_object('ok', true, 'id', v);
end $$;

-- Droits : inchangés (CREATE OR REPLACE garde les droits d'exécution de noel_thanks_save)
notify pgrst, 'reload schema';

-- ===== 2027-01-11-noel-commentaires =====
-- Commentaires sous une liste (6 décembre 2026, demande de Dorian : « une section commentaires en bas des listes, avec un système de réponse du
-- propriétaire, pas anonyme le tout »). Chaque commentaire porte le prénom de son auteur ; le propriétaire (ou qui gère sa liste) répond sous chaque commentaire.
-- Comme les réactions : porte sur la LISTE, jamais sur un cadeau ni sur une réservation (règle 1) ; la page rappelle de ne pas dire ce qu'on offre.
-- 1. Table noel_comments (fermée : RLS, aucune policy, revoke ; journalisée ; jamais effacée : supprimer = removed_at) : liste, auteur, texte (1 à 300 car.),
--    réponse (texte, auteur de la réponse, date ; vide = retirée).
-- 2. noel_comment_add(p_token, p_list, p_body) : celui qui voit la liste, ni son propriétaire ni qui la gère (eux répondent) ; 20 par heure.
-- 3. noel_comment_reply(p_token, p_id, p_body) : le propriétaire ou qui gère sa liste ; texte vide = retirer la réponse.
-- 4. noel_comment_remove(p_token, p_id) : l'auteur, le propriétaire, qui gère la liste, ou l'administrateur (removed_at).
-- 5. noel_comments(p_token, p_list) : tout ce que voit celui qui voit la liste (prénoms ; comptes supprimés exclus), les 100 derniers, du plus récent au plus ancien ;
--    can_write, owner (propriétaire ou gestionnaire), unanswered (sans réponse, pour le propriétaire seulement).
-- Mise en ligne : migration AVANT la page.

create table public.noel_comments (
  id bigserial primary key,
  list_id bigint not null references public.noel_members(id),
  author_id bigint not null references public.noel_members(id),
  body text not null check (char_length(body) between 1 and 300),
  created_at timestamptz not null default now(),
  removed_at timestamptz,
  reply text check (reply is null or char_length(reply) between 1 and 300),
  reply_by bigint references public.noel_members(id),
  reply_at timestamptz,
  check (list_id <> author_id),
  check ((reply is null) = (reply_by is null) and (reply is null) = (reply_at is null))
);
create index noel_comments_list_idx on public.noel_comments (list_id, created_at desc);
alter table public.noel_comments enable row level security;
revoke all on public.noel_comments from public, anon, authenticated;
revoke all on sequence public.noel_comments_id_seq from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_comments for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_comments for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_comments for each statement execute function public.noel_no_delete();

create or replace function public.noel_comment_add(p_token text, p_list bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); t text; n int; v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_list is null or p_list = me.id or public.noel_manages(me.id, p_list) or not public.noel_sees(me.id, p_list)
     or not exists (select 1 from public.noel_members where id = p_list and removed_at is null and has_list) then
    return jsonb_build_object('error', 'denied');
  end if;
  t := public.noel_clean_txt(to_jsonb(coalesce(p_body, '')), 300);
  if t is null or t = '' then return jsonb_build_object('error', 'invalid'); end if;
  select count(*) into n from public.noel_comments where author_id = me.id and created_at > now() - interval '1 hour';
  if n >= 20 then return jsonb_build_object('error', 'throttled'); end if;
  insert into public.noel_comments(list_id, author_id, body) values (p_list, me.id, t) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.noel_comment_reply(p_token text, p_id bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); c public.noel_comments; t text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into c from public.noel_comments where id = p_id and removed_at is null for update;
  if c.id is null or not (c.list_id = me.id or public.noel_manages(me.id, c.list_id)) then return jsonb_build_object('error', 'denied'); end if;
  t := public.noel_clean_txt(to_jsonb(coalesce(p_body, '')), 300);
  if t is null then return jsonb_build_object('error', 'invalid'); end if;
  if t = '' then
    update public.noel_comments set reply = null, reply_by = null, reply_at = null where id = c.id;
  else
    update public.noel_comments set reply = t, reply_by = me.id, reply_at = now() where id = c.id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_comment_remove(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); c public.noel_comments;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into c from public.noel_comments where id = p_id and removed_at is null for update;
  if c.id is null or not (c.author_id = me.id or c.list_id = me.id or public.noel_manages(me.id, c.list_id) or me.is_admin) then
    return jsonb_build_object('error', 'denied');
  end if;
  update public.noel_comments set removed_at = now() where id = c.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_comments(p_token text, p_list bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner boolean; v_write boolean;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_list is null or not public.noel_sees(me.id, p_list) then return jsonb_build_object('error', 'denied'); end if;
  v_owner := p_list = me.id or public.noel_manages(me.id, p_list);
  v_write := not v_owner and exists (select 1 from public.noel_members where id = p_list and removed_at is null and has_list);
  return jsonb_build_object(
    'can_write', v_write, 'owner', v_owner,
    'unanswered', case when v_owner then (select count(*) from public.noel_comments c join public.noel_members a on a.id = c.author_id and a.removed_at is null
                                           where c.list_id = p_list and c.removed_at is null and c.reply is null) else 0 end,
    'list', coalesce((select jsonb_agg(z.x order by z.at desc, z.cid desc) from (
      select c.created_at as at, c.id as cid,
             jsonb_build_object('id', c.id, 'by', jsonb_build_object('id', a.id, 'name', a.name), 'at', c.created_at, 'body', c.body, 'mine', a.id = me.id,
               'reply', c.reply, 'reply_at', c.reply_at, 'reply_by', rb.name,
               'can_remove', (a.id = me.id or v_owner or me.is_admin)) as x
        from public.noel_comments c
        join public.noel_members a on a.id = c.author_id and a.removed_at is null
        left join public.noel_members rb on rb.id = c.reply_by
       where c.list_id = p_list and c.removed_at is null
       order by c.created_at desc, c.id desc limit 100) z), '[]'::jsonb));
end $$;

revoke all on function public.noel_comment_add(text, bigint, text), public.noel_comment_reply(text, bigint, text), public.noel_comment_remove(text, bigint),
  public.noel_comments(text, bigint) from public;
grant execute on function public.noel_comment_add(text, bigint, text), public.noel_comment_reply(text, bigint, text), public.noel_comment_remove(text, bigint),
  public.noel_comments(text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== 2027-01-12-noel-photos-fond =====
-- Fond en photo, bannière en bas et sa taille (6 décembre 2026, demande de Dorian).
-- À appliquer après 2027-01-11-noel-commentaires, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (sinon « invalid » à l'enregistrement d'un style avec ces réglages).
-- noel_style_clean : copie EXACTE de 2027-01-08-noel-musique, plus trois clés : `bg` = photo de fond (id d'une photo envoyée, même règle que `cv`),
-- `cp` = place de la bannière ('b' = en bas de la liste ; absente = en haut), `cs` = taille de la bannière ('f' fine, 'm' moyenne, 'h' haute ;
-- absente = grande, comme avant). Aucune table touchée, aucune donnée migrée. Décor seulement (règle 1).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  plus     text[] := array['😀','😃','😄','😁','😆','😅','🤣','😂','🙂','🙃','😉','😊','😇','🥰','😍','🤩','😘','😋',
                           '😜','🤪','😝','🤑','🤗','🤭','🤫','🤔','😏','🙄','😬','😌','😴','🥳','😎','🤓','🧐','😮',
                           '😳','🥺','😢','😭','😱','😤','😡','😈','💀','💩','🤡','👻','🎃','🥶','🥵','🤯','👶','🧒',
                           '👧','👦','👩','👨','👵','👴','🤶','👼','🤴','👰','🤵','🤰','🧝','🧛','🧞','🧟','👮','👷',
                           '💂','💃','🕺','🧘','🏃','🚶','🧗','🤸','🤹','🏊','🚣','🏇','👍','👎','👌','🤞','🤟','🤘',
                           '🤙','👋','👏','🙌','👐','🤲','🙏','🤝','✋','🤚','🖖','👆','👇','👈','👉','💅','🤳','👀',
                           '👂','👃','👄','👅','💋','🧠','🦷','🦴','🦵','🦶','🖤','🤍','🤎','💔','💕','💞','💓','💗',
                           '💘','💝','💟','💌','💯','💤','💦','💨','💬','💭','🔴','🟠','🟡','🟢','🔵','🟣','🟤','⚫',
                           '⚪','🟥','🟧','🟨','🟦','🟪','⬛','⬜','🔶','🔷','🔺','💠','🐮','🐄','🐖','🐑','🐐','🐓',
                           '🐔','🐣','🐤','🐥','🦆','🦃','🐇','🐭','🐁','🐹','🐸','🐕','🐩','🐈','🐎','🐾','🦮','🐵',
                           '🙈','🙉','🙊','🐒','🦍','🦧','🐯','🐅','🦁','🐆','🦓','🦒','🐘','🦏','🦛','🐪','🐫','🦙',
                           '🦘','🦥','🦦','🦨','🦡','🦔','🐺','🐗','🐊','🐍','🦎','🐧','🐦','🦅','🦚','🦩','🦤','🐝',
                           '🐛','🐌','🐞','🐜','🦗','🦂','🦟','🦐','🦞','🦭','🐋','🐟','🦪','🌷','🥀','🌺','🌼','💐',
                           '🌱','🪴','🌳','🌾','🌿','🍃','🍂','🌰','🎋','🪵','🌞','🌝','🌛','🌚','🌓','🌗','🌎','🌏',
                           '🌐','⛅','☔','🌂','🌀','🌁','💧','🌅','🌄','🌇','🌆','🌃','🌉','🗻','⛺','🍎','🍏','🍐',
                           '🍊','🍋','🍌','🍍','🥭','🍇','🍈','🍑','🥝','🍅','🥥','🥑','🍆','🥔','🥕','🌽','🥒','🥬',
                           '🥦','🧄','🧅','🥜','🫐','🍞','🥖','🥨','🥞','🧀','🍖','🍗','🥩','🥓','🌭','🥪','🌮','🌯',
                           '🥙','🍳','🥘','🍲','🥣','🥗','🍿','🧈','🧂','🍱','🍚','🍛','🍝','🍣','🍤','🥟','🫕','🍦',
                           '🍧','🍨','🎂','🧁','🥧','🍮','🍭','🍯','🍡','🍼','🥛','🍵','🫖','🧃','🥤','🍺','🍻','🍸',
                           '🍹','🍾','🥃','🍶','🎈','🪅','🎆','🎇','🧨','🎐','🏮','🎎','🪆','🎫','🧧','🛷','🎿','🏂',
                           '🥌','🧣','🧤','🧥','🥾','👢','⛪','🏈','⚾','🥎','🏉','🎳','🏏','🏑','🏒','🏓','🏸','🥅',
                           '⛳','🎣','🤿','🥋','🤺','🚵','🛶','🛼','🪁','🥇','🥈','🥉','🏅','🎤','🎼','🎶','🎷','🎺',
                           '🎻','🥁','🪕','🪗','🎭','🩰','🎪','🎠','🎡','🎢','🃏','🎴','🀄','🎱','🪀','🧶','🧵','🪡',
                           '🎰','👓','🥽','👔','👕','👖','👗','👘','👙','👚','👛','👜','🎒','👟','👞','👠','👡','🩴',
                           '🧢','🎩','👒','🎓','💄','💍','💼','🧳','🏠','🏡','🏢','🏥','🏫','🗼','🗽','🗿','⛲','🛁',
                           '🚿','🪑','🚪','🪟','🧺','🧹','🧼','🧽','🪥','🔑','🔒','📦','📮','📫','🛒','💡','🔋','📱',
                           '💻','⌚','⏰','⌛','📸','📹','🎥','💿','📀','📡','📞','📣','📢','🔊','🔍','🔨','🪛','🔧',
                           '🪚','🧰','🧲','🪜','🔬','🧬','🧮','🩺','💉','💊','🩹','📖','📕','📗','📘','📙','📓','📒',
                           '📝','📎','📏','📐','📌','📍','🔖','🚂','🚄','🚆','🚇','🚊','🚌','🚐','🚑','🚒','🚓','🚕',
                           '🚙','🚚','🚜','🛵','🛴','🚁','🛫','🛬','🪂','🚢','🚤','🚡','🚠','🚦','🚧','⛽','✅','❌',
                           '❓','❗','⭕','➕','🆗','🆒','🆕','🆓','🔝','🔆','🚫','⛔','🚩','🏴','🔅'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  anc text; per_a jsonb := '{}';   -- stickers accrochés : nombre par élément
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select p_keep->>'bg' where jsonb_typeof(p_keep->'bg') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'mu' then
      -- Musique de la liste (YouTube) : identifiant de vidéo (11 caractères), seconde de départ, titre facultatif
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('v', 't', 'n')) then return null; end if;
      if coalesce(jsonb_typeof(v->'v'), '') <> 'string' or (v->>'v') !~ '^[A-Za-z0-9_-]{11}$' then return null; end if;
      if v ? 't' and (jsonb_typeof(v->'t') <> 'number' or (v->>'t') !~ '^[0-9]{1,5}$' or (v->>'t')::int > 43200) then return null; end if;
      t := null;
      if v ? 'n' then
        t := public.noel_clean_txt(v->'n', 60);
        if t is null then return null; end if;
      end if;
      o := o || jsonb_build_object('mu', jsonb_build_object('v', v->>'v', 't', coalesce((v->>'t')::int, 0)) || case when coalesce(t, '') <> '' then jsonb_build_object('n', t) else '{}'::jsonb end);
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k in ('cv', 'bg') then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'cp' then
      if s is distinct from 'b' then return null; end if;
      o := o || jsonb_build_object('cp', 'b');
    elsif k = 'cs' then
      if s is null or s not in ('f', 'm', 'h') then return null; end if;
      o := o || jsonb_build_object('cs', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl','a'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -180 and 180 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        -- Accroche (facultative) : couverture « cv », titre d'une section « s:<nom> », « so » (occasion), « sa » (les autres idées), carte « g<id> ».
        -- Au plus 4 sur la couverture, 2 par section, 2 par carte. Sans accroche : ancienne position sur toute la liste.
        if el ? 'a' then
          if jsonb_typeof(el->'a') <> 'string' then return null; end if;
          anc := el->>'a';
          if anc !~ '^(cv|so|sa|g[0-9]{1,12}|s:.{1,30})$' or (anc like 's:%' and public.noel_clean_txt(to_jsonb(substr(anc, 3)), 30) is distinct from substr(anc, 3)) then return null; end if;
          per_a := per_a || jsonb_build_object(anc, coalesce((per_a->>anc)::int, 0) + 1);
          if (per_a->>anc)::int > (case when anc = 'cv' then 4 else 2 end) then return null; end if;
          one := one || jsonb_build_object('a', anc);
        end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis) or (el->>'e') = any(plus)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 60 else 120 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

notify pgrst, 'reload schema';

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

-- Figer un sticker (7 décembre 2026, demande de Dorian).
-- À appliquer après 2027-01-13-noel-port, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (sinon « invalid » à l'enregistrement d'un style avec un sticker figé).
-- noel_style_clean : copie EXACTE de 2027-01-12-noel-photos-fond, plus la clé `lk` (0 ou 1) d'un sticker. Aucune donnée migrée. Décor seulement.

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  plus     text[] := array['😀','😃','😄','😁','😆','😅','🤣','😂','🙂','🙃','😉','😊','😇','🥰','😍','🤩','😘','😋',
                           '😜','🤪','😝','🤑','🤗','🤭','🤫','🤔','😏','🙄','😬','😌','😴','🥳','😎','🤓','🧐','😮',
                           '😳','🥺','😢','😭','😱','😤','😡','😈','💀','💩','🤡','👻','🎃','🥶','🥵','🤯','👶','🧒',
                           '👧','👦','👩','👨','👵','👴','🤶','👼','🤴','👰','🤵','🤰','🧝','🧛','🧞','🧟','👮','👷',
                           '💂','💃','🕺','🧘','🏃','🚶','🧗','🤸','🤹','🏊','🚣','🏇','👍','👎','👌','🤞','🤟','🤘',
                           '🤙','👋','👏','🙌','👐','🤲','🙏','🤝','✋','🤚','🖖','👆','👇','👈','👉','💅','🤳','👀',
                           '👂','👃','👄','👅','💋','🧠','🦷','🦴','🦵','🦶','🖤','🤍','🤎','💔','💕','💞','💓','💗',
                           '💘','💝','💟','💌','💯','💤','💦','💨','💬','💭','🔴','🟠','🟡','🟢','🔵','🟣','🟤','⚫',
                           '⚪','🟥','🟧','🟨','🟦','🟪','⬛','⬜','🔶','🔷','🔺','💠','🐮','🐄','🐖','🐑','🐐','🐓',
                           '🐔','🐣','🐤','🐥','🦆','🦃','🐇','🐭','🐁','🐹','🐸','🐕','🐩','🐈','🐎','🐾','🦮','🐵',
                           '🙈','🙉','🙊','🐒','🦍','🦧','🐯','🐅','🦁','🐆','🦓','🦒','🐘','🦏','🦛','🐪','🐫','🦙',
                           '🦘','🦥','🦦','🦨','🦡','🦔','🐺','🐗','🐊','🐍','🦎','🐧','🐦','🦅','🦚','🦩','🦤','🐝',
                           '🐛','🐌','🐞','🐜','🦗','🦂','🦟','🦐','🦞','🦭','🐋','🐟','🦪','🌷','🥀','🌺','🌼','💐',
                           '🌱','🪴','🌳','🌾','🌿','🍃','🍂','🌰','🎋','🪵','🌞','🌝','🌛','🌚','🌓','🌗','🌎','🌏',
                           '🌐','⛅','☔','🌂','🌀','🌁','💧','🌅','🌄','🌇','🌆','🌃','🌉','🗻','⛺','🍎','🍏','🍐',
                           '🍊','🍋','🍌','🍍','🥭','🍇','🍈','🍑','🥝','🍅','🥥','🥑','🍆','🥔','🥕','🌽','🥒','🥬',
                           '🥦','🧄','🧅','🥜','🫐','🍞','🥖','🥨','🥞','🧀','🍖','🍗','🥩','🥓','🌭','🥪','🌮','🌯',
                           '🥙','🍳','🥘','🍲','🥣','🥗','🍿','🧈','🧂','🍱','🍚','🍛','🍝','🍣','🍤','🥟','🫕','🍦',
                           '🍧','🍨','🎂','🧁','🥧','🍮','🍭','🍯','🍡','🍼','🥛','🍵','🫖','🧃','🥤','🍺','🍻','🍸',
                           '🍹','🍾','🥃','🍶','🎈','🪅','🎆','🎇','🧨','🎐','🏮','🎎','🪆','🎫','🧧','🛷','🎿','🏂',
                           '🥌','🧣','🧤','🧥','🥾','👢','⛪','🏈','⚾','🥎','🏉','🎳','🏏','🏑','🏒','🏓','🏸','🥅',
                           '⛳','🎣','🤿','🥋','🤺','🚵','🛶','🛼','🪁','🥇','🥈','🥉','🏅','🎤','🎼','🎶','🎷','🎺',
                           '🎻','🥁','🪕','🪗','🎭','🩰','🎪','🎠','🎡','🎢','🃏','🎴','🀄','🎱','🪀','🧶','🧵','🪡',
                           '🎰','👓','🥽','👔','👕','👖','👗','👘','👙','👚','👛','👜','🎒','👟','👞','👠','👡','🩴',
                           '🧢','🎩','👒','🎓','💄','💍','💼','🧳','🏠','🏡','🏢','🏥','🏫','🗼','🗽','🗿','⛲','🛁',
                           '🚿','🪑','🚪','🪟','🧺','🧹','🧼','🧽','🪥','🔑','🔒','📦','📮','📫','🛒','💡','🔋','📱',
                           '💻','⌚','⏰','⌛','📸','📹','🎥','💿','📀','📡','📞','📣','📢','🔊','🔍','🔨','🪛','🔧',
                           '🪚','🧰','🧲','🪜','🔬','🧬','🧮','🩺','💉','💊','🩹','📖','📕','📗','📘','📙','📓','📒',
                           '📝','📎','📏','📐','📌','📍','🔖','🚂','🚄','🚆','🚇','🚊','🚌','🚐','🚑','🚒','🚓','🚕',
                           '🚙','🚚','🚜','🛵','🛴','🚁','🛫','🛬','🪂','🚢','🚤','🚡','🚠','🚦','🚧','⛽','✅','❌',
                           '❓','❗','⭕','➕','🆗','🆒','🆕','🆓','🔝','🔆','🚫','⛔','🚩','🏴','🔅'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  anc text; per_a jsonb := '{}';   -- stickers accrochés : nombre par élément
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select p_keep->>'bg' where jsonb_typeof(p_keep->'bg') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'mu' then
      -- Musique de la liste (YouTube) : identifiant de vidéo (11 caractères), seconde de départ, titre facultatif
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('v', 't', 'n')) then return null; end if;
      if coalesce(jsonb_typeof(v->'v'), '') <> 'string' or (v->>'v') !~ '^[A-Za-z0-9_-]{11}$' then return null; end if;
      if v ? 't' and (jsonb_typeof(v->'t') <> 'number' or (v->>'t') !~ '^[0-9]{1,5}$' or (v->>'t')::int > 43200) then return null; end if;
      t := null;
      if v ? 'n' then
        t := public.noel_clean_txt(v->'n', 60);
        if t is null then return null; end if;
      end if;
      o := o || jsonb_build_object('mu', jsonb_build_object('v', v->>'v', 't', coalesce((v->>'t')::int, 0)) || case when coalesce(t, '') <> '' then jsonb_build_object('n', t) else '{}'::jsonb end);
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k in ('cv', 'bg') then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'cp' then
      if s is distinct from 'b' then return null; end if;
      o := o || jsonb_build_object('cp', 'b');
    elsif k = 'cs' then
      if s is null or s not in ('f', 'm', 'h') then return null; end if;
      o := o || jsonb_build_object('cs', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl','a','lk'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -180 and 180 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        -- Figé dans l'éditeur : 0 ou 1
        if el ? 'lk' then
          if jsonb_typeof(el->'lk') <> 'number' or (el->>'lk')::numeric not in (0, 1) then return null; end if;
          if (el->>'lk')::numeric = 1 then one := one || '{"lk":1}'; end if;
        end if;
        -- Accroche (facultative) : couverture « cv », titre d'une section « s:<nom> », « so » (occasion), « sa » (les autres idées), carte « g<id> ».
        -- Au plus 4 sur la couverture, 2 par section, 2 par carte. Sans accroche : ancienne position sur toute la liste.
        if el ? 'a' then
          if jsonb_typeof(el->'a') <> 'string' then return null; end if;
          anc := el->>'a';
          if anc !~ '^(cv|so|sa|g[0-9]{1,12}|s:.{1,30})$' or (anc like 's:%' and public.noel_clean_txt(to_jsonb(substr(anc, 3)), 30) is distinct from substr(anc, 3)) then return null; end if;
          per_a := per_a || jsonb_build_object(anc, coalesce((per_a->>anc)::int, 0) + 1);
          if (per_a->>anc)::int > (case when anc = 'cv' then 4 else 2 end) then return null; end if;
          one := one || jsonb_build_object('a', anc);
        end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis) or (el->>'e') = any(plus)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 60 else 120 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;

notify pgrst, 'reload schema';

-- ===== 2027-01-15-noel-messages =====
-- Messages aux bêta-testeurs (7 décembre 2026, demande de Dorian) : l'administrateur écrit un message libre dans le sanctuaire du créateur,
-- les bêta-testeurs le voient dans une fenêtre à l'ouverture du site.
-- 1. Table noel_messages (fermée : RLS, aucune policy, revoke ; jamais effacée : retirer = removed_at). Pas une donnée de liste : pas de journal.
--    Texte de 1 à 500 caractères, retours à la ligne permis.
-- 2. noel_message_send(p_token, p_body) et noel_message_remove(p_token, p_id) : administrateur seulement.
-- 3. noel_messages(p_token) : les messages non retirés, du plus ancien au plus récent (20 derniers), pour un bêta-testeur ; liste vide pour les autres.
--    L'administrateur reçoit en plus les prénoms des bêta-testeurs (`testers`).
-- « Déjà lu » est retenu sur l'appareil (la page), pas dans la base.
-- Mise en ligne : migration AVANT la page.

create table public.noel_messages (
  id bigserial primary key,
  author_id bigint not null references public.noel_members(id),
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now(),
  removed_at timestamptz
);
alter table public.noel_messages enable row level security;
revoke all on public.noel_messages from public, anon, authenticated;
revoke all on sequence public.noel_messages_id_seq from public, anon, authenticated;
create trigger noel_keep_row before delete on public.noel_messages for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_messages for each statement execute function public.noel_no_delete();

create or replace function public.noel_message_send(p_token text, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); t text; v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  t := btrim(replace(coalesce(p_body, ''), chr(13), ''), E' \n\t');
  -- aucun caractère de contrôle, sauf le retour à la ligne
  if t = '' or char_length(t) > 500 or replace(t, chr(10), '') ~ '[[:cntrl:]]' then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_messages(author_id, body) values (me.id, t) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.noel_message_remove(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_messages set removed_at = coalesce(removed_at, now()) where id = p_id;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_messages(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_admin boolean; r jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_admin := public.noel_is_admin(p_token);
  r := jsonb_build_object('list', case when me.beta or v_admin then coalesce((
    select jsonb_agg(jsonb_build_object('id', z.id, 'body', z.body, 'at', z.created_at, 'by', z.name) order by z.id) from (
      select m.id, m.body, m.created_at, a.name from public.noel_messages m
        join public.noel_members a on a.id = m.author_id
       where m.removed_at is null order by m.id desc limit 20) z), '[]'::jsonb) else '[]'::jsonb end);
  if v_admin then
    r := r || jsonb_build_object('testers', coalesce((select jsonb_agg(m.name order by m.name) from public.noel_members m
      where m.beta and m.removed_at is null and m.id <> me.id), '[]'::jsonb));
  end if;
  return r;
end $$;

revoke all on function public.noel_message_send(text, text), public.noel_message_remove(text, bigint), public.noel_messages(text) from public;
grant execute on function public.noel_message_send(text, text), public.noel_message_remove(text, bigint), public.noel_messages(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-16-noel-privee (pas encore appliquée) =====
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

-- ===== Migration 2027-01-17-noel-listes (pas encore appliquée) =====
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

-- ===== Migration 2027-01-18-noel-emballe (pas encore appliquée) =====
-- « Emballé » dans « J'offre » (8 décembre 2026, demande de Dorian : « ajoute une partie emballé »).
-- À appliquer après 2027-01-03-noel-etats, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Migration AVANT la page.
-- Aucune migration de données.
-- - Quatrième état choisi à la main, après « Livré » : noel_tracks.state = 'wrapped'. Comme « Commandé » et « Livré », il coche « C'est acheté ».
-- - Règle 1 : comme le reste de noel_tracks, seulement pour celui qui offre (noel_tracks) ; rien pour le propriétaire.
-- noel_offer_state : copie de 2027-01-03-noel-etats avec 'wrapped' en plus.

alter table public.noel_tracks drop constraint if exists noel_tracks_state_check;
alter table public.noel_tracks add constraint noel_tracks_state_check check (state in ('todo', 'ordered', 'delivered', 'wrapped'));

create or replace function public.noel_offer_state(p_token text, p_gift bigint, p_state text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_state is null or p_state not in ('todo', 'ordered', 'delivered', 'wrapped') then return jsonb_build_object('error', 'invalid'); end if;
  if not public.noel_i_offer(me.id, p_gift) then return jsonb_build_object('error', 'denied'); end if;
  perform public.noel_mark_bought(me.id, p_gift, p_state <> 'todo');
  insert into public.noel_tracks(gift_id, member_id, state, state_at) values (p_gift, me.id, p_state, now())
  on conflict (gift_id, member_id) do update set state = excluded.state, state_at = excluded.state_at;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_offer_state(text,bigint,text) from public, anon, authenticated;
grant execute on function public.noel_offer_state(text,bigint,text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-19-noel-theme (pas encore appliquée) =====
-- Fond Auto / Clair / Sombre gardé sur le COMPTE (8 décembre 2026, demande de Dorian : « quand ils mettent sombre ou clair, ça le retire
-- tout seul des fois quand ils relancent »). Le choix n'était que sur l'appareil (localStorage « theme ») : sur iPhone, Safari et l'icône
-- de l'écran d'accueil ont chacun leur mémoire, et Safari l'efface après quelques jours sans visite. Comme le mode simple : sur le compte,
-- avec une copie sur l'appareil pour s'appliquer dès l'ouverture.
-- À appliquer après 2027-01-18-noel-emballe, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
-- 1. noel_members.theme : 'auto', 'light', 'dark', ou null (jamais choisi : la page garde celui de l'appareil et l'envoie).
-- 2. noel_theme_save(p_token, p_theme) : sur son propre compte seulement. Réglage d'apparence : pas de journal (comme `simple`).
-- 3. noel_faces : copie exacte de 2026-12-28-noel-createur, plus `theme`.

alter table public.noel_members add column theme text constraint noel_members_theme check (theme in ('auto', 'light', 'dark'));

create or replace function public.noel_theme_save(p_token text, p_theme text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_theme is null or p_theme not in ('auto', 'light', 'dark') then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set theme = p_theme where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple, 'beta', me.beta, 'theme', me.theme,
    'feats', coalesce((select jsonb_agg(f.key order by f.key) from public.noel_features f where f.released_at is not null), '[]'::jsonb),
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'auras', coalesce((select jsonb_object_agg(m.id::text, m.aura) from public.noel_members m
      where m.is_admin and m.aura is not null and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb),
    'creators', coalesce((select jsonb_object_agg(m.id::text, m.name) from public.noel_members m
      where m.is_admin and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb));
end $$;

revoke all on function public.noel_theme_save(text,text) from public, anon, authenticated;
grant execute on function public.noel_theme_save(text,text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-20-noel-usage (pas encore appliquée) =====
-- Usage du site (8 décembre 2026, demande de Dorian : « récupérer le maximum d'informations » sur la façon dont la famille se sert du site).
-- Choix de Dorian : par PRÉNOM ; une liste ouverte est notée par son TYPE seulement (ma liste, liste gérée, liste d'un autre), jamais par
-- QUI est regardé ; gardé 1 an ; lu dans un onglet « Usage » de la Salle des machines (#createur/usage).
-- À appliquer après 2027-01-19-noel-theme, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
--
-- Règle 1 (surprise) : l'administrateur, qui lit ces données, voit les « Pris par X » sur toutes les listes sauf la sienne. Compter les
-- prises de quelqu'un (même un simple total) lui permettrait de deviner par soustraction ce qui est pris sur SA liste. Donc rien de ce
-- qui touche à offrir n'est jamais gardé, ni en clair ni en compteur : prise, participation, offre multi, « Je ne l'offre plus »,
-- acheteur, « C'est acheté », prix et port payés, états, suivi, merci. La page ne l'envoie pas ; la base refuse aussi ces noms (NOEL_USAGE_DENY).
-- Aucun identifiant de cadeau ni de liste n'est gardé (les noms d'écran sont nettoyés par la page ; la base refuse les chiffres).
--
-- 1. Table fermée noel_usage (une ligne par événement, non journalisée : pas une donnée de liste ; effacée après 1 an).
--    kind : visit (début de visite, avec l'appareil dans info), screen (écran ouvert, n = secondes passées dessus, visible seulement),
--           tap (bouton touché), act (fonction appelée, n = 1 réussie / 0 refusée), feat (nouveauté en test affichée).
-- 2. noel_usage_send(p_token, p_sess, p_events) : par lots de 100 au plus, 1 500 événements par heure et par compte.
-- 3. noel_usage_stats(p_token, p_days) : administrateur seul. Heures et jours (heure de Paris), appareils, écrans, boutons, fonctions,
--    nouveautés en test, durée des visites, et le détail par personne.

create table public.noel_usage (
  id bigserial primary key,
  member_id bigint not null references public.noel_members(id),
  sess text not null,
  at timestamptz not null default now(),
  kind text not null constraint noel_usage_kind check (kind in ('visit', 'screen', 'tap', 'act', 'feat')),
  name text constraint noel_usage_name check (name ~ '^[a-z][a-z0-9:_/.-]{0,59}$' and name !~ '[0-9]{2,}'),
  n integer constraint noel_usage_n check (n between 0 and 86400),
  info jsonb
);
create index noel_usage_at on public.noel_usage(at);
create index noel_usage_member on public.noel_usage(member_id, at);
alter table public.noel_usage enable row level security;
revoke all on public.noel_usage from public, anon, authenticated;
revoke all on sequence public.noel_usage_id_seq from public, anon, authenticated;

-- Noms refusés (règle 1) : tout ce qui touche à offrir. En double avec USG_DENY de la page.
create or replace function public.noel_usage_deny(p_name text)
returns boolean language sql immutable set search_path = public as $$
  select coalesce(p_name, '') ~ '(take|release|share|settle|paid|buyer|bought|ostate|offer|track|trk|thx|thank|multi|part|undo|port|claim|merci|recu|received)'
$$;

create or replace function public.noel_usage_send(p_token text, p_sess text, p_events jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); e jsonb; v_kind text; v_name text; v_n integer; v_at timestamptz;
        v_info jsonb; v_kept integer := 0; v_ms double precision;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_sess is null or p_sess !~ '^[a-z0-9]{6,16}$' or p_events is null or jsonb_typeof(p_events) <> 'array'
     or jsonb_array_length(p_events) > 100 then return jsonb_build_object('error', 'invalid'); end if;
  if (select count(*) from public.noel_usage u where u.member_id = me.id and u.at > now() - interval '1 hour')
     + jsonb_array_length(p_events) > 1500 then return jsonb_build_object('error', 'throttled'); end if;
  for e in select x from jsonb_array_elements(p_events) x loop
    continue when jsonb_typeof(e) <> 'object';
    v_kind := e->>'k';
    continue when v_kind is null or v_kind not in ('visit', 'screen', 'tap', 'act', 'feat');
    v_name := lower(left(e->>'v', 60));
    continue when v_kind <> 'visit' and (v_name is null or v_name !~ '^[a-z][a-z0-9:_/.-]{0,59}$' or v_name ~ '[0-9]{2,}');
    continue when v_kind in ('tap', 'act') and public.noel_usage_deny(v_name);
    if v_kind = 'visit' then v_name := null; end if;
    v_n := case when jsonb_typeof(e->'n') = 'number' then least(greatest(round((e->>'n')::numeric), 0), 86400)::integer end;
    -- Heure de l'appareil (ms) : gardée si elle est plausible, sinon celle du serveur
    v_ms := case when jsonb_typeof(e->'t') = 'number' then (e->>'t')::double precision end;
    v_at := case when v_ms is null then now() else to_timestamp(v_ms / 1000) end;
    if v_at > now() + interval '5 minutes' or v_at < now() - interval '2 days' then v_at := now(); end if;
    v_info := null;
    if v_kind = 'visit' and jsonb_typeof(e->'i') = 'object' then
      -- Appareil : seulement ces clés, des mots courts, des nombres ou des oui / non
      select jsonb_object_agg(key, value) into v_info from jsonb_each(e->'i')
       where key in ('f', 'os', 'br', 'app', 'w', 'h', 'dark', 'simple', 'beta', 'notif', 'touch', 'big', 'as', 'lang')
         and ((jsonb_typeof(value) = 'string' and value #>> '{}' ~ '^[a-z0-9-]{0,12}$')
           or (jsonb_typeof(value) = 'boolean')
           or (jsonb_typeof(value) = 'number' and (value #>> '{}')::numeric between 0 and 10000));
    end if;
    insert into public.noel_usage(member_id, sess, at, kind, name, n, info) values (me.id, p_sess, v_at, v_kind, v_name, v_n, v_info);
    v_kept := v_kept + 1;
  end loop;
  -- Conservation : 1 an (choix de Dorian), effacé de temps en temps (pas une donnée de liste)
  if random() < 0.02 then delete from public.noel_usage where at < now() - interval '1 year'; end if;
  return jsonb_build_object('ok', true, 'kept', v_kept);
end $$;

-- Lecture : administrateur seul. Rien sur les cadeaux (la table n'en contient pas).
create or replace function public.noel_usage_stats(p_token text, p_days integer default 30)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
        v_from timestamptz := now() - make_interval(days => least(greatest(coalesce(p_days, 30), 1), 366));
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  return (with u as (
      select u.*, (u.at at time zone 'Europe/Paris') as loc from public.noel_usage u
      join public.noel_members m on m.id = u.member_id and m.removed_at is null
      where u.at >= v_from),
    v as (select distinct on (sess) member_id, sess, at, info from u where kind = 'visit' order by sess, at),
    d as (select sess, member_id, sum(n) as sec, min(at) as at0, max(at) as at1 from u where kind = 'screen' group by sess, member_id)
  select jsonb_build_object(
    'from', v_from, 'now', now(), 'days', least(greatest(coalesce(p_days, 30), 1), 366),
    'first', (select min(at) from public.noel_usage),
    'events', (select count(*) from u),
    'visits', (select count(distinct sess) from u),
    'people_n', (select count(distinct member_id) from u),
    'sec', (select coalesce(sum(sec), 0) from d),
    -- Visites commencées, par heure et par jour de la semaine (1 = lundi), heure de Paris
    'hours', (select jsonb_agg(coalesce((select count(*) from v where extract(hour from v.at at time zone 'Europe/Paris') = h), 0) order by h)
              from generate_series(0, 23) h),
    'dows', (select jsonb_agg(coalesce((select count(*) from v where extract(isodow from v.at at time zone 'Europe/Paris') = w), 0) order by w)
             from generate_series(1, 7) w),
    'daily', coalesce((select jsonb_agg(jsonb_build_object('d', x.d, 'visits', x.c, 'people', x.p) order by x.d)
              from (select (at at time zone 'Europe/Paris')::date as d, count(distinct sess) as c, count(distinct member_id) as p from u group by 1) x), '[]'::jsonb),
    'devices', jsonb_build_object(
      'f', coalesce((select jsonb_object_agg(k, c) from (select coalesce(info->>'f', '?') k, count(*) c from v group by 1) x), '{}'::jsonb),
      'os', coalesce((select jsonb_object_agg(k, c) from (select coalesce(info->>'os', '?') k, count(*) c from v group by 1) x), '{}'::jsonb),
      'br', coalesce((select jsonb_object_agg(k, c) from (select coalesce(info->>'br', '?') k, count(*) c from v group by 1) x), '{}'::jsonb),
      'app', coalesce((select jsonb_object_agg(k, c) from (select case when (info->>'app')::boolean then 'icone' else 'navigateur' end k, count(*) c from v group by 1) x), '{}'::jsonb),
      'dark', coalesce((select jsonb_object_agg(k, c) from (select case when (info->>'dark')::boolean then 'sombre' else 'clair' end k, count(*) c from v group by 1) x), '{}'::jsonb),
      'notif', coalesce((select jsonb_object_agg(k, c) from (select coalesce(info->>'notif', '?') k, count(*) c from v group by 1) x), '{}'::jsonb)),
    'screens', coalesce((select jsonb_agg(jsonb_build_object('v', name, 'n', c, 'p', p, 'sec', s) order by c desc)
              from (select name, count(*) c, count(distinct member_id) p, coalesce(sum(n), 0) s from u where kind = 'screen' group by name) x), '[]'::jsonb),
    'taps', coalesce((select jsonb_agg(jsonb_build_object('v', name, 'n', c, 'p', p) order by c desc)
              from (select name, count(*) c, count(distinct member_id) p from u where kind = 'tap' group by name) x), '[]'::jsonb),
    'acts', coalesce((select jsonb_agg(jsonb_build_object('v', name, 'n', c, 'p', p, 'err', e) order by c desc)
              from (select name, count(*) c, count(distinct member_id) p, count(*) filter (where n = 0) e from u where kind = 'act' group by name) x), '[]'::jsonb),
    'feats', coalesce((select jsonb_agg(jsonb_build_object('v', name, 'p', p, 'who', w) order by p desc)
              from (select u.name, count(distinct u.member_id) p, jsonb_agg(distinct m.name) w from u join public.noel_members m on m.id = u.member_id
                    where u.kind = 'feat' group by u.name) x), '[]'::jsonb),
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'me', m.id = me.id,
        'visits', (select count(distinct sess) from u where u.member_id = m.id),
        'days', (select count(distinct (at at time zone 'Europe/Paris')::date) from u where u.member_id = m.id),
        'last', (select max(at) from u where u.member_id = m.id),
        'sec', (select coalesce(sum(sec), 0) from d where d.member_id = m.id),
        'hours', (select jsonb_agg(coalesce((select count(*) from v where v.member_id = m.id and extract(hour from v.at at time zone 'Europe/Paris') = h), 0) order by h)
                  from generate_series(0, 23) h),
        'devices', coalesce((select jsonb_agg(jsonb_build_object('f', f, 'os', os, 'br', br, 'app', app, 'n', c) order by c desc)
                  from (select info->>'f' f, info->>'os' os, info->>'br' br, coalesce((info->>'app')::boolean, false) app, count(*) c
                        from v where v.member_id = m.id group by 1, 2, 3, 4) x), '[]'::jsonb),
        'simple', (select bool_or((info->>'simple')::boolean) from v where v.member_id = m.id),
        'screens', coalesce((select jsonb_agg(jsonb_build_object('v', name, 'n', c, 'sec', s) order by c desc)
                  from (select name, count(*) c, coalesce(sum(n), 0) s from u where u.member_id = m.id and kind = 'screen' group by name) x), '[]'::jsonb),
        'taps', coalesce((select jsonb_agg(jsonb_build_object('v', name, 'n', c) order by c desc)
                  from (select name, count(*) c from u where u.member_id = m.id and kind = 'tap' group by name) x), '[]'::jsonb),
        'acts', coalesce((select jsonb_agg(jsonb_build_object('v', name, 'n', c) order by c desc)
                  from (select name, count(*) c from u where u.member_id = m.id and kind = 'act' group by name) x), '[]'::jsonb),
        'feats', coalesce((select jsonb_agg(distinct name) from u where u.member_id = m.id and kind = 'feat'), '[]'::jsonb))
      order by (select max(at) from u where u.member_id = m.id) desc nulls last)
      from public.noel_members m where m.removed_at is null and exists (select 1 from u where u.member_id = m.id)), '[]'::jsonb)));
end $$;

revoke all on function public.noel_usage_deny(text), public.noel_usage_send(text,text,jsonb), public.noel_usage_stats(text,integer) from public, anon, authenticated;
grant execute on function public.noel_usage_send(text,text,jsonb), public.noel_usage_stats(text,integer) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-21-noel-brouillon (appliquée sur le dev et en production le 8 décembre 2026) =====
-- Brouillon de la liste privée (8 décembre 2026, demande de Dorian) : en haut de la liste privée, une zone de texte libre pour noter des idées
-- en vrac, sans formulaire. Enregistrée toute seule pendant la frappe.
-- À appliquer après 2027-01-20-noel-usage, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. Table noel_private_notes : une ligne par liste (owner_id), fermée (RLS, aucune policy, revoke), journalisée, jamais effacée
--    (un texte vide reste une ligne). 5 000 caractères au plus.
-- 2. Accès : comme les idées privées (noel_private_ok) : la personne, ou qui gère sa liste. PAS l'administrateur.
-- 3. noel_private_note(token, member) : {text, at}. noel_private_note_save(token, member, text) : enregistre (même texte : rien ne change,
--    rien n'est journalisé). 600 enregistrements par heure et par liste (la page envoie au plus un toutes les 1,2 s pendant la frappe).
-- Aucune donnée de réservation (règle 1).

create table public.noel_private_notes (
  owner_id bigint primary key references public.noel_members(id),
  body text not null default '' check (char_length(body) <= 5000),
  updated_at timestamptz not null default now(),
  hour_at timestamptz not null default now(),
  saves int not null default 0
);
alter table public.noel_private_notes enable row level security;
revoke all on public.noel_private_notes from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_private_notes for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_private_notes for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_private_notes for each statement execute function public.noel_no_delete();

create or replace function public.noel_private_note(p_token text, p_member bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner bigint; n public.noel_private_notes;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_owner := coalesce(p_member, me.id);
  if not public.noel_private_ok(me.id, v_owner) then return jsonb_build_object('error', 'denied'); end if;
  select * into n from public.noel_private_notes where owner_id = v_owner;
  return jsonb_build_object('ok', true, 'text', coalesce(n.body, ''), 'at', n.updated_at);
end $$;

create or replace function public.noel_private_note_save(p_token text, p_member bigint, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner bigint; n public.noel_private_notes; v_text text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_owner := coalesce(p_member, me.id);
  if not public.noel_private_ok(me.id, v_owner) then return jsonb_build_object('error', 'denied'); end if;
  v_text := coalesce(p_text, '');
  if char_length(v_text) > 5000 then return jsonb_build_object('error', 'invalid'); end if;
  select * into n from public.noel_private_notes where owner_id = v_owner for update;
  if n.owner_id is null then
    insert into public.noel_private_notes(owner_id, body, saves) values (v_owner, v_text, 1) returning * into n;
    return jsonb_build_object('ok', true, 'at', n.updated_at);
  end if;
  if n.body = v_text then return jsonb_build_object('ok', true, 'at', n.updated_at); end if;
  if n.hour_at > now() - interval '1 hour' and n.saves >= 600 then return jsonb_build_object('error', 'throttled'); end if;
  update public.noel_private_notes set body = v_text, updated_at = now(),
    hour_at = case when hour_at > now() - interval '1 hour' then hour_at else now() end,
    saves = case when hour_at > now() - interval '1 hour' then saves + 1 else 1 end
   where owner_id = v_owner returning * into n;
  return jsonb_build_object('ok', true, 'at', n.updated_at);
end $$;

revoke all on function public.noel_private_note(text, bigint), public.noel_private_note_save(text, bigint, text) from public;
grant execute on function public.noel_private_note(text, bigint), public.noel_private_note_save(text, bigint, text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-22-noel-colis (appliquée sur le dev le 8 décembre 2026) =====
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

-- ===== Migration 2027-01-23-noel-prix (appliquée sur le dev le 8 décembre 2026) =====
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

-- ===== Migration 2027-01-24-noel-colis-fusion (appliquée sur le dev le 8 décembre 2026) =====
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

-- ===== Migration 2027-01-26-noel-personne (pas encore appliquée) =====
-- Profil d'une personne (13 décembre 2026, demande de Dorian : « un profil sur chaque personne, qu'on puisse personnaliser, et voir tous les
-- cadeaux que la personne a pris, sauf sur la liste bien sûr »).
-- À appliquer après 2027-01-24-noel-colis-fusion, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. Table noel_person : une ligne par personne (member_id), fermée (RLS, aucune policy, revoke), journalisée, jamais effacée.
--    bio = petit mot (160 car.), show_offers = « montrer ce que j'offre » (vrai par défaut ; une personne sans ligne = vrai).
-- 2. noel_person_offers(token, member) : le profil. Qui peut l'ouvrir : soi, un administrateur, qui gère la personne, ou quelqu'un d'un groupe commun.
--    « Ce qu'il offre » (prises seules, offres multi encore ouvertes, participations ; cadeaux ni retirés ni déjà reçus) :
--      * JAMAIS un cadeau de la liste de celui qui regarde (règle 1), et aucun nombre, aucun total qui permettrait de le deviner par soustraction ;
--      * seulement les listes que celui qui regarde peut ouvrir (noel_sees) ;
--      * rien si la personne a coupé « Montrer ce que j'offre » (sauf à elle-même et à qui gère sa liste) : la page dit seulement « n'a pas voulu... ».
--    Pas de montant, pas de date : le nom du cadeau, sa photo, son prix indicatif, de qui est la liste.
-- 3. noel_person_save(token, member, bio, show) : moi, ou un profil enfant que je gère. Texte vide = pas de petit mot.
-- Le nom commence par « noel_person_offers » : noel_usage_deny (« offer ») le refuse dans l'usage du site, comme toute lecture de ce qui est offert.

create table public.noel_person (
  member_id bigint primary key references public.noel_members(id),
  bio text not null default '' check (char_length(bio) <= 160),
  show_offers boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.noel_person enable row level security;
revoke all on public.noel_person from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_person for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_person for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_person for each statement execute function public.noel_no_delete();

-- Qui peut ouvrir le profil de p_other : soi, l'administrateur, qui gère la personne, un groupe commun
create or replace function public.noel_knows(p_me bigint, p_other bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.noel_members o where o.id = p_other and o.removed_at is null)
     and (p_me = p_other
          or exists (select 1 from public.noel_members m where m.id = p_me and m.is_admin)
          or public.noel_manages(p_me, p_other)
          or exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                      where a.member_id = p_me and b.member_id = p_other))
$$;
revoke all on function public.noel_knows(bigint, bigint) from public, anon, authenticated;

create or replace function public.noel_person_offers(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); p public.noel_members; q public.noel_person;
        v_edit boolean; v_show boolean; v_lists jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not public.noel_knows(me.id, p_member) then return jsonb_build_object('error', 'denied'); end if;
  select * into p from public.noel_members where id = p_member;
  select * into q from public.noel_person where member_id = p_member;
  v_edit := me.id = p.id or public.noel_manages(me.id, p.id);
  v_show := coalesce(q.show_offers, true);
  if v_show or v_edit then
    select coalesce(jsonb_agg(jsonb_build_object('id', x.owner_id, 'name', x.owner_name, 'gifts', x.gifts) order by x.owner_name), '[]'::jsonb) into v_lists
      from (select o.id as owner_id, o.name as owner_name,
                   jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'image', g.image_url,
                                                'part', not (c.gift_id is not null or mc.gift_id is not null)) order by g.id) as gifts
              from public.noel_gifts g
              join public.noel_members o on o.id = g.owner_id and o.removed_at is null
              left join public.noel_claims c on c.gift_id = g.id and c.member_id = p.id
              left join public.noel_multi_claims mc on mc.gift_id = g.id and mc.member_id = p.id and public.noel_multi_open(mc.claimed_at)
              left join public.noel_shares s on s.gift_id = g.id and s.member_id = p.id
             where g.removed_at is null
               and (c.gift_id is not null or mc.gift_id is not null or s.gift_id is not null)
               and g.owner_id <> me.id                      -- règle 1 : jamais ma propre liste
               and g.owner_id <> p.id
               and public.noel_sees(me.id, g.owner_id)      -- seulement des listes que je peux ouvrir
               and public.noel_received(g.id) is null
             group by o.id, o.name) x;
  end if;
  return jsonb_build_object('ok', true,
    'member', jsonb_build_object('id', p.id, 'name', p.name, 'hasList', p.has_list),
    'bio', coalesce(q.bio, ''),
    'canEdit', v_edit,
    'show', v_show,
    'canList', p.has_list and p.id <> me.id and public.noel_sees(me.id, p.id),
    'hidden', not v_show and not v_edit,
    'offers', v_lists);
end $$;

create or replace function public.noel_person_save(p_token text, p_member bigint, p_bio text, p_show boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint; v_bio text := btrim(coalesce(p_bio, ''));
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if not (v_id = me.id or public.noel_manages(me.id, v_id)) then return jsonb_build_object('error', 'denied'); end if;
  if char_length(v_bio) > 160 then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_person as t (member_id, bio, show_offers) values (v_id, v_bio, coalesce(p_show, true))
  on conflict (member_id) do update set bio = excluded.bio, show_offers = excluded.show_offers, updated_at = now()
   where t.bio is distinct from excluded.bio or t.show_offers is distinct from excluded.show_offers;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_person_offers(text, bigint), public.noel_person_save(text, bigint, text, boolean) from public;
grant execute on function public.noel_person_offers(text, bigint), public.noel_person_save(text, bigint, text, boolean) to anon, authenticated;
-- ===== Migration 2027-01-27-noel-invites (pas encore appliquée) =====
-- Inviter quelqu'un hors de la famille (10 décembre 2026, demande de Dorian ; refait le 13 décembre : « je ne veux pas avoir à envoyer le lien »).
-- La personne (ou qui gère sa liste) demande : un prénom. L'administrateur VALIDE seulement (« Accepter » / « Refuser »). Une fois validée,
-- c'est la personne qui obtient le lien (usage unique, 7 jours) et l'envoie elle-même, avec l'adresse du site (choix de Dorian : il leur fait confiance).
-- Limite assumée : celui qui a le lien peut s'en servir pour entrer dans le compte invité et voir « Pris par X » sur sa propre liste (règle 1).
-- Un invité est un compte ordinaire mais limité : guest, aucune liste (has_list faux), ne voit que la liste cochée (sees_all faux,
-- noel_member_sees), réunie avec lui dans un groupe « Invités · prénom » (noel_groups.guest_of). noel_sees et les réservations ne changent pas.
-- Un invité n'est jamais « nouveau » (noel_is_new) : écrire son prénom ne permet pas de prendre son compte, seul le lien le peut.
-- Retirer un invité accepté : « Gérer la famille » (suppression de compte ordinaire).
-- À appliquer en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord. Migration AVANT la page.

alter table public.noel_members add column guest boolean not null default false;
alter table public.noel_members add column invite_until timestamptz;
alter table public.noel_groups add column guest_of bigint references public.noel_members(id);

create table public.noel_guest_requests (
  id bigint generated always as identity primary key,
  owner_id bigint not null references public.noel_members(id),
  asked_by bigint not null references public.noel_members(id),
  name text not null check (char_length(name) between 1 and 30),
  guest_id bigint references public.noel_members(id),
  created_at timestamptz not null default now(),
  notified_at timestamptz,
  refused_at timestamptz
);
alter table public.noel_guest_requests enable row level security;
revoke all on public.noel_guest_requests from public, anon, authenticated;

-- État d'une demande : asked (à valider), approved (validée, lien pas encore pris), sent (lien pris), expired (7 jours passés), joined (code choisi), refused, removed
create or replace function public.noel_guest_state(r public.noel_guest_requests)
returns text language sql stable security definer set search_path = public as $$
  select case
    when r.refused_at is not null then 'refused'
    when r.guest_id is null then 'asked'
    else (select case when m.removed_at is not null then 'removed'
                      when m.pin_hash is not null or m.reset_until is not null then 'joined'
                      when m.invite_until is null then 'approved'
                      when m.invite_until > now() then 'sent' else 'expired' end
            from public.noel_members m where m.id = r.guest_id) end
$$;

-- Demander à inviter quelqu'un sur MA liste, ou sur celle d'un enfant que je gère
create or replace function public.noel_guest_ask(p_token text, p_owner bigint, p_name text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_name text := trim(coalesce(p_name, ''));
        v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if me.guest or not ((p_owner = me.id and me.has_list) or public.noel_manages(me.id, p_owner)) then
    return jsonb_build_object('error', 'denied');
  end if;
  if char_length(v_name) not between 1 and 30 or char_length(public.noel_login_key(v_name)) < 1
     then
    return jsonb_build_object('error', 'invalid');
  end if;
  -- Même prénom déjà en attente sur cette liste : on garde la demande
  select r.id into v_id from public.noel_guest_requests r
   where r.owner_id = p_owner and public.noel_login_key(r.name) = public.noel_login_key(v_name)
     and public.noel_guest_state(r) = 'asked';
  if v_id is not null then
    return jsonb_build_object('ok', true, 'id', v_id);
  end if;
  if (select count(*) from public.noel_guest_requests r where r.asked_by = me.id and r.created_at > now() - interval '1 day') >= 10
     or (select count(*) from public.noel_guest_requests r where r.owner_id = p_owner
           and public.noel_guest_state(r) in ('asked', 'approved', 'sent', 'joined')) >= 20 then
    return jsonb_build_object('error', 'throttled');
  end if;
  insert into public.noel_guest_requests(owner_id, asked_by, name) values (p_owner, me.id, v_name) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

-- Les invitations d'une liste, pour la personne et qui la gère : numéro de demande, prénom et état (le lien s'obtient par noel_guest_link)
create or replace function public.noel_guests(p_token text, p_owner bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not (p_owner = me.id or public.noel_manages(me.id, p_owner)) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('list', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'state', public.noel_guest_state(r)) order by r.id desc)
    from public.noel_guest_requests r where r.owner_id = p_owner and public.noel_guest_state(r) <> 'removed'), '[]'::jsonb));
end $$;

-- Administrateur : toutes les demandes encore utiles
create or replace function public.noel_guest_requests_all(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('list', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name,
        'owner', o.name, 'ownerId', o.id, 'by', a.name, 'guestId', r.guest_id, 'state', public.noel_guest_state(r)) order by r.id desc)
      from public.noel_guest_requests r
      join public.noel_members o on o.id = r.owner_id
      join public.noel_members a on a.id = r.asked_by
     where o.removed_at is null and public.noel_guest_state(r) in ('asked', 'approved', 'sent', 'expired', 'joined')), '[]'::jsonb));
end $$;

-- Administrateur : valide une demande. Crée le compte invité (sans lien : c'est la personne qui le prendra, noel_guest_link).
create or replace function public.noel_guest_accept(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r public.noel_guest_requests; o public.noel_members; v_guest bigint; v_group bigint; v_base text; v_login text; v_gname text; i int := 1;
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  select * into r from public.noel_guest_requests where id = p_id for update;
  if r.id is null or public.noel_guest_state(r) <> 'asked' then return jsonb_build_object('error', 'denied'); end if;
  select * into o from public.noel_members where id = r.owner_id and removed_at is null and has_list;
  if o.id is null then return jsonb_build_object('error', 'denied'); end if;
  -- Identifiant libre : « sophie », sinon « sophie2 »…
  v_base := left(public.noel_login_key(r.name), 26);
  if char_length(v_base) < 2 then v_base := v_base || 'invite'; end if;
  v_login := v_base;
  while exists (select 1 from public.noel_members where login = v_login) loop i := i + 1; v_login := v_base || i; end loop;
  insert into public.noel_members(name, login, guest, has_list, sees_all) values (r.name, v_login, true, false, false) returning id into v_guest;
  select id into v_group from public.noel_groups where guest_of = o.id limit 1;
  if v_group is null then
    v_gname := left('Invités · ' || o.name, 40);
    if exists (select 1 from public.noel_groups where name = v_gname) then v_gname := left('Invités ' || o.id || ' · ' || o.name, 40); end if;
    insert into public.noel_groups(name, guest_of) values (v_gname, o.id) returning id into v_group;
  end if;
  insert into public.noel_group_members(group_id, member_id) values (v_group, o.id), (v_group, v_guest) on conflict do nothing;
  insert into public.noel_member_sees(member_id, owner_id) values (v_guest, o.id) on conflict do nothing;
  update public.noel_guest_requests set guest_id = v_guest where id = r.id;
  return jsonb_build_object('ok', true);
end $$;

-- La personne (ou qui gère sa liste, ou l'administrateur) prend le lien d'une invitation validée. Rappelée : nouveau lien, l'ancien ne marche plus.
create or replace function public.noel_guest_link(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); r public.noel_guest_requests; v_invite text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into r from public.noel_guest_requests where id = p_id for update;
  if r.id is null or not (r.owner_id = me.id or public.noel_manages(me.id, r.owner_id) or me.is_admin)
     or public.noel_guest_state(r) not in ('approved', 'sent', 'expired') then
    return jsonb_build_object('error', 'denied');
  end if;
  v_invite := public.noel_invite_new(r.guest_id);
  update public.noel_members set invite_until = now() + interval '7 days' where id = r.guest_id;
  return jsonb_build_object('ok', true, 'invite', v_invite, 'name', r.name, 'owner', (select name from public.noel_members where id = r.owner_id));
end $$;

-- Refuser une demande, ou annuler une invitation pas encore acceptée (jamais un invité qui a déjà son code) : l'administrateur, ou la personne
create or replace function public.noel_guest_refuse(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); r public.noel_guest_requests;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into r from public.noel_guest_requests where id = p_id for update;
  if r.id is null or not (me.is_admin or r.owner_id = me.id or public.noel_manages(me.id, r.owner_id))
     or public.noel_guest_state(r) not in ('asked', 'approved', 'sent', 'expired') then return jsonb_build_object('error', 'denied'); end if;
  if r.guest_id is not null then
    update public.noel_members set removed_at = now(), invite_hash = null, invite_until = null where id = r.guest_id;
    delete from public.noel_group_members where member_id = r.guest_id;
  end if;
  update public.noel_guest_requests set refused_at = now() where id = r.id;
  return jsonb_build_object('ok', true);
end $$;

-- Un invité n'ouvre jamais son compte par son prénom : seulement par son lien
create or replace function public.noel_is_new(m public.noel_members)
returns boolean language sql stable security definer set search_path = public as $$
  select m.pin_hash is null and m.reset_until is null and m.removed_at is null and not m.is_admin and not m.guest
     and not exists (select 1 from public.noel_member_managers x where x.child_id = m.id)
$$;

create or replace function public.noel_invite_info(p_invite text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  select * into m from public.noel_members where invite_hash = public.noel_hash(p_invite) and pin_hash is null
     and (not guest or invite_until > now());
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'used'); end if;
  return jsonb_build_object('ok', true, 'name', m.name, 'login', m.login) || case when not m.guest then '{}'::jsonb else
    jsonb_build_object('guest', true,
      'owner', (select o.name from public.noel_member_sees v join public.noel_members o on o.id = v.owner_id where v.member_id = m.id limit 1),
      'ownerId', (select v.owner_id from public.noel_member_sees v where v.member_id = m.id limit 1)) end;
end $$;

create or replace function public.noel_activate(p_invite text, p_pin text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare m public.noel_members;
begin
  if public.noel_throttled() then return jsonb_build_object('error', 'throttled'); end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' then return jsonb_build_object('error', 'invalid'); end if;
  select * into m from public.noel_members where invite_hash = public.noel_hash(p_invite) and pin_hash is null
     and (not guest or invite_until > now()) for update;
  if m.id is null then perform public.noel_fail(); return jsonb_build_object('error', 'used'); end if;
  update public.noel_members set pin_hash = crypt(p_pin, gen_salt('bf')), invite_hash = null, invite_until = null where id = m.id;
  -- Les vieilles réservations au prénom sont celles de la famille : jamais à un invité qui porte le même prénom (noel_attach_claims seulement hors invités)
  if not m.guest then perform public.noel_attach_claims(m.id, m.name); end if;
  return jsonb_build_object('ok', true, 'token', public.noel_new_session(m.id));
end $$;

-- Notification à l'administrateur : une par nouvelle demande (pas les siennes)
create or replace function public.noel_guest_push()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  with due as (
    update public.noel_guest_requests r set notified_at = now()
     where r.notified_at is null and r.guest_id is null and r.refused_at is null
       and not exists (select 1 from public.noel_members a where a.id = r.asked_by and a.is_admin)
       and exists (select 1 from public.noel_push_subs s join public.noel_members m on m.id = s.member_id where m.is_admin)
    returning r.id, r.owner_id, r.asked_by, r.name)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', '💌 ' || a.name || ' veut inviter ' || d.name,
           'body', 'Sur la liste de ' || o.name || '. Touche pour accepter ou refuser.',
           'url', '/#invites', 'tag', 'invite-' || d.id)), '[]'::jsonb)
    into v
    from due d
    join public.noel_members a on a.id = d.asked_by
    join public.noel_members o on o.id = d.owner_id
    join public.noel_members m on m.is_admin and m.removed_at is null
    join public.noel_push_subs s on s.member_id = m.id;
  return v;
end $$;

create or replace function public.noel_push_due()
returns jsonb language sql security definer set search_path = public as $$
  select jsonb_build_object('items',
    coalesce(public.noel_push_due_on((now() at time zone 'Europe/Paris')::date) -> 'items', '[]'::jsonb) || public.noel_guest_push());
$$;

-- La page doit savoir si je suis un invité, et la gestion qui l'est (copies des versions en cours, avec « guest »)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple, 'beta', me.beta, 'theme', me.theme, 'guest', me.guest,
    'feats', coalesce((select jsonb_agg(f.key order by f.key) from public.noel_features f where f.released_at is not null), '[]'::jsonb),
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'auras', coalesce((select jsonb_object_agg(m.id::text, m.aura) from public.noel_members m
      where m.is_admin and m.aura is not null and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb),
    'creators', coalesce((select jsonb_object_agg(m.id::text, m.name) from public.noel_members m
      where m.is_admin and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb));
end $$;

create or replace function public.noel_admin(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'login', m.login, 'admin', m.is_admin, 'guest', m.guest,
        'active', m.pin_hash is not null,
        'reset', case when m.reset_until is null then null when m.reset_until > now() then 'pending' else 'expired' end,
        'groups', coalesce((select jsonb_agg(x.group_id) from public.noel_group_members x where x.member_id = m.id), '[]'::jsonb)) order by m.name)
      from public.noel_members m where m.removed_at is null), '[]'::jsonb),
    'removed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.name)
      from public.noel_members m where m.removed_at is not null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name) order by gr.name) from public.noel_groups gr), '[]'::jsonb),
    'removedGroups', coalesce((select jsonb_agg(jsonb_build_object('entry', j.id, 'name', j.data ->> 'name') order by j.at desc) from public.noel_journal j
      where j.tbl = 'noel_groups' and j.op = 'delete'
        and not exists (select 1 from public.noel_groups g where g.id = (j.data ->> 'id')::bigint or g.name = j.data ->> 'name')
        -- une seule entrée par groupe : la dernière suppression
        and not exists (select 1 from public.noel_journal k where k.tbl = 'noel_groups' and k.op = 'delete' and k.data ->> 'id' = j.data ->> 'id' and k.id > j.id)), '[]'::jsonb));
end $$;

revoke all on function public.noel_guest_state(public.noel_guest_requests), public.noel_guest_push(), public.noel_push_due() from public, anon, authenticated;
grant execute on function public.noel_push_due() to service_role;
revoke all on function public.noel_guest_ask(text,bigint,text), public.noel_guests(text,bigint), public.noel_guest_requests_all(text),
  public.noel_guest_accept(text,bigint), public.noel_guest_link(text,bigint), public.noel_guest_refuse(text,bigint) from public;
grant execute on function public.noel_guest_ask(text,bigint,text), public.noel_guests(text,bigint), public.noel_guest_requests_all(text),
  public.noel_guest_accept(text,bigint), public.noel_guest_link(text,bigint), public.noel_guest_refuse(text,bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-28-noel-ordre (pas encore appliquée) =====
-- Ordre de préférence (14 décembre 2026, demande de Dorian : « pouvoir modifier l'ordre de nos cadeaux, l'ordre de nos catégories et
-- l'ordre des cadeaux dans les catégories »).
-- À appliquer après 2027-01-27-noel-invites, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. Table noel_order : une ligne par personne (member_id), fermée (RLS, aucune policy, revoke), journalisée, jamais effacée.
--    secs = noms des sections dans l'ordre voulu ; gifts = identifiants des cadeaux dans l'ordre voulu (un seul ordre : celui d'une section
--    est le même, filtré). Ce que la page ne connaît pas (nouveau cadeau, section vide) vient après, dans l'ordre habituel.
-- 2. noel_order(token, member) : lu par qui peut voir la liste (noel_sees) ou la gère. L'ordre est choisi par la personne : il ne dit RIEN
--    des réservations (règle 1) ; la page n'ordonne jamais d'après elles.
-- 3. noel_order_save(token, member, secs, gifts) : la personne, ou qui gère sa liste (profil enfant). Pas l'administrateur.
--    Seuil : au moins 10 idées sur la liste (sinon {"error":"few"}), pour que l'ordre ne trahisse pas ce qu'on recevra.

create table public.noel_order (
  member_id bigint primary key references public.noel_members(id),
  secs jsonb not null default '[]'::jsonb check (jsonb_typeof(secs) = 'array' and jsonb_array_length(secs) <= 60),
  gifts jsonb not null default '[]'::jsonb check (jsonb_typeof(gifts) = 'array' and jsonb_array_length(gifts) <= 400),
  updated_at timestamptz not null default now()
);
alter table public.noel_order enable row level security;
revoke all on public.noel_order from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_order for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_order for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_order for each statement execute function public.noel_no_delete();

create or replace function public.noel_order(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint; o public.noel_order;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if not (v_id = me.id or public.noel_manages(me.id, v_id) or public.noel_sees(me.id, v_id)) then return jsonb_build_object('error', 'denied'); end if;
  select * into o from public.noel_order where member_id = v_id;
  return jsonb_build_object('ok', true, 'secs', coalesce(o.secs, '[]'::jsonb), 'gifts', coalesce(o.gifts, '[]'::jsonb));
end $$;

create or replace function public.noel_order_save(p_token text, p_member bigint, p_secs jsonb, p_gifts jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint; x jsonb; v_secs jsonb := '[]'::jsonb; v_gifts jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if not (v_id = me.id or public.noel_manages(me.id, v_id)) then return jsonb_build_object('error', 'denied'); end if;
  if jsonb_typeof(p_secs) is distinct from 'array' or jsonb_typeof(p_gifts) is distinct from 'array'
     or jsonb_array_length(p_secs) > 60 or jsonb_array_length(p_gifts) > 400 then return jsonb_build_object('error', 'invalid'); end if;
  for x in select * from jsonb_array_elements(p_secs) loop
    if jsonb_typeof(x) <> 'string' or char_length(x #>> '{}') > 30 or char_length(btrim(x #>> '{}')) = 0 then return jsonb_build_object('error', 'invalid'); end if;
    if not v_secs @> jsonb_build_array(x) then v_secs := v_secs || jsonb_build_array(x); end if;
  end loop;
  for x in select * from jsonb_array_elements(p_gifts) loop
    if jsonb_typeof(x) <> 'number' or (x #>> '{}') !~ '^[0-9]{1,15}$' then return jsonb_build_object('error', 'invalid'); end if;
    if not v_gifts @> jsonb_build_array(x) then v_gifts := v_gifts || jsonb_build_array(x); end if;
  end loop;
  -- Seuil (choix de Dorian, 14 décembre : un classement sur une liste courte dirait « je veux ça, dans cet ordre » et trahirait ce qu'on recevra) :
  -- l'ordre n'est permis qu'à partir de 10 idées sur la liste ; pour remettre l'ordre d'origine (deux tableaux vides), pas de seuil.
  if (jsonb_array_length(v_secs) + jsonb_array_length(v_gifts) > 0
      and (select count(*) from public.noel_gifts g where g.owner_id = v_id and g.removed_at is null and g.received_at is null) < 10) then
    return jsonb_build_object('error', 'few');
  end if;
  insert into public.noel_order as t (member_id, secs, gifts) values (v_id, v_secs, v_gifts)
  on conflict (member_id) do update set secs = excluded.secs, gifts = excluded.gifts, updated_at = now()
   where t.secs is distinct from excluded.secs or t.gifts is distinct from excluded.gifts;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_order(text, bigint), public.noel_order_save(text, bigint, jsonb, jsonb) from public;
grant execute on function public.noel_order(text, bigint), public.noel_order_save(text, bigint, jsonb, jsonb) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-29-noel-soiree (pas encore appliquée) =====
-- Soirée du 24 décembre 2026 (demande de Dorian ; design/soiree/PLAN.md et INSTRUCTIONS-AGENTS.md, lot A).
-- À appliquer après 2027-01-28-noel-ordre, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- Tables fermées (RLS, aucune policy, revoke) qui ne sont PAS des données de liste : pas de journal ; vidables par noel_soiree_reset.
-- Règle 1 : rien ici ne lit une réservation, sauf noel_wrapped_open (garde-fou : aucune « coulisse » avant l'heure d'ouverture du propriétaire).
-- Écarts assumés avec le cahier : noel_soiree_assign.target_player (le joueur ciblé, binôme compris) remplace target_member ;
-- noel_soiree_players.level ; noel_soiree_points.hidden / reveal_player / reveal_stage (points de mission révélés au fil des révélations) ;
-- noel_soiree_answers.detail / posted ; noel_soiree_items.done_at. noel_wrapped et noel_wrapped_me : lot G (autre migration).

alter table public.noel_groups add column opens_at timestamptz;   -- heure d'ouverture des cadeaux du groupe (null = inconnue)

create table public.noel_soirees (
  id bigint generated always as identity primary key,
  group_id bigint not null unique references public.noel_groups(id) on delete cascade,
  phase text not null default 'off' check (phase in ('off','teaser','soiree','wrapped')),
  state jsonb not null default '{}'::jsonb,
  v bigint not null default 1,
  teaser_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  catalogue jsonb not null default '[]'::jsonb   -- titres proposés pendant la frappe (0,1 seconde)
);
create table public.noel_soiree_players (
  id bigint generated always as identity primary key,
  soiree_id bigint not null references public.noel_soirees(id) on delete cascade,
  label text not null check (char_length(label) between 1 and 60),
  members bigint[] not null check (cardinality(members) between 1 and 2),
  level text not null default 'moyen' check (level in ('facile','moyen','difficile')),
  active boolean not null default true,
  last_seen timestamptz
);
create table public.noel_soiree_items (
  id bigint generated always as identity primary key,
  soiree_id bigint not null references public.noel_soirees(id) on delete cascade,
  game text not null check (game in ('blind','demi','stars','qdlf','picto','proche','pareil')),
  ord int not null default 0,
  payload jsonb not null default '{}'::jsonb,
  secret jsonb not null default '{}'::jsonb,
  skipped boolean not null default false,
  done_at timestamptz
);
create index noel_soiree_items_s on public.noel_soiree_items (soiree_id, game, ord);
create table public.noel_soiree_answers (
  item_id bigint not null references public.noel_soiree_items(id) on delete cascade,
  step text not null,
  player_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  value jsonb,
  at timestamptz not null default clock_timestamp(),
  correct boolean not null default false,
  points int not null default 0,
  detail jsonb,
  posted boolean not null default false,
  primary key (item_id, step, player_id)
);
create table public.noel_soiree_points (
  id bigint generated always as identity primary key,
  player_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  delta int not null,
  kind text not null check (kind in ('answer','speed','remontee','bonus','mission','discret','carnet','picto_drawer','manual')),
  item_id bigint references public.noel_soiree_items(id) on delete cascade,
  note text,
  hidden boolean not null default false,
  reveal_player bigint,
  reveal_stage text,
  at timestamptz not null default clock_timestamp()
);
create index noel_soiree_points_p on public.noel_soiree_points (player_id);
create table public.noel_soiree_missions (
  id bigint generated always as identity primary key,
  soiree_id bigint not null references public.noel_soirees(id) on delete cascade,
  text text not null check (char_length(text) between 1 and 300),
  level text not null default 'moyen' check (level in ('facile','moyen','difficile')),
  decoy boolean not null default false,
  public_text text not null check (char_length(public_text) between 1 and 300)
);
create table public.noel_soiree_assign (
  player_id bigint primary key references public.noel_soiree_players(id) on delete cascade,
  mission_id bigint not null references public.noel_soiree_missions(id) on delete cascade,
  target_player bigint references public.noel_soiree_players(id) on delete set null,
  done_at timestamptz,
  note text check (note is null or char_length(note) <= 140),
  replaced int not null default 0
);
create table public.noel_soiree_guesses (
  guesser_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  target_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  mission_id bigint not null references public.noel_soiree_missions(id) on delete cascade,
  at timestamptz not null default clock_timestamp(),
  primary key (guesser_id, target_id, mission_id)
);
create table public.noel_soiree_strokes (
  item_id bigint not null references public.noel_soiree_items(id) on delete cascade,
  seq bigint generated always as identity primary key,
  data jsonb not null,
  undo boolean not null default false
);
create index noel_soiree_strokes_i on public.noel_soiree_strokes (item_id, seq);
create table public.noel_soiree_reacts (
  id bigint generated always as identity primary key,
  player_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  emoji text not null,
  at timestamptz not null default clock_timestamp()
);
do $$ declare t text; begin
  foreach t in array array['noel_soirees','noel_soiree_players','noel_soiree_items','noel_soiree_answers','noel_soiree_points','noel_soiree_missions',
    'noel_soiree_assign','noel_soiree_guesses','noel_soiree_strokes','noel_soiree_reacts'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from public, anon, authenticated', t);
  end loop;
end $$;

---------------------------------------------------------------------------
-- Outils internes (jamais appelables depuis la page)
---------------------------------------------------------------------------

-- Texte comparable : minuscules, sans accents ni ponctuation ni article de tête
create or replace function public.noel_soiree_norm(p text)
returns text language sql immutable set search_path = public as $$
  select btrim(regexp_replace(regexp_replace(regexp_replace(
    translate(lower(coalesce(p, '')), 'àâäáãåçéèêëíìîïñóòôöõúùûüýÿœæ’''', 'aaaaaaceeeeiiiinooooouuuuyyoea  '),
    '[^a-z0-9 ]', ' ', 'g'), '^(le|la|les|l|un|une|the|a) ', '', 'i'), ' +', ' ', 'g'))
$$;

create or replace function public.noel_soiree_lev(a text, b text)
returns int language plpgsql immutable set search_path = public as $$
declare la int := char_length(a); lb int := char_length(b); prev int[]; cur int[]; i int; j int; c int;
begin
  if la > 60 or lb > 60 then return 99; end if;
  if la = 0 then return lb; end if;
  if lb = 0 then return la; end if;
  prev := array(select generate_series(0, lb));
  for i in 1..la loop
    cur := array[i];
    for j in 1..lb loop
      c := case when substr(a, i, 1) = substr(b, j, 1) then 0 else 1 end;
      cur := cur || least(prev[j + 1] + 1, cur[j] + 1, prev[j] + c);
    end loop;
    prev := cur;
  end loop;
  return prev[lb + 1];
end $$;

-- La réponse tapée correspond-elle à un des alias ? (égalité normalisée, ou distance <= 2 pour les alias de 6 caractères et plus)
create or replace function public.noel_soiree_match(p_guess text, p_aliases jsonb)
returns boolean language plpgsql immutable set search_path = public as $$
declare g text := public.noel_soiree_norm(left(p_guess, 80)); a text; x jsonb;
begin
  if char_length(g) < 2 or jsonb_typeof(p_aliases) is distinct from 'array' then return false; end if;
  for x in select * from jsonb_array_elements(p_aliases) loop
    a := public.noel_soiree_norm(x #>> '{}');
    if a = '' then continue; end if;
    if a = g then return true; end if;
    if char_length(a) >= 6 and public.noel_soiree_lev(a, g) <= 2 then return true; end if;
  end loop;
  return false;
end $$;

-- Blind test en texte libre : un des noms attendus est-il DANS ce qui est tapé (« johnny le penitencier » contient le titre et l'artiste) ?
-- On compare des groupes de mots collés, avec une tolérance qui grandit avec la longueur du nom.
create or replace function public.noel_soiree_has(p_guess text, p_aliases jsonb)
returns boolean language plpgsql immutable set search_path = public as $$
declare w text[] := string_to_array(public.noel_soiree_norm(left(p_guess, 80)), ' '); nw int := cardinality(w); x jsonb; a text; c text; na int; tol int; k int; i int; z text;
begin
  if coalesce(nw, 0) = 0 or jsonb_typeof(p_aliases) is distinct from 'array' then return false; end if;
  for x in select * from jsonb_array_elements(p_aliases) loop
    a := public.noel_soiree_norm(x #>> '{}');
    if a = '' then continue; end if;
    c := replace(a, ' ', ''); na := cardinality(string_to_array(a, ' '));
    tol := case when char_length(c) >= 16 then 3 when char_length(c) >= 9 then 2 when char_length(c) >= 5 then 1 else 0 end;
    for k in greatest(1, na - 2) .. least(nw, na + 2) loop
      for i in 1 .. nw - k + 1 loop
        z := array_to_string(w[i : i + k - 1], '');
        if abs(char_length(z) - char_length(c)) > tol then continue; end if;
        if z = c or (tol > 0 and public.noel_soiree_lev(c, z) <= tol) then return true; end if;
      end loop;
    end loop;
  end loop;
  return false;
end $$;

create or replace function public.noel_soiree_touch(p_id bigint)
returns void language sql security definer set search_path = public as $$
  update public.noel_soirees set v = v + 1, updated_at = now() where id = p_id
$$;

create or replace function public.noel_soiree_patch(p_id bigint, p_path text[], p_val jsonb)
returns void language sql security definer set search_path = public as $$
  update public.noel_soirees set state = jsonb_set(state, p_path, p_val, true), v = v + 1, updated_at = now() where id = p_id
$$;

create or replace function public.noel_soiree_unset(p_id bigint, p_key text)
returns void language sql security definer set search_path = public as $$
  update public.noel_soirees set state = state - p_key, v = v + 1, updated_at = now() where id = p_id
$$;

-- Score d'un joueur : somme des lignes visibles du registre
create or replace function public.noel_soiree_score(p_player bigint)
returns int language sql security definer set search_path = public as $$
  select coalesce(sum(delta), 0)::int from public.noel_soiree_points where player_id = p_player and not hidden
$$;

-- Classement : [{player, label, members, score, rank}], ex æquo au même rang
create or replace function public.noel_soiree_board(p_sid bigint)
returns jsonb language sql security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('player', q.id, 'label', q.label, 'members', to_jsonb(q.members), 'names', (select coalesce(jsonb_agg(m.name order by array_position(q.members, m.id)), '[]'::jsonb) from public.noel_members m where m.id = any(q.members)), 'score', q.score, 'rank', q.rk,
      'online', coalesce(q.last_seen > now() - interval '25 seconds', false)) order by q.score desc, q.id), '[]'::jsonb)
  from (select p.id, p.label, p.members, p.last_seen, public.noel_soiree_score(p.id) as score,
               rank() over (order by public.noel_soiree_score(p.id) desc) as rk
          from public.noel_soiree_players p where p.soiree_id = p_sid) q
$$;

-- Les « derniers » à l'ouverture d'une question : les 3 derniers, ex æquo inclus, jamais plus de 4
create or replace function public.noel_soiree_boosted(p_sid bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare s3 int; res jsonb;
begin
  select score into s3 from (select public.noel_soiree_score(id) as score from public.noel_soiree_players where soiree_id = p_sid order by 1 asc, id limit 3 offset 2) x;
  if s3 is null then return '[]'::jsonb; end if;
  if (select count(*) from public.noel_soiree_players where soiree_id = p_sid) <= 4 then return '[]'::jsonb; end if;
  -- tout le monde à égalité (début de soirée) : personne n'est « dernier »
  if (select min(public.noel_soiree_score(id)) = max(public.noel_soiree_score(id)) from public.noel_soiree_players where soiree_id = p_sid) then return '[]'::jsonb; end if;
  select coalesce(jsonb_agg(id), '[]'::jsonb) into res
    from (select id from public.noel_soiree_players where soiree_id = p_sid and public.noel_soiree_score(id) <= s3
           order by public.noel_soiree_score(id) asc, id limit 4) y;
  return res;
end $$;

-- Série de bonnes réponses (🔥) : éléments finis les plus récents où le joueur a répondu juste, sans trou
create or replace function public.noel_soiree_flame(p_player bigint)
returns int language plpgsql security definer set search_path = public as $$
declare n int := 0; r record;
begin
  for r in select i.id from public.noel_soiree_items i join public.noel_soiree_players p on p.soiree_id = i.soiree_id
            where p.id = p_player and i.game in ('blind','demi','stars','picto') and i.done_at is not null and not i.skipped
            order by i.done_at desc loop
    if exists (select 1 from public.noel_soiree_answers a where a.item_id = r.id and a.player_id = p_player and a.correct and a.posted) then n := n + 1;
    else exit; end if;
  end loop;
  return n;
end $$;

-- La soirée d'un joueur (la plus récente qui n'est pas « off »), ou celle qu'un administrateur pilote
create or replace function public.noel_soiree_of(me public.noel_members)
returns public.noel_soirees language sql stable security definer set search_path = public as $$
  select s.* from public.noel_soirees s
   where s.phase <> 'off' and (me.is_admin or exists (select 1 from public.noel_soiree_players p where p.soiree_id = s.id and me.id = any(p.members)))
   order by (s.phase = 'soiree') desc, s.updated_at desc limit 1
$$;
-- Soirée au Wrapped d'un groupe où je suis (même sans être joueur : le groupe Jura n'a pas de jeux)
create or replace function public.noel_soiree_wrapped_of(me public.noel_members)
returns public.noel_soirees language sql stable security definer set search_path = public as $$
  select s.* from public.noel_soirees s join public.noel_group_members gm on gm.group_id = s.group_id
   where gm.member_id = me.id and s.phase = 'wrapped' order by s.updated_at desc limit 1
$$;
create or replace function public.noel_soiree_any(me public.noel_members)
returns public.noel_soirees language sql stable security definer set search_path = public as $$
  select s.* from public.noel_soirees s order by (s.phase = 'soiree') desc, (s.phase <> 'off') desc, s.updated_at desc limit 1
$$;
create or replace function public.noel_soiree_me_player(p_sid bigint, me public.noel_members)
returns public.noel_soiree_players language sql stable security definer set search_path = public as $$
  select * from public.noel_soiree_players where soiree_id = p_sid and me.id = any(members) limit 1
$$;

-- Garde-fou de la règle 1 : les « coulisses » d'une liste ne sortent qu'APRÈS l'heure d'ouverture de son propriétaire
-- (le plus tardif des opens_at de ses groupes). Un groupe sans heure : fermé du 1er novembre au 25 décembre (Paris), ouvert le reste de l'année.
create or replace function public.noel_wrapped_open(p_owner bigint)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare v_late timestamptz; v_null boolean; v_n int; v_paris timestamp := now() at time zone 'Europe/Paris';
begin
  select max(g.opens_at), bool_or(g.opens_at is null), count(*) into v_late, v_null, v_n
    from public.noel_group_members gm join public.noel_groups g on g.id = gm.group_id where gm.member_id = p_owner;
  if coalesce(v_n, 0) = 0 or v_null then
    return not (extract(month from v_paris) in (11) or (extract(month from v_paris) = 12 and extract(day from v_paris) <= 25));
  end if;
  return now() >= v_late;
end $$;

---------------------------------------------------------------------------
-- Étapes d'un jeu : ouverture, révélation (écriture des points au registre)
---------------------------------------------------------------------------

-- Durée de réponse (secondes) d'une étape
create or replace function public.noel_soiree_dur(p_game text, p_step text, p_item public.noel_soiree_items)
returns numeric language sql immutable set search_path = public as $$
  select case
    when p_game = 'blind' and p_step = 'main' then greatest(coalesce((p_item.secret ->> 'len')::numeric, 30), 30)   -- un extrait raccourci tourne en boucle : toujours 30 s pour répondre
    when p_game = 'blind' then 15
    when p_game = 'demi' then case p_step when 'p0' then 14 when 'p3' then 12 when 'p4' then 16 when 'p5' then 21 else 11 end   -- le temps d'écouter, puis d'écrire
    when p_game = 'stars' then 20
    when p_game = 'qdlf' then 15
    when p_game = 'picto' then 50
    when p_game = 'proche' then 35
    when p_game = 'pareil' then 30
    else 20 end
$$;

create or replace function public.noel_soiree_open_step(p_sid bigint, p_item public.noel_soiree_items, p_step text, p_extra jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare s public.noel_soirees; g jsonb; d numeric := public.noel_soiree_dur(p_item.game, p_step, p_item); t timestamptz := clock_timestamp();
begin
  select * into s from public.noel_soirees where id = p_sid;
  g := coalesce(s.state -> 'game', '{}'::jsonb) || jsonb_build_object('kind', p_item.game, 'item', p_item.id, 'step', p_step,
        'opened_at', t, 'deadline_at', t + make_interval(secs => d), 'closed', false) || p_extra;
  update public.noel_soirees set state = jsonb_set(state, '{game}', g), v = v + 1, updated_at = now() where id = p_sid;
end $$;

-- Écrit au registre les points des réponses de l'étape (une seule fois). x2 : multiplie base + vitesse (+ remontée).
create or replace function public.noel_soiree_post(p_sid bigint, p_item bigint, p_step text)
returns int language plpgsql security definer set search_path = public as $$
declare s public.noel_soirees; a record; m int; n int := 0; fastest bigint; pre boolean; it public.noel_soiree_items;
begin
  select * into s from public.noel_soirees where id = p_sid;
  select * into it from public.noel_soiree_items where id = p_item;
  pre := coalesce((s.state ->> 'preview')::boolean, false);
  if it.game = 'demi' then
    select player_id into fastest from public.noel_soiree_answers where item_id = p_item and step = p_step and correct and not posted
       and not exists (select 1 from public.noel_soiree_answers e where e.item_id = p_item and e.correct and e.step < p_step) order by at, player_id limit 1;
  end if;
  for a in select * from public.noel_soiree_answers where item_id = p_item and step = p_step and not posted loop
    update public.noel_soiree_answers set posted = true where item_id = a.item_id and step = a.step and player_id = a.player_id;
    if (not a.correct and a.points = 0) or pre then continue; end if;
    m := coalesce((a.detail ->> 'm')::int, 1);
    insert into public.noel_soiree_points(player_id, delta, kind, item_id, note)
      values (a.player_id, coalesce((a.detail ->> 'base')::int, 0) * m, case when it.game = 'blind' and p_step like 'bonus%' then 'bonus' else 'answer' end, p_item, p_step);
    if coalesce((a.detail ->> 'speed')::int, 0) > 0 then
      insert into public.noel_soiree_points(player_id, delta, kind, item_id, note) values (a.player_id, (a.detail ->> 'speed')::int * m, 'speed', p_item, p_step); end if;
    if coalesce((a.detail ->> 'boost')::int, 0) > 0 then
      insert into public.noel_soiree_points(player_id, delta, kind, item_id, note) values (a.player_id, (a.detail ->> 'boost')::int * m, 'remontee', p_item, p_step); end if;
    if a.player_id = fastest then
      insert into public.noel_soiree_points(player_id, delta, kind, item_id, note) values (a.player_id, 2, 'speed', p_item, p_step || ' le plus rapide'); end if;
    n := n + 1;
  end loop;
  -- Pictionary : le dessinateur marque 4 points par joueur qui trouve, 20 au plus (avant x2)
  if it.game = 'picto' and not pre and (s.state #>> '{game,drawer}') is not null then
    insert into public.noel_soiree_points(player_id, delta, kind, item_id, note)
      select (s.state #>> '{game,drawer}')::bigint,
             least(20, 4 * count(*))::int * case when coalesce((s.state ->> 'x2')::boolean, false) then 2 else 1 end, 'picto_drawer', p_item, 'dessinateur'
        from public.noel_soiree_answers where item_id = p_item and step = p_step and correct having count(*) > 0;
  end if;
  return n;
end $$;

---------------------------------------------------------------------------
-- Le plus proche, Tous pareil : points calculés à la révélation
---------------------------------------------------------------------------

-- Mot-clé d'une réponse libre : sans petits mots ni pluriel (« des bûches » = « bûche »)
create or replace function public.noel_soiree_key(p text)
returns text language sql immutable set search_path = public as $$
  select coalesce(nullif((select string_agg(case when char_length(w) > 3 then regexp_replace(w, '[sx]$', '') else w end, ' ' order by o)
      from unnest(string_to_array(public.noel_soiree_norm(p), ' ')) with ordinality t(w, o)
     where w <> '' and w not in ('le','la','les','l','un','une','de','du','des','d','mon','ma','mes','ton','ta','tes','son','sa','ses','au','aux','et','en','a')), ''), public.noel_soiree_norm(p))
$$;

-- Deux mots-clés disent-ils la même chose ? (identiques, une faute de frappe dans un mot assez long, ou l'un commence comme l'autre : « dinde » et « dinde aux marrons »)
create or replace function public.noel_soiree_same(a text, b text)
returns boolean language sql immutable set search_path = public as $$
  select a <> '' and b <> '' and (replace(a, ' ', '') = replace(b, ' ', '')
    or (abs(char_length(a) - char_length(b)) = 1 and least(char_length(a), char_length(b)) >= 6 and public.noel_soiree_lev(a, b) = 1)   -- une lettre oubliée (« foi gras »)
    or (least(char_length(a), char_length(b)) >= 4 and (a like b || ' %' or b like a || ' %'))
    -- mot par mot (« père noël » n'est pas « mère noël » : les mots courts doivent être exacts)
    or (cardinality(string_to_array(a, ' ')) = cardinality(string_to_array(b, ' ')) and not exists (
      select 1 from unnest(string_to_array(a, ' '), string_to_array(b, ' ')) t(x, y)
       where x <> y and public.noel_soiree_lev(x, y) > case when least(char_length(x), char_length(y)) >= 9 then 2 when least(char_length(x), char_length(y)) >= 5 then 1 else 0 end)))
$$;

-- Les groupes de « Tous pareil » : d'abord les mots prévus avec leurs synonymes, sinon les réponses qui se ressemblent. Du plus grand au plus petit.
create or replace function public.noel_soiree_groups(p_item bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare it public.noel_soiree_items; r record; x jsonb; y jsonb; res jsonb := '[]'::jsonb; key text; i int; hit int; lb text;
begin
  select * into it from public.noel_soiree_items where id = p_item;
  for r in select a.player_id, a.value ->> 'text' as txt, public.noel_soiree_key(a.value ->> 'text') as k from public.noel_soiree_answers a
            where a.item_id = p_item and a.step = 'main' order by char_length(public.noel_soiree_key(a.value ->> 'text')), a.at, a.player_id loop
    key := null; lb := null;
    for x in select * from jsonb_array_elements(coalesce(it.secret -> 'groups', '[]'::jsonb)) loop     -- exactement un mot prévu
      if exists (select 1 from jsonb_array_elements_text(x) w where replace(public.noel_soiree_key(w), ' ', '') = replace(r.k, ' ', '')) then lb := x ->> 0; exit; end if;
    end loop;
    if lb is null then
      for x in select * from jsonb_array_elements(coalesce(it.secret -> 'groups', '[]'::jsonb)) loop   -- à une faute près
        if exists (select 1 from jsonb_array_elements_text(x) w where public.noel_soiree_same(public.noel_soiree_key(w), r.k)) then lb := x ->> 0; exit; end if;
      end loop;
    end if;
    key := case when lb is not null then public.noel_soiree_key(lb) else r.k end;
    hit := null;
    for i in 0 .. jsonb_array_length(res) - 1 loop
      if res -> i ->> 'k' = key or (lb is null and public.noel_soiree_same(res -> i ->> 'k', key)) then hit := i; exit; end if;
    end loop;
    if hit is null then res := res || jsonb_build_array(jsonb_build_object('k', key, 'label', coalesce(lb, upper(left(r.txt, 1)) || substr(r.txt, 2)), 'players', jsonb_build_array(r.player_id)));
    else res := jsonb_set(res, array[hit::text, 'players'], (res -> hit -> 'players') || to_jsonb(r.player_id)); end if;
  end loop;
  return coalesce((select jsonb_agg(e order by jsonb_array_length(e -> 'players') desc, o) from jsonb_array_elements(res) with ordinality t(e, o)), '[]'::jsonb);
end $$;

-- Écrit (ou réécrit, après un regroupement à la main) les points de l'élément.
-- Le plus proche : 10, 7, 5 et 3 points pour les quatre premiers écarts, + 5 si c'est pile. Tous pareil : 2 points par personne du groupe, 12 au plus, rien si on est seul.
create or replace function public.noel_soiree_score_late(p_sid bigint, p_item bigint)
returns void language plpgsql security definer set search_path = public as $$
declare s public.noel_soirees; it public.noel_soiree_items; g jsonb; r record; b int; bst int; m int; pts int[] := array[10, 7, 5, 3];
begin
  select * into s from public.noel_soirees where id = p_sid; g := s.state -> 'game';
  select * into it from public.noel_soiree_items where id = p_item;
  m := case when coalesce((s.state ->> 'x2')::boolean, false) then 2 else 1 end;
  delete from public.noel_soiree_points where item_id = p_item and note = 'main' and kind in ('answer','remontee');
  for r in select a.player_id, (case when it.game = 'proche' then q.rk else coalesce(gr.n, 1) end)::int as v, coalesce(q.gap, 1) = 0 as pile
             from public.noel_soiree_answers a
             left join (select player_id, abs((value ->> 'n')::numeric - (it.secret ->> 'answer')::numeric) as gap,
                               rank() over (order by abs((value ->> 'n')::numeric - (it.secret ->> 'answer')::numeric)) as rk
                          from public.noel_soiree_answers where item_id = p_item and step = 'main' and it.game = 'proche') q on q.player_id = a.player_id
             left join (select (p #>> '{}')::bigint as player_id, jsonb_array_length(e -> 'players') as n
                          from jsonb_array_elements(coalesce(g -> 'groups', '[]'::jsonb)) e, jsonb_array_elements(e -> 'players') p) gr on gr.player_id = a.player_id
            where a.item_id = p_item and a.step = 'main' loop
    if it.game = 'proche' then b := coalesce(pts[r.v], 0) + case when r.pile then 5 else 0 end;
    else b := case when r.v > 1 then least(12, 2 * r.v) else 0 end; end if;
    bst := case when (g -> 'boost') @> to_jsonb(r.player_id) then b / 2 else 0 end;
    update public.noel_soiree_answers set posted = false, correct = case when it.game = 'proche' then r.v = 1 else r.v > 1 end, points = (b + bst) * m,
        detail = jsonb_build_object('base', b, 'speed', 0, 'boost', bst, 'm', m, 'rank', r.v) where item_id = p_item and step = 'main' and player_id = r.player_id;
  end loop;
  perform public.noel_soiree_post(p_sid, p_item, 'main');
end $$;

---------------------------------------------------------------------------
-- Réponses des joueurs
---------------------------------------------------------------------------

create or replace function public.noel_soiree_answer(p_token text, p_item bigint, p_step text, p_value jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; it public.noel_soiree_items; g jsonb;
  ok boolean := false; base int := 0; spd int := 0; bst int := 0; m int := 1; dt numeric; dur numeric; x2 boolean; txt text; old public.noel_soiree_answers;
  k int; pts int[] := array[12, 10, 8, 6, 4, 2]; v_t boolean := false; v_a boolean := false; v_n int; o_t boolean; o_a boolean; c_t boolean := false; c_a boolean := false;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  g := s.state -> 'game';
  if g is null or (g ->> 'item')::bigint is distinct from p_item or g ->> 'step' is distinct from p_step or coalesce((g ->> 'closed')::boolean, false) then
    return jsonb_build_object('error', 'closed'); end if;
  if g ->> 'deadline_at' is not null and clock_timestamp() > (g ->> 'deadline_at')::timestamptz + interval '1 second' then
    return jsonb_build_object('error', 'too_late'); end if;
  select * into it from public.noel_soiree_items where id = p_item and soiree_id = s.id;
  if it.id is null or it.skipped then return jsonb_build_object('error', 'closed'); end if;
  if (g ->> 'drawer')::bigint = pl.id then return jsonb_build_object('error', 'denied'); end if;
  x2 := coalesce((s.state ->> 'x2')::boolean, false) and it.game in ('stars','picto');
  m := case when x2 then 2 else 1 end;
  dur := public.noel_soiree_dur(it.game, p_step, it);
  dt := greatest(0, extract(epoch from clock_timestamp() - (g ->> 'opened_at')::timestamptz));
  select * into old from public.noel_soiree_answers where item_id = p_item and step = p_step and player_id = pl.id for update;
  txt := left(coalesce(p_value #>> '{text}', ''), 80);
  -- Morceau touché dans la liste (« Titre — Artiste ») : comparé exactement (« Belle » n'est pas « Bella »). Texte tapé à la main : les fautes sont tolérées.
  if it.game in ('blind','demi') and txt <> '' then
    if strpos(txt, ' — ') > 0 and coalesce(s.catalogue @> to_jsonb(txt), false) then
      c_t := public.noel_soiree_norm(it.secret ->> 'title') = public.noel_soiree_norm(split_part(txt, ' — ', 1));
      c_a := public.noel_soiree_has(split_part(txt, ' — ', 2), it.secret -> 'artists');
    else c_t := public.noel_soiree_has(txt, it.secret -> 'titles'); c_a := public.noel_soiree_has(txt, it.secret -> 'artists'); end if;
  end if;

  -- Blind test : texte libre, autant d'essais qu'on veut. Titre = 5, artiste = 5, chacun avec sa part de vitesse (3 et 2) : 15 au plus, comme avant.
  if it.game = 'blind' and p_step = 'main' then
    if btrim(txt) = '' then return jsonb_build_object('error', 'invalid'); end if;
    o_t := coalesce((old.value ->> 'title')::boolean, false); o_a := coalesce((old.value ->> 'artist')::boolean, false); v_n := coalesce((old.value ->> 'n')::int, 0) + 1;
    if o_t and o_a then return jsonb_build_object('error', 'taken'); end if;
    if v_n > 60 then return jsonb_build_object('error', 'throttled'); end if;
    v_t := o_t or c_t; v_a := o_a or c_a;
    base := (case when v_t then 5 else 0 end) + (case when v_a then 5 else 0 end);
    spd := coalesce((old.detail ->> 'speed')::int, 0) + (case when v_t and not o_t then round(3 * greatest(0, 1 - dt / dur))::int else 0 end)
                                                     + (case when v_a and not o_a then round(2 * greatest(0, 1 - dt / dur))::int else 0 end);
    if (g -> 'boost') @> to_jsonb(pl.id) then bst := base / 2; end if;
    insert into public.noel_soiree_answers(item_id, step, player_id, value, correct, points, detail)
      values (p_item, p_step, pl.id, jsonb_build_object('text', txt, 'title', v_t, 'artist', v_a, 'n', v_n), v_t or v_a, base + spd + bst, jsonb_build_object('base', base, 'speed', spd, 'boost', bst, 'm', 1))
    on conflict (item_id, step, player_id) do update set value = excluded.value, at = clock_timestamp(), correct = excluded.correct, points = excluded.points, detail = excluded.detail;
    update public.noel_soiree_players set last_seen = now() where id = pl.id;
    if v_t is distinct from o_t or v_a is distinct from o_a then perform public.noel_soiree_touch(s.id); end if;   -- la télé allume son badge
    return jsonb_build_object('ok', true, 'title', v_t, 'artist', v_a);   -- ce que J'AI trouvé (jamais la réponse elle-même)
  end if;

  -- Le plus proche (un nombre) et Tous pareil (quelques mots) : on peut changer d'avis jusqu'à la fermeture ; les points se calculent à la révélation
  if it.game in ('proche','pareil') and p_step = 'main' then
    if it.game = 'proche' then
      if jsonb_typeof(p_value -> 'n') is distinct from 'number' or (p_value ->> 'n')::numeric < 0 or (p_value ->> 'n')::numeric > 1000000000000 then return jsonb_build_object('error', 'invalid'); end if;
      p_value := jsonb_build_object('n', round((p_value ->> 'n')::numeric, 2));
    else
      txt := btrim(regexp_replace(left(txt, 40), '\s+', ' ', 'g'));
      if public.noel_soiree_key(txt) = '' then return jsonb_build_object('error', 'invalid'); end if;
      p_value := jsonb_build_object('text', txt);
    end if;
    insert into public.noel_soiree_answers(item_id, step, player_id, value) values (p_item, p_step, pl.id, p_value)
      on conflict (item_id, step, player_id) do update set value = excluded.value, at = clock_timestamp();
    update public.noel_soiree_players set last_seen = now() where id = pl.id;
    perform public.noel_soiree_touch(s.id);   -- la télé allume son portrait, sans dire ce qui est écrit
    return jsonb_build_object('ok', true);
  end if;
  if old.player_id is not null and (it.game <> 'picto' or old.correct) then return jsonb_build_object('error', 'taken'); end if;

  -- 0,1 seconde : une tentative par palier (ou « je passe »), chacun continue jusqu'à trouver la chanson. Titre = les points du palier ; artiste seul = la moitié,
  -- et le titre trouvé plus tard complète avec la moitié de SON palier.
  if it.game = 'demi' and p_step ~ '^p[0-5]$' then
    k := substr(p_step, 2)::int;
    if exists (select 1 from public.noel_soiree_answers where item_id = p_item and player_id = pl.id and correct) then return jsonb_build_object('error', 'taken'); end if;
    if coalesce((p_value ->> 'pass') = 'true', false) then txt := '';
    elsif btrim(txt) = '' then return jsonb_build_object('error', 'invalid');
    else v_t := c_t; v_a := c_a; end if;
    o_a := exists (select 1 from public.noel_soiree_answers where item_id = p_item and player_id = pl.id and (value ->> 'artist') = 'true');
    base := case when v_t then case when o_a then pts[k + 1] / 2 else pts[k + 1] end when v_a and not o_a then pts[k + 1] / 2 else 0 end;
    if (g -> 'boost') @> to_jsonb(pl.id) then bst := base / 2; end if;
    insert into public.noel_soiree_answers(item_id, step, player_id, value, correct, points, detail)
      values (p_item, p_step, pl.id, jsonb_build_object('text', txt, 'pass', txt = '', 'title', v_t, 'artist', v_a), v_t, base + bst, jsonb_build_object('base', base, 'speed', 0, 'boost', bst, 'm', 1));
    update public.noel_soiree_players set last_seen = now() where id = pl.id;
    perform public.noel_soiree_touch(s.id);   -- la télé colorie sa case
    return jsonb_build_object('ok', true, 'title', v_t, 'artist', v_a);
  end if;

  if it.game = 'blind' and p_step = 'bonus' then
    ok := jsonb_typeof(p_value -> 'member') = 'number' and (it.secret -> 'born') @> (p_value -> 'member');
    base := 10;
  elsif it.game = 'stars' and p_step = 'main' then
    ok := jsonb_typeof(p_value -> 'member') = 'number' and (it.secret -> 'members') @> (p_value -> 'member');
    base := 10; spd := round(5 * greatest(0, 1 - dt / 20))::int;
  elsif it.game = 'qdlf' and p_step = 'main' then
    if jsonb_typeof(p_value -> 'member') is distinct from 'number' then return jsonb_build_object('error', 'invalid'); end if;
  elsif it.game = 'picto' and p_step = 'drawing' then
    ok := public.noel_soiree_match(txt, jsonb_build_array(it.secret ->> 'word'));
    base := 10; spd := round(5 * greatest(0, 1 - dt / 50))::int;
  else return jsonb_build_object('error', 'invalid'); end if;

  ok := coalesce(ok, false);   -- une réponse mal formée est simplement fausse (jamais une erreur serveur)
  if ok and it.game in ('stars','picto') and (g -> 'boost') @> to_jsonb(pl.id) then bst := base / 2; end if;
  if not ok then base := 0; spd := 0; bst := 0; end if;
  insert into public.noel_soiree_answers(item_id, step, player_id, value, correct, points, detail)
    values (p_item, p_step, pl.id, p_value, ok, (base + spd + bst) * m, jsonb_build_object('base', base, 'speed', spd, 'boost', bst, 'm', m))
  on conflict (item_id, step, player_id) do update set value = excluded.value, at = clock_timestamp(), correct = excluded.correct, points = excluded.points, detail = excluded.detail;
  update public.noel_soiree_players set last_seen = now() where id = pl.id;
  return jsonb_build_object('ok', true);   -- jamais « juste » ou « faux » avant la révélation
end $$;

-- Le catalogue de recherche du jeu « 0,1 seconde », lu une fois par téléphone (trop gros pour l'état relu chaque seconde) ; seulement pendant ce jeu
create or replace function public.noel_soiree_catalogue(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  if (public.noel_soiree_me_player(s.id, me)).id is null then return jsonb_build_object('error', 'not_player'); end if;
  if coalesce(s.state #>> '{game,kind}', '') not in ('demi', 'blind') then return jsonb_build_object('error', 'closed'); end if;
  return jsonb_build_object('ok', true, 'list', s.catalogue);
end $$;


-- Pictionary : traits (dessinateur seul), lecture (télé et dessinateur)
create or replace function public.noel_soiree_draw(p_token text, p_item bigint, p_points jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; g jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  g := s.state -> 'game';
  if pl.id is null or (g ->> 'drawer')::bigint is distinct from pl.id or (g ->> 'item')::bigint is distinct from p_item or g ->> 'step' <> 'drawing' then
    return jsonb_build_object('error', 'denied'); end if;
  if jsonb_typeof(p_points) is distinct from 'object' or octet_length(p_points::text) > 20000
     or (select count(*) from public.noel_soiree_strokes where item_id = p_item) > 4000 then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_soiree_strokes(item_id, data) values (p_item, p_points);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_soiree_draw_undo(p_token text, p_item bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; g jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me); pl := public.noel_soiree_me_player(s.id, me); g := s.state -> 'game';
  if s.id is null or pl.id is null or (g ->> 'drawer')::bigint is distinct from pl.id or (g ->> 'item')::bigint is distinct from p_item then
    return jsonb_build_object('error', 'denied'); end if;
  insert into public.noel_soiree_strokes(item_id, data, undo) values (p_item, '{}'::jsonb, true);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_soiree_strokes(p_token text, p_item bigint, p_after bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if not me.is_admin and (pl.id is null or (s.state #>> '{game,drawer}')::bigint is distinct from pl.id) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_soiree_items where id = p_item and soiree_id = s.id) then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true, 'strokes', coalesce((select jsonb_agg(jsonb_build_object('seq', k.seq, 'data', k.data, 'undo', k.undo) order by k.seq)
    from public.noel_soiree_strokes k where k.item_id = p_item and k.seq > coalesce(p_after, 0)), '[]'::jsonb));
end $$;

create or replace function public.noel_soiree_react(p_token text, p_emoji text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_emoji not in ('👏','😂','🔥','😮','🎄') then return jsonb_build_object('error', 'invalid'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase not in ('soiree','wrapped') then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  if (select count(*) from public.noel_soiree_reacts where player_id = pl.id and at > clock_timestamp() - interval '1 second') >= 3 then
    return jsonb_build_object('error', 'throttled'); end if;
  delete from public.noel_soiree_reacts where at < now() - interval '10 minutes';
  insert into public.noel_soiree_reacts(player_id, emoji) values (pl.id, p_emoji);
  return jsonb_build_object('ok', true);
end $$;

---------------------------------------------------------------------------
-- Missions et carnet
---------------------------------------------------------------------------

create or replace function public.noel_soiree_mission_text(p_assign public.noel_soiree_assign)
returns text language sql stable security definer set search_path = public as $$
  select replace(m.text, '{cible}', coalesce((select t.label from public.noel_soiree_players t where t.id = p_assign.target_player), 'quelqu''un'))
    from public.noel_soiree_missions m where m.id = p_assign.mission_id
$$;

create or replace function public.noel_soiree_mission(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; a public.noel_soiree_assign;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  select * into a from public.noel_soiree_assign where player_id = pl.id;
  if a.player_id is null then return jsonb_build_object('ok', true, 'mission', null); end if;
  return jsonb_build_object('ok', true, 'text', public.noel_soiree_mission_text(a), 'done', a.done_at is not null, 'note', a.note,
    'level', (select level from public.noel_soiree_missions where id = a.mission_id), 'closed', coalesce((s.state ->> 'carnet_closed')::boolean, false));
end $$;

create or replace function public.noel_soiree_mission_done(p_token text, p_done boolean, p_note text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  if coalesce((s.state ->> 'carnet_closed')::boolean, false) then return jsonb_build_object('error', 'closed'); end if;
  if p_note is not null and char_length(p_note) > 140 then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_soiree_assign set done_at = case when coalesce(p_done, false) then coalesce(done_at, now()) else null end,
         note = case when coalesce(p_done, false) then nullif(btrim(coalesce(p_note, '')), '') else null end where player_id = pl.id;
  get diagnostics n = row_count;
  if n = 0 then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_soiree_carnet(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  return jsonb_build_object('ok', true, 'closed', coalesce((s.state ->> 'carnet_closed')::boolean, false),
    -- vraies missions attribuées (sauf la mienne) + leurres, ordre aléatoire STABLE par joueur
    'missions', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'text', m.public_text) order by md5(pl.id::text || ':' || m.id::text))
        from public.noel_soiree_missions m
       where m.soiree_id = s.id and (m.decoy or exists (select 1 from public.noel_soiree_assign a where a.mission_id = m.id and a.player_id <> pl.id))), '[]'::jsonb),
    'players', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'label', p.label, 'members', to_jsonb(p.members)) order by p.label)
        from public.noel_soiree_players p where p.soiree_id = s.id and p.id <> pl.id), '[]'::jsonb),
    'mine', coalesce((select jsonb_agg(jsonb_build_object('target', g.target_id, 'mission', g.mission_id)) from public.noel_soiree_guesses g where g.guesser_id = pl.id), '[]'::jsonb));
end $$;

create or replace function public.noel_soiree_guess(p_token text, p_target bigint, p_mission bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  if coalesce((s.state ->> 'carnet_closed')::boolean, false) then return jsonb_build_object('error', 'closed'); end if;
  if p_target = pl.id or not exists (select 1 from public.noel_soiree_players where id = p_target and soiree_id = s.id)
     or not exists (select 1 from public.noel_soiree_missions where id = p_mission and soiree_id = s.id) then return jsonb_build_object('error', 'invalid'); end if;
  if coalesce(p_on, false) then
    if (select count(*) from public.noel_soiree_guesses where guesser_id = pl.id and target_id = p_target) >= 2
       and not exists (select 1 from public.noel_soiree_guesses where guesser_id = pl.id and target_id = p_target and mission_id = p_mission) then
      return jsonb_build_object('error', 'limit'); end if;
    insert into public.noel_soiree_guesses(guesser_id, target_id, mission_id) values (pl.id, p_target, p_mission) on conflict do nothing;
  else
    delete from public.noel_soiree_guesses where guesser_id = pl.id and target_id = p_target and mission_id = p_mission;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Clôture du carnet : calcule les points de mission (cachés jusqu'aux révélations)
create or replace function public.noel_soiree_close_carnet(p_sid bigint)
returns void language plpgsql security definer set search_path = public as $$
declare ra record; rg record; n int; pre boolean;
begin
  select coalesce((state ->> 'preview')::boolean, false) into pre from public.noel_soirees where id = p_sid;
  if not pre then
    delete from public.noel_soiree_points where kind in ('mission','discret','carnet') and player_id in (select id from public.noel_soiree_players where soiree_id = p_sid);
    for ra in select x.* from public.noel_soiree_assign x join public.noel_soiree_players p on p.id = x.player_id where p.soiree_id = p_sid and x.done_at is not null loop
      insert into public.noel_soiree_points(player_id, delta, kind, note, hidden, reveal_player, reveal_stage) values (ra.player_id, 30, 'mission', 'mission accomplie', true, ra.player_id, 'result');
      if not exists (select 1 from public.noel_soiree_guesses q where q.target_id = ra.player_id and q.mission_id = ra.mission_id) then
        insert into public.noel_soiree_points(player_id, delta, kind, note, hidden, reveal_player, reveal_stage) values (ra.player_id, 15, 'discret', 'personne ne l''a démasqué', true, ra.player_id, 'detectives');
      end if;
    end loop;
    for rg in select q.guesser_id, q.target_id from public.noel_soiree_guesses q join public.noel_soiree_assign a on a.player_id = q.target_id and a.mission_id = q.mission_id
              join public.noel_soiree_players p on p.id = q.guesser_id where p.soiree_id = p_sid order by q.guesser_id, q.at loop
      select count(*) into n from public.noel_soiree_points where player_id = rg.guesser_id and kind = 'carnet';
      if n < 5 then
        insert into public.noel_soiree_points(player_id, delta, kind, note, hidden, reveal_player, reveal_stage) values (rg.guesser_id, 8, 'carnet', 'a démasqué', true, rg.target_id, 'detectives');
      end if;
    end loop;
  end if;
  update public.noel_soirees set state = jsonb_set(state, '{carnet_closed}', 'true'::jsonb), v = v + 1, updated_at = now() where id = p_sid;
end $$;

-- Qui a démasqué ce joueur (prénoms de joueurs) : les soupçons justes
create or replace function public.noel_soiree_detectives(p_player bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(distinct q.guesser_id), '[]'::jsonb)
    from public.noel_soiree_guesses q join public.noel_soiree_assign a on a.player_id = q.target_id and a.mission_id = q.mission_id where q.target_id = p_player
$$;

-- Titres du podium : un par joueur, tous différents (personne ne finit « juste dernier »). Les mesures viennent du registre ; le champion d'abord.
create or replace function public.noel_soiree_titles(p_sid bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare spec jsonb := '[
    ["carnet","🕵️","Meilleur enquêteur"],["discret","🥷","Agent fantôme"],["speed","⚡","Éclair du buzzer"],["picto_drawer","🎨","Picasso de la soirée"],
    ["zero1","🤯","Roi du 0,1 s"],["remontee","🔥","Remontée de la soirée"],["bonus","🎂","Mémoire des anniversaires"],["compas","📏","Compas dans l''œil"],["seul","🦄","Unique en son genre"],["answers","🎯","Le plus régulier"]]';
  generic jsonb := '[["🌟","Ambianceur"],["🎄","Esprit de Noël"],["🤝","Bon joueur"],["😄","Rayon de soleil"],["📣","Supporter n°1"],["🎁","Joyeux lutin"],["🎶","Voix de la soirée"],["🧠","Cerveau discret"],["🥳","Fête à lui tout seul"],["💚","Cœur d''or"]]';
  res jsonb := '[]'::jsonb; used bigint[] := '{}'; s jsonb; p record; champ bigint; n int := 0; k text; best bigint;
begin
  select id into champ from public.noel_soiree_players where soiree_id = p_sid order by public.noel_soiree_score(id) desc, id limit 1;
  if champ is not null then res := res || jsonb_build_array(jsonb_build_object('player', champ, 'emoji', '👑', 'title', 'Champion de la soirée')); used := used || champ; end if;
  for s in select * from jsonb_array_elements(spec) loop
    k := s ->> 0; best := null;
    select q.id into best from (
      select p2.id, case k
        when 'zero1' then (select count(*) from public.noel_soiree_answers a where a.player_id = p2.id and a.step = 'p0' and a.correct)
        when 'compas' then (select count(*) from public.noel_soiree_answers a join public.noel_soiree_items i on i.id = a.item_id where a.player_id = p2.id and i.game = 'proche' and a.posted and a.correct)
        when 'seul' then (select count(*) from public.noel_soiree_answers a join public.noel_soiree_items i on i.id = a.item_id where a.player_id = p2.id and i.game = 'pareil' and a.posted and not a.correct)
        when 'answers' then (select count(*) from public.noel_soiree_answers a where a.player_id = p2.id and a.correct)
        else (select coalesce(sum(delta), 0) from public.noel_soiree_points x where x.player_id = p2.id and x.kind = k and not x.hidden) end as v
      from public.noel_soiree_players p2 where p2.soiree_id = p_sid and not (p2.id = any(used))) q
     where q.v > 0 order by q.v desc, q.id limit 1;
    if best is not null then res := res || jsonb_build_array(jsonb_build_object('player', best, 'emoji', s ->> 1, 'title', s ->> 2)); used := used || best; end if;
  end loop;
  for p in select id from public.noel_soiree_players where soiree_id = p_sid and not (id = any(used)) order by public.noel_soiree_score(id) desc, id loop
    res := res || jsonb_build_array(jsonb_build_object('player', p.id, 'emoji', generic -> (n % 10) ->> 0, 'title', generic -> (n % 10) ->> 1)); n := n + 1;
  end loop;
  return res;
end $$;

---------------------------------------------------------------------------
-- État projeté (lecture par sondage) : télé et télécommande (administrateur), ou joueur
---------------------------------------------------------------------------

create or replace function public.noel_soiree_state(p_token text, p_v bigint default null, p_react_after bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; st jsonb; g jsonb; it public.noel_soiree_items;
  board jsonb; mine jsonb := null; rk jsonb; ahead jsonb; sol jsonb := null; res jsonb := null; v_step text; rv jsonb; reacts jsonb := '[]'::jsonb; sc int; myans jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null then return jsonb_build_object('ok', true, 'phase', 'off', 'wrapped', (public.noel_soiree_wrapped_of(me)).id is not null, 'server_now', clock_timestamp()); end if;
  if not me.is_admin then
    pl := public.noel_soiree_me_player(s.id, me);
    if pl.id is null then return jsonb_build_object('ok', true, 'phase', 'off', 'wrapped', (public.noel_soiree_wrapped_of(me)).id is not null, 'server_now', clock_timestamp()); end if;
    update public.noel_soiree_players set last_seen = now() where id = pl.id;
  end if;
  if s.phase = 'soiree' and not coalesce((s.state ->> 'carnet_closed')::boolean, false) and (s.state ->> 'carnet_close_at') is not null
     and (s.state ->> 'carnet_close_at')::timestamptz <= now() then
    perform public.noel_soiree_close_carnet(s.id);   -- fermeture automatique du carnet à l'heure choisie
    select * into s from public.noel_soirees where id = s.id;
  end if;
  if me.is_admin then
    select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'player', r.player_id, 'emoji', r.emoji) order by r.id), '[]'::jsonb) into reacts
      from public.noel_soiree_reacts r where r.id > coalesce(p_react_after, (select coalesce(max(id), 0) from public.noel_soiree_reacts)) and r.at > now() - interval '30 seconds';
  end if;
  if p_v is not null and p_v = s.v then
    return jsonb_build_object('same', true, 'v', s.v, 'server_now', clock_timestamp()) || case when me.is_admin then jsonb_build_object('reacts', reacts) else '{}'::jsonb end;
  end if;
  st := s.state; g := st -> 'game'; board := public.noel_soiree_board(s.id); v_step := g ->> 'step';
  if g is not null and (g ->> 'item') is not null then
    select * into it from public.noel_soiree_items where id = (g ->> 'item')::bigint;
    -- ce que tout le monde peut voir de l'élément (jamais le secret)
    g := g - 'boost' || jsonb_build_object('payload', it.payload);
    -- la solution seulement une fois révélée
    if v_step in ('answer','bonus_answer','found','done') or (it.game in ('stars','picto','blind') and coalesce((g ->> 'closed')::boolean, false)) then
      sol := case it.game
        when 'blind' then jsonb_build_object('title', it.secret -> 'title', 'artist', it.secret -> 'artist', 'art', it.secret -> 'art',
              'year', case when v_step in ('bonus_answer','done') then it.secret -> 'year' else null end,
              'born', case when v_step in ('bonus_answer','done') then it.secret -> 'born' else null end)
        when 'demi' then jsonb_build_object('title', it.secret -> 'title', 'artist', it.secret -> 'artist', 'art', it.secret -> 'art', 'year', it.secret -> 'year',
          'finders', (select coalesce(jsonb_agg(jsonb_build_object('player', a.player_id, 'step', a.step) order by a.step, a.at), '[]'::jsonb) from public.noel_soiree_answers a where a.item_id = it.id and a.correct),
          'pts', (select coalesce(jsonb_object_agg(q.player_id, q.n), '{}'::jsonb) from (select x.player_id, sum(x.delta) as n from public.noel_soiree_points x where x.item_id = it.id and not x.hidden group by 1) q))
        when 'stars' then jsonb_build_object('members', it.secret -> 'members')
        when 'picto' then jsonb_build_object('word', it.secret -> 'word')
        else null end;
    end if;
    if it.game = 'qdlf' and (coalesce((g ->> 'closed')::boolean, false) or v_step = 'done') then
      res := coalesce((select jsonb_object_agg(k, c) from (select value ->> 'member' as k, count(*) as c from public.noel_soiree_answers where item_id = it.id and step = 'main' group by 1) z), '{}'::jsonb);
    end if;
    -- blind test : qui a trouvé quoi (titre, artiste), sans jamais dire la réponse ; et ce que j'ai trouvé, moi
    if it.game = 'blind' and v_step in ('main','answer') then
      g := g || jsonb_build_object('finders', (select coalesce(jsonb_agg(jsonb_build_object('player', a.player_id, 'title', a.value -> 'title', 'artist', a.value -> 'artist') order by a.at), '[]'::jsonb)
        from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main' and a.correct));
      if pl.id is not null then g := g || jsonb_build_object('mine', (select a.value - 'n' from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main' and a.player_id = pl.id)); end if;
    end if;
    -- 0,1 seconde : la grille de cases (t = trouvé, a = bon artiste, x = raté, p = passé), sans un mot de ce qui a été tapé ; combien doivent encore jouer ce palier ; mes essais à moi
    if it.game = 'demi' then
      g := g || jsonb_build_object('grid', (select coalesce(jsonb_object_agg(q.player_id, q.c), '{}'::jsonb) from (select a.player_id, jsonb_object_agg(a.step,
            case when a.correct then 't' when (a.value ->> 'artist') = 'true' then 'a' when (a.value ->> 'pass') = 'true' then 'p' else 'x' end) as c
            from public.noel_soiree_answers a where a.item_id = it.id and a.step ~ '^p[0-5]$' group by a.player_id) q),
        'left', (select count(*) from public.noel_soiree_players p where p.soiree_id = s.id and p.active and p.last_seen > now() - interval '90 seconds'
            and not exists (select 1 from public.noel_soiree_answers a where a.item_id = it.id and a.player_id = p.id and (a.correct or a.step = v_step))));
      if pl.id is not null then g := g || jsonb_build_object('mine', (select coalesce(jsonb_object_agg(a.step, a.value), '{}'::jsonb) from public.noel_soiree_answers a
            where a.item_id = it.id and a.step ~ '^p[0-5]$' and a.player_id = pl.id)); end if;
    end if;
    -- Le plus proche, Tous pareil : qui a répondu (jamais quoi), combien manquent, ma réponse à moi ; à la révélation, les réponses et les points
    if it.game in ('proche','pareil') then
      if v_step = 'main' then
        g := g || jsonb_build_object('in', (select coalesce(jsonb_agg(a.player_id order by a.player_id), '[]'::jsonb) from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main'),
          'left', (select count(*) from public.noel_soiree_players p where p.soiree_id = s.id and p.active and p.last_seen > now() - interval '90 seconds'
              and not exists (select 1 from public.noel_soiree_answers a where a.item_id = it.id and a.player_id = p.id)));
      else
        g := g || jsonb_build_object('pts', (select coalesce(jsonb_object_agg(q.player_id, q.n), '{}'::jsonb) from (select x.player_id, sum(x.delta) as n from public.noel_soiree_points x where x.item_id = it.id group by 1) q));
        if it.game = 'proche' then
          sol := jsonb_build_object('answer', it.secret -> 'answer', 'fact', it.secret -> 'fact',
            'rows', (select coalesce(jsonb_agg(jsonb_build_object('player', a.player_id, 'n', a.value -> 'n', 'rank', a.detail -> 'rank') order by (a.value ->> 'n')::numeric, a.at), '[]'::jsonb) from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main'));
        else   -- un mot caché par l'animateur ne part ni à la télé ni sur les téléphones
          g := jsonb_set(g, '{groups}', coalesce((select jsonb_agg(case when (e ->> 'hide') = 'true' then e - 'k' - 'label' else e - 'k' end order by o) from jsonb_array_elements(g -> 'groups') with ordinality t(e, o)), '[]'::jsonb));
        end if;
      end if;
      if pl.id is not null then g := g || jsonb_build_object('mine', (select a.value || jsonb_build_object('rank', a.detail -> 'rank') from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main' and a.player_id = pl.id)); end if;
    end if;
    if sol is not null then g := g || jsonb_build_object('solution', sol); end if;
    if res is not null then g := g || jsonb_build_object('results', res); end if;
    -- télé et joueurs : les infos de lecture audio (jamais la réponse)
    if me.is_admin and it.game in ('blind','demi') then
      g := g || jsonb_build_object('media', jsonb_build_object('file', it.secret -> 'file', 'start', it.secret -> 'start', 'len', it.secret -> 'len', 'offset', it.secret -> 'offset', 'bips', it.secret -> 'bips'));
    end if;
    -- le mot du Pictionary : au dessinateur seulement (ni à la télé, ni aux autres)
    if it.game = 'picto' and pl.id is not null and (g ->> 'drawer')::bigint = pl.id then g := g || jsonb_build_object('word', it.secret -> 'word'); end if;
    if pl.id is not null then
      select to_jsonb(a.step) into myans from public.noel_soiree_answers a where a.item_id = it.id and a.step = v_step and a.player_id = pl.id;
      g := g || jsonb_build_object('answered', myans is not null);
      if sol is not null or v_step in ('answer','bonus_answer') then g := g || jsonb_build_object('my_points', (select coalesce(sum(x.delta), 0) from public.noel_soiree_points x where x.player_id = pl.id and x.item_id = it.id)); end if;
    end if;
  end if;
  rv := st -> 'reveal';
  if rv is not null and (rv ->> 'player') is not null then
    declare a public.noel_soiree_assign; rp bigint := (rv ->> 'player')::bigint; stg text := rv ->> 'stage';
    begin
      select * into a from public.noel_soiree_assign where player_id = rp;
      rv := rv || jsonb_build_object('label', (select label from public.noel_soiree_players where id = rp), 'members', (select to_jsonb(members) from public.noel_soiree_players where id = rp));
      if a.player_id is not null then
        rv := rv || jsonb_build_object('mission', public.noel_soiree_mission_text(a));
        if stg in ('result','detectives') then rv := rv || jsonb_build_object('done', a.done_at is not null, 'note', a.note); end if;
        if stg = 'detectives' then rv := rv || jsonb_build_object('detectives', public.noel_soiree_detectives(rp)); end if;
      end if;
    end;
  end if;
  st := st - 'game' - 'reveal' - 'preview';
  if g is not null then st := st || jsonb_build_object('game', g); end if;
  if rv is not null then st := st || jsonb_build_object('reveal', rv); end if;
  if pl.id is not null then
    select to_jsonb(b) into mine from jsonb_array_elements(board) b where (b ->> 'player')::bigint = pl.id;
    select b into ahead from jsonb_array_elements(board) b where (b ->> 'rank')::int < (mine ->> 'rank')::int order by (b ->> 'rank')::int desc, (b ->> 'player')::bigint limit 1;
    sc := (mine ->> 'score')::int;
    mine := jsonb_build_object('player', pl.id, 'label', pl.label, 'score', sc, 'rank', (mine ->> 'rank')::int, 'flame', public.noel_soiree_flame(pl.id),
      'gap', case when ahead is null then null else (ahead ->> 'score')::int - sc end, 'ahead', ahead ->> 'label',
      'boost', coalesce((s.state #> '{game,boost}') @> to_jsonb(pl.id), false));
  end if;
  if s.state ->> 'screen' = 'podium' then st := st || jsonb_build_object('titles', public.noel_soiree_titles(s.id)); end if;
  return jsonb_build_object('ok', true, 'v', s.v, 'phase', s.phase, 'group', s.group_id, 'server_now', clock_timestamp(), 'state', st, 'board', board,
    'me', mine, 'admin', me.is_admin, 'reacts', reacts, 'teaser_at', s.teaser_at, 'missions_done', (select count(*) from public.noel_soiree_assign a join public.noel_soiree_players p on p.id = a.player_id where p.soiree_id = s.id and a.done_at is not null),
    'guesses', (select count(*) from public.noel_soiree_guesses q join public.noel_soiree_players p on p.id = q.guesser_id where p.soiree_id = s.id));
end $$;

---------------------------------------------------------------------------
-- Administrateur : contenu, phases, télécommande
---------------------------------------------------------------------------

-- Une personne du contenu : « #12 » (son numéro), son identifiant, ou son prénom affiché s'il est seul à le porter dans le groupe
create or replace function public.noel_soiree_who(p_group bigint, p_key text)
returns bigint language sql stable security definer set search_path = public as $$
  select coalesce(
    (select m.id from public.noel_members m join public.noel_group_members gm on gm.member_id = m.id and gm.group_id = p_group where p_key ~ '^#[0-9]{1,9}$' and m.id::text = substr(p_key, 2) and m.removed_at is null),
    (select m.id from public.noel_members m where p_key !~ '^#' and m.login = public.noel_login_key(p_key) and m.removed_at is null),
    (select min(m.id) from public.noel_members m join public.noel_group_members gm on gm.member_id = m.id and gm.group_id = p_group
      where p_key !~ '^#' and public.noel_login_key(m.name) = public.noel_login_key(p_key) and m.removed_at is null having count(*) = 1))
$$;
revoke all on function public.noel_soiree_who(bigint, text) from public, anon, authenticated;

create or replace function public.noel_soiree_setup(p_token text, p_group bigint, p_content jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; x jsonb; y jsonb; v_ids bigint[]; lg text; mid bigint; pid bigint; i int; n int;
  problems jsonb := '[]'::jsonb; unknown jsonb := '[]'::jsonb; pgm jsonb := '[]'::jsonb; suggest jsonb := '[]'::jsonb; mem bigint[]; d text;
  titles jsonb := '{"blind":"Blind test","demi":"0,1 seconde","repas":"Le repas","stars":"Cette star est née le même jour que…","qdlf":"Qui dans la famille… ?","proche":"Le plus proche","pareil":"Tous pareil","reveal":"Révélations des missions","cadeaux":"Les cadeaux","wrapped":"Le Wrapped"}';
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_groups where id = p_group) or jsonb_typeof(p_content) is distinct from 'object' then return jsonb_build_object('error', 'invalid'); end if;
  -- mauvais groupe choisi : aucun joueur du fichier n'y est ; rien n'est touché
  if jsonb_array_length(coalesce(p_content -> 'players', '[]'::jsonb)) > 0 and not exists (select 1 from jsonb_array_elements(p_content -> 'players') pp, jsonb_array_elements_text(coalesce(pp -> 'members', '[]'::jsonb)) mm where public.noel_soiree_who(p_group, mm) is not null) then
    return jsonb_build_object('error', 'nobody'); end if;
  insert into public.noel_soirees(group_id) values (p_group) on conflict (group_id) do nothing;
  select * into s from public.noel_soirees where group_id = p_group;
  if exists (select 1 from public.noel_soiree_answers a join public.noel_soiree_items i on i.id = a.item_id where i.soiree_id = s.id) and s.phase = 'soiree' then
    return jsonb_build_object('error', 'closed'); end if;
  delete from public.noel_soiree_items where soiree_id = s.id;
  delete from public.noel_soiree_missions where soiree_id = s.id;
  delete from public.noel_soiree_players where soiree_id = s.id;
  if p_content ->> 'opens_at' is not null then update public.noel_groups set opens_at = (p_content ->> 'opens_at')::timestamptz where id = p_group; end if;
  -- joueurs
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'players', '[]'::jsonb)) loop
    v_ids := '{}';
    for y in select * from jsonb_array_elements(coalesce(x -> 'members', '[]'::jsonb)) loop
      mid := public.noel_soiree_who(p_group, y #>> '{}');
      if mid is null then unknown := unknown || to_jsonb(y #>> '{}'); else v_ids := v_ids || mid; end if;
    end loop;
    if cardinality(v_ids) = 0 then continue; end if;
    if exists (select 1 from public.noel_soiree_players where soiree_id = s.id and members && v_ids) then problems := problems || to_jsonb('compte déjà joueur : ' || (x ->> 'label')); continue; end if;
    lg := coalesce((p_content -> 'levels' ->> (select login from public.noel_members where id = v_ids[1])), 'moyen');
    insert into public.noel_soiree_players(soiree_id, label, members, level) values (s.id, left(coalesce(x ->> 'label', 'Joueur'), 60), v_ids, case when lg in ('facile','moyen','difficile') then lg else 'moyen' end);
  end loop;
  -- éléments
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'blind', '[]'::jsonb)) loop
    i := i + 1;
    if public.noel_soiree_norm(x ->> 'title') = '' or public.noel_soiree_norm(x ->> 'artist') = '' or coalesce(x ->> 'file', '') = '' then problems := problems || to_jsonb('blind ' || i || ' : il manque le titre, l''artiste ou le morceau'); continue; end if;
    -- un fichier de l'ordinateur de la télé, ou un extrait officiel d'Apple Music (seule adresse que la télé a le droit de lire)
    if x ->> 'file' ~ '^[a-z]+:' and x ->> 'file' !~ '^https://audio-ssl\.itunes\.apple\.com/' then problems := problems || to_jsonb('blind ' || i || ' : adresse du morceau refusée'); continue; end if;
    insert into public.noel_soiree_items(soiree_id, game, ord, payload, secret) values (s.id, 'blind', i, '{}'::jsonb,
      jsonb_build_object('titles', jsonb_build_array(x -> 'title') || coalesce(x -> 'titles', '[]'::jsonb), 'artists', jsonb_build_array(x -> 'artist') || coalesce(x -> 'artists', '[]'::jsonb),
        'art', case when x ->> 'art' ~ '^https://[a-z0-9-]+\.mzstatic\.com/' then x -> 'art' end, 'year', x -> 'year', 'born', (select coalesce(jsonb_agg(w.id), '[]'::jsonb) from (select distinct public.noel_soiree_who(p_group, b) as id from jsonb_array_elements_text(coalesce(x -> 'born', '[]'::jsonb)) b) w where w.id is not null),
        'file', x -> 'file', 'start', coalesce(x -> 'start', '0'::jsonb), 'len', coalesce(x -> 'len', '30'::jsonb), 'title', x -> 'title', 'artist', x -> 'artist',
        -- les moments où le titre est chanté ([[début, fin], …] en secondes) : la télé coupe le son et fait « bip » pendant l'écoute
        'bips', case when jsonb_typeof(x -> 'bips') = 'array' then x -> 'bips' else '[]'::jsonb end));
  end loop;
  -- chacun a au moins une chanson de son année de naissance
  if exists (select 1 from public.noel_soiree_items where soiree_id = s.id and game = 'blind') then
    for d in select m.name from public.noel_soiree_players p join public.noel_members m on m.id = any(p.members) where p.soiree_id = s.id
        and not exists (select 1 from public.noel_soiree_items b where b.soiree_id = s.id and b.game = 'blind' and (b.secret -> 'born') @> to_jsonb(m.id)) order by m.name loop
      problems := problems || to_jsonb('blind : pas de chanson de naissance pour ' || d); end loop;
  end if;
  -- le grand catalogue où l'on cherche en tapant (blind test et 0,1 seconde) : tous les morceaux des deux jeux et les leurres, sans dire lesquels vont passer
  suggest := coalesce((select jsonb_agg(distinct t) from (select (e ->> 'title') || ' — ' || (e ->> 'artist') as t from jsonb_array_elements(coalesce(p_content -> 'demi', '[]'::jsonb) || coalesce(p_content -> 'blind', '[]'::jsonb)) e
                union select e #>> '{}' from jsonb_array_elements(coalesce(p_content -> 'suggest_decoys', '[]'::jsonb)) e) q where t is not null), '[]'::jsonb);
  update public.noel_soirees set catalogue = suggest where id = s.id;
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'demi', '[]'::jsonb)) loop
    i := i + 1;
    if public.noel_soiree_norm(x ->> 'title') = '' or public.noel_soiree_norm(x ->> 'artist') = '' or coalesce(x ->> 'file', '') = '' then problems := problems || to_jsonb('0,1 seconde ' || i || ' : il manque le titre, l''artiste ou le morceau'); continue; end if;
    if x ->> 'file' ~ '^[a-z]+:' and x ->> 'file' !~ '^https://audio-ssl\.itunes\.apple\.com/' then problems := problems || to_jsonb('0,1 seconde ' || i || ' : adresse du morceau refusée'); continue; end if;
    insert into public.noel_soiree_items(soiree_id, game, ord, payload, secret) values (s.id, 'demi', i, '{}'::jsonb,
      jsonb_build_object('file', x -> 'file', 'offset', x -> 'offset', 'start', coalesce(x -> 'start', '0'::jsonb), 'title', x -> 'title', 'artist', x -> 'artist', 'year', x -> 'year',
        'art', case when x ->> 'art' ~ '^https://[a-z0-9-]+\.mzstatic\.com/' then x -> 'art' end,
        'titles', jsonb_build_array(x -> 'title') || coalesce(x -> 'titles', '[]'::jsonb), 'artists', jsonb_build_array(x -> 'artist') || coalesce(x -> 'artists', '[]'::jsonb)));
  end loop;
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'stars', '[]'::jsonb)) loop
    i := i + 1; d := x ->> 'date'; mem := '{}';
    select coalesce(array_agg(distinct m.id), '{}') into mem from public.noel_members m
      where m.removed_at is null and ((d ~ '^[0-9]{2}-[0-9]{2}$' and m.birth_month = substr(d, 1, 2)::int and m.birth_day = substr(d, 4, 2)::int) or m.login = public.noel_login_key(x ->> 'for'));
    if cardinality(mem) = 0 then problems := problems || to_jsonb('stars ' || i || ' : personne n''est née ce jour-là'); continue; end if;
    insert into public.noel_soiree_items(soiree_id, game, ord, payload, secret) values (s.id, 'stars', i,
      jsonb_build_object('name', x ->> 'name', 'clues', coalesce(x -> 'clues', '[]'::jsonb), 'date_fr', case when coalesce((x ->> 'show_date')::boolean, false) then x ->> 'date_fr' end, 'show_date', coalesce((x ->> 'show_date')::boolean, false)),
      jsonb_build_object('members', to_jsonb(mem)));
  end loop;
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'qdlf', '[]'::jsonb)) loop
    i := i + 1; insert into public.noel_soiree_items(soiree_id, game, ord, payload) values (s.id, 'qdlf', i, jsonb_build_object('text', x #>> '{}')); end loop;
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'proche', '[]'::jsonb)) loop
    i := i + 1;
    if btrim(coalesce(x ->> 'q', '')) = '' or jsonb_typeof(x -> 'answer') is distinct from 'number' then problems := problems || to_jsonb('le plus proche ' || i || ' : il manque la question ou le nombre'); continue; end if;
    insert into public.noel_soiree_items(soiree_id, game, ord, payload, secret) values (s.id, 'proche', i, jsonb_build_object('text', x ->> 'q', 'unit', coalesce(x ->> 'unit', ''), 'year', coalesce((x ->> 'year')::boolean, false)),
      jsonb_build_object('answer', x -> 'answer', 'fact', x -> 'fact')); end loop;
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'pareil', '[]'::jsonb)) loop
    i := i + 1;
    if btrim(coalesce(x ->> 'q', '')) = '' then problems := problems || to_jsonb('tous pareil ' || i || ' : il manque la question'); continue; end if;
    insert into public.noel_soiree_items(soiree_id, game, ord, payload, secret) values (s.id, 'pareil', i, jsonb_build_object('text', x ->> 'q',
      'choices', coalesce((select jsonb_agg(e -> 0 order by public.noel_soiree_norm(e ->> 0)) from jsonb_array_elements(x -> 'groups') e where e ->> 0 is not null), '[]'::jsonb)),   -- à toucher, par ordre alphabétique (aucun n'est « le bon ») ; les synonymes restent secrets
      jsonb_build_object('groups', coalesce(x -> 'groups', '[]'::jsonb))); end loop;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'missions', '[]'::jsonb)) loop
    insert into public.noel_soiree_missions(soiree_id, text, public_text, level, decoy) values (s.id, x ->> 'text', coalesce(x ->> 'public', x ->> 'text'),
      case when x ->> 'level' in ('facile','moyen','difficile') then x ->> 'level' else 'moyen' end, coalesce((x ->> 'decoy')::boolean, false));
  end loop;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'program', '[]'::jsonb)) loop
    if x ->> 'key' = 'picto' then continue; end if;   -- Pictionary retiré (choix de Dorian, 24 décembre 2026)
    pgm := pgm || jsonb_build_array(jsonb_build_object('key', x ->> 'key', 'title', coalesce(titles ->> (x ->> 'key'), x ->> 'key'), 'at', x -> 'at', 'x2', coalesce((x ->> 'x2')::boolean, false), 'done', false, 'skipped', false));
  end loop;
  -- contrôles de préparation (cahier 7.1) : missions en nombre suffisant, par niveau, avec une cible possible
  select count(*) into n from public.noel_soiree_players where soiree_id = s.id;
  if (select count(*) from public.noel_soiree_missions where soiree_id = s.id and not decoy) < n then problems := problems || to_jsonb('moins de missions que de joueurs'::text); end if;
  for lg in select distinct level from public.noel_soiree_players where soiree_id = s.id loop
    if (select count(*) from public.noel_soiree_missions where soiree_id = s.id and not decoy and level = lg) < (select count(*) from public.noel_soiree_players where soiree_id = s.id and level = lg) then
      problems := problems || to_jsonb('niveau ' || lg || ' : pas assez de missions (une d''un autre niveau sera donnée)'); end if;
  end loop;
  if n < 2 and exists (select 1 from public.noel_soiree_missions where soiree_id = s.id and text like '%{cible}%') then problems := problems || to_jsonb('missions avec {cible} mais moins de 2 joueurs'::text); end if;
  if (select count(*) from public.noel_soiree_missions where soiree_id = s.id and decoy) < 4 then problems := problems || to_jsonb('moins de 4 leurres pour le carnet'::text); end if;
  update public.noel_soirees set state = jsonb_build_object('screen', 'antenne', 'vol', 'doux', 'program', pgm, 'carnet_closed', false, 'x2', false,
      'ambiance', coalesce(p_content -> 'ambiance', '[]'::jsonb)), v = v + 1, updated_at = now() where id = s.id;
  return jsonb_build_object('ok', true, 'soiree', s.id, 'problems', problems, 'unknown', unknown,
    'players', (select count(*) from public.noel_soiree_players where soiree_id = s.id), 'items', (select count(*) from public.noel_soiree_items where soiree_id = s.id),
    'missions', (select count(*) from public.noel_soiree_missions where soiree_id = s.id),
    'files', coalesce((select jsonb_agg(distinct secret ->> 'file') from public.noel_soiree_items where soiree_id = s.id and secret ->> 'file' is not null), '[]'::jsonb));
end $$;

create or replace function public.noel_soiree_phase(p_token text, p_group bigint, p_phase text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  if p_phase not in ('off','teaser','soiree','wrapped') then return jsonb_build_object('error', 'invalid'); end if;
  select * into s from public.noel_soirees where group_id = p_group;
  if s.id is null then
    if not exists (select 1 from public.noel_groups where id = p_group) then return jsonb_build_object('error', 'invalid'); end if;
    insert into public.noel_soirees(group_id, state) values (p_group, jsonb_build_object('screen', 'antenne', 'vol', 'doux', 'program', '[]'::jsonb, 'carnet_closed', false, 'x2', false)) returning * into s;
  end if;
  update public.noel_soirees set phase = p_phase, v = v + 1, updated_at = now(), teaser_at = case when p_phase = 'teaser' then coalesce(teaser_at, now()) else teaser_at end where id = s.id;
  return jsonb_build_object('ok', true, 'phase', p_phase);
end $$;

-- Prochaine étape d'un jeu (révèle ce qui doit l'être) ; renvoie le nouvel état de l'étape
create or replace function public.noel_soiree_advance(p_sid bigint)
returns text language plpgsql security definer set search_path = public as $$
declare s public.noel_soirees; g jsonb; it public.noel_soiree_items; st text; k int; found boolean; nxt text; fin boolean := false;
begin
  select * into s from public.noel_soirees where id = p_sid;
  g := s.state -> 'game';
  if g is null or (g ->> 'item') is null then return 'none'; end if;
  select * into it from public.noel_soiree_items where id = (g ->> 'item')::bigint;
  st := g ->> 'step';
  if it.game = 'blind' then
    if st = 'main' then perform public.noel_soiree_post(p_sid, it.id, 'main'); perform public.noel_soiree_patch(p_sid, '{game}', g || jsonb_build_object('step', 'answer', 'closed', true)); nxt := 'answer';
    elsif st = 'answer' and jsonb_array_length(it.secret -> 'born') > 0 then perform public.noel_soiree_open_step(p_sid, it, 'bonus'); nxt := 'bonus';
    elsif st = 'bonus' then perform public.noel_soiree_post(p_sid, it.id, 'bonus'); perform public.noel_soiree_patch(p_sid, '{game}', g || jsonb_build_object('step', 'bonus_answer', 'closed', true)); nxt := 'bonus_answer';
    else fin := true; end if;
  elsif it.game = 'demi' then
    -- palier suivant ; la chanson est révélée après le dernier palier, ou dès que tous ceux qui jouent ont trouvé (les points de tous les paliers sont écrits à ce moment-là)
    if st ~ '^p[0-5]$' then
      k := substr(st, 2)::int;
      found := exists (select 1 from public.noel_soiree_answers where item_id = it.id and correct)
        and not exists (select 1 from public.noel_soiree_players p where p.soiree_id = p_sid and p.active and p.last_seen > now() - interval '90 seconds'
              and not exists (select 1 from public.noel_soiree_answers a where a.item_id = it.id and a.player_id = p.id and a.correct));
      if found or k >= 5 or coalesce((g ->> 'reveal')::boolean, false) then
        for k in 0 .. 5 loop perform public.noel_soiree_post(p_sid, it.id, 'p' || k); end loop;
        perform public.noel_soiree_patch(p_sid, '{game}', (g - 'reveal') || jsonb_build_object('step', 'answer', 'closed', true)); nxt := 'answer';
      else perform public.noel_soiree_open_step(p_sid, it, 'p' || (k + 1), jsonb_build_object('replays', 0, 'replay_at', null)); nxt := 'p' || (k + 1); end if;
    else fin := true; end if;
  elsif it.game in ('stars','qdlf') then
    if st = 'main' then
      perform public.noel_soiree_post(p_sid, it.id, 'main');
      perform public.noel_soiree_patch(p_sid, '{game}', g || jsonb_build_object('step', 'answer', 'closed', true)); nxt := 'answer';
    else fin := true; end if;
  elsif it.game in ('proche','pareil') then
    if st = 'main' then
      if it.game = 'pareil' then perform public.noel_soiree_patch(p_sid, '{game}', g || jsonb_build_object('groups', public.noel_soiree_groups(it.id))); end if;
      perform public.noel_soiree_score_late(p_sid, it.id);
      select state -> 'game' into g from public.noel_soirees where id = p_sid;
      perform public.noel_soiree_patch(p_sid, '{game}', g || jsonb_build_object('step', 'answer', 'closed', true)); nxt := 'answer';
    else fin := true; end if;
  elsif it.game = 'picto' then
    if st = 'drawing' then
      perform public.noel_soiree_post(p_sid, it.id, 'drawing');
      perform public.noel_soiree_patch(p_sid, '{game}', g || jsonb_build_object('step', 'answer', 'closed', true)); nxt := 'answer';
    else fin := true; end if;
  end if;
  if fin then
    update public.noel_soiree_items set done_at = coalesce(done_at, now()) where id = it.id;
    perform public.noel_soiree_patch(p_sid, '{screen}', '"classement"');
    perform public.noel_soiree_unset(p_sid, 'game');
    if not exists (select 1 from public.noel_soiree_items where soiree_id = p_sid and game = it.game and done_at is null and not skipped) then
      update public.noel_soirees set state = jsonb_set(state, '{program}', coalesce((select jsonb_agg(case when e ->> 'key' = it.game then e || '{"done":true}' else e end order by o)
        from jsonb_array_elements(state -> 'program') with ordinality t(e, o)), '[]'::jsonb)) where id = p_sid;
    end if;
    return 'done';
  end if;
  return nxt;
end $$;

-- Le programme : une partie est faite, ou pas
create or replace function public.noel_soiree_mark(p_sid bigint, p_key text, p_done boolean)
returns void language sql security definer set search_path = public as $$
  update public.noel_soirees set state = jsonb_set(state, '{program}', coalesce((select jsonb_agg(case when e ->> 'key' = p_key then e || jsonb_build_object('done', p_done) else e end order by o)
    from jsonb_array_elements(state -> 'program') with ordinality t(e, o)), '[]'::jsonb)) where id = p_sid and jsonb_typeof(state -> 'program') = 'array';
$$;

create or replace function public.noel_soiree_control(p_token text, p_group bigint, p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; it public.noel_soiree_items; g jsonb; a jsonb := coalesce(p_args, '{}'::jsonb);
  r text; sid bigint; pid bigint; ordj jsonb; idx int; stg text; drawer bigint; v_step text; extra jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  select * into s from public.noel_soirees where group_id = p_group;
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  sid := s.id; g := s.state -> 'game';
  if p_action in ('next', 'prev') and s.state ->> 'screen' = 'wrapped' then   -- Wrapped : « Suivant » / « Précédent » changent de scène
    perform public.noel_soiree_patch(sid, '{wrapped_scene}', to_jsonb(greatest(0, coalesce((s.state ->> 'wrapped_scene')::int, 0) + case when p_action = 'next' then 1 else -1 end)));
    return jsonb_build_object('ok', true, 'step', 'scene');
  end if;
  case p_action
  when 'screen' then
    if coalesce(a ->> 'screen', '') not in ('antenne','repas','transition','classement','podium','wrapped','attente') then return jsonb_build_object('error', 'invalid'); end if;
    if a ->> 'screen' = 'attente' then   -- écrans d'attente ; « mins » : compte à rebours de la pause (sans : pas de fin annoncée)
      if coalesce(a ->> 'k', '') not in ('debut','pause','cadeaux','fin','noir') or (a ->> 'mins') is not null and (a ->> 'mins') !~ '^\d{1,3}$' then return jsonb_build_object('error', 'invalid'); end if;
      perform public.noel_soiree_patch(sid, '{wait}', jsonb_build_object('k', a ->> 'k', 'until', case when (a ->> 'mins')::int > 0 then clock_timestamp() + make_interval(mins => (a ->> 'mins')::int) end));
    end if;
    if (a ->> 'key') is not null then   -- annonce d'un jeu précis (sinon : le prochain du programme)
      if a ->> 'screen' <> 'transition' or a ->> 'key' not in ('blind','demi','stars','qdlf','proche','pareil','reveal') then return jsonb_build_object('error', 'invalid'); end if;
      perform public.noel_soiree_patch(sid, '{next}', to_jsonb(a ->> 'key'));
    else perform public.noel_soiree_unset(sid, 'next'); end if;
    if a ->> 'screen' = 'repas' then perform public.noel_soiree_mark(sid, 'repas', true); end if;
    perform public.noel_soiree_patch(sid, '{screen}', to_jsonb(a ->> 'screen'));
    if g is not null then perform public.noel_soiree_unset(sid, 'game'); end if;   -- on quitte la question : elle n'est pas perdue, elle reviendra
  when 'vol' then
    if a ->> 'vol' not in ('muet','doux','normal') then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{vol}', to_jsonb(a ->> 'vol'));
  when 'x2' then perform public.noel_soiree_patch(sid, '{x2}', to_jsonb(coalesce((a ->> 'on')::boolean, false)));
  when 'preview' then perform public.noel_soiree_patch(sid, '{preview}', to_jsonb(coalesce((a ->> 'on')::boolean, false)));
  when 'active' then
    update public.noel_soiree_players set active = coalesce((a ->> 'on')::boolean, true) where id = (a ->> 'player')::bigint and soiree_id = sid; perform public.noel_soiree_touch(sid);
  when 'program' then
    if jsonb_typeof(a -> 'program') is distinct from 'array' then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{program}', a -> 'program');
  when 'skip_game' then
    perform public.noel_soiree_patch(sid, '{program}', coalesce((select jsonb_agg(case when e ->> 'key' = a ->> 'key' then e || jsonb_build_object('skipped', coalesce((a ->> 'on')::boolean, true)) else e end order by o)
      from jsonb_array_elements(s.state -> 'program') with ordinality t(e, o)), '[]'::jsonb));
  when 'done_game' then
    perform public.noel_soiree_patch(sid, '{program}', coalesce((select jsonb_agg(case when e ->> 'key' = a ->> 'key' then e || '{"done":true}' else e end order by o)
      from jsonb_array_elements(s.state -> 'program') with ordinality t(e, o)), '[]'::jsonb));
  when 'open' then
    -- ouvre un élément (a.item) ou le prochain non fait du jeu a.game ; Pictionary : dessinateur a.drawer ou tiré parmi ceux qui n'ont pas dessiné
    if (a ->> 'item') is not null then select * into it from public.noel_soiree_items where id = (a ->> 'item')::bigint and soiree_id = sid;
    else select * into it from public.noel_soiree_items where soiree_id = sid and game = a ->> 'game' and done_at is null and not skipped order by ord limit 1; end if;
    if it.id is null then return jsonb_build_object('error', 'invalid'); end if;
    v_step := case it.game when 'picto' then 'drawing' else case when it.game = 'demi' then 'p0' else 'main' end end;
    extra := jsonb_build_object('boost', public.noel_soiree_boosted(sid), 'replays', 0, 'replay_at', null, 'found', false, 'drawer', null, 'groups', '[]'::jsonb);
    if it.game = 'picto' then
      drawer := (a ->> 'drawer')::bigint;
      if drawer is null then
        select p.id into drawer from public.noel_soiree_players p where p.soiree_id = sid and p.active
           and not exists (select 1 from public.noel_soiree_items i2 where i2.soiree_id = sid and i2.game = 'picto' and i2.done_at is not null and (i2.secret ->> 'drawer') = p.id::text)
         order by random() limit 1;
        if drawer is null then select p.id into drawer from public.noel_soiree_players p where p.soiree_id = sid and p.active order by random() limit 1; end if;
      end if;
      update public.noel_soiree_items set secret = secret || jsonb_build_object('drawer', drawer) where id = it.id;
      delete from public.noel_soiree_strokes where item_id = it.id;
      extra := extra || jsonb_build_object('drawer', drawer, 'drawer_label', (select label from public.noel_soiree_players where id = drawer));
    end if;
    -- le programme suit tout seul : on commence un autre jeu, le précédent est fini (il reste jouable)
    if (s.state ->> 'last') is distinct from it.game then
      if (s.state ->> 'last') is not null then perform public.noel_soiree_mark(sid, s.state ->> 'last', true); end if;
      perform public.noel_soiree_mark(sid, it.game, false); perform public.noel_soiree_patch(sid, '{last}', to_jsonb(it.game));
    end if;
    perform public.noel_soiree_unset(sid, 'next');
    perform public.noel_soiree_patch(sid, '{screen}', '"game"');
    perform public.noel_soiree_open_step(sid, it, v_step, extra);
    if it.game <> 'picto' and (select (e ->> 'x2')::boolean from jsonb_array_elements(s.state -> 'program') e where e ->> 'key' = it.game limit 1) is not null then
      perform public.noel_soiree_patch(sid, '{x2}', to_jsonb(coalesce((select (e ->> 'x2')::boolean from jsonb_array_elements(s.state -> 'program') e where e ->> 'key' = it.game limit 1), false)));
    elsif it.game = 'picto' then
      perform public.noel_soiree_patch(sid, '{x2}', to_jsonb(coalesce((select (e ->> 'x2')::boolean from jsonb_array_elements(s.state -> 'program') e where e ->> 'key' = 'picto' limit 1), false)));
    end if;
  when 'next' then
    perform 1 from public.noel_soirees where id = sid for update; select state -> 'game' into g from public.noel_soirees where id = sid;
    -- la télé fait avancer « 0,1 seconde » toute seule : elle dit quel palier elle quitte, pour ne jamais avancer deux fois
    if (a ->> 'step') is not null and ((a ->> 'step') is distinct from (g ->> 'step') or (a ->> 'item') is distinct from (g ->> 'item')) then return jsonb_build_object('error', 'closed'); end if;
    r := public.noel_soiree_advance(sid);
    -- Blind test et 0,1 seconde : le morceau suivant s'enchaîne tout seul, avec le classement tous les 5 morceaux (« chain », envoyé par la télécommande)
    if r = 'done' and g ->> 'kind' in ('blind','demi','proche','pareil') and coalesce((a ->> 'chain')::boolean, false)
       and (select count(*) from public.noel_soiree_items where soiree_id = sid and game = g ->> 'kind' and done_at is not null and not skipped) % 5 <> 0 then
      select * into it from public.noel_soiree_items where soiree_id = sid and game = g ->> 'kind' and done_at is null and not skipped order by ord limit 1;
      if it.id is not null then
        perform public.noel_soiree_patch(sid, '{screen}', '"game"');
        r := case it.game when 'demi' then 'p0' else 'main' end;
        perform public.noel_soiree_open_step(sid, it, r, jsonb_build_object('boost', public.noel_soiree_boosted(sid), 'replays', 0, 'replay_at', null, 'found', false, 'drawer', null, 'groups', '[]'::jsonb));
      end if;
    end if;
    return jsonb_build_object('ok', true, 'step', r);
  when 'skip_item' then
    update public.noel_soiree_items set skipped = true, done_at = coalesce(done_at, now()) where id = (a ->> 'item')::bigint and soiree_id = sid;
    if (g ->> 'item') = (a ->> 'item') then perform public.noel_soiree_unset(sid, 'game'); perform public.noel_soiree_patch(sid, '{screen}', '"antenne"'); end if;
    perform public.noel_soiree_touch(sid);
  when 'replay' then
    if g ->> 'kind' is null or g ->> 'kind' not in ('demi','blind') then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{game}', g || jsonb_build_object('replays', coalesce((g ->> 'replays')::int, 0) + 1, 'replay_at', clock_timestamp())
      || case when g ->> 'kind' = 'demi' and g ->> 'step' ~ '^p[0-5]$' then jsonb_build_object('closed', false,   -- 0,1 seconde : tout le temps du palier repart
           'deadline_at', clock_timestamp() + make_interval(secs => public.noel_soiree_dur('demi', g ->> 'step', null))) else '{}'::jsonb end);
  when 'timer' then
    if g is null then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{game}', g || jsonb_build_object('deadline_at', clock_timestamp() + make_interval(secs => coalesce((a ->> 'secs')::numeric, 10)), 'closed', false));
  when 'reveal_song' then   -- 0,1 seconde : révéler la chanson tout de suite, sans attendre les derniers paliers
    if g ->> 'kind' is distinct from 'demi' or coalesce(g ->> 'step', '') !~ '^p[0-5]$' then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{game}', g || '{"reveal":true}'::jsonb);
    return jsonb_build_object('ok', true, 'step', public.noel_soiree_advance(sid));
  when 'merge', 'regroup', 'hide_group' then   -- Tous pareil, après la révélation : réunir deux groupes, revenir au regroupement automatique, cacher un mot
    if g ->> 'kind' is distinct from 'pareil' or g ->> 'step' is distinct from 'answer' then return jsonb_build_object('error', 'invalid'); end if;
    if p_action = 'regroup' then ordj := public.noel_soiree_groups((g ->> 'item')::bigint);
    elsif p_action = 'hide_group' then
      select jsonb_agg(case when e ->> 'k' = a ->> 'k' then e || jsonb_build_object('hide', coalesce((a ->> 'on')::boolean, true)) else e end order by o) into ordj from jsonb_array_elements(g -> 'groups') with ordinality t(e, o);
    else
      if a ->> 'from' is not distinct from a ->> 'to' or (select count(*) from jsonb_array_elements(g -> 'groups') e where e ->> 'k' in (a ->> 'from', a ->> 'to')) <> 2 then return jsonb_build_object('error', 'invalid'); end if;
      select jsonb_agg(q.e order by jsonb_array_length(q.e -> 'players') desc, q.o) into ordj from (
        select case when e ->> 'k' = a ->> 'to' then jsonb_set(e, '{players}', (e -> 'players') || (select f -> 'players' from jsonb_array_elements(g -> 'groups') f where f ->> 'k' = a ->> 'from')) else e end as e, o
          from jsonb_array_elements(g -> 'groups') with ordinality t(e, o) where e ->> 'k' is distinct from a ->> 'from') q;
    end if;
    perform public.noel_soiree_patch(sid, '{game}', g || jsonb_build_object('groups', coalesce(ordj, '[]'::jsonb)));
    if p_action <> 'hide_group' then perform public.noel_soiree_score_late(sid, (g ->> 'item')::bigint); perform public.noel_soiree_touch(sid); end if;
  when 'carnet_at' then
    perform public.noel_soiree_patch(sid, '{carnet_close_at}', case when (a ->> 'minutes') is null then 'null'::jsonb else to_jsonb(now() + make_interval(mins => (a ->> 'minutes')::int)) end);
  when 'close_game' then
    if g is null then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{game}', g || jsonb_build_object('closed', true));
  when 'close_carnet' then perform public.noel_soiree_close_carnet(sid);
  when 'reveal_begin' then
    select coalesce(jsonb_agg(p.id order by public.noel_soiree_score(p.id), p.id), '[]'::jsonb) into ordj
      from public.noel_soiree_players p join public.noel_soiree_assign x on x.player_id = p.id where p.soiree_id = sid;
    if not coalesce((s.state ->> 'carnet_closed')::boolean, false) then perform public.noel_soiree_close_carnet(sid); end if;
    perform public.noel_soiree_unset(sid, 'next'); perform public.noel_soiree_unset(sid, 'game'); perform public.noel_soiree_mark(sid, 'reveal', true);
    if (s.state ->> 'last') is not null then perform public.noel_soiree_mark(sid, s.state ->> 'last', true); perform public.noel_soiree_unset(sid, 'last'); end if;
    perform public.noel_soiree_patch(sid, '{revealed}', 'true');   -- la suite, c'est le podium
    perform public.noel_soiree_patch(sid, '{reveal}', jsonb_build_object('order', ordj, 'idx', 0, 'player', ordj -> 0, 'stage', 'mission'));
    perform public.noel_soiree_patch(sid, '{screen}', '"reveal"');
  when 'reveal_next' then
    g := s.state -> 'reveal';
    if g is null then return jsonb_build_object('error', 'invalid'); end if;
    pid := (g ->> 'player')::bigint; stg := g ->> 'stage'; idx := (g ->> 'idx')::int;
    if stg = 'mission' then stg := 'result';
    elsif stg = 'result' then stg := 'detectives';
    else
      idx := idx + 1;
      if idx >= jsonb_array_length(g -> 'order') then
        update public.noel_soiree_points set hidden = false where hidden;
        perform public.noel_soiree_unset(sid, 'reveal'); perform public.noel_soiree_patch(sid, '{screen}', '"classement"');
        return jsonb_build_object('ok', true, 'end', true);
      end if;
      pid := (g -> 'order' ->> idx)::bigint; stg := 'mission';
    end if;
    if stg in ('result','detectives') then
      update public.noel_soiree_points set hidden = false where hidden and reveal_player = pid and reveal_stage = stg;
    end if;
    perform public.noel_soiree_patch(sid, '{reveal}', g || jsonb_build_object('idx', idx, 'player', pid, 'stage', stg));
  when 'wrapped_scene' then perform public.noel_soiree_patch(sid, '{wrapped_scene}', to_jsonb(coalesce((a ->> 'scene')::int, 0)));
  else return jsonb_build_object('error', 'invalid');
  end case;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_soiree_points_fix(p_token text, p_player bigint, p_delta int, p_note text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  s := public.noel_soiree_any(me);
  if p_delta is null or p_delta = 0 or abs(p_delta) > 100 or not exists (select 1 from public.noel_soiree_players where id = p_player and soiree_id = s.id) then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_soiree_points(player_id, delta, kind, note) values (p_player, p_delta, 'manual', left(coalesce(p_note, ''), 140));
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true);
end $$;

-- Valider à la main la réponse d'un joueur (demi-seconde, Pictionary) : points comme s'il avait trouvé à l'heure de sa réponse
create or replace function public.noel_soiree_validate(p_token text, p_item bigint, p_step text, p_player bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; it public.noel_soiree_items; a public.noel_soiree_answers; base int; spd int := 0; m int := 1;
  pts int[] := array[12, 10, 8, 6, 4, 2]; g jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  s := public.noel_soiree_any(me); g := s.state -> 'game';
  select * into it from public.noel_soiree_items where id = p_item and soiree_id = s.id;
  -- Blind test : p_step = « title » ou « artist » ; accepté à la main (5 points, sans vitesse), même juste après la révélation
  if it.game = 'blind' and p_step in ('title','artist') then
    select * into a from public.noel_soiree_answers where item_id = p_item and step = 'main' and player_id = p_player for update;
    if a.player_id is null or coalesce((a.value ->> p_step)::boolean, false) then return jsonb_build_object('error', 'invalid'); end if;
    update public.noel_soiree_answers set correct = true, value = value || jsonb_build_object(p_step, true), points = points + 5,
      detail = detail || jsonb_build_object('base', coalesce((detail ->> 'base')::int, 0) + 5) where item_id = p_item and step = 'main' and player_id = p_player;
    if a.posted and not coalesce((s.state ->> 'preview')::boolean, false) then insert into public.noel_soiree_points(player_id, delta, kind, item_id, note) values (p_player, 5, 'answer', p_item, 'main'); end if;
    perform public.noel_soiree_touch(s.id);
    return jsonb_build_object('ok', true);
  end if;
  select * into a from public.noel_soiree_answers where item_id = p_item and step = p_step and player_id = p_player;
  -- 0,1 seconde : le titre tapé à ce palier est accepté (points complétés jusqu'à ceux du palier), même juste après la révélation
  if it.game = 'demi' and p_step ~ '^p[0-5]$' then
    if a.player_id is null or (a.value ->> 'pass') = 'true' or exists (select 1 from public.noel_soiree_answers where item_id = p_item and player_id = p_player and correct) then return jsonb_build_object('error', 'invalid'); end if;
    base := greatest(0, pts[substr(p_step, 2)::int + 1] - (select coalesce(sum((detail ->> 'base')::int), 0) from public.noel_soiree_answers where item_id = p_item and player_id = p_player and step ~ '^p[0-5]$')::int);
    update public.noel_soiree_answers set correct = true, value = value || '{"title":true}'::jsonb, points = points + base, detail = detail || jsonb_build_object('base', coalesce((detail ->> 'base')::int, 0) + base)
     where item_id = p_item and step = p_step and player_id = p_player;
    if a.posted and base > 0 and not coalesce((s.state ->> 'preview')::boolean, false) then insert into public.noel_soiree_points(player_id, delta, kind, item_id, note) values (p_player, base, 'answer', p_item, p_step); end if;
    perform public.noel_soiree_touch(s.id);
    return jsonb_build_object('ok', true);
  end if;
  if it.id is null or a.player_id is null or it.game <> 'picto' or a.posted then return jsonb_build_object('error', 'invalid'); end if;
  if true then
    base := 10; spd := round(5 * greatest(0, 1 - extract(epoch from a.at - (g ->> 'opened_at')::timestamptz) / 50))::int;
    if coalesce((s.state ->> 'x2')::boolean, false) then m := 2; end if;
  end if;
  update public.noel_soiree_answers set correct = true, points = (base + spd) * m, detail = jsonb_build_object('base', base, 'speed', spd, 'boost', 0, 'm', m) where item_id = p_item and step = p_step and player_id = p_player;
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_soiree_assign_missions(p_token text, p_mode jsonb default '"hasard"'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; p record; m public.noel_soiree_missions; tgt bigint; used_m bigint[] := '{}'; used_t bigint[] := '{}'; n int := 0; key text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  s := public.noel_soiree_any(me);
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  delete from public.noel_soiree_assign where player_id in (select id from public.noel_soiree_players where soiree_id = s.id);
  for p in select * from public.noel_soiree_players where soiree_id = s.id order by random() loop
    m := null; key := p.id::text;
    if jsonb_typeof(p_mode) = 'object' and (p_mode ->> key) is not null then select * into m from public.noel_soiree_missions where id = (p_mode ->> key)::bigint and soiree_id = s.id;
    else
      select * into m from public.noel_soiree_missions where soiree_id = s.id and not decoy and not (id = any(used_m)) and level = p.level order by random() limit 1;
      if m.id is null then select * into m from public.noel_soiree_missions where soiree_id = s.id and not decoy and not (id = any(used_m)) order by random() limit 1; end if;
    end if;
    if m.id is null then continue; end if;
    used_m := used_m || m.id; tgt := null;
    if m.text like '%{cible}%' then
      select id into tgt from public.noel_soiree_players where soiree_id = s.id and id <> p.id and not (id = any(used_t)) order by random() limit 1;
      if tgt is null then select id into tgt from public.noel_soiree_players where soiree_id = s.id and id <> p.id order by random() limit 1; end if;
      used_t := used_t || tgt;
    end if;
    insert into public.noel_soiree_assign(player_id, mission_id, target_player) values (p.id, m.id, tgt); n := n + 1;
  end loop;
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true, 'assigned', n);
end $$;

create or replace function public.noel_soiree_replace_mission(p_token text, p_player bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; cur public.noel_soiree_assign; pl public.noel_soiree_players; m public.noel_soiree_missions; tgt bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  s := public.noel_soiree_any(me);
  select * into pl from public.noel_soiree_players where id = p_player and soiree_id = s.id;
  select * into cur from public.noel_soiree_assign where player_id = p_player;
  if pl.id is null or cur.player_id is null then return jsonb_build_object('error', 'invalid'); end if;
  select * into m from public.noel_soiree_missions where soiree_id = s.id and not decoy and level = pl.level
     and id not in (select mission_id from public.noel_soiree_assign) order by random() limit 1;
  if m.id is null then select * into m from public.noel_soiree_missions where soiree_id = s.id and not decoy and id not in (select mission_id from public.noel_soiree_assign) order by random() limit 1; end if;
  if m.id is null then return jsonb_build_object('error', 'limit'); end if;
  if m.text like '%{cible}%' then select id into tgt from public.noel_soiree_players where soiree_id = s.id and id <> p_player order by random() limit 1; end if;
  update public.noel_soiree_assign set mission_id = m.id, target_player = tgt, done_at = null, note = null, replaced = replaced + 1 where player_id = p_player;
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true);
end $$;

-- Tout pour la télécommande : réponses reçues, qui n'a pas répondu, missions, registre
create or replace function public.noel_soiree_admin_view(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; g jsonb; v_item bigint; v_step text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  s := public.noel_soiree_any(me);
  if s.id is null then return jsonb_build_object('ok', true, 'soiree', null); end if;
  g := s.state -> 'game'; v_item := (g ->> 'item')::bigint; v_step := g ->> 'step';
  return jsonb_build_object('ok', true, 'soiree', s.id, 'group', s.group_id, 'phase', s.phase, 'v', s.v, 'state', s.state,
    'players', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'label', p.label, 'members', to_jsonb(p.members), 'level', p.level, 'active', p.active,
        'online', coalesce(p.last_seen > now() - interval '25 seconds', false), 'score', public.noel_soiree_score(p.id)) order by p.label) from public.noel_soiree_players p where p.soiree_id = s.id), '[]'::jsonb),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'game', i.game, 'ord', i.ord, 'done', i.done_at is not null, 'skipped', i.skipped, 'payload', i.payload, 'secret', i.secret) order by i.game, i.ord)
        from public.noel_soiree_items i where i.soiree_id = s.id), '[]'::jsonb),
    'answers', case when v_item is null then '[]'::jsonb else coalesce((select jsonb_agg(jsonb_build_object('player', a.player_id, 'step', a.step, 'value', a.value, 'correct', a.correct, 'points', a.points, 'at', a.at) order by a.at)
        from public.noel_soiree_answers a where a.item_id = v_item and a.step not like 'r%'), '[]'::jsonb) end,
    'waiting', case when v_item is null then '[]'::jsonb else coalesce((select jsonb_agg(p.label order by p.label) from public.noel_soiree_players p
        where p.soiree_id = s.id and p.active and not exists (select 1 from public.noel_soiree_answers a where a.item_id = v_item and a.player_id = p.id and (a.step = v_step or (s.state #>> '{game,kind}' = 'demi' and a.correct)))), '[]'::jsonb) end,
    'missions', coalesce((select jsonb_agg(jsonb_build_object('player', a.player_id, 'label', p.label, 'text', public.noel_soiree_mission_text(a), 'done', a.done_at is not null, 'note', a.note, 'replaced', a.replaced) order by p.label)
        from public.noel_soiree_assign a join public.noel_soiree_players p on p.id = a.player_id where p.soiree_id = s.id), '[]'::jsonb),
    'points', coalesce((select jsonb_agg(jsonb_build_object('player', q.player_id, 'delta', q.delta, 'kind', q.kind, 'note', q.note, 'hidden', q.hidden, 'at', q.at) order by q.id desc)
        from (select * from public.noel_soiree_points where player_id in (select id from public.noel_soiree_players where soiree_id = s.id) order by id desc limit 200) q), '[]'::jsonb));
end $$;

create or replace function public.noel_soiree_reset(p_token text, p_group bigint, p_force boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  select * into s from public.noel_soirees where group_id = p_group;
  if s.id is null then return jsonb_build_object('ok', true); end if;
  if s.phase = 'soiree' and not coalesce(p_force, false) then return jsonb_build_object('error', 'closed'); end if;
  delete from public.noel_soiree_points where player_id in (select id from public.noel_soiree_players where soiree_id = s.id);
  delete from public.noel_soiree_answers where item_id in (select id from public.noel_soiree_items where soiree_id = s.id);
  delete from public.noel_soiree_strokes where item_id in (select id from public.noel_soiree_items where soiree_id = s.id);
  delete from public.noel_soiree_reacts where player_id in (select id from public.noel_soiree_players where soiree_id = s.id);
  delete from public.noel_soiree_guesses where guesser_id in (select id from public.noel_soiree_players where soiree_id = s.id);
  update public.noel_soiree_assign set done_at = null, note = null where player_id in (select id from public.noel_soiree_players where soiree_id = s.id);
  update public.noel_soiree_items set done_at = null, skipped = false where soiree_id = s.id;
  update public.noel_soirees set phase = 'off', v = v + 1, updated_at = now(),
     state = jsonb_build_object('screen', 'antenne', 'vol', 'doux', 'carnet_closed', false, 'x2', false, 'ambiance', coalesce(state -> 'ambiance', '[]'::jsonb),
       'program', coalesce((select jsonb_agg(e || '{"done":false,"skipped":false}'::jsonb order by o) from jsonb_array_elements(state -> 'program') with ordinality t(e, o)), '[]'::jsonb)) where id = s.id;
  return jsonb_build_object('ok', true);
end $$;

---------------------------------------------------------------------------
-- La page doit savoir si une soirée la concerne : noel_faces + « soiree » (copie exacte de 2027-01-27-noel-invites + ce champ)
---------------------------------------------------------------------------
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); so public.noel_soirees;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  so := public.noel_soiree_of(me);
  return jsonb_build_object('login', me.login, 'simple', me.simple, 'beta', me.beta, 'theme', me.theme, 'guest', me.guest,
    'soiree', case when so.id is null then null else jsonb_build_object('phase', so.phase, 'group', so.group_id, 'teaser_at', so.teaser_at,
        'label', (select name from public.noel_groups where id = so.group_id),
        'player', exists (select 1 from public.noel_soiree_players p where p.soiree_id = so.id and me.id = any(p.members))) end,
    'wrapped', (public.noel_soiree_wrapped_of(me)).id is not null,
    'feats', coalesce((select jsonb_agg(f.key order by f.key) from public.noel_features f where f.released_at is not null), '[]'::jsonb),
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'auras', coalesce((select jsonb_object_agg(m.id::text, m.aura) from public.noel_members m
      where m.is_admin and m.aura is not null and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb),
    'creators', coalesce((select jsonb_object_agg(m.id::text, m.name) from public.noel_members m
      where m.is_admin and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb));
end $$;

---------------------------------------------------------------------------
-- Droits : tout est refusé, puis la page reçoit seulement ce qu'elle appelle (les outils internes ne sont jamais ouverts)
---------------------------------------------------------------------------
revoke all on function
  public.noel_soiree_norm(text), public.noel_soiree_lev(text, text), public.noel_soiree_match(text, jsonb), public.noel_soiree_has(text, jsonb), public.noel_soiree_touch(bigint),
  public.noel_soiree_patch(bigint, text[], jsonb), public.noel_soiree_unset(bigint, text), public.noel_soiree_score(bigint), public.noel_soiree_board(bigint), public.noel_soiree_boosted(bigint),
  public.noel_soiree_flame(bigint), public.noel_soiree_of(public.noel_members), public.noel_soiree_any(public.noel_members),
  public.noel_soiree_me_player(bigint, public.noel_members), public.noel_wrapped_open(bigint), public.noel_soiree_wrapped_of(public.noel_members),
  public.noel_soiree_dur(text, text, public.noel_soiree_items), public.noel_soiree_open_step(bigint, public.noel_soiree_items, text, jsonb),
  public.noel_soiree_post(bigint, bigint, text), public.noel_soiree_key(text), public.noel_soiree_same(text, text), public.noel_soiree_groups(bigint), public.noel_soiree_score_late(bigint, bigint), public.noel_soiree_mission_text(public.noel_soiree_assign), public.noel_soiree_close_carnet(bigint),
  public.noel_soiree_detectives(bigint), public.noel_soiree_advance(bigint), public.noel_soiree_mark(bigint, text, boolean), public.noel_soiree_titles(bigint)
  from public, anon, authenticated;
revoke all on function
  public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_answer(text, bigint, text, jsonb), public.noel_soiree_catalogue(text),
  public.noel_soiree_draw(text, bigint, jsonb), public.noel_soiree_draw_undo(text, bigint), public.noel_soiree_strokes(text, bigint, bigint),
  public.noel_soiree_react(text, text), public.noel_soiree_mission(text), public.noel_soiree_mission_done(text, boolean, text), public.noel_soiree_carnet(text),
  public.noel_soiree_guess(text, bigint, bigint, boolean), public.noel_soiree_setup(text, bigint, jsonb), public.noel_soiree_phase(text, bigint, text),
  public.noel_soiree_control(text, bigint, text, jsonb), public.noel_soiree_points_fix(text, bigint, int, text), public.noel_soiree_validate(text, bigint, text, bigint),
  public.noel_soiree_assign_missions(text, jsonb), public.noel_soiree_replace_mission(text, bigint), public.noel_soiree_admin_view(text),
  public.noel_soiree_reset(text, bigint, boolean) from public;
grant execute on function
  public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_answer(text, bigint, text, jsonb), public.noel_soiree_catalogue(text),
  public.noel_soiree_draw(text, bigint, jsonb), public.noel_soiree_draw_undo(text, bigint), public.noel_soiree_strokes(text, bigint, bigint),
  public.noel_soiree_react(text, text), public.noel_soiree_mission(text), public.noel_soiree_mission_done(text, boolean, text), public.noel_soiree_carnet(text),
  public.noel_soiree_guess(text, bigint, bigint, boolean), public.noel_soiree_setup(text, bigint, jsonb), public.noel_soiree_phase(text, bigint, text),
  public.noel_soiree_control(text, bigint, text, jsonb), public.noel_soiree_points_fix(text, bigint, int, text), public.noel_soiree_validate(text, bigint, text, bigint),
  public.noel_soiree_assign_missions(text, jsonb), public.noel_soiree_replace_mission(text, bigint), public.noel_soiree_admin_view(text),
  public.noel_soiree_reset(text, bigint, boolean) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-30-noel-wrapped (pas encore appliquée) =====
-- Wrapped de la saison (soirée du 24 décembre, lot G ; cahier INSTRUCTIONS-AGENTS.md §11).
-- À appliquer après 2027-01-29-noel-soiree, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune table, aucune donnée touchée : deux fonctions de lecture.
-- noel_wrapped(token, groupe) : administrateur seul, pour la télé. noel_wrapped_me(token) : ma carte perso (phase « wrapped » de mon groupe).
-- RÈGLE 1 (garde-fou, noel_wrapped_open) : les « coulisses » (prises, participations, qui, quand) d'une liste ne sont calculées et renvoyées
--   QU'APRÈS l'heure d'ouverture de son propriétaire. Avant : rien, pas même un compteur. Jamais d'euros, jamais un nombre de prises PAR PERSONNE QUI OFFRE.
-- Usage du site : à afficher honnêtement « depuis le 8 décembre » (noel_usage n'existe que depuis). Jamais QUELLE liste a été regardée.

-- Début de la saison affichée : le 1er novembre (Paris) de l'année de Noël en cours
create or replace function public.noel_wrapped_start()
returns timestamptz language sql stable set search_path = public as $$
  select make_timestamptz(extract(year from (now() at time zone 'Europe/Paris'))::int - case when extract(month from (now() at time zone 'Europe/Paris')) < 11 then 1 else 0 end, 11, 1, 0, 0, 0, 'Europe/Paris')
$$;

-- Les prises, participations et offres « plusieurs fois » sur les listes de propriétaires DONT LA LISTE EST OUVERTE (jamais les autres)
create or replace function public.noel_wrapped_takes(p_owners bigint[])
returns table (owner_id bigint, gift_id bigint, title text, taker text, at timestamptz, added timestamptz, kind text)
language sql stable security definer set search_path = public as $$
  select g.owner_id, g.id, g.title, coalesce(m.name, c.claimed_by), c.claimed_at, g.created_at, 'prise'
    from public.noel_claims c join public.noel_gifts g on g.id = c.gift_id left join public.noel_members m on m.id = c.member_id
   where g.owner_id = any(p_owners) and public.noel_wrapped_open(g.owner_id) and g.removed_at is null
  union all
  select g.owner_id, g.id, g.title, m.name, s.created_at, g.created_at, 'part'
    from public.noel_shares s join public.noel_gifts g on g.id = s.gift_id join public.noel_members m on m.id = s.member_id
   where g.owner_id = any(p_owners) and public.noel_wrapped_open(g.owner_id) and g.removed_at is null
  union all
  select g.owner_id, g.id, g.title, m.name, x.claimed_at, g.created_at, 'multi'
    from public.noel_multi_claims x join public.noel_gifts g on g.id = x.gift_id join public.noel_members m on m.id = x.member_id
   where g.owner_id = any(p_owners) and public.noel_wrapped_open(g.owner_id) and g.removed_at is null
$$;

create or replace function public.noel_wrapped(p_token text, p_group bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); p0 timestamptz := public.noel_wrapped_start(); mem bigint[]; res jsonb := '{}'::jsonb; so public.noel_soirees;
  stop text[] := array['pour','avec','dans','sans','plus','tres','cette','votre','notre','mais','tout','tous','elle','leur','vous','nous','entre','autre','chez','sous','vers','pack','coffret','lot','set','taille','couleur'];
  opened bigint[]; v_ev jsonb; v_priv jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  select array_agg(m.id) into mem from public.noel_group_members gm join public.noel_members m on m.id = gm.member_id where gm.group_id = p_group and m.removed_at is null;
  if mem is null then return jsonb_build_object('error', 'invalid'); end if;
  select * into so from public.noel_soirees where group_id = p_group;

  -- On rembobine
  res := res || jsonb_build_object('since', p0, 'rewind', jsonb_build_object(
    'people', (select count(*) from unnest(mem)),
    'ideas', (select count(*) from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0),
    'photos', (select count(*) from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and g.image_url is not null),
    'stickers', (select coalesce(sum(jsonb_array_length(case when jsonb_typeof(m.style -> 's') = 'array' then m.style -> 's' else '[]'::jsonb end)), 0) from public.noel_members m where m.id = any(mem)),
    'reactions', (select count(*) from public.noel_list_reactions r where r.owner_id = any(mem) and r.reacted_at >= p0) + (select count(*) from public.noel_style_likes l where l.owner_id = any(mem) and l.liked_at >= p0),
    'comments', (select count(*) from public.noel_comments c where c.list_id = any(mem) and c.removed_at is null and c.created_at >= p0),
    'first', (select jsonb_build_object('name', m.name, 'title', g.title, 'at', g.created_at) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 order by g.created_at limit 1),
    'last', (select jsonb_build_object('name', m.name, 'title', g.title, 'at', g.created_at) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and g.created_at < make_timestamptz(extract(year from p0 at time zone 'Europe/Paris')::int, 12, 24, 0, 0, 0, 'Europe/Paris')
               order by g.created_at desc limit 1),
    'word', (select jsonb_build_object('word', w, 'n', c) from (select w, count(*) c from public.noel_gifts g,
               regexp_split_to_table(translate(lower(g.title), 'àâäáãçéèêëíìîïñóòôöõúùûüýÿœ', 'aaaaaceeeeiiiinooooouuuuyyo'), '[^a-z]+') w
               where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and char_length(w) >= 4 and not (w = any(stop)) group by w order by c desc, w limit 1) z),
    'priciest', (select jsonb_build_object('name', m.name, 'title', g.title, 'price', g.price) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.price > 0 and g.created_at >= p0 order by g.price desc limit 1),
    'cheapest', (select jsonb_build_object('name', m.name, 'title', g.title, 'price', g.price) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.price > 0 and g.created_at >= p0 order by g.price asc limit 1),
    'prolific', (select jsonb_build_object('name', m.name, 'n', count(*)) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 group by m.id, m.name order by count(*) desc, m.id limit 1)));

  -- Usage du site (depuis le 8 décembre seulement : noel_usage n'existait pas avant). Jamais quelle liste.
  res := res || jsonb_build_object('usage', jsonb_build_object(
    'from', (select min(at) from public.noel_usage where member_id = any(mem)),
    'hours', (select coalesce(jsonb_agg(c order by h), '[]'::jsonb) from (select h, count(u.id) c from generate_series(0, 23) h
               left join public.noel_usage u on u.kind = 'visit' and u.member_id = any(mem) and extract(hour from u.at at time zone 'Europe/Paris') = h group by h) x),
    'owl', (select jsonb_build_object('name', m.name, 'at', to_char(u.at at time zone 'Europe/Paris', 'HH24:MI')) from public.noel_usage u join public.noel_members m on m.id = u.member_id
             where u.kind = 'visit' and u.member_id = any(mem) and extract(hour from u.at at time zone 'Europe/Paris') < 5
             order by (u.at at time zone 'Europe/Paris')::time desc limit 1),
    'lark', (select jsonb_build_object('name', m.name, 'at', to_char(u.at at time zone 'Europe/Paris', 'HH24:MI')) from public.noel_usage u join public.noel_members m on m.id = u.member_id
             where u.kind = 'visit' and u.member_id = any(mem) and extract(hour from u.at at time zone 'Europe/Paris') between 4 and 8
             order by (u.at at time zone 'Europe/Paris')::time asc limit 1),
    'marathon', (select jsonb_build_object('name', m.name, 'minutes', round(sum(u.n) / 60.0)) from public.noel_usage u join public.noel_members m on m.id = u.member_id
             where u.kind = 'screen' and u.member_id = any(mem) group by m.id, m.name having sum(u.n) > 0 order by sum(u.n) desc limit 1)));

  -- L'indécis (modifications de SES propres cadeaux) et le grand ménage : jamais les tables de prises
  res := res || jsonb_build_object('habits', jsonb_build_object(
    'undecided', (select jsonb_build_object('name', m.name, 'n', q.c) from (select (j.data ->> 'owner_id')::bigint o, count(*) c from public.noel_journal j
               where j.tbl = 'noel_gifts' and j.op = 'update' and j.at >= p0 and (j.data ->> 'owner_id')::bigint = any(mem) and j.data ->> 'removed_at' is null group by 1) q
               join public.noel_members m on m.id = q.o order by q.c desc, m.id limit 1),
    'cleaner', (select jsonb_build_object('name', m.name, 'n', count(*)) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at >= p0 group by m.id, m.name order by count(*) desc, m.id limit 1)));

  -- Les artistes
  res := res || jsonb_build_object('artists', jsonb_build_object(
    'decorated', (select jsonb_build_object('name', m.name, 'score', sc) from (select m2.id, m2.name,
                  jsonb_array_length(case when jsonb_typeof(m2.style -> 's') = 'array' then m2.style -> 's' else '[]'::jsonb end) + (select count(*) from jsonb_object_keys(m2.style)) as sc
                  from public.noel_members m2 where m2.id = any(mem) and jsonb_typeof(m2.style) = 'object') m order by sc desc, m.id limit 1),
    'sticker', (select jsonb_build_object('emoji', e, 'n', c) from (select s ->> 'e' e, count(*) c from public.noel_members m, jsonb_array_elements(case when jsonb_typeof(m.style -> 's') = 'array' then m.style -> 's' else '[]'::jsonb end) s
                  where m.id = any(mem) and s ->> 'k' = 'e' and s ->> 'e' is not null group by 1 order by 2 desc, 1 limit 1) z),
    'reaction', (select jsonb_build_object('emoji', e, 'n', c) from (select e, count(*) c from (
                  select r.emoji e from public.noel_list_reactions r where r.owner_id = any(mem) and r.reacted_at >= p0
                  union all select '💚' from public.noel_style_likes l where l.owner_id = any(mem) and l.liked_at >= p0) y group by e order by c desc, e limit 1) z),
    'music', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'title', m.style -> 'mu' ->> 'n') order by m.name), '[]'::jsonb) from public.noel_members m
                  where m.id = any(mem) and m.style -> 'mu' ->> 'n' is not null)));

  -- Juke-box : les chansons de naissance de la soirée (contenu importé)
  if so.id is not null then
    res := res || jsonb_build_object('jukebox', (select coalesce(jsonb_agg(jsonb_build_object('year', (i.secret ->> 'year')::int, 'title', i.secret ->> 'title', 'artist', i.secret ->> 'artist',
        'born', (select coalesce(jsonb_agg(m.name order by m.name), '[]'::jsonb) from public.noel_members m where (i.secret -> 'born') @> to_jsonb(m.id)))
        order by (i.secret ->> 'year')::int), '[]'::jsonb) from public.noel_soiree_items i
        where i.soiree_id = so.id and i.game = 'blind' and (i.secret ->> 'year') ~ '^[0-9]{4}$' and jsonb_typeof(i.secret -> 'born') = 'array' and jsonb_array_length(i.secret -> 'born') > 0));
  end if;

  -- Coulisses : UNIQUEMENT pour les listes dont le propriétaire a passé son heure d'ouverture (noel_wrapped_open). Des nombres, jamais d'euros.
  select array_agg(id) into opened from unnest(mem) id where public.noel_wrapped_open(id);
  if opened is not null then
    res := res || jsonb_build_object('backstage', jsonb_build_object(
      'lists', (select count(*) from unnest(opened)),
      'race', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'total', q.n, 'days', q.days) order by q.n desc, m.name), '[]'::jsonb)
                from (select t.owner_id, count(*) n, (select jsonb_agg(jsonb_build_object('d', dd.dj, 'n', dd.c) order by dd.dj) from (select (t2.at at time zone 'Europe/Paris')::date dj, count(*) c
                       from public.noel_wrapped_takes(opened) t2 where t2.owner_id = t.owner_id group by 1) dd) days from public.noel_wrapped_takes(opened) t group by t.owner_id) q
                join public.noel_members m on m.id = q.owner_id),
      'first', (select jsonb_build_object('title', t.title, 'list', m.name, 'by', t.taker, 'at', t.at) from public.noel_wrapped_takes(opened) t join public.noel_members m on m.id = t.owner_id order by t.at limit 1),
      'fastest', (select jsonb_build_object('title', t.title, 'list', m.name, 'by', t.taker, 'seconds', round(extract(epoch from t.at - t.added))) from public.noel_wrapped_takes(opened) t
                  join public.noel_members m on m.id = t.owner_id where t.at > t.added order by t.at - t.added limit 1),
      'latest', (select jsonb_build_object('title', t.title, 'list', m.name, 'by', t.taker, 'at', to_char(t.at at time zone 'Europe/Paris', 'HH24:MI')) from public.noel_wrapped_takes(opened) t
                  join public.noel_members m on m.id = t.owner_id order by (extract(hour from t.at at time zone 'Europe/Paris') * 60 + extract(minute from t.at at time zone 'Europe/Paris') + 1080)::int % 1440 desc limit 1),
      'shared', (select count(distinct t.gift_id) from public.noel_wrapped_takes(opened) t where t.kind = 'part')));
  end if;

  -- Soirée : champion, titres, « Qui dans la famille… ? », 0,1 s
  if so.id is not null and exists (select 1 from public.noel_soiree_players where soiree_id = so.id) then
    res := res || jsonb_build_object('soiree', jsonb_build_object(
      'champion', (select p.label from public.noel_soiree_players p where p.soiree_id = so.id order by public.noel_soiree_score(p.id) desc, p.id limit 1),
      'titles', (select coalesce(jsonb_agg(jsonb_build_object('label', p.label, 'emoji', t ->> 'emoji', 'title', t ->> 'title')), '[]'::jsonb)
                  from jsonb_array_elements(public.noel_soiree_titles(so.id)) t join public.noel_soiree_players p on p.id = (t ->> 'player')::bigint),
      'qdlf', (select coalesce(jsonb_agg(jsonb_build_object('text', i.payload ->> 'text', 'name', w.name, 'n', w.n) order by i.ord), '[]'::jsonb) from public.noel_soiree_items i
                join lateral (select m.name, count(*) n from public.noel_soiree_answers a join public.noel_members m on m.id = (a.value ->> 'member')::bigint where a.item_id = i.id and a.step = 'main'
                              group by m.name order by count(*) desc, m.name limit 1) w on true where i.soiree_id = so.id and i.game = 'qdlf' and i.done_at is not null and not i.skipped),
      'zero1', (select jsonb_build_object('who', p.label, 'title', i.secret ->> 'title') from public.noel_soiree_answers a join public.noel_soiree_items i on i.id = a.item_id
                join public.noel_soiree_players p on p.id = a.player_id where i.soiree_id = so.id and a.step = 'p0' and a.correct order by a.at limit 1)));
  end if;
  return jsonb_build_object('ok', true, 'wrapped', res);
end $$;

-- Ma carte perso : mes chiffres, ma place et mon titre, ma chanson de naissance ; « X, Y et Z t'ont gâté » SEULEMENT si ma liste est ouverte (prénoms, sans montants)
create or replace function public.noel_wrapped_me(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); so public.noel_soirees; p0 timestamptz := public.noel_wrapped_start(); pl public.noel_soiree_players; v_open boolean; tl jsonb; bd jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  so := public.noel_soiree_wrapped_of(me);
  if so.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  v_open := public.noel_wrapped_open(me.id);
  pl := public.noel_soiree_me_player(so.id, me);
  if pl.id is not null then
    select t into tl from jsonb_array_elements(public.noel_soiree_titles(so.id)) t where (t ->> 'player')::bigint = pl.id;
  end if;
  select jsonb_build_object('year', (i.secret ->> 'year')::int, 'title', i.secret ->> 'title', 'artist', i.secret ->> 'artist') into bd
    from public.noel_soiree_items i where i.soiree_id = so.id and i.game = 'blind' and (i.secret -> 'born') @> to_jsonb(me.id) and (i.secret ->> 'year') ~ '^[0-9]{4}$' order by i.ord limit 1;
  return jsonb_build_object('ok', true, 'name', me.name,
    'ideas', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and g.created_at >= p0),
    'photos', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and g.created_at >= p0 and g.image_url is not null),
    'stickers', coalesce(jsonb_array_length(case when jsonb_typeof(me.style -> 's') = 'array' then me.style -> 's' else '[]'::jsonb end), 0),
    'reactions', (select count(*) from public.noel_list_reactions r where r.owner_id = me.id and r.reacted_at >= p0) + (select count(*) from public.noel_style_likes l where l.owner_id = me.id and l.liked_at >= p0),
    'comments', (select count(*) from public.noel_comments c where c.list_id = me.id and c.removed_at is null and c.created_at >= p0),
    'player', pl.id is not null,
    'rank', case when pl.id is null then null else (select b ->> 'rank' from jsonb_array_elements(public.noel_soiree_board(so.id)) b where (b ->> 'player')::bigint = pl.id)::int end,
    'score', case when pl.id is null then null else public.noel_soiree_score(pl.id) end,
    'title', tl,
    'song', bd,
    'open', v_open,
    -- seulement après l'ouverture de ma liste : les prénoms de ceux qui m'ont gâté (jamais les montants, jamais quoi)
    'gifters', case when not v_open then null else (select coalesce(jsonb_agg(distinct t.taker order by t.taker), '[]'::jsonb) from public.noel_wrapped_takes(array[me.id]) t) end);
end $$;

revoke all on function public.noel_wrapped_start(), public.noel_wrapped_takes(bigint[]) from public, anon, authenticated;
revoke all on function public.noel_wrapped(text, bigint), public.noel_wrapped_me(text) from public;
grant execute on function public.noel_wrapped(text, bigint), public.noel_wrapped_me(text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-01-31-noel-soiree-plus (pas encore appliquée) =====
-- Soirée du 24 décembre : annuler le dernier geste, équipes, vote du public au Pictionary.
-- À appliquer APRÈS 2027-01-29-noel-soiree. Aucune donnée de liste (règle 1 : rien sur les cadeaux ni les réservations).

---------------------------------------------------------------------------
-- Tables fermées
---------------------------------------------------------------------------
create table public.noel_soiree_undo (
  id bigint generated always as identity primary key,
  soiree_id bigint not null references public.noel_soirees(id) on delete cascade,
  action text not null,
  state jsonb not null,
  max_point bigint not null,
  posted jsonb not null,
  items jsonb not null,
  hidden jsonb not null,
  at timestamptz not null default clock_timestamp()
);
create index noel_soiree_undo_s on public.noel_soiree_undo (soiree_id, id);

create table public.noel_soiree_votes (
  item_id bigint not null references public.noel_soiree_items(id) on delete cascade,
  voter_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  drawer_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  kind text not null check (kind in ('beau', 'rate')),
  at timestamptz not null default clock_timestamp(),
  primary key (item_id, voter_id)
);
alter table public.noel_soiree_undo enable row level security;
alter table public.noel_soiree_votes enable row level security;
revoke all on public.noel_soiree_undo, public.noel_soiree_votes from public, anon, authenticated;

---------------------------------------------------------------------------
-- La télécommande : l'ancienne fonction devient interne, la nouvelle ajoute « annuler » et les équipes
---------------------------------------------------------------------------
alter function public.noel_soiree_control(text, bigint, text, jsonb) rename to noel_soiree_control_do;
revoke all on function public.noel_soiree_control_do(text, bigint, text, jsonb) from public, anon, authenticated;

create or replace function public.noel_soiree_control(p_token text, p_group bigint, p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; u public.noel_soiree_undo; res jsonb; a jsonb := coalesce(p_args, '{}'::jsonb);
  cur_item bigint; old_item bigint; snap bigint; n int; names text[] := array['Les rennes','Les lutins','Les flocons','Les étoiles'];
  emojis text[] := array['🦌','🧝','❄️','⭐']; ids bigint[]; teams jsonb := '[]'::jsonb; i int; k int; pid bigint; nm text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  select * into s from public.noel_soirees where group_id = p_group;
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;

  if p_action = 'undo' then
    select * into u from public.noel_soiree_undo where soiree_id = s.id order by id desc limit 1;
    if u.id is null then return jsonb_build_object('error', 'nothing'); end if;
    cur_item := (s.state #>> '{game,item}')::bigint; old_item := (u.state #>> '{game,item}')::bigint;
    if cur_item is not null and cur_item is distinct from old_item then   -- on annule une ouverture : ce qui a été répondu ou dessiné depuis disparaît
      delete from public.noel_soiree_answers where item_id = cur_item;
      delete from public.noel_soiree_strokes where item_id = cur_item;
      delete from public.noel_soiree_votes where item_id = cur_item;
    end if;
    delete from public.noel_soiree_points where id > u.max_point and kind <> 'manual' and player_id in (select id from public.noel_soiree_players where soiree_id = s.id);
    update public.noel_soiree_points set hidden = true where id in (select jsonb_array_elements_text(u.hidden)::bigint);
    update public.noel_soiree_answers set posted = false
     where item_id in (select id from public.noel_soiree_items where soiree_id = s.id) and posted
       and (item_id::text || '|' || step || '|' || player_id::text) not in (select jsonb_array_elements_text(u.posted));
    update public.noel_soiree_items i set done_at = x.done_at, skipped = x.skipped
      from jsonb_to_recordset(u.items) as x(id bigint, done_at timestamptz, skipped boolean) where i.id = x.id;
    update public.noel_soirees set state = u.state, v = v + 1, updated_at = now() where id = s.id;
    delete from public.noel_soiree_undo where id = u.id;
    return jsonb_build_object('ok', true, 'undone', u.action);
  end if;

  if p_action = 'teams_off' then
    perform public.noel_soiree_unset(s.id, 'teams'); return jsonb_build_object('ok', true);
  elsif p_action = 'teams_draw' then
    n := least(4, greatest(2, coalesce((a ->> 'n')::int, 2)));
    select coalesce(array_agg(id order by random()), '{}') into ids from public.noel_soiree_players where soiree_id = s.id and active;
    if coalesce(array_length(ids, 1), 0) < n then return jsonb_build_object('error', 'invalid'); end if;
    for i in 1 .. n loop
      teams := teams || jsonb_build_array(jsonb_build_object('name', names[i], 'emoji', emojis[i], 'players', '[]'::jsonb));
    end loop;
    for i in 1 .. array_length(ids, 1) loop
      k := ((i - 1) % n);
      teams := jsonb_set(teams, array[k::text, 'players'], (teams -> k -> 'players') || to_jsonb(ids[i]));
    end loop;
    perform public.noel_soiree_patch(s.id, '{teams}', jsonb_build_object('list', teams));
    return jsonb_build_object('ok', true);
  elsif p_action = 'teams_move' then
    pid := (a ->> 'player')::bigint; k := (a ->> 'team')::int;
    if s.state #> '{teams,list}' is null or k is null or k < 0 or k >= jsonb_array_length(s.state #> '{teams,list}')
       or not exists (select 1 from public.noel_soiree_players where id = pid and soiree_id = s.id) then return jsonb_build_object('error', 'invalid'); end if;
    teams := s.state #> '{teams,list}';
    for i in 0 .. jsonb_array_length(teams) - 1 loop
      teams := jsonb_set(teams, array[i::text, 'players'], coalesce((select jsonb_agg(x) from jsonb_array_elements(teams -> i -> 'players') x where (x #>> '{}')::bigint <> pid), '[]'::jsonb));
    end loop;
    teams := jsonb_set(teams, array[k::text, 'players'], (teams -> k -> 'players') || to_jsonb(pid));
    perform public.noel_soiree_patch(s.id, '{teams}', jsonb_build_object('list', teams));
    return jsonb_build_object('ok', true);
  elsif p_action = 'drum' then
    perform public.noel_soiree_patch(s.id, '{drum}', to_jsonb(coalesce((a ->> 'on')::boolean, true)));
    return jsonb_build_object('ok', true);
  elsif p_action = 'cards' then   -- « Envoyer les cartes » : les cartes perso du Wrapped s'ouvrent sur les téléphones, après la soirée
    perform public.noel_soiree_patch(s.id, '{cards}', to_jsonb(coalesce((a ->> 'on')::boolean, true)));
    return jsonb_build_object('ok', true);
  end if;

  if p_action = 'close_carnet' then delete from public.noel_soiree_undo where soiree_id = s.id; end if;
  if p_action in ('next', 'open', 'skip_item', 'skip_game', 'done_game', 'screen', 'reveal_begin', 'reveal_next', 'close_game', 'reveal_song') then
    insert into public.noel_soiree_undo(soiree_id, action, state, max_point, posted, items, hidden)
      values (s.id, p_action, s.state,
        coalesce((select max(id) from public.noel_soiree_points), 0),
        coalesce((select jsonb_agg(a2.item_id::text || '|' || a2.step || '|' || a2.player_id::text) from public.noel_soiree_answers a2
                   where a2.posted and a2.item_id in (select id from public.noel_soiree_items where soiree_id = s.id)), '[]'::jsonb),
        coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'done_at', i.done_at, 'skipped', i.skipped)) from public.noel_soiree_items i where i.soiree_id = s.id), '[]'::jsonb),
        coalesce((select jsonb_agg(q.id) from public.noel_soiree_points q where q.hidden and q.player_id in (select id from public.noel_soiree_players where soiree_id = s.id)), '[]'::jsonb))
      returning id into snap;
    res := public.noel_soiree_control_do(p_token, p_group, p_action, p_args);
    if res ? 'error' then delete from public.noel_soiree_undo where id = snap; end if;
    delete from public.noel_soiree_undo where soiree_id = s.id and id <= (select coalesce(max(id), 0) - 12 from public.noel_soiree_undo where soiree_id = s.id);
    return res;
  end if;
  return public.noel_soiree_control_do(p_token, p_group, p_action, p_args);
end $$;

---------------------------------------------------------------------------
-- Vote du public : plus beau / plus raté, pendant la réponse du Pictionary
---------------------------------------------------------------------------
create or replace function public.noel_soiree_vote(p_token text, p_item bigint, p_kind text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; g jsonb; v_drawer bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_kind is not null and p_kind not in ('beau', 'rate') then return jsonb_build_object('error', 'invalid'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  g := s.state -> 'game';
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  v_drawer := (g ->> 'drawer')::bigint;
  if g is null or (g ->> 'item')::bigint is distinct from p_item or g ->> 'kind' <> 'picto' or g ->> 'step' <> 'answer' or v_drawer is null or v_drawer = pl.id then
    return jsonb_build_object('error', 'denied'); end if;
  if p_kind is null then delete from public.noel_soiree_votes where item_id = p_item and voter_id = pl.id;
  else insert into public.noel_soiree_votes(item_id, voter_id, drawer_id, kind) values (p_item, pl.id, v_drawer, p_kind)
       on conflict (item_id, voter_id) do update set kind = excluded.kind, at = clock_timestamp(); end if;
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true);
end $$;

---------------------------------------------------------------------------
-- L'état projeté : on ajoute les scores d'équipes, mon équipe et les votes
---------------------------------------------------------------------------
alter function public.noel_soiree_state(text, bigint, bigint) rename to noel_soiree_state_base;
revoke all on function public.noel_soiree_state_base(text, bigint, bigint) from public, anon, authenticated;

create or replace function public.noel_soiree_state(p_token text, p_v bigint default null, p_react_after bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb := public.noel_soiree_state_base(p_token, p_v, p_react_after); t jsonb; g jsonb; mine bigint; sid bigint; it bigint; mv text; cnt jsonb;
begin
  if r ? 'error' or r ? 'same' or (r ->> 'group') is null then return r; end if;
  t := r #> '{state,teams,list}';
  if t is not null and jsonb_typeof(t) = 'array' and jsonb_array_length(t) > 0 then
    r := jsonb_set(r, '{state,teams,list}', (
      select coalesce(jsonb_agg(z.e || jsonb_build_object('score', z.sc, 'rank', z.rk) order by z.ord), '[]'::jsonb)
        from (select y.e, y.ord, y.sc, rank() over (order by y.sc desc) as rk
                from (select x.e, x.ord,
                        coalesce((select round(avg((b ->> 'score')::numeric))::int from jsonb_array_elements(r -> 'board') b
                                   where (b ->> 'player')::bigint in (select (pj #>> '{}')::bigint from jsonb_array_elements(x.e -> 'players') pj)), 0) as sc
                        from jsonb_array_elements(t) with ordinality x(e, ord)) y) z));
    mine := (r #>> '{me,player}')::bigint;
    if mine is not null then
      r := jsonb_set(r, '{me,team}', coalesce((select jsonb_build_object('name', e ->> 'name', 'emoji', e ->> 'emoji', 'idx', ord - 1)
        from jsonb_array_elements(r #> '{state,teams,list}') with ordinality x(e, ord)
        where exists (select 1 from jsonb_array_elements(e -> 'players') pj where (pj #>> '{}')::bigint = mine) limit 1), 'null'::jsonb));
    end if;
  end if;
  g := r #> '{state,game}';
  if g is not null and g ->> 'kind' = 'picto' and g ->> 'step' = 'answer' and (g ->> 'item') is not null then
    it := (g ->> 'item')::bigint; mine := (r #>> '{me,player}')::bigint;
    select kind into mv from public.noel_soiree_votes where item_id = it and voter_id = mine;
    cnt := jsonb_build_object('beau', (select count(*) from public.noel_soiree_votes where item_id = it and kind = 'beau'),
                              'rate', (select count(*) from public.noel_soiree_votes where item_id = it and kind = 'rate'), 'mine', to_jsonb(mv));
    r := jsonb_set(r, '{state,game,votes}', cnt);
  end if;
  return r;
end $$;

---------------------------------------------------------------------------
-- Les titres du podium : « Plus beau dessin » et « Plus raté » viennent du vote
---------------------------------------------------------------------------
alter function public.noel_soiree_titles(bigint) rename to noel_soiree_titles_base;
revoke all on function public.noel_soiree_titles_base(bigint) from public, anon, authenticated;

create or replace function public.noel_soiree_titles(p_sid bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare res jsonb := public.noel_soiree_titles_base(p_sid); b bigint; w bigint;
begin
  select q.d into b from (select v.drawer_id as d, count(*) as c from public.noel_soiree_votes v join public.noel_soiree_items i on i.id = v.item_id
                           where i.soiree_id = p_sid and v.kind = 'beau' group by v.drawer_id) q order by q.c desc, q.d limit 1;
  select q.d into w from (select v.drawer_id as d, count(*) as c from public.noel_soiree_votes v join public.noel_soiree_items i on i.id = v.item_id
                           where i.soiree_id = p_sid and v.kind = 'rate' and v.drawer_id is distinct from b group by v.drawer_id) q order by q.c desc, q.d limit 1;
  if b is null and w is null then return res; end if;
  return (select coalesce(jsonb_agg(case
      when e ->> 'emoji' = '👑' then e
      when b is not null and (e ->> 'player')::bigint = b then jsonb_build_object('player', b, 'emoji', '🖼️', 'title', 'Plus beau dessin')
      when w is not null and (e ->> 'player')::bigint = w then jsonb_build_object('player', w, 'emoji', '🤡', 'title', 'Dessin le plus raté')
      else e end order by ord), '[]'::jsonb)
    from jsonb_array_elements(res) with ordinality t(e, ord));
end $$;

---------------------------------------------------------------------------
-- Remise à zéro : on efface aussi les votes et les annulations
---------------------------------------------------------------------------
alter function public.noel_soiree_reset(text, bigint, boolean) rename to noel_soiree_reset_base;
revoke all on function public.noel_soiree_reset_base(text, bigint, boolean) from public, anon, authenticated;

create or replace function public.noel_soiree_reset(p_token text, p_group bigint, p_force boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare res jsonb := public.noel_soiree_reset_base(p_token, p_group, p_force); sid bigint;
begin
  if res ? 'error' then return res; end if;
  select id into sid from public.noel_soirees where group_id = p_group;
  if sid is not null then
    delete from public.noel_soiree_votes where item_id in (select id from public.noel_soiree_items where soiree_id = sid);
    delete from public.noel_soiree_undo where soiree_id = sid;
  end if;
  return res;
end $$;

---------------------------------------------------------------------------
-- Droits
---------------------------------------------------------------------------
revoke all on function public.noel_soiree_control(text, bigint, text, jsonb), public.noel_soiree_vote(text, bigint, text),
  public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_titles(bigint), public.noel_soiree_reset(text, bigint, boolean) from public, anon, authenticated;
grant execute on function public.noel_soiree_control(text, bigint, text, jsonb), public.noel_soiree_vote(text, bigint, text),
  public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_reset(text, bigint, boolean) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-02-01-noel-wrapped-plus (pas encore appliquée) =====
-- Wrapped plus (soirée du 24 décembre) : exclusions, trophées, nouveaux chiffres, cartes envoyées après la soirée.
-- À appliquer après 2027-01-29-noel-soiree, 2027-01-30-noel-wrapped et 2027-01-31-noel-soiree-plus, en tant que noel_owner (psql --single-transaction),
-- après un pg_dump -Fc. Dev d'abord. Mise en ligne : migration AVANT la page.
-- Choix de Dorian (21 décembre 2026) : les personnes de « l'autre côté de la famille » disparaissent du Wrapped (ni chiffres, ni trophée, ni prénom ;
--   aussi pas dans les jeux de la soirée affichés au Wrapped) ; ses chiffres d'USAGE du site à lui sont retirés (il y va en développeur) ; ses idées,
--   réactions et commentaires restent. Les cartes « Ton Wrapped à toi » arrivent sur les téléphones APRÈS la soirée (action « cards » de la télécommande).
-- Table fermée noel_wrapped_skip : une ligne par personne retirée. scope 'all' = rien du tout ; 'usage' = seulement l'usage du site.
-- Les lignes sont posées à la main par Dorian en production (aucune donnée dans la migration).
-- RÈGLE 1 inchangée : les prises ne sortent qu'après l'heure d'ouverture du propriétaire (noel_wrapped_open) ; jamais d'euros payés ; jamais « combien X offre ».

create table if not exists public.noel_wrapped_skip (
  member_id bigint not null references public.noel_members(id),
  scope text not null check (scope in ('all', 'usage')),
  primary key (member_id, scope)
);
alter table public.noel_wrapped_skip enable row level security;
revoke all on public.noel_wrapped_skip from public, anon, authenticated;

create or replace function public.noel_wrapped_skips(p_id bigint, p_scope text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.noel_wrapped_skip s where s.member_id = p_id and (s.scope = 'all' or s.scope = p_scope))
$$;

drop function if exists public.noel_wrapped_takes(bigint[]);
create or replace function public.noel_wrapped_takes(p_owners bigint[])
returns table (owner_id bigint, gift_id bigint, title text, taker text, at timestamptz, added timestamptz, kind text, by_id bigint)
language sql stable security definer set search_path = public as $$
  select g.owner_id, g.id, g.title, coalesce(m.name, c.claimed_by), c.claimed_at, g.created_at, 'prise', c.member_id
    from public.noel_claims c join public.noel_gifts g on g.id = c.gift_id left join public.noel_members m on m.id = c.member_id
   where g.owner_id = any(p_owners) and public.noel_wrapped_open(g.owner_id) and g.removed_at is null and not public.noel_wrapped_skips(c.member_id, 'all')
  union all
  select g.owner_id, g.id, g.title, m.name, s.created_at, g.created_at, 'part', s.member_id
    from public.noel_shares s join public.noel_gifts g on g.id = s.gift_id join public.noel_members m on m.id = s.member_id
   where g.owner_id = any(p_owners) and public.noel_wrapped_open(g.owner_id) and g.removed_at is null and not public.noel_wrapped_skips(s.member_id, 'all')
  union all
  select g.owner_id, g.id, g.title, m.name, x.claimed_at, g.created_at, 'multi', x.member_id
    from public.noel_multi_claims x join public.noel_gifts g on g.id = x.gift_id join public.noel_members m on m.id = x.member_id
   where g.owner_id = any(p_owners) and public.noel_wrapped_open(g.owner_id) and g.removed_at is null
    and not public.noel_wrapped_skips(x.member_id, 'all')
$$;

-- Le tableau du Wrapped : UNE ligne par personne, et une seule façon de compter chaque chose. Concours, trophées, fiches des téléphones et phrases de la télé
-- lisent tous ce tableau : un même chiffre ne peut plus différer d'un écran à l'autre. Aucune prise ni réservation ici (règle 1).
-- mods : une modification = un cadeau, une minute (un seul « Enregistrer » écrit plusieurs lignes dans le journal : cadeau, port, décor…).
-- mins, visits : seulement p_umem (sans Dorian), et seulement depuis que l'usage est mesuré (8 décembre 2026) : la télé l'écrit.
create or replace function public.noel_wrapped_table(p_mem bigint[], p_umem bigint[], p0 timestamptz, p_ex bigint[])
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id, 'name', m.name, 'photo', m.photo,
      'ideas', g.n, 'sum', g.total, 'avgprice', case when g.priced >= 5 then g.moyenne end, 'topprice', g.top,
      'toptitle', (select x.title from public.noel_gifts x where x.owner_id = m.id and x.removed_at is null and x.price > 0 and x.created_at >= p0 order by x.price desc, x.id limit 1),
      'removed', (select count(*) from public.noel_gifts x where x.owner_id = m.id and x.removed_at >= p0),
      'loved', (select count(*) from public.noel_list_reactions r where r.owner_id = m.id and r.reacted_at >= p0 and not (r.member_id = any(p_ex)))
             + (select count(*) from public.noel_style_likes l where l.owner_id = m.id and l.liked_at >= p0 and not (l.member_id = any(p_ex))),
      'given', (select count(*) from public.noel_list_reactions r where r.member_id = m.id and r.reacted_at >= p0 and not (r.owner_id = any(p_ex)))
             + (select count(*) from public.noel_style_likes l where l.member_id = m.id and l.liked_at >= p0 and not (l.owner_id = any(p_ex))),
      'cin', c.n, 'replies', c.r,
      'mods', (select count(distinct (j.data ->> 'id', date_trunc('minute', j.at))) from public.noel_journal j where j.tbl = 'noel_gifts' and j.op = 'update' and j.at >= p0
                 and (j.data ->> 'owner_id')::bigint = m.id and j.data ->> 'removed_at' is null),
      'stickers', case when jsonb_typeof(m.style -> 's') = 'array' then jsonb_array_length(m.style -> 's') else 0 end,
      'sugg', (select count(*) from public.noel_suggestions s where s.member_id = m.id and s.created_at >= p0),
      'mins', case when m.id = any(p_umem) then (select coalesce(round(sum(u.n) / 60.0), 0) from public.noel_usage u where u.member_id = m.id and u.kind = 'screen') else 0 end,
      'visits', case when m.id = any(p_umem) then (select count(*) from public.noel_usage u where u.member_id = m.id and u.kind = 'visit') else 0 end
    ) order by m.id), '[]'::jsonb)
  from public.noel_members m
  cross join lateral (select count(*) n, coalesce(round(sum(x.price)), 0) total, count(*) filter (where x.price > 0) priced, round(avg(x.price) filter (where x.price > 0)) moyenne, max(x.price) top
                        from public.noel_gifts x where x.owner_id = m.id and x.removed_at is null and x.created_at >= p0) g
  cross join lateral (select count(*) n, count(*) filter (where k.reply is not null) r from public.noel_comments k
                       where k.list_id = m.id and k.removed_at is null and k.created_at >= p0 and not (k.author_id = any(p_ex))) c
  where m.id = any(p_mem)
$$;

create or replace function public.noel_wrapped_hm(p_min numeric)
returns text language sql immutable set search_path = public as $$
  select case when p_min >= 60 then format('%s h %s', floor(p_min / 60)::int, lpad((p_min::int % 60)::text, 2, '0')) else format('%s min', p_min::int) end
$$;

-- Trophées : un par personne, dans cet ordre (le plus rare d'abord) ; chacun va à la meilleure valeur parmi celles qui n'en ont pas encore et qui atteignent
-- le seuil. Les trophées parlent d'AUTRE CHOSE que les concours de la télé (idées, modifications, total) : ces deux-là ne servent qu'à la fin, pour n'oublier
-- personne. Titres valables pour tous. Ne lit que le tableau ci-dessus.
create or replace function public.noel_wrapped_trophies(p_table jsonb)
returns jsonb language plpgsql stable set search_path = public as $$
declare k text; pick record; res jsonb := '[]'::jsonb; taken bigint[] := '{}'; mm record; fact text; emo text; ttl text; cut text; v_sugg int; k_now text;
  rules text[] := array['voice', 'minimal', 'speed', 'looker', 'loyal', 'replier', 'cleaner', 'fan', 'loved', 'luxury', 'deco', 'dream', 'ideas', 'mods'];
begin
  select coalesce(sum((t ->> 'sugg')::int), 0) into v_sugg from jsonb_array_elements(p_table) t;
  foreach k in array rules loop
    k_now := k;
    select q.* into pick from (
      select x.*, case k
          when 'voice' then case when x.sugg >= 5 then x.sugg end
          when 'minimal' then case when x.ideas = 1 then 1 + x.mins end
          when 'speed' then case when x.visits between 1 and 5 and x.mins between 1 and 10 and x.ideas >= 1 then 100 - x.mins end
          when 'looker' then case when x.ideas between 1 and 5 and x.mins >= 45 then x.mins / x.ideas end
          when 'loyal' then case when x.mins >= 30 then x.mins end
          when 'replier' then case when x.replies >= 2 then x.replies end
          when 'cleaner' then case when x.removed >= 3 then x.removed end
          when 'fan' then case when x.given >= 3 then x.given end
          when 'loved' then case when x.loved >= 3 then x.loved end
          when 'luxury' then case when x.avgprice >= 50 then x.avgprice end
          when 'deco' then case when x.stickers >= 5 then x.stickers end
          when 'dream' then case when x.topprice >= 100 then x.topprice end
          when 'ideas' then case when x.ideas >= 10 then x.ideas end
          when 'mods' then case when x.mods >= 10 then x.mods end end::numeric as metric
        from jsonb_to_recordset(p_table) as x(id bigint, name text, ideas int, mods int, loved int, given int, cin int, replies int, removed int, stickers int, sugg int, avgprice numeric,
                                              topprice numeric, toptitle text, mins numeric, visits int)
       where not (x.id = any(taken))) q
     where q.metric is not null order by q.metric desc, q.id limit 1;
    if found then
      taken := taken || pick.id;
      cut := case when length(pick.toptitle) > 27 then regexp_replace(left(pick.toptitle, 26), '\s+\S*$', '') || '…' else pick.toptitle end;
      select z.e, z.t into emo, ttl from (values ('voice', '🛎️', 'Service client'), ('minimal', '🎯', 'Minimaliste'), ('speed', '⚡', 'Visite éclair'), ('looker', '👀', 'Juste pour regarder'),
        ('loyal', '🛋️', 'Pilier du site'), ('replier', '💬', 'Réponse garantie'), ('cleaner', '🧹', 'Grand ménage'), ('fan', '🙌', 'Supporter officiel'), ('loved', '💚', 'Liste adorée'),
        ('luxury', '💎', 'Goût de luxe'), ('deco', '🎨', 'Maître du décor'), ('dream', '🌠', 'Grand rêveur'), ('ideas', '💡', 'Machine à idées'), ('mods', '🌀', 'Esprit changeant')) z(k, e, t) where z.k = k_now;
      fact := case k
        when 'voice' then format('%s des %s suggestions pour le site', pick.sugg, v_sugg)
        when 'minimal' then case when pick.mins >= 10 then format('%s sur le site, une seule idée', public.noel_wrapped_hm(pick.mins)) when cut is not null then format('Une seule idée : « %s »', cut) else 'Une seule idée' end
        when 'speed' then format('%s visite%s, %s en tout', pick.visits, case when pick.visits > 1 then 's' else '' end, public.noel_wrapped_hm(pick.mins))
        when 'looker' then format('%s sur le site, %s idée%s', public.noel_wrapped_hm(pick.mins), pick.ideas, case when pick.ideas > 1 then 's' else '' end)
        when 'loyal' then format('%s sur le site', public.noel_wrapped_hm(pick.mins))
        when 'replier' then format('%s commentaires reçus, %s réponses', pick.cin, pick.replies)
        when 'cleaner' then format('%s idées retirées de sa liste', pick.removed)
        when 'fan' then format('%s réactions données', pick.given)
        when 'loved' then format('%s réactions reçues', pick.loved)
        when 'luxury' then format('%s € l''idée en moyenne', pick.avgprice)
        when 'deco' then case when pick.stickers >= 12 then '12 stickers : plus de place' else format('%s stickers posés', pick.stickers) end
        when 'dream' then format('%s € : « %s »', round(pick.topprice), cut)
        when 'ideas' then format('%s idées', pick.ideas)
        when 'mods' then format('%s modifications', pick.mods) end;
      res := res || jsonb_build_array(jsonb_build_object('id', pick.id, 'name', pick.name, 'key', k, 'emoji', emo, 'title', ttl, 'fact', fact));
    end if;
  end loop;

  -- Personne d'oublié
  for mm in select x.id, x.name, x.ideas from jsonb_to_recordset(p_table) as x(id bigint, name text, ideas int) where not (x.id = any(taken)) order by x.id loop
    res := res || jsonb_build_array(jsonb_build_object('id', mm.id, 'name', mm.name, 'key', 'honor', 'emoji', '🎖️', 'title', 'Membre d''honneur',
      'fact', case when mm.ideas > 0 then format('%s idée%s sur sa liste', mm.ideas, case when mm.ideas > 1 then 's' else '' end) else 'Toujours dans les parages' end));
  end loop;
  return res;
end $$;

-- Les 5 premiers de chaque concours (valeur > 0), et combien de personnes y figurent
create or replace function public.noel_wrapped_ranks(p_table jsonb)
returns jsonb language sql stable set search_path = public as $$
  select coalesce(jsonb_object_agg(k.key, jsonb_build_object(
    'of', (select count(*) from jsonb_array_elements(p_table) t where (t ->> k.key)::numeric > 0),
    'rows', (select coalesce(jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'photo', q.photo, 'n', q.n) order by q.n desc, q.id), '[]'::jsonb)
             from (select (t ->> 'id')::bigint id, t ->> 'name' name, t ->> 'photo' photo, (t ->> k.key)::numeric n from jsonb_array_elements(p_table) t
                    where (t ->> k.key)::numeric > 0 order by (t ->> k.key)::numeric desc, (t ->> 'id')::bigint limit 5) q))), '{}'::jsonb)
  from (values ('ideas'), ('loved'), ('given'), ('mods'), ('sum'), ('mins'), ('visits')) k(key)
$$;

-- Ma place dans chaque concours : n, rang (1 = en tête, ex æquo = même rang) et nombre de participants
create or replace function public.noel_wrapped_myranks(p_table jsonb, p_id bigint)
returns jsonb language sql stable set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('key', k.key, 'n', me.n, 'rank', 1 + (select count(*) from jsonb_array_elements(p_table) t where (t ->> k.key)::numeric > me.n),
           'of', (select count(*) from jsonb_array_elements(p_table) t where (t ->> k.key)::numeric > 0))), '[]'::jsonb)
  from (values ('ideas'), ('loved'), ('given'), ('mods'), ('sum'), ('mins'), ('visits')) k(key)
  cross join lateral (select (t ->> k.key)::numeric n from jsonb_array_elements(p_table) t where (t ->> 'id')::bigint = p_id) me
  where me.n > 0
$$;


create or replace function public.noel_wrapped(p_token text, p_group bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); p0 timestamptz := public.noel_wrapped_start(); mem bigint[]; res jsonb := '{}'::jsonb; so public.noel_soirees;
  stop text[] := array['pour','avec','dans','sans','plus','tres','cette','votre','notre','mais','tout','tous','elle','leur','vous','nous','entre','autre','chez','sous','vers','pack','coffret','lot','set','taille','couleur'];
  opened bigint[]; v_ev jsonb; v_priv jsonb;
  ex bigint[]; umem bigint[]; tro jsonb; tbl jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  select array_agg(m.id) into mem from public.noel_group_members gm join public.noel_members m on m.id = gm.member_id where gm.group_id = p_group and m.removed_at is null and not public.noel_wrapped_skips(m.id, 'all');
  if mem is null then return jsonb_build_object('error', 'invalid'); end if;
  select * into so from public.noel_soirees where group_id = p_group;
  select coalesce(array_agg(x), '{}') into umem from unnest(mem) x where not public.noel_wrapped_skips(x, 'usage');
  select coalesce(array_agg(member_id), '{}') into ex from public.noel_wrapped_skip where scope = 'all';

  -- On rembobine
  res := res || jsonb_build_object('since', p0, 'rewind', jsonb_build_object(
    'people', (select count(*) from unnest(mem)),
    'ideas', (select count(*) from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0),
    'photos', (select count(*) from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and g.image_url is not null),
    'stickers', (select coalesce(sum(jsonb_array_length(case when jsonb_typeof(m.style -> 's') = 'array' then m.style -> 's' else '[]'::jsonb end)), 0) from public.noel_members m where m.id = any(mem)),
    'reactions', (select count(*) from public.noel_list_reactions r where r.owner_id = any(mem) and not (r.member_id = any(ex)) and r.reacted_at >= p0) + (select count(*) from public.noel_style_likes l where l.owner_id = any(mem) and not (l.member_id = any(ex)) and l.liked_at >= p0),
    'comments', (select count(*) from public.noel_comments c where c.list_id = any(mem) and not (c.author_id = any(ex)) and c.removed_at is null and c.created_at >= p0),
    'first', (select jsonb_build_object('name', m.name, 'title', g.title, 'at', g.created_at) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= greatest(p0, (select min(created_at) from public.noel_members)) order by g.created_at limit 1),
    'last', (select jsonb_build_object('name', m.name, 'title', g.title, 'at', g.created_at) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and g.created_at < make_timestamptz(extract(year from p0 at time zone 'Europe/Paris')::int, 12, 24, 0, 0, 0, 'Europe/Paris')
               order by g.created_at desc limit 1),
    'word', (select jsonb_build_object('word', w, 'n', c) from (select w, count(*) c from public.noel_gifts g,
               regexp_split_to_table(translate(lower(g.title), 'àâäáãçéèêëíìîïñóòôöõúùûüýÿœ', 'aaaaaceeeeiiiinooooouuuuyyo'), '[^a-z]+') w
               where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and char_length(w) >= 4 and not (w = any(stop)) group by w order by c desc, w limit 1) z),
    'priciest', (select jsonb_build_object('name', m.name, 'title', g.title, 'price', g.price) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.price > 0 and g.created_at >= p0 order by g.price desc limit 1),
    'cheapest', (select jsonb_build_object('name', m.name, 'title', g.title, 'price', g.price) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.price > 0 and g.created_at >= p0 order by g.price asc limit 1),
    'prolific', (select jsonb_build_object('name', m.name, 'n', count(*)) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 group by m.id, m.name order by count(*) desc, m.id limit 1)));

  -- Usage du site (depuis le 8 décembre seulement : noel_usage n'existait pas avant). Jamais quelle liste.
  res := res || jsonb_build_object('usage', jsonb_build_object(
    'from', (select min(at) from public.noel_usage where member_id = any(umem)),
    'hours', (select coalesce(jsonb_agg(c order by h), '[]'::jsonb) from (select h, count(u.id) c from generate_series(0, 23) h
               left join public.noel_usage u on u.kind = 'visit' and u.member_id = any(umem) and extract(hour from u.at at time zone 'Europe/Paris') = h group by h) x),
    'owl', (select jsonb_build_object('name', m.name, 'at', to_char(u.at at time zone 'Europe/Paris', 'HH24:MI')) from public.noel_usage u join public.noel_members m on m.id = u.member_id
             where u.kind = 'visit' and u.member_id = any(umem) and extract(hour from u.at at time zone 'Europe/Paris') < 5
             order by (u.at at time zone 'Europe/Paris')::time desc limit 1),
    'lark', (select jsonb_build_object('name', m.name, 'at', to_char(u.at at time zone 'Europe/Paris', 'HH24:MI')) from public.noel_usage u join public.noel_members m on m.id = u.member_id
             where u.kind = 'visit' and u.member_id = any(umem) and extract(hour from u.at at time zone 'Europe/Paris') between 4 and 8
             order by (u.at at time zone 'Europe/Paris')::time asc limit 1),
    'marathon', (select jsonb_build_object('name', m.name, 'minutes', round(sum(u.n) / 60.0)) from public.noel_usage u join public.noel_members m on m.id = u.member_id
             where u.kind = 'screen' and u.member_id = any(umem) group by m.id, m.name having sum(u.n) > 0 order by sum(u.n) desc limit 1)));

  -- L'indécis (modifications de SES propres cadeaux) et le grand ménage : jamais les tables de prises
  res := res || jsonb_build_object('habits', jsonb_build_object(
    'undecided', (select jsonb_build_object('name', m.name, 'n', q.c) from (select (j.data ->> 'owner_id')::bigint o, count(*) c from public.noel_journal j
               where j.tbl = 'noel_gifts' and j.op = 'update' and j.at >= p0 and (j.data ->> 'owner_id')::bigint = any(mem) and j.data ->> 'removed_at' is null group by 1) q
               join public.noel_members m on m.id = q.o order by q.c desc, m.id limit 1),
    'cleaner', (select jsonb_build_object('name', m.name, 'n', count(*)) from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
               where g.owner_id = any(mem) and g.removed_at >= p0 group by m.id, m.name order by count(*) desc, m.id limit 1)));

  -- Les artistes
  res := res || jsonb_build_object('artists', jsonb_build_object(
    'decorated', (select jsonb_build_object('name', m.name, 'score', sc) from (select m2.id, m2.name,
                  jsonb_array_length(case when jsonb_typeof(m2.style -> 's') = 'array' then m2.style -> 's' else '[]'::jsonb end) + (select count(*) from jsonb_object_keys(m2.style)) as sc
                  from public.noel_members m2 where m2.id = any(mem) and jsonb_typeof(m2.style) = 'object') m order by sc desc, m.id limit 1),
    'sticker', (select jsonb_build_object('emoji', e, 'n', c) from (select s ->> 'e' e, count(*) c from public.noel_members m, jsonb_array_elements(case when jsonb_typeof(m.style -> 's') = 'array' then m.style -> 's' else '[]'::jsonb end) s
                  where m.id = any(mem) and s ->> 'k' = 'e' and s ->> 'e' is not null group by 1 order by 2 desc, 1 limit 1) z),
    'reaction', (select jsonb_build_object('emoji', e, 'n', c) from (select e, count(*) c from (
                  select r.emoji e from public.noel_list_reactions r where r.owner_id = any(mem) and not (r.member_id = any(ex)) and r.reacted_at >= p0
                  union all select '💚' from public.noel_style_likes l where l.owner_id = any(mem) and not (l.member_id = any(ex)) and l.liked_at >= p0) y group by e order by c desc, e limit 1) z),
    'music', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'title', m.style -> 'mu' ->> 'n') order by m.name), '[]'::jsonb) from public.noel_members m
                  where m.id = any(mem) and m.style -> 'mu' ->> 'n' is not null)));

  -- Juke-box : les chansons de naissance de la soirée (contenu importé)
  -- une seule par année (la première jouée), même si le blind test en passe plusieurs
  if so.id is not null then
    res := res || jsonb_build_object('jukebox', (select coalesce(jsonb_agg(jsonb_build_object('year', (i.secret ->> 'year')::int, 'title', i.secret ->> 'title', 'artist', i.secret ->> 'artist',
        'born', (select coalesce(jsonb_agg(m.name order by m.name), '[]'::jsonb) from public.noel_members m where (i.secret -> 'born') @> to_jsonb(m.id) and not (m.id = any(ex))))
        order by (i.secret ->> 'year')::int), '[]'::jsonb) from (select distinct on (secret ->> 'year') * from public.noel_soiree_items where soiree_id = so.id and game = 'blind'
            and not skipped order by secret ->> 'year', done_at nulls last, ord) i
        where i.soiree_id = so.id and i.game = 'blind' and (i.secret ->> 'year') ~ '^[0-9]{4}$' and jsonb_typeof(i.secret -> 'born') = 'array' and jsonb_array_length(i.secret -> 'born') > 0));
  end if;

  -- Coulisses : UNIQUEMENT pour les listes dont le propriétaire a passé son heure d'ouverture (noel_wrapped_open). Des nombres, jamais d'euros.
  select array_agg(id) into opened from unnest(mem) id where public.noel_wrapped_open(id);
  if opened is not null then
    res := res || jsonb_build_object('backstage', jsonb_build_object(
      'lists', (select count(*) from unnest(opened)),
      'race', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'total', q.n, 'days', q.days) order by q.n desc, m.name), '[]'::jsonb)
                from (select t.owner_id, count(*) n, (select jsonb_agg(jsonb_build_object('d', dd.dj, 'n', dd.c) order by dd.dj) from (select (t2.at at time zone 'Europe/Paris')::date dj, count(*) c
                       from public.noel_wrapped_takes(opened) t2 where t2.owner_id = t.owner_id group by 1) dd) days from public.noel_wrapped_takes(opened) t group by t.owner_id) q
                join public.noel_members m on m.id = q.owner_id),
      'first', (select jsonb_build_object('title', t.title, 'list', m.name, 'by', t.taker, 'at', t.at) from public.noel_wrapped_takes(opened) t join public.noel_members m on m.id = t.owner_id order by t.at limit 1),
      'fastest', (select jsonb_build_object('title', t.title, 'list', m.name, 'by', t.taker, 'seconds', round(extract(epoch from t.at - t.added))) from public.noel_wrapped_takes(opened) t
                  join public.noel_members m on m.id = t.owner_id where t.at > t.added order by t.at - t.added limit 1),
      'latest', (select jsonb_build_object('title', t.title, 'list', m.name, 'by', t.taker, 'at', to_char(t.at at time zone 'Europe/Paris', 'HH24:MI')) from public.noel_wrapped_takes(opened) t
                  join public.noel_members m on m.id = t.owner_id order by (extract(hour from t.at at time zone 'Europe/Paris') * 60 + extract(minute from t.at at time zone 'Europe/Paris') + 1080)::int % 1440 desc limit 1),
      'shared', (select count(distinct t.gift_id) from public.noel_wrapped_takes(opened) t where t.kind = 'part')));
  end if;

  -- Soirée : champion, titres, « Qui dans la famille… ? », 0,1 s
  if so.id is not null and exists (select 1 from public.noel_soiree_players where soiree_id = so.id) then
    res := res || jsonb_build_object('soiree', jsonb_build_object(
      'champion', (select p.label from public.noel_soiree_players p where p.soiree_id = so.id and not (p.members && ex) order by public.noel_soiree_score(p.id) desc, p.id limit 1),
      'titles', (select coalesce(jsonb_agg(jsonb_build_object('label', p.label, 'emoji', t ->> 'emoji', 'title', t ->> 'title')), '[]'::jsonb)
                  from jsonb_array_elements(public.noel_soiree_titles(so.id)) t join public.noel_soiree_players p on p.id = (t ->> 'player')::bigint where not (p.members && ex)),
      'qdlf', (select coalesce(jsonb_agg(jsonb_build_object('text', i.payload ->> 'text', 'name', w.name, 'n', w.n) order by i.ord), '[]'::jsonb) from public.noel_soiree_items i
                join lateral (select m.name, count(*) n from public.noel_soiree_answers a join public.noel_members m on m.id = (a.value ->> 'member')::bigint where a.item_id = i.id and a.step = 'main' and not ((a.value ->> 'member')::bigint = any(ex))
                              group by m.name order by count(*) desc, m.name limit 1) w on true where i.soiree_id = so.id and i.game = 'qdlf' and i.done_at is not null and not i.skipped),
      'zero1', (select jsonb_build_object('who', p.label, 'title', i.secret ->> 'title') from public.noel_soiree_answers a join public.noel_soiree_items i on i.id = a.item_id
                join public.noel_soiree_players p on p.id = a.player_id where i.soiree_id = so.id and a.step = 'p0' and a.correct and not (p.members && ex) order by a.at limit 1)));
  end if;

  -- Chiffres d'ensemble, usage (sans Dorian ni les exclus), relations. Aucune prise ici (règle 1).
  res := res || jsonb_build_object('plus', jsonb_build_object(
    'ideas', (select count(*) from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0),
    'sum', (select round(coalesce(sum(g.price), 0)) from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0),
    'amazon', (select count(*) from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and lower(coalesce(g.store, '')) like 'amazon%'),
    'mosaic', (select coalesce(jsonb_agg(z.u), '[]'::jsonb) from (select g.image_url u from public.noel_gifts g
                where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and g.image_url ~ '^https://' order by md5(g.id::text) limit 60) z),
    'screens', jsonb_build_object(
      'other', (select coalesce(round(sum(u.n) / 60.0), 0) from public.noel_usage u where u.kind = 'screen' and u.name = 'liste:autre' and u.member_id = any(umem)),
      'mine', (select coalesce(round(sum(u.n) / 60.0), 0) from public.noel_usage u where u.kind = 'screen' and u.name = 'liste:moi' and u.member_id = any(umem))),
    'devices', (select jsonb_build_object('visits', count(*),
        'ios', round(100.0 * count(*) filter (where u.info ->> 'os' = 'ios') / nullif(count(*), 0)),
        'android', round(100.0 * count(*) filter (where u.info ->> 'os' = 'android') / nullif(count(*), 0)),
        'dark', round(100.0 * count(*) filter (where u.info ->> 'dark' = 'true') / nullif(count(*), 0)),
        'app', round(100.0 * count(*) filter (where u.info ->> 'app' = 'true') / nullif(count(*), 0)))
        from public.noel_usage u where u.kind = 'visit' and u.member_id = any(umem)),
    'comments', jsonb_build_object(
      'n', (select count(*) from public.noel_comments c where c.removed_at is null and c.list_id = any(mem) and c.author_id = any(mem)),
      'answered', (select count(*) from public.noel_comments c where c.removed_at is null and c.reply is not null and c.list_id = any(mem) and c.author_id = any(mem))),
    'wishes', (select jsonb_build_object('name', m.name, 'n', q.c) from (select w.owner_id, count(*) c from public.noel_birthday_wishes w
                where w.owner_id = any(mem) and w.member_id = any(mem) group by w.owner_id order by count(*) desc, w.owner_id limit 1) q join public.noel_members m on m.id = q.owner_id),
    'suggestions', jsonb_build_object(
      'n', (select count(*) from public.noel_suggestions s where s.member_id = any(mem)),
      'top', (select jsonb_build_object('name', m.name, 'n', q.c) from (select s.member_id, count(*) c from public.noel_suggestions s where s.member_id = any(mem)
                group by s.member_id order by count(*) desc, s.member_id limit 1) q join public.noel_members m on m.id = q.member_id)),
    'faces', (select coalesce(jsonb_agg(jsonb_build_object('name', m.name, 'photo', m.photo) order by m.name), '[]'::jsonb) from public.noel_members m where m.id = any(mem) and m.photo is not null)));

  -- Coulisses en plus : seulement les listes ouvertes. Des nombres et des prénoms de listes, jamais d'euros ni « combien X offre ».
  if opened is not null then
    res := jsonb_set(res, '{backstage}', (res -> 'backstage') || jsonb_build_object(
      'top', (select jsonb_build_object('n', count(*) filter (where taken), 'of', count(*)) from (select (exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                or exists (select 1 from public.noel_shares s where s.gift_id = g.id)) taken from public.noel_gifts g
                where g.owner_id = any(opened) and g.removed_at is null and g.top and g.created_at >= p0) z),
      'full', (select coalesce(jsonb_agg(q.name order by q.name), '[]'::jsonb) from (select m.name, count(*) n, count(*) filter (where exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                or exists (select 1 from public.noel_shares s where s.gift_id = g.id)) taken from public.noel_gifts g join public.noel_members m on m.id = g.owner_id
                where g.owner_id = any(opened) and g.removed_at is null and g.created_at >= p0 group by m.id, m.name) q where q.n >= 3 and q.n = q.taken),
      'delay_h', (select round((percentile_cont(0.5) within group (order by extract(epoch from t.at - t.added) / 3600.0))::numeric) from public.noel_wrapped_takes(opened) t where t.kind = 'prise' and t.at > t.added),
      'mind', (select count(*) from public.noel_journal j join public.noel_gifts g on g.id = (j.data ->> 'gift_id')::bigint
                where j.tbl = 'noel_claims' and j.op = 'delete' and j.at >= p0 and g.owner_id = any(opened))));
  end if;

  -- Classements (5 premiers de chaque concours), magasins, jours, mots : aucune prise (règle 1)
  tbl := public.noel_wrapped_table(mem, umem, p0, ex);
  res := res || jsonb_build_object('table', tbl, 'ranks', public.noel_wrapped_ranks(tbl),
    'stores', (select coalesce(jsonb_agg(jsonb_build_object('store', z.s, 'n', z.c) order by z.c desc, z.s), '[]'::jsonb) from (select initcap(regexp_replace(lower(btrim(g.store)), '^www\.', '')) s, count(*) c
                 from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and btrim(coalesce(g.store, '')) <> '' group by 1 order by c desc, s limit 5) z),
    'days', (select coalesce(jsonb_agg(jsonb_build_object('d', z.d, 'n', z.c) order by z.d), '[]'::jsonb) from (select (g.created_at at time zone 'Europe/Paris')::date d, count(*) c
                 from public.noel_gifts g where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= greatest(p0, (select min(created_at) from public.noel_members)) group by 1) z),
    'words', (select coalesce(jsonb_agg(jsonb_build_object('word', z.w, 'n', z.c) order by z.c desc, z.w), '[]'::jsonb) from (select w, count(*) c from public.noel_gifts g,
                 regexp_split_to_table(translate(lower(g.title), 'àâäáãçéèêëíìîïñóòôöõúùûüýÿœ', 'aaaaaceeeeiiiinooooouuuuyyo'), '[^a-z]+') w
                 where g.owner_id = any(mem) and g.removed_at is null and g.created_at >= p0 and char_length(w) >= 4 and not (w = any(stop)) group by w order by c desc, w limit 5) z));
  -- Trophées : un par personne (règles et seuils dans noel_wrapped_trophies)
  res := res || jsonb_build_object('trophies', public.noel_wrapped_trophies(tbl));
  return jsonb_build_object('ok', true, 'wrapped', res);
end $$;

create or replace function public.noel_wrapped_me(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); so public.noel_soirees; p0 timestamptz := public.noel_wrapped_start(); pl public.noel_soiree_players; v_open boolean; tl jsonb; bd jsonb; mem bigint[]; umem bigint[]; ex bigint[]; tro jsonb; tbl jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  so := public.noel_soiree_wrapped_of(me);
  if so.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  if public.noel_wrapped_skips(me.id, 'all') then return jsonb_build_object('error', 'excluded'); end if;
  -- Les cartes partent APRÈS la soirée (choix de Dorian) : seulement quand la télécommande les a envoyées
  if not coalesce((so.state ->> 'cards')::boolean, false) then return jsonb_build_object('error', 'wait'); end if;
  select array_agg(m.id) into mem from public.noel_group_members gm join public.noel_members m on m.id = gm.member_id
   where gm.group_id = so.group_id and m.removed_at is null and not public.noel_wrapped_skips(m.id, 'all');
  select coalesce(array_agg(x), '{}') into umem from unnest(mem) x where not public.noel_wrapped_skips(x, 'usage');
  select coalesce(array_agg(member_id), '{}') into ex from public.noel_wrapped_skip where scope = 'all';
  tbl := public.noel_wrapped_table(mem, umem, p0, ex);
  select t into tro from jsonb_array_elements(public.noel_wrapped_trophies(tbl)) t where (t ->> 'id')::bigint = me.id;
  v_open := public.noel_wrapped_open(me.id);
  pl := public.noel_soiree_me_player(so.id, me);
  if pl.id is not null then
    select t into tl from jsonb_array_elements(public.noel_soiree_titles(so.id)) t where (t ->> 'player')::bigint = pl.id;
  end if;
  select jsonb_build_object('year', (i.secret ->> 'year')::int, 'title', i.secret ->> 'title', 'artist', i.secret ->> 'artist') into bd
    from public.noel_soiree_items i where i.soiree_id = so.id and i.game = 'blind' and (i.secret -> 'born') @> to_jsonb(me.id) and (i.secret ->> 'year') ~ '^[0-9]{4}$' order by i.ord limit 1;
  return jsonb_build_object('ok', true, 'name', me.name, 'photo', me.photo, 'trophy', tro, 'mine', public.noel_wrapped_myranks(tbl, me.id), 'people', coalesce(array_length(mem, 1), 0),
    'ideas', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and g.created_at >= p0),
    'photos', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and g.created_at >= p0 and g.image_url is not null),
    'stickers', coalesce(jsonb_array_length(case when jsonb_typeof(me.style -> 's') = 'array' then me.style -> 's' else '[]'::jsonb end), 0),
    'reactions', (select count(*) from public.noel_list_reactions r where r.owner_id = me.id and not (r.member_id = any(ex)) and r.reacted_at >= p0) + (select count(*) from public.noel_style_likes l where l.owner_id = me.id and not (l.member_id = any(ex)) and l.liked_at >= p0),
    'comments', (select count(*) from public.noel_comments c where c.list_id = me.id and not (c.author_id = any(ex)) and c.removed_at is null and c.created_at >= p0),
    'player', pl.id is not null,
    'rank', case when pl.id is null then null else (select b ->> 'rank' from jsonb_array_elements(public.noel_soiree_board(so.id)) b where (b ->> 'player')::bigint = pl.id)::int end,
    'score', case when pl.id is null then null else public.noel_soiree_score(pl.id) end,
    'title', tl,
    'song', bd,
    'open', v_open,
    -- seulement après l'ouverture de ma liste : les prénoms de ceux qui m'ont gâté (jamais les montants, jamais quoi)
    'gifters', case when not v_open then null else (select coalesce(jsonb_agg(distinct t.taker order by t.taker), '[]'::jsonb) from public.noel_wrapped_takes(array[me.id]) t) end);
end $$;

revoke all on function public.noel_wrapped_skips(bigint, text), public.noel_wrapped_trophies(jsonb), public.noel_wrapped_hm(numeric), public.noel_wrapped_table(bigint[], bigint[], timestamptz, bigint[]), public.noel_wrapped_ranks(jsonb), public.noel_wrapped_myranks(jsonb, bigint) from public, anon, authenticated;
revoke all on function public.noel_wrapped_takes(bigint[]) from public, anon, authenticated;
revoke all on function public.noel_wrapped(text, bigint), public.noel_wrapped_me(text) from public;
grant execute on function public.noel_wrapped(text, bigint), public.noel_wrapped_me(text) to anon, authenticated;

---------------------------------------------------------------------------
-- Devine avant la révélation : la télé pose la question, chacun répond sur son téléphone, puis la télé donne la réponse.
-- La bonne réponse n'arrive dans l'état lu par les téléphones QU'À la révélation. Aucun point : la soirée est déjà jouée ; seulement « les meilleurs devins ».
---------------------------------------------------------------------------
create table if not exists public.noel_wrapped_votes (
  soiree_id bigint not null references public.noel_soirees(id) on delete cascade,
  key text not null check (key ~ '^[a-z0-9_]{1,20}$'),
  voter_id bigint not null references public.noel_members(id),
  choice bigint not null references public.noel_members(id),
  at timestamptz not null default clock_timestamp(),
  primary key (soiree_id, key, voter_id)
);
alter table public.noel_wrapped_votes enable row level security;
revoke all on public.noel_wrapped_votes from public, anon, authenticated;

-- La télé (administrateur). p_quiz : {key, text, options: [{id, name}]} = poser ; {key, answer: [ids]} = révéler ; {restart: true} = tout effacer ; {} = refermer.
create or replace function public.noel_wrapped_quiz(p_token text, p_group bigint, p_quiz jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; q jsonb; k text := p_quiz ->> 'key'; sc jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  select * into s from public.noel_soirees where group_id = p_group for update;
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  q := s.state -> 'quiz';
  if coalesce((p_quiz ->> 'restart')::boolean, false) then
    delete from public.noel_wrapped_votes where soiree_id = s.id;
    update public.noel_soirees set state = state - 'quiz' - 'quiz_done' - 'quiz_scores', v = v + 1, updated_at = now() where id = s.id;
  elsif k is null then
    if q is not null then perform public.noel_soiree_unset(s.id, 'quiz'); end if;
  elsif k !~ '^[a-z0-9_]{1,20}$' then return jsonb_build_object('error', 'invalid');
  elsif p_quiz ? 'answer' then
    if q is null or q ->> 'key' <> k or (q ->> 'closed')::boolean then return jsonb_build_object('ok', true, 'same', true); end if;
    if jsonb_typeof(p_quiz -> 'answer') <> 'array' then return jsonb_build_object('error', 'invalid'); end if;
    q := q || jsonb_build_object('closed', true, 'answer', p_quiz -> 'answer',
      'found', (select coalesce(jsonb_agg(v.voter_id order by v.at), '[]'::jsonb) from public.noel_wrapped_votes v where v.soiree_id = s.id and v.key = k and (p_quiz -> 'answer') @> to_jsonb(v.choice)),
      'tally', (select coalesce(jsonb_agg(jsonb_build_object('id', z.choice, 'n', z.c) order by z.c desc, z.choice), '[]'::jsonb)
                  from (select v.choice, count(*) c from public.noel_wrapped_votes v where v.soiree_id = s.id and v.key = k group by v.choice) z));
    sc := coalesce(s.state -> 'quiz_scores', '{}'::jsonb);
    select sc || coalesce(jsonb_object_agg(f, coalesce((sc ->> f)::int, 0) + 1), '{}'::jsonb) into sc from jsonb_array_elements_text(q -> 'found') f;
    update public.noel_soirees set state = state || jsonb_build_object('quiz', q, 'quiz_scores', sc, 'quiz_done', coalesce(state -> 'quiz_done', '[]'::jsonb) || to_jsonb(k)), v = v + 1, updated_at = now() where id = s.id;
  else
    if (q ->> 'key') = k or coalesce(s.state -> 'quiz_done', '[]'::jsonb) @> to_jsonb(k) then return jsonb_build_object('ok', true, 'same', true); end if;   -- déjà posée : on n'efface pas les réponses
    if char_length(coalesce(p_quiz ->> 'text', '')) not between 1 and 200 or jsonb_typeof(p_quiz -> 'options') is distinct from 'array'
       or jsonb_array_length(p_quiz -> 'options') not between 2 and 40 then return jsonb_build_object('error', 'invalid'); end if;
    delete from public.noel_wrapped_votes where soiree_id = s.id and key = k;
    perform public.noel_soiree_patch(s.id, '{quiz}', jsonb_build_object('key', k, 'text', p_quiz ->> 'text', 'closed', false, 'n', 0,
      'of', (select count(distinct x) from public.noel_soiree_players p, unnest(p.members) x where p.soiree_id = s.id and p.active),
      'options', (select jsonb_agg(jsonb_build_object('id', (o ->> 'id')::bigint, 'name', left(o ->> 'name', 60))) from jsonb_array_elements(p_quiz -> 'options') o)));
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Le téléphone : une réponse par personne, modifiable tant que la question est ouverte
create or replace function public.noel_wrapped_vote(p_token text, p_key text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; q jsonb; pl public.noel_soiree_players;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  select * into s from public.noel_soirees where id = s.id for update;   -- une réponse à la fois : le compteur reste juste
  q := s.state -> 'quiz';
  if q is null or q ->> 'key' is distinct from p_key or (q ->> 'closed')::boolean then return jsonb_build_object('error', 'closed'); end if;
  if not exists (select 1 from jsonb_array_elements(q -> 'options') o where (o ->> 'id')::bigint = p_member) then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_wrapped_votes(soiree_id, key, voter_id, choice) values (s.id, p_key, me.id, p_member)
    on conflict (soiree_id, key, voter_id) do update set choice = excluded.choice, at = clock_timestamp();
  perform public.noel_soiree_patch(s.id, '{quiz,n}', to_jsonb((select count(*) from public.noel_wrapped_votes where soiree_id = s.id and key = p_key)));
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_wrapped_quiz(text, bigint, jsonb), public.noel_wrapped_vote(text, text, bigint) from public, anon, authenticated;
grant execute on function public.noel_wrapped_quiz(text, bigint, jsonb), public.noel_wrapped_vote(text, text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== Migration 2027-02-02-noel-recus (PAS encore appliquée) =====
-- Après Noël : « Qu'as-tu reçu ? » (24 décembre 2026, demande de Dorian).
-- Avant : tout cadeau pris disparaissait tout seul le 26 décembre à 0 h. Maintenant : à partir du 25 décembre à MIDI (Paris), la personne
-- (ou qui gère sa liste) répond pour chaque cadeau qui avait été pris : reçu (il passe dans « Déjà reçus ») ou pas reçu (il reste sur sa liste
-- et redevient libre pour tout le monde). Tant qu'elle n'a pas répondu, il reste sur sa liste, et reste « pris » pour les autres (pas de doublon).
-- 1. noel_season_start : la bascule passe du 26 décembre 0 h au 25 décembre 12 h.
-- 2. noel_received : plus jamais automatique ; reçu = la personne l'a dit (received_at). Année : celle du Noël si c'est une réponse à la question.
-- 3. noel_received_answers : une réponse par cadeau et par Noël (journalisée, jamais effacée). `was` garde les prises et participations retirées par un
--    « pas reçu », pour l'annuler et pour prévenir ceux qui l'offraient.
-- 4. noel_received_ask(token) : ask (à valider : ma liste et celles que je gère), done (mes réponses, pour les corriger), wait (sur les listes des AUTRES),
--    given (ce que J'AI offert, et la réponse). noel_received_answer(token, gift, answer) : 'yes' | 'no' | 'again' (« plusieurs fois » : reçu, et j'en
--    veux bien encore) | null (annuler, dans les 10 minutes). L'administrateur peut répondre pour quelqu'un d'autre (grands-parents), jamais autrement que
--    par son propre droit sur sa propre liste.
-- 5. Notification « As-tu reçu tes cadeaux ? » (noel_received_push), puis un seul rappel 3 jours après.
-- Règle 1 : rien avant le 25 décembre midi (tout part de noel_season_start, côté serveur) ; ensuite, seulement ce qui avait été pris AVANT.
--   Jamais qui l'offrait, et une prise faite depuis n'est jamais visible (corriger un « pas reçu » répond pareil, repris ou non).
-- Aucune donnée modifiée. À appliquer en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord. Migration AVANT la page.
-- Appliquée après le 25 décembre midi, elle remet « à valider » ce que l'ancienne règle avait rangé dans « Déjà reçus » : rien n'est perdu.

-- Début de la saison en cours : le dernier 25 décembre à midi (Paris) passé à la date donnée.
create or replace function public.noel_season_start(p_at timestamptz default now())
returns timestamptz language sql stable set search_path = public as $$
  select case when p_at >= make_timestamptz(y, 12, 25, 12, 0, 0, 'Europe/Paris') then make_timestamptz(y, 12, 25, 12, 0, 0, 'Europe/Paris')
              else make_timestamptz(y - 1, 12, 25, 12, 0, 0, 'Europe/Paris') end
    from (select extract(year from p_at at time zone 'Europe/Paris')::int as y) t
$$;

create table public.noel_received_answers (
  gift_id bigint not null references public.noel_gifts(id),
  year int not null,                                                    -- le Noël concerné
  answer text check (answer in ('yes', 'no', 'again')),                 -- null = réponse annulée
  member_id bigint not null references public.noel_members(id),         -- qui a répondu
  at timestamptz not null default now(),
  was jsonb,                                                            -- prises et participations retirées par un « pas reçu »
  primary key (gift_id, year)
);
alter table public.noel_received_answers enable row level security;
revoke all on public.noel_received_answers from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_received_answers for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_received_answers for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_received_answers for each statement execute function public.noel_no_delete();

-- Année où le cadeau a été reçu, ou null. Seulement si la personne (ou qui gère sa liste) l'a dit : plus rien d'automatique.
create or replace function public.noel_received(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select coalesce((select a.year from public.noel_received_answers a where a.gift_id = g.id and a.answer = 'yes' order by a.year desc limit 1),
                  extract(year from g.received_at at time zone 'Europe/Paris')::int)
    from public.noel_gifts g where g.id = p_gift and g.received_at is not null
$$;

-- Moment où le cadeau a été déclaré reçu EN COURS D'ANNÉE (« Reçu en mai 2027 »), ou null (« Noël 2026 » s'il a été validé à Noël)
create or replace function public.noel_given_at(p_gift bigint)
returns timestamptz language sql stable set search_path = public as $$
  select g.received_at from public.noel_gifts g
   where g.id = p_gift and not exists (select 1 from public.noel_received_answers a where a.gift_id = g.id and a.answer = 'yes')
$$;

-- Le Noël (année) pour lequel la personne doit encore dire si elle a reçu ce cadeau, ou null : pris, partagé ou offert « plusieurs fois »
-- AVANT le dernier 25 décembre midi, ni reçu, ni retiré, et sans réponse pour ce Noël.
create or replace function public.noel_pending(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select y.year
    from public.noel_gifts g
    cross join lateral (
      select extract(year from public.noel_season_start(max(x.at) + interval '1 year') at time zone 'Europe/Paris')::int as year
        from (select c.claimed_at as at from public.noel_claims c where c.gift_id = g.id
              union all select s.created_at from public.noel_shares s where s.gift_id = g.id
              union all select mc.claimed_at from public.noel_multi_claims mc where mc.gift_id = g.id) x
       where x.at < public.noel_season_start()) y
   where g.id = p_gift and g.removed_at is null and g.received_at is null and y.year is not null
     and not exists (select 1 from public.noel_received_answers a where a.gift_id = g.id and a.year = y.year and a.answer is not null)
$$;
revoke all on function public.noel_season_start(timestamptz), public.noel_received(bigint), public.noel_given_at(bigint), public.noel_pending(bigint)
  from public, anon, authenticated;

create or replace function public.noel_received_ask(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s0 timestamptz := public.noel_season_start();
        v_recent boolean := now() < public.noel_season_start() + interval '60 days';
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'year', extract(year from s0 at time zone 'Europe/Paris')::int,
    -- À valider : ma liste et celles que je gère. Jamais qui l'offrait.
    'ask', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url, 'price', g.price, 'multi', g.multi,
                              'details', concat_ws(' · ', g.size, g.color), 'owner', o.id, 'name', o.name, 'year', public.noel_pending(g.id))
                            order by o.id <> me.id, o.name, g.top desc, g.rank nulls last, g.created_at, g.id)
        from public.noel_gifts g join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where (o.id = me.id or public.noel_manages(me.id, o.id)) and public.noel_pending(g.id) is not null), '[]'::jsonb),
    -- Réponses déjà données depuis ce Noël, pour les revoir et les corriger
    'done', case when v_recent then coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url, 'multi', g.multi,
                              'owner', o.id, 'name', o.name, 'answer', a.answer) order by o.id <> me.id, o.name, a.at)
        from public.noel_received_answers a join public.noel_gifts g on g.id = a.gift_id join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where a.answer is not null and a.at >= s0 and g.removed_at is null and (o.id = me.id or public.noel_manages(me.id, o.id))), '[]'::jsonb) else '[]'::jsonb end,
    -- Sur les listes des AUTRES que je vois : offert à Noël, en attente de sa réponse (jamais sur la mienne)
    'wait', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'owner', o.id) order by g.id)
        from public.noel_gifts g join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where o.id <> me.id and not g.multi and public.noel_sees(me.id, o.id) and public.noel_pending(g.id) is not null), '[]'::jsonb),
    -- Ce que J'AI offert à Noël : sa réponse. `free` : pas reçu, de nouveau libre
    'given', coalesce((select jsonb_agg(jsonb_build_object('id', z.id, 'title', z.title, 'image', z.image, 'owner', z.owner, 'name', z.name, 'multi', z.multi,
                              'state', z.state, 'free', z.free) order by z.name, z.title)
        from (
          select distinct on (g.id) g.id, g.title, g.image_url as image, o.id as owner, o.name, g.multi,
                 case when g.removed_at is not null then 'removed' when g.received_at is not null then 'yes'
                      when public.noel_pending(g.id) is not null then 'wait'
                      else coalesce((select a.answer from public.noel_received_answers a where a.gift_id = g.id and a.answer is not null order by a.year desc limit 1), 'wait') end as state,
                 g.removed_at is null and g.received_at is null
                   and not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                   and not exists (select 1 from public.noel_shares s where s.gift_id = g.id)
                   and (g.multi or not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))) as free,
                 x.at
            from (select c.gift_id, c.claimed_at as at from public.noel_claims c where c.member_id = me.id
                  union all select s.gift_id, s.created_at from public.noel_shares s where s.member_id = me.id
                  union all select mc.gift_id, mc.claimed_at from public.noel_multi_claims mc where mc.member_id = me.id
                  -- « Pas reçu » : ma prise a été retirée, je l'apprends ici
                  union all select a.gift_id, a.at - interval '1 year' from public.noel_received_answers a
                             where a.answer = 'no' and a.at >= s0 and exists (select 1
                               from jsonb_array_elements(coalesce(a.was -> 'claims', '[]'::jsonb) || coalesce(a.was -> 'shares', '[]'::jsonb)) w
                              where (w ->> 'member_id')::bigint = me.id)) x
            join public.noel_gifts g on g.id = x.gift_id
            join public.noel_members o on o.id = g.owner_id and o.removed_at is null
           where o.id <> me.id
             -- offert à nouveau depuis : c'est dans « J'offre », pas ici
             and not exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id and c.claimed_at >= s0)
             and not exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id and s.created_at >= s0)
             and x.at < s0
           order by g.id, x.at desc) z
       -- « en attente » : tant qu'il le faut ; les réponses et les cadeaux retirés : ceux de ce Noël, pendant 60 jours
       where z.state = 'wait' or z.state = 'removed' or (v_recent and z.at >= s0 - interval '1 year')), '[]'::jsonb));
end $$;

create or replace function public.noel_received_answer(p_token text, p_gift bigint, p_answer text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; old public.noel_received_answers;
        v_year int; v_was jsonb; s0 timestamptz := public.noel_season_start();
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- verrou sur la fiche, comme noel_take et noel_share
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  if g.id is null or g.owner_id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id) or me.is_admin) then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_answer is not null and p_answer not in ('yes', 'no', 'again') or p_answer = 'again' and not g.multi then
    return jsonb_build_object('error', 'invalid');
  end if;
  v_year := public.noel_pending(p_gift);
  if v_year is null then
    -- Déjà répondu depuis ce Noël : on peut corriger (60 jours), ou annuler tout de suite (10 minutes)
    select * into old from public.noel_received_answers a where a.gift_id = p_gift and a.answer is not null and a.at >= s0
       and now() < s0 + interval '60 days' and (p_answer is not null or a.at > now() - interval '10 minutes') order by a.year desc limit 1;
    if old.gift_id is null then return jsonb_build_object('error', 'denied'); end if;
    v_year := old.year;
    if old.answer = p_answer then return jsonb_build_object('ok', true); end if;
    if old.answer = 'yes' then
      update public.noel_gifts set received_at = null where id = p_gift;
    elsif old.answer = 'no' and not exists (select 1 from public.noel_claims where gift_id = p_gift)
          and not exists (select 1 from public.noel_shares where gift_id = p_gift)
          and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at)) then
      insert into public.noel_claims select * from jsonb_populate_recordset(null::public.noel_claims, coalesce(old.was -> 'claims', '[]'::jsonb));
      insert into public.noel_shares select * from jsonb_populate_recordset(null::public.noel_shares, coalesce(old.was -> 'shares', '[]'::jsonb));
    end if;
  end if;
  if p_answer is null then
    if old.gift_id is not null then
      update public.noel_received_answers set answer = null, was = null, member_id = me.id, at = now() where gift_id = p_gift and year = v_year;
    end if;
    return jsonb_build_object('ok', true);
  end if;
  if p_answer = 'yes' then
    update public.noel_gifts set received_at = now() where id = p_gift;
  elsif p_answer = 'no' and not g.multi then
    -- Pas reçu : le cadeau redevient libre. Les prises d'avant Noël sont gardées dans `was` (et au journal)
    v_was := jsonb_build_object(
      'claims', coalesce((select jsonb_agg(to_jsonb(c)) from public.noel_claims c where c.gift_id = p_gift and c.claimed_at < s0), '[]'::jsonb),
      'shares', coalesce((select jsonb_agg(to_jsonb(s)) from public.noel_shares s where s.gift_id = p_gift and s.created_at < s0), '[]'::jsonb));
    delete from public.noel_claims where gift_id = p_gift and claimed_at < s0;
    delete from public.noel_shares where gift_id = p_gift and created_at < s0;
  end if;
  insert into public.noel_received_answers(gift_id, year, answer, member_id, was) values (p_gift, v_year, p_answer, me.id, v_was)
    on conflict (gift_id, year) do update set answer = excluded.answer, member_id = excluded.member_id, at = now(), was = excluded.was;
  return jsonb_build_object('ok', true);
end $$;

-- « Je l'ai déjà reçu » (dans la modification d'un cadeau) : un cadeau encore à valider compte pour ce Noël. Même réponse, pris ou non (règle 1).
create or replace function public.noel_gift_received(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if exists (select 1 from public.noel_gifts where id = p_id and (owner_id = me.id or public.noel_manages(me.id, owner_id)))
     and public.noel_pending(p_id) is not null then
    return public.noel_received_answer(p_token, p_id, 'yes');
  end if;
  update public.noel_gifts set received_at = coalesce(received_at, now())
   where id = p_id and removed_at is null and (owner_id = me.id or public.noel_manages(me.id, owner_id));
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Participer : pas sur un cadeau offert au dernier Noël et pas encore validé (copie de la version en cours, plus cette ligne)
create or replace function public.noel_share(p_token text, p_gift bigint, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  -- Idée pour plusieurs : pas de participation, chacun offre sa propre version
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null or g.multi then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_amount is null or p_amount < 1 or p_amount >= 100000 then return jsonb_build_object('error', 'invalid'); end if;
  -- Offert au dernier Noël, la personne n'a pas encore dit si elle l'a reçu
  if public.noel_pending(p_gift) is not null then return jsonb_build_object('error', 'taken'); end if;
  if exists (select 1 from public.noel_claims where gift_id = p_gift)
     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at)) then
    return jsonb_build_object('error', 'taken');
  end if;
  insert into public.noel_shares(gift_id, member_id, amount) values (p_gift, me.id, round(p_amount, 2))
    on conflict (gift_id, member_id) do update set amount = excluded.amount;
  return jsonb_build_object('ok', true);
end $$;

-- « Je ne l'offre plus » : toujours possible tant que la personne n'a pas validé, plus après (copie de la version en cours)
create or replace function public.noel_release(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- Un cadeau validé à Noël, ou d'un Noël passé, ne se libère pas (il reviendrait sur la liste) ; un cadeau déclaré reçu cette saison, si
  if public.noel_received(p_gift) is not null
     and not exists (select 1 from public.noel_gifts g where g.id = p_gift and g.received_at >= public.noel_season_start() and public.noel_given_at(g.id) is not null) then
    return jsonb_build_object('error', 'denied');
  end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  -- Offre multi : seulement si elle est de cette saison (une offre d'un Noël passé reste)
  delete from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  return jsonb_build_object('ok', true);
end $$;

-- Notifications sur ce que j'offre : copie de la version en cours, sans les cadeaux d'un Noël passé
create or replace function public.noel_push_due_on(p_today date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_in7 date := p_today + 7;
  v_rappel boolean := extract(month from p_today) = 12 and extract(day from p_today) between 12 and 23;
  v_msgs jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('noel_push_due'));
  drop table if exists pd_who, pd_pairs, pd_idees, pd_anniv, pd_mine, pd_offre, pd_rappel;   -- appel répété dans la même transaction (essais)

  -- Personnes qui peuvent recevoir : un appareil abonné, un compte actif et au moins une session ouverte
  create temp table pd_who on commit drop as
    select m.id, (select min(s.created_at) from public.noel_push_subs s where s.member_id = m.id) as since
      from public.noel_members m
     where m.removed_at is null
       and exists (select 1 from public.noel_push_subs s where s.member_id = m.id)
       and exists (select 1 from public.noel_sessions x where x.member_id = m.id);

  -- Listes des AUTRES que je vois et avec qui je partage un groupe (jamais la mienne, jamais celles que je gère)
  create temp table pd_pairs on commit drop as
    select w.id as member_id, w.since, o.id as owner_id, o.name as owner_name, o.birth_month, o.birth_day
      from pd_who w join public.noel_members o on o.id <> w.id and o.removed_at is null and o.has_list
     where not public.noel_manages(w.id, o.id)
       and public.noel_sees(w.id, o.id)
       and exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                    where a.member_id = w.id and b.member_id = o.id);

  -- 1. Nouvelles idées : depuis l'abonnement, la dernière visite de la liste et la dernière annonce ; 15 min d'attente ; 6 h entre deux
  create temp table pd_idees on commit drop as
    select p.member_id, p.owner_id, p.owner_name, count(*) as n
      from pd_pairs p join public.noel_gifts g on g.owner_id = p.owner_id
     where g.removed_at is null and public.noel_received(g.id) is null
       and g.created_at < now() - interval '15 minutes'
       and g.created_at > greatest(p.since,
             (select ls.seen_at from public.noel_list_seen ls where ls.member_id = p.member_id and ls.owner_id = p.owner_id),
             (select ps.at from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '6 hours')
     group by p.member_id, p.owner_id, p.owner_name;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'idees', owner_id from pd_idees
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- 2. Anniversaire dans 7 jours (29 février : le 28 les années non bissextiles), une fois par an
  create temp table pd_anniv on commit drop as
    select p.member_id, p.owner_id, p.owner_name from pd_pairs p
     where p.birth_month is not null
       and (( p.birth_month = extract(month from v_in7) and p.birth_day = extract(day from v_in7))
         or ( p.birth_month = 2 and p.birth_day = 29 and extract(month from v_in7) = 2 and extract(day from v_in7) = 28
              and extract(day from (date_trunc('year', v_in7) + interval '1 month 28 days')::date) <> 29))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'anniv' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '300 days');
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'anniv', owner_id from pd_anniv
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Ce que chacun offre en ce moment sur les listes des AUTRES (comme noel_home.offering) : prise seule, participation, offre multi
  create temp table pd_mine on commit drop as
    select w.id as member_id, w.since, x.gift_id, x.at, x.bought
      from pd_who w
      join lateral (
        select c.gift_id, c.claimed_at as at, c.bought from public.noel_claims c where c.member_id = w.id
        union all
        -- À plusieurs : « acheté » ne compte que pour celui qui s'occupe de l'achat ; les autres n'ont rien à acheter (bought vrai)
        select s.gift_id, s.created_at, not s.buyer or s.bought from public.noel_shares s where s.member_id = w.id
        union all
        select mc.gift_id, mc.claimed_at, mc.bought from public.noel_multi_claims mc where mc.member_id = w.id and public.noel_multi_open(mc.claimed_at)) x on true
      join public.noel_gifts g on g.id = x.gift_id
     where g.owner_id <> w.id
       -- jamais ce qui était offert à un Noël passé : plus rien à acheter, plus d'alerte
       and x.at >= public.noel_season_start() and (public.noel_received(g.id) is null or g.received_at >= public.noel_season_start());

  -- 3. Un cadeau que j'offre a été modifié, retiré ou déclaré reçu : 15 min après, une fois par changement, après mon abonnement
  create temp table pd_offre on commit drop as
    select y.member_id, y.gift_id, y.ev, y.kind, o.id as owner_id, o.name as owner_name, g.title
      from (select m.member_id, m.gift_id, m.since,
                   case when g.removed_at is not null then 'removed' when g.received_at is not null then 'received' else 'changed' end as kind,
                   greatest(case when g.changed_at > m.at then g.changed_at end,
                            case when g.removed_at > m.at then g.removed_at end,
                            case when g.received_at > m.at then g.received_at end) as ev
              from pd_mine m join public.noel_gifts g on g.id = m.gift_id) y
      join public.noel_gifts g on g.id = y.gift_id
      join public.noel_members o on o.id = g.owner_id
     where y.ev is not null and y.ev > y.since and y.ev < now() - interval '15 minutes'
       and y.ev > coalesce((select po.at from public.noel_push_offer po where po.member_id = y.member_id and po.gift_id = y.gift_id), '-infinity');
  insert into public.noel_push_offer(member_id, gift_id, at) select member_id, gift_id, ev from pd_offre
  on conflict (member_id, gift_id) do update set at = excluded.at;

  -- 4. Rappel avant Noël (12 au 23 décembre), une fois par an, s'il reste quelque chose à acheter
  create temp table pd_rappel on commit drop as
    select m.member_id, count(*) as n
      from pd_mine m join public.noel_gifts g on g.id = m.gift_id
     where v_rappel and not m.bought and g.removed_at is null and public.noel_received(g.id) is null
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = m.member_id and ps.kind = 'rappel' and ps.owner_id = m.member_id
                        and ps.at > now() - interval '300 days')
     group by m.member_id;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'rappel', member_id from pd_rappel
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Un message par personne et par type (plusieurs listes : un seul message), puis un envoi par appareil
  with msg as (
    select member_id,
           case when count(*) = 1 then '🎁 ' || min(owner_name) || case when sum(n) > 1 then ' a ajouté ' || sum(n) || ' idées' else ' a ajouté une idée' end
                else '🎁 Nouvelles idées sur ' || count(*) || ' listes' end as title,
           case when count(*) = 1 then 'Touche pour voir sa liste.'
                else string_agg(owner_name, ', ' order by owner_name) || ' ont ajouté des idées.' end as body,
           case when count(*) = 1 then '/#liste/' || min(owner_id) else '/#' end as url,
           'idees' as tag
      from pd_idees group by member_id
    union all
    select member_id, '🎂 Anniversaire de ' || owner_name || ' dans 7 jours', 'Regarde sa liste pour trouver une idée.',
           '/#liste/' || owner_id, 'anniv-' || owner_id
      from pd_anniv
    union all
    select member_id,
           case when count(*) > 1 then '⚠️ ' || count(*) || ' cadeaux que tu offres ont changé'
                when min(kind) = 'removed' then '⚠️ ' || min(owner_name) || ' a retiré un cadeau que tu offrais'
                when min(kind) = 'received' then '⚠️ ' || min(owner_name) || ' a déjà reçu un cadeau que tu offres'
                else '⚠️ ' || min(owner_name) || ' a modifié un cadeau que tu offres' end,
           case when count(*) > 1 then 'Regarde « J''offre » avant d''acheter.'
                else '« ' || left(min(title), 60) || ' » : regarde « J''offre » avant d''acheter.' end,
           '/#offre', 'offre'
      from pd_offre group by member_id
    union all
    select member_id, '🎄 Noël approche',
           case when n > 1 then 'Il te reste ' || n || ' cadeaux à acheter.' else 'Il te reste un cadeau à acheter.' end || ' Touche pour voir « J''offre ».',
           '/#offre', 'rappel'
      from pd_rappel)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', msg.title, 'body', msg.body, 'url', msg.url, 'tag', msg.tag)), '[]'::jsonb)
    into v_msgs
    from msg join public.noel_push_subs s on s.member_id = msg.member_id;
  return jsonb_build_object('items', v_msgs);
end $$;

-- « As-tu reçu tes cadeaux ? » : à qui a des cadeaux à valider (sa liste, ou une liste qu'il gère), dès le 25 décembre midi, puis un rappel
-- 3 jours après ; plus rien après 21 jours.
alter table public.noel_push_sent drop constraint noel_push_sent_kind_check;
alter table public.noel_push_sent add constraint noel_push_sent_kind_check check (kind in ('idees', 'anniv', 'rappel', 'recus', 'recus2'));

create or replace function public.noel_received_push()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb; s0 timestamptz := public.noel_season_start();
begin
  if now() > s0 + interval '21 days' then return '[]'::jsonb; end if;
  with who as (
    select m.id, (select ps.at from public.noel_push_sent ps where ps.member_id = m.id and ps.owner_id = m.id and ps.kind = 'recus' and ps.at >= s0) as first
      from public.noel_members m
     where m.removed_at is null
       and exists (select 1 from public.noel_push_subs s where s.member_id = m.id)
       and exists (select 1 from public.noel_sessions x where x.member_id = m.id)
       and exists (select 1 from public.noel_gifts g where (g.owner_id = m.id or public.noel_manages(m.id, g.owner_id)) and public.noel_pending(g.id) is not null)),
  due as (
    insert into public.noel_push_sent(member_id, kind, owner_id)
      select w.id, case when w.first is null then 'recus' else 'recus2' end, w.id from who w
       where w.first is null
          or (w.first < now() - interval '3 days'
              and not exists (select 1 from public.noel_push_sent ps where ps.member_id = w.id and ps.owner_id = w.id and ps.kind = 'recus2' and ps.at >= s0))
      on conflict (member_id, kind, owner_id) do update set at = now()
    returning member_id)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', '🎁 As-tu reçu tes cadeaux ?',
           'body', 'Dis-le en quelques secondes : ce que tu n''as pas reçu reste sur ta liste.',
           'url', '/#recus', 'tag', 'recus')), '[]'::jsonb)
    into v from due d join public.noel_push_subs s on s.member_id = d.member_id;
  return v;
end $$;

create or replace function public.noel_push_due()
returns jsonb language sql security definer set search_path = public as $$
  select jsonb_build_object('items',
    coalesce(public.noel_push_due_on((now() at time zone 'Europe/Paris')::date) -> 'items', '[]'::jsonb) || public.noel_guest_push() || public.noel_received_push());
$$;

revoke all on function public.noel_received_push(), public.noel_push_due(), public.noel_push_due_on(date) from public, anon, authenticated;
grant execute on function public.noel_push_due(), public.noel_push_due_on(date) to service_role;
revoke all on function public.noel_received_ask(text), public.noel_received_answer(text,bigint,text) from public;
grant execute on function public.noel_received_ask(text), public.noel_received_answer(text,bigint,text) to anon, authenticated;

notify pgrst, 'reload schema';
