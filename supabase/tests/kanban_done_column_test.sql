BEGIN;

SELECT plan(23);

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
  ('22222222-2222-4222-8222-222222222222', 'editor@example.com');

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES (
  'aaaaaaaa-0000-4000-8000-000000000001',
  'Done Kanban',
  '11111111-1111-4111-8111-111111111111'
);

INSERT INTO public.boards (id, kanban_id, board_name, is_done_column)
VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'Todo', false),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'Done', true),
  ('bbbbbbbb-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000001', 'Done Two', true),
  ('bbbbbbbb-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000001', 'Later', false);

INSERT INTO public.kanban_members (kanban_id, user_id, access)
VALUES (
  'aaaaaaaa-0000-4000-8000-000000000001',
  '22222222-2222-4222-8222-222222222222',
  'edit'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card(
      'bbbbbbbb-0000-4000-8000-000000000001', 'Move Me', '', 'task'
    )$$)$q$,
  'AC-4: an editor creates a card on a normal board'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card(
      'bbbbbbbb-0000-4000-8000-000000000002', 'Done Card', '', 'task'
    )$$)$q$,
  'AC-4: the owner creates a card in a Done column'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card(
      'bbbbbbbb-0000-4000-8000-000000000003', 'Done Two Card', '', 'task'
    )$$)$q$,
  'AC-4: the owner creates a card in the second Done column'
);

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', true, true, false, true, true, false
  )$$
);

-- AC-4: without the switch, no call gets a card into or out of Done.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card(
      'bbbbbbbb-0000-4000-8000-000000000002', 'New Done Card', '', 'task'
    )$$)$q$,
  'SB008', NULL, 'AC-4: without move_done, an editor cannot create a card in Done'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Move Me'),
      1,
      'bbbbbbbb-0000-4000-8000-000000000002'::uuid,
      NULL
    )$$)$q$,
  'SB008', NULL, 'AC-4: without move_done, an editor cannot move a card into Done'
);

SELECT results_eq(
  $$SELECT board_id, version
    FROM public.cards
    WHERE card_name = 'Move Me'$$,
  $$VALUES ('bbbbbbbb-0000-4000-8000-000000000001'::uuid, 1)$$,
  'AC-4: a refused move into Done changes nothing'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Done Card'),
      1,
      'bbbbbbbb-0000-4000-8000-000000000004'::uuid,
      NULL
    )$$)$q$,
  'SB008', NULL, 'AC-4: without move_done, an editor cannot move a card out of Done'
);

SELECT results_eq(
  $$SELECT board_id, version
    FROM public.cards
    WHERE card_name = 'Done Card'$$,
  $$VALUES ('bbbbbbbb-0000-4000-8000-000000000002'::uuid, 1)$$,
  'AC-4: a refused move out of Done changes nothing'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Done Two Card'),
      1,
      'bbbbbbbb-0000-4000-8000-000000000002'::uuid,
      NULL
    )$$)$q$,
  'AC-4: a move between two Done columns crosses no boundary and is allowed'
);

-- AC-4: changing the Done mark of a column is the owner''s alone.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$INSERT INTO public.boards (kanban_id, board_name, is_done_column)
      VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'Editor Done', true)$$)$q$,
  'SB008', NULL, 'AC-4: an editor cannot create a column as Done'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.boards SET is_done_column = true
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000004'$$)$q$,
  'SB008', NULL, 'AC-4: an editor cannot mark a column as Done'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.boards SET is_done_column = false
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000002'$$)$q$,
  'SB008', NULL, 'AC-4: an editor cannot unmark a Done column'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name, is_done_column)
      VALUES (
        'aaaaaaaa-0000-4000-8000-000000000001',
        'Owner Done',
        true
      )
      RETURNING id$$
  ),
  1,
  'AC-4: the owner creates a column as Done'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.boards SET is_done_column = true
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000004'
      RETURNING id$$
  ),
  1,
  'AC-4: the owner marks a column as Done'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.boards SET is_done_column = false
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000004'
      RETURNING id$$
  ),
  1,
  'AC-4: the owner unmarks a Done column'
);

-- The owner marks the board under the editor''s card. The card is now in Done,
-- so the editor cannot move it out without the switch.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.boards SET is_done_column = true
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000001'
      RETURNING id$$
  ),
  1,
  'AC-4: the owner marks the editor''s board as Done'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Move Me'),
      1,
      'bbbbbbbb-0000-4000-8000-000000000004'::uuid,
      NULL
    )$$)$q$,
  'SB008', NULL, 'AC-4: the marked board really is Done for the editor'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.boards SET is_done_column = false
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000001'
      RETURNING id$$
  ),
  1,
  'AC-4: the owner unmarks the editor''s board'
);

-- Direct table calls cannot pass either rule.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$INSERT INTO public.cards (board_id, card_name, position)
      VALUES ('bbbbbbbb-0000-4000-8000-000000000002', 'Direct Done', 9000)$$)$q$,
  '42501', NULL, 'AC-4: a direct card insert cannot put a card in Done'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.cards SET board_id = 'bbbbbbbb-0000-4000-8000-000000000002'$$)$q$,
  '42501', NULL, 'AC-4: a direct card update cannot put a card in Done'
);

-- AC-4: with the switch on, the same calls work.
SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', true, true, true, true, true, false
  )$$
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card(
      'bbbbbbbb-0000-4000-8000-000000000002', 'New Done Card', '', 'task'
    )$$)$q$,
  'AC-4: with move_done, an editor creates a card in Done'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Move Me'),
      1,
      'bbbbbbbb-0000-4000-8000-000000000002'::uuid,
      NULL
    )$$)$q$,
  'AC-4: with move_done, an editor moves a card into Done'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Move Me'),
      2,
      'bbbbbbbb-0000-4000-8000-000000000004'::uuid,
      NULL
    )$$)$q$,
  'AC-4: with move_done, an editor moves a card out of Done'
);

SELECT * FROM finish();

ROLLBACK;
