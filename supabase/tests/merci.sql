-- Essai de la migration 2027-01-07-noel-merci sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f merci.sql
reset role;
do $$
declare a bigint; b bigint; c bigint; kid bigint; plain bigint; g bigint; gid bigint; ta text; tb text; tc text; tk text; r jsonb; gifb text; audb text; aid text; gid1 text;
begin
  insert into noel_members(name, login) values ('Merci A', 'merci-a') returning id into a;
  insert into noel_members(name, login) values ('Merci B', 'merci-b') returning id into b;
  insert into noel_members(name, login) values ('Merci C', 'merci-c') returning id into c;
  insert into noel_members(name, login) values ('Merci Kid', 'merci-kid') returning id into kid;
  insert into noel_members(name, login, has_list) values ('Merci Plain', 'merci-plain', false) returning id into plain;
  insert into noel_member_managers(child_id, manager_id) values (kid, a);
  insert into noel_groups(name) values ('Essai merci') returning id into g;
  insert into noel_group_members(group_id, member_id) values (g, a), (g, b), (g, c), (g, kid);
  ta := noel_new_session(a); tb := noel_new_session(b); tc := noel_new_session(c); tk := noel_new_session(plain);
  gifb := encode('GIF89a'::bytea || decode(repeat('00', 600), 'hex'), 'base64');
  audb := encode(decode(repeat('1a45dfa3', 200), 'hex'), 'base64');

  -- 1. Refus : session, type, GIF qui n'en est pas un, audio sans type connu, liste d'un autre, compte sans liste
  assert noel_thanks_save('x', null, 'gif', gifb, '')->>'error' = 'session';
  assert noel_thanks_save(ta, null, 'video', gifb, '')->>'error' = 'invalid';
  assert noel_thanks_save(ta, null, 'gif', encode(decode(repeat('ab', 600), 'hex'), 'base64'), '')->>'error' = 'invalid', 'pas un GIF';
  assert noel_thanks_save(ta, null, 'audio', audb, 'audio/x-wav')->>'error' = 'invalid', 'type inconnu';
  assert noel_thanks_save(ta, null, 'audio', 'AAAA', 'audio/webm')->>'error' = 'invalid', 'trop petit';
  assert noel_thanks_save(tb, a, 'gif', gifb, '')->>'error' = 'denied', 'pas ma liste';
  assert noel_thanks_save(tk, null, 'gif', gifb, '')->>'error' = 'denied', 'sans liste';
  assert noel_thanks_mine(tb, a)->>'error' = 'denied';

  -- 2. A enregistre son GIF et sa voix ; une liste gérée aussi
  r := noel_thanks_save(ta, null, 'gif', gifb, '');
  assert r->>'ok' = 'true' and r->>'id' ~ '^[a-f0-9]{24}$', 'gif ok';
  gid1 := r->>'id';
  r := noel_thanks_save(ta, null, 'audio', audb, 'audio/webm');
  assert r->>'ok' = 'true'; aid := r->>'id';
  assert noel_thanks_save(ta, kid, 'gif', gifb, '')->>'ok' = 'true', 'liste gérée';
  r := noel_thanks_mine(ta, null);
  assert r->>'gif' = gid1 and r->>'audio' = aid and r->>'mime' = 'audio/webm', 'mine';
  assert noel_thanks_mine(ta, kid)->>'gif' is not null, 'mine gérée';

  -- 3. Règle 1 : A ne voit jamais le merci par noel_thanks sur sa propre liste (rien d'autre que les identifiants qu'il connaît), B sans offre ne voit rien
  assert noel_thanks(ta, a)->>'gif' is null, 'pas pour soi';
  assert noel_thanks(tb, a)->>'gif' is null and noel_thanks(tb, a)->>'audio' is null, 'B n''offre rien : rien';
  insert into noel_gifts(owner_id, title) values (a, 'Un cadeau') returning id into gid;
  assert noel_thanks(tb, a)->>'gif' is null, 'cadeau libre : rien';
  assert noel_take(tb, gid)->>'ok' = 'true';
  r := noel_thanks(tb, a);
  assert r->>'gif' = gid1 and r->>'audio' = aid and r->>'mime' = 'audio/webm', 'B offre : il voit le merci';
  assert noel_thanks(tc, a)->>'gif' is null, 'C n''offre rien : rien';
  -- La réponse « rien » est la même qu'une liste sans merci : pas de différence qui trahirait une réservation
  assert noel_thanks(tb, b)->>'gif' is null, 'sa propre liste';
  -- Qui gère la liste d'un enfant ne reçoit pas le merci en tant que « celui qui offre »
  assert noel_thanks(ta, kid)->>'gif' is null, 'liste gérée';

  -- 4. Lecture par le serveur : GIF et audio, identifiant inconnu ou mal formé
  assert noel_thanks_get(gid1)->>'mime' = 'image/gif' and length(noel_thanks_get(gid1)->>'data') > 100, 'get gif';
  assert noel_thanks_get(aid)->>'mime' = 'audio/webm', 'get audio';
  assert noel_thanks_get('zz') is null and noel_thanks_get(repeat('0', 24)) is null, 'get inconnu';

  -- 5. Refaire change l'identifiant (l'ancienne adresse ne sert plus) ; retirer remet à vide mais ne supprime pas la ligne
  r := noel_thanks_save(ta, null, 'gif', gifb, '');
  assert r->>'id' <> gid1 and noel_thanks_get(gid1) is null, 'nouvel identifiant';
  assert noel_thanks_save(ta, null, 'audio', '', '')->>'ok' = 'true';
  assert noel_thanks_mine(ta, null)->>'audio' is null and noel_thanks_mine(ta, null)->>'gif' is not null, 'audio retiré';
  assert (select count(*) from noel_thanks where member_id = a) = 1, 'ligne gardée';
  assert exists (select 1 from noel_journal where tbl = 'noel_thanks'), 'journalisé';

  -- 6. Jamais effacé
  begin delete from noel_thanks where member_id = a; assert false, 'delete refusé'; exception when others then
    if sqlerrm = 'delete refusé' then raise; end if; end;

  -- 7. Limite : 20 changements par heure
  for i in 1..25 loop r := noel_thanks_save(ta, null, 'gif', gifb, ''); exit when r->>'error' is not null; end loop;
  assert r->>'error' = 'throttled', 'limite';
