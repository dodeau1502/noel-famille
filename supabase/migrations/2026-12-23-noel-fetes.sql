-- Fêtes et souvenirs (2 décembre 2026, idées 21 à 25 de Dorian).
-- À appliquer après 2026-12-22-noel-depuis, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (sinon « invalid » au premier sticker dessiné, nouveau fond ou nouvel effet).
-- 1. noel_style_clean : copie EXACTE de 2026-12-19-noel-corrections plus
--    - 4 fonds de saison : printemps, ete, automne, fete ;
--    - 4 effets d'ouverture : enveloppe (cachet de cire), rideaux, neige, gratter (carte à gratter sur le titre) ;
--    - un 7e genre de sticker, k = 'v' : dessin fait maison (SVG de la page), clé v dans la liste fermée svgs.
--    supabase/functions/style-parity.test.mjs compare désormais la page à CETTE migration.
-- 2. « 🎉 Souhaiter bon anniversaire » (le jour même, heure de Paris) : table fermée noel_birthday_wishes, une ligne par personne,
--    par liste et par année, jamais effacée. Porte sur la personne, jamais sur un cadeau (règle 1). Même logique que « Bravo pour la déco » :
--    noel_birthday_wish (qui voit la liste, ni le propriétaire ni qui la gère), noel_birthday_wishes (propriétaire et gestionnaires :
--    les prénoms ; les autres : mine et le nombre). Limite acceptée : un vœu montre que la personne a ouvert la liste.
-- 3. Livre des cadeaux : table fermée noel_souvenirs (une ligne par cadeau reçu : petit mot de 200 caractères, photo), journalisée,
--    jamais effacée. noel_souvenir_save : le propriétaire ou qui gère sa liste, seulement pour un cadeau « reçu » (noel_received non nul) ;
--    une NOUVELLE photo doit être à celui qui enregistre. noel_souvenirs : mêmes personnes, souvenirs des cadeaux reçus.
--    Rien n'est montré à ceux qui offrent (règle 1 : seule la personne écrit, sur ce qu'elle a déjà reçu).

create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon','printemps','ete','automne','fete'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace','enveloppe','rideaux','neige','gratter'];
  svgs     text[] := array['polenord','kraft','houx','couronne','etoile','fleur','soleil','feuille','ballon'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰',
                           '🦋','🐢','🐙','🦉','🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽',
                           '🏀','🎾','🏐','🏄','🚴','🥊','🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧',
                           '🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸','🛸','🪐','🌌',
                           '👽','🤖','👾','🌠','🔭','🌑','💫','🌕','🦾','🪄','🧙','📜','🏰','🧚','👸','🌹','🔮',
                           '🧪','🐉','⚡','🦢','🧊','💥','🦸','🦹','🦇','💪','🥷','🎯','🏆','🦜','⚓','💰','🧭',
                           '🦑','🤠','🐴','🦖','🦕','🌋','🥚','🌴','🐠','🐬','🐳','🧜','🐚','🦀','🐡','🦈','🍄',
                           '🪙','🟩','🟫','🧱','🐷','🏁','🚲','📼','🧇','🔦','📻','📺','🛹','💾','🍜','🍥','🍙',
                           '🎏','🏯','🐲'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select e.v->>'i' from jsonb_array_elements(case when jsonb_typeof(p_keep->'s') = 'array' then p_keep->'s' else '[]' end) as e(v)
                        where jsonb_typeof(e.v) = 'object' and jsonb_typeof(e.v->'i') = 'string');
