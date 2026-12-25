-- Après Noël : « Qu'as-tu reçu ? » (24 décembre 2026, demande de Dorian).
-- Avant : tout cadeau pris disparaissait tout seul le 26 décembre à 0 h. Maintenant : à partir du 25 décembre à MIDI (Paris), la personne
-- (ou qui gère sa liste) répond pour chaque cadeau qui avait été pris : reçu (il passe dans « Déjà reçus ») ou pas reçu (il reste sur sa liste
-- et redevient libre pour tout le monde). Tant qu'elle n'a pas répondu, il reste sur sa liste, et reste « pris » pour les autres (pas de doublon).
-- 1. noel_season_start : la bascule passe du 26 décembre 0 h au 25 décembre 12 h.
-- 2. noel_received : plus jamais automatique ; reçu = la personne l'a dit (received_at). Année : celle du Noël si c'est une réponse à la question.
-- 3. noel_received_answers : une réponse par cadeau et par Noël (journalisée, jamais effacée). `was` garde les prises et participations retirées par un
--    « pas reçu », pour l'annuler et pour prévenir ceux qui l'offraient.
-- 4. noel_received_ask(token) : ask (à valider : ma liste et celles que je gère), done (mes réponses, pour les corriger), wait (sur les listes des AUTRES),
--    given (ce que J'AI offert, et la réponse). noel_received_answer(token, gift, answer) : 'yes' | 'no' | 'again' (« plusieurs fois » : reçu, et j'en
--    veux bien encore) | null (annuler, dans les 10 minutes). L'administrateur peut répondre pour quelqu'un d'autre (grands-parents), jamais autrement que
--    par son propre droit sur sa propre liste.
-- 5. Notification « As-tu reçu tes cadeaux ? » (noel_received_push), puis un seul rappel 3 jours après.
-- Règle 1 : rien avant le 25 décembre midi (tout part de noel_season_start, côté serveur) ; ensuite, seulement ce qui avait été pris AVANT.
--   Jamais qui l'offrait, et une prise faite depuis n'est jamais visible (corriger un « pas reçu » répond pareil, repris ou non).
-- Aucune donnée modifiée. À appliquer en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord. Migration AVANT la page.
-- Appliquée après le 25 décembre midi, elle remet « à valider » ce que l'ancienne règle avait rangé dans « Déjà reçus » : rien n'est perdu.

-- Début de la saison en cours : le dernier 25 décembre à midi (Paris) passé à la date donnée.
create or replace function public.noel_season_start(p_at timestamptz default now())
returns timestamptz language sql stable set search_path = public as $$
  select case when p_at >= make_timestamptz(y, 12, 25, 12, 0, 0, 'Europe/Paris') then make_timestamptz(y, 12, 25, 12, 0, 0, 'Europe/Paris')
              else make_timestamptz(y - 1, 12, 25, 12, 0, 0, 'Europe/Paris') end
    from (select extract(year from p_at at time zone 'Europe/Paris')::int as y) t
$$;

create table public.noel_received_answers (
  gift_id bigint not null references public.noel_gifts(id),
  year int not null,                                                    -- le Noël concerné
  answer text check (answer in ('yes', 'no', 'again')),                 -- null = réponse annulée
  member_id bigint not null references public.noel_members(id),         -- qui a répondu
  at timestamptz not null default now(),
  was jsonb,                                                            -- prises et participations retirées par un « pas reçu »
  primary key (gift_id, year)
);
alter table public.noel_received_answers enable row level security;
revoke all on public.noel_received_answers from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_received_answers for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_received_answers for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_received_answers for each statement execute function public.noel_no_delete();

