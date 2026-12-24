-- Soirée du 24 décembre : le jeu « Les paroles » (demande de Dorian). Une chanson connue joue avec ses paroles à la télé, la voix disparaît sur une phrase,
-- puis reprend ; chacun écrit la phrase manquante. À la révélation, la chanson la chante et les mots se remplissent.
-- À appliquer APRÈS 2027-02-02-noel-soiree-titres, en tant que noel_owner, AVANT la page. Aucune donnée touchée ; les fonctions redéfinies sont des copies exactes + « paroles ».
-- Les paroles viennent du fichier importé par Dorian, jamais du dépôt.

alter table public.noel_soiree_items drop constraint noel_soiree_items_game_check;
alter table public.noel_soiree_items add constraint noel_soiree_items_game_check check (game in ('blind','demi','stars','qdlf','picto','proche','pareil','paroles'));

-- Les mots d'une phrase, simplifiés un par un (« J'ai » = « jai ») ; un signe seul (« ! ») n'est pas un mot
create or replace function public.noel_soiree_words(p text)
returns text[] language sql immutable set search_path = public as $$
  select coalesce(array_agg(q.k order by q.o), '{}') from (select replace(public.noel_soiree_norm(w), ' ', '') as k, o from regexp_split_to_table(btrim(coalesce(p, '')), '[\s-]+') with ordinality t(w, o)) q where q.k <> ''
$$;

-- Quels mots de la phrase sont dans la réponse, dans le bon ordre (positions à partir de 0) ; une petite faute est acceptée dans un mot assez long
create or replace function public.noel_soiree_hits(p_given text, p_want text)
returns int[] language plpgsql immutable set search_path = public as $$
declare a text[] := public.noel_soiree_words(p_given); b text[] := public.noel_soiree_words(p_want); n int := cardinality(a); m int := cardinality(b); c int[]; w int := m + 1; i int; j int; res int[] := '{}';
  same boolean;
begin
  if n = 0 or m = 0 then return '{}'; end if;
  n := least(n, 60); c := array_fill(0, array[(n + 1) * w + 1]);
  for i in reverse n .. 1 loop for j in reverse m .. 1 loop
    same := a[i] = b[j] or (least(char_length(a[i]), char_length(b[j])) >= 4 and public.noel_soiree_lev(a[i], b[j]) <= case when least(char_length(a[i]), char_length(b[j])) >= 7 then 2 else 1 end);
    c[(i - 1) * w + j] := greatest(c[i * w + j], c[(i - 1) * w + j + 1], case when same then 1 + c[i * w + j + 1] else 0 end);
    if i < n and a[i] || a[i + 1] = b[j] then c[(i - 1) * w + j] := greatest(c[(i - 1) * w + j], 1 + c[(i + 1) * w + j + 1]); end if;   -- « qu il » pour « qu'il »
    if j < m and a[i] = b[j] || b[j + 1] then c[(i - 1) * w + j] := greatest(c[(i - 1) * w + j], 2 + c[i * w + j + 2]); end if;   -- « labas » pour « là-bas »
  end loop; end loop;
  i := 1; j := 1;
  while i <= n and j <= m loop
    if c[(i - 1) * w + j] = c[(i - 1) * w + j + 1] then j := j + 1;
    elsif c[(i - 1) * w + j] = c[i * w + j] then i := i + 1;
    elsif i < n and a[i] || a[i + 1] = b[j] and c[(i - 1) * w + j] = 1 + c[(i + 1) * w + j + 1] then res := res || (j - 1); i := i + 2; j := j + 1;
    elsif j < m and a[i] = b[j] || b[j + 1] and c[(i - 1) * w + j] = 2 + c[i * w + j + 2] then res := res || (j - 1) || j; i := i + 1; j := j + 2;
    else res := res || (j - 1); i := i + 1; j := j + 1; end if;
  end loop;
  return res;
end $$;

