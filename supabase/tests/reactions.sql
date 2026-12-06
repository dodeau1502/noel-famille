-- Essai de la migration 2027-01-06-noel-reactions sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f reactions.sql
reset role;
do $$
declare a bigint; b bigint; c bigint; d bigint; kid bigint; plain bigint; g bigint; ta text; tb text; tc text; td text; r jsonb;
begin
  insert into noel_members(name, login, style) values ('React A', 'react-a', '{"c":"rouge"}') returning id into a;
  insert into noel_members(name, login) values ('React B', 'react-b') returning id into b;
  insert into noel_members(name, login) values ('React C', 'react-c') returning id into c;
  insert into noel_members(name, login, style) values ('React D', 'react-d', '{"c":"bleu"}') returning id into d;     -- hors du groupe
  insert into noel_members(name, login, style) values ('React Kid', 'react-kid', '{"c":"or"}') returning id into kid;
  insert into noel_members(name, login) values ('React Plain', 'react-plain') returning id into plain;                -- liste sans décor
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai réactions') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, kid), (g, plain);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); td := noel_new_session(d);

  -- 1. Refus : emoji hors liste, sa propre liste, une liste gérée, hors du groupe, liste sans décor, session inconnue
  assert noel_react(tb, a, '👍', true)->>'error' = 'invalid', 'emoji hors liste';
  assert noel_react(tb, a, null, true)->>'error' = 'invalid';
  assert noel_react(ta, a, '😍', true)->>'error' = 'denied', 'pas sa liste';
  assert noel_react(ta, kid, '😍', true)->>'error' = 'denied', 'pas une liste gérée';
  assert noel_react(td, a, '😍', true)->>'error' = 'denied', 'hors du groupe';
  assert noel_react(tb, plain, '😍', true)->>'error' = 'invalid', 'liste sans décor';
  assert noel_react('x', a, '😍', true)->>'error' = 'session';
  assert noel_reactions('x', a)->>'error' = 'session';
  assert noel_reactions(td, a)->>'error' = 'denied';

  -- 2. B met 😍, 🎉 et 💚 ; C met 😍
  assert noel_react(tb, a, '😍', true)->>'ok' = 'true';
  assert noel_react(tb, a, '😍', true)->>'ok' = 'true';          -- redemander ne change rien
  assert noel_react(tb, a, '🎉', true)->>'ok' = 'true';
  assert noel_react(tb, a, '💚', true)->>'ok' = 'true';
  assert noel_react(tc, a, '😍', true)->>'ok' = 'true';
  r := noel_reactions(tb, a);
  assert r->'counts' = '{"😍": 2, "🎉": 1, "💚": 1}'::jsonb, 'compteurs, reçu ' || r::text;
  assert (select count(*) from jsonb_array_elements_text(r->'mine')) = 3 and r->'mine' @> '["😍","🎉","💚"]'::jsonb, 'les miens';
  assert r->'names' is null, 'les autres ne voient pas les prénoms';
  r := noel_reactions(tc, a);
  assert r->'mine' = '["😍"]'::jsonb and r->'names' is null;
  assert (select count(*) from noel_style_likes where owner_id = a and liked_at is not null) = 1, 'le 💚 est dans noel_style_likes';

  -- 3. La personne voit les nombres et les prénoms (sans dire qui a mis quoi) ; une liste gérée aussi
  r := noel_reactions(ta, a);
  assert r->'counts' = '{"😍": 2, "🎉": 1, "💚": 1}'::jsonb and jsonb_array_length(r->'names') = 2 and r->'names' @> '["React B", "React C"]'::jsonb, 'propriétaire, reçu ' || r::text;
  assert r->'mine' = '[]'::jsonb;
  assert noel_react(tb, kid, '🔥', true)->>'ok' = 'true';
  assert noel_reactions(ta, kid)->'names' = '["React B"]'::jsonb and noel_reactions(ta, kid)->'counts' = '{"🔥": 1}'::jsonb, 'gestionnaire';

  -- 4. Retirer : le compteur baisse ; journalisé, jamais effacé
  assert noel_react(tb, a, '😍', false)->>'ok' = 'true';
  assert noel_react(tb, a, '💚', false)->>'ok' = 'true';
  r := noel_reactions(ta, a);
  assert r->'counts' = '{"😍": 1, "🎉": 1}'::jsonb and jsonb_array_length(r->'names') = 2 and r->'names' @> '["React B", "React C"]'::jsonb, 'après retrait, reçu ' || r::text;
  assert exists (select 1 from noel_journal where tbl = 'noel_list_reactions'), 'journalisé';
  begin delete from noel_list_reactions; raise exception 'delete passé'; exception when others then if sqlerrm = 'delete passé' then raise; end if; end;
  -- 5. Un supprimé ne compte plus
  update noel_members set removed_at = now() where id = c;
  assert noel_reactions(ta, a)->'counts' = '{"🎉": 1}'::jsonb, 'supprimé : plus compté';
  raise notice 'reactions : tous les essais passent';
end $$;
