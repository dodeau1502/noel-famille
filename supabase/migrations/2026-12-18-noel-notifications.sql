-- Notifications sur le téléphone (2 décembre 2026, demande de Dorian).
-- À appliquer après 2026-12-17-noel-fiche, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- 1. noel_push_subs : un abonnement par appareil (adresse du service de notifications du navigateur + ses deux clés publiques).
--    Rien de secret : sans la clé privée du serveur (VAPID_PRIVATE_KEY, dans Coolify), personne ne peut rien y envoyer.
--    Pas des données de liste : pas de journal, un abonnement se supprime (désactivation, déconnexion, appareil disparu).
-- 2. noel_push_sent : ce qui a déjà été annoncé, pour ne jamais répéter (une ligne par personne, type et liste).
-- 3. Ce qui est annoncé (noel_push_due, appelée par le serveur toutes les 10 minutes, de 9 h à 21 h, heure de Paris : l'heure est
--    décidée par le serveur, server/push.ts) :
--    - « 🎁 Léa a ajouté 2 idées » : ajouts sur une liste que je vois et qui partage un groupe avec moi (pas les listes que je gère),
--      au moins 15 minutes après l'ajout (on laisse finir), au plus une fois toutes les 6 heures par liste. Plusieurs listes : un seul message.
--    - « 🎂 Anniversaire de Papi dans 7 jours » : une fois par an.
--    Règle 1 : JAMAIS rien sur sa propre liste (ni réservation, ni participation, ni rien d'autre) : seules les listes des AUTRES sont annoncées.
-- Les fonctions noel_push_due et noel_push_result sont réservées à la clé de service (jamais relayées de l'extérieur : server/main.ts).
-- Mise en ligne : migration AVANT la page.

create table public.noel_push_subs (
  endpoint text primary key check (endpoint ~ '^https://[^\s]+$' and char_length(endpoint) <= 1000),
  member_id bigint not null references public.noel_members(id),
  p256dh text not null check (p256dh ~ '^[A-Za-z0-9_-]{40,200}$'),
  auth text not null check (auth ~ '^[A-Za-z0-9_-]{10,100}$'),
  created_at timestamptz not null default now(),
  fails int not null default 0
);
create index noel_push_subs_member on public.noel_push_subs (member_id);
alter table public.noel_push_subs enable row level security;
revoke all on public.noel_push_subs from public, anon, authenticated;

create table public.noel_push_sent (
  member_id bigint not null references public.noel_members(id),
  kind text not null check (kind in ('idees', 'anniv')),
  owner_id bigint not null references public.noel_members(id),
  at timestamptz not null default now(),
  primary key (member_id, kind, owner_id)
);
alter table public.noel_push_sent enable row level security;
revoke all on public.noel_push_sent from public, anon, authenticated;

-- Abonner cet appareil (le compte connecté le reprend s'il appartenait à un autre compte). 10 appareils au plus par personne.
create or replace function public.noel_push_save(p_token text, p_endpoint text, p_p256dh text, p_auth text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if coalesce(p_endpoint, '') !~ '^https://[^\s]+$' or char_length(p_endpoint) > 1000
     or coalesce(p_p256dh, '') !~ '^[A-Za-z0-9_-]{40,200}$' or coalesce(p_auth, '') !~ '^[A-Za-z0-9_-]{10,100}$' then
    return jsonb_build_object('error', 'invalid');
  end if;
  insert into public.noel_push_subs(endpoint, member_id, p256dh, auth) values (p_endpoint, me.id, p_p256dh, p_auth)
  on conflict (endpoint) do update set member_id = excluded.member_id, p256dh = excluded.p256dh, auth = excluded.auth,
    created_at = case when noel_push_subs.member_id = excluded.member_id then noel_push_subs.created_at else now() end, fails = 0;
  delete from public.noel_push_subs where member_id = me.id and endpoint in
    (select endpoint from public.noel_push_subs where member_id = me.id order by created_at desc offset 10);
  return jsonb_build_object('ok', true);
end $$;

-- Désabonner cet appareil (bouton, ou déconnexion)
create or replace function public.noel_push_delete(p_token text, p_endpoint text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  delete from public.noel_push_subs where endpoint = p_endpoint and member_id = me.id;
  return jsonb_build_object('ok', true);
end $$;

-- Ce qu'il faut envoyer maintenant, déjà noté comme envoyé (un seul serveur à la fois : verrou). Clé de service seulement.
-- Renvoie {items:[{endpoint, p256dh, auth, title, body, url, tag}]}, une entrée par appareil.
create or replace function public.noel_push_due()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_in7 date := (now() at time zone 'Europe/Paris')::date + 7;
  v_msgs jsonb;
begin
  perform pg_advisory_xact_lock(hashtext('noel_push_due'));
  drop table if exists pd_who, pd_pairs, pd_idees, pd_anniv;   -- appel répété dans la même transaction (essais)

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
      from pd_anniv)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', msg.title, 'body', msg.body, 'url', msg.url, 'tag', msg.tag)), '[]'::jsonb)
    into v_msgs
    from msg join public.noel_push_subs s on s.member_id = msg.member_id;
  return jsonb_build_object('items', v_msgs);
end $$;

-- Résultat d'un envoi : appareil disparu (404, 410) → supprimé ; autre échec → compté, supprimé après 20 ; réussite → compteur remis à 0.
create or replace function public.noel_push_result(p_endpoint text, p_ok boolean, p_gone boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_gone then delete from public.noel_push_subs where endpoint = p_endpoint; return; end if;
  if p_ok then update public.noel_push_subs set fails = 0 where endpoint = p_endpoint and fails <> 0; return; end if;
  update public.noel_push_subs set fails = fails + 1 where endpoint = p_endpoint;
  delete from public.noel_push_subs where endpoint = p_endpoint and fails >= 20;
end $$;

revoke all on function public.noel_push_save(text,text,text,text), public.noel_push_delete(text,text),
  public.noel_push_due(), public.noel_push_result(text,boolean,boolean) from public, anon, authenticated;
grant execute on function public.noel_push_save(text,text,text,text), public.noel_push_delete(text,text) to anon, authenticated;
grant execute on function public.noel_push_due(), public.noel_push_result(text,boolean,boolean) to service_role;
