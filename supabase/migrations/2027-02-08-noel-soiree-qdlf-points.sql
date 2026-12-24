-- Soirée du 24 décembre : des points à « Qui dans la famille… ? » (demande de Dorian). Même barème que « Tous pareil » :
-- 2 points par personne ayant voté pour le même membre, soi compris (12 au plus), 0 si on est seul ; ×2 et remontée comme ailleurs. Les votes restent anonymes.
-- À appliquer APRÈS 2027-02-07-noel-soiree-direct, en tant que noel_owner. Aucune donnée touchée ; noel_soiree_advance est une copie exacte + le calcul.
-- Retour en arrière : rejouer noel_soiree_advance de 2027-02-03-noel-soiree-paroles.

do $$ begin
  if to_regprocedure('public.noel_soiree_mission_points(bigint)') is null then raise exception 'Appliquer d''abord 2027-02-07-noel-soiree-direct'; end if;
end $$;

create or replace function public.noel_soiree_score_qdlf(p_sid bigint, p_item bigint)
returns void language plpgsql security definer set search_path = public as $$
declare s public.noel_soirees; r record; b int; bst int; m int;
begin
  select * into s from public.noel_soirees where id = p_sid;
  m := case when coalesce((s.state ->> 'x2')::boolean, false) then 2 else 1 end;
  for r in select player_id, count(*) over (partition by value ->> 'member')::int as n from public.noel_soiree_answers where item_id = p_item and step = 'main' loop
    b := case when r.n > 1 then least(12, 2 * r.n) else 0 end;
    bst := case when (s.state #> '{game,boost}') @> to_jsonb(r.player_id) then b / 2 else 0 end;
    update public.noel_soiree_answers set correct = r.n > 1, points = (b + bst) * m, detail = jsonb_build_object('base', b, 'speed', 0, 'boost', bst, 'm', m, 'rank', r.n)
     where item_id = p_item and step = 'main' and player_id = r.player_id;
  end loop;
  perform public.noel_soiree_post(p_sid, p_item, 'main');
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
      if it.game = 'qdlf' then perform public.noel_soiree_score_qdlf(p_sid, it.id); else perform public.noel_soiree_post(p_sid, it.id, 'main'); end if;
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

revoke all on function public.noel_soiree_score_qdlf(bigint, bigint) from public, anon, authenticated;

notify pgrst, 'reload schema';
