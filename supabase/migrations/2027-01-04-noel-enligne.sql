-- Qui est en ligne (6 décembre 2026, demande de Dorian : « voir sur l'accueil le nombre de personnes en ligne, et qui en touchant »).
-- 1. Table noel_presence (fermée : RLS, aucune policy, revoke) : dernier signe de vie de chaque compte, une ligne par compte.
--    Pas une donnée de liste : non journalisée (comme noel_since). La page n'envoie un signe que quand le site est affiché à l'écran.
-- 2. noel_here(p_token, p_away) : note « je suis là » (ou « je pars » avec p_away, quand l'onglet est caché ou fermé) et renvoie les
--    personnes en ligne (signe depuis moins de 75 s), MOI EXCLU, parmi celles que je côtoie : qui partage un groupe avec moi
--    (même une personne qui offre seulement) ; tout le monde pour l'administrateur. Ni supprimés, ni profils enfants (jamais connectés).
--    Rien sur les listes ni sur ce que chacun regarde (règle 1) : un prénom, c'est tout ; hasList dit si la page peut ouvrir sa liste.
--    Écriture au plus toutes les 10 s par compte.
-- Mise en ligne : migration AVANT la page.

create table public.noel_presence (
  member_id bigint primary key references public.noel_members(id),
  seen_at timestamptz not null default now()
);
alter table public.noel_presence enable row level security;
revoke all on public.noel_presence from public, anon, authenticated;

create or replace function public.noel_here(p_token text, p_away boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_now timestamptz := now();
        v_at timestamptz := case when coalesce(p_away, false) then now() - interval '1 hour' else now() end;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  insert into public.noel_presence as p (member_id, seen_at) values (me.id, v_at)
  on conflict (member_id) do update set seen_at = excluded.seen_at
   where coalesce(p_away, false) or p.seen_at < v_now - interval '10 seconds';
  if coalesce(p_away, false) then return jsonb_build_object('ok', true); end if;
  return jsonb_build_object('people', coalesce((
    select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'hasList', m.has_list) order by m.name)
      from public.noel_presence p join public.noel_members m on m.id = p.member_id
     where p.seen_at > v_now - interval '75 seconds' and m.id <> me.id and m.removed_at is null
       and (me.is_admin or exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                                    where a.member_id = me.id and b.member_id = m.id))), '[]'::jsonb));
end $$;

revoke all on function public.noel_here(text, boolean) from public;
grant execute on function public.noel_here(text, boolean) to anon, authenticated;

notify pgrst, 'reload schema';
