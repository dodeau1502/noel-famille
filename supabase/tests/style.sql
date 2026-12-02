-- Essai de la migration 2026-12-08-noel-style sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f style.sql
reset role;
do $$
declare g bigint; a bigint; b bigint; c bigint; k bigint; ta text; tb text; tc text; pa text; pb text; gi bigint; r jsonb; img text;
begin
  insert into noel_groups(name) values ('Essai style') returning id into g;
  insert into noel_members(name, login) values ('Style A', 'style-a') returning id into a;
  insert into noel_members(name, login) values ('Style B', 'style-b') returning id into b;
  insert into noel_members(name, login) values ('Style C', 'style-c') returning id into c;   -- hors groupe
  insert into noel_members(name, login) values ('Style Kid', 'style-kid') returning id into k;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, k);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c);
  img := encode('\xffd8ffe0'::bytea || decode(repeat('00', 200), 'hex'), 'base64');
  pa := noel_photo_add(ta, img)->>'id'; pb := noel_photo_add(tb, img)->>'id';

  -- Un style complet : accepté et normalisé (« sapin » = origine, positions arrondies, inclinaison 0, espaces nettoyés)
  assert noel_style_save(ta, null, jsonb_build_object('c','rouge','f','etoiles','p','manuscrite','fm','polaroid','ds','grille','sp','guirlande',
    'sd',1,'an',1,'ou','paquet','fr','bonnet','av','🦊','sg','🎄','k','#aa3344','d','#112233','ti','  Les   envies de A ','m','Pas de chaussettes !','h','Cette année : cosy',
    'ca','Un mot plus long pour la famille.','cd',jsonb_build_object('l','Mon anniversaire','d','2027-03-14'),'cv',pa,
    's',jsonb_build_array(
      jsonb_build_object('e','🎄','x',12.4,'y',30,'z',2,'r',-15),
      jsonb_build_object('k','b','t','J''adore !','x',80,'y',90,'z',1),
      jsonb_build_object('k','p','t','Pas de chaussettes','q',2,'x',50,'y',50,'z',2,'fl',1),
      jsonb_build_object('k','r','q',1,'x',5,'y',5,'z',3),
      jsonb_build_object('k','w','q',0,'x',95,'y',5,'z',1),
      jsonb_build_object('k','i','i',pa,'x',20,'y',70,'z',2))))->>'ok' = 'true';
  r := (select style from noel_members where id = a);
  assert r->>'ti' = 'Les envies de A', 'titre mal nettoyé';
  assert r->'s'->0 = '{"e":"🎄","x":12,"y":30,"z":2,"r":-15}'::jsonb, 'sticker emoji mal normalisé';
  assert r->'s'->2 = '{"k":"p","t":"Pas de chaussettes","q":2,"x":50,"y":50,"z":2,"r":0,"fl":1}'::jsonb, 'post-it mal normalisé';
  assert r->>'c' = 'rouge' and r->>'cv' = pa and jsonb_array_length(r->'s') = 6;
  assert noel_style_save(ta, null, '{"c":"sapin","s":[{"e":"⭐","x":50,"y":50,"z":3}]}')->>'ok' = 'true';
  assert (select style from noel_members where id = a) = '{"s":[{"e":"⭐","x":50,"y":50,"z":3,"r":0}]}'::jsonb, 'sapin devrait être l''origine';

  -- Refus, un par un
  assert noel_style_save(ta, null, '{"c":"noir"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"f":"<b>"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"k":"rouge"}')->>'error' = 'invalid', 'couleur libre non hexadécimale';
  assert noel_style_save(ta, null, '{"k":"#AABBCC"}')->>'error' = 'invalid', 'majuscules (la page envoie du minuscule)';
  assert noel_style_save(ta, null, '{"p":"comic"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"fm":"rond"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"sd":2}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, jsonb_build_object('m', repeat('x', 61)))->>'error' = 'invalid', 'mot trop long accepté';
  assert noel_style_save(ta, null, jsonb_build_object('ca', repeat('x', 301)))->>'error' = 'invalid', 'carte trop longue acceptée';
  assert noel_style_save(ta, null, '{"zz":1}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"c":1}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '[1]')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"av":"💩"}')->>'error' = 'invalid', 'avatar hors liste';
  assert noel_style_save(ta, null, '{"cd":{"l":"Anniv","d":"2027-02-30"}}')->>'error' = 'invalid', 'date impossible acceptée';
  assert noel_style_save(ta, null, '{"cd":{"l":"Anniv","d":"demain"}}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"cd":{"l":"","d":"2027-02-03"}}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"💩","x":1,"y":1,"z":1}]}')->>'error' = 'invalid', 'sticker hors liste accepté';
  assert noel_style_save(ta, null, '{"s":["🎄"]}')->>'error' = 'invalid', 'ancien format accepté';
  assert noel_style_save(ta, null, '{"s":"🎄"}')->>'error' = 'invalid';
  assert noel_style_save(ta, null, '{"s":[{"e":"🎄","x":101,"y":1,"z":1}]}')->>'error' = 'invalid', 'position hors page';
  assert noel_style_save(ta, null, '{"s":[{"e":"🎄","x":1,"y":1,"z":4}]}')->>'error' = 'invalid', 'taille inconnue';
  assert noel_style_save(ta, null, '{"s":[{"e":"🎄","x":1,"y":1,"z":1,"r":90}]}')->>'error' = 'invalid', 'inclinaison trop forte';
  assert noel_style_save(ta, null, '{"s":[{"e":"🎄","x":"a","y":1,"z":1}]}')->>'error' = 'invalid', 'position texte';
  assert noel_style_save(ta, null, '{"s":[{"e":"🎄","x":1,"y":1,"z":1,"w":1}]}')->>'error' = 'invalid', 'clé inconnue';
  assert noel_style_save(ta, null, '{"s":[{"k":"b","x":1,"y":1,"z":1}]}')->>'error' = 'invalid', 'bulle sans texte';
  assert noel_style_save(ta, null, '{"s":[{"k":"b","t":"<script>","x":1,"y":1,"z":1,"q":1}]}')->>'error' = 'invalid', 'bulle avec une clé en trop';
  assert noel_style_save(ta, null, '{"s":[{"k":"z","x":1,"y":1,"z":1}]}')->>'error' = 'invalid', 'genre inconnu';
  assert noel_style_save(ta, null, '{"s":[{"k":"p","t":"a","q":9,"x":1,"y":1,"z":1}]}')->>'error' = 'invalid', 'couleur de post-it inconnue';
  assert noel_style_save(ta, null, (select jsonb_build_object('s', jsonb_agg('{"e":"🎄","x":1,"y":1,"z":1}'::jsonb)) from generate_series(1,13)))->>'error' = 'invalid', '13 stickers';
  assert noel_style_save(ta, null, (select jsonb_build_object('s', jsonb_agg('{"e":"🎄","x":1,"y":1,"z":1}'::jsonb)) from generate_series(1,12)))->>'ok' = 'true', '12 stickers refusés';
  assert noel_style_save(ta, null, (select jsonb_build_object('s', jsonb_agg('{"k":"p","t":"a","q":0,"x":1,"y":1,"z":1}'::jsonb)) from generate_series(1,4)))->>'error' = 'invalid', '4 post-it';
  assert noel_style_save(ta, null, (select jsonb_build_object('s', jsonb_agg(jsonb_build_object('k','i','i',pa,'x',1,'y',1,'z',1))) from generate_series(1,4)))->>'error' = 'invalid', '4 photos';
  -- Photos : celles que J'AI envoyées seulement
  assert noel_style_save(ta, null, jsonb_build_object('cv', pb))->>'error' = 'invalid', 'couverture avec la photo d''un autre';
  assert noel_style_save(ta, null, jsonb_build_object('s', jsonb_build_array(jsonb_build_object('k','i','i',pb,'x',1,'y',1,'z',1))))->>'error' = 'invalid', 'sticker photo d''un autre';
  assert noel_style_save(ta, null, '{"cv":"aaaaaaaaaaaaaaaaaaaaaaaa"}')->>'error' = 'invalid', 'photo inexistante';

  -- Pas celui des autres, ni sans session
  assert noel_style_save(tb, a, '{"c":"or"}')->>'error' = 'denied', 'style d''un autre modifié';
  assert noel_style_save(tb, k, '{"c":"or"}')->>'error' = 'denied', 'style d''un enfant non géré modifié';
  assert noel_style_save('mauvais', null, '{"c":"or"}')->>'error' = 'session';

  -- Visibilité : le groupe voit, pas les autres
  assert noel_style_save(ta, null, '{"c":"bleu","m":"Salut"}')->>'ok' = 'true';
  assert noel_faces(ta)->'styles'->a::text->>'c' = 'bleu', 'mon style absent';
  assert noel_faces(tb)->'styles'->a::text->>'m' = 'Salut', 'style absent pour le groupe';
  assert noel_faces(tc)->'styles'->a::text is null, 'style visible hors groupe';

  -- Un gestionnaire règle le style de l'enfant qu'il gère
  insert into noel_member_managers(child_id, manager_id) values (k, b);
  assert noel_style_save(tb, k, '{"c":"rose","m":"Joyeux Noël"}')->>'ok' = 'true', 'gestionnaire refusé';
  assert (select style->>'c' from noel_members where id = k) = 'rose';

  -- Décor d'un cadeau
  insert into noel_gifts(owner_id, title) values (a, 'Pull') returning id into gi;
  assert noel_gift_deco(ta, gi, '{"tg":"Coup de cœur","hc":"rouge","w":3,"em":"🧸","sc":" Pour la maison ","bg":1}')->>'ok' = 'true';
  assert (select deco from noel_gifts where id = gi) = '{"tg":"Coup de cœur","hc":"rouge","w":3,"em":"🧸","sc":"Pour la maison","bg":1}'::jsonb, 'décor mal normalisé';
  assert noel_list(ta, a)->'gifts'->0->'deco'->>'w' = '3', 'décor absent de ma liste';
  assert noel_list(tb, a)->'gifts'->0->'deco'->>'sc' = 'Pour la maison', 'décor absent pour le groupe';
  assert noel_gift_deco(tb, gi, '{"w":1}')->>'error' = 'denied', 'décor d''un cadeau d''un autre modifié';
  assert noel_gift_deco(ta, gi, '{"w":4}')->>'error' = 'invalid';
  assert noel_gift_deco(ta, gi, '{"hc":"vert"}')->>'error' = 'invalid';
  assert noel_gift_deco(ta, gi, '{"em":"💩"}')->>'error' = 'invalid';
  assert noel_gift_deco(ta, gi, jsonb_build_object('tg', repeat('x', 21)))->>'error' = 'invalid';
  assert noel_gift_deco(ta, gi, '{"zz":1}')->>'error' = 'invalid';
  assert noel_gift_deco(ta, gi, '{"bg":0}')->>'error' = 'invalid';
  assert (select changed_at from noel_gifts where id = gi) is null, 'le décor ne doit pas compter comme une modification du cadeau';
  assert noel_gift_deco(ta, gi, '{}')->>'ok' = 'true';
  assert (select deco from noel_gifts where id = gi) is null;

  -- Retour au style d'origine
  assert noel_style_save(ta, null, '{}')->>'ok' = 'true';
  assert (select style from noel_members where id = a) is null;
  assert noel_style_save(ta, null, null)->>'ok' = 'true';
  raise notice 'style : style complet, refus, photos, visibilité, gestionnaire et décor des cadeaux OK';
end $$;