begin
  if jsonb_typeof(p_style) <> 'object' then return null; end if;
  for k, v in select key, value from jsonb_each(p_style) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'c' then
      if s is null or not (s = any(colors)) then return null; end if;
      if s <> 'sapin' then o := o || jsonb_build_object('c', s); end if;
    elsif k in ('k', 'd') then
      if s is null or s !~ '^#[0-9a-f]{6}$' then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'f'  then if s is null or not (s = any(fonds))   then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'p'  then if s is null or not (s = any(polices)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fm' then if s is null or not (s = any(formes))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ds' then if s is null or not (s = any(dispos))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'sp' then if s is null or not (s = any(seps))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'ou' then if s is null or not (s = any(ouvs))    then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'fr' then if s is null or not (s = any(cadres))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k = 'tc' then if s is null or not (s = any(colors))  then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sg', 'av', 'te') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
    elsif k in ('sd', 'an') then
      if v <> '1'::jsonb then return null; end if;
      o := o || jsonb_build_object(k, 1);
    elsif k in ('ti', 'm', 'h', 'ca') then
      t := public.noel_clean_txt(v, case k when 'ti' then 40 when 'm' then 60 when 'h' then 40 else 300 end);
      if t is null then return null; end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k = 'cv' then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -45 and 45 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 24 else 40 end);
            if t is null or t = '' then return null; end if;
            one := one || jsonb_build_object('t', t);
            if kind = 'p' then n_p := n_p + 1; else n_b := n_b + 1; end if;
          end if;
          if kind in ('p', 'r', 'w') then
            if coalesce(jsonb_typeof(el->'q'), '') <> 'number' or (el->>'q')::numeric not in (0, 1, 2, 3) then return null; end if;
            one := one || jsonb_build_object('q', (el->>'q')::int);
          end if;
          if kind = 'v' then
            if coalesce(jsonb_typeof(el->'v'), '') <> 'string' or not ((el->>'v') = any(svgs)) then return null; end if;
            one := one || jsonb_build_object('v', el->>'v');
          end if;
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not (exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) or (el->>'i') = any(keep)) then return null; end if;
            one := one || jsonb_build_object('i', el->>'i'); n_i := n_i + 1;
          end if;
        end if;
        arr := arr || jsonb_build_array(one); n := n + 1;
      end loop;
      if n_p > 3 or n_b > 4 or n_i > 3 then return null; end if;
      if n > 0 then o := o || jsonb_build_object('s', arr); end if;
    else
      return null;      -- clé inconnue
    end if;
  end loop;
  return o;
end $$;
revoke all on function public.noel_style_clean(bigint,jsonb,jsonb) from public, anon, authenticated;

-- 2. Vœux d'anniversaire
create table public.noel_birthday_wishes (
  owner_id bigint not null references public.noel_members(id),
  member_id bigint not null references public.noel_members(id),
  year int not null check (year between 2026 and 2200),
  wished_at timestamptz not null default now(),
  primary key (owner_id, member_id, year),
  check (owner_id <> member_id)
);
alter table public.noel_birthday_wishes enable row level security;
revoke all on public.noel_birthday_wishes from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_birthday_wishes for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_birthday_wishes for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_birthday_wishes for each statement execute function public.noel_no_delete();

-- C'est son anniversaire aujourd'hui (heure de Paris) ? 29 février : le 28 les autres années.
create or replace function public.noel_birthday_today(p_member bigint)
returns boolean language sql stable set search_path = public as $$
  select coalesce((select m.birth_month = extract(month from d)::int
                      and (m.birth_day = extract(day from d)::int
                           or (m.birth_month = 2 and m.birth_day = 29 and extract(day from d)::int = 28
                               and extract(day from (date_trunc('year', d) + interval '1 month 28 days'))::int <> 29))
                     from public.noel_members m, (select (now() at time zone 'Europe/Paris')::date as d) t
                    where m.id = p_member and m.removed_at is null and m.birth_month is not null), false)
$$;
revoke all on function public.noel_birthday_today(bigint) from public, anon, authenticated;

