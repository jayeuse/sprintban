BEGIN;

SELECT plan(25);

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

CREATE FUNCTION pg_temp.value_as(target_role text, user_id uuid, query text)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
  result text;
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
  EXECUTE format('SELECT (%s)::text', query) INTO result;
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
  RETURN result;
EXCEPTION WHEN OTHERS THEN
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
  RAISE;
END;
$$;

-- Shows which row locks this transaction holds.
CREATE EXTENSION IF NOT EXISTS pgrowlocks WITH SCHEMA extensions;

INSERT INTO auth.users (id, email, email_confirmed_at)
VALUES
  ('71111111-1111-4111-8111-111111111111', 'owner@example.com', now()),
  ('72222222-2222-4222-8222-222222222222', 'editor@example.com', now()),
  ('73333333-3333-4333-8333-333333333333', 'invitee@example.com', now()),
  ('74444444-4444-4444-8444-444444444444', 'invitee2@example.com', now()),
  ('75555555-5555-4555-8555-555555555555', 'viewer@example.com', now()),
  ('76666666-6666-4666-8666-666666666666', 'notyet@example.com', now());

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES
  (
    '70000000-0000-4000-8000-000000000001',
    'Limit Kanban',
    '71111111-1111-4111-8111-111111111111'
  ),
  (
    '70000000-0000-4000-8000-000000000003',
    'Accept Limit Kanban',
    '71111111-1111-4111-8111-111111111111'
  );

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES (
  '70000000-0000-4000-8000-000000000002',
  '70000000-0000-4000-8000-000000000001',
  'Todo'
);

INSERT INTO public.kanban_members (kanban_id, user_id, access, can_invite)
VALUES
  (
    '70000000-0000-4000-8000-000000000001',
    '72222222-2222-4222-8222-222222222222',
    'edit',
    true
  ),
  (
    '70000000-0000-4000-8000-000000000001',
    '75555555-5555-4555-8555-555555555555',
    'view',
    false
  );

-- ---------------------------------------------------------------------------
-- S2-5: a bad address or level is 23514.
-- ---------------------------------------------------------------------------

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      NULL, 'view',
      false, false, false, false, false, false
    )$$)$q$,
  '23514', NULL, 'a null address is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      '   ', 'view',
      false, false, false, false, false, false
    )$$)$q$,
  '23514', NULL, 'a blank address is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'not-an-address', 'view',
      false, false, false, false, false, false
    )$$)$q$,
  '23514', NULL, 'an address without one @ is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      repeat('a', 249) || '@x.com', 'view',
      false, false, false, false, false, false
    )$$)$q$,
  '23514', NULL, 'an address over 254 characters is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'bad-level@example.com', NULL,
      false, false, false, false, false, false
    )$$)$q$,
  '23514', NULL, 'a null level is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'bad-level@example.com', 'owner',
      false, false, false, false, false, false
    )$$)$q$,
  '23514', NULL, 'an unknown level is refused'
);

-- ---------------------------------------------------------------------------
-- S2-5: SB010, one open invitation per address on a Kanban.
-- ---------------------------------------------------------------------------

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'invitee@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'the owner creates the first invitation for an address'
);

SELECT set_config(
  'test.first_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'invitee@example.com'),
  true
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      ' INVITEE@Example.com ', 'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB010', NULL, 'a second open invitation for the same address is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '72222222-2222-4222-8222-222222222222',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'invitee@example.com', 'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB010', NULL, 'the duplicate is refused for every inviter'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.cancel_invitation(
      current_setting('test.first_invitation')::uuid
    )$$)$q$,
  'the owner cancels the first invitation'
);

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'invitee@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'a cancelled invitation frees the address'
);

SELECT set_config(
  'test.recreated_invitation',
  (SELECT id::text FROM public.invitations
   WHERE email = 'invitee@example.com'
     AND cancelled_at IS NULL),
  true
);

-- ---------------------------------------------------------------------------
-- S2-5: a dead invitation counts for neither the duplicate nor the 20.
-- ---------------------------------------------------------------------------

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    '72222222-2222-4222-8222-222222222222',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'dead@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'the editor creates an invitation before removal'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.remove_member(
      '70000000-0000-4000-8000-000000000001',
      '72222222-2222-4222-8222-222222222222'
    )$$)$q$,
  'the owner removes the editor'
);

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'dead@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'the dead invitation does not block the same address'
);

-- ---------------------------------------------------------------------------
-- S2-5: SB011, 20 open invitations per Kanban.
-- ---------------------------------------------------------------------------

