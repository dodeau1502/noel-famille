-- Essai de la migration 2027-01-14-noel-cadenas (aucune donnée écrite).
reset role;
do $$
declare r jsonb;
begin
  r := public.noel_style_clean(1, '{"s":[{"e":"🎄","x":10,"y":5,"z":2,"r":0,"lk":1},{"k":"w","x":20,"y":5,"z":2,"r":0,"q":0,"lk":0}]}'::jsonb);
  assert r->'s'->0->>'lk' = '1', 'figé gardé : ' || coalesce(r::text, 'null');
  assert not (r->'s'->1) ? 'lk', 'lk 0 non gardé';
  assert public.noel_style_clean(1, '{"s":[{"e":"🎄","x":10,"y":5,"z":2,"lk":2}]}'::jsonb) is null, 'valeur refusée';
  assert public.noel_style_clean(1, '{"s":[{"e":"🎄","x":10,"y":5,"z":2,"lk":"1"}]}'::jsonb) is null, 'texte refusé';
  raise notice 'cadenas : OK';
end $$;
