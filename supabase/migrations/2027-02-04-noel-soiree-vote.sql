-- Soirée du 24 décembre : on vote pour le prochain jeu (demande de Dorian), et des équipes équilibrées.
-- À appliquer APRÈS 2027-02-03-noel-soiree-paroles, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Migration AVANT la page.
-- Le vote : l'animateur l'ouvre (noel_soiree_poll), chaque joueur touche un jeu (noel_soiree_pick, peut changer), il se clôt quand tous les joueurs
-- connectés ont voté ou quand l'animateur le ferme ; le plus de voix gagne, égalité ou aucune voix : au sort. Aucune donnée de liste touchée (règle 1).

create table public.noel_soiree_choices (
  soiree_id bigint not null references public.noel_soirees(id) on delete cascade,
  player_id bigint not null references public.noel_soiree_players(id) on delete cascade,
  game text not null,
  at timestamptz not null default clock_timestamp(),
  primary key (soiree_id, player_id)
);
alter table public.noel_soiree_choices enable row level security;
revoke all on public.noel_soiree_choices from public, anon, authenticated;

-- Compte les voix et ferme le vote
create or replace function public.noel_soiree_poll_close(p_sid bigint)
returns void language plpgsql security definer set search_path = public as $$
declare vt jsonb; win text;
begin
  select state -> 'vote' into vt from public.noel_soirees where id = p_sid;
  if vt is null or coalesce((vt ->> 'closed')::boolean, false) then return; end if;
  select o.key into win from jsonb_array_elements_text(vt -> 'options') o(key)
   order by (select count(*) from public.noel_soiree_choices c where c.soiree_id = p_sid and c.game = o.key) desc, random() limit 1;
  perform public.noel_soiree_patch(p_sid, '{vote}', vt || jsonb_build_object('closed', true, 'winner', win));
end $$;

create or replace function public.noel_soiree_poll(p_token text, p_group bigint, p_action text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; opts jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  select * into s from public.noel_soirees where group_id = p_group for update;
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  if p_action = 'open' then
    -- Les jeux du programme (non enlevés) qui ont encore au moins une question
    select coalesce(jsonb_agg(e ->> 'key' order by o), '[]'::jsonb) into opts
      from jsonb_array_elements(s.state -> 'program') with ordinality t(e, o)
     where e ->> 'key' in ('blind','demi','stars','qdlf','proche','pareil','paroles') and not coalesce((e ->> 'skipped')::boolean, false)
       and exists (select 1 from public.noel_soiree_items i where i.soiree_id = s.id and i.game = e ->> 'key' and i.done_at is null and not i.skipped);
    if jsonb_array_length(opts) < 2 then return jsonb_build_object('error', 'nothing'); end if;
    delete from public.noel_soiree_choices where soiree_id = s.id;
    perform public.noel_soiree_unset(s.id, 'game'); perform public.noel_soiree_unset(s.id, 'next');
    perform public.noel_soiree_patch(s.id, '{vote}', jsonb_build_object('options', opts, 'closed', false, 'winner', null));
    perform public.noel_soiree_patch(s.id, '{screen}', '"vote"');
  elsif p_action = 'close' then
    perform public.noel_soiree_poll_close(s.id);
  else
    return jsonb_build_object('error', 'invalid');
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_soiree_pick(p_token text, p_game text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; vt jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null then return jsonb_build_object('error', 'soiree_off'); end if;
  select * into s from public.noel_soirees where id = s.id for update;
  pl := public.noel_soiree_me_player(s.id, me);
  vt := s.state -> 'vote';
  if pl.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'denied'); end if;
  if s.state ->> 'screen' <> 'vote' or vt is null or coalesce((vt ->> 'closed')::boolean, false) then return jsonb_build_object('error', 'closed'); end if;
  if p_game is null or not (vt -> 'options') ? p_game then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_soiree_choices(soiree_id, player_id, game) values (s.id, pl.id, p_game)
    on conflict (soiree_id, player_id) do update set game = excluded.game, at = clock_timestamp();
  update public.noel_soiree_players set last_seen = now() where id = pl.id;
  if not exists (select 1 from public.noel_soiree_players p where p.soiree_id = s.id and p.active and p.last_seen > now() - interval '90 seconds'
                   and not exists (select 1 from public.noel_soiree_choices c where c.soiree_id = s.id and c.player_id = p.id)) then
    perform public.noel_soiree_poll_close(s.id);
  end if;
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true);
end $$;

-- L'état envoyé aux écrans : l'ancien, plus le détail du vote quand la télé est sur le vote
alter function public.noel_soiree_state(text, bigint, bigint) rename to noel_soiree_state_plus;
revoke all on function public.noel_soiree_state_plus(text, bigint, bigint) from public, anon, authenticated;

create or replace function public.noel_soiree_state(p_token text, p_v bigint default null, p_react_after bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb := public.noel_soiree_state_plus(p_token, p_v, p_react_after); sid bigint; mine bigint;
begin
  if r ? 'error' or r ? 'same' or (r ->> 'group') is null or r #>> '{state,screen}' is distinct from 'vote' or r #> '{state,vote}' is null then return r; end if;
  select id into sid from public.noel_soirees where group_id = (r ->> 'group')::bigint;
  mine := (r #>> '{me,player}')::bigint;
  return jsonb_set(r, '{state,vote}', (r #> '{state,vote}') || jsonb_build_object(
    'counts', (select coalesce(jsonb_object_agg(q.game, q.n), '{}'::jsonb) from (select game, count(*) as n from public.noel_soiree_choices where soiree_id = sid group by game) q),
    'voted', (select coalesce(jsonb_agg(player_id order by at), '[]'::jsonb) from public.noel_soiree_choices where soiree_id = sid),
    'mine', (select to_jsonb(game) from public.noel_soiree_choices where soiree_id = sid and player_id = mine)));
end $$;

-- Équipes : copie exacte de la télécommande, seul le tirage change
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
    -- équilibrées : les joueurs rangés par niveau (au hasard à niveau égal), puis distribués en serpent (1, 2, 2, 1…)
    select coalesce(array_agg(id order by case level when 'difficile' then 1 when 'moyen' then 2 else 3 end, random()), '{}') into ids
      from public.noel_soiree_players where soiree_id = s.id and active;
    if coalesce(array_length(ids, 1), 0) < n then return jsonb_build_object('error', 'invalid'); end if;
    for i in 1 .. n loop
      teams := teams || jsonb_build_array(jsonb_build_object('name', names[i], 'emoji', emojis[i], 'players', '[]'::jsonb));
    end loop;
    for i in 1 .. array_length(ids, 1) loop
      k := case when ((i - 1) / n) % 2 = 0 then (i - 1) % n else n - 1 - ((i - 1) % n) end;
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

revoke all on function public.noel_soiree_poll_close(bigint) from public, anon, authenticated;
revoke all on function public.noel_soiree_poll(text, bigint, text), public.noel_soiree_pick(text, text), public.noel_soiree_state(text, bigint, bigint),
  public.noel_soiree_control(text, bigint, text, jsonb) from public;
grant execute on function public.noel_soiree_poll(text, bigint, text), public.noel_soiree_pick(text, text), public.noel_soiree_state(text, bigint, bigint),
  public.noel_soiree_control(text, bigint, text, jsonb) to anon, authenticated;

notify pgrst, 'reload schema';
