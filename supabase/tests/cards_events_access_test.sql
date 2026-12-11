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

INSERT INTO auth.users (id, email)
VALUES
  ('11111111-1111-4111-8111-111111111111', 'user-a@example.com'),
  ('22222222-2222-4222-8222-222222222222', 'user-b@example.com');

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'Kanban One', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'Kanban Deleted', '11111111-1111-4111-8111-111111111111');

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board One'),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Two'),
  ('bbbbbbbb-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000002', 'Board Deleted Kanban');

INSERT INTO public.cards (id, board_id, card_name, position)
VALUES
  ('cccccccc-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000001', 'Card One', 1000),
  ('cccccccc-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000002', 'Card Two', 1000),
  ('cccccccc-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-000000000003', 'Card Three', 1000);

INSERT INTO public.events (id, card_id, performed_by, event_type, event_detail)
VALUES
  (
    'eeeeeeee-0000-4000-8000-000000000001',
    'cccccccc-0000-4000-8000-000000000001',
    '11111111-1111-4111-8111-111111111111',
    'created',
    '{"card_name":"Card One"}'::jsonb
  ),
  (
    'eeeeeeee-0000-4000-8000-000000000002',
    'cccccccc-0000-4000-8000-000000000002',
    NULL,
    'created',
    '{}'::jsonb
  );

UPDATE public.kanban
SET is_deleted = true
WHERE id = 'aaaaaaaa-0000-4000-8000-000000000002';

-- C-1: anon reads no events and executes no card function.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, 'SELECT id FROM public.events')$q$,
  '42501',
  NULL,
  'C-1: anon cannot read events'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'Anon Card', '')$$
  )$q$,
  '42501',
  NULL,
  'C-1: anon cannot execute create_card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, 'Anon', '')$$
  )$q$,
  '42501',
  NULL,
  'C-1: anon cannot execute update_card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$SELECT public.move_card('cccccccc-0000-4000-8000-000000000001'::uuid, 1, 'bbbbbbbb-0000-4000-8000-000000000001'::uuid, NULL)$$
  )$q$,
  '42501',
  NULL,
  'C-1: anon cannot execute move_card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'anon',
    NULL,
    $$SELECT public.delete_card('cccccccc-0000-4000-8000-000000000001'::uuid)$$
  )$q$,
  '42501',
  NULL,
  'C-1: anon cannot execute delete_card'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.create_card(uuid, text, text, text)', 'execute'),
  'C-1: anon has no execute privilege on create_card'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.update_card(uuid, integer, text, text, text)', 'execute'),
  'C-1: anon has no execute privilege on update_card'
);

SELECT is(
  (SELECT count(*)::integer FROM pg_catalog.pg_proc
   WHERE pronamespace = 'public'::regnamespace AND proname = 'create_card'),
  1,
  'A3: create_card has no overload'
);

SELECT is(
  (SELECT count(*)::integer FROM pg_catalog.pg_proc
   WHERE pronamespace = 'public'::regnamespace AND proname = 'update_card'),
  1,
  'A3: update_card has no overload'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.move_card(uuid, integer, uuid, uuid)', 'execute'),
  'C-1: anon has no execute privilege on move_card'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.delete_card(uuid)', 'execute'),
  'C-1: anon has no execute privilege on delete_card'
);

-- C-2: authenticated reads both tables and writes neither directly.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.events'
  ),
  2,
  'C-2: authenticated reads events'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.cards'
  ),
  3,
  'C-2: authenticated reads cards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.events (card_id, event_type, event_detail)
      VALUES ('cccccccc-0000-4000-8000-000000000001'::uuid, 'edited', '{}'::jsonb)$$
  )$q$,
  '42501',
  NULL,
  'C-2: authenticated cannot insert events'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$INSERT INTO public.cards (board_id, card_name, position)
      VALUES ('bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'Direct Card', 9000)$$
  )$q$,
  '42501',
  NULL,
  'C-2: authenticated cannot insert cards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.cards
      SET card_name = 'Direct'
      WHERE id = 'cccccccc-0000-4000-8000-000000000001'::uuid$$
  )$q$,
  '42501',
  NULL,
  'C-2: authenticated cannot update cards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$DELETE FROM public.cards
      WHERE id = 'cccccccc-0000-4000-8000-000000000001'::uuid$$
  )$q$,
  '42501',
  NULL,
  'C-2: authenticated cannot delete cards'
);

-- C-4: update, delete, and truncate on events fail for every role.
SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$UPDATE public.events
      SET event_type = 'edited'
      WHERE id = 'eeeeeeee-0000-4000-8000-000000000001'::uuid$$
  )$q$,
  '42501',
  NULL,
  'C-4: authenticated cannot update events'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $$DELETE FROM public.events
      WHERE id = 'eeeeeeee-0000-4000-8000-000000000001'::uuid$$
  )$q$,
  '42501',
  NULL,
  'C-4: authenticated cannot delete events'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'service_role',
    NULL,
    $$UPDATE public.events
      SET event_type = 'edited'
      WHERE id = 'eeeeeeee-0000-4000-8000-000000000001'::uuid$$
  )$q$,
  '42501',
  NULL,
  'C-4: service_role cannot update events'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'service_role',
    NULL,
    $$DELETE FROM public.events
      WHERE id = 'eeeeeeee-0000-4000-8000-000000000001'::uuid$$
  )$q$,
  '42501',
  NULL,
  'C-4: service_role cannot delete events'
);

SELECT throws_ok(
  $$UPDATE public.events
    SET event_type = 'edited'
    WHERE id = 'eeeeeeee-0000-4000-8000-000000000001'::uuid$$,
  '42501',
  NULL,
  'C-4: the table owner cannot update events'
);

SELECT throws_ok(
  $$DELETE FROM public.events
    WHERE id = 'eeeeeeee-0000-4000-8000-000000000001'::uuid$$,
  '42501',
  NULL,
  'C-4: the table owner cannot delete events'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', 'TRUNCATE public.events')$q$,
  '42501',
  NULL,
  'C-4: authenticated cannot truncate events'
);

SELECT throws_ok(
  $$TRUNCATE public.events$$,
  '42501',
  NULL,
  'C-4: the table owner cannot truncate events'
);

SELECT * FROM finish();

ROLLBACK;
