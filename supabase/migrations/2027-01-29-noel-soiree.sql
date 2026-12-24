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
