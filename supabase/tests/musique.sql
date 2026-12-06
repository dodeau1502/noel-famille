-- Essai de la migration 2027-01-08-noel-musique sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f musique.sql
reset role;
do $$
declare a bigint; b bigint; ta text; tb text; r jsonb; st jsonb;
begin
  insert into noel_members(name, login) values ('Musique A', 'musique-a') returning id into a;
  insert into noel_members(name, login) values ('Musique B', 'musique-b') returning id into b;
  ta := noel_new_session(a); tb := noel_new_session(b);

  -- 1. Valeurs acceptées (la seconde de départ vaut 0 si absente ; titre facultatif)
  assert noel_style_clean(a, '{"mu":{"v":"dQw4w9WgXcQ","t":43}}'::jsonb) = '{"mu":{"v":"dQw4w9WgXcQ","t":43}}'::jsonb, 'musique simple';
  assert noel_style_clean(a, '{"mu":{"v":"dQw4w9WgXcQ"}}'::jsonb) = '{"mu":{"v":"dQw4w9WgXcQ","t":0}}'::jsonb, 't par défaut';
  assert noel_style_clean(a, '{"mu":{"v":"a_b-c1234AB","t":43200,"n":"  Douce   nuit "}}'::jsonb) = '{"mu":{"v":"a_b-c1234AB","t":43200,"n":"Douce nuit"}}'::jsonb, 'titre nettoyé';
  assert noel_style_clean(a, '{"c":"rouge","mu":{"v":"dQw4w9WgXcQ","t":5,"n":""}}'::jsonb) = '{"c":"rouge","mu":{"v":"dQw4w9WgXcQ","t":5}}'::jsonb, 'titre vide = pas de titre, avec le reste du style';

  -- 2. Refus : identifiant, seconde, titre, clé en trop, mauvais type
  assert noel_style_clean(a, '{"mu":{"v":"trop-court","t":1}}'::jsonb) is null, 'id trop court';
  assert noel_style_clean(a, '{"mu":{"v":"dQw4w9WgXc!"}}'::jsonb) is null, 'id : caractère interdit';
  assert noel_style_clean(a, '{"mu":{"v":"dQw4w9WgXcQE"}}'::jsonb) is null, 'id trop long';
  assert noel_style_clean(a, '{"mu":{"t":4}}'::jsonb) is null, 'sans id';
  assert noel_style_clean(a, '{"mu":{"v":"dQw4w9WgXcQ","t":43201}}'::jsonb) is null, 't trop grand';
  assert noel_style_clean(a, '{"mu":{"v":"dQw4w9WgXcQ","t":-1}}'::jsonb) is null, 't négatif';
  assert noel_style_clean(a, '{"mu":{"v":"dQw4w9WgXcQ","t":"12"}}'::jsonb) is null, 't texte';
  assert noel_style_clean(a, jsonb_build_object('mu', jsonb_build_object('v', 'dQw4w9WgXcQ', 'n', repeat('x', 61)))) is null, 'titre trop long';
  assert noel_style_clean(a, '{"mu":{"v":"dQw4w9WgXcQ","url":"https://x.test"}}'::jsonb) is null, 'clé inconnue';
  assert noel_style_clean(a, '{"mu":"dQw4w9WgXcQ"}'::jsonb) is null, 'pas un objet';
  assert noel_style_clean(a, '{"mu":null}'::jsonb) is null, 'null';

  -- 3. Enregistrement et relecture : la musique suit le style ; les autres clés sont intactes
  r := noel_style_save(ta, a, '{"c":"bleu","mu":{"v":"dQw4w9WgXcQ","t":90,"n":"Ma chanson"}}'::jsonb);
  assert r->>'ok' = 'true', 'enregistrement : ' || r::text;
  select style into st from noel_members where id = a;
  assert st->'mu'->>'v' = 'dQw4w9WgXcQ' and (st->'mu'->>'t')::int = 90 and st->>'c' = 'bleu', 'relu';
  assert noel_style_save(tb, a, '{"mu":{"v":"dQw4w9WgXcQ"}}'::jsonb)->>'error' = 'denied', 'pas la liste de quelqu''un d''autre';
  assert noel_style_save(ta, a, '{"mu":{"v":"x"}}'::jsonb)->>'error' = 'invalid', 'refus à l''enregistrement';
  -- Retirer la musique = enregistrer un style sans `mu`
  assert noel_style_save(ta, a, '{"c":"bleu"}'::jsonb)->>'ok' = 'true';
  select style into st from noel_members where id = a;
  assert not (st ? 'mu'), 'musique retirée';
end $$;
