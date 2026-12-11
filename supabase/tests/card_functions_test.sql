BEGIN;

SELECT plan(101);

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

-- Runs one expression as a role and returns its text form, for function results.
CREATE FUNCTION pg_temp.text_as(target_role text, user_id uuid, expression text)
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
  EXECUTE pg_catalog.format('SELECT (%s)::text', expression) INTO result;
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
  RETURN result;
EXCEPTION WHEN OTHERS THEN
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
  RAISE;
END;
$$;

INSERT INTO auth.users (id, email)
VALUES
  ('11111111-1111-4111-8111-111111111111', 'user-a@example.com'),
  ('22222222-2222-4222-8222-222222222222', 'user-b@example.com');

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'Kanban One', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'Kanban Two', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'Kanban Deleted', '11111111-1111-4111-8111-111111111111');

-- Seat user B so the deleted-user case has a real editor.
INSERT INTO public.kanban_members (kanban_id, user_id, access)
VALUES (
  'aaaaaaaa-0000-4000-8000-000000000001',
  '22222222-2222-4222-8222-222222222222',
  'edit'
);

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board One'),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Two'),
  ('bbbbbbbb-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Three'),
  ('bbbbbbbb-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000002', 'Other Board'),
  ('bbbbbbbb-0000-4000-8000-000000000005', 'aaaaaaaa-0000-4000-8000-000000000001', 'Deleted Board'),
  ('bbbbbbbb-0000-4000-8000-000000000006', 'aaaaaaaa-0000-4000-8000-000000000003', 'Deleted Kanban Board'),
  ('bbbbbbbb-0000-4000-8000-000000000007', 'aaaaaaaa-0000-4000-8000-000000000001', 'Create Board'),
  ('bbbbbbbb-0000-4000-8000-000000000008', 'aaaaaaaa-0000-4000-8000-000000000001', 'Delete Board'),
  ('bbbbbbbb-0000-4000-8000-000000000009', 'aaaaaaaa-0000-4000-8000-000000000001', 'User Board');

INSERT INTO public.cards (id, board_id, card_name, position)
VALUES
  ('cccccccc-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000001', 'Card A1', 1000),
  ('cccccccc-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000001', 'Card A2', 2000),
  ('cccccccc-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-000000000001', 'Card A3', 3000),
  ('cccccccc-0000-4000-8000-000000000004', 'bbbbbbbb-0000-4000-8000-000000000001', 'Card A4', 4000),
  ('cccccccc-0000-4000-8000-000000000011', 'bbbbbbbb-0000-4000-8000-000000000002', 'Card B1', 1000),
  ('cccccccc-0000-4000-8000-000000000012', 'bbbbbbbb-0000-4000-8000-000000000002', 'Card B2', 2000),
  ('cccccccc-0000-4000-8000-000000000021', 'bbbbbbbb-0000-4000-8000-000000000003', 'Card C1', 1000),
  ('cccccccc-0000-4000-8000-000000000022', 'bbbbbbbb-0000-4000-8000-000000000003', 'Card C2', 1001),
  ('cccccccc-0000-4000-8000-000000000023', 'bbbbbbbb-0000-4000-8000-000000000003', 'Card C3', 3000),
  ('cccccccc-0000-4000-8000-000000000031', 'bbbbbbbb-0000-4000-8000-000000000005', 'Card D1', 1000),
  ('cccccccc-0000-4000-8000-000000000041', 'bbbbbbbb-0000-4000-8000-000000000006', 'Card E1', 1000),
  ('cccccccc-0000-4000-8000-000000000051', 'bbbbbbbb-0000-4000-8000-000000000007', 'Card F1', 1000),
  ('cccccccc-0000-4000-8000-000000000052', 'bbbbbbbb-0000-4000-8000-000000000007', 'Card F2', 2000);

UPDATE public.boards
SET is_deleted = true
WHERE id = 'bbbbbbbb-0000-4000-8000-000000000005';

