BEGIN;

SELECT plan(51);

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

-- One confirmed account per address. A few of them exist only to try one
-- refused or closed invitation.
INSERT INTO auth.users (id, email, email_confirmed_at)
VALUES
  ('d1111111-1111-4111-8111-111111111111', 'owner@example.com', now()),
  ('d2222222-2222-4222-8222-222222222222', 'editor@example.com', now()),
  ('d3333333-3333-4333-8333-333333333333', 'editor2@example.com', now()),
  ('d4444444-4444-4444-8444-444444444444', 'viewer@example.com', now()),
  ('d5555555-5555-4555-8555-555555555555', 'stranger@example.com', now()),
  ('d6666666-6666-4666-8666-666666666666', 'invitee@example.com', now()),
  ('d7777777-7777-4777-8777-777777777777', 'invitee2@example.com', now()),
  ('d8888888-8888-4888-8888-888888888888', 'expired@example.com', now()),
  ('d9999999-9999-4999-8999-999999999999', 'cancelled@example.com', now()),
  ('daaaaaaa-1111-4111-8111-111111111111', 'inviter-cancel@example.com', now()),
  ('dbbbbbbb-1111-4111-8111-111111111111', 'refused@example.com', now()),
  ('dccccccc-1111-4111-8111-111111111111', 'level-drop@example.com', now()),
  ('dddddddd-1111-4111-8111-111111111111', 'no-invite-right@example.com', now()),
  ('deeeeeee-1111-4111-8111-111111111111', 'switch-drop@example.com', now()),
  ('dfffffff-1111-4111-8111-111111111111', 'editor-no-invite@example.com', now()),
  ('e0111111-1111-4111-8111-111111111111', 'removed@example.com', now());

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES (
  'd0000000-0000-4000-8000-000000000001',
  'Function Kanban',
  'd1111111-1111-4111-8111-111111111111'
);

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES (
  'd0000000-0000-4000-8000-000000000002',
  'd0000000-0000-4000-8000-000000000001',
  'Todo'
);

-- editor2 misses one switch. editor-no-invite has edit but cannot invite.
-- The viewer has can_invite on, which must still be useless without edit.
INSERT INTO public.kanban_members (
  kanban_id, user_id, access, can_change_others, can_invite, removed_at
)
VALUES
  (
    'd0000000-0000-4000-8000-000000000001',
    'd2222222-2222-4222-8222-222222222222',
    'edit',
    true,
    true,
    NULL
  ),
  (
    'd0000000-0000-4000-8000-000000000001',
    'd3333333-3333-4333-8333-333333333333',
    'edit',
    false,
    true,
    NULL
  ),
  (
    'd0000000-0000-4000-8000-000000000001',
    'd4444444-4444-4444-8444-444444444444',
    'view',
    true,
    true,
    NULL
  ),
  (
    'd0000000-0000-4000-8000-000000000001',
    'd7777777-7777-4777-8777-777777777777',
    'view',
    false,
    false,
    NULL
  ),
  (
    'd0000000-0000-4000-8000-000000000001',
    'dfffffff-1111-4111-8111-111111111111',
    'edit',
    true,
    false,
    NULL
  ),
  (
    'd0000000-0000-4000-8000-000000000001',
    'e0111111-1111-4111-8111-111111111111',
    'edit',
    true,
    true,
    now()
  );

-- ---------------------------------------------------------------------------
-- S2-3: who may invite, and how high.
-- ---------------------------------------------------------------------------

-- The owner and a member give the same answer for a registered and an unknown
-- address: a new id, no lookup, no member row.
SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    'd1111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'unknown@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'the owner creates an invitation for an unknown address'
);

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    'd2222222-2222-4222-8222-222222222222',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'invitee@example.com',
      'edit',
      true, true, true, true, true, false
    )$$
  )),
  36,
  'a current member with edit and can_invite creates an invitation for a registered address'
);

-- The invited person cannot read the table, so the id comes from the test
-- owner and is passed in, as the app would pass it from the list.
SELECT set_config(
  'test.main_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'invitee@example.com'),
  true
);

SELECT is(
  (SELECT count(*)::integer FROM public.kanban_members
   WHERE user_id = 'd6666666-6666-4666-8666-666666666666'),
  0,
  'creating an invitation for a registered address adds no member'
);

