BEGIN;

SELECT plan(63);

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
  ('11111111-1111-4111-8111-111111111111', 'user-a@example.com'),
  ('22222222-2222-4222-8222-222222222222', 'user-b@example.com');

-- DB-1: anon can read nothing and write nothing in the three tables.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, 'SELECT id FROM public.kanban')$q$,
  '42501',
  NULL,
  'DB-1: anon cannot read kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, 'SELECT id FROM public.boards')$q$,
  '42501',
  NULL,
  'DB-1: anon cannot read boards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, 'SELECT id FROM public.cards')$q$,
  '42501',
  NULL,
  'DB-1: anon cannot read cards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$INSERT INTO public.kanban (kanban_name) VALUES ('Anon Kanban')$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot insert into kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$UPDATE public.kanban SET kanban_name = 'Anon' WHERE id = '99999999-9999-4999-8999-999999999999'$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot update kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$DELETE FROM public.kanban WHERE id = '99999999-9999-4999-8999-999999999999'$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot delete from kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES ('99999999-9999-4999-8999-999999999999', 'Anon Board')$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot insert into boards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$UPDATE public.boards SET board_name = 'Anon' WHERE id = '99999999-9999-4999-8999-999999999999'$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot update boards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$DELETE FROM public.boards WHERE id = '99999999-9999-4999-8999-999999999999'$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot delete from boards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$INSERT INTO public.cards (board_id, card_name, position)
      VALUES ('99999999-9999-4999-8999-999999999999', 'Anon Card', 1000)$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot insert into cards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$UPDATE public.cards SET card_name = 'Anon' WHERE id = '99999999-9999-4999-8999-999999999999'$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot update cards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$DELETE FROM public.cards WHERE id = '99999999-9999-4999-8999-999999999999'$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot delete from cards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$SELECT public.delete_board('99999999-9999-4999-8999-999999999999'::uuid)$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot execute delete_board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$SELECT public.move_board('99999999-9999-4999-8999-999999999999'::uuid, NULL)$$
  )$q$,
  '42501',
  NULL,
  'DB-1: anon cannot execute move_board'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.delete_board(uuid)', 'execute'),
  'DB-1: anon has no execute privilege on delete_board'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.move_board(uuid, uuid)', 'execute'),
  'DB-1: anon has no execute privilege on move_board'
);

-- DB-2: authenticated can insert the granted kanban columns.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.kanban (kanban_name) VALUES ('Kanban One') RETURNING id$$
  ),
  1,
  'DB-2: authenticated can insert a kanban name'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.kanban (kanban_name) VALUES ('Kanban Two') RETURNING id$$
  ),
  1,
  'DB-2: authenticated can insert a second kanban'
);

SELECT results_eq(
  $$SELECT kanban_name, performed_by, is_deleted
    FROM public.kanban
    WHERE kanban_name = 'Kanban One'$$,
  $$VALUES ('Kanban One'::text, '11111111-1111-4111-8111-111111111111'::uuid, false::boolean)$$,
  'DB-2: kanban insert sets requested name, performed_by, and is_deleted default'
);

SELECT ok(
  (
    SELECT substring(id::text, 15, 1) = '7'
      AND substring(id::text, 20, 1) IN ('8', '9', 'a', 'b')
    FROM public.kanban
    WHERE kanban_name = 'Kanban One'
  ),
  'DB-2: the database generates a UUIDv7 id'
);

SELECT ok(
  (
    SELECT performed_by = '11111111-1111-4111-8111-111111111111'::uuid
      AND created_at IS NOT NULL
      AND updated_at IS NOT NULL
    FROM public.kanban
    WHERE kanban_name = 'Kanban One'
  ),
  'DB-7: insert sets performed_by, created_at, and updated_at'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name, is_done_column)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        'Board One',
        false
      )
      RETURNING id$$
  ),
  1,
  'DB-2: authenticated can insert a board with kanban_id, board_name, and is_done_column'
);

