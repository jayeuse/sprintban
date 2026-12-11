BEGIN;

SELECT plan(85);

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
  'Access Kanban',
  '11111111-1111-4111-8111-111111111111'
);

INSERT INTO public.boards (id, kanban_id, board_name, is_done_column)
VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'Todo', false),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'Done', true);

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
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.create_card_type(
    'aaaaaaaa-0000-4000-8000-000000000001', 'Spike', 'white'
  )$$
);

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'urgent', 'red'
  )$$
);

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.create_card(
    'bbbbbbbb-0000-4000-8000-000000000001', 'Owner Card', '', 'task'
  )$$
);

SELECT pg_temp.run_as(
  'authenticated',
  '22222222-2222-4222-8222-222222222222',
  $$SELECT public.create_card(
    'bbbbbbbb-0000-4000-8000-000000000001', 'Editor Card', '', 'task'
  )$$
);

-- Keep the real card id in a session setting, so a caller who cannot read the
-- row still calls the function with an existing card.
SELECT set_config(
  'test.owner_card_id',
  (SELECT id::text FROM public.cards WHERE card_name = 'Owner Card'),
  true
);

-- AC-5: the owner reads every Kanban, board, card, and history line.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.kanban'
  ),
  1,
  'AC-5: the owner reads the Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.boards'
  ),
  2,
  'AC-5: the owner reads every board'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.cards'
  ),
  2,
  'AC-5: the owner reads every card'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.events'
  ),
  2,
  'AC-5: the owner reads every history line'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT kanban_id FROM public.card_types'
  ),
  5,
  'AC-5: the owner reads every card type'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT kanban_id FROM public.card_tags'
  ),
  1,
  'AC-5: the owner reads every card tag'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT user_id FROM public.kanban_members'
  ),
  2,
  'AC-5: the owner reads every member'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.member_log'
  ),
  0,
  'AC-5: the owner reads the member log'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '11111111-1111-4111-8111-111111111111',
    'SELECT id FROM public.profiles'
  ),
  3,
  'AC-5: the owner reads their own name and the names of people they share with'
);

SELECT is(
  (SELECT owner_id FROM public.kanban WHERE id = 'aaaaaaaa-0000-4000-8000-000000000001'),
  '11111111-1111-4111-8111-111111111111'::uuid,
  'AC-5: the existing Kanban keeps its owner'
);

SELECT results_eq(
  $$SELECT card_name, created_by
    FROM public.cards
    WHERE card_name IN ('Owner Card', 'Editor Card')
    ORDER BY card_name$$,
  $$VALUES
    ('Editor Card'::text, '22222222-2222-4222-8222-222222222222'::uuid),
    ('Owner Card'::text, '11111111-1111-4111-8111-111111111111'::uuid)$$,
  'AC-5: each new card records its creator'
);

-- AC-1: a signed-in stranger reads no row of the Kanban.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.kanban'
  ),
  0,
  'AC-1: a stranger reads no Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.boards'
  ),
  0,
  'AC-1: a stranger reads no board'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.cards'
  ),
  0,
  'AC-1: a stranger reads no card'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.events'
  ),
  0,
  'AC-1: a stranger reads no history line'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT kanban_id FROM public.card_types'
  ),
  0,
  'AC-1: a stranger reads no card type'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT kanban_id FROM public.card_tags'
  ),
  0,
  'AC-1: a stranger reads no card tag'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT user_id FROM public.kanban_members'
  ),
  0,
  'AC-1: a stranger reads no member'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.member_log'
  ),
  0,
  'AC-1: a stranger reads no member log'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'SELECT id FROM public.profiles'
  ),
  1,
  'AC-1: a stranger reads only their own name'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$SELECT id FROM public.profiles
      WHERE id = '11111111-1111-4111-8111-111111111111'$$
  ),
  0,
  'AC-1: a stranger cannot read the owner''s name'
);

