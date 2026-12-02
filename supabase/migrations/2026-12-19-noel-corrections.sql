-- Corrections (2 décembre 2026).
-- À appliquer après 2026-12-18-noel-notifications, en tant que noel_owner (psql --single-transaction), après un pg_dump -Fc. Dev d'abord.
-- 1. Profil enfant géré par deux personnes : si Papa a mis une photo (couverture ou sticker photo) sur la liste de Léo, Maman recevait
--    « invalid » à chaque changement de style de Léo (noel_style_clean exigeait que TOUTES les photos soient à celui qui enregistre).
--    Désormais, une photo déjà présente dans le style actuel de la liste est acceptée ; une NOUVELLE photo doit toujours être à soi.
--    noel_style_clean prend un 3e paramètre (p_keep, le style actuel) ; sinon copie EXACTE de 2026-12-17-noel-fiche.
-- 2. Plafond de 100 idées : les cadeaux de « Déjà reçus » ne comptent plus (noel_received non nul).
--    noel_gift_save : copie EXACTE de 2026-12-14-noel-multi sauf ce compte.
-- 3. « Je l'ai déjà reçu » pendant qu'un proche l'offrait : le cadeau disparaissait sans un mot de son « J'offre ».
--    noel_home.offering le garde jusqu'au 26 décembre suivant, avec `received` (alerte dans la page) ; noel_release permet alors
--    de le retirer de « J'offre » (le cadeau reste dans « Déjà reçus » du propriétaire : received_at ne bouge pas).
--    noel_home : copie EXACTE de 2026-12-16-noel-suggestions sauf `received` et le filtre ; noel_release : copie de 2026-12-14-noel-multi.
-- Aucune table touchée. supabase/functions/style-parity.test.mjs compare désormais la page à CETTE migration.

drop function public.noel_style_clean(bigint, jsonb);
create or replace function public.noel_style_clean(p_me bigint, p_style jsonb, p_keep jsonb default null)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  colors   text[] := array['sapin','rouge','or','bleu','violet','rose','orange','ardoise'];
  fonds    text[] := array['flocons','etoiles','coeurs','sapins','points','espace','magie','bd','pixel','ocean','neon'];
  polices  text[] := array['manuscrite','elegante','ronde','galactique','magique','bd','pixel','western'];
  formes   text[] := array['carre','polaroid','etiquette'];
  dispos   text[] := array['grille','grande'];
  seps     text[] := array['guirlande','etoiles','ligne','sabre','eclair','vagues','pixels'];
  ouvs     text[] := array['paquet','confettis','hyperespace'];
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
        if kind not in ('e', 'b', 'p', 'r', 'w', 'i') or (el ? 'k' and jsonb_typeof(el->'k') <> 'string') then return null; end if;
        allowed := array['k','x','y','z','r','fl'] || case kind when 'e' then array['e'] when 'b' then array['t'] when 'p' then array['t','q']
                                                               when 'i' then array['i'] else array['q'] end;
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

create or replace function public.noel_style_save(p_token text, p_member bigint, p_style jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); v_target bigint; v_new jsonb; v_old jsonb;
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  v_target := coalesce(p_member, me.id);
  if v_target <> me.id and not public.noel_manages(me.id, v_target) then return jsonb_build_object('error', 'denied'); end if;
  select style into v_old from public.noel_members where id = v_target and removed_at is null;
  if not found then return jsonb_build_object('error', 'denied'); end if;
  if p_style is null or p_style = '{}'::jsonb or p_style = 'null'::jsonb then
    update public.noel_members set style = null where id = v_target;
    return jsonb_build_object('ok', true);
  end if;
  v_new := public.noel_style_clean(me.id, p_style, v_old);
  if v_new is null then return jsonb_build_object('error', 'invalid'); end if;
  update public.noel_members set style = nullif(v_new, '{}'::jsonb) where id = v_target;
  return jsonb_build_object('ok', true);
end $$;