UPDATE public.kanban
SET is_deleted = true
WHERE id = 'aaaaaaaa-0000-4000-8000-000000000003';

-- C-7: create_card goes last, starts at version 1, and refuses bad parents.
CREATE TEMP TABLE created_card_id AS
SELECT pg_temp.text_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $expr$public.create_card('bbbbbbbb-0000-4000-8000-000000000007'::uuid, 'Created Last', 'hello')$expr$
)::uuid AS id;

SELECT is(
  (SELECT id FROM created_card_id),
  (SELECT id FROM public.cards WHERE card_name = 'Created Last'),
  'C-7: create_card returns the new card id'
);

SELECT is(
  (SELECT position FROM public.cards WHERE card_name = 'Created Last'),
  3000,
  'C-7: create_card puts the new card last'
);

SELECT is(
  (SELECT version FROM public.cards WHERE card_name = 'Created Last'),
  1,
  'C-7: a new card starts at version 1'
);

SELECT is(
  (SELECT performed_by FROM public.cards WHERE card_name = 'Created Last'),
  '11111111-1111-4111-8111-111111111111'::uuid,
  'C-7: create_card records the signed-in user'
);

SELECT is(
  (SELECT description FROM public.cards WHERE card_name = 'Created Last'),
  'hello',
  'C-7: create_card stores the description'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('cccccccc-0000-4000-8000-000000000999'::uuid, 'Missing Board', '')$$
  )$q$,
  'SB001',
  NULL,
  'C-7: create_card refuses a missing board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000005'::uuid, 'Deleted Board', '')$$
  )$q$,
  'SB001',
  NULL,
  'C-7: create_card refuses a deleted board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000006'::uuid, 'Deleted Kanban', '')$$
  )$q$,
  'SB001',
  NULL,
  'C-7: create_card refuses a board under a deleted Kanban'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000008'::uuid, 'Delete Me', '')$$
  )$q$,
  'C-7: create_card adds a card to an empty board'
);

SELECT is(
  (SELECT position FROM public.cards WHERE card_name = 'Delete Me'),
  1000,
  'C-7: the first card on a board gets position 1000'
);

-- C-9: names and descriptions are checked for create and update.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000007'::uuid, '', '')$$
  )$q$,
  '23514',
  NULL,
  'C-9: create_card refuses an empty name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000007'::uuid, '   ', '')$$
  )$q$,
  '23514',
  NULL,
  'C-9: create_card refuses a space-only name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000007'::uuid, repeat('a', 201), '')$$
  )$q$,
  '23514',
  NULL,
  'C-9: create_card refuses a name longer than 200 characters'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000007'::uuid, 'Long Description', repeat('x', 10001))$$
  )$q$,
  '23514',
  NULL,
  'C-9: create_card refuses a description longer than 10000 characters'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, '', '')$$
  )$q$,
  '23514',
  NULL,
  'C-9: update_card refuses an empty name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, '   ', '')$$
  )$q$,
  '23514',
  NULL,
  'C-9: update_card refuses a space-only name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, repeat('a', 201), '')$$
  )$q$,
  '23514',
  NULL,
  'C-9: update_card refuses a name longer than 200 characters'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, 'Card A1', repeat('x', 10001))$$
  )$q$,
  '23514',
  NULL,
  'C-9: update_card refuses a description longer than 10000 characters'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, NULL::text, '')$$
  )$q$,
  '23502',
  NULL,
  'C-9: update_card refuses a null name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, 'Card A1', NULL::text)$$
  )$q$,
  '23502',
  NULL,
  'C-9: update_card refuses a null description'
);

