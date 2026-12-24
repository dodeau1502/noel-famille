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
