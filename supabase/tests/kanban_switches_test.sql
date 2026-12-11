BEGIN;

SELECT plan(39);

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
  'Switch Kanban',
  '11111111-1111-4111-8111-111111111111'
);

INSERT INTO public.boards (id, kanban_id, board_name, is_done_column)
VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'Todo', false),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'Done', true);

INSERT INTO public.kanban_members (kanban_id, user_id, access)
VALUES (
  'aaaaaaaa-0000-4000-8000-000000000001',
  '22222222-2222-4222-8222-222222222222',
  'edit'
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
  '22222222-2222-4222-8222-222222222222',
  $$SELECT public.create_card(
    'bbbbbbbb-0000-4000-8000-000000000001', 'Editor Own', '', 'task'
  )$$
);

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.create_card(
    'bbbbbbbb-0000-4000-8000-000000000001', 'Owner Card', '', 'task'
  )$$
);

-- ---------------------------------------------------------------------------
-- Change other people's cards.
-- ---------------------------------------------------------------------------

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', false, true, true, true, true, false
  )$$
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_card(
      (SELECT id FROM public.cards WHERE card_name = 'Owner Card'), 1, 'Changed', ''
    )$$)$q$,
  'SB008', NULL, 'switch change_others off: an editor cannot edit another person''s card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Owner Card'),
      1,
      'bbbbbbbb-0000-4000-8000-000000000002'::uuid,
      NULL
    )$$)$q$,
  'SB008', NULL, 'switch change_others off: an editor cannot move another person''s card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.set_card_tag(
      (SELECT id FROM public.cards WHERE card_name = 'Owner Card'),
      (SELECT tag_id FROM public.card_tags WHERE tag_name = 'urgent'),
      true
    )$$)$q$,
  'SB008', NULL, 'switch change_others off: an editor cannot tag another person''s card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_card(
      (SELECT id FROM public.cards WHERE card_name = 'Owner Card')
    )$$)$q$,
  'SB008', NULL, 'switch change_others off: an editor cannot delete another person''s card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_card(
      (SELECT id FROM public.cards WHERE card_name = 'Editor Own'), 1, 'Editor Own Edited', ''
    )$$)$q$,
  'switch change_others off: an editor still edits their own card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Editor Own Edited'),
      2,
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid,
      NULL
    )$$)$q$,
  'switch change_others off: an editor still moves their own card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.set_card_tag(
      (SELECT id FROM public.cards WHERE card_name = 'Editor Own Edited'),
      (SELECT tag_id FROM public.card_tags WHERE tag_name = 'urgent'),
      true
    )$$)$q$,
  'switch change_others off: an editor still tags their own card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_card(
      (SELECT id FROM public.cards WHERE card_name = 'Editor Own Edited')
    )$$)$q$,
  'switch change_others off: an editor still deletes their own card'
);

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
    $$SELECT public.update_card(
      (SELECT id FROM public.cards WHERE card_name = 'Owner Card'), 1, 'Owner Card Changed', ''
    )$$)$q$,
  'switch change_others on: an editor edits another person''s card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_card(
      (SELECT id FROM public.cards WHERE card_name = 'Owner Card Changed'),
      2,
      'bbbbbbbb-0000-4000-8000-000000000002'::uuid,
      NULL
    )$$)$q$,
  'switch change_others on: an editor moves another person''s card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.set_card_tag(
      (SELECT id FROM public.cards WHERE card_name = 'Owner Card Changed'),
      (SELECT tag_id FROM public.card_tags WHERE tag_name = 'urgent'),
      true
    )$$)$q$,
  'switch change_others on: an editor tags another person''s card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_card(
      (SELECT id FROM public.cards WHERE card_name = 'Owner Card Changed')
    )$$)$q$,
  'switch change_others on: an editor deletes another person''s card'
);

-- ---------------------------------------------------------------------------
-- Delete cards.
-- ---------------------------------------------------------------------------

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', true, false, true, true, true, false
  )$$
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card(
      'bbbbbbbb-0000-4000-8000-000000000001', 'Delete Test', '', 'task'
    )$$)$q$,
  'switch delete_cards off: an editor still creates a card'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_card(
      (SELECT id FROM public.cards WHERE card_name = 'Delete Test')
    )$$)$q$,
  'SB008', NULL, 'switch delete_cards off: an editor cannot delete a card'
);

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
    $$SELECT public.delete_card(
      (SELECT id FROM public.cards WHERE card_name = 'Delete Test')
    )$$)$q$,
  'switch delete_cards on: an editor deletes a card'
);

