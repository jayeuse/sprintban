BEGIN;

SELECT plan(7);

-- The migration runs before any fixture exists in CI, so this test recreates
-- the legacy shape inside the transaction and runs the migration's two data
-- statements against it. The rollback restores the real schema and rows.
INSERT INTO auth.users (id, email, created_at)
VALUES
  (
    '77777777-7777-4777-8777-777777777777',
    'older@example.com',
    '2026-01-01T00:00:00Z'::timestamptz
  ),
  (
    '88888888-8888-4888-8888-888888888888',
    'newer@example.com',
    '2026-06-01T00:00:00Z'::timestamptz
  );

-- A deleted account is older than both. It must not own anything.
INSERT INTO auth.users (id, email, created_at)
VALUES (
  '66666666-6666-4666-8666-666666666666',
  'deleted@example.com',
  '2025-01-01T00:00:00Z'::timestamptz
);

UPDATE public.profiles
SET is_deleted = true
WHERE id = '66666666-6666-4666-8666-666666666666';

ALTER TABLE public.kanban ALTER COLUMN owner_id DROP NOT NULL;

-- The legacy rows were written before this migration, so their audit fields
-- are real. The migration turns the audit triggers off for the backfill.
ALTER TABLE public.kanban DISABLE TRIGGER kanban_set_audit_fields;
ALTER TABLE public.cards DISABLE TRIGGER cards_set_audit_fields;

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES (
  'aaaaaaaa-1111-4000-8000-000000000001',
  'Legacy Kanban',
  NULL
);

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES (
  'bbbbbbbb-1111-4000-8000-000000000001',
  'aaaaaaaa-1111-4000-8000-000000000001',
  'Legacy Board'
);

INSERT INTO public.cards (id, board_id, card_name, position, created_by, performed_by)
VALUES
  (
    'cccccccc-1111-4000-8000-000000000001',
    'bbbbbbbb-1111-4000-8000-000000000001',
    'Legacy Card',
    1000,
    NULL,
    '88888888-8888-4888-8888-888888888888'
  ),
  (
    'cccccccc-1111-4000-8000-000000000002',
    'bbbbbbbb-1111-4000-8000-000000000001',
    'Orphan Card',
    2000,
    NULL,
    NULL
  );

INSERT INTO public.events (id, card_id, performed_by, event_type, event_detail)
VALUES
  (
    'eeeeeeee-1111-4000-8000-000000000001',
    'cccccccc-1111-4000-8000-000000000001',
    '77777777-7777-4777-8777-777777777777',
    'created',
    '{"card_name":"Legacy Card"}'::jsonb
  ),
  (
    'eeeeeeee-1111-4000-8000-000000000002',
    'cccccccc-1111-4000-8000-000000000002',
    '99999999-9999-4999-8999-999999999999',
    'created',
    '{"card_name":"Orphan Card"}'::jsonb
  );

-- The same statements as the Phase 2 migration.
UPDATE public.kanban
SET owner_id = (
  SELECT p.id
  FROM public.profiles p
  JOIN auth.users u ON u.id = p.id
  WHERE NOT p.is_deleted
  ORDER BY u.created_at, p.id
  LIMIT 1
)
WHERE owner_id IS NULL;

UPDATE public.cards c
SET created_by = first_event.performed_by
FROM (
  SELECT DISTINCT ON (e.card_id)
    e.card_id,
    e.performed_by
  FROM public.events e
  WHERE e.event_type = 'created'
  ORDER BY e.card_id, e.created_at, e.id
) first_event
JOIN public.profiles p ON p.id = first_event.performed_by
WHERE first_event.card_id = c.id
  AND c.created_by IS NULL;

SELECT is(
  (SELECT owner_id FROM public.kanban
   WHERE id = 'aaaaaaaa-1111-4000-8000-000000000001'),
  '77777777-7777-4777-8777-777777777777'::uuid,
  'the oldest account becomes the owner of a legacy Kanban'
);

SELECT is(
  (SELECT created_by FROM public.cards
   WHERE id = 'cccccccc-1111-4000-8000-000000000001'),
  '77777777-7777-4777-8777-777777777777'::uuid,
  'a legacy card takes the performer of its created event'
);

SELECT is(
  (SELECT created_by FROM public.cards
   WHERE id = 'cccccccc-1111-4000-8000-000000000002'),
  NULL::uuid,
  'a legacy card keeps no creator when that account no longer exists'
);

SELECT is(
  (SELECT performed_by FROM public.cards
   WHERE id = 'cccccccc-1111-4000-8000-000000000001'),
  '88888888-8888-4888-8888-888888888888'::uuid,
  'the backfill keeps the last performer on a legacy card'
);

SELECT is(
  (SELECT count(*)::integer FROM public.boards
   WHERE kanban_id = 'aaaaaaaa-1111-4000-8000-000000000001'),
  1,
  'the legacy board survives'
);

SELECT is(
  (SELECT count(*)::integer FROM public.cards
   WHERE board_id = 'bbbbbbbb-1111-4000-8000-000000000001'),
  2,
  'every legacy card survives'
);

SELECT is(
  (SELECT count(*)::integer FROM public.events
   WHERE card_id IN (
     'cccccccc-1111-4000-8000-000000000001',
     'cccccccc-1111-4000-8000-000000000002'
   )),
  2,
  'every legacy history line survives'
);

SELECT * FROM finish();

ROLLBACK;
