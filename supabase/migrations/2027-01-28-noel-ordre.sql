-- Ordre de préférence (14 décembre 2026, demande de Dorian : « pouvoir modifier l'ordre de nos cadeaux, l'ordre de nos catégories et
-- l'ordre des cadeaux dans les catégories »).
-- À appliquer après 2027-01-27-noel-invites, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page. Aucune migration de données.
-- 1. Table noel_order : une ligne par personne (member_id), fermée (RLS, aucune policy, revoke), journalisée, jamais effacée.
--    secs = noms des sections dans l'ordre voulu ; gifts = identifiants des cadeaux dans l'ordre voulu (un seul ordre : celui d'une section
--    est le même, filtré). Ce que la page ne connaît pas (nouveau cadeau, section vide) vient après, dans l'ordre habituel.
-- 2. noel_order(token, member) : lu par qui peut voir la liste (noel_sees) ou la gère. L'ordre est choisi par la personne : il ne dit RIEN
--    des réservations (règle 1) ; la page n'ordonne jamais d'après elles.
-- 3. noel_order_save(token, member, secs, gifts) : la personne, ou qui gère sa liste (profil enfant). Pas l'administrateur.
--    Seuil : au moins 10 idées sur la liste (sinon {"error":"few"}), pour que l'ordre ne trahisse pas ce qu'on recevra.

create table public.noel_order (
  member_id bigint primary key references public.noel_members(id),
  secs jsonb not null default '[]'::jsonb check (jsonb_typeof(secs) = 'array' and jsonb_array_length(secs) <= 60),
  gifts jsonb not null default '[]'::jsonb check (jsonb_typeof(gifts) = 'array' and jsonb_array_length(gifts) <= 400),
  updated_at timestamptz not null default now()
);
alter table public.noel_order enable row level security;
revoke all on public.noel_order from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_order for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_order for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_order for each statement execute function public.noel_no_delete();

create or replace function public.noel_order(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint; o public.noel_order;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if not (v_id = me.id or public.noel_manages(me.id, v_id) or public.noel_sees(me.id, v_id)) then return jsonb_build_object('error', 'denied'); end if;
  select * into o from public.noel_order where member_id = v_id;
  return jsonb_build_object('ok', true, 'secs', coalesce(o.secs, '[]'::jsonb), 'gifts', coalesce(o.gifts, '[]'::jsonb));
end $$;

create or replace function public.noel_order_save(p_token text, p_member bigint, p_secs jsonb, p_gifts jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint; x jsonb; v_secs jsonb := '[]'::jsonb; v_gifts jsonb := '[]'::jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if not (v_id = me.id or public.noel_manages(me.id, v_id)) then return jsonb_build_object('error', 'denied'); end if;
  if jsonb_typeof(p_secs) is distinct from 'array' or jsonb_typeof(p_gifts) is distinct from 'array'
     or jsonb_array_length(p_secs) > 60 or jsonb_array_length(p_gifts) > 400 then return jsonb_build_object('error', 'invalid'); end if;
  for x in select * from jsonb_array_elements(p_secs) loop
    if jsonb_typeof(x) <> 'string' or char_length(x #>> '{}') > 30 or char_length(btrim(x #>> '{}')) = 0 then return jsonb_build_object('error', 'invalid'); end if;
    if not v_secs @> jsonb_build_array(x) then v_secs := v_secs || jsonb_build_array(x); end if;
  end loop;
  for x in select * from jsonb_array_elements(p_gifts) loop
    if jsonb_typeof(x) <> 'number' or (x #>> '{}') !~ '^[0-9]{1,15}$' then return jsonb_build_object('error', 'invalid'); end if;
    if not v_gifts @> jsonb_build_array(x) then v_gifts := v_gifts || jsonb_build_array(x); end if;
  end loop;
  -- Seuil (choix de Dorian, 14 décembre : un classement sur une liste courte dirait « je veux ça, dans cet ordre » et trahirait ce qu'on recevra) :
  -- l'ordre n'est permis qu'à partir de 10 idées sur la liste ; pour remettre l'ordre d'origine (deux tableaux vides), pas de seuil.
  if (jsonb_array_length(v_secs) + jsonb_array_length(v_gifts) > 0
      and (select count(*) from public.noel_gifts g where g.owner_id = v_id and g.removed_at is null and g.received_at is null) < 10) then
    return jsonb_build_object('error', 'few');
  end if;
  insert into public.noel_order as t (member_id, secs, gifts) values (v_id, v_secs, v_gifts)
  on conflict (member_id) do update set secs = excluded.secs, gifts = excluded.gifts, updated_at = now()
   where t.secs is distinct from excluded.secs or t.gifts is distinct from excluded.gifts;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_order(text, bigint), public.noel_order_save(text, bigint, jsonb, jsonb) from public;
grant execute on function public.noel_order(text, bigint), public.noel_order_save(text, bigint, jsonb, jsonb) to anon, authenticated;

notify pgrst, 'reload schema';