SELECT ok(
  (SELECT card_name = 'Card A1'
      AND description = ''
      AND version = 1
      AND performed_by IS NULL
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000001'::uuid)
  AND (
    SELECT count(*) = 0
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid
  ),
  'C-9: refused names and descriptions change neither the card nor events'
);

-- C-3: each create, edit, and move writes one event; no-ops and delete write none.
SELECT is(
  (
    SELECT count(*)::integer
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Created Last')
  ),
  1,
  'C-3: create_card writes exactly one event'
);

SELECT results_eq(
  $$SELECT event_type, performed_by, event_detail
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Created Last')$$,
  $$VALUES (
    'created'::text,
    '11111111-1111-4111-8111-111111111111'::uuid,
    '{"card_name":"Created Last","board_id":"bbbbbbbb-0000-4000-8000-000000000007","board_name":"Create Board","card_type":"task","card_type_name":"Task"}'::jsonb
  )$$,
  'C-3: the created event has the contract type, detail, and performer'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, 'Card A1 Renamed', 'New description')$expr$
  )::integer,
  2,
  'C-3: update_card returns the new version'
);

SELECT ok(
  (SELECT card_name = 'Card A1 Renamed'
      AND description = 'New description'
      AND version = 2
      AND performed_by = '11111111-1111-4111-8111-111111111111'::uuid
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000001'::uuid),
  'C-3: update_card stores the name, description, version, and performer'
);

SELECT is(
  (
    SELECT count(*)::integer
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid
  ),
  1,
  'C-3: update_card writes exactly one event'
);

SELECT results_eq(
  $$SELECT event_type, performed_by, event_detail
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid$$,
  $$VALUES (
    'edited'::text,
    '11111111-1111-4111-8111-111111111111'::uuid,
    '{"changes":{"card_name":{"from":"Card A1","to":"Card A1 Renamed"},"description":{"from":"","to":"New description"}}}'::jsonb
  )$$,
  'C-3: the edited event records both changed fields and the performer'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 2, 'Card A1 Final', 'New description')$expr$
  )::integer,
  3,
  'C-3: a name-only edit returns the new version'
);

SELECT is(
  (
    SELECT count(*)::integer
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid
  ),
  2,
  'C-3: a name-only edit adds one event'
);

SELECT is(
  (
    SELECT count(*)::integer
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid
      AND event_detail = '{"changes":{"card_name":{"from":"Card A1 Renamed","to":"Card A1 Final"}}}'::jsonb
  ),
  1,
  'C-3: an edit records only the fields that changed'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 3, 'Card A1 Final', 'New description')$expr$
  )::integer,
  3,
  'C-3: a no-op edit returns the current version'
);

SELECT ok(
  (SELECT version = 3 AND card_name = 'Card A1 Final'
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000001'::uuid)
  AND (
    SELECT count(*) = 2
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid
  ),
  'C-3: a no-op edit keeps the version and writes no event'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.move_card('cccccccc-0000-4000-8000-000000000001'::uuid, 3, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'cccccccc-0000-4000-8000-000000000004'::uuid)$expr$
  )::integer,
  4,
  'C-3: move_card returns the new version'
);

SELECT ok(
  (SELECT board_id = 'bbbbbbbb-0000-4000-8000-000000000001'::uuid
      AND version = 4
      AND performed_by = '11111111-1111-4111-8111-111111111111'::uuid
      AND position > (
        SELECT position
        FROM public.cards
        WHERE id = 'cccccccc-0000-4000-8000-000000000004'::uuid
      )
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000001'::uuid),
  'C-3: move_card stores the board, position, version, and performer'
);

SELECT is(
  (
    SELECT count(*)::integer
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid
  ),
  3,
  'C-3: move_card writes exactly one event'
);

SELECT results_eq(
  $$SELECT event_type, performed_by, event_detail
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid
      AND event_type = 'moved'$$,
  $$VALUES (
    'moved'::text,
    '11111111-1111-4111-8111-111111111111'::uuid,
    '{"from_board_id":"bbbbbbbb-0000-4000-8000-000000000001","from_board_name":"Board One","to_board_id":"bbbbbbbb-0000-4000-8000-000000000001","to_board_name":"Board One"}'::jsonb
  )$$,
  'C-3: the moved event has the contract type, detail, and performer'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.move_card('cccccccc-0000-4000-8000-000000000001'::uuid, 4, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'cccccccc-0000-4000-8000-000000000004'::uuid)$expr$
  )::integer,
  4,
  'C-3: a no-op move returns the current version'
);

