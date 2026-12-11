BEGIN;

SELECT plan(53);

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

-- One confirmed account per address. The invitation names a different,
-- unconfirmed address as well, to prove that a match alone is not enough.
INSERT INTO auth.users (id, email, email_confirmed_at)
VALUES
  ('c1111111-1111-4111-8111-111111111111', 'owner@example.com', now()),
  ('c2222222-2222-4222-8222-222222222222', 'editor@example.com', now()),
  ('c3333333-3333-4333-8333-333333333333', 'viewer@example.com', now()),
  ('c4444444-4444-4444-8444-444444444444', 'stranger@example.com', now()),
  ('c5555555-5555-4555-8555-555555555555', 'Invitee@Example.com', now()),
  ('c6666666-6666-4666-8666-666666666666', 'unconfirmed@example.com', NULL),
  ('c7777777-7777-4777-8777-777777777777', 'removed@example.com', now());

UPDATE public.profiles SET first_name = 'Ed', last_name = 'Editor'
WHERE id = 'c2222222-2222-4222-8222-222222222222';

UPDATE public.profiles SET first_name = 'Ivy', last_name = 'Invitee'
WHERE id = 'c5555555-5555-4555-8555-555555555555';

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES (
  'c0000000-0000-4000-8000-000000000001',
  'Invite Kanban',
  'c1111111-1111-4111-8111-111111111111'
);

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES (
  'c0000000-0000-4000-8000-000000000002',
  'c0000000-0000-4000-8000-000000000001',
  'Todo'
);

INSERT INTO public.kanban_members (
  kanban_id, user_id, access, can_invite, removed_at
)
VALUES
  (
    'c0000000-0000-4000-8000-000000000001',
    'c2222222-2222-4222-8222-222222222222',
    'edit',
    true,
    NULL
  ),
  (
    'c0000000-0000-4000-8000-000000000001',
    'c3333333-3333-4333-8333-333333333333',
    'view',
    false,
    NULL
  ),
  (
    'c0000000-0000-4000-8000-000000000001',
    'c7777777-7777-4777-8777-777777777777',
    'edit',
    true,
    now()
  );

-- The inviter member writes the invitation. The address arrives with spaces
-- and capitals; the stored row must be trimmed and lower case.
SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c2222222-2222-4222-8222-222222222222',
    $$SELECT public.create_invitation(
      'c0000000-0000-4000-8000-000000000001',
      '  Invitee@Example.COM ',
      'edit',
      true, true, true, true, true, false
    )$$)$q$,
  'a current member with can_invite creates an invitation'
);

SELECT set_config(
  'test.invitee_invitation',
  (SELECT id::text FROM public.invitations WHERE email = 'invitee@example.com'),
  true
);

-- The owner writes a second invitation for an address that has an account,
-- but not a confirmed one.
SELECT pg_temp.run_as(
  'authenticated',
  'c1111111-1111-4111-8111-111111111111',
  $$SELECT public.create_invitation(
    'c0000000-0000-4000-8000-000000000001',
    'unconfirmed@example.com',
    'view',
    false, false, false, false, false, false
  )$$
);

-- ---------------------------------------------------------------------------
-- AC-6: the row names the confirmed address, trimmed and lower case.
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT email FROM public.invitations
   WHERE id = current_setting('test.invitee_invitation')::uuid),
  'invitee@example.com',
  'the invitation stores the address trimmed and lower case'
);

SELECT is(
  (SELECT access FROM public.invitations
   WHERE id = current_setting('test.invitee_invitation')::uuid),
  'edit',
  'the invitation stores the chosen level'
);

SELECT is(
  (SELECT invited_by FROM public.invitations
   WHERE id = current_setting('test.invitee_invitation')::uuid),
  'c2222222-2222-4222-8222-222222222222'::uuid,
  'the invitation records the member who made it'
);

SELECT is(
  (SELECT expires_at - created_at FROM public.invitations
   WHERE id = current_setting('test.invitee_invitation')::uuid),
  interval '7 days',
  'the invitation expires 7 days after it is made'
);

