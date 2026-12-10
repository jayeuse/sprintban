-- UUIDv7: 48-bit Unix time in milliseconds, version 7, RFC 9562 variant.
-- Postgres 17 has no built-in uuidv7().
create function public.uuid_v7()
returns uuid
language plpgsql
volatile
set search_path = ''
as $fn$
declare
  v_milliseconds text;
  v_random text;
begin
  v_milliseconds := lpad(
    to_hex(floor(date_part('epoch', clock_timestamp()) * 1000)::bigint),
    12,
    '0'
  );
  v_random := replace(gen_random_uuid()::text, '-', '')
    || replace(gen_random_uuid()::text, '-', '');

  return (
    substr(v_milliseconds, 1, 8)
    || '-'
    || substr(v_milliseconds, 9, 4)
    || '-7'
    || substr(v_random, 1, 3)
    || '-8'
    || substr(v_random, 4, 3)
    || '-'
    || substr(v_random, 7, 12)
  )::uuid;
end;
$fn$;

revoke all on function public.uuid_v7() from public, anon, authenticated;
grant execute on function public.uuid_v7() to authenticated, service_role;

create table public.kanban (
  id uuid primary key default public.uuid_v7(),
  kanban_name text not null,
  performed_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  is_deleted boolean not null default false,
  constraint kanban_name_check check (
    char_length(kanban_name) <= 200
    and btrim(kanban_name) <> ''
  )
);

create index kanban_performed_by_idx on public.kanban (performed_by);

alter table public.kanban enable row level security;

revoke all on table public.kanban from public, anon, authenticated;
grant select on table public.kanban to authenticated;
grant insert (kanban_name) on table public.kanban to authenticated;
grant update (kanban_name, is_deleted) on table public.kanban to authenticated;
grant select, insert, update, delete on table public.kanban to service_role;

create policy "authenticated can read kanbans"
  on public.kanban
  for select
  to authenticated
  using (true);

create policy "authenticated can create kanbans"
  on public.kanban
  for insert
  to authenticated
  with check (true);

create policy "authenticated can update kanbans"
  on public.kanban
  for update
  to authenticated
  using (true)
  with check (true);

create table public.boards (
  id uuid primary key default public.uuid_v7(),
  kanban_id uuid not null references public.kanban (id),
  board_name text not null,
  position integer not null,
  is_done_column boolean not null default false,
  performed_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  is_deleted boolean not null default false,
  constraint boards_board_name_check check (
    char_length(board_name) <= 200
    and btrim(board_name) <> ''
  )
);

create index boards_kanban_id_idx on public.boards (kanban_id);
create index boards_performed_by_idx on public.boards (performed_by);

alter table public.boards enable row level security;

revoke all on table public.boards from public, anon, authenticated;
grant select on table public.boards to authenticated;
grant insert (kanban_id, board_name, is_done_column) on table public.boards to authenticated;
grant update (board_name, is_done_column) on table public.boards to authenticated;
grant select, insert, update, delete on table public.boards to service_role;

create policy "authenticated can read boards"
  on public.boards
  for select
  to authenticated
  using (true);

create policy "authenticated can create boards"
  on public.boards
  for insert
  to authenticated
  with check (true);

create policy "authenticated can update boards"
  on public.boards
  for update
  to authenticated
  using (true)
  with check (true);

create table public.cards (
  id uuid primary key default public.uuid_v7(),
  board_id uuid not null references public.boards (id),
  card_name text not null,
  description text not null default '',
  position integer not null,
  version integer not null default 1,
  performed_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  is_deleted boolean not null default false,
  constraint cards_card_name_check check (
    char_length(card_name) <= 200
    and btrim(card_name) <> ''
  )
);

create index cards_board_id_idx on public.cards (board_id);
create index cards_performed_by_idx on public.cards (performed_by);

alter table public.cards enable row level security;

revoke all on table public.cards from public, anon, authenticated;
grant select on table public.cards to authenticated;
grant select, insert, update, delete on table public.cards to service_role;

create policy "authenticated can read cards"
  on public.cards
  for select
  to authenticated
  using (true);

create function public.set_row_audit_fields()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $fn$
begin
  if tg_op = 'INSERT' then
    new.created_at := clock_timestamp();
  end if;

  new.updated_at := clock_timestamp();
  new.performed_by := auth.uid();
  return new;
end;
$fn$;

revoke all on function public.set_row_audit_fields() from public, anon, authenticated;

create trigger kanban_set_audit_fields
  before insert or update on public.kanban
  for each row
  execute function public.set_row_audit_fields();

create trigger boards_set_audit_fields
  before insert or update on public.boards
  for each row
  execute function public.set_row_audit_fields();

create trigger cards_set_audit_fields
  before insert or update on public.cards
  for each row
  execute function public.set_row_audit_fields();

-- New boards go last in their Kanban. The Kanban row lock serializes writers.
create function public.set_board_position()
returns trigger
language plpgsql
volatile
security definer
set search_path = ''
as $fn$
declare
  v_kanban_is_deleted boolean;
  v_position integer;