SELECT ok(
  (SELECT version = 4 AND position = 5000
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000001'::uuid)
  AND (
    SELECT count(*) = 3
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'::uuid
  ),
  'C-3: a no-op move keeps the version and writes no event'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_card(
      (SELECT id FROM public.cards WHERE card_name = 'Delete Me')
    )$$
  )$q$,
  'C-3: delete_card soft deletes a card'
);

SELECT ok(
  (SELECT is_deleted = true AND version = 1
   FROM public.cards
   WHERE card_name = 'Delete Me')
  AND (
    SELECT count(*) = 1
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Delete Me')
  ),
  'C-3: delete_card keeps the version and writes no event'
);

-- C-8: a board can be deleted after its only card is deleted.
SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_board('bbbbbbbb-0000-4000-8000-000000000008'::uuid)$$
  )$q$,
  'C-8: delete_board succeeds after delete_card'
);

SELECT is(
  (SELECT is_deleted FROM public.boards WHERE id = 'bbbbbbbb-0000-4000-8000-000000000008'::uuid),
  true,
  'C-8: the board is soft deleted'
);

-- C-5: stale versions raise SB003 and change nothing.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000002'::uuid, 0, 'Card A2', '')$$
  )$q$,
  'SB003',
  NULL,
  'C-5: a stale update_card version raises SB003 before the no-op check'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000002'::uuid, 0, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, NULL)$$
  )$q$,
  'SB003',
  NULL,
  'C-5: a stale move_card version raises SB003 before the no-op check'
);

SELECT ok(
  (SELECT card_name = 'Card A2'
      AND description = ''
      AND version = 1
      AND board_id = 'bbbbbbbb-0000-4000-8000-000000000001'::uuid
      AND position = 2000
      AND performed_by IS NULL
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000002'::uuid)
  AND (
    SELECT count(*) = 0
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000002'::uuid
  ),
  'C-5: stale versions change neither the card nor events'
);

-- C-6: move_card within and across boards, first/middle/last, and renumber.
SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.move_card('cccccccc-0000-4000-8000-000000000003'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, NULL)$expr$
  )::integer,
  2,
  'C-6: move_card first returns the new version'
);

SELECT is(
  (
    SELECT string_agg(card_name, ',' ORDER BY position, id)
    FROM public.cards
    WHERE board_id = 'bbbbbbbb-0000-4000-8000-000000000001'::uuid
      AND is_deleted = false
  ),
  'Card A3,Card A2,Card A4,Card A1 Final',
  'C-6: move_card with p_after_id null puts the card first'
);

SELECT results_eq(
  $$SELECT
      (SELECT count(*)::integer
       FROM public.events
       WHERE card_id = 'cccccccc-0000-4000-8000-000000000003'::uuid),
      event_type,
      performed_by,
      event_detail
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000003'::uuid$$,
  $$VALUES (
    1,
    'moved'::text,
    '11111111-1111-4111-8111-111111111111'::uuid,
    '{"from_board_id":"bbbbbbbb-0000-4000-8000-000000000001","from_board_name":"Board One","to_board_id":"bbbbbbbb-0000-4000-8000-000000000001","to_board_name":"Board One"}'::jsonb
  )$$,
  'C-6: a within-board move records the source and target board'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.move_card('cccccccc-0000-4000-8000-000000000003'::uuid, 2, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'cccccccc-0000-4000-8000-000000000004'::uuid)$expr$
  )::integer,
  3,
  'C-6: move_card middle returns the new version'
);

SELECT is(
  (
    SELECT string_agg(card_name, ',' ORDER BY position, id)
    FROM public.cards
    WHERE board_id = 'bbbbbbbb-0000-4000-8000-000000000001'::uuid
      AND is_deleted = false
  ),
  'Card A2,Card A4,Card A3,Card A1 Final',
  'C-6: move_card after a middle card puts the card in the middle'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.move_card('cccccccc-0000-4000-8000-000000000003'::uuid, 3, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'cccccccc-0000-4000-8000-000000000001'::uuid)$expr$
  )::integer,
  4,
  'C-6: move_card last returns the new version'
);

