BEGIN;

SELECT plan(30);

-- Transaction-scoped helpers so role switches never block pgTAP writes to __tresults__.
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

-- Setup three users in auth.users; the trigger should create all profiles.
INSERT INTO auth.users (id, email)
VALUES
  ('11111111-1111-4111-8111-111111111111', 'user-a@example.com'),
  ('22222222-2222-4222-8222-222222222222', 'user-b@example.com'),
  ('33333333-3333-4333-8333-333333333333', 'user-c@example.com');

-- A and B share a Kanban. C shares nothing, so C stays unknown to both.
INSERT INTO public.kanban (kanban_name, owner_id)
VALUES ('Shared Kanban', '11111111-1111-4111-8111-111111111111');

INSERT INTO public.kanban_members (kanban_id, user_id, access)
SELECT id, '22222222-2222-4222-8222-222222222222', 'edit'
FROM public.kanban
WHERE kanban_name = 'Shared Kanban';

-- D2: Trigger creates profile with defaults, and trigger function is hardened.
SELECT results_eq(
  $$SELECT id, first_name, middle_name, last_name, performed_by, is_deleted
    FROM public.profiles
    WHERE id = '11111111-1111-4111-8111-111111111111'$$,
  $$VALUES (
    '11111111-1111-4111-8111-111111111111'::uuid,
    ''::text,
    NULL::text,
    ''::text,
    NULL::uuid,
    false::boolean
  )$$,
  'D2: inserting into auth.users creates profile with default fields'
);

SELECT is(
  (SELECT prosecdef FROM pg_catalog.pg_proc WHERE oid = 'public.handle_new_user()'::regprocedure),
  true,
  'D2: handle_new_user is SECURITY DEFINER'
);

SELECT ok(
  EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc p
    CROSS JOIN LATERAL unnest(p.proconfig) AS c(val)
    WHERE p.oid = 'public.handle_new_user()'::regprocedure
      AND c.val IN ('search_path=', 'search_path=""')
  ),
  'D2: handle_new_user sets search_path to empty'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.handle_new_user()', 'execute'),
  'D2: anon cannot execute handle_new_user'
);

SELECT ok(
  NOT has_function_privilege('authenticated', 'public.handle_new_user()', 'execute'),
  'D2: authenticated cannot execute handle_new_user'
);

-- D4: anon has no access to public.profiles.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, 'SELECT id FROM public.profiles')$q$,
  '42501',
  NULL,
  'D4: anon cannot select from profiles'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$INSERT INTO public.profiles (id) VALUES ('33333333-3333-4333-8333-333333333333')$$
  )$q$,
  '42501',
  NULL,
  'D4: anon cannot insert into profiles'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$UPDATE public.profiles SET first_name = 'Anon' WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '42501',
  NULL,
  'D4: anon cannot update profiles'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$DELETE FROM public.profiles WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '42501',
  NULL,
  'D4: anon cannot delete from profiles'
);

-- D4: authenticated selects the people they share a Kanban with, not everyone.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT id FROM public.profiles$$
  ),
  2,
  'D4: a signed-in person selects their own name and a shared Kanban person'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT id FROM public.profiles
      WHERE id = '33333333-3333-4333-8333-333333333333'$$
  ),
  0,
  'D4: a signed-in person cannot select a profile they never shared a Kanban with'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    $$SELECT id FROM public.profiles$$
  ),
  2,
  'D4: the shared Kanban makes the owner and the member visible to each other'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.profiles (id) VALUES ('33333333-3333-4333-8333-333333333333')$$
  )$q$,
  '42501',
  NULL,
  'D4: authenticated cannot insert into profiles'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$DELETE FROM public.profiles WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '42501',
  NULL,
  'D4: authenticated cannot delete from profiles'
);

-- D4 & D5: authenticated can update own name fields; DB sets updated_at and performed_by.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles
      SET first_name = 'Alice', middle_name = 'M', last_name = 'Smith'
      WHERE id = '11111111-1111-4111-8111-111111111111'
      RETURNING id$$
  ),
  1,
  'D4: authenticated can update own first_name, middle_name, and last_name'
);

SELECT results_eq(
  $$SELECT first_name, middle_name, last_name
    FROM public.profiles
    WHERE id = '11111111-1111-4111-8111-111111111111'$$,
  $$VALUES ('Alice'::text, 'M'::text, 'Smith'::text)$$,
  'D4: own profile name update persists'
);

SELECT is(
  (SELECT performed_by FROM public.profiles WHERE id = '11111111-1111-4111-8111-111111111111'),
  '11111111-1111-4111-8111-111111111111'::uuid,
  'D5: update sets performed_by to auth.uid()'
);

SELECT ok(
  (SELECT updated_at > created_at FROM public.profiles WHERE id = '11111111-1111-4111-8111-111111111111'),
  'D5: update advances updated_at'
);

-- D4: authenticated cannot update another user's row.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles
      SET first_name = 'Hacked'
      WHERE id = '22222222-2222-4222-8222-222222222222'
      RETURNING id$$
  ),
  0,
  'D4: authenticated cannot update another user profile row'
);

SELECT is(
  (SELECT first_name FROM public.profiles WHERE id = '22222222-2222-4222-8222-222222222222'),
  ''::text,
  'D4: another user profile row remains unchanged'
);

-- D4 & D5: authenticated cannot write ungranted columns.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET is_deleted = true WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '42501',
  NULL,
  'D4: authenticated cannot update ungranted column is_deleted'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET updated_at = '2000-01-01T00:00:00Z'::timestamptz WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '42501',
  NULL,
  'D4/D5: authenticated cannot update ungranted column updated_at'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET performed_by = '22222222-2222-4222-8222-222222222222'::uuid WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '42501',
  NULL,
  'D4/D5: authenticated cannot update ungranted column performed_by'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET created_at = '2000-01-01T00:00:00Z'::timestamptz WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '42501',
  NULL,
  'D4: authenticated cannot update ungranted column created_at'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET id = '33333333-3333-4333-8333-333333333333'::uuid WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '42501',
  NULL,
  'D4: authenticated cannot update ungranted column id'
);

-- D5: even if a privileged caller supplies updated_at and performed_by, trigger overwrites them.
UPDATE public.profiles
SET
  updated_at = '2000-01-01T00:00:00Z'::timestamptz,
  performed_by = '22222222-2222-4222-8222-222222222222'::uuid
WHERE id = '11111111-1111-4111-8111-111111111111';

SELECT ok(
  (
    SELECT performed_by IS NULL AND updated_at > '2000-01-01T00:00:00Z'::timestamptz
    FROM public.profiles
    WHERE id = '11111111-1111-4111-8111-111111111111'
  ),
  'D5: update trigger overwrites caller-supplied updated_at and performed_by'
);

-- D6: a name is short, also when it is written without the app.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET first_name = repeat('a', 61) WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '23514',
  NULL,
  'D6: first_name has at most 60 characters'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET middle_name = repeat('a', 61) WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '23514',
  NULL,
  'D6: middle_name has at most 60 characters'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET last_name = repeat('a', 61) WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  '23514',
  NULL,
  'D6: last_name has at most 60 characters'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.profiles SET first_name = repeat('a', 60) WHERE id = '11111111-1111-4111-8111-111111111111'$$
  )$q$,
  'D6: a name of 60 characters is accepted'
);

SELECT * FROM finish();

ROLLBACK;
