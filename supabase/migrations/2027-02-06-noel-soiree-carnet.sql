-- Soirée du 24 décembre : carnet en texte libre, deux changements de mission, missions ajoutées en cours de route (demande de Dorian).
-- À appliquer APRÈS 2027-02-04-noel-soiree-vote, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Migration AVANT la page.
-- Le carnet n'envoie plus aucune mission (ni vraie, ni leurre) : chacun écrit ce qu'il veut sur chaque joueur (noel_soiree_note). Un texte libre ne se corrige pas tout
-- seul : l'animateur touche « Trouvé » (noel_soiree_judge), et les points du carnet se recalculent. Chacun peut changer de mission 2 fois ; une mission quittée ne revient jamais.
-- Aucune donnée de liste touchée (règle 1).

create table public.noel_soiree_notes (
  guesser_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  target_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  text text not null check (char_length(text) between 1 and 500),
  ok boolean not null default false,
  at timestamptz not null default clock_timestamp(),
  primary key (guesser_id, target_id),
  check (guesser_id <> target_id)
);
create table public.noel_soiree_mission_past (
  player_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  mission_id bigint not null references public.noel_soiree_missions(id) on delete cascade,
  at timestamptz not null default clock_timestamp(),
  primary key (player_id, mission_id)
);
alter table public.noel_soiree_notes enable row level security;
alter table public.noel_soiree_mission_past enable row level security;
revoke all on public.noel_soiree_notes, public.noel_soiree_mission_past from public, anon, authenticated;
alter table public.noel_soiree_assign add column changes int not null default 0 check (changes between 0 and 2);

-- Soirée déjà commencée : missions données, points et réponses ne sont pas touchés. Les soupçons déjà cochés deviennent du texte, « Trouvé » s'ils étaient
-- justes (même résultat que l'ancien calcul) ; l'ancienne table reste en place, elle n'est plus lue.
insert into public.noel_soiree_notes(guesser_id, target_id, text, ok, at)
  select q.guesser_id, q.target_id, left(string_agg(m.public_text, ' / ' order by q.at), 500), coalesce(bool_or(a.mission_id = q.mission_id), false), min(q.at)
    from public.noel_soiree_guesses q join public.noel_soiree_missions m on m.id = q.mission_id left join public.noel_soiree_assign a on a.player_id = q.target_id
   group by q.guesser_id, q.target_id;
drop function public.noel_soiree_guess(text, bigint, bigint, boolean);

---------------------------------------------------------------------------
-- Carnet : un texte libre par personne
---------------------------------------------------------------------------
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
    'players', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'label', p.label, 'members', to_jsonb(p.members)) order by p.label)
        from public.noel_soiree_players p where p.soiree_id = s.id and p.id <> pl.id), '[]'::jsonb),
    'notes', coalesce((select jsonb_agg(jsonb_build_object('target', n.target_id, 'text', n.text)) from public.noel_soiree_notes n where n.guesser_id = pl.id), '[]'::jsonb));
end $$;