SELECT is(
  (
    SELECT string_agg(card_name, ',' ORDER BY position, id)
    FROM public.cards
    WHERE board_id = 'bbbbbbbb-0000-4000-8000-000000000001'::uuid
      AND is_deleted = false
  ),
  'Card A2,Card A4,Card A1 Final,Card A3',
  'C-6: move_card after the last card puts the card last'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.move_card('cccccccc-0000-4000-8000-000000000003'::uuid, 4, 'bbbbbbbb-0000-4000-8000-000000000002'::uuid, 'cccccccc-0000-4000-8000-000000000011'::uuid)$expr$
  )::integer,
  5,
  'C-6: move_card across boards returns the new version'
);

SELECT ok(
  (SELECT board_id = 'bbbbbbbb-0000-4000-8000-000000000002'::uuid
      AND version = 5
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000003'::uuid)
  AND (
    SELECT string_agg(card_name, ',' ORDER BY position, id)
    FROM public.cards
    WHERE board_id = 'bbbbbbbb-0000-4000-8000-000000000002'::uuid
      AND is_deleted = false
  ) = 'Card B1,Card A3,Card B2',
  'C-6: move_card moves a card to a board of the same Kanban'
);

SELECT results_eq(
  $$SELECT
      (SELECT count(*)::integer
       FROM public.events
       WHERE card_id = 'cccccccc-0000-4000-8000-000000000003'::uuid),
      event_detail
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000003'::uuid
      AND event_detail->>'to_board_id' = 'bbbbbbbb-0000-4000-8000-000000000002'$$,
  $$VALUES (
    4,
    '{"from_board_id":"bbbbbbbb-0000-4000-8000-000000000001","from_board_name":"Board One","to_board_id":"bbbbbbbb-0000-4000-8000-000000000002","to_board_name":"Board Two"}'::jsonb
  )$$,
  'C-6: the cross-board move records both board names'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.move_card('cccccccc-0000-4000-8000-000000000003'::uuid, 5, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, NULL)$expr$
  )::integer,
  6,
  'C-6: move_card back across boards returns the new version'
);

SELECT is(
  (
    SELECT string_agg(card_name, ',' ORDER BY position, id)
    FROM public.cards
    WHERE board_id = 'bbbbbbbb-0000-4000-8000-000000000001'::uuid
      AND is_deleted = false
  ),
  'Card A3,Card A2,Card A4,Card A1 Final',
  'C-6: the card is first in its original board again'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.move_card('cccccccc-0000-4000-8000-000000000023'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000003'::uuid, 'cccccccc-0000-4000-8000-000000000021'::uuid)$expr$
  )::integer,
  2,
  'C-6: move_card between cards with no integer gap returns the new version'
);

SELECT results_eq(
  $$SELECT card_name, position
    FROM public.cards
    WHERE board_id = 'bbbbbbbb-0000-4000-8000-000000000003'::uuid
      AND is_deleted = false
    ORDER BY position, id$$,
  $$VALUES
    ('Card C1'::text, 1000),
    ('Card C3'::text, 1500),
    ('Card C2'::text, 2000)$$,
  'C-6: move_card renumbers the target board and places the card'
);

