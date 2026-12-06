-- Essai de la migration 2027-01-12-noel-photos-fond sur une COPIE jetable (jamais sur la base de production).
-- psql -U postgres -d noel_essai -v ON_ERROR_STOP=1 -f photos-fond.sql
reset role;
do $$
declare a bigint; b bigint; ta text; ph text := repeat('a', 24); ph2 text := repeat('b', 24); r jsonb;
begin
  insert into noel_members(name, login) values ('Fond A', 'fond-a') returning id into a;
  insert into noel_members(name, login) values ('Fond B', 'fond-b') returning id into b;
  ta := noel_new_session(a);
  insert into noel_photos(id, member_id, data) values (ph, a, decode(repeat('ff', 200), 'hex')), (ph2, b, decode(repeat('ff', 200), 'hex'));
  assert noel_style_clean(a, jsonb_build_object('bg', ph)) = jsonb_build_object('bg', ph), 'fond : ma photo';
  assert noel_style_clean(a, jsonb_build_object('bg', ph2)) is null, 'fond : photo de quelqu''un d''autre refusée';
  assert noel_style_clean(a, jsonb_build_object('bg', ph2), jsonb_build_object('bg', ph2)) = jsonb_build_object('bg', ph2), 'fond déjà dans le style : gardé';
  assert noel_style_clean(a, '{"bg":"zzz"}'::jsonb) is null, 'fond : id invalide';
  assert noel_style_clean(a, '{"cp":"b","cs":"f"}'::jsonb) = '{"cp":"b","cs":"f"}'::jsonb, 'bannière en bas, fine';
  assert noel_style_clean(a, '{"cs":"m"}'::jsonb) = '{"cs":"m"}'::jsonb and noel_style_clean(a, '{"cs":"h"}'::jsonb) = '{"cs":"h"}'::jsonb, 'tailles';
  assert noel_style_clean(a, '{"cp":"h"}'::jsonb) is null and noel_style_clean(a, '{"cs":"x"}'::jsonb) is null and noel_style_clean(a, '{"cp":1}'::jsonb) is null, 'valeurs refusées';
  r := noel_style_save(ta, a, jsonb_build_object('c', 'rouge', 'bg', ph, 'cp', 'b', 'cs', 'm'));
  assert r->>'ok' = 'true', 'enregistrement : ' || r::text;
  assert (select style->>'bg' from noel_members where id = a) = ph, 'relu';
  assert noel_style_save(ta, a, jsonb_build_object('bg', ph2))->>'error' = 'invalid', 'refus à l''enregistrement';
  raise notice 'photos-fond : ok';
end $$;
