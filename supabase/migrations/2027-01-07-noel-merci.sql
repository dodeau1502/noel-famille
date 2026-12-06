-- « Mon merci » (6 décembre 2026, demande de Dorian) : chacun peut enregistrer à l'avance un petit mot vocal et choisir un GIF de remerciement
-- pour SA liste. Quand quelqu'un prend un cadeau sur cette liste, c'est CELUI QUI OFFRE qui entend et voit le merci, tout de suite.
-- Règle 1 : le propriétaire n'est jamais prévenu de rien ; il ne voit que ce qu'il a lui-même enregistré. Aucune réponse du propriétaire ne
-- dépend d'une réservation.
-- 1. Table noel_thanks (fermée : RLS, aucune policy, revoke ; jamais effacée : retirer = colonnes à null ; journalisée) : une ligne par liste,
--    un audio (500 octets à 250 Ko : webm, mp4, ogg ou mpeg) et un GIF (500 octets à 700 Ko, signature GIF8). Chaque version a un identifiant
--    au hasard (adresse /merci/<id>) : un nouvel enregistrement change l'identifiant, les anciennes adresses ne servent plus.
--    Taille : le serveur relaie 1 Mo au plus par demande, l'audio et le GIF partent donc séparément.
-- 2. noel_thanks_save(p_token, p_member, p_kind, p_data, p_mime) : p_member null = moi ; ou une liste que je gère. p_data vide = retirer.
--    20 changements par heure et par liste.
-- 3. noel_thanks_mine(p_token, p_member) : ce que j'ai enregistré (identifiants), pour moi ou une liste que je gère.
-- 4. noel_thanks(p_token, p_member) : pour celui qui OFFRE quelque chose sur la liste de p_member (prise, offre « plusieurs fois » ou
--    participation) : les identifiants du merci. Rien sinon (même réponse « vide » qu'une liste sans merci).
-- 5. noel_thanks_get(p_id) : lecture par le serveur (adresse /merci/<id>), clé de service seulement, jamais relayée.
-- Mise en ligne : migration AVANT la page.

create table public.noel_thanks (
  member_id bigint primary key references public.noel_members(id),
  audio bytea check (audio is null or octet_length(audio) between 500 and 250000),
  audio_mime text check (audio_mime is null or audio_mime in ('audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg')),
  audio_id text check (audio_id is null or audio_id ~ '^[a-f0-9]{24}$'),
  gif bytea check (gif is null or octet_length(gif) between 500 and 700000),
  gif_id text check (gif_id is null or gif_id ~ '^[a-f0-9]{24}$'),
  updated_at timestamptz not null default now(),
  hour_at timestamptz,
  hour_n int not null default 0,
  check ((audio is null) = (audio_mime is null and audio_id is null)),
  check ((gif is null) = (gif_id is null))
);
alter table public.noel_thanks enable row level security;
revoke all on public.noel_thanks from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_thanks for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_thanks for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_thanks for each statement execute function public.noel_no_delete();

create or replace function public.noel_thanks_save(p_token text, p_member bigint, p_kind text, p_data text, p_mime text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare me public.noel_members := public.noel_auth(p_token); who bigint; b bytea; v text; cur public.noel_thanks; n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  who := coalesce(p_member, me.id);
  if not (who = me.id or public.noel_manages(me.id, who)) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = who and removed_at is null and has_list) then return jsonb_build_object('error', 'denied'); end if;
  if p_kind not in ('audio', 'gif') then return jsonb_build_object('error', 'invalid'); end if;
  if nullif(p_data, '') is not null then
    if char_length(p_data) > 960000 then return jsonb_build_object('error', 'invalid'); end if;
    begin b := decode(p_data, 'base64'); exception when others then return jsonb_build_object('error', 'invalid'); end;
    if p_kind = 'gif' and (octet_length(b) not between 500 and 700000 or substring(b from 1 for 4) <> '\x47494638'::bytea) then
      return jsonb_build_object('error', 'invalid');
    end if;
    if p_kind = 'audio' and (octet_length(b) not between 500 and 250000
        or p_mime is null or p_mime not in ('audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg')) then
      return jsonb_build_object('error', 'invalid');
    end if;
    v := encode(gen_random_bytes(12), 'hex');
  end if;
  insert into public.noel_thanks(member_id) values (who) on conflict (member_id) do nothing;
  select * into cur from public.noel_thanks where member_id = who for update;
  n := case when cur.hour_at is not null and cur.hour_at > now() - interval '1 hour' then cur.hour_n else 0 end;
  if n >= 20 then return jsonb_build_object('error', 'throttled'); end if;
  if p_kind = 'gif' then
    update public.noel_thanks set gif = b, gif_id = v, updated_at = now(),
           hour_at = case when n = 0 then now() else hour_at end, hour_n = n + 1 where member_id = who;
  else
    update public.noel_thanks set audio = b, audio_mime = case when b is null then null else p_mime end, audio_id = v, updated_at = now(),
           hour_at = case when n = 0 then now() else hour_at end, hour_n = n + 1 where member_id = who;
  end if;
  return jsonb_build_object('ok', true, 'id', v);
end $$;

create or replace function public.noel_thanks_mine(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); who bigint; t public.noel_thanks;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  who := coalesce(p_member, me.id);
  if not (who = me.id or public.noel_manages(me.id, who)) then return jsonb_build_object('error', 'denied'); end if;
  select * into t from public.noel_thanks where member_id = who;
  return jsonb_build_object('audio', t.audio_id, 'gif', t.gif_id, 'mime', t.audio_mime);
end $$;

create or replace function public.noel_thanks(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); t public.noel_thanks;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or p_member = me.id or public.noel_manages(me.id, p_member) or not public.noel_sees(me.id, p_member)
     or not exists (select 1 from public.noel_gifts g where g.owner_id = p_member and g.removed_at is null and public.noel_i_offer(me.id, g.id)) then
    return jsonb_build_object('audio', null, 'gif', null, 'mime', null);
  end if;
  select * into t from public.noel_thanks where member_id = p_member;
  return jsonb_build_object('audio', t.audio_id, 'gif', t.gif_id, 'mime', t.audio_mime);
end $$;

create or replace function public.noel_thanks_get(p_id text)
returns jsonb language sql stable security definer set search_path = public as $$
  select case when t.audio_id = p_id then jsonb_build_object('mime', t.audio_mime, 'data', encode(t.audio, 'base64'))
              else jsonb_build_object('mime', 'image/gif', 'data', encode(t.gif, 'base64')) end
    from public.noel_thanks t where p_id ~ '^[a-f0-9]{24}$' and (t.audio_id = p_id or t.gif_id = p_id) limit 1
$$;

revoke all on function public.noel_thanks_save(text, bigint, text, text, text), public.noel_thanks_mine(text, bigint),
  public.noel_thanks(text, bigint), public.noel_thanks_get(text) from public;
grant execute on function public.noel_thanks_save(text, bigint, text, text, text), public.noel_thanks_mine(text, bigint),
  public.noel_thanks(text, bigint) to anon, authenticated;

notify pgrst, 'reload schema';
