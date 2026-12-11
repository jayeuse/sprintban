BEGIN;

SELECT plan(67);

-- Transaction-scoped helper so role switches never block pgTAP writes to __tresults__.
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

-- Runs one statement as the signed-in test user.
CREATE FUNCTION pg_temp.run_user(query text)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  PERFORM pg_temp.run_as('authenticated', '11111111-1111-4111-8111-111111111111', query);
END;
$$;

INSERT INTO auth.users (id, email)
VALUES ('11111111-1111-4111-8111-111111111111', 'user-a@example.com');

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'Kanban One', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000002', 'Kanban Full', '11111111-1111-4111-8111-111111111111'),
  ('aaaaaaaa-0000-4000-8000-000000000003', 'Kanban Deleted', '11111111-1111-4111-8111-111111111111');

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES
  ('bbbbbbbb-0000-4000-8000-000000000001', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board One'),
  ('bbbbbbbb-0000-4000-8000-000000000002', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Two'),
  ('bbbbbbbb-0000-4000-8000-000000000003', 'aaaaaaaa-0000-4000-8000-000000000001', 'Board Deleted'),
  ('bbbbbbbb-0000-4000-8000-000000000004', 'aaaaaaaa-0000-4000-8000-000000000003', 'Board Of Deleted Kanban');

INSERT INTO public.cards (id, board_id, card_name, position)
VALUES
  ('cccccccc-0000-4000-8000-000000000001', 'bbbbbbbb-0000-4000-8000-000000000001', 'Card One', 1000),
  ('cccccccc-0000-4000-8000-000000000002', 'bbbbbbbb-0000-4000-8000-000000000001', 'Card Two', 2000),
  ('cccccccc-0000-4000-8000-000000000003', 'bbbbbbbb-0000-4000-8000-000000000002', 'Card Deleted', 1000),
  ('cccccccc-0000-4000-8000-000000000004', 'bbbbbbbb-0000-4000-8000-000000000003', 'Card Deleted Board', 1000),
  ('cccccccc-0000-4000-8000-000000000005', 'bbbbbbbb-0000-4000-8000-000000000004', 'Card Deleted Kanban', 1000);

UPDATE public.cards SET is_deleted = true
WHERE id = 'cccccccc-0000-4000-8000-000000000003';
UPDATE public.boards SET is_deleted = true
WHERE id = 'bbbbbbbb-0000-4000-8000-000000000003';
UPDATE public.kanban SET is_deleted = true
WHERE id = 'aaaaaaaa-0000-4000-8000-000000000003';

-- T1: the table, its access, and no seeded tags.
SELECT columns_are(
  'public',
  'card_tags',
  ARRAY['kanban_id', 'tag_id', 'tag_name', 'colour', 'position',
        'performed_by', 'created_at', 'updated_at', 'is_deleted'],
  'T1: card_tags has the contract columns'
);

SELECT is(
  (SELECT count(*)::integer FROM public.card_tags),
  0,
  'T1: no tag is seeded for a new Kanban'
);

SELECT ok(
  (SELECT relrowsecurity FROM pg_catalog.pg_class WHERE oid = 'public.card_tags'::regclass),
  'T1: card_tags has row level security'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT * FROM public.card_tags$$)$q$,
  'T1: a signed-in user reads card_tags'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$INSERT INTO public.card_tags (kanban_id, tag_name, colour, position)
    VALUES ('aaaaaaaa-0000-4000-8000-000000000001', 'direct', 'red', 1000)$$)$q$,
  '42501',
  NULL,
  'T1: a signed-in user cannot insert a tag directly'
);

SELECT ok(
  NOT has_table_privilege('authenticated', 'public.card_tags', 'update')
  AND NOT has_table_privilege('authenticated', 'public.card_tags', 'delete'),
  'T1: a signed-in user cannot update or delete tags directly'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('anon', NULL, $$SELECT * FROM public.card_tags$$)$q$,
  '42501',
  NULL,
  'T1: anon cannot read card_tags'
);

SELECT ok(
  NOT has_function_privilege('anon', 'public.create_card_tag(uuid, text, text)', 'execute')
  AND NOT has_function_privilege('anon', 'public.update_card_tag(uuid, uuid, text, text)', 'execute')
  AND NOT has_function_privilege('anon', 'public.delete_card_tag(uuid, uuid)', 'execute')
  AND NOT has_function_privilege('anon', 'public.set_card_tag(uuid, uuid, boolean)', 'execute'),
  'T1: anon cannot execute the tag functions'
);