-- The confirmed address, compared without case, sees it on their list.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT id FROM public.my_invitations()'
  ),
  1,
  'the confirmed address sees the invitation on their list'
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT kanban_name FROM public.my_invitations()'
  ),
  'Invite Kanban',
  'the list carries the Kanban name'
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT invited_by_name FROM public.my_invitations()'
  ),
  'Ed Editor',
  'the list carries the inviter name'
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT access FROM public.my_invitations()'
  ),
  'edit',
  'the list carries the offered level'
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT expires_at > now() FROM public.my_invitations()'
  ),
  'true',
  'the list carries a future expiry'
);

-- The invited person has no table access, whatever their list says.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT id FROM public.invitations'
  ),
  0,
  'the invited person reads no invitation row'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c1111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.invitations'
  ),
  2,
  'the owner reads every invitation of the Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c2222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.invitations'
  ),
  1,
  'a current member reads the invitations they made'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c3333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.invitations'
  ),
  0,
  'a member who made none reads no invitation'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c7777777-7777-4777-8777-777777777777',
    'SELECT id FROM public.invitations'
  ),
  0,
  'a removed member reads no invitation'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c4444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.invitations'
  ),
  0,
  'a stranger reads no invitation'
);

-- ---------------------------------------------------------------------------
-- AC-6: an unconfirmed address, another account, and anon get nothing.
-- ---------------------------------------------------------------------------

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c6666666-6666-4666-8666-666666666666',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'an unconfirmed address sees no invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c6666666-6666-4666-8666-666666666666',
    $$SELECT public.accept_invitation(current_setting('test.invitee_invitation')::uuid)$$)$q$,
  'SB001', NULL, 'an unconfirmed address cannot accept its invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c6666666-6666-4666-8666-666666666666',
    $$SELECT public.refuse_invitation(current_setting('test.invitee_invitation')::uuid)$$)$q$,
  'SB001', NULL, 'an unconfirmed address cannot refuse its invitation'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c6666666-6666-4666-8666-666666666666',
    'SELECT id FROM public.kanban'
  ),
  0,
  'an unconfirmed address reads no Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c4444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'another confirmed account sees no invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c4444444-4444-4444-8444-444444444444',
    $$SELECT public.accept_invitation(current_setting('test.invitee_invitation')::uuid)$$)$q$,
  'SB001', NULL, 'another confirmed account cannot accept the invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c4444444-4444-4444-8444-444444444444',
    $$SELECT public.refuse_invitation(current_setting('test.invitee_invitation')::uuid)$$)$q$,
  'SB001', NULL, 'another confirmed account cannot refuse the invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, 'SELECT id FROM public.my_invitations()')$q$,
  '42501', NULL, 'anon cannot list invitations'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, 'SELECT id FROM public.invitations')$q$,
  '42501', NULL, 'anon cannot read the invitation table'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL,
    $$SELECT public.accept_invitation(current_setting('test.invitee_invitation')::uuid)$$)$q$,
  '42501', NULL, 'anon cannot accept an invitation'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL,
    $$SELECT public.refuse_invitation(current_setting('test.invitee_invitation')::uuid)$$)$q$,
  '42501', NULL, 'anon cannot refuse an invitation'
);

-- ---------------------------------------------------------------------------
-- S2-6: nobody writes the table directly.
-- ---------------------------------------------------------------------------

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c1111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.invitations (kanban_id, email, access, invited_by)
      VALUES (
        'c0000000-0000-4000-8000-000000000001',
        'direct@example.com',
        'view',
        'c1111111-1111-4111-8111-111111111111'
      )$$)$q$,
  '42501', NULL, 'the owner cannot insert an invitation directly'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c1111111-1111-4111-8111-111111111111',
    $$UPDATE public.invitations SET access = 'view'$$)$q$,
  '42501', NULL, 'the owner cannot update an invitation directly'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c1111111-1111-4111-8111-111111111111',
    $$DELETE FROM public.invitations$$)$q$,
  '42501', NULL, 'the owner cannot delete an invitation directly'
);