-- Année où le cadeau a été reçu, ou null. Seulement si la personne (ou qui gère sa liste) l'a dit : plus rien d'automatique.
create or replace function public.noel_received(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select coalesce((select a.year from public.noel_received_answers a where a.gift_id = g.id and a.answer = 'yes' order by a.year desc limit 1),
                  extract(year from g.received_at at time zone 'Europe/Paris')::int)
    from public.noel_gifts g where g.id = p_gift and g.received_at is not null
$$;

-- Moment où le cadeau a été déclaré reçu EN COURS D'ANNÉE (« Reçu en mai 2027 »), ou null (« Noël 2026 » s'il a été validé à Noël)
create or replace function public.noel_given_at(p_gift bigint)
returns timestamptz language sql stable set search_path = public as $$
  select g.received_at from public.noel_gifts g
   where g.id = p_gift and not exists (select 1 from public.noel_received_answers a where a.gift_id = g.id and a.answer = 'yes')
$$;

-- Le Noël (année) pour lequel la personne doit encore dire si elle a reçu ce cadeau, ou null : pris, partagé ou offert « plusieurs fois »
-- AVANT le dernier 25 décembre midi, ni reçu, ni retiré, et sans réponse pour ce Noël.
create or replace function public.noel_pending(p_gift bigint)
returns int language sql stable set search_path = public as $$
  select y.year
    from public.noel_gifts g
    cross join lateral (
      select extract(year from public.noel_season_start(max(x.at) + interval '1 year') at time zone 'Europe/Paris')::int as year
        from (select c.claimed_at as at from public.noel_claims c where c.gift_id = g.id
              union all select s.created_at from public.noel_shares s where s.gift_id = g.id
              union all select mc.claimed_at from public.noel_multi_claims mc where mc.gift_id = g.id) x
       where x.at < public.noel_season_start()) y
   where g.id = p_gift and g.removed_at is null and g.received_at is null and y.year is not null
     and not exists (select 1 from public.noel_received_answers a where a.gift_id = g.id and a.year = y.year and a.answer is not null)
$$;
revoke all on function public.noel_season_start(timestamptz), public.noel_received(bigint), public.noel_given_at(bigint), public.noel_pending(bigint)
  from public, anon, authenticated;