SELECT ok(
  (SELECT version = 1
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000021'::uuid)
  AND (SELECT version = 1
       FROM public.cards
       WHERE id = 'cccccccc-0000-4000-8000-000000000022'::uuid)
  AND (
    SELECT count(*) = 0
    FROM public.events
    WHERE card_id IN (
      'cccccccc-0000-4000-8000-000000000021'::uuid,
      'cccccccc-0000-4000-8000-000000000022'::uuid
    )
  )
  AND (
    SELECT count(*) = 1
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000023'::uuid
  ),
  'C-6: renumbering changes no version and writes no event for the renumbered cards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000004'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000004'::uuid, NULL)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a board of another Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000004'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'cccccccc-0000-4000-8000-000000000011'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses p_after_id on another board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000004'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'cccccccc-0000-4000-8000-000000000004'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses p_after_id equal to the card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_card('cccccccc-0000-4000-8000-000000000022'::uuid)$$
  )$q$,
  'C-6: the card used for the deleted-card checks is deleted'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_card('cccccccc-0000-4000-8000-000000000022'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: delete_card refuses an already deleted card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000022'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000003'::uuid, NULL)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a deleted card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000999'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, NULL)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a missing card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000031'::uuid, 1, 'Card D1', '')$$
  )$q$,
  'SB001',
  NULL,
  'C-6: update_card refuses a card on a deleted board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000031'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, NULL)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a card on a deleted board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000004'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000005'::uuid, NULL)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a deleted target board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000004'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000999'::uuid, NULL)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a missing target board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000041'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, NULL)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a card under a deleted Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000004'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000003'::uuid, 'cccccccc-0000-4000-8000-000000000022'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a deleted p_after_id card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000004'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000003'::uuid, 'cccccccc-0000-4000-8000-000000000999'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'C-6: move_card refuses a missing p_after_id card'
);

SELECT ok(
  (SELECT board_id = 'bbbbbbbb-0000-4000-8000-000000000001'::uuid
      AND version = 1
      AND card_name = 'Card A4'
   FROM public.cards
   WHERE id = 'cccccccc-0000-4000-8000-000000000004'::uuid)
  AND (
    SELECT count(*) = 0
    FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000004'::uuid
  ),
  'C-6: refused moves change neither the card nor events'
);

-- C-10: deleting a user keeps events and card versions.
SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000009'::uuid, 'User Card', '')$$
  )$q$,
  'C-10: the second user creates a card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_card(
      (SELECT id FROM public.cards WHERE card_name = 'User Card'),
      1,
      'User Card Edited',
      ''
    )$$
  )$q$,
  'C-10: the second user edits the card'
);

SELECT ok(
  (SELECT version = 2
      AND performed_by = '22222222-2222-4222-8222-222222222222'::uuid
   FROM public.cards
   WHERE card_name = 'User Card Edited')
  AND (
    SELECT count(*) = 2
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'User Card Edited')
  ),
  'C-10: the card has version 2 and two events before the user is deleted'
);

SELECT lives_ok(
  $$DELETE FROM auth.users
    WHERE id = '22222222-2222-4222-8222-222222222222'::uuid$$,
  'C-10: the auth user can be deleted'
);

SELECT ok(
  (SELECT version = 2
      AND performed_by IS NULL
      AND card_name = 'User Card Edited'
   FROM public.cards
   WHERE card_name = 'User Card Edited'),
  'C-10: deleting the user keeps the card version and clears performed_by'
);

SELECT results_eq(
  $$SELECT
      count(*)::integer,
      (count(*) FILTER (
        WHERE performed_by = '22222222-2222-4222-8222-222222222222'::uuid
      ))::integer
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'User Card Edited')$$,
  $$VALUES (2, 2)$$,
  'C-10: deleting the user keeps both events and their performed_by'
);

-- Card types.
INSERT INTO public.boards (id, kanban_id, board_name)
VALUES ('bbbbbbbb-0000-4000-8000-000000000010', 'aaaaaaaa-0000-4000-8000-000000000001', 'Type Board');

SELECT col_not_null('public', 'cards', 'card_type', 'A1: card_type is not null');

SELECT col_default_is('public', 'cards', 'card_type', 'task'::text, 'A1: card_type defaults to task');

SELECT is(
  (SELECT card_type FROM public.cards WHERE id = 'cccccccc-0000-4000-8000-000000000002'::uuid),
  'task',
  'A1: a row written without a type is a task'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000010'::uuid, 'Typed Card', '', 'bug')$$
  )$q$,
  'A2: create_card accepts a card type'
);