-- ---------------------------------------------------------------------------
-- Change columns.
-- ---------------------------------------------------------------------------

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', true, true, true, false, true, false
  )$$
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'Editor Board')$$)$q$,
  'SB008', NULL, 'switch change_columns off: an editor cannot add a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.boards SET board_name = 'Renamed'
      WHERE id = 'bbbbbbbb-0000-4000-8000-000000000001'$$)$q$,
  'SB008', NULL, 'switch change_columns off: an editor cannot rename a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_board('bbbbbbbb-0000-4000-8000-000000000001'::uuid)$$)$q$,
  'SB008', NULL, 'switch change_columns off: an editor cannot move a board'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_board('bbbbbbbb-0000-4000-8000-000000000001'::uuid)$$)$q$,
  'SB008', NULL, 'switch change_columns off: an editor cannot delete a board'
);

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', true, true, true, true, true, false
  )$$
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    $$INSERT INTO public.boards (kanban_id, board_name)
      VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'Editor Board')
      RETURNING id$$
  ),
  1,
  'switch change_columns on: an editor adds a board'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.boards SET board_name = 'Editor Board Renamed'
      WHERE board_name = 'Editor Board'
      RETURNING id$$
  ),
  1,
  'switch change_columns on: an editor renames a board'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.move_board(
      (SELECT id FROM public.boards WHERE board_name = 'Editor Board Renamed'::text),
      'bbbbbbbb-0000-4000-8000-000000000001'::uuid
    )$$)$q$,
  'switch change_columns on: an editor moves a board'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_board(
      (SELECT id FROM public.boards WHERE board_name = 'Editor Board Renamed'::text)
    )$$)$q$,
  'switch change_columns on: an editor deletes an empty board'
);

-- ---------------------------------------------------------------------------
-- Change types and tags.
-- ---------------------------------------------------------------------------

SELECT pg_temp.run_as(
  'authenticated',
  '11111111-1111-4111-8111-111111111111',
  $$SELECT public.update_member(
    'aaaaaaaa-0000-4000-8000-000000000001',
    '22222222-2222-4222-8222-222222222222',
    'edit', true, true, true, true, false, false
  )$$
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001', 'Editor Type', 'white'
    )$$)$q$,
  'SB008', NULL, 'switch change_labels off: an editor cannot create a type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001', 'task', 'Editor Task', 'white'
    )$$)$q$,
  'SB008', NULL, 'switch change_labels off: an editor cannot change a type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001', 'task'
    )$$)$q$,
  'SB008', NULL, 'switch change_labels off: an editor cannot delete a type'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001', 'editor-tag', 'blue'
    )$$)$q$,
  'SB008', NULL, 'switch change_labels off: an editor cannot create a tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001',
      (SELECT tag_id FROM public.card_tags WHERE tag_name = 'urgent'),
      'renamed', 'red'
    )$$)$q$,
  'SB008', NULL, 'switch change_labels off: an editor cannot change a tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001',
      (SELECT tag_id FROM public.card_tags WHERE tag_name = 'urgent')
    )$$)$q$,
  'SB008', NULL, 'switch change_labels off: an editor cannot delete a tag'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card(
      'bbbbbbbb-0000-4000-8000-000000000001', 'Tag Card', '', 'task'
    )$$)$q$,
  'switch change_labels off: an editor still creates a card'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.set_card_tag(
      (SELECT id FROM public.cards WHERE card_name = 'Tag Card'),
      (SELECT tag_id FROM public.card_tags WHERE tag_name = 'urgent'),
      true
    )$$)$q$,
  'switch change_labels off: an editor still uses an existing tag'
);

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
    $$SELECT public.create_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001', 'Editor Type', 'white'
    )$$)$q$,
  'switch change_labels on: an editor creates a type'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001',
      (SELECT type_key FROM public.card_types
       WHERE type_name = 'Editor Type' AND is_deleted = false),
      'Editor Type Two', 'mint'
    )$$)$q$,
  'switch change_labels on: an editor changes a type'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_card_type(
      'aaaaaaaa-0000-4000-8000-000000000001',
      (SELECT type_key FROM public.card_types
       WHERE type_name = 'Editor Type Two' AND is_deleted = false)
    )$$)$q$,
  'switch change_labels on: an editor deletes a type'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.create_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001', 'editor-tag', 'blue'
    )$$)$q$,
  'switch change_labels on: an editor creates a tag'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001',
      (SELECT tag_id FROM public.card_tags
       WHERE tag_name = 'editor-tag' AND is_deleted = false),
      'editor-tag-2', 'violet'
    )$$)$q$,
  'switch change_labels on: an editor changes a tag'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.delete_card_tag(
      'aaaaaaaa-0000-4000-8000-000000000001',
      (SELECT tag_id FROM public.card_tags
       WHERE tag_name = 'editor-tag-2' AND is_deleted = false)
    )$$)$q$,
  'switch change_labels on: an editor deletes a tag'
);

-- ---------------------------------------------------------------------------
-- Invite people: slice 1 stores the switch, but has no invitation action yet.
-- A member can never set it.
-- ---------------------------------------------------------------------------

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$SELECT public.update_member(
      'aaaaaaaa-0000-4000-8000-000000000001',
      '22222222-2222-4222-8222-222222222222',
      'edit', true, true, true, true, true, true
    )$$)$q$,
  'SB008', NULL, 'switch invite: a member cannot turn their own invite switch on'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', '22222222-2222-4222-8222-222222222222',
    $$UPDATE public.kanban_members SET can_invite = true$$)$q$,
  '42501', NULL, 'switch invite: a member cannot write the switch directly'
);

SELECT * FROM finish();

ROLLBACK;