create or replace function public.noel_received_ask(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); s0 timestamptz := public.noel_season_start();
        v_recent boolean := now() < public.noel_season_start() + interval '60 days';
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'year', extract(year from s0 at time zone 'Europe/Paris')::int,
    -- À valider : ma liste et celles que je gère. Jamais qui l'offrait.
    'ask', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url, 'price', g.price, 'multi', g.multi,
                              'details', concat_ws(' · ', g.size, g.color), 'owner', o.id, 'name', o.name, 'year', public.noel_pending(g.id))
                            order by o.id <> me.id, o.name, g.top desc, g.rank nulls last, g.created_at, g.id)
        from public.noel_gifts g join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where (o.id = me.id or public.noel_manages(me.id, o.id)) and public.noel_pending(g.id) is not null), '[]'::jsonb),
    -- Réponses déjà données depuis ce Noël, pour les revoir et les corriger
    'done', case when v_recent then coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'image', g.image_url, 'multi', g.multi,
                              'owner', o.id, 'name', o.name, 'answer', a.answer) order by o.id <> me.id, o.name, a.at)
        from public.noel_received_answers a join public.noel_gifts g on g.id = a.gift_id join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where a.answer is not null and a.at >= s0 and g.removed_at is null and (o.id = me.id or public.noel_manages(me.id, o.id))), '[]'::jsonb) else '[]'::jsonb end,
    -- Sur les listes des AUTRES que je vois : offert à Noël, en attente de sa réponse (jamais sur la mienne)
    'wait', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'owner', o.id) order by g.id)
        from public.noel_gifts g join public.noel_members o on o.id = g.owner_id and o.removed_at is null
       where o.id <> me.id and not g.multi and public.noel_sees(me.id, o.id) and public.noel_pending(g.id) is not null), '[]'::jsonb),
    -- Ce que J'AI offert à Noël : sa réponse. `free` : pas reçu, de nouveau libre
    'given', coalesce((select jsonb_agg(jsonb_build_object('id', z.id, 'title', z.title, 'image', z.image, 'owner', z.owner, 'name', z.name, 'multi', z.multi,
                              'state', z.state, 'free', z.free) order by z.name, z.title)
        from (
          select distinct on (g.id) g.id, g.title, g.image_url as image, o.id as owner, o.name, g.multi,
                 case when g.removed_at is not null then 'removed' when g.received_at is not null then 'yes'
                      when public.noel_pending(g.id) is not null then 'wait'
                      else coalesce((select a.answer from public.noel_received_answers a where a.gift_id = g.id and a.answer is not null order by a.year desc limit 1), 'wait') end as state,
                 g.removed_at is null and g.received_at is null
                   and not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                   and not exists (select 1 from public.noel_shares s where s.gift_id = g.id)
                   and (g.multi or not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))) as free,
                 x.at
            from (select c.gift_id, c.claimed_at as at from public.noel_claims c where c.member_id = me.id
                  union all select s.gift_id, s.created_at from public.noel_shares s where s.member_id = me.id
                  union all select mc.gift_id, mc.claimed_at from public.noel_multi_claims mc where mc.member_id = me.id
                  -- « Pas reçu » : ma prise a été retirée, je l'apprends ici
                  union all select a.gift_id, a.at - interval '1 year' from public.noel_received_answers a
                             where a.answer = 'no' and a.at >= s0 and exists (select 1
                               from jsonb_array_elements(coalesce(a.was -> 'claims', '[]'::jsonb) || coalesce(a.was -> 'shares', '[]'::jsonb)) w
                              where (w ->> 'member_id')::bigint = me.id)) x
            join public.noel_gifts g on g.id = x.gift_id
            join public.noel_members o on o.id = g.owner_id and o.removed_at is null
           where o.id <> me.id
             -- offert à nouveau depuis : c'est dans « J'offre », pas ici
             and not exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id and c.claimed_at >= s0)
             and not exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id and s.created_at >= s0)
             and x.at < s0
           order by g.id, x.at desc) z
       -- « en attente » : tant qu'il le faut ; les réponses et les cadeaux retirés : ceux de ce Noël, pendant 60 jours
       where z.state = 'wait' or z.state = 'removed' or (v_recent and z.at >= s0 - interval '1 year')), '[]'::jsonb));
end $$;

