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
