-- Mode simple, alertes sur ce que j'offre, rappel avant Noël (2 décembre 2026, demande de Dorian).
-- À appliquer après 2026-12-23-noel-fetes, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
-- 1. Mode « simple » enregistré sur le COMPTE (pas seulement sur l'appareil), pour qu'il suive la personne d'un téléphone à une tablette :
--    noel_members.simple. La personne le règle (noel_simple_save, profil et premier accueil) ; l'administrateur peut le pré-régler
--    (noel_admin_simple, fiche de #famille) en créant le compte d'un grand-parent. Rendu par noel_faces (`simple`) et noel_admin_views.
--    Réglage d'affichage seulement : rien sur les listes ni les réservations, pas de journal (comme la photo de profil n'en a pas besoin ici :
--    l'ancien état n'a aucune valeur à restaurer).
-- 2. Deux nouvelles notifications dans noel_push_due (copie de 2026-12-18-noel-notifications, plus deux parties) :
--    - « ⚠️ Léa a modifié un cadeau que tu lui offres » (ou retiré, ou déjà reçu) : à celui qui offre, 15 minutes après le changement
--      (on laisse finir), une fois par changement. Table fermée noel_push_offer (une ligne par personne et par cadeau : date du dernier
--      changement annoncé). Ne concerne que les cadeaux des AUTRES que j'offre (comme noel_home.offering) : rien sur sa propre liste.
--    - « 🎄 Noël approche : il te reste 3 cadeaux à acheter » : une fois par an, à partir du 12 décembre (jusqu'au 23), seulement s'il reste
--      des cadeaux que J'offre pas encore cochés « C'est acheté » (même compte que la pastille de « J'offre » : ce que j'offre seul,
--      mes offres sur une idée pour plusieurs, et les cadeaux à plusieurs dont je m'occupe de l'achat). Basé sur mes propres offres seulement.
--    Règle 1 : ces deux messages partent vers celui qui OFFRE et ne parlent que de ses offres ; rien ne revient jamais au propriétaire.
--    Limite acceptée : l'administrateur (ou un gestionnaire) qui modifie un cadeau qu'il offre lui-même reçoit aussi l'alerte
--    (la base ne note pas qui a modifié).
-- 3. noel_push_due() appelle noel_push_due_on(date du jour à Paris) : les essais passent une date (supabase/tests/simple.sql).
--    Les deux restent réservées à la clé de service.

alter table public.noel_members add column simple boolean not null default false;

create or replace function public.noel_simple_save(p_token text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_members set simple = coalesce(p_on, false) where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_admin_simple(p_token text, p_member bigint, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  update public.noel_members set simple = coalesce(p_on, false) where id = p_member and removed_at is null;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- noel_faces : copie de 2026-12-08-noel-style, plus `simple` (le mien)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple,
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb));
end $$;

-- noel_admin_views : copie de 2026-12-05-noel-enfants, plus `simple`
create or replace function public.noel_admin_views(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'hasList', m.has_list, 'seesAll', m.sees_all, 'simple', m.simple,
      'sees', coalesce((select jsonb_agg(v.owner_id order by v.owner_id) from public.noel_member_sees v where v.member_id = m.id), '[]'::jsonb),
      'hiddenFrom', coalesce((select jsonb_agg(h.viewer_id order by h.viewer_id) from public.noel_member_hidden h where h.owner_id = m.id), '[]'::jsonb),
      'managers', coalesce((select jsonb_agg(x.manager_id order by x.manager_id) from public.noel_member_managers x where x.child_id = m.id), '[]'::jsonb)))
    from public.noel_members m where m.removed_at is null), '[]'::jsonb));
end $$;

-- Ce qui a déjà été annoncé sur ce que j'offre : la date du dernier changement annoncé, par cadeau
create table public.noel_push_offer (
  member_id bigint not null references public.noel_members(id),
  gift_id bigint not null references public.noel_gifts(id),
  at timestamptz not null,
  primary key (member_id, gift_id)
);
alter table public.noel_push_offer enable row level security;
revoke all on public.noel_push_offer from public, anon, authenticated;

alter table public.noel_push_sent drop constraint noel_push_sent_kind_check;
alter table public.noel_push_sent add constraint noel_push_sent_kind_check check (kind in ('idees', 'anniv', 'rappel'));

drop function public.noel_push_due();

