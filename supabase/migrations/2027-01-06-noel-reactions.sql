-- Réactions sous une liste (6 décembre 2026, demande de Dorian : « au lieu de juste un coeur, plus de réactions et un compteur en dessous »).
-- Remplace le seul bouton « 🤍 Bravo pour la déco » par une rangée de 6 réactions : 💚 😍 🎉 👏 😂 🔥, chacune avec son compteur.
-- Comme « Bravo pour la déco » : porte sur la LISTE, jamais sur un cadeau, sans texte libre (règle 1). Même conditions : liste décorée,
-- ni la sienne ni une liste que je gère. Chacun peut mettre plusieurs réactions et les retirer.
-- 1. Le 💚 reste dans noel_style_likes (déjà là, déjà journalisée : aucune migration de données, « Depuis ta dernière visite » continue de le compter).
--    Les cinq autres vont dans la table noel_list_reactions (fermée : RLS, aucune policy, revoke ; journalisée ; jamais effacée : retirer = reacted_at null).
-- 2. noel_react(p_token, p_member, p_emoji, p_on) : réagir ou retirer. Liste fermée des six réactions (en double dans la page : REACTS).
-- 3. noel_reactions(p_token, p_member) : counts {emoji: n}, mine [emoji] ; pour la personne et qui gère sa liste, names (prénoms, sans
--    dire qui a mis quoi), comme les prénoms de « Bravo pour la déco ». Les autres : seulement les nombres et leurs propres réactions.
-- Mise en ligne : migration AVANT la page.

create table public.noel_list_reactions (
  owner_id bigint not null references public.noel_members(id),
  member_id bigint not null references public.noel_members(id),
  emoji text not null,
  reacted_at timestamptz,
  created_at timestamptz not null default now(),
  primary key (owner_id, member_id, emoji),
  check (owner_id <> member_id),
  check (emoji in ('😍', '🎉', '👏', '😂', '🔥'))
);
alter table public.noel_list_reactions enable row level security;
revoke all on public.noel_list_reactions from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_list_reactions for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_list_reactions for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_list_reactions for each statement execute function public.noel_no_delete();

create or replace function public.noel_react(p_token text, p_member bigint, p_emoji text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); st jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_emoji is null or p_emoji <> all (array['💚', '😍', '🎉', '👏', '😂', '🔥']) then return jsonb_build_object('error', 'invalid'); end if;
  if p_emoji = '💚' then return public.noel_style_like(p_token, p_member, p_on); end if;
  if p_member is null or p_member = me.id or public.noel_manages(me.id, p_member) or not public.noel_sees(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  select style into st from public.noel_members where id = p_member and removed_at is null;
  if st is null or st = '{}'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_list_reactions as r (owner_id, member_id, emoji, reacted_at) values (p_member, me.id, p_emoji, case when p_on then now() end)
  on conflict (owner_id, member_id, emoji) do update
    set reacted_at = case when p_on then coalesce(r.reacted_at, now()) end
    where r.reacted_at is distinct from case when p_on then coalesce(r.reacted_at, now()) end;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_reactions(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner boolean; res jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not public.noel_sees(me.id, p_member) then return jsonb_build_object('error', 'denied'); end if;
  v_owner := p_member = me.id or public.noel_manages(me.id, p_member);
  with r as (
    select '💚'::text as e, l.member_id, l.liked_at as at from public.noel_style_likes l where l.owner_id = p_member and l.liked_at is not null
    union all
    select x.emoji, x.member_id, x.reacted_at from public.noel_list_reactions x where x.owner_id = p_member and x.reacted_at is not null),
  a as (select r.e, r.member_id, r.at, m.name from r join public.noel_members m on m.id = r.member_id and m.removed_at is null)
  select jsonb_build_object(
    'counts', coalesce((select jsonb_object_agg(e, n) from (select e, count(*) as n from a group by e) c), '{}'::jsonb),
    'mine', coalesce((select jsonb_agg(e order by e) from a where member_id = me.id), '[]'::jsonb))
    || case when v_owner then jsonb_build_object('names', coalesce((select jsonb_agg(n order by f) from (select name as n, min(at) as f from a group by name) z), '[]'::jsonb)) else '{}'::jsonb end
    into res;
  return res;
end $$;

revoke all on function public.noel_react(text, bigint, text, boolean), public.noel_reactions(text, bigint) from public;
grant execute on function public.noel_react(text, bigint, text, boolean), public.noel_reactions(text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
