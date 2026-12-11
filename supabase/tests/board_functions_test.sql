BEGIN;

SELECT plan(27);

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

INSERT INTO auth.users (id, email)
VALUES ('11111111-1111-4111-8111-111111111111', 'user-a@example.com');

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'Kanban One', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'Kanban Two', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'Kanban Three', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000004', 'Kanban Four', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000005', 'Kanban Five', '11111111-1111-4111-8111-111111111111');

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board One'),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Two'),
  ('bbbbbbbb-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Three'),
  ('bbbbbbbb-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000002', 'Board Four'),
  ('bbbbbbbb-0000-4000-8000-000000000005', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Five'),
  ('bbbbbbbb-0000-4000-8000-000000000006', 'aaaaaaaa-0000-4000-8000-000000000003', 'Board Six');

UPDATE public.boards SET is_deleted = true WHERE id = 'bbbbbbbb-0000-4000-8000-000000000005';
UPDATE public.kanban SET is_deleted = true WHERE id = 'aaaaaaaa-0000-4000-8000-000000000003';

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES
  ('dddddddd-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000004', 'Delete Empty'),
  ('dddddddd-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000004', 'Delete With Card'),
  ('dddddddd-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000004', 'Delete With Deleted Card'),
  ('dddddddd-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000004', 'Delete Already Deleted'),
  ('dddddddd-0000-4000-8000-000000000005', 'aaaaaaaa-0000-4000-8000-000000000005', 'Delete Under Deleted Kanban');

INSERT INTO public.cards (board_id, card_name, position)
VALUES
  ('dddddddd-0000-4000-8000-000000000002', 'Live Card', 1000),
  ('dddddddd-0000-4000-8000-000000000003', 'Deleted Card', 1000);

UPDATE public.cards SET is_deleted = true WHERE card_name = 'Deleted Card';
UPDATE public.boards SET is_deleted = true WHERE id = 'dddddddd-0000-4000-8000-000000000004';
UPDATE public.kanban SET is_deleted = true WHERE id = 'aaaaaaaa-0000-4000-8000-000000000005';

-- DB-4: move_board to first, middle, and last.
SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board('bbbbbbbb-0000-4000-8000-000000000003'::uuid)$$
  )$q$,
  'DB-4: move_board puts a board first when p_after_id is null'
);

SELECT is(
  (
    SELECT string_agg(board_name, ',' ORDER BY position, id)
    FROM public.boards
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'
      AND is_deleted = false
  ),
  'Board Three,Board One,Board Two',
  'DB-4: the moved board is first'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board(
      'bbbbbbbb-0000-4000-8000-000000000003'::uuid,
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid
    )$$
  )$q$,
  'DB-4: move_board puts a board after another board'
);

SELECT is(
  (
    SELECT string_agg(board_name, ',' ORDER BY position, id)
    FROM public.boards
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'
      AND is_deleted = false
  ),
  'Board One,Board Three,Board Two',
  'DB-4: the moved board sits in the middle'
);

SELECT ok(
  (
    SELECT b3.position > b1.position AND b3.position < b2.position
    FROM public.boards b1
    CROSS JOIN public.boards b2
    CROSS JOIN public.boards b3
    WHERE b1.id = 'bbbbbbbb-0000-4000-8000-000000000001'
      AND b2.id = 'bbbbbbbb-0000-4000-8000-000000000002'
      AND b3.id = 'bbbbbbbb-0000-4000-8000-000000000003'
  ),
  'DB-4: the middle position is between its neighbours'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board(
      'bbbbbbbb-0000-4000-8000-000000000003'::uuid,
      'bbbbbbbb-0000-4000-8000-000000000002'::uuid
    )$$
  )$q$,
  'DB-4: move_board puts a board last'
);

SELECT is(
  (
    SELECT string_agg(board_name, ',' ORDER BY position, id)
    FROM public.boards
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'
      AND is_deleted = false
  ),
  'Board One,Board Two,Board Three',
  'DB-4: the moved board is last'
);

