-- Soirée : « classement censuré » (demande de Dorian, 25 décembre, soirée en cours) : à partir du moment où il le choisit, plus personne ne voit
-- ni places ni scores, jusqu'au podium. Caché ICI : ni la télé ni les téléphones ne reçoivent les vrais nombres (la télécommande les garde).
-- Après 2027-02-09-noel-soiree-qdlf-libre, en noel_owner, AVANT la page. Aucune donnée touchée.

-- Le classement sans rien qui le trahisse : ni score, ni place, ni écart, ni « Remontée » (les derniers), et les joueurs dans un ordre fixe
create or replace function public.noel_soiree_censor(p_r jsonb)
returns jsonb language plpgsql immutable set search_path = public as $$
declare r jsonb := p_r;
begin
  r := jsonb_set(r, '{board}', coalesce((select jsonb_agg(b || '{"score":0,"rank":0}'::jsonb order by (b ->> 'player')::bigint) from jsonb_array_elements(r -> 'board') b), '[]'::jsonb));
  if jsonb_typeof(r -> 'me') = 'object' then
    r := jsonb_set(r, '{me}', (r -> 'me') || '{"score":0,"rank":0,"gap":null,"ahead":null,"boost":false}'::jsonb); end if;
  if jsonb_typeof(r #> '{state,teams,list}') = 'array' then
    r := jsonb_set(r, '{state,teams,list}', coalesce((select jsonb_agg(t || '{"score":0,"rank":0}'::jsonb order by o) from jsonb_array_elements(r #> '{state,teams,list}') with ordinality x(t, o)), '[]'::jsonb)); end if;
  return r;
end $$;

-- Copie de 2027-02-09-noel-soiree-qdlf-libre, plus la censure
create or replace function public.noel_soiree_state(p_token text, p_v bigint default null, p_react_after bigint default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare r jsonb := public.noel_soiree_state_plus(p_token, p_v, p_react_after); sid bigint; mine bigint;
begin
  if r ? 'error' or r ? 'same' or (r ->> 'group') is null then return r; end if;
  select id into sid from public.noel_soirees where group_id = (r ->> 'group')::bigint;
  if r ? 'guesses' then
    r := jsonb_set(r, '{guesses}', (select to_jsonb(count(*)) from public.noel_soiree_notes n join public.noel_soiree_players p on p.id = n.guesser_id where p.soiree_id = sid)); end if;
  if r #>> '{state,game,kind}' = 'qdlf' then   -- l'animateur ne joue pas, mais on peut voter pour lui
    r := jsonb_set(r, '{state,game,extra}', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name) order by m.id), '[]'::jsonb) from public.noel_members m
      where m.is_admin and m.removed_at is null and not exists (select 1 from public.noel_soiree_players p where p.soiree_id = sid and m.id = any(p.members)))); end if;
  if coalesce((r #>> '{state,hide}')::boolean, false) and r #>> '{state,screen}' is distinct from 'podium' then r := public.noel_soiree_censor(r); end if;
  if r #>> '{state,screen}' is distinct from 'vote' or r #> '{state,vote}' is null then return r; end if;
  mine := (r #>> '{me,player}')::bigint;
  return jsonb_set(r, '{state,vote}', (r #> '{state,vote}') || jsonb_build_object(
    'counts', (select coalesce(jsonb_object_agg(q.game, q.n), '{}'::jsonb) from (select game, count(*) as n from public.noel_soiree_choices where soiree_id = sid group by game) q),
    'voted', (select coalesce(jsonb_agg(player_id order by at), '[]'::jsonb) from public.noel_soiree_choices where soiree_id = sid),
    'mine', (select to_jsonb(game) from public.noel_soiree_choices where soiree_id = sid and player_id = mine)));
end $$;

-- Copie de 2027-02-07 (points des missions), plus « hide_board » ; le podium montre tout et lève la censure ; « Annuler » ne la lève jamais par surprise
create or replace function public.noel_soiree_control(p_token text, p_group bigint, p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare res jsonb; sid bigint; st jsonb; me public.noel_members;
begin
  select id, state into sid, st from public.noel_soirees where group_id = p_group;
  if p_action = 'hide_board' then
    me := public.noel_auth(p_token);
    if me.id is null then return jsonb_build_object('error', 'session'); end if;
    if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
    if sid is null then return jsonb_build_object('error', 'soiree_off'); end if;
    perform public.noel_soiree_patch(sid, '{hide}', to_jsonb(coalesce((p_args ->> 'on')::boolean, true)));
    return jsonb_build_object('ok', true);
  end if;
  res := public.noel_soiree_control_plus(p_token, p_group, p_action, p_args);
  if res ? 'error' then return res; end if;
  if p_action = 'undo' then
    perform public.noel_soiree_mission_points(sid);
    perform public.noel_soiree_carnet_points(sid);
    if st ->> 'screen' is distinct from 'podium' and (select state -> 'hide' from public.noel_soirees where id = sid) is distinct from st -> 'hide' then
      perform public.noel_soiree_patch(sid, '{hide}', coalesce(st -> 'hide', 'false'::jsonb)); end if;
  elsif p_action = 'screen' and p_args ->> 'screen' = 'podium' and coalesce((st ->> 'hide')::boolean, false) then
    perform public.noel_soiree_patch(sid, '{hide}', 'false'::jsonb);
  end if;
  return res;
end $$;

revoke all on function public.noel_soiree_censor(jsonb) from public, anon, authenticated;
revoke all on function public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_control(text, bigint, text, jsonb) from public;
grant execute on function public.noel_soiree_state(text, bigint, bigint), public.noel_soiree_control(text, bigint, text, jsonb) to anon, authenticated;
notify pgrst, 'reload schema';
