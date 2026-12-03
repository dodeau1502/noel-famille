-- Profil du créateur (3 décembre 2026, demande de Dorian : « vu que je suis le créateur du site, j'ai plus de choses, plus stylées »).
-- À appliquer après 2026-12-27-noel-beta, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
-- 1. noel_members.aura (jsonb) : l'apparence réservée à l'administrateur, réglée dans #createur (noel_aura_save, administrateur seul,
--    sur son propre compte). Clés fermées (la page a les mêmes listes : AURAS, TITRES, ENTREES) :
--      a  aura autour de la photo : or, aurore, cosmos, braise, givre, prisme, eclipse
--      t  titre sous le prénom : createur, gardien, maitre, architecte, lutin, oracle
--      e  entrée sur sa liste (une fois par 24 h et par appareil) : rayons, portail, pluie
--      f  fond exclusif de sa liste (remplace le fond du style) : constellation, atelier, aube
--      h  auréole au-dessus de la photo (1)      x  étincelles qui suivent le doigt sur sa liste (1)
--    Pas de texte libre. Une valeur inconnue = « invalid ». {} ou null = tout éteindre.
-- 2. noel_faces renvoie `auras` ({id: aura}) pour les comptes administrateurs que je vois (noel_sees) et pour moi, et `creators`
--    ({id: prénom}) pour le badge ✦ à côté de son prénom (« Offert par Dorian ✦ »), même sans aura réglée.
-- 3. noel_admin_stats (« Salle des machines », #createur/stats, administrateur seul) : comptes, dernière activité de chacun (d'après
--    « Depuis ta dernière visite », les listes ouvertes, les connexions et les idées ajoutées), idées, suggestions, photos, taille de la base.
--    Règle 1 : les cadeaux pris de la semaine ne comptent JAMAIS ceux de la liste de qui demande (sinon il devinerait par soustraction).
--    Aucune liste vue par personne : seulement la date de la dernière activité.
--    Décor seulement : rien ne touche aux listes ni aux réservations (règle 1). Réglage d'apparence : pas de journal (comme `style`).

alter table public.noel_members add column aura jsonb;

create or replace function public.noel_aura_clean(p_aura jsonb)
returns jsonb language plpgsql immutable set search_path = public as $$
declare k text; v jsonb; s text; o jsonb := '{}';
begin
  if p_aura is null or p_aura = 'null'::jsonb then return '{}'; end if;
  if jsonb_typeof(p_aura) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_aura) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'a' then
      if s is null or not (s = any(array['or','aurore','cosmos','braise','givre','prisme','eclipse'])) then return null; end if;
    elsif k = 't' then
      if s is null or not (s = any(array['createur','gardien','maitre','architecte','lutin','oracle'])) then return null; end if;
    elsif k = 'e' then
      if s is null or not (s = any(array['rayons','portail','pluie'])) then return null; end if;
    elsif k = 'f' then
      if s is null or not (s = any(array['constellation','atelier','aube'])) then return null; end if;
    elsif k in ('h', 'x') then
      if v <> '1'::jsonb then return null; end if;
    else
      return null;      -- clé inconnue
    end if;
    o := o || jsonb_build_object(k, v);
  end loop;
  return o;
end $$;

create or replace function public.noel_aura_save(p_token text, p_aura jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  v := public.noel_aura_clean(p_aura);
  if v is null then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set aura = case when v = '{}'::jsonb then null else v end where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

-- noel_faces : copie de 2026-12-27-noel-beta, plus `auras` (administrateurs que je vois, et moi)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple, 'beta', me.beta,
    'feats', coalesce((select jsonb_agg(f.key order by f.key) from public.noel_features f where f.released_at is not null), '[]'::jsonb),
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'auras', coalesce((select jsonb_object_agg(m.id::text, m.aura) from public.noel_members m
      where m.is_admin and m.aura is not null and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb),
    'creators', coalesce((select jsonb_object_agg(m.id::text, m.name) from public.noel_members m
      where m.is_admin and m.removed_at is null and (m.id = me.id or public.noel_sees(me.id, m.id))), '{}'::jsonb));
end $$;

-- Salle des machines : administrateur seul. Rien sur les cadeaux de SA liste (règle 1).
create or replace function public.noel_admin_stats(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); wk timestamptz := now() - interval '7 days';
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'people', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
        'child', exists (select 1 from public.noel_member_managers x where x.child_id = m.id),
        'active', m.pin_hash is not null,
        'at', greatest((select max(s.seen_at) from public.noel_since s where s.member_id = m.id),
                       (select max(l.seen_at) from public.noel_list_seen l where l.member_id = m.id),
                       (select max(t.created_at) from public.noel_sessions t where t.member_id = m.id),
                       (select max(g.created_at) from public.noel_gifts g where g.owner_id = m.id)))
        order by m.name) from public.noel_members m where m.removed_at is null and m.id <> me.id), '[]'::jsonb),
    'ideas', (select count(*) from public.noel_gifts g join public.noel_members o on o.id = g.owner_id
               where g.removed_at is null and g.received_at is null and o.removed_at is null),
    'ideas_week', (select count(*) from public.noel_gifts g where g.removed_at is null and g.created_at >= wk),
    'lists', (select count(distinct g.owner_id) from public.noel_gifts g join public.noel_members o on o.id = g.owner_id
               where g.removed_at is null and g.received_at is null and o.removed_at is null),
    'taken_week', (select count(distinct g.id) from public.noel_gifts g
                    where g.owner_id <> me.id and g.removed_at is null
                      and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.claimed_at >= wk)
                        or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.created_at >= wk)
                        or exists (select 1 from public.noel_multi_claims u where u.gift_id = g.id and u.claimed_at >= wk))),
    'suggestions_open', (select count(*) from public.noel_suggestions where done_at is null),
    'suggestions_week', (select count(*) from public.noel_suggestions where created_at >= wk),
    'photos', (select count(*) from public.noel_photos),
    'photos_mb', (select round(coalesce(sum(octet_length(data)), 0) / 1e6, 1) from public.noel_photos),
    'db_mb', round(pg_database_size(current_database()) / 1e6, 1),
    'now', now());
end $$;

revoke all on function public.noel_aura_clean(jsonb), public.noel_aura_save(text,jsonb), public.noel_admin_stats(text) from public;
grant execute on function public.noel_aura_save(text,jsonb), public.noel_admin_stats(text) to anon, authenticated;

notify pgrst, 'reload schema';
