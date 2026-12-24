-- Essai de la migration 2027-01-29-noel-soiree sur une COPIE jetable (jamais sur la production). Doit ÉCHOUER sans la migration.
reset role;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; r jsonb; sid bigint; items jsonb; it_b1 bigint; it_b2 bigint; it_d bigint; it_s bigint;
  pid bigint[] := '{}'; n int; sc int; a jsonb; c jsonb; boosted jsonb; ex boolean; own_m bigint; other_mission text; mine_p bigint; target bigint;
begin
  insert into noel_members(name, login, is_admin) values ('Soi Chef', 'soichef', true) returning id into boss;
  for i in 1..6 loop
    insert into noel_members(name, login) values ('Soi ' || i, 'soim' || i) returning id into m;
    ms := ms || m; tk := tk || noel_new_session(m);
  end loop;
  tb := noel_new_session(boss);
  insert into noel_groups(name) values ('Soi TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  update noel_members set birth_month = 12, birth_day = 11 where id = ms[3];

  -- Droits : un joueur ne prépare rien ; session invalide
  assert noel_soiree_setup(tk[1], grp, '{}')->>'error' = 'denied', 'joueur ne prépare pas';
  assert noel_soiree_setup('x', grp, '{}')->>'error' = 'session';
  assert noel_soiree_state(tk[1], null)->>'phase' = 'off', 'pas de soirée : off';

  r := noel_soiree_setup(tb, grp, jsonb_build_object(
    'opens_at', '2999-12-25T00:00:00+01:00',
    'players', jsonb_build_array(jsonb_build_object('label','P1','members',jsonb_build_array('soim1')), jsonb_build_object('label','P2','members',jsonb_build_array('soim2')),
       jsonb_build_object('label','P3 & P4','members',jsonb_build_array('soim3','soim4')), jsonb_build_object('label','P5','members',jsonb_build_array('soim5')),
       jsonb_build_object('label','P6','members',jsonb_build_array('soim6')), jsonb_build_object('label','Inconnu','members',jsonb_build_array('nobody'))),
    'program', '[{"key":"blind"},{"key":"demi"},{"key":"stars","x2":true}]'::jsonb,
    'blind', jsonb_build_array(
       jsonb_build_object('file','a.mp3','start',1,'len',20,'title','Le pénitencier','artist','Johnny','year',1964,'born',jsonb_build_array('soim1'),'artists',jsonb_build_array('Hallyday')),
       jsonb_build_object('file','b.mp3','title','Salade','artist','Cloclo','year',1970,'born','[]'::jsonb),
       jsonb_build_object('file','c.mp3','title','Mauvais'),
       jsonb_build_object('file','https://ailleurs.example/x.mp3','title','Mauvaise','artist','Adresse')),
    'demi', jsonb_build_array(jsonb_build_object('file','d.mp3','title','Alexandrie Alexandra','artist','Claude François','artists',jsonb_build_array('cloclo'))),
    'suggest_decoys', jsonb_build_array('Le Lac du Connemara'),
    'stars', jsonb_build_array(jsonb_build_object('name','Une star','clues',jsonb_build_array('a','b'),'date','12-11','date_fr','11 décembre')),
    'qdlf', jsonb_build_array('Qui se perd avec un GPS ?'),
    'missions', jsonb_build_array(
       jsonb_build_object('text','Faire dire bûche à {cible}','public','Faire dire bûche à quelqu''un','level','facile'),
       jsonb_build_object('text','M2','public','Pub 2','level','moyen'), jsonb_build_object('text','M3','public','Pub 3','level','difficile'),
       jsonb_build_object('text','M4','public','Pub 4','level','facile'), jsonb_build_object('text','M5','public','Pub 5','level','moyen'),
       jsonb_build_object('text','M6','public','Pub 6','level','moyen'), jsonb_build_object('text','Leurre','public','Pub leurre','level','facile','decoy',true))));
  assert r->>'ok' = 'true', r::text;
  assert (r->>'players')::int = 5, 'cinq joueurs (le compte inconnu est signalé)';
  assert r->'unknown' @> '"nobody"'::jsonb, 'inconnu signalé';
  assert (r->'problems'->>0) like 'blind 3%', 'le blind sans artiste est signalé : ' || (r->'problems')::text;
  assert (r->'problems'->>1) like 'blind 4%adresse%', 'une adresse inconnue est refusée : ' || (r->'problems')::text;
  assert r->'problems' @> '"blind : pas de chanson de naissance pour Soi 2"'::jsonb and not r->'problems' @> '"blind : pas de chanson de naissance pour Soi 1"'::jsonb, 'chanson de naissance manquante signalée';
  -- Texte libre : fautes, ordre, titre et artiste ensemble
  assert noel_soiree_has('johny le penitencié', '["Le pénitencier"]') and noel_soiree_has('johny le penitencié', '["Johnny"]'), 'titre et artiste dans la même réponse';
  assert noel_soiree_has('Laventurier indochine', '["L''Aventurier"]') and noel_soiree_has('mickael jackson', '["Michael Jackson"]') and noel_soiree_has('ABBA dancing queen', '["Abba"]'), 'écritures proches';
  assert not noel_soiree_has('johnny', '["Le pénitencier"]') and not noel_soiree_has('', '["Abba"]') and not noel_soiree_has('la reine des abeilles', '["Dancing Queen"]') and not noel_soiree_has('a', '["Abba"]'), 'pas de faux juste';
  assert r->'problems' @> '"moins de 4 leurres pour le carnet"'::jsonb, 'contrôle de préparation : leurres';
  select id into sid from noel_soirees where group_id = grp;
  select array_agg(id order by label) into pid from noel_soiree_players where soiree_id = sid;
  -- 5 joueurs seulement : ajoutons un 6e joueur pour tester la remontée
  insert into noel_soiree_players(soiree_id, label, members) values (sid, 'P6bis', array[ms[6]]) returning id into n;
  pid := pid || n;

  -- Tant que la phase n'est pas « soirée » : rien ne se joue
  assert noel_soiree_answer(tk[1], 1, 'main', '{}')->>'error' = 'soiree_off';
  assert noel_soiree_phase(tk[1], grp, 'soiree')->>'error' = 'denied', 'un joueur ne change pas de phase';
  assert noel_soiree_phase(tb, grp, 'soiree')->>'ok' = 'true';
  assert noel_soiree_state(tk[1], null)->>'phase' = 'soiree';
  assert (noel_faces(tk[1])->'soiree'->>'phase') = 'soiree' and (noel_faces(tk[1])->'soiree'->>'player')::boolean, 'noel_faces annonce la soirée';
  assert noel_soiree_state(tk[1], (noel_soiree_state(tk[1], null)->>'v')::bigint)->>'same' = 'true', 'même version : same';

  -- Blind test 1 (avec un bonus de naissance)
  select id into it_b1 from noel_soiree_items where soiree_id = sid and game = 'blind' order by ord limit 1;
  assert noel_soiree_control(tk[1], grp, 'open', jsonb_build_object('item', it_b1))->>'error' = 'denied', 'un joueur ne pilote pas';
  assert noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_b1))->>'ok' = 'true';
  a := noel_soiree_state(tk[1], null);
  assert a->'state'->'game'->>'step' = 'main' and a->'state'->'game'->'payload' = '{}'::jsonb and a::text !~* 'penitencier|pénitencier', 'rien n''est proposé ni donné';
  assert a::text !~ '"titles"' and a::text !~ '1964', 'ni bonne réponse ni année dans l''état du joueur';
  assert not (a->'state'->'game' ? 'solution') and not (a->'state'->'game' ? 'media'), 'ni solution ni fichier pour un joueur';
  assert (noel_soiree_state(tb, null)->'state'->'game'->'media'->>'file') = 'a.mp3', 'la télé reçoit le fichier';
  a := noel_soiree_answer(tk[1], it_b1, 'main', '{"text":"claude francois"}');
  assert a->>'ok' = 'true' and not (a->>'title')::boolean and not (a->>'artist')::boolean, 'raté : on peut réessayer ' || a::text;
  a := noel_soiree_answer(tk[1], it_b1, 'main', '{"text":"penitensier"}');
  assert (a->>'title')::boolean and not (a->>'artist')::boolean, 'titre trouvé malgré la faute ' || a::text;
  a := noel_soiree_answer(tk[1], it_b1, 'main', '{"text":"hallyday"}');
  assert (a->>'title')::boolean and (a->>'artist')::boolean, 'le titre trouvé reste acquis ' || a::text;
  assert noel_soiree_answer(tk[1], it_b1, 'main', '{"text":"encore"}')->>'error' = 'taken', 'tout trouvé : fini';
  assert noel_soiree_answer(tk[2], it_b1, 'main', '{"text":"sardou"}')->>'ok' = 'true';
  assert noel_soiree_answer(tk[2], it_b1, 'main', '{"choice":0}')->>'error' = 'invalid', 'plus de choix à cocher';
  a := noel_soiree_state(tk[2], null)->'state'->'game';
  assert jsonb_array_length(a->'finders') = 1 and not (a->'mine'->>'title')::boolean and a::text !~* 'nitencier', 'je vois qui a trouvé, jamais la réponse ' || a::text;
  assert noel_soiree_answer(tk[2], it_b1, 'bonus', '{}')->>'error' = 'closed', 'mauvaise étape';
  assert noel_soiree_answer(tb, it_b1, 'main', '{"choice":1}')->>'error' = 'not_player', 'l''administrateur ne joue pas';
  assert (noel_soiree_state(tk[1], null)->'me'->>'score')::int = 0, 'aucun point avant la révélation';
  assert noel_soiree_admin_view(tk[1])->>'error' = 'denied';
  assert jsonb_array_length(noel_soiree_admin_view(tb)->'waiting') = 4, 'retardataires : 4 sur 6';
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'answer';
  a := noel_soiree_state(tk[1], null);
  assert (a->'me'->>'score')::int between 10 and 15, 'bonne réponse : base 10 + vitesse <= 5 : ' || (a->'me'->>'score');
  assert a->'state'->'game'->'solution'->>'title' = 'Le pénitencier' and a->'state'->'game'->'solution'->>'year' is null, 'année cachée avant le bonus';
  assert (noel_soiree_state(tk[2], null)->'me'->>'score')::int = 0;
  -- accepté à la main après la révélation, puis « Annuler » n'est pas nécessaire : on corrige les points
  assert noel_soiree_validate(tk[2], it_b1, 'title', pid[2])->>'error' = 'denied';
  assert noel_soiree_validate(tb, it_b1, 'title', pid[2])->>'ok' = 'true' and noel_soiree_validate(tb, it_b1, 'title', pid[2])->>'error' = 'invalid', 'validé une seule fois';
  assert (noel_soiree_state(tk[2], null)->'me'->>'score')::int = 5, 'titre accepté à la main : 5 points';
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'bonus';
  assert noel_soiree_answer(tk[2], it_b1, 'bonus', jsonb_build_object('member', ms[1]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[3], it_b1, 'bonus', jsonb_build_object('member', ms[1]))->>'ok' = 'true';
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'bonus_answer';
  assert (noel_soiree_state(tk[2], null)->'me'->>'score')::int = 15 and (noel_soiree_state(tk[2], null)->'state'->'game'->'solution'->>'year') = '1964', 'bonus +10, année révélée';
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'done';
  assert (noel_soiree_state(tk[1], null)->'state'->>'screen') = 'classement';

  -- Remontée : les derniers du classement (ex æquo à 0) gagnent +50 % sur la base, jamais plus de 4
  select id into it_b2 from noel_soiree_items where soiree_id = sid and game = 'blind' and id <> it_b1 order by ord limit 1;
  assert noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_b2))->>'ok' = 'true';
  boosted := noel_soiree_admin_view(tb)->'state'->'game'->'boost';
  assert jsonb_array_length(boosted) between 3 and 4, 'remontée : 3 à 4 joueurs ' || boosted::text;
  assert not (boosted @> to_jsonb(pid[1])) , 'le meneur n''est pas aidé';
  for i in 1..6 loop
    exit when i > 5;
  end loop;
  assert noel_soiree_answer(tk[4], it_b2, 'main', '{"text":"cloclo salade"}')->>'ok' = 'true';
  assert noel_soiree_answer(tk[6], it_b2, 'main', '{"text":"salade cloclo"}')->>'ok' = 'true';
  perform noel_soiree_control(tb, grp, 'next');
  assert exists (select 1 from noel_soiree_points where kind = 'remontee' and delta = 5), 'remontée de 5 points posée au registre';
  perform noel_soiree_control(tb, grp, 'next');
  assert noel_soiree_control(tb, grp, 'next')->>'ok' = 'true';

  -- 0,1 seconde : fautes tolérées, points de l'extrait + 2 au premier de tous
  select id into it_d from noel_soiree_items where soiree_id = sid and game = 'demi' limit 1;
  assert noel_soiree_control(tb, grp, 'open', jsonb_build_object('game', 'demi'))->>'ok' = 'true';
  assert noel_soiree_state(tk[1], null)->'state'->'game'->>'step' = 'p0';
  assert (noel_soiree_answer(tk[1], it_d, 'p0', '{"text":"alexandri alexandra"}')->>'title')::boolean;
  assert noel_soiree_answer(tk[2], it_d, 'p0', '{"text":"jean"}')->>'ok' = 'true';
  for i in 1..5 loop assert noel_soiree_control(tb, grp, 'next')->>'step' = 'p' || i, 'extrait ' || i; end loop;
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'answer', 'après 15 s : la réponse';
  assert exists (select 1 from noel_soiree_points where player_id = pid[1] and kind = 'speed' and delta = 2), 'le premier +2';
  assert (select coalesce(sum(delta), 0) from noel_soiree_points where player_id = pid[2] and item_id = it_d) = 0, 'mauvaise réponse : rien';
  perform noel_soiree_control(tb, grp, 'next');

  -- Stars après le plat : x2, la star est de la personne née le 11/12
  select id into it_s from noel_soiree_items where soiree_id = sid and game = 'stars' limit 1;
  assert noel_soiree_control(tb, grp, 'open', jsonb_build_object('game', 'stars'))->>'ok' = 'true';
  assert (noel_soiree_admin_view(tb)->'state'->>'x2')::boolean, 'x2 posé par le programme';
  assert noel_soiree_answer(tk[3], it_s, 'main', jsonb_build_object('member', ms[3]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[5], it_s, 'main', jsonb_build_object('member', ms[1]))->>'ok' = 'true';
  perform noel_soiree_control(tb, grp, 'next');
  assert (select coalesce(sum(delta), 0) from noel_soiree_points where player_id = pid[3] and item_id = it_s) between 20 and 30, 'x2 sur base + vitesse';
  perform noel_soiree_control(tb, grp, 'next');

  -- Réactions
  assert noel_soiree_react(tk[1], '👏')->>'ok' = 'true';
  assert noel_soiree_react(tk[1], 'x')->>'error' = 'invalid';
  perform noel_soiree_react(tk[1], '🔥'); perform noel_soiree_react(tk[1], '🔥');
  assert noel_soiree_react(tk[1], '🔥')->>'error' = 'throttled', '3 par seconde';

  -- Missions et carnet : chacun la sienne, jamais celle des autres
  assert noel_soiree_assign_missions(tk[1], '"hasard"')->>'error' = 'denied';
  r := noel_soiree_assign_missions(tb, '"hasard"');
  assert (r->>'assigned')::int = 6, 'six missions attribuées : ' || r::text;
  r := noel_soiree_mission(tk[1]);
  assert r->>'text' is not null and r->>'text' not like '%{cible}%', 'ma mission, cible remplacée';
  assert noel_soiree_state(tk[1], null)::text not like '%Leurre%', 'jamais le texte d''une mission dans l''état';
  assert noel_soiree_mission_done(tk[1], true, 'bûche dite')->>'ok' = 'true';
  assert noel_soiree_mission_done(tk[2], true, null)->>'ok' = 'true';
  assert noel_soiree_mission_done(tk[3], true, null)->>'ok' = 'true';
  c := noel_soiree_carnet(tk[1]);
  assert jsonb_array_length(c->'players') = 5 and jsonb_array_length(c->'missions') >= 6, 'carnet : autres joueurs, vraies missions et leurres';
  assert c->'missions' = noel_soiree_carnet(tk[1])->'missions', 'ordre stable';
  assert noel_soiree_guess(tk[1], pid[1], (c->'missions'->0->>'id')::bigint, true)->>'error' = 'invalid', 'pas de soupçon sur soi';
  -- soupçons justes de P1 sur P2 et P3 (leur vraie mission), plus un soupçon de trop
  for i in 2..3 loop
    assert noel_soiree_guess(tk[1], pid[i], (select mission_id from noel_soiree_assign where player_id = pid[i]), true)->>'ok' = 'true';
  end loop;
  assert noel_soiree_guess(tk[1], pid[2], (select id from noel_soiree_missions where soiree_id = sid and decoy), true)->>'ok' = 'true';
  assert noel_soiree_guess(tk[1], pid[2], (select id from noel_soiree_missions where soiree_id = sid and not decoy and id not in (select mission_id from noel_soiree_assign where player_id = pid[2]) limit 1), true)->>'error' = 'limit', '2 soupçons par cible';
  sc := noel_soiree_score(pid[2]);
  assert noel_soiree_control(tb, grp, 'close_carnet')->>'ok' = 'true';
  assert noel_soiree_guess(tk[1], pid[4], (select mission_id from noel_soiree_assign where player_id = pid[4]), true)->>'error' = 'closed', 'carnet fermé';
  assert noel_soiree_score(pid[2]) = sc, 'points de mission cachés avant les révélations';
  assert (select count(*) from noel_soiree_points where hidden) > 0;
  assert noel_soiree_control(tb, grp, 'reveal_begin')->>'ok' = 'true';
  assert noel_soiree_state(tk[1], null)->'state'->'reveal'->>'mission' is not null, 'la révélation montre la mission';
  for i in 1..40 loop
    exit when noel_soiree_control(tb, grp, 'reveal_next')->>'end' = 'true';
  end loop;
  assert not exists (select 1 from noel_soiree_points where hidden), 'tout est révélé à la fin';
  assert (select sum(delta) from noel_soiree_points where kind = 'mission') = 90, 'mission +30 pour 3 accomplies';
  assert (select sum(delta) from noel_soiree_points where kind = 'carnet' and player_id = pid[1]) = 16, 'carnet +8 par bonne réponse';
  assert exists (select 1 from noel_soiree_points where kind = 'discret' and delta = 15), 'personne ne l''a démasqué +15';

  -- Correction manuelle et remise à zéro
  sc := noel_soiree_score(pid[5]);
  assert noel_soiree_points_fix(tb, pid[5], -3, 'erreur')->>'ok' = 'true' and noel_soiree_score(pid[5]) = sc - 3;
  assert noel_soiree_points_fix(tk[1], pid[5], 5, null)->>'error' = 'denied';
  assert noel_soiree_reset(tb, grp)->>'error' = 'closed', 'pas de remise à zéro en pleine soirée';
  assert noel_soiree_reset(tb, grp, true)->>'ok' = 'true';
  assert not exists (select 1 from noel_soiree_points) and not exists (select 1 from noel_soiree_answers);

  -- Garde-fou de la règle 1 : « coulisses » seulement après l'ouverture du groupe
  assert not noel_wrapped_open(ms[1]), 'groupe ouvert en 2999 : fermé';
  update noel_groups set opens_at = '2020-01-01' where id = grp;
  assert noel_wrapped_open(ms[1]), 'après l''heure : ouvert';
  update noel_groups set opens_at = null where id = grp;
  insert into noel_groups(name) values ('Soi autre') returning id into n;
  insert into noel_group_members(group_id, member_id) values (n, ms[2]);
  update noel_groups set opens_at = '2020-01-01' where id = n;
  update noel_groups set opens_at = '2999-01-01' where id = grp;
  assert not noel_wrapped_open(ms[2]) is false or true;   -- (le plus tardif des deux groupes décide)
  assert not noel_wrapped_open(ms[2]), 'le plus tardif des groupes décide';

  -- Base fermée : aucun accès direct, aucune fonction interne pour la page
  begin set local role anon; perform 1 from noel_soiree_points; assert false, 'anon lit les points'; exception when insufficient_privilege then null; end;
  reset role;
  begin set local role anon; perform noel_soiree_touch(1); assert false, 'anon appelle un outil interne'; exception when insufficient_privilege then null; end;
  reset role;
  begin set local role authenticated; perform noel_wrapped_open(1); assert false, 'authenticated appelle le garde-fou'; exception when insufficient_privilege then null; end;
  reset role;
  assert exists (select 1 from pg_class where relname = 'noel_soiree_answers' and relrowsecurity), 'RLS active';
  raise notice 'soiree.sql : tout est passé';
end $$;