-- T2: the card column.
SELECT col_type_is('public', 'cards', 'tag_ids', 'uuid[]', 'T2: tag_ids is a uuid array');

SELECT col_not_null('public', 'cards', 'tag_ids', 'T2: tag_ids is not null');

SELECT is(
  (SELECT tag_ids FROM public.cards WHERE id = 'cccccccc-0000-4000-8000-000000000001'),
  '{}'::uuid[],
  'T2: a card starts with no tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$UPDATE public.cards SET tag_ids = '{}'
    WHERE id = 'cccccccc-0000-4000-8000-000000000001'$$)$q$,
  '42501',
  NULL,
  'T2: a signed-in user cannot write tag_ids directly'
);

SELECT throws_ok(
  $$UPDATE public.cards
    SET tag_ids = ARRAY[gen_random_uuid(), gen_random_uuid(), gen_random_uuid(), gen_random_uuid()]
    WHERE id = 'cccccccc-0000-4000-8000-000000000001'$$,
  '23514',
  NULL,
  'T2: a card cannot hold 4 tag ids'
);

SELECT throws_ok(
  $$UPDATE public.cards
    SET tag_ids = ARRAY['dddddddd-0000-4000-8000-000000000001',
                        'dddddddd-0000-4000-8000-000000000002',
                        'dddddddd-0000-4000-8000-000000000001']::uuid[]
    WHERE id = 'cccccccc-0000-4000-8000-000000000001'$$,
  '23514',
  NULL,
  'T2: a card cannot hold the same tag id twice'
);

-- T3: create_card_tag.
SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', '  Urgent  ', 'red')$$)$q$,
  'T3: a signed-in user creates a tag'
);

SELECT results_eq(
  $$SELECT tag_name, colour, position, performed_by, is_deleted
    FROM public.card_tags
    WHERE kanban_id = 'aaaaaaaa-0000-4000-8000-000000000001'$$,
  $$VALUES ('Urgent'::text, 'red'::text, 1000,
    '11111111-1111-4111-8111-111111111111'::uuid, false)$$,
  'T3: the name is trimmed and the user is recorded'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'twelve chars', 'black')$$)$q$,
  'T3: a name of 12 characters is accepted'
);

SELECT is(
  (SELECT position FROM public.card_tags WHERE tag_name = 'twelve chars'),
  2000,
  'T3: a new tag goes last'
);

-- T8: refused creates.
SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'URGENT', 'blue')$$)$q$,
  'SB005', NULL, 'T8: a name is unique without regard to case'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'thirteen char', 'blue')$$)$q$,
  '23514', NULL, 'T8: a name of 13 characters is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', '   ', 'blue')$$)$q$,
  '23514', NULL, 'T8: a blank name is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'later', 'yellow')$$)$q$,
  '23514', NULL, 'T8: an unknown colour is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', NULL, 'blue')$$)$q$,
  '23502', NULL, 'T8: a null name is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    NULL, 'later', 'blue')$$)$q$,
  '23502', NULL, 'T8: a null Kanban id is refused'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000003', 'later', 'blue')$$)$q$,
  'SB001', NULL, 'T8: a deleted Kanban is missing'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', NULL, $$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'later', 'blue')$$)$q$,
  '42501', 'not signed in', 'T8: create needs a signed-in user'
);

-- The limit of 8 active tags. A deleted tag does not count.
INSERT INTO public.card_tags (kanban_id, tag_id, tag_name, colour, position, is_deleted)
SELECT
  'aaaaaaaa-0000-4000-8000-000000000002',
  ('eeeeeeee-0000-4000-8000-00000000000' || n)::uuid,
  'tag ' || n,
  'teal',
  n * 1000,
  n = 8
FROM generate_series(1, 8) AS n;

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000002', 'Urgent', 'violet')$$)$q$,
  'T3: the eighth active tag is accepted, with a name used in another Kanban'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000002', 'ninth', 'pink')$$)$q$,
  'SB004', NULL, 'T8: a ninth active tag is refused'
);

