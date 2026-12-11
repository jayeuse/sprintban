BEGIN;

SELECT plan(37);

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

INSERT INTO auth.users (id, email)
VALUES
  ('11111111-1111-4111-8111-111111111111', 'owner@example.com'),
  ('22222222-2222-4222-8222-222222222222', 'editor@example.com'),
  ('33333333-3333-4333-8333-333333333333', 'viewer@example.com'),
  ('44444444-4444-4444-8444-444444444444', 'stranger@example.com');

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES (
  'aaaaaaaa-0000-4000-8000-000000000001',
  'Member Kanban',
  '11111111-1111-4111-8111-111111111111'
);

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES (
  'bbbbbbbb-0000-4000-8000-000000000001',
  'aaaaaaaa-0000-4000-8000-000000000001',
  'Todo'
);

INSERT INTO public.kanban_members (kanban_id, user_id, access)
VALUES
  (
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit'
  ),
  (
    'aaaaaaaa-0000-4000-8000-000000000001',
    '33333333-3333-4333-8333-333333333333',
    'view'
  );

SELECT pg_temp.run_as(
  'authenticated',
  '22222222-2222-4222-8222-222222222222',
  $$SELECT public.create_card(
    'bbbbbbbb-0000-4000-8000-000000000001', 'Own Card', '', 'task'
  )$$
);

SELECT is(
  (SELECT count(*)::integer FROM public.member_log),
  0,
  'the member log starts empty'
);

-- One change writes exactly one row.
SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', true, false, true, true, true, false
  )$$
);

SELECT results_eq(
  $$SELECT event_type, subject_id, performed_by,
      event_detail->'from'->>'can_delete_cards',
      event_detail->'to'->>'can_delete_cards',
      event_detail->'from'->>'removed_at',
      event_detail->'to'->>'removed_at'
    FROM public.member_log$$,
  $$VALUES (
    'access_changed'::text,
    '22222222-2222-4222-8222-222222222222'::uuid,
    '11111111-1111-4111-8111-111111111111'::uuid,
    'true'::text,
    'false'::text,
    NULL::text,
    NULL::text
  )$$,
  'an access change writes one row with from and to'
);

-- A call that changes nothing writes no row.
SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', true, false, true, true, true, false
  )$$
);

SELECT is(
  (SELECT count(*)::integer FROM public.member_log),
  1,
  'a no-op member change writes no row'
);

-- Escalation: a member changes neither their level, their switches, the owner,
-- nor the member tables and log directly.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_member(
      'aaaaaaaa-0000-4000-8000-000000000001',
      '22222222-2222-4222-8222-222222222222',
      'edit', true, true, true, true, true, true
    )$$)$q$,
  'SB008', NULL, 'a member cannot raise their own level or switches'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_member(
      'aaaaaaaa-0000-4000-8000-000000000001',
      '33333333-3333-4333-8333-333333333333',
      'edit', true, true, true, true, true, false
    )$$)$q$,
  'SB008', NULL, 'a member cannot change another member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.remove_member(
      'aaaaaaaa-0000-4000-8000-000000000001',
      '33333333-3333-4333-8333-333333333333'
    )$$)$q$,
  'SB008', NULL, 'a member cannot remove another member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$INSERT INTO public.kanban_members (kanban_id, user_id, access)
      VALUES (
        'aaaaaaaa-0000-4000-8000-000000000001',
        '22222222-2222-4222-8222-222222222222',
        'edit'
      )$$)$q$,
  '42501', NULL, 'a member cannot insert a member row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.kanban_members SET access = 'edit'$$)$q$,
  '42501', NULL, 'a member cannot update a member row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$DELETE FROM public.kanban_members$$)$q$,
  '42501', NULL, 'a member cannot delete a member row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$INSERT INTO public.member_log (kanban_id, subject_id, event_type, event_detail)
      VALUES (
        'aaaaaaaa-0000-4000-8000-000000000001',
        '22222222-2222-4222-8222-222222222222',
        'member_added',
        '{}'::jsonb
      )$$)$q$,
  '42501', NULL, 'a member cannot insert a member log row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.member_log SET event_type = 'member_left'$$)$q$,
  '42501', NULL, 'a member cannot update a member log row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$DELETE FROM public.member_log$$)$q$,
  '42501', NULL, 'a member cannot delete a member log row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.kanban SET owner_id = '22222222-2222-4222-8222-222222222222'
      WHERE id = 'aaaaaaaa-0000-4000-8000-000000000001'$$)$q$,
  '42501', NULL, 'a member cannot make themself the owner'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.cards SET created_by = '22222222-2222-4222-8222-222222222222'
      WHERE card_name = 'Own Card'$$)$q$,
  '42501', NULL, 'a member cannot write cards.created_by'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_member(
      'aaaaaaaa-0000-4000-8000-000000000001',
      '11111111-1111-4111-8111-111111111111',
      'edit', true, true, true, true, true, false
    )$$)$q$,
  'SB001', NULL, 'the owner has no member row to change'
);

