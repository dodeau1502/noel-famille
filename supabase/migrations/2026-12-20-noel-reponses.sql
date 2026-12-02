-- Réponses aux suggestions (2 décembre 2026, demande de Dorian).
-- Chacun voit ses propres suggestions envoyées, avec la réponse de l'administrateur en dessous ; l'administrateur répond depuis #idee.
-- 1. noel_suggestions gagne `reply` (1 000 caractères au plus) et `replied_at`. Table toujours fermée, jamais effacée, journalisée
--    (déclencheur noel_journal_trg de 2026-12-16-noel-suggestions : chaque réponse modifiée garde l'état d'avant).
-- 2. noel_suggestions (administrateur) renvoie aussi la réponse.
-- 3. noel_suggestion_reply (administrateur) : pose, change ou efface (texte vide) la réponse ; répondre marque la suggestion lue.
-- 4. noel_my_suggestions (tout membre) : SES suggestions seulement, les plus récentes d'abord (50 au plus), avec la réponse.
-- Aucun lien avec les listes ni les réservations (règle 1). Mise en ligne : migration AVANT la page.

alter table public.noel_suggestions
  add column reply text check (reply is null or char_length(reply) between 1 and 1000),
  add column replied_at timestamptz;

create or replace function public.noel_suggestions(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('suggestions', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', m.name, 'body', s.body,
           'at', to_char(s.created_at at time zone 'Europe/Paris', 'YYYY-MM-DD'), 'done', s.done_at is not null, 'reply', s.reply) order by s.done_at is not null, s.created_at desc)
         from public.noel_suggestions s join public.noel_members m on m.id = s.member_id), '[]'::jsonb));
end $$;

create or replace function public.noel_suggestion_reply(p_token text, p_id bigint, p_reply text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v text := nullif(btrim(coalesce(p_reply, '')), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if not me.is_admin then return jsonb_build_object('error', 'denied'); end if;
  if char_length(v) > 1000 then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_suggestions
     set reply = v,
         replied_at = case when v is null then null when v is distinct from reply then now() else replied_at end,
         done_at = case when v is null then done_at else coalesce(done_at, now()) end
   where id = p_id;
  if not found then return jsonb_build_object('error', 'invalid'); end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_my_suggestions(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('suggestions', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'body', x.body,
           'at', to_char(x.created_at at time zone 'Europe/Paris', 'YYYY-MM-DD'), 'reply', x.reply,
           'replied', to_char(x.replied_at at time zone 'Europe/Paris', 'YYYY-MM-DD"T"HH24:MI:SS')) order by x.created_at desc)
         from (select * from public.noel_suggestions s where s.member_id = me.id order by s.created_at desc limit 50) x), '[]'::jsonb));
end $$;

revoke all on function public.noel_suggestion_reply(text,bigint,text), public.noel_my_suggestions(text) from public;
grant execute on function public.noel_suggestion_reply(text,bigint,text), public.noel_my_suggestions(text) to anon, authenticated;

notify pgrst, 'reload schema';