-- AC-1: a stranger changes nothing through a table write.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$UPDATE public.kanban SET kanban_name = 'Stolen'
      WHERE id = 'aaaaaaaa-0000-4000-8000-000000000001'
      RETURNING id$$
  ),
  0,
  'AC-1: a stranger updates no Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$DELETE FROM public.kanban
      WHERE id = 'aaaaaaaa-0000-4000-8000-000000000001'$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot delete a Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'Stolen Board')$$
  )$q$,
  'SB001',
  NULL,
  'AC-1: a stranger cannot add a board'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$UPDATE public.boards SET board_name = 'Stolen'
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000001'
      RETURNING id$$
  ),
  0,
  'AC-1: a stranger updates no board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$INSERT INTO public.cards (board_id, card_name, position)
      VALUES ('bbbbbbbb-0000-4000-8000-000000000001', 'Stolen Card', 9000)$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot insert a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$UPDATE public.cards SET card_name = 'Stolen'$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot update a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$DELETE FROM public.cards$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot delete a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$INSERT INTO public.card_types (kanban_id, type_key, type_name, paper, position)
      VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'x', 'X', 'white', 9000)$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot insert a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$UPDATE public.card_types SET paper = 'white'$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot update a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$DELETE FROM public.card_types$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot delete a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$INSERT INTO public.card_tags (kanban_id, tag_name, colour, position)
      VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'stolen', 'red', 9000)$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot insert a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$UPDATE public.card_tags SET colour = 'blue'$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot update a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$DELETE FROM public.card_tags$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot delete a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$INSERT INTO public.kanban_members (kanban_id, user_id, access)
      VALUES (
        'aaaaaaaa-0000-4000-8000-000000000001',
        '44444444-4444-4444-8444-444444444444',
        'edit'
      )$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot add themself as a member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$UPDATE public.kanban_members SET access = 'edit'$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot update a member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$DELETE FROM public.kanban_members$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot delete a member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$INSERT INTO public.member_log (kanban_id, subject_id, event_type, event_detail)
      VALUES (
        'aaaaaaaa-0000-4000-8000-000000000001',
        '44444444-4444-4444-8444-444444444444',
        'member_added',
        '{}'::jsonb
      )$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot insert a member log row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$UPDATE public.member_log SET event_type = 'member_left'$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot update a member log row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    $$DELETE FROM public.member_log$$
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot delete a member log row'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '44444444-4444-4444-8444-444444444444',
    'TRUNCATE public.member_log'
  )$q$,
  '42501',
  NULL,
  'AC-1: a stranger cannot truncate the member log'
);

-- AC-1: every function refuses a stranger with "not found".
SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.delete_board('bbbbbbbb-0000-4000-8000-000000000001'::uuid)$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot delete a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.move_board('bbbbbbbb-0000-4000-8000-000000000001'::uuid)$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot move a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'Stolen', '')$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot create a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.update_card(
      current_setting('test.owner_card_id')::uuid, 1, 'Stolen', ''
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot edit a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.move_card(
      current_setting('test.owner_card_id')::uuid,
      1,
      'bbbbbbbb-0000-4000-8000-000000000002'::uuid,
      NULL
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot move a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.delete_card(
      current_setting('test.owner_card_id')::uuid
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot delete a card by function'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.create_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Stolen', 'white'
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot create a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.update_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task', 'Stolen', 'white'
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot change a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.delete_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task'
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot delete a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.create_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'stolen', 'red'
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot create a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.update_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, gen_random_uuid(), 'stolen', 'red'
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot change a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.delete_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, gen_random_uuid()
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot delete a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.set_card_tag(
      current_setting('test.owner_card_id')::uuid,
      gen_random_uuid(),
      true
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot tag a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.update_member(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid,
      '44444444-4444-4444-8444-444444444444'::uuid,
      'edit', true, true, true, true, true, true
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot change a member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.remove_member(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid,
      '22222222-2222-4222-8222-222222222222'::uuid
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot remove a member'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '44444444-4444-4444-8444-444444444444',
    $$SELECT public.leave_kanban(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid
    )$$)$q$,
  'SB001', NULL, 'AC-1: a stranger cannot leave a Kanban they are not in'
);

-- AC-2: a viewer reads the Kanban.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.kanban'
  ),
  1,
  'AC-2: a viewer reads the Kanban'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.boards'
  ),
  2,
  'AC-2: a viewer reads the boards'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.cards'
  ),
  2,
  'AC-2: a viewer reads the cards'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.events'
  ),
  2,
  'AC-2: a viewer reads the history'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT kanban_id FROM public.card_types'
  ),
  5,
  'AC-2: a viewer reads the card types'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT kanban_id FROM public.card_tags'
  ),
  1,
  'AC-2: a viewer reads the card tags'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT user_id FROM public.kanban_members'
  ),
  2,
  'AC-2: a viewer reads the members'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    'SELECT id FROM public.member_log'
  ),
  0,
  'AC-2: a viewer cannot read the member log'
);

