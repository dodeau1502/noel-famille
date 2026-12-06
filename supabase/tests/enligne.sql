-- Essai de la migration 2027-01-04-noel-enligne sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f enligne.sql
reset role;
do $$
declare a bigint; b bigint; c bigint; d bigint; o bigint; adm bigint; g bigint;
        ta text; tb text; tc text; td text; tob text; tadm text; r jsonb;
begin
  insert into noel_members(name, login) values ('Ligne A', 'ligne-a') returning id into a;
  insert into noel_members(name, login) values ('Ligne B', 'ligne-b') returning id into b;
  insert into noel_members(name, login) values ('Ligne C', 'ligne-c') returning id into c;
  insert into noel_members(name, login) values ('Ligne D', 'ligne-d') returning id into d;          -- hors du groupe
  insert into noel_members(name, login, has_list) values ('Ligne Offre', 'ligne-o', false) returning id into o;
  insert into noel_members(name, login, is_admin) values ('Ligne Admin', 'ligne-adm', true) returning id into adm;  -- hors du groupe
  insert into noel_groups(name) values ('Essai en ligne') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, o);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);
  tob := noel_new_session(o); tadm := noel_new_session(adm);

  -- 1. Seul : personne d'autre, et ma présence est notée
  r := noel_here(ta);
  assert r->'people' = '[]'::jsonb, 'seul : personne, reçu ' || r::text;
  assert exists (select 1 from noel_presence where member_id = a);

  -- 2. B, D, la personne qui offre seulement et l'administrateur arrivent ; C est passé il y a 5 minutes
  perform noel_here(tb); perform noel_here(td); perform noel_here(tob); perform noel_here(tadm);
  insert into noel_presence(member_id, seen_at) values (c, now() - interval '5 minutes');
  r := noel_here(ta);
  assert jsonb_array_length(r->'people') = 2, 'A voit B et la personne qui offre, reçu ' || r::text;
  assert r->'people' @> jsonb_build_array(jsonb_build_object('id', b, 'name', 'Ligne B', 'hasList', true));
  assert r->'people' @> jsonb_build_array(jsonb_build_object('id', o, 'hasList', false));
  assert not r->'people' @> jsonb_build_array(jsonb_build_object('id', a)), 'jamais soi-même';
  assert not r->'people' @> jsonb_build_array(jsonb_build_object('id', c)), 'C est parti';
  assert not r->'people' @> jsonb_build_array(jsonb_build_object('id', d)), 'D hors du groupe';
  assert not r->'people' @> jsonb_build_array(jsonb_build_object('id', adm)), 'administrateur hors du groupe';
  assert noel_here(td)->'people' = '[]'::jsonb, 'D ne voit personne';

  -- 3. L'administrateur voit tout le monde en ligne
  r := noel_here(tadm);
  assert jsonb_array_length(r->'people') = 4, 'administrateur : A, B, D, offre ; reçu ' || r::text;

  -- 4. B s'en va : il disparaît aussitôt ; un supprimé n'apparaît plus
  assert noel_here(tb, true)->>'ok' = 'true';
  r := noel_here(ta);
  assert not r->'people' @> jsonb_build_array(jsonb_build_object('id', b)), 'B est parti';
  update noel_members set removed_at = now() where id = o;
  assert noel_here(ta)->'people' = '[]'::jsonb, 'supprimé : plus là';
  update noel_members set removed_at = null where id = o;

  -- 5. Rien d'autre : un prénom, jamais une liste ni un cadeau ; session inconnue refusée
  assert (select bool_and(e - 'id' - 'name' - 'hasList' = '{}'::jsonb) from jsonb_array_elements(noel_here(tadm)->'people') e);
  assert noel_here('x')->>'error' = 'session';
  assert noel_here('x', true)->>'error' = 'session';
  raise notice 'enligne : tous les essais passent';
end $$;