create or replace function public.noel_received_answer(p_token text, p_gift bigint, p_answer text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; old public.noel_received_answers;
        v_year int; v_was jsonb; s0 timestamptz := public.noel_season_start();
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- verrou sur la fiche, comme noel_take et noel_share
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  if g.id is null or g.owner_id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id) or me.is_admin) then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_answer is not null and p_answer not in ('yes', 'no', 'again') or p_answer = 'again' and not g.multi then
    return jsonb_build_object('error', 'invalid');
  end if;
  v_year := public.noel_pending(p_gift);
  if v_year is null then
    -- Déjà répondu depuis ce Noël : on peut corriger (60 jours), ou annuler tout de suite (10 minutes)
    select * into old from public.noel_received_answers a where a.gift_id = p_gift and a.answer is not null and a.at >= s0
       and now() < s0 + interval '60 days' and (p_answer is not null or a.at > now() - interval '10 minutes') order by a.year desc limit 1;
    if old.gift_id is null then return jsonb_build_object('error', 'denied'); end if;
    v_year := old.year;
    if old.answer = p_answer then return jsonb_build_object('ok', true); end if;
    if old.answer = 'yes' then
      update public.noel_gifts set received_at = null where id = p_gift;
    elsif old.answer = 'no' and not exists (select 1 from public.noel_claims where gift_id = p_gift)
          and not exists (select 1 from public.noel_shares where gift_id = p_gift)
          and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at)) then
      insert into public.noel_claims select * from jsonb_populate_recordset(null::public.noel_claims, coalesce(old.was -> 'claims', '[]'::jsonb));
      insert into public.noel_shares select * from jsonb_populate_recordset(null::public.noel_shares, coalesce(old.was -> 'shares', '[]'::jsonb));
    end if;
  end if;
  if p_answer is null then
    if old.gift_id is not null then
      update public.noel_received_answers set answer = null, was = null, member_id = me.id, at = now() where gift_id = p_gift and year = v_year;
    end if;
    return jsonb_build_object('ok', true);
  end if;
  if p_answer = 'yes' then
    update public.noel_gifts set received_at = now() where id = p_gift;
  elsif p_answer = 'no' and not g.multi then
    -- Pas reçu : le cadeau redevient libre. Les prises d'avant Noël sont gardées dans `was` (et au journal)
    v_was := jsonb_build_object(
      'claims', coalesce((select jsonb_agg(to_jsonb(c)) from public.noel_claims c where c.gift_id = p_gift and c.claimed_at < s0), '[]'::jsonb),
      'shares', coalesce((select jsonb_agg(to_jsonb(s)) from public.noel_shares s where s.gift_id = p_gift and s.created_at < s0), '[]'::jsonb));
    delete from public.noel_claims where gift_id = p_gift and claimed_at < s0;
    delete from public.noel_shares where gift_id = p_gift and created_at < s0;
  end if;
  insert into public.noel_received_answers(gift_id, year, answer, member_id, was) values (p_gift, v_year, p_answer, me.id, v_was)
    on conflict (gift_id, year) do update set answer = excluded.answer, member_id = excluded.member_id, at = now(), was = excluded.was;
  return jsonb_build_object('ok', true);
end $$;