create or replace function public.noel_birthday_wish(p_token text, p_member bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or p_member = me.id or public.noel_manages(me.id, p_member) or not public.noel_sees(me.id, p_member) then
    return jsonb_build_object('error', 'denied');
  end if;
  if not public.noel_birthday_today(p_member) then return jsonb_build_object('error', 'invalid'); end if;
  insert into public.noel_birthday_wishes (owner_id, member_id, year)
  values (p_member, me.id, extract(year from now() at time zone 'Europe/Paris')::int)
  on conflict do nothing;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_birthday_wishes(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); y int := extract(year from now() at time zone 'Europe/Paris')::int; n int;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if p_member is null or not (p_member = me.id or public.noel_sees(me.id, p_member)) then return jsonb_build_object('error', 'denied'); end if;
  if not public.noel_birthday_today(p_member) then return jsonb_build_object('today', false, 'count', 0); end if;
  select count(*) into n from public.noel_birthday_wishes w join public.noel_members m on m.id = w.member_id
   where w.owner_id = p_member and w.year = y and m.removed_at is null;
  if p_member = me.id or public.noel_manages(me.id, p_member) then
    return jsonb_build_object('today', true, 'count', n, 'names', coalesce((select jsonb_agg(m.name order by w.wished_at)
      from public.noel_birthday_wishes w join public.noel_members m on m.id = w.member_id
     where w.owner_id = p_member and w.year = y and m.removed_at is null), '[]'::jsonb));
  end if;
  return jsonb_build_object('today', true, 'count', n, 'mine', exists (select 1 from public.noel_birthday_wishes w
    where w.owner_id = p_member and w.member_id = me.id and w.year = y));
end $$;

revoke all on function public.noel_birthday_wish(text,bigint), public.noel_birthday_wishes(text,bigint) from public;
grant execute on function public.noel_birthday_wish(text,bigint), public.noel_birthday_wishes(text,bigint) to anon, authenticated;

-- 3. Livre des cadeaux : souvenirs des cadeaux reçus
create table public.noel_souvenirs (
  gift_id bigint primary key references public.noel_gifts(id),
  note text check (note is null or char_length(note) <= 200),
  photo text check (photo is null or photo ~ '^[a-f0-9]{24}$'),
  by_id bigint not null references public.noel_members(id),
  updated_at timestamptz not null default now()
);
alter table public.noel_souvenirs enable row level security;
revoke all on public.noel_souvenirs from public, anon, authenticated;
create trigger noel_journal_trg after update or delete on public.noel_souvenirs for each row execute function public.noel_log();
create trigger noel_keep_row before delete on public.noel_souvenirs for each row execute function public.noel_no_delete();
create trigger noel_keep_all before truncate on public.noel_souvenirs for each statement execute function public.noel_no_delete();

create or replace function public.noel_souvenir_save(p_token text, p_gift bigint, p_note text, p_photo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; v_note text; v_photo text; old public.noel_souvenirs;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_gift and removed_at is null;
  if g.id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id)) then return jsonb_build_object('error', 'denied'); end if;
  if public.noel_received(g.id) is null then return jsonb_build_object('error', 'invalid'); end if;
  v_note := public.noel_clean_txt(to_jsonb(coalesce(p_note, '')), 200);
  if v_note is null then return jsonb_build_object('error', 'invalid'); end if;
  v_photo := nullif(coalesce(p_photo, ''), '');
  select * into old from public.noel_souvenirs where gift_id = g.id;
  if v_photo is not null and (v_photo !~ '^[a-f0-9]{24}$' or not (v_photo is not distinct from old.photo
     or exists (select 1 from public.noel_photos p where p.id = v_photo and p.member_id = me.id))) then
    return jsonb_build_object('error', 'invalid');
  end if;
  insert into public.noel_souvenirs as s (gift_id, note, photo, by_id) values (g.id, nullif(v_note, ''), v_photo, me.id)
  on conflict (gift_id) do update set note = excluded.note, photo = excluded.photo, by_id = excluded.by_id, updated_at = now()
    where s.note is distinct from excluded.note or s.photo is distinct from excluded.photo;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_souvenirs(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_id bigint;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_id := coalesce(p_member, me.id);
  if v_id <> me.id and not public.noel_manages(me.id, v_id) then return jsonb_build_object('error', 'denied'); end if;
  return jsonb_build_object('souvenirs', coalesce((select jsonb_object_agg(s.gift_id::text, jsonb_strip_nulls(jsonb_build_object('n', s.note, 'i', s.photo)))
    from public.noel_souvenirs s join public.noel_gifts g on g.id = s.gift_id
   where g.owner_id = v_id and g.removed_at is null and public.noel_received(g.id) is not null
     and (s.note is not null or s.photo is not null)), '{}'::jsonb));
end $$;

revoke all on function public.noel_souvenir_save(text,bigint,text,text), public.noel_souvenirs(text,bigint) from public;
grant execute on function public.noel_souvenir_save(text,bigint,text,text), public.noel_souvenirs(text,bigint) to anon, authenticated;

notify pgrst, 'reload schema';