create or replace function public.noel_soiree_note(p_token text, p_target bigint, p_text text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; t text := btrim(coalesce(p_text, ''), E' \n\r\t');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  if coalesce((s.state ->> 'carnet_closed')::boolean, false) then return jsonb_build_object('error', 'closed'); end if;
  if p_target = pl.id or char_length(t) > 500 or not exists (select 1 from public.noel_soiree_players where id = p_target and soiree_id = s.id) then
    return jsonb_build_object('error', 'invalid'); end if;
  if t = '' then
    delete from public.noel_soiree_notes where guesser_id = pl.id and target_id = p_target;
  else   -- un texte modifié est à relire : « Trouvé » s'efface
    insert into public.noel_soiree_notes(guesser_id, target_id, text) values (pl.id, p_target, t)
      on conflict (guesser_id, target_id) do update set text = excluded.text, ok = false, at = clock_timestamp() where public.noel_soiree_notes.text <> excluded.text;
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- Points du carnet (+8 par mission trouvée, 5 au plus) et du secret gardé (+15) : toujours recalculés d'après les « Trouvé »,
-- cachés tant que la télé n'a pas montré qui a démasqué cette personne.
create or replace function public.noel_soiree_carnet_points(p_sid bigint)
returns void language plpgsql security definer set search_path = public as $$
declare st jsonb; rv jsonb;
begin
  select state into st from public.noel_soirees where id = p_sid;
  if coalesce((st ->> 'preview')::boolean, false) then return; end if;
  delete from public.noel_soiree_points where kind in ('discret','carnet') and player_id in (select id from public.noel_soiree_players where soiree_id = p_sid);
  if not coalesce((st ->> 'carnet_closed')::boolean, false) then return; end if;
  rv := nullif(st -> 'reveal', 'null'::jsonb);
  with shown as (
    select p.id, case when rv is null then coalesce((st ->> 'revealed')::boolean, false)
        else coalesce((select o.i - 1 < (rv ->> 'idx')::int or (o.i - 1 = (rv ->> 'idx')::int and rv ->> 'stage' = 'detectives')
                         from jsonb_array_elements_text(rv -> 'order') with ordinality o(id, i) where o.id::bigint = p.id), false) end as yes
      from public.noel_soiree_players p where p.soiree_id = p_sid),
  good as (
    select n.guesser_id, n.target_id, row_number() over (partition by n.guesser_id order by n.at, n.target_id) as k
      from public.noel_soiree_notes n join shown h on h.id = n.target_id where n.ok)
  insert into public.noel_soiree_points(player_id, delta, kind, note, hidden, reveal_player, reveal_stage)
    select x.player_id, 15, 'discret', 'personne ne l''a démasqué', not h.yes, x.player_id, 'detectives'
      from public.noel_soiree_assign x join shown h on h.id = x.player_id
     where x.done_at is not null and not exists (select 1 from public.noel_soiree_notes n where n.target_id = x.player_id and n.ok)
    union all
    select g.guesser_id, 8, 'carnet', 'a démasqué', not h.yes, g.target_id, 'detectives' from good g join shown h on h.id = g.target_id where g.k <= 5;
end $$;

create or replace function public.noel_soiree_close_carnet(p_sid bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not coalesce((select (state ->> 'preview')::boolean from public.noel_soirees where id = p_sid), false) then
    delete from public.noel_soiree_points where kind = 'mission' and player_id in (select id from public.noel_soiree_players where soiree_id = p_sid);
    insert into public.noel_soiree_points(player_id, delta, kind, note, hidden, reveal_player, reveal_stage)
      select x.player_id, 30, 'mission', 'mission accomplie', true, x.player_id, 'result'
        from public.noel_soiree_assign x join public.noel_soiree_players p on p.id = x.player_id where p.soiree_id = p_sid and x.done_at is not null;
  end if;
  update public.noel_soirees set state = jsonb_set(state, '{carnet_closed}', 'true'::jsonb), v = v + 1, updated_at = now() where id = p_sid;
  perform public.noel_soiree_carnet_points(p_sid);
end $$;

create or replace function public.noel_soiree_detectives(p_player bigint)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(n.guesser_id order by n.at, n.guesser_id), '[]'::jsonb) from public.noel_soiree_notes n where n.target_id = p_player and n.ok
$$;

-- L'animateur lit les textes et dit qui a trouvé (avant ou pendant les révélations)
create or replace function public.noel_soiree_judge(p_token text, p_guesser bigint, p_target bigint, p_found boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  s := public.noel_soiree_any(me);
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  update public.noel_soiree_notes n set ok = coalesce(p_found, false) from public.noel_soiree_players p
   where n.guesser_id = p_guesser and n.target_id = p_target and p.id = n.guesser_id and p.soiree_id = s.id;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  perform public.noel_soiree_carnet_points(s.id);
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true);
end $$;

---------------------------------------------------------------------------
-- Missions : deux changements par personne, sans retour en arrière
---------------------------------------------------------------------------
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
  return jsonb_build_object('ok', true, 'text', public.noel_soiree_mission_text(a), 'done', a.done_at is not null, 'note', a.note, 'left', 2 - a.changes,
    'level', (select level from public.noel_soiree_missions where id = a.mission_id), 'closed', coalesce((s.state ->> 'carnet_closed')::boolean, false));
end $$;

-- Une autre mission pour ce joueur : jamais une qu'il a déjà quittée ni celle de quelqu'un ; son niveau d'abord, et de préférence une que personne n'a vue
create or replace function public.noel_soiree_mission_swap(p_sid bigint, p_player bigint)
returns boolean language plpgsql security definer set search_path = public as $$
declare pl public.noel_soiree_players; m public.noel_soiree_missions; tgt bigint;
begin
  select * into pl from public.noel_soiree_players where id = p_player and soiree_id = p_sid;
  select x.* into m from public.noel_soiree_missions x
   where x.soiree_id = p_sid and not x.decoy and not exists (select 1 from public.noel_soiree_assign a where a.mission_id = x.id)
     and not exists (select 1 from public.noel_soiree_mission_past h where h.mission_id = x.id and h.player_id = p_player)
   order by (x.level = pl.level) desc, exists (select 1 from public.noel_soiree_mission_past h where h.mission_id = x.id), random() limit 1;
  if m.id is null then return false; end if;
  if m.text like '%{cible}%' then
    select id into tgt from public.noel_soiree_players where soiree_id = p_sid and id <> p_player order by active desc, random() limit 1; end if;
  insert into public.noel_soiree_mission_past(player_id, mission_id) select player_id, mission_id from public.noel_soiree_assign where player_id = p_player on conflict do nothing;
  update public.noel_soiree_assign set mission_id = m.id, target_player = tgt, done_at = null, note = null where player_id = p_player;
  update public.noel_soiree_notes set ok = false where target_id = p_player and ok;   -- ce qui était « Trouvé » visait l'ancienne mission
  return true;
end $$;

-- p_left : ce que le téléphone affichait. Si un envoi est répété (réseau coupé), le changement est déjà fait : on rend la mission actuelle, sans en dépenser un second.
create or replace function public.noel_soiree_mission_change(p_token text, p_left int)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; a public.noel_soiree_assign;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  select * into s from public.noel_soirees where id = s.id for update;   -- un changement à la fois : jamais la même mission pour deux personnes
  if coalesce((s.state ->> 'carnet_closed')::boolean, false) then return jsonb_build_object('error', 'closed'); end if;
  select * into a from public.noel_soiree_assign where player_id = pl.id;
  if a.player_id is null or a.done_at is not null then return jsonb_build_object('error', 'invalid'); end if;
  if p_left is distinct from 2 - a.changes then return public.noel_soiree_mission(p_token); end if;
  if a.changes >= 2 then return jsonb_build_object('error', 'limit'); end if;
  if not public.noel_soiree_mission_swap(s.id, pl.id) then return jsonb_build_object('error', 'nothing'); end if;
  update public.noel_soiree_assign set changes = changes + 1 where player_id = pl.id;
  perform public.noel_soiree_touch(s.id);
  return public.noel_soiree_mission(p_token);
end $$;

-- « Changer » de la télécommande : ne compte pas dans les deux changements de la personne
create or replace function public.noel_soiree_replace_mission(p_token text, p_player bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  s := public.noel_soiree_any(me);
  select * into s from public.noel_soirees where id = s.id for update;
  if not exists (select 1 from public.noel_soiree_assign a join public.noel_soiree_players p on p.id = a.player_id where p.id = p_player and p.soiree_id = s.id) then
    return jsonb_build_object('error', 'invalid'); end if;
  if not public.noel_soiree_mission_swap(s.id, p_player) then return jsonb_build_object('error', 'limit'); end if;
  update public.noel_soiree_assign set replaced = replaced + 1 where player_id = p_player;
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true);
end $$;

-- Ajouter des missions sans rien effacer (la soirée peut être en cours) ; un texte déjà là est ignoré
create or replace function public.noel_soiree_missions_add(p_token text, p_group bigint, p_missions jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  select * into s from public.noel_soirees where group_id = p_group;
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  if jsonb_typeof(p_missions) is distinct from 'array' or jsonb_array_length(p_missions) > 200
     or exists (select 1 from jsonb_array_elements(p_missions) x where char_length(coalesce(x ->> 'text', '')) not between 1 and 300) then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_soiree_missions(soiree_id, text, public_text, level, decoy)
    select s.id, q.t, q.t, q.l, false from (select distinct on (x ->> 'text') x ->> 'text' as t,
        case when x ->> 'level' in ('facile','moyen','difficile') then x ->> 'level' else 'moyen' end as l
      from jsonb_array_elements(p_missions) x where not coalesce((x ->> 'decoy')::boolean, false)) q
     where not exists (select 1 from public.noel_soiree_missions m where m.soiree_id = s.id and m.text = q.t);
  get diagnostics n = row_count;
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true, 'added', n, 'missions', (select count(*) from public.noel_soiree_missions where soiree_id = s.id and not decoy));
end $$;

---------------------------------------------------------------------------
-- Enveloppes : même réponse qu'avant, plus ce qui change
---------------------------------------------------------------------------
-- L'état : copie exacte de 2027-02-04-noel-soiree-vote, avec le nombre de textes écrits à la place des soupçons cochés (jamais leur contenu)
create or replace function public.noel_soiree_state(p_token text, p_v bigint default null, p_react_after bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb := public.noel_soiree_state_plus(p_token, p_v, p_react_after); sid bigint; mine bigint;
begin
  if r ? 'error' or r ? 'same' or (r ->> 'group') is null then return r; end if;
  select id into sid from public.noel_soirees where group_id = (r ->> 'group')::bigint;
  if r ? 'guesses' then
    r := jsonb_set(r, '{guesses}', (select to_jsonb(count(*)) from public.noel_soiree_notes n join public.noel_soiree_players p on p.id = n.guesser_id where p.soiree_id = sid)); end if;
  if r #>> '{state,screen}' is distinct from 'vote' or r #> '{state,vote}' is null then return r; end if;
  mine := (r #>> '{me,player}')::bigint;
  return jsonb_set(r, '{state,vote}', (r #> '{state,vote}') || jsonb_build_object(
    'counts', (select coalesce(jsonb_object_agg(q.game, q.n), '{}'::jsonb) from (select game, count(*) as n from public.noel_soiree_choices where soiree_id = sid group by game) q),
    'voted', (select coalesce(jsonb_agg(player_id order by at), '[]'::jsonb) from public.noel_soiree_choices where soiree_id = sid),
    'mine', (select to_jsonb(game) from public.noel_soiree_choices where soiree_id = sid and player_id = mine)));
end $$;

-- La télécommande : « Annuler » efface les points écrits depuis ; ceux du carnet se recalculent
alter function public.noel_soiree_control(text, bigint, text, jsonb) rename to noel_soiree_control_plus;
revoke all on function public.noel_soiree_control_plus(text, bigint, text, jsonb) from public, anon, authenticated;
create or replace function public.noel_soiree_control(p_token text, p_group bigint, p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare res jsonb := public.noel_soiree_control_plus(p_token, p_group, p_action, p_args); sid bigint;
begin
  if p_action = 'undo' and not res ? 'error' then
    select id into sid from public.noel_soirees where group_id = p_group;
    perform public.noel_soiree_carnet_points(sid);
  end if;
  return res;
end $$;

alter function public.noel_soiree_admin_view(text) rename to noel_soiree_admin_view_base;
revoke all on function public.noel_soiree_admin_view_base(text) from public, anon, authenticated;
create or replace function public.noel_soiree_admin_view(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r jsonb := public.noel_soiree_admin_view_base(p_token); sid bigint;
begin
  if r ? 'error' or (r ->> 'soiree') is null then return r; end if;
  sid := (r ->> 'soiree')::bigint;
  return r || jsonb_build_object(
    'notes', coalesce((select jsonb_agg(jsonb_build_object('guesser', n.guesser_id, 'target', n.target_id, 'text', n.text, 'found', n.ok) order by p.label)
        from public.noel_soiree_notes n join public.noel_soiree_players p on p.id = n.guesser_id where p.soiree_id = sid), '[]'::jsonb),
    'missions_left', (select count(*) from public.noel_soiree_missions m where m.soiree_id = sid and not m.decoy
        and not exists (select 1 from public.noel_soiree_assign a where a.mission_id = m.id)
        and not exists (select 1 from public.noel_soiree_mission_past h where h.mission_id = m.id)));
end $$;

-- Remise à zéro (répétitions) : les textes et les changements de mission aussi
create or replace function public.noel_soiree_reset(p_token text, p_group bigint, p_force boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare res jsonb := public.noel_soiree_reset_base(p_token, p_group, p_force); sid bigint;
begin
  if res ? 'error' then return res; end if;
  select id into sid from public.noel_soirees where group_id = p_group;
  if sid is not null then
    delete from public.noel_soiree_votes where item_id in (select id from public.noel_soiree_items where soiree_id = sid);
    delete from public.noel_soiree_undo where soiree_id = sid;
    delete from public.noel_soiree_notes where guesser_id in (select id from public.noel_soiree_players where soiree_id = sid);
    delete from public.noel_soiree_mission_past where player_id in (select id from public.noel_soiree_players where soiree_id = sid);
    update public.noel_soiree_assign set changes = 0 where player_id in (select id from public.noel_soiree_players where soiree_id = sid);
  end if;
  return res;
end $$;

---------------------------------------------------------------------------
-- Droits
---------------------------------------------------------------------------
revoke all on function public.noel_soiree_carnet_points(bigint), public.noel_soiree_close_carnet(bigint), public.noel_soiree_detectives(bigint),
  public.noel_soiree_mission_swap(bigint, bigint) from public, anon, authenticated;
revoke all on function public.noel_soiree_carnet(text), public.noel_soiree_note(text, bigint, text), public.noel_soiree_judge(text, bigint, bigint, boolean),
  public.noel_soiree_mission(text), public.noel_soiree_mission_change(text, int), public.noel_soiree_replace_mission(text, bigint),
  public.noel_soiree_missions_add(text, bigint, jsonb), public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_control(text, bigint, text, jsonb),
  public.noel_soiree_admin_view(text), public.noel_soiree_reset(text, bigint, boolean) from public;
grant execute on function public.noel_soiree_carnet(text), public.noel_soiree_note(text, bigint, text), public.noel_soiree_judge(text, bigint, bigint, boolean),
  public.noel_soiree_mission(text), public.noel_soiree_mission_change(text, int), public.noel_soiree_replace_mission(text, bigint),
  public.noel_soiree_missions_add(text, bigint, jsonb), public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_control(text, bigint, text, jsonb),
  public.noel_soiree_admin_view(text), public.noel_soiree_reset(text, bigint, boolean) to anon, authenticated;

notify pgrst, 'reload schema';