-- « Je l'ai déjà reçu » (dans la modification d'un cadeau) : un cadeau encore à valider compte pour ce Noël. Même réponse, pris ou non (règle 1).
create or replace function public.noel_gift_received(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if exists (select 1 from public.noel_gifts where id = p_id and (owner_id = me.id or public.noel_manages(me.id, owner_id)))
     and public.noel_pending(p_id) is not null then
    return public.noel_received_answer(p_token, p_id, 'yes');
  end if;
  update public.noel_gifts set received_at = coalesce(received_at, now())
   where id = p_id and removed_at is null and (owner_id = me.id or public.noel_manages(me.id, owner_id));
  if not found then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Participer : pas sur un cadeau offert au dernier Noël et pas encore validé (copie de la version en cours, plus cette ligne)
create or replace function public.noel_share(p_token text, p_gift bigint, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null for update;
  -- Idée pour plusieurs : pas de participation, chacun offre sa propre version
  if g.id is null or g.owner_id is null or g.owner_id = me.id or not public.noel_sees(me.id, g.owner_id)
     or public.noel_received(g.id) is not null or g.multi then
    return jsonb_build_object('error', 'denied');
  end if;
  if p_amount is null or p_amount < 1 or p_amount >= 100000 then return jsonb_build_object('error', 'invalid'); end if;
  -- Offert au dernier Noël, la personne n'a pas encore dit si elle l'a reçu
  if public.noel_pending(p_gift) is not null then return jsonb_build_object('error', 'taken'); end if;
  if exists (select 1 from public.noel_claims where gift_id = p_gift)
     or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = p_gift and public.noel_multi_open(mc.claimed_at)) then
    return jsonb_build_object('error', 'taken');
  end if;
  insert into public.noel_shares(gift_id, member_id, amount) values (p_gift, me.id, round(p_amount, 2))
    on conflict (gift_id, member_id) do update set amount = excluded.amount;
  return jsonb_build_object('ok', true);
end $$;

-- « Je ne l'offre plus » : toujours possible tant que la personne n'a pas validé, plus après (copie de la version en cours)
create or replace function public.noel_release(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- Un cadeau validé à Noël, ou d'un Noël passé, ne se libère pas (il reviendrait sur la liste) ; un cadeau déclaré reçu cette saison, si
  if public.noel_received(p_gift) is not null
     and not exists (select 1 from public.noel_gifts g where g.id = p_gift and g.received_at >= public.noel_season_start() and public.noel_given_at(g.id) is not null) then
    return jsonb_build_object('error', 'denied');
  end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  -- Offre multi : seulement si elle est de cette saison (une offre d'un Noël passé reste)
  delete from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  return jsonb_build_object('ok', true);
end $$;

-- Notifications sur ce que j'offre : copie de la version en cours, sans les cadeaux d'un Noël passé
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
       -- jamais ce qui était offert à un Noël passé : plus rien à acheter, plus d'alerte
       and x.at >= public.noel_season_start() and (public.noel_received(g.id) is null or g.received_at >= public.noel_season_start());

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

-- « As-tu reçu tes cadeaux ? » : à qui a des cadeaux à valider (sa liste, ou une liste qu'il gère), dès le 25 décembre midi, puis un rappel
-- 3 jours après ; plus rien après 21 jours.
alter table public.noel_push_sent drop constraint noel_push_sent_kind_check;
alter table public.noel_push_sent add constraint noel_push_sent_kind_check check (kind in ('idees', 'anniv', 'rappel', 'recus', 'recus2'));

create or replace function public.noel_received_push()
returns jsonb language plpgsql security definer set search_path = public as $$
declare v jsonb; s0 timestamptz := public.noel_season_start();
begin
  if now() > s0 + interval '21 days' then return '[]'::jsonb; end if;
  with who as (
    select m.id, (select ps.at from public.noel_push_sent ps where ps.member_id = m.id and ps.owner_id = m.id and ps.kind = 'recus' and ps.at >= s0) as first
      from public.noel_members m
     where m.removed_at is null
       and exists (select 1 from public.noel_push_subs s where s.member_id = m.id)
       and exists (select 1 from public.noel_sessions x where x.member_id = m.id)
       and exists (select 1 from public.noel_gifts g where (g.owner_id = m.id or public.noel_manages(m.id, g.owner_id)) and public.noel_pending(g.id) is not null)),
  due as (
    insert into public.noel_push_sent(member_id, kind, owner_id)
      select w.id, case when w.first is null then 'recus' else 'recus2' end, w.id from who w
       where w.first is null
          or (w.first < now() - interval '3 days'
              and not exists (select 1 from public.noel_push_sent ps where ps.member_id = w.id and ps.owner_id = w.id and ps.kind = 'recus2' and ps.at >= s0))
      on conflict (member_id, kind, owner_id) do update set at = now()
    returning member_id)
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', s.endpoint, 'p256dh', s.p256dh, 'auth', s.auth,
           'title', '🎁 As-tu reçu tes cadeaux ?',
           'body', 'Dis-le en quelques secondes : ce que tu n''as pas reçu reste sur ta liste.',
           'url', '/#recus', 'tag', 'recus')), '[]'::jsonb)
    into v from due d join public.noel_push_subs s on s.member_id = d.member_id;
  return v;
end $$;

create or replace function public.noel_push_due()
returns jsonb language sql security definer set search_path = public as $$
  select jsonb_build_object('items',
    coalesce(public.noel_push_due_on((now() at time zone 'Europe/Paris')::date) -> 'items', '[]'::jsonb) || public.noel_guest_push() || public.noel_received_push());
$$;

revoke all on function public.noel_received_push(), public.noel_push_due(), public.noel_push_due_on(date) from public, anon, authenticated;
grant execute on function public.noel_push_due(), public.noel_push_due_on(date) to service_role;
revoke all on function public.noel_received_ask(text), public.noel_received_answer(text,bigint,text) from public;
grant execute on function public.noel_received_ask(text), public.noel_received_answer(text,bigint,text) to anon, authenticated;

notify pgrst, 'reload schema';