end $$;

-- 8. Droits (2027-01-09-noel-merci-droits) : le serveur (service_role) lit le merci ; l'API publique jamais
do $$ begin
  assert has_function_privilege('service_role', 'public.noel_thanks_get(text)', 'execute'), 'service_role doit pouvoir lire noel_thanks_get';
  assert not has_function_privilege('anon', 'public.noel_thanks_get(text)', 'execute'), 'anon ne doit pas lire noel_thanks_get';
  assert not has_function_privilege('authenticated', 'public.noel_thanks_get(text)', 'execute'), 'authenticated ne doit pas lire noel_thanks_get';
end $$;

-- 9. Vocal WAV (2027-01-10-noel-merci-wav) : accepté avec une vraie signature, refusé sinon ; plus gros qu'avant (jusqu'à 480 Ko)
do $$
declare a bigint; ta text; wav text; big text; r jsonb;
begin
  insert into noel_members(name, login) values ('Merci Wav', 'merci-wav') returning id into a; ta := noel_new_session(a);
  wav := encode('RIFF'::bytea || decode('00000000', 'hex') || 'WAVE'::bytea || decode(repeat('00', 441000), 'hex'), 'base64');
  r := noel_thanks_save(ta, null, 'audio', wav, 'audio/wav');
  assert r->>'ok' = 'true', 'wav accepté : ' || coalesce(r::text, '');
  assert noel_thanks_mine(ta, null)->>'mime' = 'audio/wav', 'mime wav';
  assert noel_thanks_get(noel_thanks_mine(ta, null)->>'audio')->>'mime' = 'audio/wav', 'get wav';
  assert noel_thanks_save(ta, null, 'audio', encode('RIFX'::bytea || decode(repeat('00', 2000), 'hex'), 'base64'), 'audio/wav')->>'error' = 'invalid', 'pas un WAV';
  big := encode('RIFF'::bytea || decode('00000000', 'hex') || 'WAVE'::bytea || decode(repeat('00', 480100), 'hex'), 'base64');
  assert noel_thanks_save(ta, null, 'audio', big, 'audio/wav')->>'error' = 'invalid', 'trop gros';
end $$;
