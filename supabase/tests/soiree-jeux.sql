-- Essai des lots D et E de la soirée (blind test à deux personnes nées la même année, demi-seconde complète, titres du podium, carnet automatique).
-- À passer APRÈS la migration 2027-01-29-noel-soiree sur une copie jetable. Échoue sans elle.
reset role;
do $$
declare boss bigint; ms bigint[] := '{}'; m bigint; i int; grp bigint; tb text; tk text[] := '{}'; r jsonb; sid bigint; pid bigint[] := '{}'; it_b bigint; it_d bigint; a jsonb; titles jsonb; n int; mk jsonb;
begin
  insert into noel_members(name, login, is_admin) values ('Jeu Chef', 'jeuchef', true) returning id into boss;
  for i in 1..6 loop
    insert into noel_members(name, login) values ('Jeu ' || i, 'jeum' || i) returning id into m; ms := ms || m; tk := tk || noel_new_session(m);
  end loop;
  tb := noel_new_session(boss);
  insert into noel_groups(name) values ('Jeu TUC') returning id into grp;
  insert into noel_group_members(group_id, member_id) select grp, x from unnest(ms) x;
  r := noel_soiree_setup(tb, grp, jsonb_build_object(
    'players', jsonb_build_array(jsonb_build_object('label','A','members',jsonb_build_array('jeum1')), jsonb_build_object('label','B','members',jsonb_build_array('jeum2')),
      jsonb_build_object('label','C','members',jsonb_build_array('jeum3')), jsonb_build_object('label','D','members',jsonb_build_array('jeum4')),
      jsonb_build_object('label','E','members',jsonb_build_array('jeum5')), jsonb_build_object('label','F','members',jsonb_build_array('jeum6'))),
    'program', '[{"key":"blind"},{"key":"demi"}]'::jsonb,
    'blind', jsonb_build_array(jsonb_build_object('file','a.mp3','title','Le pénitencier','artist','Johnny','year',1964,'born',jsonb_build_array('jeum1','jeum2')),
      jsonb_build_object('file','b.mp3','title','Autre','artist','Quelqu''un','year',2001,'born',jsonb_build_array('jeum3','jeum4','jeum5','jeum6'))),
    'demi', jsonb_build_array(jsonb_build_object('file','d.mp3','title','Alexandrie Alexandra','artist','Claude François','artists',jsonb_build_array('cloclo'))),
    'missions', (select jsonb_agg(jsonb_build_object('text','M' || g,'public','Pub ' || g,'level','moyen','decoy', g > 6)) from generate_series(1, 11) g)));
  assert r->>'ok' = 'true' and jsonb_array_length(r->'problems') = 0, 'préparation propre : ' || r::text;
  select id into sid from noel_soirees where group_id = grp;
  select array_agg(id order by label) into pid from noel_soiree_players where soiree_id = sid;
  perform noel_soiree_phase(tb, grp, 'soiree');
  select id into it_b from noel_soiree_items where soiree_id = sid and game = 'blind' order by ord limit 1;
  select id into it_d from noel_soiree_items where soiree_id = sid and game = 'demi';

  -- Deux personnes nées la même année : une seule bonne réponse suffit, ni l'année ni les noms avant la fin
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_b));
  perform noel_soiree_answer(tk[3], it_b, 'main', '{"text":"johnny le penitencier"}');
  perform noel_soiree_control(tb, grp, 'next');
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'bonus';
  assert noel_soiree_state(tk[3], null)::text !~ '1964', 'année cachée pendant le bonus';
  assert noel_soiree_answer(tk[4], it_b, 'bonus', jsonb_build_object('member', ms[1]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[5], it_b, 'bonus', jsonb_build_object('member', ms[2]))->>'ok' = 'true';
  assert noel_soiree_answer(tk[6], it_b, 'bonus', jsonb_build_object('member', ms[6]))->>'ok' = 'true';
  perform noel_soiree_control(tb, grp, 'next');
  a := noel_soiree_state(tk[4], null);
  assert (a->'state'->'game'->'solution'->'born') @> to_jsonb(ms[1]) and (a->'state'->'game'->'solution'->'born') @> to_jsonb(ms[2]) and a->'state'->'game'->'solution'->>'year' = '1964', 'ils sont deux';
  assert (a->'me'->>'score')::int = 10 and (noel_soiree_state(tk[5], null)->'me'->>'score')::int = 10 and (noel_soiree_state(tk[6], null)->'me'->>'score')::int = 0, 'bonus 10 pour chaque bonne réponse';
  assert (a->'state'->'game'->>'my_points')::int = 10, 'mes points de l''élément après la révélation';
  -- « Suivant » de la télécommande enchaîne sur le morceau d'après, sans repasser par le classement
  assert noel_soiree_control(tb, grp, 'next', '{"chain":true}')->>'step' = 'main', 'le morceau suivant s''enchaîne';
  a := noel_soiree_state(tk[4], null)->'state';
  assert a->>'screen' = 'game' and (a->'game'->>'item')::bigint <> it_b and a->'game'->>'step' = 'main' and a->'game'->'finders' = '[]'::jsonb, 'nouveau morceau, personne n''a trouvé';
  -- Chercher et toucher : le catalogue s'ouvre aussi au blind test ; un morceau touché dans la liste est comparé exactement, un texte tapé tolère les fautes
  assert noel_soiree_catalogue(tk[4])->>'ok' = 'true', 'catalogue ouvert au blind test';
  update noel_soirees set catalogue = catalogue || '["Autra — Personne"]'::jsonb where id = sid;
  assert (noel_soiree_answer(tk[4], (a->'game'->>'item')::bigint, 'main', '{"text":"Autra — Personne"}')->>'title')::boolean is false, 'un titre voisin touché dans la liste ne compte pas';
  assert (noel_soiree_answer(tk[4], (a->'game'->>'item')::bigint, 'main', '{"text":"autra"}')->>'title')::boolean, 'le même texte tapé à la main : faute tolérée';
  -- Titre et artiste touchés à part (2027-02-02) : exacts, chacun pour soi
  delete from noel_soiree_answers where item_id = (a->'game'->>'item')::bigint;
  r := noel_soiree_answer(tk[4], (a->'game'->>'item')::bigint, 'main', '{"text":"Autra","pick":"title"}');
  assert not (r->>'title')::boolean and not (r->>'artist')::boolean, 'titre voisin touché : ne compte pas';
  r := noel_soiree_answer(tk[4], (a->'game'->>'item')::bigint, 'main', '{"text":"Quelqu''un","pick":"title"}');
  assert not (r->>'title')::boolean and not (r->>'artist')::boolean, 'un artiste envoyé comme titre ne compte pas';
  r := noel_soiree_answer(tk[4], (a->'game'->>'item')::bigint, 'main', '{"text":"Autre","pick":"title"}');
  assert (r->>'title')::boolean and not (r->>'artist')::boolean, 'le titre touché : le titre seulement';
  r := noel_soiree_answer(tk[4], (a->'game'->>'item')::bigint, 'main', '{"text":"Quelqu''un","pick":"artist"}');
  assert (r->>'title')::boolean and (r->>'artist')::boolean, 'puis l''artiste touché : les deux';
  r := noel_soiree_answer(tk[5], (a->'game'->>'item')::bigint, 'main', '{"text":"Autre — Quelqu''un"}');
  assert (r->>'title')::boolean and (r->>'artist')::boolean, 'le bon morceau touché : titre et artiste d''un coup';
  delete from noel_soiree_answers where item_id = (a->'game'->>'item')::bigint;
  perform noel_soiree_control(tb, grp, 'next'); perform noel_soiree_control(tb, grp, 'next'); perform noel_soiree_control(tb, grp, 'next');
  assert noel_soiree_control(tb, grp, 'next', '{"chain":true}')->>'step' = 'done', 'plus de morceau : le classement';

  -- 0,1 seconde : une tentative par extrait, « je passe », artiste seul = la moitié, chacun marque selon son extrait, révélation quand tous ont trouvé
  assert noel_soiree_catalogue(tk[1])->>'error' = 'closed', 'catalogue : seulement pendant les jeux de musique';
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_d));
  a := noel_soiree_catalogue(tk[1]);
  assert a->'list' @> '["Alexandrie Alexandra — Claude François"]'::jsonb and jsonb_array_length(a->'list') > 1, 'catalogue : les morceaux des deux jeux';
  update noel_soirees set state = jsonb_set(state, '{game,boost}', to_jsonb(array[pid[3]])) where id = sid;   -- C en remontée : +50 %
  update noel_soiree_players set last_seen = now();
  assert noel_soiree_state(tk[1], null)::text not like '%Alexandrie%', 'rien de la chanson dans l''état';
  assert (noel_soiree_state(tb, null)->'state'->'game'->>'left')::int = 6, 'six réponses attendues';
  a := noel_soiree_answer(tk[1], it_d, 'p0', '{"text":"cloclo"}');
  assert (a->>'artist')::boolean and not (a->>'title')::boolean, 'artiste seul : ' || a::text;
  assert noel_soiree_answer(tk[1], it_d, 'p0', '{"text":"alexandrie alexandra"}')->>'error' = 'taken', 'une seule tentative par extrait';
  assert (noel_soiree_answer(tk[2], it_d, 'p0', '{"text":"alexandri alexandra"}')->>'title')::boolean, 'faute tolérée';
  assert noel_soiree_answer(tk[3], it_d, 'p0', '{"pass":true}')->>'ok' = 'true';
  assert noel_soiree_answer(tk[4], it_d, 'p0', '{"text":"jean"}')->>'ok' = 'true';
  assert noel_soiree_answer(tk[5], it_d, 'p0', '{"text":"  "}')->>'error' = 'invalid';
  a := noel_soiree_state(tk[5], null)->'state'->'game';
  assert a->'grid' = jsonb_build_object(pid[1], '{"p0":"a"}'::jsonb, pid[2], '{"p0":"t"}'::jsonb, pid[3], '{"p0":"p"}'::jsonb, pid[4], '{"p0":"x"}'::jsonb), 'grille : ' || (a->'grid')::text;
  assert (a->>'left')::int = 2 and a::text not like '%jean%' and a->'mine' = '{}'::jsonb and a->'solution' is null, 'jamais ce que les autres ont tapé';
  assert (select coalesce(sum(delta),0) from noel_soiree_points where item_id = it_d) = 0, 'points écrits à la révélation seulement';
  assert noel_soiree_control(tb, grp, 'next', jsonb_build_object('step', 'p0', 'item', it_d))->>'step' = 'p1', 'extrait suivant';
  assert noel_soiree_control(tb, grp, 'next', jsonb_build_object('step', 'p0', 'item', it_d))->>'error' = 'closed', 'jamais deux fois';
  assert noel_soiree_answer(tk[2], it_d, 'p1', '{"text":"autre"}')->>'error' = 'taken', 'déjà trouvé : terminé pour cette chanson';
  assert (noel_soiree_answer(tk[1], it_d, 'p1', '{"text":"alexandrie alexandra claude francois"}')->>'title')::boolean;
  assert not (noel_soiree_admin_view(tb)->'waiting')::text like '%"B"%', 'on n''attend plus ceux qui ont trouvé';
  assert noel_soiree_control(tb, grp, 'close_game')->>'ok' = 'true' and noel_soiree_answer(tk[3], it_d, 'p1', '{"text":"x"}')->>'error' = 'closed', 'pause';
  assert noel_soiree_state(tk[3], null)->'state'->'game'->'solution' is null, 'pause : rien de révélé';
  perform noel_soiree_control(tb, grp, 'replay');
  assert noel_soiree_answer(tk[3], it_d, 'p1', '{"text":"alexandrie alexandra"}')->>'ok' = 'true', 'réécouter : le temps repart';
  assert noel_soiree_control(tb, grp, 'reveal_song')->>'step' = 'answer', 'révéler tout de suite';
  assert (select sum(delta) from noel_soiree_points where item_id = it_d and player_id = pid[1]) = 11, 'artiste à 0,1 s (6) + titre à 0,5 s (5)';
  assert (select sum(delta) from noel_soiree_points where item_id = it_d and player_id = pid[2]) = 14, 'titre à 0,1 s (12) + le premier (2)';
  assert (select sum(delta) from noel_soiree_points where item_id = it_d and player_id = pid[3]) = 15 and not exists (select 1 from noel_soiree_points where item_id = it_d and player_id = pid[4]), 'chacun son extrait, remontée comprise';
  a := noel_soiree_state(tk[1], null)->'state'->'game';
  assert a->'solution'->>'title' = 'Alexandrie Alexandra' and a->'solution'->'finders'->0->>'step' = 'p0' and (a->'solution'->'finders'->0->>'player')::bigint = pid[2] and (a->>'my_points')::int = 11, 'révélation : ' || a::text;
  assert noel_soiree_validate(tb, it_d, 'p0', pid[4])->>'ok' = 'true';
  assert (select sum(delta) from noel_soiree_points where item_id = it_d and player_id = pid[4]) = 12, 'accepté à la main après coup';
  assert noel_soiree_validate(tb, it_d, 'p0', pid[1])->>'error' = 'invalid';
  assert (a->'solution'->'pts'->>pid[2]::text)::int = 14, 'points gagnés affichés : ' || (a->'solution')::text;
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'done';
  perform noel_soiree_control(tb, grp, 'open', jsonb_build_object('item', it_d));   -- « Révéler » ne vaut que pour la chanson en cours
  assert noel_soiree_control(tb, grp, 'next')->>'step' = 'p1', 'révéler : pas pour la chanson suivante';
  perform noel_soiree_control(tb, grp, 'reveal_song'); perform noel_soiree_control(tb, grp, 'next');

  -- Titres du podium : un par joueur, tous différents, le champion en premier
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"podium"}');
  titles := noel_soiree_state(tk[1], null)->'state'->'titles';
  assert jsonb_array_length(titles) = 6, 'un titre par joueur';
  assert (select count(distinct t->>'title') from jsonb_array_elements(titles) t) = 6, 'titres tous différents';
  assert titles->0->>'title' = 'Champion de la soirée', 'le champion d''abord';
  assert (titles->0->>'player')::bigint = pid[3], 'C (bonne réponse rapide + bonus ou non) est le champion';
  assert exists (select 1 from jsonb_array_elements(titles) t where t->>'title' = 'Éclair du buzzer' and (t->>'player')::bigint = (select x.player_id from noel_soiree_points x join noel_soiree_players p on p.id = x.player_id where p.soiree_id = sid and x.kind = 'speed' and p.id <> pid[3] group by 1 order by sum(delta) desc, 1 limit 1)), 'éclair du buzzer : le plus de points de vitesse, hors champion';
  assert noel_soiree_state(tk[1], null)->'state'->'titles' is not null, 'les joueurs voient les titres';
  perform noel_soiree_control(tb, grp, 'screen', '{"screen":"antenne"}');
  assert noel_soiree_state(tk[1], null)->'state'->'titles' is null, 'titres seulement sur le podium';

  -- Carnet : fermeture automatique à l'heure choisie
  perform noel_soiree_assign_missions(tb, '"hasard"');
  assert noel_soiree_control(tb, grp, 'carnet_at', '{"minutes":30}')->>'ok' = 'true';
  assert noel_soiree_carnet(tk[1])->>'closed' = 'false';
  update noel_soirees set state = jsonb_set(state, '{carnet_close_at}', to_jsonb(now() - interval '1 minute')) where id = sid;
  assert (noel_soiree_state(tk[1], null)->'state'->>'carnet_closed')::boolean, 'le carnet s''est fermé tout seul';
  assert noel_soiree_carnet(tk[1])->>'closed' = 'true';
  raise notice 'soiree-jeux.sql : tout est passé';
end $$;
