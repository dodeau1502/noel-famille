-- Soirée : « Qui dans la famille… ? » sans limite de temps, et l'animateur dans les propositions (demande de Dorian, 24 décembre, soirée en cours).
-- Après 2027-02-08-noel-soiree-qdlf-points, en noel_owner, AVANT la page. Aucune donnée touchée.

-- Copie de 2027-02-03-noel-soiree-paroles ; seule la durée de qdlf change (null = pas de compte à rebours, aucun vote « trop tard »)
create or replace function public.noel_soiree_dur(p_game text, p_step text, p_item public.noel_soiree_items)
returns numeric language sql immutable set search_path = public as $$
  select case
    when p_game = 'blind' and p_step = 'main' then greatest(coalesce((p_item.secret ->> 'len')::numeric, 30), 30)   -- un extrait raccourci tourne en boucle : toujours 30 s pour répondre
    when p_game = 'blind' then 15
    when p_game = 'demi' then case p_step when 'p0' then 14 when 'p3' then 12 when 'p4' then 16 when 'p5' then 21 else 11 end   -- le temps d'écouter, puis d'écrire
    when p_game = 'stars' then 20
    when p_game = 'qdlf' then null   -- sans limite : l'animateur passe à la réponse quand il veut
    when p_game = 'picto' then 50
    when p_game = 'proche' then 35
    when p_game = 'pareil' then 30
    when p_game = 'paroles' then least(75, greatest(45, 2 * ((p_item.secret ->> 'end')::numeric - (p_item.secret ->> 'start')::numeric) + 5))   -- le temps de l'entendre deux fois
    else 20 end
$$;

-- Copie de 2027-02-06-noel-soiree-carnet, plus « extra » : les personnes à proposer en plus des joueurs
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
  if r #>> '{state,screen}' is distinct from 'vote' or r #> '{state,vote}' is null then return r; end if;
  mine := (r #>> '{me,player}')::bigint;
  return jsonb_set(r, '{state,vote}', (r #> '{state,vote}') || jsonb_build_object(
    'counts', (select coalesce(jsonb_object_agg(q.game, q.n), '{}'::jsonb) from (select game, count(*) as n from public.noel_soiree_choices where soiree_id = sid group by game) q),
    'voted', (select coalesce(jsonb_agg(player_id order by at), '[]'::jsonb) from public.noel_soiree_choices where soiree_id = sid),
    'mine', (select to_jsonb(game) from public.noel_soiree_choices where soiree_id = sid and player_id = mine)));
end $$;

-- Une question déjà ouverte pendant la mise à jour : son compte à rebours s'arrête aussi
update public.noel_soirees set state = jsonb_set(state, '{game,deadline_at}', 'null'::jsonb), v = v + 1
 where state #>> '{game,kind}' = 'qdlf' and state #>> '{game,step}' = 'main' and state #>> '{game,deadline_at}' is not null;

revoke all on function public.noel_soiree_dur(text, text, public.noel_soiree_items) from public, anon, authenticated;
revoke all on function public.noel_soiree_state(text, bigint, bigint) from public;
grant execute on function public.noel_soiree_state(text, bigint, bigint) to anon, authenticated;
notify pgrst, 'reload schema';
