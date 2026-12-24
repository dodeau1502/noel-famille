-- Soirée du 24 décembre : au blind test, le titre et l'artiste sont proposés à part (demande de Dorian). Celui qu'on touche dans la liste est comparé
-- exactement (« Bella » n'est pas « Belle ») ; un texte tapé à la main garde la tolérance aux fautes.
-- À appliquer APRÈS 2027-01-29-noel-soiree, en tant que noel_owner. Une seule fonction redéfinie (copie exacte + « pick ») ; aucune donnée touchée.
-- L'ancienne page marche avec ; la nouvelle page marche aussi sans (le texte est alors jugé avec tolérance).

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

notify pgrst, 'reload schema';
