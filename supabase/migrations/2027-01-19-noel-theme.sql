-- Fond Auto / Clair / Sombre gardé sur le COMPTE (8 décembre 2026, demande de Dorian : « quand ils mettent sombre ou clair, ça le retire
-- tout seul des fois quand ils relancent »). Le choix n'était que sur l'appareil (localStorage « theme ») : sur iPhone, Safari et l'icône
-- de l'écran d'accueil ont chacun leur mémoire, et Safari l'efface après quelques jours sans visite. Comme le mode simple : sur le compte,
-- avec une copie sur l'appareil pour s'appliquer dès l'ouverture.
-- À appliquer après 2027-01-18-noel-emballe, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
-- 1. noel_members.theme : 'auto', 'light', 'dark', ou null (jamais choisi : la page garde celui de l'appareil et l'envoie).
-- 2. noel_theme_save(p_token, p_theme) : sur son propre compte seulement. Réglage d'apparence : pas de journal (comme `simple`).
-- 3. noel_faces : copie exacte de 2026-12-28-noel-createur, plus `theme`.

alter table public.noel_members add column theme text constraint noel_members_theme check (theme in ('auto', 'light', 'dark'));

create or replace function public.noel_theme_save(p_token text, p_theme text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_theme is null or p_theme not in ('auto', 'light', 'dark') then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set theme = p_theme where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login, 'simple', me.simple, 'beta', me.beta, 'theme', me.theme,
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

revoke all on function public.noel_theme_save(text,text) from public, anon, authenticated;
grant execute on function public.noel_theme_save(text,text) to anon, authenticated;

notify pgrst, 'reload schema';