SELECT results_eq(
  $$SELECT board_name, position, is_done_column, performed_by, is_deleted
    FROM public.boards
    WHERE board_name = 'Board One'$$,
  $$VALUES (
    'Board One'::text,
    1000,
    false::boolean,
    '11111111-1111-4111-8111-111111111111'::uuid,
    false::boolean
  )$$,
  'DB-2: board insert sets position 1000 and the database defaults'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        'Board Two'
      )
      RETURNING id$$
  ),
  1,
  'DB-2: authenticated can insert a second board'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.boards
      SET board_name = 'Board One Renamed', is_done_column = true
      WHERE board_name = 'Board One'
      RETURNING id$$
  ),
  1,
  'DB-2: authenticated can update board_name and is_done_column'
);

SELECT results_eq(
  $$SELECT board_name, is_done_column
    FROM public.boards
    WHERE board_name = 'Board One Renamed'$$,
  $$VALUES ('Board One Renamed'::text, true::boolean)$$,
  'DB-2: granted board update persists'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.kanban
      SET kanban_name = 'Kanban Two Renamed', is_deleted = true
      WHERE kanban_name = 'Kanban Two'
      RETURNING id$$
  ),
  1,
  'DB-2: authenticated can update kanban_name and is_deleted'
);

SELECT results_eq(
  $$SELECT kanban_name, is_deleted
    FROM public.kanban
    WHERE kanban_name = 'Kanban Two Renamed'$$,
  $$VALUES ('Kanban Two Renamed'::text, true::boolean)$$,
  'DB-2: granted kanban update persists'
);

INSERT INTO public.cards (board_id, card_name, position)
VALUES (
  (SELECT id FROM public.boards WHERE board_name = 'Board One Renamed'),
  'Card One',
  1000
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT id FROM public.kanban$$
  ),
  2,
  'DB-2: the owner reads every kanban they own'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT id FROM public.boards$$
  ),
  2,
  'DB-2: the owner reads every board of their kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$SELECT id FROM public.cards$$
  ),
  1,
  'DB-2: the owner reads every card of their kanban'
);

-- DB-2: authenticated cannot set columns the database owns.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name, position)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        'Bad Position',
        4000
      )$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot set boards.position on insert'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (id, kanban_id, board_name)
      VALUES (
        '99999999-9999-4999-8999-999999999999',
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        'Bad Id'
      )$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot set boards.id on insert'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name, performed_by)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        'Bad Performer',
        '22222222-2222-4222-8222-222222222222'
      )$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot set boards.performed_by on insert'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name, is_deleted)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        'Bad Deleted',
        true
      )$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot set boards.is_deleted on insert'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.boards SET position = 4000 WHERE board_name = 'Board One Renamed'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot update boards.position'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.boards
      SET kanban_id = (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban Two Renamed')
      WHERE board_name = 'Board One Renamed'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot update boards.kanban_id'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.boards SET is_deleted = true WHERE board_name = 'Board One Renamed'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot update boards.is_deleted'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.kanban (id, kanban_name)
      VALUES ('99999999-9999-4999-8999-999999999999', 'Bad Id')$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot set kanban.id on insert'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.kanban (kanban_name, is_deleted)
      VALUES ('Bad Deleted', true)$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot set kanban.is_deleted on insert'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.kanban
      SET performed_by = '22222222-2222-4222-8222-222222222222'
      WHERE kanban_name = 'Kanban One'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot update kanban.performed_by'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.kanban
      SET updated_at = '2000-01-01T00:00:00Z'::timestamptz
      WHERE kanban_name = 'Kanban One'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot update kanban.updated_at'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$DELETE FROM public.kanban WHERE kanban_name = 'Kanban One'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot hard delete a kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$DELETE FROM public.boards WHERE board_name = 'Board One Renamed'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot hard delete a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$DELETE FROM public.cards WHERE card_name = 'Card One'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot hard delete a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.cards (board_id, card_name, position)
      VALUES (
        (SELECT id FROM public.boards WHERE board_name = 'Board One Renamed'),
        'Bad Card',
        2000
      )$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot insert a card directly'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.cards SET card_name = 'Changed' WHERE card_name = 'Card One'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot update a card directly'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$DELETE FROM public.cards WHERE card_name = 'Card One'$$
  )$q$,
  '42501',
  NULL,
  'DB-2: authenticated cannot delete a card directly'
);