begin
  select k.is_deleted
    into v_kanban_is_deleted
  from public.kanban k
  where k.id = new.kanban_id
  for update;

  if not found or v_kanban_is_deleted then
    raise exception 'kanban not found or deleted' using errcode = 'SB001';
  end if;

  select coalesce(max(b.position), 0) + 1000
    into v_position
  from public.boards b
  where b.kanban_id = new.kanban_id
    and b.is_deleted = false;

  new.position := v_position;
  return new;
end;
$fn$;

revoke all on function public.set_board_position() from public, anon, authenticated;

create trigger boards_set_position
  before insert on public.boards
  for each row
  execute function public.set_board_position();

create function public.delete_board(p_board_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_kanban_id uuid;
  v_board_is_deleted boolean;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  select b.kanban_id
    into v_kanban_id
  from public.boards b
  where b.id = p_board_id;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  select b.is_deleted
    into v_board_is_deleted
  from public.boards b
  where b.id = p_board_id
  for update;

  if not found or v_board_is_deleted then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if exists (
    select 1
    from public.cards c
    where c.board_id = p_board_id
      and c.is_deleted = false
  ) then
    raise exception 'board still has cards' using errcode = 'SB002';
  end if;

  update public.boards
  set is_deleted = true
  where id = p_board_id;
end;
$fn$;

revoke all on function public.delete_board(uuid) from public, anon, authenticated;
grant execute on function public.delete_board(uuid) to authenticated;

create function public.move_board(
  p_board_id uuid,
  p_after_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_kanban_id uuid;
  v_board_is_deleted boolean;
  v_after_kanban_id uuid;
  v_after_is_deleted boolean;
  v_after_position integer;
  v_first_position integer;
  v_next_position integer;
  v_new_position integer;
  v_reordered boolean := false;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if p_after_id is not null and p_after_id = p_board_id then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  select b.kanban_id
    into v_kanban_id
  from public.boards b
  where b.id = p_board_id;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  select b.is_deleted
    into v_board_is_deleted
  from public.boards b
  where b.id = p_board_id
  for update;

  if not found or v_board_is_deleted then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if p_after_id is not null then
    select b.kanban_id, b.is_deleted, b.position
      into v_after_kanban_id, v_after_is_deleted, v_after_position
    from public.boards b
    where b.id = p_after_id
    for update;

    if not found
      or v_after_is_deleted
      or v_after_kanban_id <> v_kanban_id then
      raise exception 'board not found' using errcode = 'SB001';
    end if;
  end if;

  if p_after_id is null then
    select min(b.position)
      into v_first_position
    from public.boards b
    where b.kanban_id = v_kanban_id
      and b.is_deleted = false
      and b.id <> p_board_id;

    if v_first_position is null then
      v_new_position := 1000;
    elsif v_first_position > 1 then
      v_new_position := v_first_position / 2;
    else
      v_reordered := true;
    end if;
  else
    select min(b.position)
      into v_next_position
    from public.boards b
    where b.kanban_id = v_kanban_id
      and b.is_deleted = false
      and b.id <> p_board_id
      and b.position > v_after_position;

    if v_next_position is null then
      if v_after_position <= 2147482647 then
        v_new_position := v_after_position + 1000;
      else
        v_reordered := true;
      end if;
    elsif v_next_position - v_after_position > 1 then
      v_new_position := v_after_position + (v_next_position - v_after_position) / 2;
    else
      v_reordered := true;
    end if;
  end if;

  if v_reordered then
    update public.boards b
    set position = ranked.new_position
    from (
      select
        id,
        (row_number() over (order by position, id) * 1000)::integer as new_position
      from public.boards
      where kanban_id = v_kanban_id
        and is_deleted = false
    ) ranked
    where b.id = ranked.id;

    if p_after_id is null then
      select min(b.position)
        into v_first_position
      from public.boards b
      where b.kanban_id = v_kanban_id
        and b.is_deleted = false
        and b.id <> p_board_id;

      if v_first_position is null then
        v_new_position := 1000;
      else
        v_new_position := v_first_position / 2;
      end if;
    else
      select b.position
        into v_after_position
      from public.boards b
      where b.id = p_after_id;

      select min(b.position)
        into v_next_position
      from public.boards b
      where b.kanban_id = v_kanban_id
        and b.is_deleted = false
        and b.id <> p_board_id
        and b.position > v_after_position;

      if v_next_position is null then
        v_new_position := v_after_position + 1000;
      else
        v_new_position := v_after_position + (v_next_position - v_after_position) / 2;
      end if;
    end if;
  end if;

  update public.boards
  set position = v_new_position
  where id = p_board_id;
end;
$fn$;

revoke all on function public.move_board(uuid, uuid) from public, anon, authenticated;
grant execute on function public.move_board(uuid, uuid) to authenticated;
