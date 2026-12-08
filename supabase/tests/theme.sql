-- Essai de la migration 2027-01-19-noel-theme (fond Auto / Clair / Sombre gardé sur le compte) sur une COPIE jetable (jamais la production).
\set ON_ERROR_STOP 1
do $$ begin if current_database() <> 'noel_essai' then raise exception 'réservé à la copie noel_essai'; end if; end $$;
begin;
do $$
declare a bigint; b bigint; ta text; tb text; r jsonb;
begin
  insert into noel_members(name, login, pin_hash) values ('Essai A', 'essaia', 'x') returning id into a;
  insert into noel_members(name, login, pin_hash) values ('Essai B', 'essaib', 'x') returning id into b;
  ta := noel_new_session(a); tb := noel_new_session(b);

  assert noel_faces(ta) ? 'theme', 'noel_faces renvoie theme';
  assert noel_faces(ta)->'theme' = 'null'::jsonb, 'jamais choisi : null';
  r := noel_theme_save(ta, 'dark'); assert r ? 'ok', 'enregistré ' || r::text;
  assert noel_faces(ta)->>'theme' = 'dark', 'relu sur le compte';
  assert noel_faces(tb)->'theme' = 'null'::jsonb, 'seulement son propre compte';
  r := noel_theme_save(ta, 'light'); assert noel_faces(ta)->>'theme' = 'light', 'changé';
  assert noel_theme_save(ta, 'rose')->>'error' = 'invalid', 'valeur inconnue';
  assert noel_theme_save(ta, null)->>'error' = 'invalid', 'vide';
  assert noel_theme_save('faux', 'dark')->>'error' = 'session', 'sans session';
  assert noel_faces(ta)->>'theme' = 'light', 'rien changé par les refus';
  -- Les autres clés de noel_faces sont toujours là
  assert noel_faces(ta) ?& array['login', 'simple', 'beta', 'feats', 'faces', 'styles', 'auras', 'creators'], 'clés de noel_faces';
  -- Contrainte de la table
  begin
    update noel_members set theme = 'rose' where id = a;
    raise exception 'contrainte absente';
  exception when check_violation then null;
  end;
  raise notice 'theme : tout est bon';
end $$;
rollback;