-- Fixed ids for the tag tests on Kanban One.
INSERT INTO public.card_tags (kanban_id, tag_id, tag_name, colour, position)
VALUES
  ('aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001', 'alpha', 'red', 3000),
  ('aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000002', 'beta', 'blue', 4000),
  ('aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000003', 'gamma', 'green', 5000),
  ('aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000004', 'delta', 'pink', 6000);

-- T4: update_card_tag.
SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.update_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000004',
    ' Delta ', 'orange')$$)$q$,
  'T4: a tag can change the case of its own name and its colour'
);

SELECT results_eq(
  $$SELECT tag_name, colour, position FROM public.card_tags
    WHERE tag_id = 'dddddddd-0000-4000-8000-000000000004'$$,
  $$VALUES ('Delta'::text, 'orange'::text, 6000)$$,
  'T4: the new name and colour are stored'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.update_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000004',
    'ALPHA', 'orange')$$)$q$,
  'SB005', NULL, 'T8: a rename cannot take a used name'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.update_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000002', 'dddddddd-0000-4000-8000-000000000004',
    'other', 'orange')$$)$q$,
  'SB001', NULL, 'T8: a tag of another Kanban is missing on update'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.update_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000004',
    'Delta', 'brown')$$)$q$,
  '23514', NULL, 'T8: a rename refuses an unknown colour'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.update_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000004',
    'Delta', NULL)$$)$q$,
  '23502', NULL, 'T8: update refuses a null argument'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', NULL, $$SELECT public.update_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000004',
    'Delta', 'red')$$)$q$,
  '42501', 'not signed in', 'T8: update needs a signed-in user'
);

-- T6, T7: set_card_tag.
SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001', true)$$)$q$,
  'T6: a tag can be added to a card'
);

SELECT results_eq(
  $$SELECT tag_ids, version, performed_by FROM public.cards
    WHERE id = 'cccccccc-0000-4000-8000-000000000001'$$,
  $$VALUES (ARRAY['dddddddd-0000-4000-8000-000000000001']::uuid[], 1,
    '11111111-1111-4111-8111-111111111111'::uuid)$$,
  'T6: the card holds the tag and keeps its version'
);

SELECT results_eq(
  $$SELECT event_type, performed_by, event_detail FROM public.events
    WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'$$,
  $$VALUES ('edited'::text, '11111111-1111-4111-8111-111111111111'::uuid,
    '{"changes":{},"tag":{"tag_id":"dddddddd-0000-4000-8000-000000000001","tag_name":"alpha","added":true}}'::jsonb)$$,
  'T7: adding a tag writes one edited event'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$
    SELECT public.set_card_tag(
      'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001', true);
  $$);
  SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000002', false)$$)$q$,
  'T6: adding a present tag and removing an absent tag are accepted'
);

SELECT is(
  (SELECT count(*)::integer FROM public.events
   WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'),
  1,
  'T6: a change of nothing writes no event'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000002', true)$$);
  SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000003', true)$$)$q$,
  'T6: a card takes 3 tags'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000004', true)$$)$q$,
  'SB007', NULL, 'T8: a fourth tag is refused'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000003', true)$$)$q$,
  'T6: adding a present tag to a full card changes nothing'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000002', false)$$)$q$,
  'T6: a tag can be removed from a card'
);

SELECT is(
  (SELECT tag_ids FROM public.cards WHERE id = 'cccccccc-0000-4000-8000-000000000001'),
  ARRAY['dddddddd-0000-4000-8000-000000000001',
        'dddddddd-0000-4000-8000-000000000003']::uuid[],
  'T6: removal keeps the other tags in order'
);

SELECT is(
  (SELECT count(*)::integer FROM public.events
   WHERE card_id = 'cccccccc-0000-4000-8000-000000000001'
     AND event_detail = '{"changes":{},"tag":{"tag_id":"dddddddd-0000-4000-8000-000000000002","tag_name":"beta","added":false}}'::jsonb),
  1,
  'T7: removing a tag writes one edited event'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'eeeeeeee-0000-4000-8000-000000000001', true)$$)$q$,
  'SB001', NULL, 'T6: a tag of another Kanban is missing'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000003', 'dddddddd-0000-4000-8000-000000000001', true)$$)$q$,
  'SB001', NULL, 'T6: a deleted card is missing'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000004', 'dddddddd-0000-4000-8000-000000000001', true)$$)$q$,
  'SB001', NULL, 'T6: a card on a deleted board is missing'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000005', 'dddddddd-0000-4000-8000-000000000001', true)$$)$q$,
  'SB001', NULL, 'T6: a card of a deleted Kanban is missing'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001', NULL)$$)$q$,
  '23502', NULL, 'T8: set_card_tag refuses a null argument'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', NULL, $$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001', false)$$)$q$,
  '42501', 'not signed in', 'T8: set_card_tag needs a signed-in user'
);

