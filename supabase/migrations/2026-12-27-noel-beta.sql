-- Mode bêta-testeur (3 décembre 2026, demande de Dorian).
-- À appliquer après 2026-12-26-noel-livraison, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page.
-- 1. Chacun peut devenir bêta-testeur dans son profil (noel_beta_save) : noel_members.beta, renvoyé par noel_faces (`beta`).
--    Réglage d'affichage, sans valeur à restaurer : pas de journal (comme `simple`).
-- 2. Les nouveautés sont rangées sous une clé (`occasions`, `livre`…) dans la page (FEATURES). Une nouveauté non validée n'apparaît
--    qu'aux bêta-testeurs. L'administrateur la valide (noel_feature_release) : elle passe à tout le monde, et son « Quoi de neuf ? »
--    s'affiche à ce moment-là. Table fermée noel_features (une ligne par clé validée ; « Remettre en test » = released_at null,
--    jamais effacée). noel_faces renvoie `feats` (clés validées) ; noel_features (administrateur) renvoie aussi les bêta-testeurs.
--    Rien ne touche aux listes ni aux réservations (règle 1) : c'est la PAGE qui montre ou cache.

alter table public.noel_members add column beta boolean not null default false;

create table public.noel_features (
  key text primary key check (key ~ '^[a-z0-9-]{1,30}$'),
  released_at timestamptz,
  changed_at timestamptz not null default now()
);
alter table public.noel_features enable row level security;
revoke all on public.noel_features from public, anon, authenticated;

create or replace function public.noel_beta_save(p_token text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  update public.noel_members set beta = coalesce(p_on, false) where id = me.id;
  return jsonb_build_object('ok', true);
end $$;

-- Valider (p_on vrai) ou remettre en test (p_on faux) une nouveauté
create or replace function public.noel_feature_release(p_token text, p_key text, p_on boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  if p_key is null or p_key !~ '^[a-z0-9-]{1,30}$' then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_features(key, released_at) values (p_key, case when p_on then now() end)
    on conflict (key) do update set released_at = case when p_on then coalesce(noel_features.released_at, now()) end, changed_at = now();
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_features(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.noel_is_admin(p_token) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object(
    'released', coalesce((select jsonb_object_agg(f.key, f.released_at) from public.noel_features f where f.released_at is not null), '{}'::jsonb),
    'testers', coalesce((select jsonb_agg(m.name order by m.name) from public.noel_members m where m.beta and m.removed_at is null), '[]'::jsonb));
end $$;

-- noel_faces : copie de 2026-12-24-noel-simple, plus `beta` (le mien) et `feats` (clés validées)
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
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb));
end $$;

revoke all on function public.noel_beta_save(text,boolean), public.noel_feature_release(text,text,boolean), public.noel_features(text) from public;
grant execute on function public.noel_beta_save(text,boolean), public.noel_feature_release(text,text,boolean), public.noel_features(text) to anon, authenticated;

notify pgrst, 'reload schema';