create or replace function public.noel_gift_save(p_token text, p_id bigint, p_title text, p_url text, p_size text, p_color text, p_note text,
                                                 p_image text, p_price numeric, p_store text, p_top boolean, p_owner bigint default null,
                                                 p_multi boolean default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token); prev public.noel_gifts; v_owner bigint; v_id bigint;
        t text := trim(coalesce(p_title, '')); u text := nullif(trim(coalesce(p_url, '')), ''); n text := nullif(trim(coalesce(p_note, '')), '');
        z text := nullif(trim(coalesce(p_size, '')), ''); k text := nullif(trim(coalesce(p_color, '')), '');
        i text := nullif(trim(coalesce(p_image, '')), ''); s text := nullif(left(trim(coalesce(p_store, '')), 80), '');
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  if char_length(t) not between 1 and 120 or char_length(n) > 500 or char_length(z) > 80 or char_length(k) > 80
     or (u is not null and (u !~* '^https?://' or char_length(u) > 2000))
     or (i is not null and (i !~ '^https://' or char_length(i) > 2000))
     or (p_price is not null and (p_price <= 0 or p_price >= 100000)) then
    return jsonb_build_object('error', 'invalid');
  end if;
  if p_id is null then
    v_owner := coalesce(p_owner, me.id);
    if v_owner <> me.id and not public.noel_manages(me.id, v_owner)
       and not (me.is_admin and exists (select 1 from public.noel_members where id = v_owner)) then
      return jsonb_build_object('error', 'denied');
    end if;
    if (select count(*) from public.noel_gifts g where g.owner_id = v_owner and g.removed_at is null
        and public.noel_received(g.id) is null) >= 100 then return jsonb_build_object('error', 'full'); end if;
    insert into public.noel_gifts(owner_id, title, url, size, color, note, image_url, price, store, top, multi)
    values (v_owner, t, u, z, k, n, i, p_price, s, coalesce(p_top, false), coalesce(p_multi, false)) returning id into v_id;
  else
    select * into prev from public.noel_gifts where id = p_id and (owner_id = me.id or me.is_admin or public.noel_manages(me.id, owner_id))
       and removed_at is null for update;
    if prev.id is null then return jsonb_build_object('error', 'denied'); end if;
    v_id := prev.id;
    -- Passée en « plusieurs » alors qu'elle est prise : la prise devient une offre multi (sans rien en dire)
    if coalesce(p_multi, prev.multi) and not prev.multi and public.noel_received(prev.id) is null then
      insert into public.noel_multi_claims(gift_id, member_id, claimed_at, bought, paid)
        select c.gift_id, c.member_id, c.claimed_at, c.bought, c.paid from public.noel_claims c
         where c.gift_id = prev.id and c.member_id is not null
        on conflict do nothing;
      delete from public.noel_claims where gift_id = prev.id and member_id is not null;
    end if;
    update public.noel_gifts set title = t, url = u, size = z, color = k, note = n, variant = null, image_url = i, price = p_price, store = s,
      top = coalesce(p_top, false), multi = coalesce(p_multi, prev.multi),
      -- Daté qu'il soit réservé ou non (règle 1)
      changed_at = case when (prev.title, prev.url, prev.size, prev.color, nullif(concat_ws(' · ', prev.variant, prev.note), ''))
                             is distinct from (t, u, z, k, n) then now() else prev.changed_at end
     where id = p_id;
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;

