-- « Mon merci » : le vocal en WAV (6 décembre 2026, demande de Dorian : « le vocal ne s'entend que la première seconde »).
-- Sur iPhone, MediaRecorder produit un MP4 fragmenté que Safari ne relit pas en entier. La page enregistre donc elle-même un WAV (mono, 11 025 Hz,
-- 16 bits, 20 s au plus : ~441 Ko, lisible partout). La base l'accepte : 'audio/wav' (signature RIFF…WAVE), audio jusqu'à 480 Ko (le serveur relaie 1 Mo
-- au plus : 480 Ko en base64 = 640 Ko). Les anciens types restent permis. Aucune donnée touchée. Mise en ligne : migration AVANT la page.
alter table public.noel_thanks drop constraint if exists noel_thanks_audio_check;
alter table public.noel_thanks add constraint noel_thanks_audio_check check (audio is null or octet_length(audio) between 500 and 480000);
alter table public.noel_thanks drop constraint if exists noel_thanks_audio_mime_check;
alter table public.noel_thanks add constraint noel_thanks_audio_mime_check check (audio_mime is null or audio_mime in ('audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg', 'audio/wav'));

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
    if p_kind = 'audio' and (octet_length(b) not between 500 and 480000
        or p_mime is null or p_mime not in ('audio/webm', 'audio/mp4', 'audio/ogg', 'audio/mpeg', 'audio/wav')
        or (p_mime = 'audio/wav' and (substring(b from 1 for 4) <> '\x52494646'::bytea or substring(b from 9 for 4) <> '\x57415645'::bytea))) then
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

-- Droits : inchangés (CREATE OR REPLACE garde les droits d'exécution de noel_thanks_save)
notify pgrst, 'reload schema';