create or replace function public.noel_push_due_on(p_today date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_in7 date := p_today + 7;
  v_rappel boolean := extract(month from p_today) = 12 and extract(day from p_today) between 12 and 23;
  v_msgs jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('noel_push_due'));
  drop table if exists pd_who, pd_pairs, pd_idees, pd_anniv, pd_mine, pd_offre, pd_rappel;   -- appel répété dans la même transaction (essais)

  -- Personnes qui peuvent recevoir : un appareil abonné, un compte actif et au moins une session ouverte
  create temp table pd_who on commit drop as
    select m.id, (select min(s.created_at) from public.noel_push_subs s where s.member_id = m.id) as since
      from public.noel_members m
     where m.removed_at is null
       and exists (select 1 from public.noel_push_subs s where s.member_id = m.id)
       and exists (select 1 from public.noel_sessions x where x.member_id = m.id);

  -- Listes des AUTRES que je vois et avec qui je partage un groupe (jamais la mienne, jamais celles que je gère)
  create temp table pd_pairs on commit drop as
    select w.id as member_id, w.since, o.id as owner_id, o.name as owner_name, o.birth_month, o.birth_day
      from pd_who w join public.noel_members o on o.id <> w.id and o.removed_at is null and o.has_list
     where not public.noel_manages(w.id, o.id)
       and public.noel_sees(w.id, o.id)
       and exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                    where a.member_id = w.id and b.member_id = o.id);

  -- 1. Nouvelles idées : depuis l'abonnement, la dernière visite de la liste et la dernière annonce ; 15 min d'attente ; 6 h entre deux
  create temp table pd_idees on commit drop as
    select p.member_id, p.owner_id, p.owner_name, count(*) as n
      from pd_pairs p join public.noel_gifts g on g.owner_id = p.owner_id
     where g.removed_at is null and public.noel_received(g.id) is null
       and g.created_at < now() - interval '15 minutes'
       and g.created_at > greatest(p.since,
             (select ls.seen_at from public.noel_list_seen ls where ls.member_id = p.member_id and ls.owner_id = p.owner_id),
             (select ps.at from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'idees' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '6 hours')
     group by p.member_id, p.owner_id, p.owner_name;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'idees', owner_id from pd_idees
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- 2. Anniversaire dans 7 jours (29 février : le 28 les années non bissextiles), une fois par an
  create temp table pd_anniv on commit drop as
    select p.member_id, p.owner_id, p.owner_name from pd_pairs p
     where p.birth_month is not null
       and (( p.birth_month = extract(month from v_in7) and p.birth_day = extract(day from v_in7))
         or ( p.birth_month = 2 and p.birth_day = 29 and extract(month from v_in7) = 2 and extract(day from v_in7) = 28
              and extract(day from (date_trunc('year', v_in7) + interval '1 month 28 days')::date) <> 29))
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = p.member_id and ps.kind = 'anniv' and ps.owner_id = p.owner_id
                        and ps.at > now() - interval '300 days');
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'anniv', owner_id from pd_anniv
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Ce que chacun offre en ce moment sur les listes des AUTRES (comme noel_home.offering) : prise seule, participation, offre multi
  create temp table pd_mine on commit drop as
    select w.id as member_id, w.since, x.gift_id, x.at, x.bought
      from pd_who w
      join lateral (
        select c.gift_id, c.claimed_at as at, c.bought from public.noel_claims c where c.member_id = w.id
        union all
        -- À plusieurs : « acheté » ne compte que pour celui qui s'occupe de l'achat ; les autres n'ont rien à acheter (bought vrai)
        select s.gift_id, s.created_at, not s.buyer or s.bought from public.noel_shares s where s.member_id = w.id
        union all
        select mc.gift_id, mc.claimed_at, mc.bought from public.noel_multi_claims mc where mc.member_id = w.id and public.noel_multi_open(mc.claimed_at)) x on true
      join public.noel_gifts g on g.id = x.gift_id
     where g.owner_id <> w.id
       and (public.noel_received(g.id) is null or (g.received_at >= public.noel_season_start() and x.at >= public.noel_season_start()));

  -- 3. Un cadeau que j'offre a été modifié, retiré ou déclaré reçu : 15 min après, une fois par changement, après mon abonnement
  create temp table pd_offre on commit drop as
    select y.member_id, y.gift_id, y.ev, y.kind, o.id as owner_id, o.name as owner_name, g.title
      from (select m.member_id, m.gift_id, m.since,
                   case when g.removed_at is not null then 'removed' when g.received_at is not null then 'received' else 'changed' end as kind,
                   greatest(case when g.changed_at > m.at then g.changed_at end,
                            case when g.removed_at > m.at then g.removed_at end,
                            case when g.received_at > m.at then g.received_at end) as ev
              from pd_mine m join public.noel_gifts g on g.id = m.gift_id) y
      join public.noel_gifts g on g.id = y.gift_id
      join public.noel_members o on o.id = g.owner_id
     where y.ev is not null and y.ev > y.since and y.ev < now() - interval '15 minutes'
       and y.ev > coalesce((select po.at from public.noel_push_offer po where po.member_id = y.member_id and po.gift_id = y.gift_id), '-infinity');
  insert into public.noel_push_offer(member_id, gift_id, at) select member_id, gift_id, ev from pd_offre
  on conflict (member_id, gift_id) do update set at = excluded.at;

  -- 4. Rappel avant Noël (12 au 23 décembre), une fois par an, s'il reste quelque chose à acheter
  create temp table pd_rappel on commit drop as
    select m.member_id, count(*) as n
      from pd_mine m join public.noel_gifts g on g.id = m.gift_id
     where v_rappel and not m.bought and g.removed_at is null and public.noel_received(g.id) is null
       and not exists (select 1 from public.noel_push_sent ps where ps.member_id = m.member_id and ps.kind = 'rappel' and ps.owner_id = m.member_id
                        and ps.at > now() - interval '300 days')
     group by m.member_id;
  insert into public.noel_push_sent(member_id, kind, owner_id) select member_id, 'rappel', member_id from pd_rappel
  on conflict (member_id, kind, owner_id) do update set at = now();

  -- Un message par personne et par type (plusieurs listes : un seul message), puis un envoi par appareil
  with msg as (
    select member_id,
           case when count(*) = 1 then '🎁 ' || min(owner_name) || case when sum(n) > 1 then ' a ajouté ' || sum(n) || ' idées' else ' a ajouté une idée' end
                else '🎁 Nouvelles idées sur ' || count(*) || ' listes' end as title,
           case when count(*) = 1 then 'Touche pour voir sa liste.'
                else string_agg(owner_name, ', ' order by owner_name) || ' ont ajouté des idées.' end as body,
           case when count(*) = 1 then '/#liste/' || min(owner_id) else '/#' end as url,
           'idees' as tag
      from pd_idees group by member_id
    union all
    select member_id, '🎂 Anniversaire de ' || owner_name || ' dans 7 jours', 'Regarde sa liste pour trouver une idée.',
           '/#liste/' || owner_id, 'anniv-' || owner_id
      from pd_anniv
    union all
    select member_id,
           case when count(*) > 1 then '⚠️ ' || count(*) || ' cadeaux que tu offres ont changé'
                when min(kind) = 'removed' then '⚠️ ' || min(owner_name) || ' a retiré un cadeau que tu offrais'
                when min(kind) = 'received' then '⚠️ ' || min(owner_name) || ' a déjà reçu un cadeau que tu offres'
                else '⚠️ ' || min(owner_name) || ' a modifié un cadeau que tu offres' end,
           case when count(*) > 1 then 'Regarde « J''offre » avant d''acheter.'
                else '« ' || left(min(title), 60) || ' » : regarde « J''offre » avant d''acheter.' end,
           '/#offre', 'offre'
      from pd_offre group by member_id
    union all
    select member_id, '🎄 Noël approche',
           case when n > 1 then 'Il te reste ' || n || ' cadeaux à acheter.' else 'Il te reste un cadeau à acheter.' end || ' Touche pour voir « J''offre ».',
           '/#offre', 'rappel'
      from pd_rappel)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', msg.title, 'body', msg.body, 'url', msg.url, 'tag', msg.tag)), '[]'::jsonb)
    into v_msgs
    from msg join public.noel_push_subs s on s.member_id = msg.member_id;
  return jsonb_build_object('items', v_msgs);
end $$;

create or replace function public.noel_push_due()
returns jsonb language sql security definer set search_path = public as $$
  select public.noel_push_due_on((now() at time zone 'Europe/Paris')::date);
$$;

revoke all on function public.noel_simple_save(text,boolean), public.noel_admin_simple(text,bigint,boolean),
  public.noel_push_due(), public.noel_push_due_on(date) from public, anon, authenticated;
grant execute on function public.noel_simple_save(text,boolean), public.noel_admin_simple(text,bigint,boolean) to anon, authenticated;
grant execute on function public.noel_push_due(), public.noel_push_due_on(date) to service_role;

notify pgrst, 'reload schema';