-- T9: edit and move keep the tags.
SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.update_card(
    'cccccccc-0000-4000-8000-000000000001', 1, 'Card One Edited', '')$$);
  SELECT pg_temp.run_user($$SELECT public.move_card(
    'cccccccc-0000-4000-8000-000000000001', 2, 'bbbbbbbb-0000-4000-8000-000000000002')$$)$q$,
  'T9: a tagged card can be edited and moved'
);

SELECT results_eq(
  $$SELECT tag_ids, version FROM public.cards
    WHERE id = 'cccccccc-0000-4000-8000-000000000001'$$,
  $$VALUES (ARRAY['dddddddd-0000-4000-8000-000000000001',
                  'dddddddd-0000-4000-8000-000000000003']::uuid[], 3)$$,
  'T9: edit and move keep the tags'
);

-- T5: delete_card_tag.
SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000002', 'dddddddd-0000-4000-8000-000000000001', true)$$)$q$,
  'T5: a second card takes the tag'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.delete_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000002', 'dddddddd-0000-4000-8000-000000000001')$$)$q$,
  'SB001', NULL, 'T8: a tag of another Kanban is missing on delete'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.delete_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', NULL)$$)$q$,
  '23502', NULL, 'T8: delete refuses a null argument'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_as('authenticated', NULL, $$SELECT public.delete_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001')$$)$q$,
  '42501', 'not signed in', 'T8: delete needs a signed-in user'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.delete_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001')$$)$q$,
  'T5: a signed-in user deletes a tag'
);

SELECT ok(
  (SELECT is_deleted FROM public.card_tags
   WHERE tag_id = 'dddddddd-0000-4000-8000-000000000001'),
  'T5: the tag is soft deleted'
);

SELECT results_eq(
  $$SELECT tag_ids, version FROM public.cards
    WHERE id IN ('cccccccc-0000-4000-8000-000000000001',
                 'cccccccc-0000-4000-8000-000000000002')
    ORDER BY id$$,
  $$VALUES
    (ARRAY['dddddddd-0000-4000-8000-000000000003']::uuid[], 3),
    ('{}'::uuid[], 1)$$,
  'T5: the id leaves every card and no version changes'
);

SELECT results_eq(
  $$SELECT card_id, count(*)::integer FROM public.events
    WHERE event_type = 'edited'
      AND event_detail = '{"changes":{},"tag":{"tag_id":"dddddddd-0000-4000-8000-000000000001","tag_name":"alpha","added":false}}'::jsonb
    GROUP BY card_id
    ORDER BY card_id$$,
  $$VALUES
    ('cccccccc-0000-4000-8000-000000000001'::uuid, 1),
    ('cccccccc-0000-4000-8000-000000000002'::uuid, 1)$$,
  'T7: each affected card gets one removed event'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.set_card_tag(
    'cccccccc-0000-4000-8000-000000000002', 'dddddddd-0000-4000-8000-000000000001', true)$$)$q$,
  'SB001', NULL, 'T6: a deleted tag cannot be added'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.delete_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001')$$)$q$,
  'SB001', NULL, 'T8: a deleted tag cannot be deleted again'
);

SELECT throws_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.update_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'dddddddd-0000-4000-8000-000000000001',
    'again', 'red')$$)$q$,
  'SB001', NULL, 'T8: a deleted tag cannot be changed'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.create_card_tag(
    'aaaaaaaa-0000-4000-8000-000000000001', 'alpha', 'red')$$)$q$,
  'T1: the name of a deleted tag is free again'
);

SELECT lives_ok(
  $q$SELECT pg_temp.run_user($$SELECT public.delete_card(
    'cccccccc-0000-4000-8000-000000000001')$$)$q$,
  'T9: a tagged card can be deleted'
);

SELECT * FROM finish();

ROLLBACK;
