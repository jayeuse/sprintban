BEGIN;

SELECT plan(7);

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
  ('e1111111-1111-4111-8111-111111111111', 'owner-r@example.com', now()),
  ('e2222222-2222-4222-8222-222222222222', 'removed@example.com', now()),
  ('e3333333-3333-4333-8333-333333333333', 'leaver@example.com', now());

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES (
  'e0000000-0000-4000-8000-000000000001',
  'Review Kanban',
  'e1111111-1111-4111-8111-111111111111'
);

INSERT INTO public.kanban_members (kanban_id, user_id, access)
VALUES
  ('e0000000-0000-4000-8000-000000000001', 'e2222222-2222-4222-8222-222222222222', 'edit'),
  ('e0000000-0000-4000-8000-000000000001', 'e3333333-3333-4333-8333-333333333333', 'edit');

-- The owner invites two people who are already members, and one who is not.
SELECT pg_temp.run_as(
  'authenticated',
  'e1111111-1111-4111-8111-111111111111',
  format(
    $$SELECT public.create_invitation(
      'e0000000-0000-4000-8000-000000000001', %L, 'edit',
      true, true, true, true, true, false
    )$$,
    address
  )
)
FROM unnest(ARRAY[
  'removed@example.com', 'leaver@example.com', 'other@example.com'
]) AS address;

SELECT set_config(
  'test.removed_pending',
  (SELECT id::text FROM public.invitations WHERE email = 'removed@example.com'),
  true
);

SELECT pg_temp.run_as(
  'authenticated',
  'e1111111-1111-4111-8111-111111111111',
  $$SELECT public.remove_member(
    'e0000000-0000-4000-8000-000000000001',
    'e2222222-2222-4222-8222-222222222222'
  )$$
);

SELECT pg_temp.run_as(
  'authenticated',
  'e3333333-3333-4333-8333-333333333333',
  $$SELECT public.leave_kanban('e0000000-0000-4000-8000-000000000001')$$
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'e2222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'removal cancels the invitation to the removed address'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'e2222222-2222-4222-8222-222222222222',
    $$SELECT public.accept_invitation(
      current_setting('test.removed_pending')::uuid
    )$$)$q$,
  'SB001', NULL, 'a removed member cannot come back with an older invitation'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'e3333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'leaving cancels the invitation to the same address'
);

SELECT is(
  (SELECT count(*)::integer FROM public.member_log
   WHERE kanban_id = 'e0000000-0000-4000-8000-000000000001'
     AND event_type = 'invitation_cancelled'),
  2,
  'each cancelled invitation is logged'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'e1111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.invitations'
  ),
  1,
  'the invitation to another address stays open'
);

-- A removed inviter who comes back must not reopen what they sent before.
INSERT INTO auth.users (id, email, email_confirmed_at)
VALUES
  ('e4444444-4444-4444-8444-444444444444', 'maker@example.com', now()),
  ('e5555555-5555-4555-8555-555555555555', 'friend@example.com', now());

INSERT INTO public.kanban_members (kanban_id, user_id, access, can_invite)
VALUES ('e0000000-0000-4000-8000-000000000001', 'e4444444-4444-4444-8444-444444444444', 'edit', true);

SELECT pg_temp.run_as(
  'authenticated',
  'e4444444-4444-4444-8444-444444444444',
  $$SELECT public.create_invitation(
    'e0000000-0000-4000-8000-000000000001', 'friend@example.com', 'edit',
    true, true, true, true, true, true
  )$$
);

SELECT set_config(
  'test.friend_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'friend@example.com'),
  true
);

SELECT pg_temp.run_as(
  'authenticated',
  'e1111111-1111-4111-8111-111111111111',
  $$SELECT public.remove_member(
    'e0000000-0000-4000-8000-000000000001',
    'e4444444-4444-4444-8444-444444444444'
  )$$
);

SELECT pg_temp.run_as(
  'authenticated',
  'e1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_invitation(
    'e0000000-0000-4000-8000-000000000001', 'maker@example.com', 'edit',
    true, true, true, true, true, true
  )$$
);

SELECT set_config(
  'test.return_invitation',
  (SELECT id::text FROM public.invitations
   WHERE email = 'maker@example.com' AND cancelled_at IS NULL),
  true
);

SELECT pg_temp.run_as(
  'authenticated',
  'e4444444-4444-4444-8444-444444444444',
  $$SELECT public.accept_invitation(
    current_setting('test.return_invitation')::uuid
  )$$
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'e5555555-5555-4555-8555-555555555555',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'a returning member does not reopen an older invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'e5555555-5555-4555-8555-555555555555',
    $$SELECT public.accept_invitation(
      current_setting('test.friend_invitation')::uuid
    )$$)$q$,
  'SB001', NULL, 'an invitation made before a removal never works again'
);

SELECT * FROM finish();

ROLLBACK;