SELECT is(
  (SELECT count(*)::integer FROM public.kanban_members),
  6,
  'creating invitations never changes the member count'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'dfffffff-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'no-invite@example.com',
      'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB008', NULL, 'edit without can_invite cannot invite'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'd4444444-4444-4444-8444-444444444444',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'viewer-invite@example.com',
      'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB008', NULL, 'a viewer cannot invite, even with can_invite on'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'd5555555-5555-4555-8555-555555555555',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'stranger-invite@example.com',
      'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB001', NULL, 'a stranger cannot invite'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'e0111111-1111-4111-8111-111111111111',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'removed-invite@example.com',
      'view',
      false, false, false, false, false, false
    )$$)$q$,
  'SB001', NULL, 'a removed member cannot invite'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'd5555555-5555-4555-8555-555555555555',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'not-an-address',
      'owner',
      false, false, false, false, false, false
    )$$)$q$,
  'SB001', NULL, 'a stranger gets not found before a bad address or level'
);

-- editor2 has can_change_others off.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'd3333333-3333-4333-8333-333333333333',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'ceiling1@example.com',
      'edit',
      true, true, true, true, true, false
    )$$)$q$,
  'SB008', NULL, 'a member cannot give a switch they do not have'
);

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    'd3333333-3333-4333-8333-333333333333',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'ceiling2@example.com',
      'edit',
      false, true, true, true, true, false
    )$$
  )),
  36,
  'a member may give a switch turned off, below their own'
);

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    'd3333333-3333-4333-8333-333333333333',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'ceiling3@example.com',
      'edit',
      false, true, true, true, true, true
    )$$
  )),
  36,
  'a member may pass on can_invite when they hold it'
);

SELECT is(
  char_length(pg_temp.value_as(
    'authenticated',
    'd3333333-3333-4333-8333-333333333333',
    $$SELECT public.create_invitation(
      'd0000000-0000-4000-8000-000000000001',
      'ceiling4@example.com',
      'view',
      false, false, false, false, false, false
    )$$
  )),
  36,
  'a member may give the lower level'
);

SELECT is(
  (SELECT count(*)::integer FROM public.invitations),
  5,
  'the five allowed calls write five invitations'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.invitations
   WHERE email IN ('unknown@example.com', 'invitee@example.com')
     AND invited_by IS NOT NULL),
  2,
  'both the known and the unknown address get the same row'
);

-- ---------------------------------------------------------------------------
-- S2-4: open, expired, cancelled, refused, accepted.
-- ---------------------------------------------------------------------------

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'd6666666-6666-4666-8666-666666666666',
    'SELECT id FROM public.my_invitations()'
  ),
  1,
  'an open invitation is on the list'
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'd6666666-6666-4666-8666-666666666666',
    $$SELECT public.accept_invitation(
      current_setting('test.main_invitation')::uuid
    )$$
  ),
  'd0000000-0000-4000-8000-000000000001',
  'accept returns the Kanban id'
);