-- No integer gap left: positions 1000 and 1001 force a renumber.
UPDATE public.boards SET position = 1000 WHERE id = 'bbbbbbbb-0000-4000-8000-000000000001';
UPDATE public.boards SET position = 1001 WHERE id = 'bbbbbbbb-0000-4000-8000-000000000002';
UPDATE public.boards SET position = 3000 WHERE id = 'bbbbbbbb-0000-4000-8000-000000000003';

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board(
      'bbbbbbbb-0000-4000-8000-000000000003'::uuid,
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid
    )$$
  )$q$,
  'DB-4: move_board succeeds when no integer gap is left'
);

SELECT results_eq(
  $$SELECT board_name, position
    FROM public.boards
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'
      AND is_deleted = false
    ORDER BY position, id$$,
  $$VALUES ('Board One'::text, 1000), ('Board Three'::text, 1500), ('Board Two'::text, 2000)$$,
  'DB-4: renumber assigns 1000, 2000 and then places the board'
);

SELECT is(
  (
    SELECT string_agg(board_name, ',' ORDER BY position, id)
    FROM public.boards
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'
      AND is_deleted = false
  ),
  'Board One,Board Three,Board Two',
  'DB-4: renumber keeps the requested order'
);

-- DB-4: every invalid reference raises SB001.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board(
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid,
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid
    )$$
  )$q$,
  'SB001',
  NULL,
  'DB-4: move_board refuses p_after_id equal to the board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board(
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid,
      'bbbbbbbb-0000-4000-8000-000000000004'::uuid
    )$$
  )$q$,
  'SB001',
  NULL,
  'DB-4: move_board refuses p_after_id on another kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board(
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid,
      'bbbbbbbb-0000-4000-8000-000000000005'::uuid
    )$$
  )$q$,
  'SB001',
  NULL,
  'DB-4: move_board refuses a deleted p_after_id'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board(
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid,
      'cccccccc-0000-4000-8000-000000000001'::uuid
    )$$
  )$q$,
  'SB001',
  NULL,
  'DB-4: move_board refuses a missing p_after_id'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board('cccccccc-0000-4000-8000-000000000001'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'DB-4: move_board refuses a missing board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board('bbbbbbbb-0000-4000-8000-000000000005'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'DB-4: move_board refuses a deleted board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.move_board('bbbbbbbb-0000-4000-8000-000000000006'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'DB-4: move_board refuses a board of a deleted kanban'
);

SELECT is(
  (
    SELECT string_agg(board_name, ',' ORDER BY position, id)
    FROM public.boards
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'
      AND is_deleted = false
  ),
  'Board One,Board Three,Board Two',
  'DB-4: refused moves leave the order unchanged'
);

-- DB-5: delete_board.
SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_board('dddddddd-0000-4000-8000-000000000001'::uuid)$$
  )$q$,
  'DB-5: delete_board soft deletes an empty board'
);

SELECT results_eq(
  $$SELECT is_deleted, performed_by
    FROM public.boards
    WHERE id = 'dddddddd-0000-4000-8000-000000000001'$$,
  $$VALUES (true, '11111111-1111-4111-8111-111111111111'::uuid)$$,
  'DB-5: delete_board records the soft delete and the user'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_board('dddddddd-0000-4000-8000-000000000002'::uuid)$$
  )$q$,
  'SB002',
  NULL,
  'DB-5: delete_board refuses a board with a live card'
);

SELECT is(
  (
    SELECT is_deleted
    FROM public.boards
    WHERE id = 'dddddddd-0000-4000-8000-000000000002'
  ),
  false,
  'DB-5: a refused delete leaves the board live'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_board('dddddddd-0000-4000-8000-000000000003'::uuid)$$
  )$q$,
  'DB-5: delete_board succeeds when its only cards are deleted'
);

SELECT is(
  (
    SELECT is_deleted
    FROM public.boards
    WHERE id = 'dddddddd-0000-4000-8000-000000000003'
  ),
  true,
  'DB-5: the board with only deleted cards is soft deleted'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_board('dddddddd-0000-4000-8000-000000000004'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'DB-5: delete_board refuses an already deleted board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_board('cccccccc-0000-4000-8000-000000000001'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'DB-5: delete_board refuses a missing board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT public.delete_board('dddddddd-0000-4000-8000-000000000005'::uuid)$$
  )$q$,
  'SB001',
  NULL,
  'DB-5: delete_board refuses a board of a deleted kanban'
);

SELECT * FROM finish();

ROLLBACK;