SELECT throws_ok(
  $$INSERT INTO public.kanban_members (kanban_id, user_id, access)
    VALUES (
      'aaaaaaaa-0000-4000-8000-000000000001',
      '11111111-1111-4111-8111-111111111111',
      'edit'
    )$$,
  '23514', NULL, 'the owner cannot be stored as a member'
);

-- Access change to view, then removal.
SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'view', true, false, true, true, true, false
  )$$
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'access_changed'
     AND event_detail->'to'->>'access' = 'view'),
  1,
  'a level change writes one access_changed row with the new level'
);

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.remove_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222'
  )$$
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'member_removed'
     AND subject_id = '22222222-2222-4222-8222-222222222222'),
  1,
  'a removal writes one member_removed row'
);

SELECT ok(
  (
    SELECT event_detail->'from'->>'removed_at' IS NULL
      AND event_detail->'to'->>'removed_at' IS NOT NULL
    FROM public.member_log
    WHERE event_type = 'member_removed'
  ),
  'the removal row records from current to removed'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.kanban'
  ),
  0,
  'a removed member reads no Kanban at the next request'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    'SELECT user_id FROM public.kanban_members'
  ),
  0,
  'a removed member reads no members'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_member(
      'aaaaaaaa-0000-4000-8000-000000000001',
      '22222222-2222-4222-8222-222222222222',
      'edit', true, true, true, true, true, false
    )$$)$q$,
  'SB001', NULL, 'the owner cannot change a removed member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111',
    $$SELECT public.remove_member(
      'aaaaaaaa-0000-4000-8000-000000000001',
      '22222222-2222-4222-8222-222222222222'
    )$$)$q$,
  'SB001', NULL, 'the owner cannot remove an already removed member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.leave_kanban(
      'aaaaaaaa-0000-4000-8000-000000000001'
    )$$)$q$,
  'SB001', NULL, 'a removed member cannot leave again'
);

-- A member may leave; the owner may not.
SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.leave_kanban(
      'aaaaaaaa-0000-4000-8000-000000000001'
    )$$)$q$,
  'a member can leave a Kanban'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'member_left'
     AND subject_id = '33333333-3333-4333-8333-333333333333'
     AND performed_by = '33333333-3333-4333-8333-333333333333'),
  1,
  'leaving writes one member_left row performed by the member'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.kanban'
  ),
  0,
  'a member who left reads no Kanban at the next request'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111',
    $$SELECT public.leave_kanban(
      'aaaaaaaa-0000-4000-8000-000000000001'
    )$$)$q$,
  'SB008', NULL, 'the owner cannot leave their own Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.leave_kanban(
      'aaaaaaaa-0000-4000-8000-000000000001'
    )$$)$q$,
  'SB001', NULL, 'a member who already left cannot leave again'
);

-- Owner-only log reads.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.member_log'
  ),
  4,
  'the owner reads every member log row'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    'SELECT id FROM public.member_log'
  ),
  0,
  'a removed member reads no member log rows'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.member_log
   WHERE event_type = 'access_changed'),
  2,
  'the log has one row per access change'
);

-- The log is append-only for every role, including its owner.
SELECT throws_ok(
  $$UPDATE public.member_log SET event_type = 'member_left'$$,
  '42501', NULL, 'the table owner cannot update a member log row'
);

SELECT throws_ok(
  $$DELETE FROM public.member_log$$,
  '42501', NULL, 'the table owner cannot delete a member log row'
);

SELECT throws_ok(
  $$TRUNCATE public.member_log$$,
  '42501', NULL, 'the table owner cannot truncate the member log'
);

SELECT throws_ok(
  $$INSERT INTO public.member_log (kanban_id, subject_id, event_type, event_detail)
    VALUES (
      'aaaaaaaa-0000-4000-8000-000000000001',
      '22222222-2222-4222-8222-222222222222',
      'bogus',
      '{}'::jsonb
    )$$,
  '23514', NULL, 'the member log refuses an unknown event type'
);

-- A name stays visible to people who shared a Kanban in the past.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.profiles'
  ),
  3,
  'the owner still sees the names of members who were removed or left'
);

SELECT * FROM finish();

ROLLBACK;
