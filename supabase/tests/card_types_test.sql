BEGIN;

SELECT plan(55);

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

-- The second account is a viewer of Kanban One, so it reads the types too.
INSERT INTO public.kanban_members (kanban_id, user_id, access)
VALUES (
  'aaaaaaaa-0000-4000-8000-000000000001',
  '22222222-2222-4222-8222-222222222222',
  'view'
);

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board One'),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Two'),
  ('bbbbbbbb-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000002', 'Other Board');

UPDATE public.kanban
SET is_deleted = true
WHERE id = 'aaaaaaaa-0000-4000-8000-000000000003';

-- Seed.
SELECT results_eq(
  $$SELECT type_key, type_name, paper, position
    FROM public.card_types
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'
    ORDER BY position$$,
  $$VALUES
    ('task'::text, 'Task'::text, 'yellow'::text, 1000),
    ('bug'::text, 'Bug'::text, 'pink'::text, 2000),
    ('story'::text, 'Story'::text, 'blue'::text, 3000),
    ('chore'::text, 'Chore'::text, 'green'::text, 4000)$$,
  'a new Kanban gets the four default types'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$INSERT INTO public.kanban (kanban_name) VALUES ('Client Kanban')$$)$q$,
  'the app role can create a Kanban with the seed trigger'
);

SELECT is(
  (SELECT count(*)::integer
   FROM public.card_types t
   JOIN public.kanban k ON k.id = t.kanban_id
   WHERE k.kanban_name = 'Client Kanban'),
  4,
  'a Kanban created by the app has four types'
);

-- Access.
SELECT ok(
  (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid = 'public.card_types'::regclass),
  'card_types has row level security'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    $expr$(SELECT count(*) FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001')$expr$
  )::integer,
  4,
  'the creating user reads the types, as with boards'
);

SELECT is(
  pg_temp.text_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    $expr$(SELECT count(*) FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001')$expr$
  )::integer,
  4,
  'another signed-in user reads the types, as with boards'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, $$SELECT type_key FROM public.card_types$$)$q$,
  '42501',
  NULL,
  'anon cannot read card types'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Anon', 'white')$$)$q$,
  '42501',
  NULL,
  'anon cannot execute create_card_type'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.create_card_type(uuid, text, text)', 'execute'),
  'anon has no execute privilege on create_card_type'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.update_card_type(uuid, text, text, text)', 'execute'),
  'anon has no execute privilege on update_card_type'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.delete_card_type(uuid, text)', 'execute'),
  'anon has no execute privilege on delete_card_type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$INSERT INTO public.card_types (kanban_id, type_key, type_name, paper, position) VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'x', 'X', 'white', 9000)$$)$q$,
  '42501',
  NULL,
  'authenticated cannot insert card types'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$UPDATE public.card_types SET paper = 'white' WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'$$)$q$,
  '42501',
  NULL,
  'authenticated cannot update card types'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$DELETE FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'$$)$q$,
  '42501',
  NULL,
  'authenticated cannot delete card types'
);

-- Create.

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, '  Spike  ', 'purple')$$)$q$,
  'create_card_type adds a type'
);

SELECT results_eq(
  $$SELECT type_name, paper, position, performed_by
    FROM public.card_types
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001' AND position > 4000$$,
  $$VALUES ('Spike'::text, 'purple'::text, 5000, '11111111-1111-4111-8111-111111111111'::uuid)$$,
  'the new type is trimmed, goes last, and records the user'
);

CREATE TEMP TABLE research_key AS
SELECT pg_temp.text_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $expr$public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Research', 'mint')$expr$
) AS type_key;

