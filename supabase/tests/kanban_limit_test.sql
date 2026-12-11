BEGIN;

SELECT plan(10);

-- Shows which row locks this transaction holds.
CREATE EXTENSION IF NOT EXISTS pgrowlocks WITH SCHEMA extensions;

CREATE FUNCTION pg_temp.run_as(target_role text, user_id uuid, query text)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  PERFORM pg_catalog.set_config('role', target_role, true);
  PERFORM pg_catalog.set_config(
    'request.jwt.claims',
    CASE
      WHEN user_id IS NULL THEN ''
      ELSE pg_catalog.json_build_object('sub', user_id, 'role', target_role)::text
    END,
    true
  );
  EXECUTE query;
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
EXCEPTION WHEN OTHERS THEN
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
  RAISE;
END;
$$;

CREATE FUNCTION pg_temp.count_as(target_role text, user_id uuid, query text)
RETURNS integer
LANGUAGE plpgsql
AS $$
DECLARE
  row_count integer;
BEGIN
  PERFORM pg_catalog.set_config('role', target_role, true);
  PERFORM pg_catalog.set_config(
    'request.jwt.claims',
    CASE
      WHEN user_id IS NULL THEN ''
      ELSE pg_catalog.json_build_object('sub', user_id, 'role', target_role)::text
    END,
    true
  );
  EXECUTE format('with _q as (%s) select count(*)::integer from _q', query) INTO row_count;
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
  RETURN row_count;
EXCEPTION WHEN OTHERS THEN
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
  RAISE;
END;
$$;

INSERT INTO auth.users (id, email)
VALUES ('55555555-5555-4555-8555-555555555555', 'limit@example.com');

INSERT INTO public.kanban (kanban_name, owner_id)
SELECT 'Limit ' || n, '55555555-5555-4555-8555-555555555555'
FROM generate_series(1, 20) AS n;

SELECT is(
  (SELECT count(*)::integer
   FROM public.kanban
   WHERE owner_id = '55555555-5555-4555-8555-555555555555'
     AND is_deleted = false),
  20,
  'the owner starts with 20 active Kanbans'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '55555555-5555-4555-8555-555555555555',
    $$INSERT INTO public.kanban (kanban_name) VALUES ('Twenty First')$$)$q$,
  'SB009', NULL, 'a 21st active Kanban is refused'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.kanban
   WHERE owner_id = '55555555-5555-4555-8555-555555555555'
     AND is_deleted = false),
  20,
  'the refused create adds no Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '55555555-5555-4555-8555-555555555555',
    $$UPDATE public.kanban SET is_deleted = true
      WHERE kanban_name = 'Limit 1'
      RETURNING id$$
  ),
  1,
  'the owner soft deletes one Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '55555555-5555-4555-8555-555555555555',
    $$INSERT INTO public.kanban (kanban_name)
      VALUES ('Replacement')
      RETURNING id$$
  ),
  1,
  'a deleted Kanban frees a slot'
);

-- Two creates at the same moment must not both pass the count. The create takes
-- a FOR UPDATE lock on the owner's profile row, so the second one waits.
SELECT ok(
  EXISTS (
    SELECT 1
    FROM extensions.pgrowlocks('public.profiles') l
    JOIN public.profiles p ON p.ctid = l.locked_row
    WHERE p.id = '55555555-5555-4555-8555-555555555555'
      AND l.modes && ARRAY['For Update', 'Update']
  ),
  'a create locks the owner profile row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '55555555-5555-4555-8555-555555555555',
    $$INSERT INTO public.kanban (kanban_name) VALUES ('Twenty Second')$$)$q$,
  'SB009', NULL, 'the refilled limit refuses another Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '55555555-5555-4555-8555-555555555555',
    $$UPDATE public.kanban SET is_deleted = false WHERE kanban_name = 'Limit 1'$$)$q$,
  'SB009', NULL, 'a restored Kanban cannot pass the limit'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.kanban
   WHERE owner_id = '55555555-5555-4555-8555-555555555555'),
  21,
  'the refused creates leave every stored row in place'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.kanban
   WHERE owner_id = '55555555-5555-4555-8555-555555555555'
     AND is_deleted = false),
  20,
  'the owner still has exactly 20 active Kanbans'
);

SELECT * FROM finish();

ROLLBACK;