SELECT ok(
  NOT has_table_privilege('authenticated', 'public.invitations', 'insert')
  AND NOT has_table_privilege('authenticated', 'public.invitations', 'update')
  AND NOT has_table_privilege('authenticated', 'public.invitations', 'delete'),
  'a signed-in person has no insert, update, or delete grant on invitations'
);

SELECT ok(
  NOT has_table_privilege('anon', 'public.invitations', 'select')
  AND NOT has_table_privilege('anon', 'public.invitations', 'insert')
  AND NOT has_table_privilege('anon', 'public.invitations', 'update')
  AND NOT has_table_privilege('anon', 'public.invitations', 'delete'),
  'anon has no grant on invitations'
);

SELECT ok(
  (SELECT relrowsecurity FROM pg_catalog.pg_class
   WHERE oid = 'public.invitations'::regclass),
  'invitations has row level security'
);

-- ---------------------------------------------------------------------------
-- AC-6: only accept gives access.
-- ---------------------------------------------------------------------------

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT id FROM public.kanban'
  ),
  0,
  'the invited person reads no Kanban before accepting'
);

SELECT is(
  pg_temp.value_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    $$SELECT public.accept_invitation(current_setting('test.invitee_invitation')::uuid)$$
  ),
  'c0000000-0000-4000-8000-000000000001',
  'accept returns the Kanban id'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT id FROM public.kanban'
  ),
  1,
  'the invited person reads the Kanban after accepting'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.kanban_members
   WHERE kanban_id = 'c0000000-0000-4000-8000-000000000001'
     AND user_id = 'c5555555-5555-4555-8555-555555555555'),
  1,
  'accept adds exactly the caller as a member'
);

SELECT is(
  (SELECT access FROM public.kanban_members
   WHERE kanban_id = 'c0000000-0000-4000-8000-000000000001'
     AND user_id = 'c5555555-5555-4555-8555-555555555555'),
  'edit',
  'accept gives the invited level'
);

SELECT is(
  (SELECT removed_at IS NULL
     AND can_change_others
     AND can_delete_cards
     AND can_move_done
     AND can_change_columns
     AND can_change_labels
     AND NOT can_invite
   FROM public.kanban_members
   WHERE kanban_id = 'c0000000-0000-4000-8000-000000000001'
     AND user_id = 'c5555555-5555-4555-8555-555555555555'),
  true,
  'accept gives the invited switches'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    'c5555555-5555-4555-8555-555555555555',
    'SELECT id FROM public.my_invitations()'
  ),
  0,
  'an accepted invitation leaves the list'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'c5555555-5555-4555-8555-555555555555',
    $$SELECT public.accept_invitation(current_setting('test.invitee_invitation')::uuid)$$)$q$,
  'SB001', NULL, 'an accepted invitation cannot be accepted again'
);

SELECT ok(
  (SELECT accepted_at IS NOT NULL FROM public.invitations
   WHERE id = current_setting('test.invitee_invitation')::uuid),
  'accept records the moment'
);

-- ---------------------------------------------------------------------------
-- S2-7: the log records the events and stays append-only.
-- ---------------------------------------------------------------------------

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'invitation_sent'
     AND subject_id IS NULL
     AND performed_by = 'c2222222-2222-4222-8222-222222222222'
     AND event_detail->>'email' = 'invitee@example.com'
     AND event_detail->>'access' = 'edit'),
  1,
  'sending writes one invitation_sent row with no account and the address and level'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'invitation_accepted'
     AND subject_id = 'c5555555-5555-4555-8555-555555555555'
     AND performed_by = 'c5555555-5555-4555-8555-555555555555'
     AND event_detail->>'email' = 'invitee@example.com'
     AND event_detail->>'access' = 'edit'),
  1,
  'accepting writes one invitation_accepted row for the confirmed account'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'member_added'
     AND subject_id = 'c5555555-5555-4555-8555-555555555555'
     AND event_detail->'from' = 'null'::jsonb
     AND event_detail->'to'->>'access' = 'edit'
     AND event_detail->'to'->>'removed_at' IS NULL),
  1,
  'accepting a new member also writes member_added with the new level'
);

