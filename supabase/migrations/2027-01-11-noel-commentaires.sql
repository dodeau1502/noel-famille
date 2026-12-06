-- Commentaires sous une liste (6 décembre 2026, demande de Dorian : « une section commentaires en bas des listes, avec un système de réponse du
-- propriétaire, pas anonyme le tout »). Chaque commentaire porte le prénom de son auteur ; le propriétaire (ou qui gère sa liste) répond sous chaque commentaire.
-- Comme les réactions : porte sur la LISTE, jamais sur un cadeau ni sur une réservation (règle 1) ; la page rappelle de ne pas dire ce qu'on offre.
-- 1. Table noel_comments (fermée : RLS, aucune policy, revoke ; journalisée ; jamais effacée : supprimer = removed_at) : liste, auteur, texte (1 à 300 car.),
--    réponse (texte, auteur de la réponse, date ; vide = retirée).
-- 2. noel_comment_add(p_token, p_list, p_body) : celui qui voit la liste, ni son propriétaire ni qui la gère (eux répondent) ; 20 par heure.
-- 3. noel_comment_reply(p_token, p_id, p_body) : le propriétaire ou qui gère sa liste ; texte vide = retirer la réponse.
-- 4. noel_comment_remove(p_token, p_id) : l'auteur, le propriétaire, qui gère la liste, ou l'administrateur (removed_at).
-- 5. noel_comments(p_token, p_list) : tout ce que voit celui qui voit la liste (prénoms ; comptes supprimés exclus), les 100 derniers, du plus récent au plus ancien ;
--    can_write, owner (propriétaire ou gestionnaire), unanswered (sans réponse, pour le propriétaire seulement).
-- Mise en ligne : migration AVANT la page.

create table public.noel_comments (
  id bigserial primary key,
  list_id bigint not null references public.noel_members(id),
  author_id bigint not null references public.noel_members(id),
  body text not null check (char_length(body) between 1 and 300),
  created_at timestamptz not null default now(),
  removed_at timestamptz,
  reply text check (reply is null or char_length(reply) between 1 and 300),
  reply_by bigint references public.noel_members(id),
  reply_at timestamptz,
  check (list_id <> author_id),
  check ((reply is null) = (reply_by is null) and (reply is null) = (reply_at is null))
);
create index noel_comments_list_idx on public.noel_comments (list_id, created_at desc);
alter table public.noel_comments enable row level security;
revoke all on public.noel_comments from public, anon, authenticated;
revoke all on sequence public.noel_comments_id_seq from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_comments for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_comments for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_comments for each statement execute function public.noel_no_delete();

create or replace function public.noel_comment_add(p_token text, p_list bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); t text; n int; v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_list is null or p_list = me.id or public.noel_manages(me.id, p_list) or not public.noel_sees(me.id, p_list)
     or not exists (select 1 from public.noel_members where id = p_list and removed_at is null and has_list) then
    return jsonb_build_object('error', 'denied');
  end if;
  t := public.noel_clean_txt(to_jsonb(coalesce(p_body, '')), 300);
  if t is null or t = '' then return jsonb_build_object('error', 'invalid'); end if;
  select count(*) into n from public.noel_comments where author_id = me.id and created_at > now() - interval '1 hour';
  if n >= 20 then return jsonb_build_object('error', 'throttled'); end if;
  insert into public.noel_comments(list_id, author_id, body) values (p_list, me.id, t) returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.noel_comment_reply(p_token text, p_id bigint, p_body text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); c public.noel_comments; t text;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into c from public.noel_comments where id = p_id and removed_at is null for update;
  if c.id is null or not (c.list_id = me.id or public.noel_manages(me.id, c.list_id)) then return jsonb_build_object('error', 'denied'); end if;
  t := public.noel_clean_txt(to_jsonb(coalesce(p_body, '')), 300);
  if t is null then return jsonb_build_object('error', 'invalid'); end if;
  if t = '' then
    update public.noel_comments set reply = null, reply_by = null, reply_at = null where id = c.id;
  else
    update public.noel_comments set reply = t, reply_by = me.id, reply_at = now() where id = c.id;
  end if;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_comment_remove(p_token text, p_id bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); c public.noel_comments;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into c from public.noel_comments where id = p_id and removed_at is null for update;
  if c.id is null or not (c.author_id = me.id or c.list_id = me.id or public.noel_manages(me.id, c.list_id) or me.is_admin) then
    return jsonb_build_object('error', 'denied');
  end if;
  update public.noel_comments set removed_at = now() where id = c.id;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_comments(p_token text, p_list bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_owner boolean; v_write boolean;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_list is null or not public.noel_sees(me.id, p_list) then return jsonb_build_object('error', 'denied'); end if;
  v_owner := p_list = me.id or public.noel_manages(me.id, p_list);
  v_write := not v_owner and exists (select 1 from public.noel_members where id = p_list and removed_at is null and has_list);
  return jsonb_build_object(
    'can_write', v_write, 'owner', v_owner,
    'unanswered', case when v_owner then (select count(*) from public.noel_comments c join public.noel_members a on a.id = c.author_id and a.removed_at is null
                                           where c.list_id = p_list and c.removed_at is null and c.reply is null) else 0 end,
    'list', coalesce((select jsonb_agg(z.x order by z.at desc, z.cid desc) from (
      select c.created_at as at, c.id as cid,
             jsonb_build_object('id', c.id, 'by', jsonb_build_object('id', a.id, 'name', a.name), 'at', c.created_at, 'body', c.body, 'mine', a.id = me.id,
               'reply', c.reply, 'reply_at', c.reply_at, 'reply_by', rb.name,
               'can_remove', (a.id = me.id or v_owner or me.is_admin)) as x
        from public.noel_comments c
        join public.noel_members a on a.id = c.author_id and a.removed_at is null
        left join public.noel_members rb on rb.id = c.reply_by
       where c.list_id = p_list and c.removed_at is null
       order by c.created_at desc, c.id desc limit 100) z), '[]'::jsonb));
end $$;

revoke all on function public.noel_comment_add(text, bigint, text), public.noel_comment_reply(text, bigint, text), public.noel_comment_remove(text, bigint),
  public.noel_comments(text, bigint) from public;
grant execute on function public.noel_comment_add(text, bigint, text), public.noel_comment_reply(text, bigint, text), public.noel_comment_remove(text, bigint),
  public.noel_comments(text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
