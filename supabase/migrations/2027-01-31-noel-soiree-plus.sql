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