-- Un morceau du fichier importé → ce qui est public (combien de mots, la phrase d'avant) et ce qui est secret ; null s'il manque quelque chose
create or replace function public.noel_soiree_par_item(x jsonb)
returns jsonb language plpgsql stable set search_path = public as $$
declare l jsonb := x -> 'lines'; h int; n int; s numeric; e numeric; c0 numeric; c1 numeric; f numeric; w text[]; i int;
begin
  if btrim(coalesce(x ->> 'title', '')) = '' or coalesce(x ->> 'file', '') = '' or (x ->> 'file' ~ '^[a-z]+:' and x ->> 'file' !~ '^https://audio-ssl\.itunes\.apple\.com/') or jsonb_typeof(l) is distinct from 'array' then return null; end if;
  n := jsonb_array_length(l); h := (x ->> 'hide')::int; if n < 1 or n > 10 or h is null or h < 0 or h >= n then return null; end if;
  for i in 0 .. n - 1 loop if btrim(coalesce(l -> i ->> 'text', '')) = '' or (l -> i ->> 't') is null or (i > 0 and (l -> i ->> 't')::numeric <= (l -> (i - 1) ->> 't')::numeric) then return null; end if; end loop;
  s := greatest(0, coalesce((x ->> 'start')::numeric, 0)); e := coalesce((x ->> 'end')::numeric, 30);
  c0 := coalesce((x #>> '{cut,0}')::numeric, (l -> h ->> 't')::numeric); c1 := coalesce((x #>> '{cut,1}')::numeric, (l -> (h + 1) ->> 't')::numeric, e);
  w := public.noel_soiree_words(l -> h ->> 'text'); if cardinality(w) not between 1 and 30 or not (s <= c0 and c0 < c1 and c1 <= e) then return null; end if;
  f := case when h > 0 and c0 - (l -> (h - 1) ->> 't')::numeric between 1 and 8 then (l -> (h - 1) ->> 't')::numeric - .3 else c0 - 4 end;   -- la révélation repart de la phrase d'avant
  return jsonb_build_object('payload', jsonb_build_object('title', x ->> 'title', 'artist', coalesce(x ->> 'artist', ''), 'n', cardinality(w), 'before', case when h > 0 then l -> (h - 1) ->> 'text' end, 'after', l -> (h + 1) ->> 'text'),
    'secret', jsonb_build_object('title', x ->> 'title', 'artist', coalesce(x ->> 'artist', ''), 'text', l -> h ->> 'text', 'file', x ->> 'file', 'year', x -> 'year', 'art', case when x ->> 'art' ~ '^https://[a-z0-9-]+\.mzstatic\.com/' then x -> 'art' end,
      'start', s, 'end', e, 'cut', jsonb_build_array(c0, c1), 'from', greatest(s, f), 'hide', h, 'mode', case when x ->> 'mode' in ('sans','etouffe','silence') then x ->> 'mode' else 'sans' end,
      'lines', (select jsonb_agg(jsonb_build_object('t', (q ->> 't')::numeric, 'text', left(q ->> 'text', 140)) order by o) from jsonb_array_elements(l) with ordinality t(q, o))));
exception when others then return null;   -- un nombre mal écrit dans le fichier : le morceau est signalé, le reste passe
end $$;

-- Points : la part des mots trouvés sur 10, + 5 si toute la phrase y est. Écrire beaucoup de mots en trop fait baisser la part.
create or replace function public.noel_soiree_score_par(p_sid bigint, p_item bigint)
returns void language plpgsql security definer set search_path = public as $$
declare s public.noel_soirees; it public.noel_soiree_items; r record; b int; bst int; m int; h int[]; n int; k int;
begin
  select * into s from public.noel_soirees where id = p_sid; select * into it from public.noel_soiree_items where id = p_item;
  m := case when coalesce((s.state ->> 'x2')::boolean, false) then 2 else 1 end; n := greatest(1, cardinality(public.noel_soiree_words(it.secret ->> 'text')));
  for r in select * from public.noel_soiree_answers where item_id = p_item and step = 'main' loop
    h := public.noel_soiree_hits(r.value ->> 'text', it.secret ->> 'text'); k := cardinality(h);
    b := round(10.0 * k / greatest(n, cardinality(public.noel_soiree_words(r.value ->> 'text')) - 2))::int + case when k = n then 5 else 0 end;
    bst := case when (s.state #> '{game,boost}') @> to_jsonb(r.player_id) then b / 2 else 0 end;
    update public.noel_soiree_answers set correct = k = n, points = (b + bst) * m, detail = jsonb_build_object('base', b, 'speed', 0, 'boost', bst, 'm', m, 'hits', to_jsonb(h))
     where item_id = p_item and step = 'main' and player_id = r.player_id;
  end loop;
  perform public.noel_soiree_post(p_sid, p_item, 'main');
end $$;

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
    when p_game = 'paroles' then least(75, greatest(45, 2 * ((p_item.secret ->> 'end')::numeric - (p_item.secret ->> 'start')::numeric) + 5))   -- le temps de l'entendre deux fois
    else 20 end
$$;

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
    if it.game = 'blind' and p_value ->> 'pick' in ('title','artist') then   -- titre OU artiste touché dans la liste : exact, et ne compte que pour ce qu'il est
      v_n := (select count(*) from (select it.secret ->> (p_value ->> 'pick') t union all select jsonb_array_elements_text(coalesce(it.secret -> ((p_value ->> 'pick') || 's'), '[]'::jsonb))) z
               where public.noel_soiree_norm(z.t) = public.noel_soiree_norm(txt));
      c_t := p_value ->> 'pick' = 'title' and v_n > 0; c_a := p_value ->> 'pick' = 'artist' and v_n > 0;
    elsif strpos(txt, ' — ') > 0 and coalesce(s.catalogue @> to_jsonb(txt), false) then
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
  if it.game in ('proche','pareil','paroles') and p_step = 'main' then
    if it.game = 'proche' then
      if jsonb_typeof(p_value -> 'n') is distinct from 'number' or (p_value ->> 'n')::numeric < 0 or (p_value ->> 'n')::numeric > 1000000000000 then return jsonb_build_object('error', 'invalid'); end if;
      p_value := jsonb_build_object('n', round((p_value ->> 'n')::numeric, 2));
    elsif it.game = 'paroles' then
      txt := btrim(regexp_replace(left(txt, 200), '\s+', ' ', 'g'));
      if cardinality(public.noel_soiree_words(txt)) = 0 then return jsonb_build_object('error', 'invalid'); end if;
      p_value := jsonb_build_object('text', txt);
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

create or replace function public.noel_soiree_state_base(p_token text, p_v bigint default null, p_react_after bigint default null)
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
    if it.game in ('proche','pareil','paroles') then
      if v_step = 'main' then
        g := g || jsonb_build_object('in', (select coalesce(jsonb_agg(a.player_id order by a.player_id), '[]'::jsonb) from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main'),
          'left', (select count(*) from public.noel_soiree_players p where p.soiree_id = s.id and p.active and p.last_seen > now() - interval '90 seconds'
              and not exists (select 1 from public.noel_soiree_answers a where a.item_id = it.id and a.player_id = p.id)));
      else
        g := g || jsonb_build_object('pts', (select coalesce(jsonb_object_agg(q.player_id, q.n), '{}'::jsonb) from (select x.player_id, sum(x.delta) as n from public.noel_soiree_points x where x.item_id = it.id group by 1) q));
        if it.game = 'proche' then
          sol := jsonb_build_object('answer', it.secret -> 'answer', 'fact', it.secret -> 'fact',
            'rows', (select coalesce(jsonb_agg(jsonb_build_object('player', a.player_id, 'n', a.value -> 'n', 'rank', a.detail -> 'rank') order by (a.value ->> 'n')::numeric, a.at), '[]'::jsonb) from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main'));
        elsif it.game = 'paroles' then   -- les bonnes paroles, et combien de mots chacun avait (jamais ce qu'il a écrit) ; « wait » : les secondes avant que la chanson les chante
          sol := jsonb_build_object('text', it.secret -> 'text', 'art', it.secret -> 'art', 'year', it.secret -> 'year', 'wait', (it.secret -> 'cut' ->> 1)::numeric - (it.secret ->> 'from')::numeric,
            'rows', (select coalesce(jsonb_agg(jsonb_build_object('player', a.player_id, 'n', jsonb_array_length(a.detail -> 'hits')) order by a.points desc, a.at), '[]'::jsonb) from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main'));
        else   -- un mot caché par l'animateur ne part ni à la télé ni sur les téléphones
          g := jsonb_set(g, '{groups}', coalesce((select jsonb_agg(case when (e ->> 'hide') = 'true' then e - 'k' - 'label' else e - 'k' end order by o) from jsonb_array_elements(g -> 'groups') with ordinality t(e, o)), '[]'::jsonb));
        end if;
      end if;
      if pl.id is not null then g := g || jsonb_build_object('mine', (select a.value || jsonb_build_object('rank', a.detail -> 'rank', 'hits', a.detail -> 'hits') from public.noel_soiree_answers a where a.item_id = it.id and a.step = 'main' and a.player_id = pl.id)); end if;
    end if;
    if sol is not null then g := g || jsonb_build_object('solution', sol); end if;
    if res is not null then g := g || jsonb_build_object('results', res); end if;
    -- télé et joueurs : les infos de lecture audio (jamais la réponse)
    if me.is_admin and it.game in ('blind','demi') then
      g := g || jsonb_build_object('media', jsonb_build_object('file', it.secret -> 'file', 'start', it.secret -> 'start', 'len', it.secret -> 'len', 'offset', it.secret -> 'offset', 'bips', it.secret -> 'bips'));
    end if;
    -- Les paroles : la télé reçoit les phrases et leurs moments ; celle à deviner est vide jusqu'à la réponse
    if me.is_admin and it.game = 'paroles' then
      g := g || jsonb_build_object('media', jsonb_build_object('file', it.secret -> 'file', 'start', it.secret -> 'start', 'end', it.secret -> 'end', 'from', it.secret -> 'from', 'cut', it.secret -> 'cut', 'mode', it.secret -> 'mode', 'hide', it.secret -> 'hide',
        'lines', case when v_step = 'main' then jsonb_set(it.secret -> 'lines', array[it.secret ->> 'hide', 'text'], 'null'::jsonb) else it.secret -> 'lines' end));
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

create or replace function public.noel_soiree_setup(p_token text, p_group bigint, p_content jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; x jsonb; y jsonb; v_ids bigint[]; lg text; mid bigint; pid bigint; i int; n int;
  problems jsonb := '[]'::jsonb; unknown jsonb := '[]'::jsonb; pgm jsonb := '[]'::jsonb; suggest jsonb := '[]'::jsonb; mem bigint[]; d text;
  titles jsonb := '{"blind":"Blind test","demi":"0,1 seconde","paroles":"Les paroles","repas":"Le repas","stars":"Cette star est née le même jour que…","qdlf":"Qui dans la famille… ?","proche":"Le plus proche","pareil":"Tous pareil","reveal":"Révélations des missions","cadeaux":"Les cadeaux","wrapped":"Le Wrapped"}';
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
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'paroles', '[]'::jsonb)) loop
    i := i + 1; y := public.noel_soiree_par_item(x);
    if y is null then problems := problems || to_jsonb('paroles ' || i || coalesce(' (' || (x ->> 'title') || ')', '') || ' : il manque le morceau, les phrases ou leurs moments'); continue; end if;
    insert into public.noel_soiree_items(soiree_id, game, ord, payload, secret) values (s.id, 'paroles', i, y -> 'payload', y -> 'secret'); end loop;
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
  elsif it.game = 'paroles' then
    if st = 'main' then
      perform public.noel_soiree_score_par(p_sid, it.id);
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

create or replace function public.noel_soiree_control_do(p_token text, p_group bigint, p_action text, p_args jsonb default '{}'::jsonb)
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
      if a ->> 'screen' <> 'transition' or a ->> 'key' not in ('blind','demi','stars','qdlf','proche','pareil','paroles','reveal') then return jsonb_build_object('error', 'invalid'); end if;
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
    if r = 'done' and g ->> 'kind' in ('blind','demi','proche','pareil','paroles') and coalesce((a ->> 'chain')::boolean, false)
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
    if g ->> 'kind' is null or g ->> 'kind' not in ('demi','blind','paroles') then return jsonb_build_object('error', 'invalid'); end if;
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

revoke all on function public.noel_soiree_words(text), public.noel_soiree_hits(text, text), public.noel_soiree_par_item(jsonb), public.noel_soiree_score_par(bigint, bigint) from public, anon, authenticated;

notify pgrst, 'reload schema';
