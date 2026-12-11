BEGIN;

SELECT plan(8);

-- The limit is enforced with a lock on the owner's profile row. A second
-- session is required to prove that two concurrent creates cannot both pass.
-- dblink is part of the Postgres contrib package of the local and CI images.
CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS dblink WITH SCHEMA extensions;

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

-- Both sessions are independent connections, so their commits are real.
-- The cleanup below removes them again before the test ends.
SELECT extensions.dblink_connect(
  'p2_c1',
  format(
    'dbname=%s user=postgres host=%s',
    current_database(),
    coalesce(
      nullif(
        btrim(split_part(current_setting('unix_socket_directories'), ',', 1)),
        ''
      ),
      '/var/run/postgresql'
    )
  )
);

SELECT extensions.dblink_connect(
  'p2_c2',
  format(
    'dbname=%s user=postgres host=%s',
    current_database(),
    coalesce(
      nullif(
        btrim(split_part(current_setting('unix_socket_directories'), ',', 1)),
        ''
      ),
      '/var/run/postgresql'
    )
  )
);

SELECT is(
  extensions.dblink_exec(
    'p2_c1',
    $q$INSERT INTO auth.users (id, email)
       VALUES ('66666666-6666-4666-8666-666666666666', 'concurrent@example.com')$q$
  ),
  'INSERT 0 1',
  'the concurrent owner account is created in the separate session'
);

SELECT is(
  extensions.dblink_exec(
    'p2_c1',
    $q$INSERT INTO public.kanban (kanban_name, owner_id)
       SELECT 'Concurrent Seed ' || n, '66666666-6666-4666-8666-666666666666'
       FROM generate_series(1, 19) AS n$q$
  ),
  'INSERT 0 19',
  'the separate session commits 19 Kanbans for the owner'
);

SELECT is(
  pg_temp.count_as(
    'authenticated',
    '66666666-6666-4666-8666-666666666666',
    'SELECT id FROM public.kanban'
  ),
  19,
  'the concurrent owner sees 19 Kanbans before the race'
);

-- First session: take the twentieth slot but do not commit yet.
SELECT extensions.dblink_exec('p2_c1', 'BEGIN');
SELECT extensions.dblink_exec('p2_c1', 'SET LOCAL ROLE authenticated');
SELECT extensions.dblink_exec(
  'p2_c1',
  $q$SET LOCAL request.jwt.claims = '{"sub":"66666666-6666-4666-8666-666666666666","role":"authenticated"}'$q$
);

SELECT is(
  extensions.dblink_exec(
    'p2_c1',
    $q$INSERT INTO public.kanban (kanban_name) VALUES ('Concurrent Twenty')$q$
  ),
  'INSERT 0 1',
  'the first concurrent create takes the twentieth slot'
);

-- Second session: the same owner tries to create at the same time.
SELECT extensions.dblink_exec('p2_c2', 'BEGIN');
SELECT extensions.dblink_exec('p2_c2', 'SET LOCAL ROLE authenticated');
SELECT extensions.dblink_exec(
  'p2_c2',
  $q$SET LOCAL request.jwt.claims = '{"sub":"66666666-6666-4666-8666-666666666666","role":"authenticated"}'$q$
);

SELECT is(
  extensions.dblink_send_query(
    'p2_c2',
    $q$INSERT INTO public.kanban (kanban_name) VALUES ('Concurrent Twenty One')$q$
  ),
  1,
  'the second concurrent create is sent and waits for the lock'
);

SELECT is(
  extensions.dblink_exec('p2_c1', 'COMMIT'),
  'COMMIT',
  'the first concurrent create commits'
);

SELECT throws_ok(
  $q$SELECT * FROM extensions.dblink_get_result('p2_c2') AS t(value text)$q$,
  'SB009',
  NULL,
  'the second concurrent create counts the committed row and is refused'
);

SELECT extensions.dblink_disconnect('p2_c2');

SELECT is(
  (SELECT count(*)::integer
   FROM public.kanban
   WHERE owner_id = '66666666-6666-4666-8666-666666666666'
     AND is_deleted = false),
  20,
  'exactly 20 active Kanbans remain after the concurrent pair'
);

-- Remove the rows the separate sessions committed.
SELECT extensions.dblink_exec(
  'p2_c1',
  format(
    'DELETE FROM public.card_types WHERE kanban_id IN (SELECT id FROM public.kanban WHERE owner_id = %L)',
    '66666666-6666-4666-8666-666666666666'
  )
);

SELECT extensions.dblink_exec(
  'p2_c1',
  format(
    'DELETE FROM public.kanban WHERE owner_id = %L',
    '66666666-6666-4666-8666-666666666666'
  )
);

SELECT extensions.dblink_exec(
  'p2_c1',
  format(
    'DELETE FROM auth.users WHERE id = %L',
    '66666666-6666-4666-8666-666666666666'
  )
);

SELECT extensions.dblink_disconnect('p2_c1');

SELECT * FROM finish();

ROLLBACK;