SELECT is(
  (SELECT attnotnull FROM pg_catalog.pg_attribute
   WHERE attrelid = 'public.member_log'::regclass
     AND attname = 'subject_id'),
  false,
  'member_log.subject_id may be empty'
);

SELECT throws_ok(
  $$UPDATE public.member_log SET event_type = 'member_left'$$,
  '42501', NULL, 'the log refuses an update after the invitation events'
);

SELECT throws_ok(
  $$DELETE FROM public.member_log$$,
  '42501', NULL, 'the log refuses a delete after the invitation events'
);

-- ---------------------------------------------------------------------------
-- S2-6: security definer, empty search_path, no public or anon execute.
-- ---------------------------------------------------------------------------

SELECT ok(
  bool_and(p.prosecdef),
  'the invitation functions are security definer'
)
FROM pg_catalog.pg_proc p
WHERE p.oid IN (
  'public.create_invitation(uuid, text, text, boolean, boolean, boolean, boolean, boolean, boolean)'::regprocedure,
  'public.my_invitations()'::regprocedure,
  'public.accept_invitation(uuid)'::regprocedure,
  'public.refuse_invitation(uuid)'::regprocedure,
  'public.cancel_invitation(uuid)'::regprocedure
);

SELECT ok(
  bool_and(
    p.proconfig IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM unnest(p.proconfig) AS c(val)
      WHERE c.val IN ('search_path=', 'search_path=""')
    )
  ),
  'the invitation functions set search_path to empty'
)
FROM pg_catalog.pg_proc p
WHERE p.oid IN (
  'public.create_invitation(uuid, text, text, boolean, boolean, boolean, boolean, boolean, boolean)'::regprocedure,
  'public.my_invitations()'::regprocedure,
  'public.accept_invitation(uuid)'::regprocedure,
  'public.refuse_invitation(uuid)'::regprocedure,
  'public.cancel_invitation(uuid)'::regprocedure
);

SELECT ok(
  bool_and(NOT has_function_privilege('anon', p.oid, 'execute')),
  'anon cannot execute any invitation function'
)
FROM pg_catalog.pg_proc p
WHERE p.oid IN (
  'public.create_invitation(uuid, text, text, boolean, boolean, boolean, boolean, boolean, boolean)'::regprocedure,
  'public.my_invitations()'::regprocedure,
  'public.accept_invitation(uuid)'::regprocedure,
  'public.refuse_invitation(uuid)'::regprocedure,
  'public.cancel_invitation(uuid)'::regprocedure
);

SELECT ok(
  bool_and(has_function_privilege('authenticated', p.oid, 'execute')),
  'a signed-in person can execute every invitation function'
)
FROM pg_catalog.pg_proc p
WHERE p.oid IN (
  'public.create_invitation(uuid, text, text, boolean, boolean, boolean, boolean, boolean, boolean)'::regprocedure,
  'public.my_invitations()'::regprocedure,
  'public.accept_invitation(uuid)'::regprocedure,
  'public.refuse_invitation(uuid)'::regprocedure,
  'public.cancel_invitation(uuid)'::regprocedure
);

SELECT ok(
  bool_and(
    NOT EXISTS (
      SELECT 1
      FROM aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) AS a
      WHERE a.grantee = 0
        AND a.privilege_type = 'EXECUTE'
    )
  ),
  'no invitation function grants execute to public'
)
FROM pg_catalog.pg_proc p
WHERE p.oid IN (
  'public.create_invitation(uuid, text, text, boolean, boolean, boolean, boolean, boolean, boolean)'::regprocedure,
  'public.my_invitations()'::regprocedure,
  'public.accept_invitation(uuid)'::regprocedure,
  'public.refuse_invitation(uuid)'::regprocedure,
  'public.cancel_invitation(uuid)'::regprocedure
);

SELECT * FROM finish();

ROLLBACK;