-- AC-2: every viewer write is refused.
SELECT is(
  pg_temp.count_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    $$UPDATE public.kanban SET kanban_name = 'Viewer Rename'
      WHERE id = 'aaaaaaaa-0000-4000-8000-000000000001'
      RETURNING id$$
  ),
  0,
  'AC-2: a viewer cannot rename the Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'Viewer Board')$$
  )$q$,
  'SB008',
  NULL,
  'AC-2: a viewer cannot add a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as(
    'authenticated',
    '33333333-3333-4333-8333-333333333333',
    $$UPDATE public.boards SET board_name = 'Viewer Board'
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000001'$$
  )$q$,
  'SB008',
  NULL,
  'AC-2: a viewer cannot rename a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$UPDATE public.cards SET card_name = 'Viewer Card'$$)$q$,
  '42501', NULL, 'AC-2: a viewer cannot write a card directly'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.create_card('bbbbbbbb-0000-4000-8000-000000000001'::uuid, 'Viewer Card', '')$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot create a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.update_card(
      current_setting('test.owner_card_id')::uuid, 1, 'Viewer Card', ''
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot edit a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.move_card(
      current_setting('test.owner_card_id')::uuid,
      1,
      'bbbbbbbb-0000-4000-8000-000000000002'::uuid,
      NULL
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot move a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.delete_card(
      current_setting('test.owner_card_id')::uuid
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot delete a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.delete_board('bbbbbbbb-0000-4000-8000-000000000001'::uuid)$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot delete a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.move_board('bbbbbbbb-0000-4000-8000-000000000001'::uuid)$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot move a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.create_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'Viewer', 'white'
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot create a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.update_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task', 'Viewer', 'white'
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot change a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.delete_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'task'
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot delete a card type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.create_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, 'viewer', 'red'
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot create a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.update_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, gen_random_uuid(), 'viewer', 'red'
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot change a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.delete_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid, gen_random_uuid()
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot delete a card tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.set_card_tag(
      current_setting('test.owner_card_id')::uuid,
      gen_random_uuid(),
      true
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot tag a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$INSERT INTO public.kanban_members (kanban_id, user_id, access)
      VALUES (
        'aaaaaaaa-0000-4000-8000-000000000001',
        '33333333-3333-4333-8333-333333333333',
        'edit'
      )$$)$q$,
  '42501', NULL, 'AC-2: a viewer cannot raise their own level'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.update_member(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid,
      '33333333-3333-4333-8333-333333333333'::uuid,
      'edit', true, true, true, true, true, true
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot change their own level or switches'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '33333333-3333-4333-8333-333333333333',
    $$SELECT public.remove_member(
      'aaaaaaaa-0000-4000-8000-000000000001'::uuid,
      '33333333-3333-4333-8333-333333333333'::uuid
    )$$)$q$,
  'SB008', NULL, 'AC-2: a viewer cannot remove a member'
);

SELECT * FROM finish();

ROLLBACK;
