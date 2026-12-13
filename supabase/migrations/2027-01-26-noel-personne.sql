-- Profil d'une personne (13 décembre 2026, demande de Dorian : « un profil sur chaque personne, qu'on puisse personnaliser, et voir tous les
-- cadeaux que la personne a pris, sauf sur la liste bien sûr »).
-- À appliquer après 2027-01-24-noel-colis-fusion, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. Table noel_person : une ligne par personne (member_id), fermée (RLS, aucune policy, revoke), journalisée, jamais effacée.
--    bio = petit mot (160 car.), show_offers = « montrer ce que j'offre » (vrai par défaut ; une personne sans ligne = vrai).
-- 2. noel_person_offers(token, member) : le profil. Qui peut l'ouvrir : soi, un administrateur, qui gère la personne, ou quelqu'un d'un groupe commun.
--    « Ce qu'il offre » (prises seules, offres multi encore ouvertes, participations ; cadeaux ni retirés ni déjà reçus) :
--      * JAMAIS un cadeau de la liste de celui qui regarde (règle 1), et aucun nombre, aucun total qui permettrait de le deviner par soustraction ;
--      * seulement les listes que celui qui regarde peut ouvrir (noel_sees) ;
--      * rien si la personne a coupé « Montrer ce que j'offre » (sauf à elle-même et à qui gère sa liste) : la page dit seulement « n'a pas voulu... ».
--    Pas de montant, pas de date : le nom du cadeau, sa photo, son prix indicatif, de qui est la liste.
-- 3. noel_person_save(token, member, bio, show) : moi, ou un profil enfant que je gère. Texte vide = pas de petit mot.
-- Le nom commence par « noel_person_offers » : noel_usage_deny (« offer ») le refuse dans l'usage du site, comme toute lecture de ce qui est offert.

create table public.noel_person (
  member_id bigint primary key references public.noel_members(id),
  bio text not null default '' check (char_length(bio) <= 160),
  show_offers boolean not null default true,
  updated_at timestamptz not null default now()
);
alter table public.noel_person enable row level security;
revoke all on public.noel_person from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_person for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_person for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_person for each statement execute function public.noel_no_delete();

-- Qui peut ouvrir le profil de p_other : soi, l'administrateur, qui gère la personne, un groupe commun
create or replace function public.noel_knows(p_me bigint, p_other bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.noel_members o where o.id = p_other and o.removed_at is null)
     and (p_me = p_other
          or exists (select 1 from public.noel_members m where m.id = p_me and m.is_admin)
          or public.noel_manages(p_me, p_other)
          or exists (select 1 from public.noel_group_members a join public.noel_group_members b on b.group_id = a.group_id
                      where a.member_id = p_me and b.member_id = p_other))
$$;
revoke all on function public.noel_knows(bigint, bigint) from public, anon, authenticated;

create or replace function public.noel_person_offers(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); p public.noel_members; q public.noel_person;
        v_edit boolean; v_show boolean; v_lists jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not public.noel_knows(me.id, p_member) then return jsonb_build_object('error', 'denied'); end if;
  select * into p from public.noel_members where id = p_member;
  select * into q from public.noel_person where member_id = p_member;
  v_edit := me.id = p.id or public.noel_manages(me.id, p.id);
  v_show := coalesce(q.show_offers, true);
  if v_show or v_edit then
    select coalesce(jsonb_agg(jsonb_build_object('id', x.owner_id, 'name', x.owner_name, 'gifts', x.gifts) order by x.owner_name), '[]'::jsonb) into v_lists
      from (select o.id as owner_id, o.name as owner_name,
                   jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'image', g.image_url,
                                                'part', not (c.gift_id is not null or mc.gift_id is not null)) order by g.id) as gifts
              from public.noel_gifts g
              join public.noel_members o on o.id = g.owner_id and o.removed_at is null
              left join public.noel_claims c on c.gift_id = g.id and c.member_id = p.id
              left join public.noel_multi_claims mc on mc.gift_id = g.id and mc.member_id = p.id and public.noel_multi_open(mc.claimed_at)
              left join public.noel_shares s on s.gift_id = g.id and s.member_id = p.id
             where g.removed_at is null
               and (c.gift_id is not null or mc.gift_id is not null or s.gift_id is not null)
               and g.owner_id <> me.id                      -- règle 1 : jamais ma propre liste
               and g.owner_id <> p.id
               and public.noel_sees(me.id, g.owner_id)      -- seulement des listes que je peux ouvrir
               and public.noel_received(g.id) is null
             group by o.id, o.name) x;
  end if;
  return jsonb_build_object('ok', true,
    'member', jsonb_build_object('id', p.id, 'name', p.name, 'hasList', p.has_list),
    'bio', coalesce(q.bio, ''),
    'canEdit', v_edit,
    'show', v_show,
    'canList', p.has_list and p.id <> me.id and public.noel_sees(me.id, p.id),
    'hidden', not v_show and not v_edit,
    'offers', v_lists);
end $$;

create or replace function public.noel_person_save(p_token text, p_member bigint, p_bio text, p_show boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint; v_bio text := btrim(coalesce(p_bio, ''));
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if not (v_id = me.id or public.noel_manages(me.id, v_id)) then return jsonb_build_object('error', 'denied'); end if;
  if char_length(v_bio) > 160 then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_person as t (member_id, bio, show_offers) values (v_id, v_bio, coalesce(p_show, true))
  on conflict (member_id) do update set bio = excluded.bio, show_offers = excluded.show_offers, updated_at = now()
   where t.bio is distinct from excluded.bio or t.show_offers is distinct from excluded.show_offers;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_person_offers(text, bigint), public.noel_person_save(text, bigint, text, boolean) from public;
grant execute on function public.noel_person_offers(text, bigint), public.noel_person_save(text, bigint, text, boolean) to anon, authenticated;

notify pgrst, 'reload schema';
