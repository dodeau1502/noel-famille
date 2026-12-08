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
