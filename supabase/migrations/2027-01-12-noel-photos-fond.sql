-- Fond en photo, bannière en bas et sa taille (6 décembre 2026, demande de Dorian).
-- À appliquer après 2027-01-11-noel-commentaires, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- Mise en ligne : migration AVANT la page (sinon « invalid » à l'enregistrement d'un style avec ces réglages).
-- noel_style_clean : copie EXACTE de 2027-01-08-noel-musique, plus trois clés : `bg` = photo de fond (id d'une photo envoyée, même règle que `cv`),
-- `cp` = place de la bannière ('b' = en bas de la liste ; absente = en haut), `cs` = taille de la bannière ('f' fine, 'm' moyenne, 'h' haute ;
-- absente = grande, comme avant). Aucune table touchée, aucune donnée migrée. Décor seulement (règle 1).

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
  plus     text[] := array['😀','😃','😄','😁','😆','😅','🤣','😂','🙂','🙃','😉','😊','😇','🥰','😍','🤩','😘','😋',
                           '😜','🤪','😝','🤑','🤗','🤭','🤫','🤔','😏','🙄','😬','😌','😴','🥳','😎','🤓','🧐','😮',
                           '😳','🥺','😢','😭','😱','😤','😡','😈','💀','💩','🤡','👻','🎃','🥶','🥵','🤯','👶','🧒',
                           '👧','👦','👩','👨','👵','👴','🤶','👼','🤴','👰','🤵','🤰','🧝','🧛','🧞','🧟','👮','👷',
                           '💂','💃','🕺','🧘','🏃','🚶','🧗','🤸','🤹','🏊','🚣','🏇','👍','👎','👌','🤞','🤟','🤘',
                           '🤙','👋','👏','🙌','👐','🤲','🙏','🤝','✋','🤚','🖖','👆','👇','👈','👉','💅','🤳','👀',
                           '👂','👃','👄','👅','💋','🧠','🦷','🦴','🦵','🦶','🖤','🤍','🤎','💔','💕','💞','💓','💗',
                           '💘','💝','💟','💌','💯','💤','💦','💨','💬','💭','🔴','🟠','🟡','🟢','🔵','🟣','🟤','⚫',
                           '⚪','🟥','🟧','🟨','🟦','🟪','⬛','⬜','🔶','🔷','🔺','💠','🐮','🐄','🐖','🐑','🐐','🐓',
                           '🐔','🐣','🐤','🐥','🦆','🦃','🐇','🐭','🐁','🐹','🐸','🐕','🐩','🐈','🐎','🐾','🦮','🐵',
                           '🙈','🙉','🙊','🐒','🦍','🦧','🐯','🐅','🦁','🐆','🦓','🦒','🐘','🦏','🦛','🐪','🐫','🦙',
                           '🦘','🦥','🦦','🦨','🦡','🦔','🐺','🐗','🐊','🐍','🦎','🐧','🐦','🦅','🦚','🦩','🦤','🐝',
                           '🐛','🐌','🐞','🐜','🦗','🦂','🦟','🦐','🦞','🦭','🐋','🐟','🦪','🌷','🥀','🌺','🌼','💐',
                           '🌱','🪴','🌳','🌾','🌿','🍃','🍂','🌰','🎋','🪵','🌞','🌝','🌛','🌚','🌓','🌗','🌎','🌏',
                           '🌐','⛅','☔','🌂','🌀','🌁','💧','🌅','🌄','🌇','🌆','🌃','🌉','🗻','⛺','🍎','🍏','🍐',
                           '🍊','🍋','🍌','🍍','🥭','🍇','🍈','🍑','🥝','🍅','🥥','🥑','🍆','🥔','🥕','🌽','🥒','🥬',
                           '🥦','🧄','🧅','🥜','🫐','🍞','🥖','🥨','🥞','🧀','🍖','🍗','🥩','🥓','🌭','🥪','🌮','🌯',
                           '🥙','🍳','🥘','🍲','🥣','🥗','🍿','🧈','🧂','🍱','🍚','🍛','🍝','🍣','🍤','🥟','🫕','🍦',
                           '🍧','🍨','🎂','🧁','🥧','🍮','🍭','🍯','🍡','🍼','🥛','🍵','🫖','🧃','🥤','🍺','🍻','🍸',
                           '🍹','🍾','🥃','🍶','🎈','🪅','🎆','🎇','🧨','🎐','🏮','🎎','🪆','🎫','🧧','🛷','🎿','🏂',
                           '🥌','🧣','🧤','🧥','🥾','👢','⛪','🏈','⚾','🥎','🏉','🎳','🏏','🏑','🏒','🏓','🏸','🥅',
                           '⛳','🎣','🤿','🥋','🤺','🚵','🛶','🛼','🪁','🥇','🥈','🥉','🏅','🎤','🎼','🎶','🎷','🎺',
                           '🎻','🥁','🪕','🪗','🎭','🩰','🎪','🎠','🎡','🎢','🃏','🎴','🀄','🎱','🪀','🧶','🧵','🪡',
                           '🎰','👓','🥽','👔','👕','👖','👗','👘','👙','👚','👛','👜','🎒','👟','👞','👠','👡','🩴',
                           '🧢','🎩','👒','🎓','💄','💍','💼','🧳','🏠','🏡','🏢','🏥','🏫','🗼','🗽','🗿','⛲','🛁',
                           '🚿','🪑','🚪','🪟','🧺','🧹','🧼','🧽','🪥','🔑','🔒','📦','📮','📫','🛒','💡','🔋','📱',
                           '💻','⌚','⏰','⌛','📸','📹','🎥','💿','📀','📡','📞','📣','📢','🔊','🔍','🔨','🪛','🔧',
                           '🪚','🧰','🧲','🪜','🔬','🧬','🧮','🩺','💉','💊','🩹','📖','📕','📗','📘','📙','📓','📒',
                           '📝','📎','📏','📐','📌','📍','🔖','🚂','🚄','🚆','🚇','🚊','🚌','🚐','🚑','🚒','🚓','🚕',
                           '🚙','🚚','🚜','🛵','🛴','🚁','🛫','🛬','🪂','🚢','🚤','🚡','🚠','🚦','🚧','⛽','✅','❌',
                           '❓','❗','⭕','➕','🆗','🆒','🆕','🆓','🔝','🔆','🚫','⛔','🚩','🏴','🔅'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
  anc text; per_a jsonb := '{}';   -- stickers accrochés : nombre par élément
  -- Photos déjà sur la liste (couverture, stickers photo) : gardées même si un autre gestionnaire les a envoyées
  keep text[] := array(select p_keep->>'cv' where jsonb_typeof(p_keep->'cv') = 'string'
                       union select p_keep->>'bg' where jsonb_typeof(p_keep->'bg') = 'string'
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
    elsif k = 'mu' then
      -- Musique de la liste (YouTube) : identifiant de vidéo (11 caractères), seconde de départ, titre facultatif
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('v', 't', 'n')) then return null; end if;
      if coalesce(jsonb_typeof(v->'v'), '') <> 'string' or (v->>'v') !~ '^[A-Za-z0-9_-]{11}$' then return null; end if;
      if v ? 't' and (jsonb_typeof(v->'t') <> 'number' or (v->>'t') !~ '^[0-9]{1,5}$' or (v->>'t')::int > 43200) then return null; end if;
      t := null;
      if v ? 'n' then
        t := public.noel_clean_txt(v->'n', 60);
        if t is null then return null; end if;
      end if;
      o := o || jsonb_build_object('mu', jsonb_build_object('v', v->>'v', 't', coalesce((v->>'t')::int, 0)) || case when coalesce(t, '') <> '' then jsonb_build_object('n', t) else '{}'::jsonb end);
    elsif k = 'cd' then
      if jsonb_typeof(v) <> 'object' or exists (select 1 from jsonb_object_keys(v) x where x not in ('l', 'd')) then return null; end if;
      t := public.noel_clean_txt(v->'l', 30); s := v->>'d';
      if t is null or t = '' or s is null or s !~ '^\d{4}-\d{2}-\d{2}$' then return null; end if;
      begin
        if (s::date)::text <> s then return null; end if;
      exception when others then return null;
      end;
      o := o || jsonb_build_object('cd', jsonb_build_object('l', t, 'd', s));
    elsif k in ('cv', 'bg') then
      if s is null or s !~ '^[a-f0-9]{24}$' or not (exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) or s = any(keep)) then return null; end if;
      o := o || jsonb_build_object(k, s);
    elsif k = 'cp' then
      if s is distinct from 'b' then return null; end if;
      o := o || jsonb_build_object('cp', 'b');
    elsif k = 'cs' then
      if s is null or s not in ('f', 'm', 'h') then return null; end if;
      o := o || jsonb_build_object('cs', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i', 'v') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl','a'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] when 'v' then array['v'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 1000 and (el->>'z')::numeric in (1, 2, 3)
                and coalesce((el->>'r')::numeric, 0) between -180 and 180 and coalesce((el->>'fl')::numeric, 0) in (0, 1)) then return null; end if;
        one := jsonb_build_object('x', round((el->>'x')::numeric)::int, 'y', round((el->>'y')::numeric)::int, 'z', (el->>'z')::int,
                                  'r', round(coalesce((el->>'r')::numeric, 0))::int);
        if coalesce((el->>'fl')::numeric, 0) = 1 then one := one || '{"fl":1}'; end if;
        -- Accroche (facultative) : couverture « cv », titre d'une section « s:<nom> », « so » (occasion), « sa » (les autres idées), carte « g<id> ».
        -- Au plus 4 sur la couverture, 2 par section, 2 par carte. Sans accroche : ancienne position sur toute la liste.
        if el ? 'a' then
          if jsonb_typeof(el->'a') <> 'string' then return null; end if;
          anc := el->>'a';
          if anc !~ '^(cv|so|sa|g[0-9]{1,12}|s:.{1,30})$' or (anc like 's:%' and public.noel_clean_txt(to_jsonb(substr(anc, 3)), 30) is distinct from substr(anc, 3)) then return null; end if;
          per_a := per_a || jsonb_build_object(anc, coalesce((per_a->>anc)::int, 0) + 1);
          if (per_a->>anc)::int > (case when anc = 'cv' then 4 else 2 end) then return null; end if;
          one := one || jsonb_build_object('a', anc);
        end if;
        if kind = 'e' then
          if coalesce(jsonb_typeof(el->'e'), '') <> 'string' or not ((el->>'e') = any(emojis) or (el->>'e') = any(plus)) then return null; end if;
          one := one || jsonb_build_object('e', el->>'e');
        else
          one := one || jsonb_build_object('k', kind);
          if kind in ('b', 'p') then
            t := public.noel_clean_txt(el->'t', case kind when 'b' then 60 else 120 end);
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

notify pgrst, 'reload schema';