-- The Kanban has two open invitations: one for invitee@example.com and one
-- for dead@example.com. Add 18 directly to reach the limit.
INSERT INTO public.invitations (
  kanban_id, email, access, invited_by, expires_at, created_at
)
SELECT
  '70000000-0000-4000-8000-000000000001',
  'bulk' || n || '@example.com',
  'view',
  '71111111-1111-4111-8111-111111111111',
  now() + interval '7 days',
  now()
FROM generate_series(1, 18) AS n;

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'overflow@example.com',
      'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB011', NULL, 'a 21st open invitation is refused'
);

UPDATE public.invitations
SET expires_at = now() - interval '1 second'
WHERE email = 'bulk1@example.com';

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000001',
      'overflow@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'an expired invitation frees a slot under the 20'
);

-- S2-5: the create takes the Kanban row lock first, so a parallel call waits
-- and cannot pass the same count.
SELECT ok(
  EXISTS (
    SELECT 1
    FROM extensions.pgrowlocks('public.kanban') l
    JOIN public.kanban k ON k.ctid = l.locked_row
    WHERE k.id = '70000000-0000-4000-8000-000000000001'
      AND l.modes && ARRAY['For Update', 'Update']
  ),
  'creating an invitation locks the Kanban row'
);

-- ---------------------------------------------------------------------------
-- S2-5: SB012, 50 current members, on create and on accept.
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT
  gen_random_uuid(),
  'acceptmember' || n || '@example.com',
  now()
FROM generate_series(1, 49) AS n;

INSERT INTO public.kanban_members (kanban_id, user_id, access)
SELECT
  '70000000-0000-4000-8000-000000000003',
  p.id,
  'view'
FROM public.profiles p
JOIN auth.users u ON u.id = p.id
WHERE u.email LIKE 'acceptmember%@example.com';

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000003',
      'notyet@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'the owner invites while the Kanban has 49 members'
);

SELECT set_config(
  'test.notyet_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'notyet@example.com'),
  true
);

INSERT INTO auth.users (id, email, email_confirmed_at)
VALUES ('77777777-7777-4777-8777-777777777777', 'acceptmember50@example.com', now());

INSERT INTO public.kanban_members (kanban_id, user_id, access)
VALUES (
  '70000000-0000-4000-8000-000000000003',
  '77777777-7777-4777-8777-777777777777',
  'view'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '71111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      '70000000-0000-4000-8000-000000000003',
      'over-members@example.com',
      'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB012', NULL, 'the owner cannot invite a Kanban with 50 members'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '76666666-6666-4666-8666-666666666666',
    $$SELECT public.accept_invitation(
      current_setting('test.notyet_invitation')::uuid
    )$$)$q$,
  'SB012', NULL, 'accept is refused at 50 members'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '76666666-6666-4666-8666-666666666666',
    'SELECT id FROM public.my_invitations()'
  ),
  1,
  'the refused accept leaves the invitation open'
);

UPDATE public.kanban_members
SET removed_at = now()
WHERE kanban_id = '70000000-0000-4000-8000-000000000003'
  AND user_id = '77777777-7777-4777-8777-777777777777';

SELECT is(
  pg_temp.value_as(
    'authenticated',
    '76666666-6666-4666-8666-666666666666',
    $$SELECT public.accept_invitation(
      current_setting('test.notyet_invitation')::uuid
    )$$
  ),
  '70000000-0000-4000-8000-000000000003',
  'accept works once a member slot is free'
);

SELECT is(
  (SELECT removed_at IS NULL AND access = 'view'
   FROM public.kanban_members
   WHERE kanban_id = '70000000-0000-4000-8000-000000000003'
     AND user_id = '76666666-6666-4666-8666-666666666666'),
  true,
  'the new member gets the invited level'
);

-- S2-5: accept takes the Kanban row lock too.
SELECT ok(
  EXISTS (
    SELECT 1
    FROM extensions.pgrowlocks('public.kanban') l
    JOIN public.kanban b ON b.ctid = l.locked_row
    WHERE b.id = '70000000-0000-4000-8000-000000000003'
      AND l.modes && ARRAY['For Update', 'Update']
  ),
  'accepting an invitation locks the Kanban row'
);

-- ---------------------------------------------------------------------------
-- S2-5: an invitation that is not the caller's gives SB001.
-- ---------------------------------------------------------------------------

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '75555555-5555-4555-8555-555555555555',
    $$SELECT public.cancel_invitation(
      current_setting('test.recreated_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'a member who did not make the invitation cannot cancel it'
);

SELECT * FROM finish();

ROLLBACK;
