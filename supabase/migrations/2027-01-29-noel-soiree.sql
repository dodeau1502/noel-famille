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
  updated_at timestamptz not null default now()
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
  game text not null check (game in ('blind','demi','stars','qdlf','picto')),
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
    when p_game = 'blind' and p_step = 'main' then coalesce((p_item.secret ->> 'len')::numeric, 20)
    when p_game = 'blind' then 15
    when p_game = 'demi' then 12
    when p_game = 'stars' then 20
    when p_game = 'qdlf' then 15
    when p_game = 'picto' then 50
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
    select player_id into fastest from public.noel_soiree_answers where item_id = p_item and step = p_step and correct and not posted order by at, player_id limit 1;
  end if;
  for a in select * from public.noel_soiree_answers where item_id = p_item and step = p_step and not posted loop
    update public.noel_soiree_answers set posted = true where item_id = a.item_id and step = a.step and player_id = a.player_id;
    if not a.correct or pre then continue; end if;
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
-- Réponses des joueurs
---------------------------------------------------------------------------

create or replace function public.noel_soiree_answer(p_token text, p_item bigint, p_step text, p_value jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; it public.noel_soiree_items; g jsonb;
  ok boolean := false; base int := 0; spd int := 0; bst int := 0; m int := 1; dt numeric; dur numeric; x2 boolean; txt text; old public.noel_soiree_answers;
  k int; pts int[] := array[10, 8, 6, 5, 4, 3, 2, 1];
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
  select * into old from public.noel_soiree_answers where item_id = p_item and step = p_step and player_id = pl.id;
  if old.player_id is not null and (it.game <> 'picto' or old.correct) then return jsonb_build_object('error', 'taken'); end if;
  txt := left(coalesce(p_value #>> '{text}', ''), 80);

  if it.game = 'blind' and p_step = 'main' then
    ok := (p_value ->> 'choice') ~ '^[0-3]$' and (p_value ->> 'choice')::int = (it.secret ->> 'correct')::int;
    base := 10; spd := round(5 * greatest(0, 1 - dt / 20))::int;
  elsif it.game = 'blind' and p_step = 'bonus' then
    ok := jsonb_typeof(p_value -> 'member') = 'number' and (it.secret -> 'born') @> (p_value -> 'member');
    base := 10;
  elsif it.game = 'demi' and p_step ~ '^p[0-7]$' then
    k := substr(p_step, 2)::int;
    if exists (select 1 from public.noel_soiree_answers where item_id = p_item and player_id = pl.id and correct) then return jsonb_build_object('error', 'taken'); end if;
    ok := public.noel_soiree_match(txt, coalesce(it.secret -> 'aliases', '[]'::jsonb));
    base := pts[k + 1];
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
  if ok and it.game in ('blind','stars','picto') and (g -> 'boost') @> to_jsonb(pl.id) then bst := base / 2; end if;
  if not ok then base := 0; spd := 0; bst := 0; end if;
  insert into public.noel_soiree_answers(item_id, step, player_id, value, correct, points, detail)
    values (p_item, p_step, pl.id, p_value, ok, (base + spd + bst) * m, jsonb_build_object('base', base, 'speed', spd, 'boost', bst, 'm', m))
  on conflict (item_id, step, player_id) do update set value = excluded.value, at = clock_timestamp(), correct = excluded.correct, points = excluded.points, detail = excluded.detail;
  update public.noel_soiree_players set last_seen = now() where id = pl.id;
  return jsonb_build_object('ok', true);   -- jamais « juste » ou « faux » avant la révélation
end $$;

-- Réécoute (demi-seconde) : majorité stricte des joueurs actifs qui n'ont pas encore trouvé ; 2 fois au plus par palier
create or replace function public.noel_soiree_replay_vote(p_token text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; g jsonb; v_step text; v_item bigint; n int; need int; votes int; r int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  g := s.state -> 'game'; v_step := g ->> 'step'; v_item := (g ->> 'item')::bigint;
  if g ->> 'kind' is distinct from 'demi' or v_step !~ '^p[0-7]$' or coalesce((g ->> 'closed')::boolean, false) then return jsonb_build_object('error', 'closed'); end if;
  r := coalesce((g ->> 'replays')::int, 0);
  if r >= 2 then return jsonb_build_object('error', 'limit'); end if;
  if exists (select 1 from public.noel_soiree_answers where item_id = v_item and player_id = pl.id and correct) then return jsonb_build_object('error', 'denied'); end if;
  insert into public.noel_soiree_answers(item_id, step, player_id, value) values (v_item, 'r' || substr(v_step, 2) || 'x' || r, pl.id, 'true'::jsonb) on conflict do nothing;
  select count(*) into need from public.noel_soiree_players p where p.soiree_id = s.id and p.active and p.last_seen > now() - interval '90 seconds'
     and not exists (select 1 from public.noel_soiree_answers a where a.item_id = v_item and a.player_id = p.id and a.correct);
  select count(*) into votes from public.noel_soiree_answers where item_id = v_item and step = 'r' || substr(v_step, 2) || 'x' || r;
  if votes * 2 > need then
    perform public.noel_soiree_patch(s.id, '{game}', (g || jsonb_build_object('replays', r + 1, 'replay_at', clock_timestamp())));
    return jsonb_build_object('ok', true, 'replay', true);
  end if;
  return jsonb_build_object('ok', true, 'votes', votes, 'need', need);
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
    ["zero1","🤯","Roi du 0,1 s"],["remontee","🔥","Remontée de la soirée"],["bonus","🎂","Mémoire des anniversaires"],["answers","🎯","Le plus régulier"]]';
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
    if v_step in ('answer','bonus_answer','found','done') or (it.game in ('stars','picto','blind') and coalesce((g ->> 'closed')::boolean, false))
       or (it.game = 'demi' and coalesce((g ->> 'closed')::boolean, false) and coalesce((g ->> 'found')::boolean, false)) then   -- demi : un palier fermé SANS gagnant ne révèle rien
      sol := case it.game
        when 'blind' then jsonb_build_object('title', it.secret -> 'title', 'artist', it.secret -> 'artist', 'correct', it.secret -> 'correct',
              'year', case when v_step in ('bonus_answer','done') then it.secret -> 'year' else null end,
              'born', case when v_step in ('bonus_answer','done') then it.secret -> 'born' else null end)
        when 'demi' then jsonb_build_object('title', it.secret -> 'title', 'artist', it.secret -> 'artist', 'found_step', g -> 'found_step',
          'finders', (select coalesce(jsonb_agg(p.label order by a.at), '[]'::jsonb) from public.noel_soiree_answers a join public.noel_soiree_players p on p.id = a.player_id
                       where a.item_id = it.id and a.step = g ->> 'found_step' and a.correct))
        when 'stars' then jsonb_build_object('members', it.secret -> 'members')
        when 'picto' then jsonb_build_object('word', it.secret -> 'word')
        else null end;
    end if;
    if it.game = 'qdlf' and (coalesce((g ->> 'closed')::boolean, false) or v_step = 'done') then
      res := coalesce((select jsonb_object_agg(k, c) from (select value ->> 'member' as k, count(*) as c from public.noel_soiree_answers where item_id = it.id and step = 'main' group by 1) z), '{}'::jsonb);
    end if;
    if sol is not null then g := g || jsonb_build_object('solution', sol); end if;
    if res is not null then g := g || jsonb_build_object('results', res); end if;
    -- télé et joueurs : les infos de lecture audio (jamais la réponse)
    if me.is_admin and it.game in ('blind','demi') then
      g := g || jsonb_build_object('media', jsonb_build_object('file', it.secret -> 'file', 'start', it.secret -> 'start', 'len', it.secret -> 'len', 'offset', it.secret -> 'offset'));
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

create or replace function public.noel_soiree_setup(p_token text, p_group bigint, p_content jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; x jsonb; y jsonb; v_ids bigint[]; lg text; mid bigint; pid bigint; i int; n int;
  problems jsonb := '[]'::jsonb; unknown jsonb := '[]'::jsonb; pgm jsonb := '[]'::jsonb; suggest jsonb := '[]'::jsonb; ch jsonb; k int; mem bigint[]; d text;
  titles jsonb := '{"blind":"Blind test","demi":"Une demi-seconde","repas":"Le repas","stars":"Cette star est née le même jour que…","qdlf":"Qui dans la famille… ?","picto":"Pictionary","reveal":"Révélations des missions","cadeaux":"Les cadeaux","wrapped":"Le Wrapped"}';
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_groups where id = p_group) or jsonb_typeof(p_content) is distinct from 'object' then return jsonb_build_object('error', 'invalid'); end if;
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
      select id into mid from public.noel_members where login = public.noel_login_key(y #>> '{}') and removed_at is null;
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
    i := i + 1; ch := coalesce(x -> 'choices', '[]'::jsonb);
    k := (select min(o.i - 1) from jsonb_array_elements(ch) with ordinality o(e, i) where public.noel_soiree_norm(o.e #>> '{}') = public.noel_soiree_norm((x ->> 'title') || ' ' || (x ->> 'artist')));
    if jsonb_array_length(ch) <> 4 or k is null then problems := problems || to_jsonb('blind ' || i || ' : 4 choix dont le bon (« titre — artiste »)'); continue; end if;
    insert into public.noel_soiree_items(soiree_id, game, ord, payload, secret) values (s.id, 'blind', i,
      jsonb_build_object('choices', ch, 'portugais', coalesce((x ->> 'portugais')::boolean, false)),
      jsonb_build_object('correct', k, 'year', x -> 'year', 'born', (select coalesce(jsonb_agg(mm.id), '[]'::jsonb) from jsonb_array_elements_text(coalesce(x -> 'born', '[]'::jsonb)) b join public.noel_members mm on mm.login = public.noel_login_key(b)),
        'file', x -> 'file', 'start', coalesce(x -> 'start', '0'::jsonb), 'len', coalesce(x -> 'len', '20'::jsonb), 'title', x -> 'title', 'artist', x -> 'artist'));
  end loop;
  suggest := coalesce((select jsonb_agg(distinct t) from (select e ->> 'title' as t from jsonb_array_elements(coalesce(p_content -> 'demi', '[]'::jsonb)) e
                union select e #>> '{}' from jsonb_array_elements(coalesce(p_content -> 'suggest_decoys', '[]'::jsonb)) e) q where t is not null), '[]'::jsonb);
  i := 0;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'demi', '[]'::jsonb)) loop
    i := i + 1;
    insert into public.noel_soiree_items(soiree_id, game, ord, payload, secret) values (s.id, 'demi', i, jsonb_build_object('suggest', suggest),
      jsonb_build_object('file', x -> 'file', 'offset', x -> 'offset', 'start', coalesce(x -> 'start', '0'::jsonb), 'title', x -> 'title', 'artist', x -> 'artist',
        'aliases', coalesce(x -> 'aliases', '[]'::jsonb) || jsonb_build_array(x -> 'title', x -> 'artist')));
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
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'picto', '[]'::jsonb)) loop
    i := i + 1; insert into public.noel_soiree_items(soiree_id, game, ord, secret) values (s.id, 'picto', i, jsonb_build_object('word', x #>> '{}')); end loop;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'missions', '[]'::jsonb)) loop
    insert into public.noel_soiree_missions(soiree_id, text, public_text, level, decoy) values (s.id, x ->> 'text', coalesce(x ->> 'public', x ->> 'text'),
      case when x ->> 'level' in ('facile','moyen','difficile') then x ->> 'level' else 'moyen' end, coalesce((x ->> 'decoy')::boolean, false));
  end loop;
  for x in select * from jsonb_array_elements(coalesce(p_content -> 'program', '[]'::jsonb)) loop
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
    if st ~ '^p[0-7]$' and not coalesce((g ->> 'closed')::boolean, false) then
      perform public.noel_soiree_post(p_sid, it.id, st);
      k := substr(st, 2)::int;
      select exists (select 1 from public.noel_soiree_answers where item_id = it.id and step = st and correct) into found;
      perform public.noel_soiree_patch(p_sid, '{game}', g || jsonb_build_object('closed', true, 'found', found or coalesce((g ->> 'found')::boolean, false),
        'found_step', case when found then to_jsonb(st) else g -> 'found_step' end));
      nxt := st;
    elsif st ~ '^p[0-7]$' then
      k := substr(st, 2)::int;
      if coalesce((g ->> 'found')::boolean, false) or k >= 7 then
        perform public.noel_soiree_patch(p_sid, '{game}', g || jsonb_build_object('step', 'answer', 'closed', true)); nxt := 'answer';
      else perform public.noel_soiree_open_step(p_sid, it, 'p' || (k + 1), jsonb_build_object('replays', 0, 'found', false)); nxt := 'p' || (k + 1); end if;
    else fin := true; end if;
  elsif it.game in ('stars','qdlf') then
    if st = 'main' then
      perform public.noel_soiree_post(p_sid, it.id, 'main');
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
    if a ->> 'screen' not in ('antenne','repas','transition','classement','podium','wrapped') then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{screen}', to_jsonb(a ->> 'screen'));
    if a ->> 'screen' in ('antenne','repas','classement','podium','wrapped') and g is not null then perform public.noel_soiree_unset(sid, 'game'); end if;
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
    extra := jsonb_build_object('boost', public.noel_soiree_boosted(sid), 'replays', 0, 'found', false, 'drawer', null);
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
    perform public.noel_soiree_patch(sid, '{screen}', '"game"');
    perform public.noel_soiree_open_step(sid, it, v_step, extra);
    if it.game <> 'picto' and (select (e ->> 'x2')::boolean from jsonb_array_elements(s.state -> 'program') e where e ->> 'key' = it.game limit 1) is not null then
      perform public.noel_soiree_patch(sid, '{x2}', to_jsonb(coalesce((select (e ->> 'x2')::boolean from jsonb_array_elements(s.state -> 'program') e where e ->> 'key' = it.game limit 1), false)));
    elsif it.game = 'picto' then
      perform public.noel_soiree_patch(sid, '{x2}', to_jsonb(coalesce((select (e ->> 'x2')::boolean from jsonb_array_elements(s.state -> 'program') e where e ->> 'key' = 'picto' limit 1), false)));
    end if;
  when 'next' then
    r := public.noel_soiree_advance(sid);
    return jsonb_build_object('ok', true, 'step', r);
  when 'skip_item' then
    update public.noel_soiree_items set skipped = true, done_at = coalesce(done_at, now()) where id = (a ->> 'item')::bigint and soiree_id = sid;
    if (g ->> 'item') = (a ->> 'item') then perform public.noel_soiree_unset(sid, 'game'); perform public.noel_soiree_patch(sid, '{screen}', '"antenne"'); end if;
    perform public.noel_soiree_touch(sid);
  when 'replay' then
    if g ->> 'kind' is distinct from 'demi' then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{game}', g || jsonb_build_object('replays', coalesce((g ->> 'replays')::int, 0) + 1, 'replay_at', clock_timestamp()));
  when 'timer' then
    if g is null then return jsonb_build_object('error', 'invalid'); end if;
    perform public.noel_soiree_patch(sid, '{game}', g || jsonb_build_object('deadline_at', clock_timestamp() + make_interval(secs => coalesce((a ->> 'secs')::numeric, 10)), 'closed', false));
  when 'next_palier' then
    -- « Palier suivant » : ferme le palier en cours (points écrits) puis ouvre le suivant, même si quelqu'un a trouvé
    if g ->> 'kind' is distinct from 'demi' or coalesce(g ->> 'step', '') !~ '^p[0-7]$' then return jsonb_build_object('error', 'invalid'); end if;
    select * into it from public.noel_soiree_items where id = (g ->> 'item')::bigint;
    perform public.noel_soiree_post(sid, it.id, g ->> 'step');
    if (g ->> 'step')::text = 'p7' then perform public.noel_soiree_patch(sid, '{game}', g || jsonb_build_object('step', 'answer', 'closed', true));
    else perform public.noel_soiree_open_step(sid, it, 'p' || (substr(g ->> 'step', 2)::int + 1), jsonb_build_object('replays', 0)); end if;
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
  pts int[] := array[10, 8, 6, 5, 4, 3, 2, 1]; g jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  s := public.noel_soiree_any(me); g := s.state -> 'game';
  select * into it from public.noel_soiree_items where id = p_item and soiree_id = s.id;
  select * into a from public.noel_soiree_answers where item_id = p_item and step = p_step and player_id = p_player;
  if it.id is null or a.player_id is null or it.game not in ('demi','picto') or a.posted then return jsonb_build_object('error', 'invalid'); end if;
  if it.game = 'demi' then base := pts[substr(p_step, 2)::int + 1];
  else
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
        where p.soiree_id = s.id and p.active and not exists (select 1 from public.noel_soiree_answers a where a.item_id = v_item and a.step = v_step and a.player_id = p.id)), '[]'::jsonb) end,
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
  public.noel_soiree_norm(text), public.noel_soiree_lev(text, text), public.noel_soiree_match(text, jsonb), public.noel_soiree_touch(bigint),
  public.noel_soiree_patch(bigint, text[], jsonb), public.noel_soiree_unset(bigint, text), public.noel_soiree_score(bigint), public.noel_soiree_board(bigint), public.noel_soiree_boosted(bigint),
  public.noel_soiree_flame(bigint), public.noel_soiree_of(public.noel_members), public.noel_soiree_any(public.noel_members),
  public.noel_soiree_me_player(bigint, public.noel_members), public.noel_wrapped_open(bigint), public.noel_soiree_wrapped_of(public.noel_members),
  public.noel_soiree_dur(text, text, public.noel_soiree_items), public.noel_soiree_open_step(bigint, public.noel_soiree_items, text, jsonb),
  public.noel_soiree_post(bigint, bigint, text), public.noel_soiree_mission_text(public.noel_soiree_assign), public.noel_soiree_close_carnet(bigint),
  public.noel_soiree_detectives(bigint), public.noel_soiree_advance(bigint), public.noel_soiree_titles(bigint)
  from public, anon, authenticated;
revoke all on function
  public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_answer(text, bigint, text, jsonb), public.noel_soiree_replay_vote(text),
  public.noel_soiree_draw(text, bigint, jsonb), public.noel_soiree_draw_undo(text, bigint), public.noel_soiree_strokes(text, bigint, bigint),
  public.noel_soiree_react(text, text), public.noel_soiree_mission(text), public.noel_soiree_mission_done(text, boolean, text), public.noel_soiree_carnet(text),
  public.noel_soiree_guess(text, bigint, bigint, boolean), public.noel_soiree_setup(text, bigint, jsonb), public.noel_soiree_phase(text, bigint, text),
  public.noel_soiree_control(text, bigint, text, jsonb), public.noel_soiree_points_fix(text, bigint, int, text), public.noel_soiree_validate(text, bigint, text, bigint),
  public.noel_soiree_assign_missions(text, jsonb), public.noel_soiree_replace_mission(text, bigint), public.noel_soiree_admin_view(text),
  public.noel_soiree_reset(text, bigint, boolean) from public;
grant execute on function
  public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_answer(text, bigint, text, jsonb), public.noel_soiree_replay_vote(text),
  public.noel_soiree_draw(text, bigint, jsonb), public.noel_soiree_draw_undo(text, bigint), public.noel_soiree_strokes(text, bigint, bigint),
  public.noel_soiree_react(text, text), public.noel_soiree_mission(text), public.noel_soiree_mission_done(text, boolean, text), public.noel_soiree_carnet(text),
  public.noel_soiree_guess(text, bigint, bigint, boolean), public.noel_soiree_setup(text, bigint, jsonb), public.noel_soiree_phase(text, bigint, text),
  public.noel_soiree_control(text, bigint, text, jsonb), public.noel_soiree_points_fix(text, bigint, int, text), public.noel_soiree_validate(text, bigint, text, bigint),
  public.noel_soiree_assign_missions(text, jsonb), public.noel_soiree_replace_mission(text, bigint), public.noel_soiree_admin_view(text),
  public.noel_soiree_reset(text, bigint, boolean) to anon, authenticated;

notify pgrst, 'reload schema';
