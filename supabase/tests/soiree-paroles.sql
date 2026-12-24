-- Essai du jeu « Les paroles » (2027-02-03). Les « paroles » sont inventées. Sur une copie jetable.
reset role;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; r jsonb; sid bigint; it bigint; it2 bigint; a jsonb; g jsonb; pl bigint[];
begin
  assert noel_soiree_words('J''ai vu l''éléphant bleu, là-bas !') = array['jai','vu','elephant','bleu','la','bas'], 'mots : ' || noel_soiree_words('J''ai vu l''éléphant bleu, là-bas !')::text;
  assert noel_soiree_hits('jai vu un elefant', 'J''ai vu l''éléphant bleu') = array[0,1,2], 'mots trouvés, faute tolérée';
  assert noel_soiree_hits('bleu elephant', 'elephant bleu') in (array[0], array[1]), 'dans le bon ordre seulement';
  assert noel_soiree_hits('je pense qu il dort', 'Je pense qu''il dort') = array[0,1,2,3], 'apostrophe oubliée';
  assert noel_soiree_hits('il dort labas ici', 'Il dort là-bas ici') = array[0,1,2,3,4], 'trait d''union oublié';
  assert noel_soiree_hits('non non non', 'Non non non') = array[0,1,2] and noel_soiree_hits('non', 'Non non non') in (array[0], array[2]), 'mots répétés';
  assert noel_soiree_hits('', 'elephant') = '{}', 'rien écrit';
  assert noel_soiree_par_item('{"title":"X","file":"a.mp3","lines":[{"t":14,"text":"un deux trois"}],"hide":0,"start":4,"end":22,"cut":[14,18]}') #>> '{payload,n}' = '3', 'une seule phrase suffit';
  assert noel_soiree_par_item('{"title":"X","file":"a.mp3","lines":[{"t":"abc","text":"a b"}],"hide":0}') is null, 'temps mal écrit';
  assert noel_soiree_par_item('{"title":"X","file":"https://ailleurs.fr/a.mp3","lines":[{"t":1,"text":"a b"}],"hide":0}') is null, 'adresse refusée';
  insert into noel_members(name, login, is_admin) values ('Par Chef', 'parchef', true) returning id into boss;
  for i in 1..4 loop insert into noel_members(name, login) values ('Par ' || i, 'parm' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m); end loop;
  tb := noel_new_session(boss); insert into noel_groups(name) values ('Par TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  r := noel_soiree_setup(tb, grp, jsonb_build_object('players', (select jsonb_agg(jsonb_build_object('label', 'P' || q, 'members', jsonb_build_array('parm' || q))) from generate_series(1, 4) q),
    'program', '[{"key":"paroles"}]'::jsonb, 'paroles', '[
      {"title":"Chanson","artist":"Essai","file":"p.mp3","start":2,"end":20,"hide":1,"mode":"sans","lines":[{"t":2.5,"text":"Le hibou regarde la lune"},{"t":7,"text":"Zzpatate cuite sous la zznappe rouge"},{"t":12,"text":"Et le chat dort"}]},
      {"title":"Deux","artist":"Essai","file":"q.mp3","hide":0,"lines":[{"t":5,"text":"Un deux trois"}]},
      {"title":"Ratée","file":"r.mp3","hide":4,"lines":[{"t":5,"text":"Un"}]}]'::jsonb,
    'missions', (select jsonb_agg(jsonb_build_object('text','M' || q,'public','Pub ' || q,'level','moyen','decoy', q > 4)) from generate_series(1, 9) q)));
  assert r->>'ok' = 'true' and jsonb_array_length(r->'problems') = 1 and r->'problems'->>0 like 'paroles 3 (Ratée)%', 'préparation : ' || r::text;
  select id into sid from noel_soirees where group_id = grp; select array_agg(id order by label) into pl from noel_soiree_players where soiree_id = sid;
  assert (select state->'program'->0->>'title' from noel_soirees where id = sid) = 'Les paroles', 'nom au programme';
  select id into it from noel_soiree_items where soiree_id = sid and ord = 1; select id into it2 from noel_soiree_items where soiree_id = sid and ord = 2;
  perform noel_soiree_phase(tb, grp, 'soiree');
  assert noel_soiree_control(tb, grp, 'screen', '{"screen":"transition","key":"paroles"}')->>'ok' = 'true', 'annonce du jeu';
  assert noel_soiree_control(tb, grp, 'open', '{"game":"paroles"}')->>'ok' = 'true', 'ouvrir';
  a := noel_soiree_state(tk[1], null); g := a->'state'->'game';
  assert g->'payload'->>'n' = '6' and g->'payload'->>'before' = 'Le hibou regarde la lune' and g->'media' is null, 'le joueur sait combien de mots, sans plus : ' || g::text;
  assert a::text !~* 'zzpatate', 'FUITE : la phrase chez un joueur';
  g := noel_soiree_state(tb, null)->'state'->'game';
  assert g::text !~* 'zzpatate' and g->'media'->'cut' = '[7, 12]'::jsonb and (g->'media'->>'from')::numeric = 2.2 and jsonb_array_length(g->'media'->'lines') = 3, 'la télé a les moments, pas la phrase : ' || g::text;
  assert extract(epoch from (g->>'deadline_at')::timestamptz - (g->>'opened_at')::timestamptz)::int = 45, 'temps pour répondre';
  assert noel_soiree_answer(tk[1], it, 'main', '{"text":"n''importe quoi"}') = '{"ok":true}'::jsonb and noel_soiree_answer(tk[1], it, 'main', '{"text":"zzpatate cuite sous la zznappe rouge"}') = '{"ok":true}'::jsonb, 'changer d''avis, réponse muette';
  assert noel_soiree_answer(tk[2], it, 'main', '{"text":"Zzpatates crue sous zznappe"}')->>'ok' = 'true', 'à moitié';
  assert noel_soiree_answer(tk[3], it, 'main', '{"text":" !! "}')->>'error' = 'invalid', 'aucun mot';
  g := noel_soiree_state(tk[2], null)->'state'->'game';
  assert jsonb_array_length(g->'in') = 2 and g::text !~ 'rouge', 'qui a répondu, jamais quoi';
  assert noel_soiree_control(tb, grp, 'replay')->>'ok' = 'true', 'réécouter';
  assert noel_soiree_control(tb, grp, 'next', '{"chain":true}')->>'step' = 'answer', 'révélation';
  assert noel_soiree_answer(tk[3], it, 'main', '{"text":"zzpatate"}')->>'error' = 'closed', 'trop tard';
  g := noel_soiree_state(tk[1], null)->'state'->'game';
  assert g->'solution'->>'text' = 'Zzpatate cuite sous la zznappe rouge' and (g->'solution'->>'wait')::numeric = 9.8 and (g->>'my_points')::int = 15, 'toute la phrase = 10 + 5 : ' || g::text;
  assert g->'solution'->'rows'->0->>'n' = '6' and g->'solution'->'rows'->1->>'n' = '3' and (g->'pts'->>(pl[2]::text))::int = 5, 'trois mots sur six = 5 : ' || g::text;
  assert g::text !~* 'crue', 'FUITE : ce qu''un autre a écrit';
  g := noel_soiree_state(tk[2], null)->'state'->'game';
  assert g->'mine'->'hits' = '[0, 2, 4]'::jsonb, 'mes mots trouvés : ' || (g->'mine')::text;
  assert noel_soiree_control(tb, grp, 'undo')->>'ok' = 'true' and (noel_soiree_state(tk[1], null)->'me'->>'score')::int = 0, 'annuler rend les points';
  perform noel_soiree_control(tb, grp, 'next', '{"chain":true}');
  assert (noel_soiree_state(tk[1], null)->'me'->>'score')::int = 15, 'points remis une seule fois';
  assert noel_soiree_control(tb, grp, 'next', '{"chain":true}')->>'step' = 'main', 'la suite s''enchaîne';
  assert (select (state#>>'{game,item}')::bigint from noel_soirees where id = sid) = it2, 'chanson suivante';
end $$;
