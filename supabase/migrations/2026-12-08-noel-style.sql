-- 8 décembre 2026 : personnalisation de sa liste (demande de Dorian) : thème, stickers posés librement, cartes, sections, ouverture.
-- À appliquer en tant que noel_owner (`set role noel_owner;`, psql --single-transaction), après un pg_dump -Fc, d'abord sur une copie.
--
-- Deux endroits, du décor seulement :
--  * noel_members.style (jsonb) : le style de la liste (voir noel_style_clean pour la forme exacte) ;
--  * noel_gifts.deco (jsonb) : le décor d'un cadeau (étiquette, couleur, envie en cœurs, emoji, section, grande carte).
-- Tout vient de listes fermées, de nombres bornés ou de textes courts (échappés à l'affichage). Les photos (couverture, stickers photo)
-- doivent avoir été envoyées par la personne qui enregistre (noel_photos). Chacun règle SA liste ; un gestionnaire règle celle de l'enfant
-- qu'il gère. Visible par les personnes qui voient la liste (comme la photo). Aucun lien avec les réservations (règle 1) :
-- noel_home ne change pas, noel_list ajoute seulement « deco », identique pour tous.
-- Les listes fermées (couleurs, fonds, emojis…) sont aussi dans la page (PAL, FONDS, PACKS…) : supabase/functions/style-parity.test.mjs les compare.

alter table public.noel_members add column style jsonb;
alter table public.noel_members add constraint noel_members_style_chk
  check (style is null or (jsonb_typeof(style) = 'object' and octet_length(style::text) < 4000));
alter table public.noel_gifts add column deco jsonb;
alter table public.noel_gifts add constraint noel_gifts_deco_chk
  check (deco is null or (jsonb_typeof(deco) = 'object' and octet_length(deco::text) < 400));

-- Texte court : null si ce n'est pas du texte, trop long ou avec des caractères de contrôle ; '' si vide
create or replace function public.noel_clean_txt(v jsonb, maxlen int)
returns text language sql immutable as $$
  select case when jsonb_typeof(v) <> 'string' then null
              else (select case when char_length(t) > maxlen or t ~ '[[:cntrl:]]' then null else t end
                      from (select trim(regexp_replace(v #>> '{}', '\s+', ' ', 'g')) as t) x) end
$$;

-- Vérifie et normalise un style. Renvoie null si quelque chose est refusé.
-- p_me : la personne qui enregistre (ses photos seulement).
create or replace function public.noel_style_clean(p_me bigint, p_style jsonb)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points'];
  polices  text[] := array['manuscrite','elegante','ronde'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne'];
  ouvs     text[] := array['paquet','confettis'];
  cadres   text[] := array['bonnet','couronne','etoiles'];
  emojis   text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                           '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵',
                           '🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰','🦋','🐢','🐙','🦉',
                           '🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋',
                           '⚽','🏀','🎾','🏐','🏄','🚴','🥊',
                           '🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧','🚀','🌍','🚗','⛵',
                           '💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸'];
  k text; v jsonb; el jsonb; kk text; kind text; t text; s text;
  o jsonb := '{}'; arr jsonb := '[]'; one jsonb; n int := 0; n_p int := 0; n_i int := 0; n_b int := 0;
  allowed text[];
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
    elsif k in ('sg', 'av') then if s is null or not (s = any(emojis)) then return null; end if; o := o || jsonb_build_object(k, s);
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
      if s is null or s !~ '^[a-f0-9]{24}$' or not exists (select 1 from public.noel_photos p where p.id = s and p.member_id = p_me) then return null; end if;
      o := o || jsonb_build_object('cv', s);
    elsif k = 's' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 12 then return null; end if;
      for el in select value from jsonb_array_elements(v) loop
        if jsonb_typeof(el) <> 'object' then return null; end if;
        kind := coalesce(el->>'k', 'e');
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] else array['q'] end;
        if exists (select 1 from jsonb_object_keys(el) x where not (x = any(allowed))) then return null; end if;
        -- Position (0 à 100), taille (1 à 3), inclinaison (-45 à 45), miroir (0 ou 1) : des nombres, rien d'autre
        if coalesce(jsonb_typeof(el->'x'), '') <> 'number' or coalesce(jsonb_typeof(el->'y'), '') <> 'number' or coalesce(jsonb_typeof(el->'z'), '') <> 'number'
           or (el ? 'r' and jsonb_typeof(el->'r') <> 'number') or (el ? 'fl' and jsonb_typeof(el->'fl') <> 'number') then return null; end if;
        if not ((el->>'x')::numeric between 0 and 100 and (el->>'y')::numeric between 0 and 100 and (el->>'z')::numeric in (1, 2, 3)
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
          if kind = 'i' then
            if coalesce(jsonb_typeof(el->'i'), '') <> 'string' or (el->>'i') !~ '^[a-f0-9]{24}$'
               or not exists (select 1 from public.noel_photos p where p.id = el->>'i' and p.member_id = p_me) then return null; end if;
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

-- Mon style (p_member null), ou celui d'un enfant que je gère. p_style null ou {} : style d'origine.
create or replace function public.noel_style_save(p_token text, p_member bigint, p_style jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_target bigint; v_new jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_target := coalesce(p_member, me.id);
  if v_target <> me.id and not public.noel_manages(me.id, v_target) then return jsonb_build_object('error', 'denied'); end if;
  if not exists (select 1 from public.noel_members where id = v_target and removed_at is null) then return jsonb_build_object('error', 'denied'); end if;
  if p_style is null or p_style = '{}'::jsonb or p_style = 'null'::jsonb then
    update public.noel_members set style = null where id = v_target;
    return jsonb_build_object('ok', true);
  end if;
  v_new := public.noel_style_clean(me.id, p_style);
  if v_new is null then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set style = nullif(v_new, '{}'::jsonb) where id = v_target;
  return jsonb_build_object('ok', true);
end $$;

-- Décor d'un cadeau : tg étiquette (20), hc couleur, w envie 1 à 3 cœurs, em emoji, sc section (30), bg grande carte (1).
-- Ma liste, celles que je gère, ou toutes pour l'administrateur (comme noel_gift_save). Ne compte pas comme une modification du cadeau.
create or replace function public.noel_gift_deco(p_token text, p_id bigint, p_deco jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); g public.noel_gifts; o jsonb := '{}'; k text; v jsonb; s text; t text;
        colors text[] := array['rouge','or','bleu','violet','rose','orange','ardoise','sapin'];
        emojis text[] := array['🎄','🎁','⭐','🌟','⛄','🎅','🦌','🔔','🧦','🍪','🍫','🍬','🎀','🎉','🎊','🥂','✨',
                               '🌈','🌸','🌻','🍀','🌙','🌊','🍁','🌲','🌵','🐻','🐱','🐶','🦊','🦄','🐼','🐨','🐰','🦋','🐢','🐙','🦉',
                               '🍕','🍔','🍟','🍩','🍰','🍓','🍒','🍉','🥐','☕','🍷','🧋','⚽','🏀','🎾','🏐','🏄','🚴','🥊',
                               '🎮','🎲','🧩','📚','🎨','🎬','🎵','🎸','🎹','📷','🎧','🚀','🌍','🚗','⛵','💖','💚','💙','💜','🧡','💛','🔥','💎','👑','🧸'];
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into g from public.noel_gifts where id = p_id and removed_at is null;
  if g.id is null or not (g.owner_id = me.id or public.noel_manages(me.id, g.owner_id) or me.is_admin) then return jsonb_build_object('error', 'denied'); end if;
  if p_deco is null or p_deco = '{}'::jsonb or p_deco = 'null'::jsonb then
    update public.noel_gifts set deco = null where id = g.id;
    return jsonb_build_object('ok', true);
  end if;
  if jsonb_typeof(p_deco) <> 'object' then return jsonb_build_object('error', 'invalid'); end if;
  for k, v in select key, value from jsonb_each(p_deco) loop
    s := case when jsonb_typeof(v) = 'string' then v #>> '{}' end;
    if k = 'tg' or k = 'sc' then
      t := public.noel_clean_txt(v, case k when 'tg' then 20 else 30 end);
      if t is null then return jsonb_build_object('error', 'invalid'); end if;
      if t <> '' then o := o || jsonb_build_object(k, t); end if;
    elsif k = 'hc' then
      if s is null or not (s = any(colors)) then return jsonb_build_object('error', 'invalid'); end if;
      if s <> 'sapin' then o := o || jsonb_build_object('hc', s); end if;
    elsif k = 'w' then
      if jsonb_typeof(v) <> 'number' or (v #>> '{}')::numeric not in (1, 2, 3) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('w', (v #>> '{}')::int);
    elsif k = 'em' then
      if s is null or not (s = any(emojis)) then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('em', s);
    elsif k = 'bg' then
      if v <> '1'::jsonb then return jsonb_build_object('error', 'invalid'); end if;
      o := o || jsonb_build_object('bg', 1);
    else
      return jsonb_build_object('error', 'invalid');
    end if;
  end loop;
  update public.noel_gifts set deco = nullif(o, '{}'::jsonb) where id = g.id;
  return jsonb_build_object('ok', true);
end $$;

-- Mon identifiant, les photos de profil et les styles des personnes que je peux voir (la mienne comprise)
create or replace function public.noel_faces(p_token text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object('login', me.login,
    'faces', coalesce((select jsonb_object_agg(m.id::text, m.photo) from public.noel_members m
      where m.photo is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb),
    'styles', coalesce((select jsonb_object_agg(m.id::text, m.style) from public.noel_members m
      where m.style is not null and m.removed_at is null and public.noel_sees(me.id, m.id)), '{}'::jsonb));
end $$;

-- noel_list : comme avant, avec « deco » (le décor du cadeau, le même pour tous les rôles)
create or replace function public.noel_list(p_token text, p_member bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); who public.noel_members; v_mine boolean; res jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  select * into who from public.noel_members where id = p_member;
  if who.id is null or not public.noel_sees(me.id, who.id) then return jsonb_build_object('error', 'denied'); end if;
  v_mine := who.id = me.id;
  if v_mine then
    -- Aucune lecture de noel_claims ni de noel_shares (règle 1)
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco)
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g where g.owner_id = who.id and g.removed_at is null;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'size', g.size, 'color', g.color, 'note', concat_ws(' · ', g.variant, g.note),
             'url', g.url, 'image', g.image_url, 'price', g.price, 'store', g.store, 'top', g.top, 'deco', g.deco,
             'taken', c.gift_id is not null,
             'mine', coalesce(c.member_id = me.id, false),
             -- Les anciennes réservations sans prénom portent un jeton de 16 caractères : pas de nom à montrer
             'by', coalesce((select m.name from public.noel_members m where m.id = c.member_id),
                            case when c.claimed_by !~ '^[0-9a-f]{16}$' then c.claimed_by end),
             'shares', coalesce((select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id) order by s.created_at)
                                   from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id), '[]'::jsonb))
           order by g.top desc, g.rank nulls last, g.created_at, g.id), '[]'::jsonb)
      into res from public.noel_gifts g left join public.noel_claims c on c.gift_id = g.id
     where g.owner_id = who.id and g.removed_at is null;
  end if;
  return jsonb_build_object('member', jsonb_build_object('id', who.id, 'name', who.name), 'mine', v_mine,
                            'manage', public.noel_manages(me.id, who.id), 'gifts', res);
end $$;

revoke all on function public.noel_clean_txt(jsonb,int), public.noel_style_clean(bigint,jsonb) from public, anon, authenticated;
revoke all on function public.noel_style_save(text,bigint,jsonb), public.noel_gift_deco(text,bigint,jsonb) from public;
grant execute on function public.noel_style_save(text,bigint,jsonb), public.noel_gift_deco(text,bigint,jsonb) to anon, authenticated;

notify pgrst, 'reload schema';
