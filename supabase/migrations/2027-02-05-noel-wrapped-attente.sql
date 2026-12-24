-- Wrapped : trophée « La plus longue attente » (demande de Dorian, 24 décembre 2026), pour une idée « le lien, demain » restée sans lien ni photo.
-- Passe avant les autres trophées. Redéfinit noel_wrapped_table et noel_wrapped_trophies de 2027-02-01-noel-wrapped-plus. Aucune donnée, aucune prise (règle 1).
-- En tant que noel_owner (psql --single-transaction), AVANT la page.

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
      'promise', pr.title, 'pdays', (now() at time zone 'Europe/Paris')::date - (pr.created_at at time zone 'Europe/Paris')::date,
      'mins', case when m.id = any(p_umem) then (select coalesce(round(sum(u.n) / 60.0), 0) from public.noel_usage u where u.member_id = m.id and u.kind = 'screen') else 0 end,
      'visits', case when m.id = any(p_umem) then (select count(*) from public.noel_usage u where u.member_id = m.id and u.kind = 'visit') else 0 end
    ) order by m.id), '[]'::jsonb)
  from public.noel_members m
  cross join lateral (select count(*) n, coalesce(round(sum(x.price)), 0) total, count(*) filter (where x.price > 0) priced, round(avg(x.price) filter (where x.price > 0)) moyenne, max(x.price) top
                        from public.noel_gifts x where x.owner_id = m.id and x.removed_at is null and x.created_at >= p0) g
  cross join lateral (select count(*) n, count(*) filter (where k.reply is not null) r from public.noel_comments k
                       where k.list_id = m.id and k.removed_at is null and k.created_at >= p0 and not (k.author_id = any(p_ex))) c
  left join lateral (select x.title, x.created_at from public.noel_gifts x where x.owner_id = m.id and x.removed_at is null and x.created_at >= p0
                       and coalesce(x.url, '') = '' and x.image_url is null and x.title ~* '(lien|liste)' and x.title ~* 'demain' order by x.created_at, x.id limit 1) pr on true
  where m.id = any(p_mem)
$$;

create or replace function public.noel_wrapped_trophies(p_table jsonb)
returns jsonb language plpgsql stable set search_path = public as $$
declare k text; pick record; res jsonb := '[]'::jsonb; taken bigint[] := '{}'; mm record; fact text; emo text; ttl text; cut text; v_sugg int; k_now text;
  rules text[] := array['promise', 'voice', 'minimal', 'speed', 'looker', 'loyal', 'replier', 'cleaner', 'fan', 'loved', 'luxury', 'deco', 'dream', 'ideas', 'mods'];
begin
  select coalesce(sum((t ->> 'sugg')::int), 0) into v_sugg from jsonb_array_elements(p_table) t;
  foreach k in array rules loop
    k_now := k;
    select q.* into pick from (
      select x.*, case k
          when 'promise' then case when x.promise is not null and x.pdays >= 1 then x.pdays end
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
                                              topprice numeric, toptitle text, mins numeric, visits int, promise text, pdays int)
       where not (x.id = any(taken))) q
     where q.metric is not null order by q.metric desc, q.id limit 1;
    if found then
      taken := taken || pick.id;
      cut := case when length(pick.toptitle) > 27 then regexp_replace(left(pick.toptitle, 26), '\s+\S*$', '') || '…' else pick.toptitle end;
      select z.e, z.t into emo, ttl from (values ('promise', '⏳', 'La plus longue attente'), ('voice', '🛎️', 'Service client'), ('minimal', '🎯', 'Minimaliste'), ('speed', '⚡', 'Visite éclair'), ('looker', '👀', 'Juste pour regarder'),
        ('loyal', '🛋️', 'Pilier du site'), ('replier', '💬', 'Réponse garantie'), ('cleaner', '🧹', 'Grand ménage'), ('fan', '🙌', 'Supporter officiel'), ('loved', '💚', 'Liste adorée'),
        ('luxury', '💎', 'Goût de luxe'), ('deco', '🎨', 'Maître du décor'), ('dream', '🌠', 'Grand rêveur'), ('ideas', '💡', 'Machine à idées'), ('mods', '🌀', 'Esprit changeant')) z(k, e, t) where z.k = k_now;
      fact := case k
        when 'promise' then format('« %s » : %s jour%s qu''on attend', pick.promise, pick.pdays, case when pick.pdays > 1 then 's' else '' end)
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
      res := res || jsonb_build_array(jsonb_build_object('id', pick.id, 'name', pick.name, 'key', k, 'emoji', emo, 'title', ttl, 'fact', fact)
        || case when k = 'promise' then jsonb_build_object('gift', pick.promise, 'days', pick.pdays) else '{}'::jsonb end);
    end if;
  end loop;

  -- Personne d'oublié
  for mm in select x.id, x.name, x.ideas from jsonb_to_recordset(p_table) as x(id bigint, name text, ideas int) where not (x.id = any(taken)) order by x.id loop
    res := res || jsonb_build_array(jsonb_build_object('id', mm.id, 'name', mm.name, 'key', 'honor', 'emoji', '🎖️', 'title', 'Membre d''honneur',
      'fact', case when mm.ideas > 0 then format('%s idée%s sur sa liste', mm.ideas, case when mm.ideas > 1 then 's' else '' end) else 'Toujours dans les parages' end));
  end loop;
  return res;
end $$;

notify pgrst, 'reload schema';