SELECT is(
  (SELECT access FROM public.kanban_members
   WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
     AND user_id = 'd6666666-6666-4666-8666-666666666666'),
  'edit',
  'accept gives the invited level'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'd6666666-6666-4666-8666-666666666666',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'an accepted invitation leaves the list'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'd6666666-6666-4666-8666-666666666666',
    $$SELECT public.accept_invitation(
      current_setting('test.main_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'an accepted invitation cannot be accepted again'
);

-- Expired: the clock cannot be moved, so the row is dated in the past.
SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'expired@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT set_config(
  'test.expired_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'expired@example.com'),
  true
);

UPDATE public.invitations
SET expires_at = now() - interval '1 second'
WHERE email = 'expired@example.com';

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'd8888888-8888-4888-8888-888888888888',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'an expired invitation is not on the list'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'd8888888-8888-4888-8888-888888888888',
    $$SELECT public.accept_invitation(
      current_setting('test.expired_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'an expired invitation cannot be accepted'
);

-- Cancelled by the owner.
SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'cancelled@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT set_config(
  'test.cancelled_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'cancelled@example.com'),
  true
);

SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.cancel_invitation(
    current_setting('test.cancelled_invitation')::uuid
  )$$
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'd9999999-9999-4999-8999-999999999999',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'a cancelled invitation is not on the list'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'd9999999-9999-4999-8999-999999999999',
    $$SELECT public.accept_invitation(
      current_setting('test.cancelled_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'a cancelled invitation cannot be accepted'
);

-- Cancelled by the inviter while a current member.
SELECT pg_temp.run_as(
  'authenticated',
  'd2222222-2222-4222-8222-222222222222',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'inviter-cancel@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT set_config(
  'test.inviter_cancel_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'inviter-cancel@example.com'),
  true
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'd2222222-2222-4222-8222-222222222222',
    $$SELECT public.cancel_invitation(
      current_setting('test.inviter_cancel_invitation')::uuid
    )$$)$q$,
  'the inviter cancels their own invitation while a current member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'daaaaaaa-1111-4111-8111-111111111111',
    $$SELECT public.accept_invitation(
      current_setting('test.inviter_cancel_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'an invitation cancelled by its inviter cannot be accepted'
);

-- Refused.
SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'refused@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT set_config(
  'test.refused_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'refused@example.com'),
  true
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'dbbbbbbb-1111-4111-8111-111111111111',
    $$SELECT public.refuse_invitation(
      current_setting('test.refused_invitation')::uuid
    )$$)$q$,
  'the confirmed address refuses its invitation'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'dbbbbbbb-1111-4111-8111-111111111111',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'a refused invitation is not on the list'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'dbbbbbbb-1111-4111-8111-111111111111',
    $$SELECT public.accept_invitation(
      current_setting('test.refused_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'a refused invitation cannot be accepted'
);

SELECT is(
  (SELECT count(*)::integer FROM public.kanban_members
   WHERE user_id = 'dbbbbbbb-1111-4111-8111-111111111111'),
  0,
  'refusing gives no access'
);

-- ---------------------------------------------------------------------------
-- S2-4: the inviter must still be able to give it.
-- ---------------------------------------------------------------------------

-- A current editor invites a viewer, then loses edit.
SELECT pg_temp.run_as(
  'authenticated',
  'd2222222-2222-4222-8222-222222222222',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'level-drop@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT set_config(
  'test.level_drop_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'level-drop@example.com'),
  true
);

SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'd0000000-0000-4000-8000-000000000001',
    'd2222222-2222-4222-8222-222222222222',
    'view', true, true, true, true, true, true
  )$$
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'dccccccc-1111-4111-8111-111111111111',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'a demoted inviter closes the invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'dccccccc-1111-4111-8111-111111111111',
    $$SELECT public.accept_invitation(
      current_setting('test.level_drop_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'an invitation from a demoted member cannot be accepted'
);

-- A closed invitation stays closed when the inviter gets the level back.
SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'd0000000-0000-4000-8000-000000000001',
    'd2222222-2222-4222-8222-222222222222',
    'edit', true, true, true, true, true, true
  )$$
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'dccccccc-1111-4111-8111-111111111111',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'a restored inviter does not open the old invitation again'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'dccccccc-1111-4111-8111-111111111111',
    $$SELECT public.accept_invitation(
      current_setting('test.level_drop_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'the old invitation cannot be accepted after the level returns'
);

-- Turning can_invite off closes the invitations that member made.
SELECT pg_temp.run_as(
  'authenticated',
  'd2222222-2222-4222-8222-222222222222',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'no-invite-right@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

UPDATE public.kanban_members
SET can_invite = false
WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
  AND user_id = 'd2222222-2222-4222-8222-222222222222';

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'dddddddd-1111-4111-8111-111111111111',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'an inviter without can_invite closes the invitation'
);

UPDATE public.kanban_members
SET can_invite = true
WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
  AND user_id = 'd2222222-2222-4222-8222-222222222222';

-- Turning a granted switch off closes the invitation that grants it.
SELECT pg_temp.run_as(
  'authenticated',
  'd2222222-2222-4222-8222-222222222222',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'switch-drop@example.com',
    'edit',
    true, true, true, true, true, false
  )$$
);

UPDATE public.kanban_members
SET can_change_others = false
WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
  AND user_id = 'd2222222-2222-4222-8222-222222222222';

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'deeeeeee-1111-4111-8111-111111111111',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'an inviter who lost a granted switch closes the invitation'
);

UPDATE public.kanban_members
SET can_change_others = true
WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
  AND user_id = 'd2222222-2222-4222-8222-222222222222';

-- ---------------------------------------------------------------------------
-- S2-4: accept never changes a current member or the owner.
-- ---------------------------------------------------------------------------

SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'invitee2@example.com',
    'edit',
    true, true, true, true, true, true
  )$$
);

SELECT set_config(
  'test.invitee2_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'invitee2@example.com'),
  true
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'd7777777-7777-4777-8777-777777777777',
    $$SELECT public.accept_invitation(
      current_setting('test.invitee2_invitation')::uuid
    )$$
  ),
  'd0000000-0000-4000-8000-000000000001',
  'a current member accepts an invitation'
);

