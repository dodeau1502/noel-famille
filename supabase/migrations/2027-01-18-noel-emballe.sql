-- « Emballé » dans « J'offre » (8 décembre 2026, demande de Dorian : « ajoute une partie emballé »).
-- À appliquer après 2027-01-03-noel-etats, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Migration AVANT la page.
-- Aucune migration de données.
-- - Quatrième état choisi à la main, après « Livré » : noel_tracks.state = 'wrapped'. Comme « Commandé » et « Livré », il coche « C'est acheté ».
-- - Règle 1 : comme le reste de noel_tracks, seulement pour celui qui offre (noel_tracks) ; rien pour le propriétaire.
-- noel_offer_state : copie de 2027-01-03-noel-etats avec 'wrapped' en plus.

alter table public.noel_tracks drop constraint if exists noel_tracks_state_check;
alter table public.noel_tracks add constraint noel_tracks_state_check check (state in ('todo', 'ordered', 'delivered', 'wrapped'));

create or replace function public.noel_offer_state(p_token text, p_gift bigint, p_state text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_state is null or p_state not in ('todo', 'ordered', 'delivered', 'wrapped') then return jsonb_build_object('error', 'invalid'); end if;
  if not public.noel_i_offer(me.id, p_gift) then return jsonb_build_object('error', 'denied'); end if;
  perform public.noel_mark_bought(me.id, p_gift, p_state <> 'todo');
  insert into public.noel_tracks(gift_id, member_id, state, state_at) values (p_gift, me.id, p_state, now())
  on conflict (gift_id, member_id) do update set state = excluded.state, state_at = excluded.state_at;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_offer_state(text,bigint,text) from public, anon, authenticated;
grant execute on function public.noel_offer_state(text,bigint,text) to anon, authenticated;

notify pgrst, 'reload schema';
