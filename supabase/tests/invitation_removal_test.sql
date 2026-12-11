BEGIN;

SELECT plan(27);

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

INSERT INTO auth.users (id, email, email_confirmed_at)
VALUES
  ('f1111111-1111-4111-8111-111111111111', 'owner@example.com', now()),
  ('f2222222-2222-4222-8222-222222222222', 'removed-maker@example.com', now()),
  ('f3333333-3333-4333-8333-333333333333', 'left-maker@example.com', now()),
  ('f4444444-4444-4444-8444-444444444444', 'removed-invitee@example.com', now()),
  ('f5555555-5555-4555-8555-555555555555', 'left-invitee@example.com', now()),
  ('f6666666-6666-4666-8666-666666666666', 'viewer@example.com', now());

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES (
  'f0000000-0000-4000-8000-000000000001',
  'Removal Kanban',
  'f1111111-1111-4111-8111-111111111111'
);

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES (
  'f0000000-0000-4000-8000-000000000002',
  'f0000000-0000-4000-8000-000000000001',
  'Todo'
);

INSERT INTO public.kanban_members (kanban_id, user_id, access, can_invite)
VALUES
  (
    'f0000000-0000-4000-8000-000000000001',
    'f2222222-2222-4222-8222-222222222222',
    'edit',
    true
  ),
  (
    'f0000000-0000-4000-8000-000000000001',
    'f3333333-3333-4333-8333-333333333333',
    'edit',
    true
  ),
  (
    'f0000000-0000-4000-8000-000000000001',
    'f6666666-6666-4666-8666-666666666666',
    'view',
    false
  );

SELECT pg_temp.run_as(
  'authenticated',
  'f1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_card(
    'f0000000-0000-4000-8000-000000000002', 'Before removal', '', 'task'
  )$$
);

-- Each member invites one person before losing access.
SELECT pg_temp.run_as(
  'authenticated',
  'f2222222-2222-4222-8222-222222222222',
  $$SELECT public.create_invitation(
    'f0000000-0000-4000-8000-000000000001',
    'removed-invitee@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT pg_temp.run_as(
  'authenticated',
  'f3333333-3333-4333-8333-333333333333',
  $$SELECT public.create_invitation(
    'f0000000-0000-4000-8000-000000000001',
    'left-invitee@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT set_config(
  'test.removed_invitation',
  (SELECT id::text FROM public.invitations
   WHERE email = 'removed-invitee@example.com'),
  true
);

SELECT set_config(
  'test.left_invitation',
  (SELECT id::text FROM public.invitations
   WHERE email = 'left-invitee@example.com'),
  true
);

-- AC-7: the owner removes the first inviter.
SELECT pg_temp.run_as(
  'authenticated',
  'f1111111-1111-4111-8111-111111111111',
  $$SELECT public.remove_member(
    'f0000000-0000-4000-8000-000000000001',
    'f2222222-2222-4222-8222-222222222222'
  )$$
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f2222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.kanban'
  ),
  0,
  'a removed member reads no Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f2222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.boards'
  ),
  0,
  'a removed member reads no board'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f2222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.cards'
  ),
  0,
  'a removed member reads no card'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f2222222-2222-4222-8222-222222222222',
    'SELECT user_id FROM public.kanban_members'
  ),
  0,
  'a removed member reads no member'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f2222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.invitations'
  ),
  0,
  'a removed member reads no invitation'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f2222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.member_log'
  ),
  0,
  'a removed member reads no member log'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f2222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card(
      'f0000000-0000-4000-8000-000000000002', 'After removal', '', 'task'
    )$$)$q$,
  'SB001', NULL, 'a removed member cannot write a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f2222222-2222-4222-8222-222222222222',
    $$SELECT public.create_invitation(
      'f0000000-0000-4000-8000-000000000001',
      'after-removal@example.com',
      'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB001', NULL, 'a removed member cannot invite again'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f2222222-2222-4222-8222-222222222222',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES ('f0000000-0000-4000-8000-000000000001', 'After removal')$$)$q$,
  'SB001', NULL, 'a removed member cannot write a board directly'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f1111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.invitations'
  ),
  2,
  'the owner still reads the removed member''s invitation'
);

-- The invitation made before the removal no longer works.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f4444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'an invitation from a removed member leaves the list'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f4444444-4444-4444-8444-444444444444',
    $$SELECT public.accept_invitation(
      current_setting('test.removed_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'an invitation from a removed member cannot be accepted'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f2222222-2222-4222-8222-222222222222',
    $$SELECT public.cancel_invitation(
      current_setting('test.removed_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'a removed inviter cannot cancel the invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f1111111-1111-4111-8111-111111111111',
    $$SELECT public.cancel_invitation(
      current_setting('test.removed_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'a closed invitation cannot be cancelled, even by the owner'
);

-- A dead invitation is not open, so the same address can be invited again.
SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    'f1111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      'f0000000-0000-4000-8000-000000000001',
      'removed-invitee@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'a dead invitation does not block a new one for the same address'
);

SELECT set_config(
  'test.replacement_invitation',
  (SELECT id::text FROM public.invitations
   WHERE email = 'removed-invitee@example.com'
     AND invited_by = 'f1111111-1111-4111-8111-111111111111'),
  true
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'f4444444-4444-4444-8444-444444444444',
    $$SELECT public.accept_invitation(
      current_setting('test.replacement_invitation')::uuid
    )$$
  ),
  'f0000000-0000-4000-8000-000000000001',
  'the invitee joins only through a new open invitation'
);

SELECT is(
  (SELECT removed_at IS NULL AND access = 'view'
   FROM public.kanban_members
   WHERE kanban_id = 'f0000000-0000-4000-8000-000000000001'
     AND user_id = 'f4444444-4444-4444-8444-444444444444'),
  true,
  'the accepted invitation gives the invited level'
);

-- AC-7: the second inviter leaves by their own call.
SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f3333333-3333-4333-8333-333333333333',
    $$SELECT public.leave_kanban('f0000000-0000-4000-8000-000000000001')$$)$q$,
  'a member leaves the Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f3333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.kanban'
  ),
  0,
  'a member who left reads no Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f3333333-3333-4333-8333-333333333333',
    'SELECT user_id FROM public.kanban_members'
  ),
  0,
  'a member who left reads no member'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f3333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.invitations'
  ),
  0,
  'a member who left reads no invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f3333333-3333-4333-8333-333333333333',
    $$SELECT public.create_card(
      'f0000000-0000-4000-8000-000000000002', 'After leaving', '', 'task'
    )$$)$q$,
  'SB001', NULL, 'a member who left cannot write a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f3333333-3333-4333-8333-333333333333',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES ('f0000000-0000-4000-8000-000000000001', 'After leaving')$$)$q$,
  'SB001', NULL, 'a member who left cannot write a board directly'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f5555555-5555-4555-8555-555555555555',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'an invitation from a member who left leaves the list'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f5555555-5555-4555-8555-555555555555',
    $$SELECT public.accept_invitation(
      current_setting('test.left_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'an invitation from a member who left cannot be accepted'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'f3333333-3333-4333-8333-333333333333',
    $$SELECT public.cancel_invitation(
      current_setting('test.left_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'a member who left cannot cancel the invitation'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'f1111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.invitations'
  ),
  3,
  'the owner reads every invitation, including the dead ones'
);

SELECT * FROM finish();

ROLLBACK;
