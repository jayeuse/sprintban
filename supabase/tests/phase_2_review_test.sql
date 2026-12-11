BEGIN;

SELECT plan(5);

-- Shows which row locks this transaction holds.
CREATE EXTENSION IF NOT EXISTS pgrowlocks WITH SCHEMA extensions;

CREATE FUNCTION pg_temp.run_as(target_role text, user_id uuid, query text)
RETURNS void
LANGUAGE plpgsql
AS $$
BEGIN
  PERFORM pg_catalog.set_config('role', target_role, true);
  PERFORM pg_catalog.set_config(
    'request.jwt.claims',
    pg_catalog.json_build_object('sub', user_id, 'role', target_role)::text,
    true
  );
  EXECUTE query;
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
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
    pg_catalog.json_build_object('sub', user_id, 'role', target_role)::text,
    true
  );
  EXECUTE format('with _q as (%s) select count(*)::integer from _q', query) INTO row_count;
  RESET role;
  PERFORM pg_catalog.set_config('request.jwt.claims', '', true);
  RETURN row_count;
END;
$$;

-- An owner, a member who was removed, and a member who is current.
INSERT INTO auth.users (id, email)
VALUES
  ('a1111111-1111-4111-8111-111111111111', 'review-owner@example.com'),
  ('a2222222-2222-4222-8222-222222222222', 'review-removed@example.com'),
  ('a3333333-3333-4333-8333-333333333333', 'review-current@example.com');

INSERT INTO public.kanban (id, kanban_name, owner_id)
VALUES (
  'a4444444-4444-4444-8444-444444444444',
  'Review Kanban',
  'a1111111-1111-4111-8111-111111111111'
);

INSERT INTO public.boards (id, kanban_id, board_name)
VALUES (
  'a5555555-5555-4555-8555-555555555555',
  'a4444444-4444-4444-8444-444444444444',
  'Todo'
);

INSERT INTO public.kanban_members (kanban_id, user_id, access, removed_at)
VALUES
  (
    'a4444444-4444-4444-8444-444444444444',
    'a2222222-2222-4222-8222-222222222222',
    'edit',
    now()
  ),
  (
    'a4444444-4444-4444-8444-444444444444',
    'a3333333-3333-4333-8333-333333333333',
    'edit',
    NULL
  );

SELECT is(
  pg_temp.count_as('authenticated', 'a2222222-2222-4222-8222-222222222222',
    $$SELECT id FROM public.profiles$$),
  1,
  'a removed member sees only their own name'
);

SELECT is(
  pg_temp.count_as('authenticated', 'a3333333-3333-4333-8333-333333333333',
    $$SELECT id FROM public.profiles$$),
  3,
  'a current member sees every name of the Kanban, past members too, for its history'
);

SELECT is(
  pg_temp.count_as('authenticated', 'a1111111-1111-4111-8111-111111111111',
    $$SELECT id FROM public.profiles$$),
  3,
  'the owner sees every name of the Kanban'
);

-- A column rename locks its column, then the Kanban. A card write locks the
-- Kanban, then the column. The card write must take a lock that a rename allows.
SELECT lives_ok(
  $q$SELECT pg_temp.run_as('authenticated', 'a1111111-1111-4111-8111-111111111111',
    $$SELECT public.create_card('a5555555-5555-4555-8555-555555555555', 'Locks')$$)$q$,
  'the owner creates a card'
);

SELECT ok(
  NOT EXISTS (
    SELECT 1
    FROM extensions.pgrowlocks('public.boards') l
    JOIN public.boards b ON b.ctid = l.locked_row
    WHERE b.id = 'a5555555-5555-4555-8555-555555555555'
      AND l.modes && ARRAY['For Update', 'Update']
  ),
  'a card write does not take a lock that blocks a column rename'
);

SELECT * FROM finish();

ROLLBACK;
