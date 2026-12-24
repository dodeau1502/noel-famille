-- Soirée : les 30 points d'une mission tombent dès « C'est fait ! » (demande de Dorian, 24 décembre, soirée en cours), et non plus aux révélations.
-- « Je me suis trompé », une mission changée ou redistribuée : les points repartent. +15 (personne n'a trouvé) et +8 (carnet) restent aux révélations.
-- Aucune mission, réponse ni autre point touché. La page ne change pas.

-- Remet les points de mission d'accord avec les missions faites (rejouable : jamais deux fois 30)
create or replace function public.noel_soiree_mission_points(p_sid bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.noel_soiree_points q using public.noel_soiree_players p
   where q.kind = 'mission' and p.id = q.player_id and p.soiree_id = p_sid
     and not exists (select 1 from public.noel_soiree_assign a where a.player_id = q.player_id and a.done_at is not null);
  update public.noel_soiree_points q set hidden = false, reveal_player = null, reveal_stage = null from public.noel_soiree_players p
   where q.kind = 'mission' and q.hidden and p.id = q.player_id and p.soiree_id = p_sid;
  if coalesce((select (state ->> 'preview')::boolean from public.noel_soirees where id = p_sid), false) then return; end if;
  insert into public.noel_soiree_points(player_id, delta, kind, note, hidden)
    select a.player_id, 30, 'mission', 'mission accomplie', false from public.noel_soiree_assign a join public.noel_soiree_players p on p.id = a.player_id
     where p.soiree_id = p_sid and a.done_at is not null and not exists (select 1 from public.noel_soiree_points q where q.player_id = a.player_id and q.kind = 'mission');
end $$;

create or replace function public.noel_soiree_assign_points()
returns trigger language plpgsql security definer set search_path = public as $$
declare sid bigint;
begin
  select soiree_id into sid from public.noel_soiree_players where id = case when tg_op = 'DELETE' then old.player_id else new.player_id end;
  if sid is not null then perform public.noel_soiree_mission_points(sid); end if;
  return null;
end $$;
drop trigger if exists noel_soiree_assign_points on public.noel_soiree_assign;
create trigger noel_soiree_assign_points after update of done_at or delete on public.noel_soiree_assign
  for each row execute function public.noel_soiree_assign_points();

-- Copie de 2027-01-29-noel-soiree, plus : une personne à la fois, et les écrans se mettent à jour tout de suite (v + 1)
create or replace function public.noel_soiree_mission_done(p_token text, p_done boolean, p_note text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s public.noel_soirees; pl public.noel_soiree_players; n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  s := public.noel_soiree_of(me);
  if s.id is null or s.phase <> 'soiree' then return jsonb_build_object('error', 'soiree_off'); end if;
  pl := public.noel_soiree_me_player(s.id, me);
  if pl.id is null then return jsonb_build_object('error', 'not_player'); end if;
  select * into s from public.noel_soirees where id = s.id for update;
  if coalesce((s.state ->> 'carnet_closed')::boolean, false) then return jsonb_build_object('error', 'closed'); end if;
  if p_note is not null and char_length(p_note) > 140 then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_soiree_assign set done_at = case when coalesce(p_done, false) then coalesce(done_at, now()) else null end,
         note = case when coalesce(p_done, false) then nullif(btrim(coalesce(p_note, '')), '') else null end where player_id = pl.id;
  get diagnostics n = row_count;
  if n = 0 then return jsonb_build_object('error', 'invalid'); end if;
  perform public.noel_soiree_touch(s.id);
  return jsonb_build_object('ok', true);
end $$;

-- Fermer le carnet ne reprend plus les points de mission : ils sont déjà au classement
create or replace function public.noel_soiree_close_carnet(p_sid bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.noel_soiree_mission_points(p_sid);
  update public.noel_soirees set state = jsonb_set(state, '{carnet_closed}', 'true'::jsonb), v = v + 1, updated_at = now() where id = p_sid;
  perform public.noel_soiree_carnet_points(p_sid);
end $$;

-- « Annuler » de la télécommande efface les points écrits depuis : ceux d'une mission faite entre-temps reviennent aussitôt
create or replace function public.noel_soiree_control(p_token text, p_group bigint, p_action text, p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare res jsonb := public.noel_soiree_control_plus(p_token, p_group, p_action, p_args); sid bigint;
begin
  if p_action = 'undo' and not res ? 'error' then
    select id into sid from public.noel_soirees where group_id = p_group;
    perform public.noel_soiree_mission_points(sid);
    perform public.noel_soiree_carnet_points(sid);
  end if;
  return res;
end $$;

revoke all on function public.noel_soiree_mission_points(bigint), public.noel_soiree_assign_points(), public.noel_soiree_close_carnet(bigint) from public, anon, authenticated;
revoke all on function public.noel_soiree_mission_done(text, boolean, text), public.noel_soiree_control(text, bigint, text, jsonb) from public;
grant execute on function public.noel_soiree_mission_done(text, boolean, text), public.noel_soiree_control(text, bigint, text, jsonb) to anon, authenticated;

-- Les missions déjà faites ce soir : leurs 30 points arrivent maintenant
do $$ declare s record; begin
  for s in select id from public.noel_soirees where phase = 'soiree' for update loop
    perform public.noel_soiree_mission_points(s.id); perform public.noel_soiree_touch(s.id);
  end loop;
end $$;

notify pgrst, 'reload schema';