SELECT is(
  (SELECT card_type FROM public.cards WHERE card_name = 'Typed Card'),
  'bug',
  'A2: create_card stores the card type'
);

SELECT is(
  (
    SELECT event_detail->>'card_type'
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Typed Card')
      AND event_type = 'created'
  ),
  'bug',
  'A5: the created event holds the card type'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card(p_board_id => 'bbbbbbbb-0000-4000-8000-000000000010'::uuid, p_card_name => 'Untyped Card')$$
  )$q$,
  'A2: the call without a type still works'
);

SELECT results_eq(
  $$SELECT c.card_type, e.event_detail->>'card_type'
    FROM public.cards c
    JOIN public.events e ON e.card_id = c.id
    WHERE c.card_name = 'Untyped Card'$$,
  $$VALUES ('task'::text, 'task'::text)$$,
  'A2, A5: a card created without a type is a task, also in its event'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.update_card(p_card_id => (SELECT id FROM public.cards WHERE card_name = 'Typed Card'), p_version => 1, p_card_name => 'Typed Card', p_description => 'edited')$expr$
  )::integer,
  2,
  'A3: update_card without a type still works'
);

SELECT ok(
  (SELECT card_type = 'bug' FROM public.cards WHERE card_name = 'Typed Card')
  AND (
    SELECT count(*) = 1
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Typed Card')
      AND event_detail = '{"changes":{"description":{"from":"","to":"edited"}}}'::jsonb
  ),
  'A3: an update without a type keeps the type and records no type change'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.update_card((SELECT id FROM public.cards WHERE card_name = 'Typed Card'), 2, 'Typed Card', 'edited', 'story')$expr$
  )::integer,
  3,
  'A4: a change of type alone bumps the version'
);

SELECT ok(
  (SELECT card_type = 'story' AND version = 3
   FROM public.cards
   WHERE card_name = 'Typed Card')
  AND (
    SELECT count(*) = 1
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Typed Card')
      AND event_type = 'edited'
      AND event_detail = '{"changes":{"card_type":{"from":"bug","to":"story","from_name":"Bug","to_name":"Story"}}}'::jsonb
  ),
  'A4: a change of type alone writes one edited event with from and to'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.update_card((SELECT id FROM public.cards WHERE card_name = 'Typed Card'), 3, 'Typed Card', 'edited', 'story')$expr$
  )::integer,
  3,
  'A4: the same type is a no-op'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.update_card((SELECT id FROM public.cards WHERE card_name = 'Typed Card'), 3, 'Typed Card', 'edited', NULL)$expr$
  )::integer,
  3,
  'A3: a null type keeps the current type'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$public.update_card((SELECT id FROM public.cards WHERE card_name = 'Typed Card'), 3, 'Typed Card', 'edited', 'chore')$expr$
  )::integer,
  4,
  'A4: a card can become a chore'
);

SELECT is(
  (
    SELECT count(*)::integer
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Typed Card')
  ),
  4,
  'A4: no-op type edits write no event'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000010'::uuid, 'Bad Type', '', 'epic')$$
  )$q$,
  '23514',
  NULL,
  'A6: create_card refuses an unknown type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000010'::uuid, 'Bad Type', '', NULL)$$
  )$q$,
  '23502',
  NULL,
  'A6: create_card refuses a null type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.update_card((SELECT id FROM public.cards WHERE card_name = 'Typed Card'), 4, 'Changed Name', 'edited', 'epic')$$
  )$q$,
  '23514',
  NULL,
  'A6: update_card refuses an unknown type'
);

SELECT ok(
  (SELECT card_type = 'chore' AND version = 4
   FROM public.cards
   WHERE card_name = 'Typed Card')
  AND (
    SELECT count(*) = 4
    FROM public.events
    WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Typed Card')
  )
  AND (
    SELECT count(*) = 0
    FROM public.cards
    WHERE card_name IN ('Bad Type', 'Changed Name')
  ),
  'A6: refused types change neither cards nor events'
);

SELECT * FROM finish();

ROLLBACK;