create or replace function public.noel_home(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  return jsonb_build_object(
    'me', jsonb_build_object('id', me.id, 'name', me.name, 'admin', me.is_admin, 'hasList', me.has_list, 'birth', case when me.birth_month is null then null else jsonb_build_array(me.birth_month, me.birth_day) end,
                             'count', (select count(*) from public.noel_gifts g where g.owner_id = me.id and g.removed_at is null and public.noel_received(g.id) is null)),
    'managed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
          'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
          'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                        and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                          or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
        from public.noel_member_managers x join public.noel_members m on m.id = x.child_id
       where x.manager_id = me.id and m.removed_at is null), '[]'::jsonb),
    'groups', coalesce((select jsonb_agg(jsonb_build_object('id', gr.id, 'name', gr.name,
        'members', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name, 'birth', case when m.birth_month is null then null else jsonb_build_array(m.birth_month, m.birth_day) end,
              'count', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null),
          -- encore libres (ni prises, ni d'une idée pour plusieurs « prise » avant d'être repassée en ordinaire) : même règle que `taken` de noel_list
          'free', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                     and (g.multi or (not exists (select 1 from public.noel_claims c where c.gift_id = g.id)
                                      and not exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and public.noel_multi_open(mc.claimed_at))))),
              -- ce que JE lui offre (m n'est jamais moi)
              'offered', (select count(*) from public.noel_gifts g where g.owner_id = m.id and g.removed_at is null and public.noel_received(g.id) is null
                            and (exists (select 1 from public.noel_claims c where c.gift_id = g.id and c.member_id = me.id)
                              or exists (select 1 from public.noel_shares s where s.gift_id = g.id and s.member_id = me.id)
                          or exists (select 1 from public.noel_multi_claims mc where mc.gift_id = g.id and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at))))) order by m.name)
            from public.noel_group_members x join public.noel_members m on m.id = x.member_id
           where x.group_id = gr.id and m.id <> me.id and m.has_list
             and not public.noel_manages(me.id, m.id)
             and not exists (select 1 from public.noel_member_hidden h where h.owner_id = m.id and h.viewer_id = me.id)
             and (me.sees_all or exists (select 1 from public.noel_member_sees v where v.member_id = me.id and v.owner_id = m.id))), '[]'::jsonb)) order by gr.name)
      from public.noel_groups gr join public.noel_group_members y on y.group_id = gr.id and y.member_id = me.id), '[]'::jsonb),
    'offering', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'title', g.title, 'price', g.price, 'url', g.url, 'image', g.image_url,
          'details', concat_ws(' · ', g.size, g.color, g.variant, g.note),
          'ownerId', o.id, 'ownerName', o.name, 'removed', g.removed_at is not null,
          -- « Je l'ai déjà reçu » posé par la personne pendant que je l'offrais : je suis prévenu (rien n'en revient à la personne)
          'received', g.received_at is not null,
          'changed', coalesce(g.changed_at > x.at, false),
          'bought', x.bought, 'amount', x.amount, 'paid', x.paid, 'buyer', x.buyer, 'settled', x.settled, 'multi', x.multi,
          -- Entre participants seulement (jamais dans noel_list) : qui achète, si c'est acheté, son prix payé, qui a réglé sa part
          'shares', case when x.amount is null then '[]'::jsonb else
              (select jsonb_agg(jsonb_build_object('name', m.name, 'amount', s.amount, 'mine', m.id = me.id,
                        'buyer', s.buyer, 'bought', s.bought and s.buyer, 'paid', case when s.buyer then s.paid end, 'settled', s.settled) order by s.created_at)
                 from public.noel_shares s join public.noel_members m on m.id = s.member_id where s.gift_id = g.id) end)
        order by o.name, x.at)
        from (select c.gift_id, c.claimed_at as at, c.bought, null::numeric as amount, c.paid, false as buyer, false as settled, false as multi
                from public.noel_claims c where c.member_id = me.id
              union all
              select s.gift_id, s.created_at, s.bought and s.buyer, s.amount, case when s.buyer then s.paid end, s.buyer, s.settled, false
                from public.noel_shares s where s.member_id = me.id
              union all
              -- Mes offres sur une idée pour plusieurs, encore en cours (ni remise, ni d'un Noël passé)
              select mc.gift_id, mc.claimed_at, mc.bought, null, mc.paid, false, false, true
                from public.noel_multi_claims mc where mc.member_id = me.id and public.noel_multi_open(mc.claimed_at)) x
        join public.noel_gifts g on g.id = x.gift_id
        join public.noel_members o on o.id = g.owner_id
       where g.owner_id <> me.id and (public.noel_received(g.id) is null
              or (g.received_at >= public.noel_season_start() and x.at >= public.noel_season_start()))), '[]'::jsonb));
end $$;

create or replace function public.noel_release(p_token text, p_gift bigint)
returns jsonb language plpgsql security definer set search_path = public as $$
declare me public.noel_members := public.noel_auth(p_token);
begin
  if me.id is null then return jsonb_build_object('error', 'session'); end if;
  -- Un cadeau d'un Noël passé ne se libère pas (il reviendrait sur la liste) ; un cadeau déclaré reçu cette saison, si
  if public.noel_received(p_gift) is not null
     and not exists (select 1 from public.noel_gifts g where g.id = p_gift and g.received_at >= public.noel_season_start()) then
    return jsonb_build_object('error', 'denied');
  end if;
  delete from public.noel_claims where gift_id = p_gift and member_id = me.id;
  delete from public.noel_shares where gift_id = p_gift and member_id = me.id;
  -- Offre multi : seulement si elle est de cette saison (une offre d'un Noël passé reste)
  delete from public.noel_multi_claims mc where mc.gift_id = p_gift and mc.member_id = me.id and public.noel_multi_open(mc.claimed_at);
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.noel_style_clean(bigint,jsonb,jsonb) from public, anon, authenticated;
revoke all on function public.noel_style_save(text,bigint,jsonb) from public;
grant execute on function public.noel_style_save(text,bigint,jsonb) to anon, authenticated;
revoke all on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean) from public;
grant execute on function public.noel_gift_save(text,bigint,text,text,text,text,text,text,numeric,text,boolean,bigint,boolean) to anon, authenticated;

notify pgrst, 'reload schema';