-- DB-3: new boards get 1000, 2000, 3000 in a live kanban.
INSERT INTO public.kanban (kanban_name, owner_id)
VALUES ('Kanban Three', '11111111-1111-4111-8111-111111111111');

SELECT lives_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES
        ((SELECT id FROM public.kanban WHERE kanban_name = 'Kanban Three'), 'Three A'),
        ((SELECT id FROM public.kanban WHERE kanban_name = 'Kanban Three'), 'Three B'),
        ((SELECT id FROM public.kanban WHERE kanban_name = 'Kanban Three'), 'Three C')$$
  )$q$,
  'DB-3: authenticated can add boards to a live kanban'
);

SELECT results_eq(
  $$SELECT board_name, position
    FROM public.boards
    WHERE kanban_id = (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban Three')
    ORDER BY position, id$$,
  $$VALUES ('Three A'::text, 1000), ('Three B'::text, 2000), ('Three C'::text, 3000)$$,
  'DB-3: new boards get 1000, 2000, and 3000 in creation order'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban Two Renamed'),
        'Bad Board'
      )$$
  )$q$,
  'SB001',
  NULL,
  'DB-3: cannot add a board to a deleted kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES ('99999999-9999-4999-8999-999999999999'::uuid, 'Bad Board')$$
  )$q$,
  'SB001',
  NULL,
  'DB-3: cannot add a board to a missing kanban'
);

-- DB-6: names need a non-space character and at most 200 characters.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.kanban (kanban_name) VALUES ('')$$
  )$q$,
  '23514',
  NULL,
  'DB-6: empty kanban name is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.kanban (kanban_name) VALUES ('   ')$$
  )$q$,
  '23514',
  NULL,
  'DB-6: space-only kanban name is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.kanban (kanban_name) VALUES (repeat('a', 201))$$
  )$q$,
  '23514',
  NULL,
  'DB-6: kanban name longer than 200 characters is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        ''
      )$$
  )$q$,
  '23514',
  NULL,
  'DB-6: empty board name is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        '   '
      )$$
  )$q$,
  '23514',
  NULL,
  'DB-6: space-only board name is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES (
        (SELECT id FROM public.kanban WHERE kanban_name = 'Kanban One'),
        repeat('a', 201)
      )$$
  )$q$,
  '23514',
  NULL,
  'DB-6: board name longer than 200 characters is refused'
);

SELECT throws_ok(
  $$INSERT INTO public.cards (board_id, card_name, position)
    VALUES (
      (SELECT id FROM public.boards WHERE board_name = 'Board One Renamed'),
      '',
      2000
    )$$,
  '23514',
  NULL,
  'DB-6: empty card name is refused'
);

SELECT throws_ok(
  $$INSERT INTO public.cards (board_id, card_name, position)
    VALUES (
      (SELECT id FROM public.boards WHERE board_name = 'Board One Renamed'),
      '   ',
      2000
    )$$,
  '23514',
  NULL,
  'DB-6: space-only card name is refused'
);

SELECT throws_ok(
  $$INSERT INTO public.cards (board_id, card_name, position)
    VALUES (
      (SELECT id FROM public.boards WHERE board_name = 'Board One Renamed'),
      repeat('a', 201),
      2000
    )$$,
  '23514',
  NULL,
  'DB-6: card name longer than 200 characters is refused'
);

-- DB-7: updates set performed_by and advance updated_at.
SELECT ok(
  (
    SELECT performed_by = '11111111-1111-4111-8111-111111111111'::uuid
      AND updated_at > created_at
    FROM public.kanban
    WHERE kanban_name = 'Kanban Two Renamed'
  ),
  'DB-7: update sets performed_by and advances updated_at'
);

UPDATE public.kanban
SET
  performed_by = '22222222-2222-4222-8222-222222222222'::uuid,
  updated_at = '2000-01-01T00:00:00Z'::timestamptz
WHERE kanban_name = 'Kanban One';

SELECT ok(
  (
    SELECT performed_by IS NULL
      AND updated_at > '2000-01-01T00:00:00Z'::timestamptz
    FROM public.kanban
    WHERE kanban_name = 'Kanban One'
  ),
  'DB-7: audit trigger overwrites caller-supplied performed_by and updated_at'
);

SELECT * FROM finish();

ROLLBACK;