SELECT is(
  (SELECT type_key FROM research_key),
  (SELECT type_key FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001' AND type_name = 'Research' AND is_deleted = false),
  'create_card_type returns the new type key'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'sPIKE', 'white')$$)$q$,
  'SB005',
  NULL,
  'a duplicate name is refused without case'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, '   ', 'white')$$)$q$,
  '23514',
  NULL,
  'a space-only name is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, repeat('a', 25), 'white')$$)$q$,
  '23514',
  NULL,
  'a name longer than 24 characters is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Red', 'red')$$)$q$,
  '23514',
  NULL,
  'an unknown paper is refused'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000002'::uuid, 'Spike', 'white')$$)$q$,
  'another Kanban can use the same name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('99999999-9999-4999-8999-999999999999'::uuid, 'Lost', 'white')$$)$q$,
  'SB001',
  NULL,
  'a missing Kanban is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000003'::uuid, 'Lost', 'white')$$)$q$,
  'SB001',
  NULL,
  'a deleted Kanban is refused'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Seven', 'white')$$)$q$,
  'the seventh type is accepted'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Eight', 'white')$$)$q$,
  'the eighth type is accepted'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Nine', 'white')$$)$q$,
  'SB004',
  NULL,
  'the ninth type is refused'
);

SELECT is(
  (SELECT count(*)::integer FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001' AND is_deleted = false),
  8,
  'a Kanban keeps at most 8 active types'
);

-- Update.

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task', 'Todo', 'kraft')$$)$q$,
  'the task type can be renamed and recoloured'
);

SELECT results_eq(
  $$SELECT type_name, paper FROM public.card_types
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001' AND type_key = 'task'$$,
  $$VALUES ('Todo'::text, 'kraft'::text)$$,
  'update_card_type stores the name and paper'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task', 'TODO', 'kraft')$$)$q$,
  'a type can change the case of its own name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task', 'bug', 'kraft')$$)$q$,
  'SB005',
  NULL,
  'update_card_type refuses a duplicate name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task', 'Todo', 'red')$$)$q$,
  '23514',
  NULL,
  'update_card_type refuses an unknown paper'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card_type('aaaaaaaa-0000-4000-8000-000000000002'::uuid, (SELECT type_key FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001' AND type_name = 'Spike' AND is_deleted = false), 'Stolen', 'white')$$)$q$,
  'SB001',
  NULL,
  'update_card_type refuses a type of another Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'missing', 'Missing', 'white')$$)$q$,
  'SB001',
  NULL,
  'update_card_type refuses a missing type'
);

-- Cards with custom types.

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'Spike Card', '', (SELECT type_key FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001' AND type_name = 'Spike' AND is_deleted = false))$$)$q$,
  'create_card accepts a custom type'
);

SELECT is(
  (SELECT event_detail->>'card_type_name'
   FROM public.events
   WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Spike Card')),
  'Spike',
  'the created event holds the type name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'Foreign Type', '', (SELECT type_key FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000002' AND type_name = 'Spike' AND is_deleted = false))$$)$q$,
  '23514',
  NULL,
  'create_card refuses a type of another Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card((SELECT id FROM public.cards WHERE card_name = 'Spike Card'), 1, 'Spike Card', '', (SELECT type_key FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000002' AND type_name = 'Spike' AND is_deleted = false))$$)$q$,
  '23514',
  NULL,
  'update_card refuses a type of another Kanban'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card((SELECT id FROM public.cards WHERE card_name = 'Spike Card'), 1, 'Spike Card', '', 'story')$$)$q$,
  'update_card changes a custom type'
);