SELECT is(
  (SELECT access FROM public.kanban_members
   WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
     AND user_id = 'd7777777-7777-4777-8777-777777777777'),
  'view',
  'accept keeps the current level'
);

SELECT is(
  (SELECT can_change_others FROM public.kanban_members
   WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
     AND user_id = 'd7777777-7777-4777-8777-777777777777'),
  false,
  'accept keeps the current switches'
);

SELECT is(
  (SELECT count(*)::integer FROM public.member_log
   WHERE event_type = 'member_added'
     AND subject_id = 'd7777777-7777-4777-8777-777777777777'),
  0,
  'accepting as a current member writes no member_added'
);

SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'owner@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT set_config(
  'test.owner_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'owner@example.com'),
  true
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'd1111111-1111-4111-8111-111111111111',
    $$SELECT public.accept_invitation(
      current_setting('test.owner_invitation')::uuid
    )$$
  ),
  'd0000000-0000-4000-8000-000000000001',
  'the owner accepts an invitation to their own Kanban'
);

SELECT is(
  (SELECT count(*)::integer FROM public.kanban_members
   WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
     AND user_id = 'd1111111-1111-4111-8111-111111111111'),
  0,
  'accept never stores the owner as a member'
);

SELECT is(
  (SELECT count(*)::integer FROM public.member_log
   WHERE event_type = 'member_added'
     AND subject_id = 'd1111111-1111-4111-8111-111111111111'),
  0,
  'accepting as the owner writes no member_added'
);

-- ---------------------------------------------------------------------------
-- S2-4: a removed member comes back with the new level.
-- ---------------------------------------------------------------------------

SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.remove_member(
    'd0000000-0000-4000-8000-000000000001',
    'd6666666-6666-4666-8666-666666666666'
  )$$
);

SELECT is(
  (SELECT removed_at IS NOT NULL FROM public.kanban_members
   WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
     AND user_id = 'd6666666-6666-4666-8666-666666666666'),
  true,
  'the owner removes the member'
);

SELECT pg_temp.run_as(
  'authenticated',
  'd1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_invitation(
    'd0000000-0000-4000-8000-000000000001',
    'invitee@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

SELECT set_config(
  'test.restore_invitation',
  (SELECT id::text FROM public.invitations
   WHERE email = 'invitee@example.com'
     AND accepted_at IS NULL
     AND refused_at IS NULL
     AND cancelled_at IS NULL),
  true
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'd6666666-6666-4666-8666-666666666666',
    $$SELECT public.accept_invitation(
      current_setting('test.restore_invitation')::uuid
    )$$
  ),
  'd0000000-0000-4000-8000-000000000001',
  'a removed member accepts a new invitation'
);

SELECT is(
  (SELECT removed_at IS NULL AND access = 'view' AND NOT can_invite
   FROM public.kanban_members
   WHERE kanban_id = 'd0000000-0000-4000-8000-000000000001'
     AND user_id = 'd6666666-6666-4666-8666-666666666666'),
  true,
  'accept brings the removed member back with the new level'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'member_added'
     AND subject_id = 'd6666666-6666-4666-8666-666666666666'
     AND event_detail->'from'->>'removed_at' IS NOT NULL
     AND event_detail->'to'->>'access' = 'view'),
  1,
  'restoring a member writes member_added from removed to current'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'd6666666-6666-4666-8666-666666666666',
    'SELECT id FROM public.kanban'
  ),
  1,
  'the restored member reads the Kanban again'
);

-- ---------------------------------------------------------------------------
-- S2-7: the log carries the refused and cancelled events.
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'invitation_refused'
     AND subject_id = 'dbbbbbbb-1111-4111-8111-111111111111'
     AND performed_by = 'dbbbbbbb-1111-4111-8111-111111111111'
     AND event_detail->>'email' = 'refused@example.com'
     AND event_detail->>'access' = 'view'),
  1,
  'refusing writes one invitation_refused row with the address and level'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'invitation_cancelled'
     AND subject_id IS NULL
     AND event_detail->>'access' = 'view'
     AND performed_by IN (
       'd1111111-1111-4111-8111-111111111111',
       'd2222222-2222-4222-8222-222222222222'
     )),
  3,
  'cancelling writes one invitation_cancelled row with no account'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'invitation_sent'
     AND subject_id IS NOT NULL),
  0,
  'sending never names an account'
);

SELECT * FROM finish();

ROLLBACK;
