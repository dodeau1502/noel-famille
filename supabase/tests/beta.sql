-- Essai de la migration 2026-12-27-noel-beta sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f beta.sql
-- Annule tout à la fin (rollback) : rien ne reste sur la copie.
reset role;
begin;
do $$
declare a bigint; adm bigint; ta text; tadm text; r jsonb;
begin
  insert into noel_members(name, login) values ('Beta A', 'beta-a') returning id into a;
  insert into noel_members(name, login, is_admin) values ('Beta Adm', 'beta-adm', true) returning id into adm;
  ta := noel_new_session(a); tadm := noel_new_session(adm);

  -- 1. Chacun règle son mode bêta ; rendu par noel_faces
  assert (noel_faces(ta)->>'beta')::boolean = false;
  assert noel_beta_save('faux', true)->>'error' = 'session';
  assert noel_beta_save(ta, true)->>'ok' = 'true';
  assert (noel_faces(ta)->>'beta')::boolean, 'bêta enregistré';
  assert (noel_faces(tadm)->>'beta')::boolean = false, 'seulement le sien';

  -- 2. Valider une nouveauté : administrateur seulement, clé contrôlée
  assert not (noel_faces(ta)->'feats') ? 'essai-x';
  assert noel_feature_release(ta, 'essai-x', true)->>'error' = 'denied';
  assert noel_feature_release(tadm, 'Pas Bon!', true)->>'error' = 'invalid';
  assert noel_feature_release(tadm, null, true)->>'error' = 'invalid';
  assert noel_feature_release(tadm, 'essai-x', true)->>'ok' = 'true';
  assert (noel_faces(ta)->'feats') ? 'essai-x', 'validée pour tous';
  assert (noel_faces(tadm)->'feats') ? 'essai-x';
  r := noel_features(tadm);
  assert r->'released' ? 'essai-x', r::text;
  assert r->'testers' ? 'Beta A', r::text;
  assert noel_features(ta)->>'error' = 'denied';

  -- Valider deux fois garde la première date ; remettre en test la retire de feats sans effacer la ligne
  perform noel_feature_release(tadm, 'essai-x', true);
  assert (select count(*) from noel_features where key = 'essai-x') = 1;
  assert noel_feature_release(tadm, 'essai-x', false)->>'ok' = 'true';
  assert not (noel_faces(ta)->'feats') ? 'essai-x', 'remise en test';
  assert (select count(*) from noel_features where key = 'essai-x' and released_at is null) = 1;

  -- 3. Base fermée
  assert not has_table_privilege('anon', 'noel_features', 'select');
  assert not has_table_privilege('authenticated', 'noel_features', 'select');
  raise notice 'beta.sql : tout est bon';
end $$;
rollback;