SELECT is(
  (SELECT event_detail
   FROM public.events
   WHERE card_id = (SELECT id FROM public.cards WHERE card_name = 'Spike Card')
     AND event_type = 'edited'),
  jsonb_build_object('changes', jsonb_build_object('card_type', jsonb_build_object(
    'from', (SELECT type_key FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001' AND type_name = 'Spike' AND is_deleted = false),
    'to', 'story',
    'from_name', 'Spike',
    'to_name', 'Story'
  ))),
  'the edited event holds both type keys and names'
);

-- Delete.
INSERT INTO public.cards (id, board_id, card_name, card_type, position, is_deleted)
VALUES
  ('cccccccc-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000001', 'Bug One', 'bug', 5000, false),
  ('cccccccc-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000002', 'Bug Two', 'bug', 1000, false),
  ('cccccccc-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-000000000001', 'Bug Gone', 'bug', 6000, true),
  ('cccccccc-0000-4000-8000-000000000004', 'bbbbbbbb-0000-4000-8000-000000000001', 'Story One', 'story', 7000, false),
  ('cccccccc-0000-4000-8000-000000000005', 'bbbbbbbb-0000-4000-8000-000000000004', 'Other Bug', 'bug', 1000, false);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.delete_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task')$$)$q$,
  'SB006',
  NULL,
  'the task type cannot be deleted'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.delete_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'missing')$$)$q$,
  'SB001',
  NULL,
  'delete_card_type refuses a missing type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.delete_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, (SELECT type_key FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000002' AND type_name = 'Spike' AND is_deleted = false))$$)$q$,
  'SB001',
  NULL,
  'delete_card_type refuses a type of another Kanban'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.delete_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'bug')$$)$q$,
  'delete_card_type deletes a type'
);

SELECT is(
  (SELECT is_deleted FROM public.card_types WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001' AND type_key = 'bug'),
  true,
  'the type is soft deleted'
);

SELECT results_eq(
  $$SELECT card_name, card_type, version
    FROM public.cards
    WHERE id IN ('cccccccc-0000-4000-8000-000000000001', 'cccccccc-0000-4000-8000-000000000002', 'cccccccc-0000-4000-8000-000000000003', 'cccccccc-0000-4000-8000-000000000004', 'cccccccc-0000-4000-8000-000000000005')
    ORDER BY id$$,
  $$VALUES
    ('Bug One'::text, 'task'::text, 2),
    ('Bug Two'::text, 'task'::text, 2),
    ('Bug Gone'::text, 'bug'::text, 1),
    ('Story One'::text, 'story'::text, 1),
    ('Other Bug'::text, 'bug'::text, 1)$$,
  'only live cards of that type in that Kanban become task, with a new version'
);

SELECT results_eq(
  $$SELECT card_id, event_type, performed_by, event_detail
    FROM public.events
    WHERE card_id IN ('cccccccc-0000-4000-8000-000000000001', 'cccccccc-0000-4000-8000-000000000002')
    ORDER BY card_id$$,
  $$SELECT
      v.card_id::uuid,
      'edited'::text,
      '11111111-1111-4111-8111-111111111111'::uuid,
      '{"changes":{"card_type":{"from":"bug","to":"task","from_name":"Bug","to_name":"TODO"}}}'::jsonb
    FROM (VALUES ('cccccccc-0000-4000-8000-000000000001'), ('cccccccc-0000-4000-8000-000000000002')) AS v (card_id)$$,
  'each changed card gets one edited event'
);

SELECT is(
  (SELECT count(*)::integer FROM public.events
   WHERE card_id IN ('cccccccc-0000-4000-8000-000000000003', 'cccccccc-0000-4000-8000-000000000004', 'cccccccc-0000-4000-8000-000000000005')),
  0,
  'other cards get no event'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.delete_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'bug')$$)$q$,
  'SB001',
  NULL,
  'delete_card_type refuses a deleted type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'bug', 'Back', 'white')$$)$q$,
  'SB001',
  NULL,
  'update_card_type refuses a deleted type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'Deleted Type', '', 'bug')$$)$q$,
  '23514',
  NULL,
  'create_card refuses a deleted type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 2, 'Bug One', '', 'bug')$$)$q$,
  '23514',
  NULL,
  'update_card refuses a deleted type'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.update_card('cccccccc-0000-4000-8000-000000000001'::uuid, 2, 'Bug One Edited', '')$$)$q$,
  'update_card without a type still works after a delete'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', $$SELECT public.create_card_type('aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Bug', 'pink')$$)$q$,
  'the name and the slot of a deleted type are free again'
);

SELECT * FROM finish();

ROLLBACK;
