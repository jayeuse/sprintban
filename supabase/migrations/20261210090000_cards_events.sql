-- Slice 4: cards and card history.

alter table public.cards
  add constraint cards_description_check check (char_length(description) <= 10000);

create table public.events (
  id uuid primary key default public.uuid_v7(),
  card_id uuid not null references public.cards (id),
  performed_by uuid,
  event_type text not null,
  event_detail jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint events_event_type_check check (
    event_type in ('created', 'edited', 'moved')
  )
);

create index events_card_id_created_at_id_idx
  on public.events (card_id, created_at, id);

alter table public.events enable row level security;

revoke all on table public.events from public, anon, authenticated, service_role;
grant select on table public.events to authenticated;
grant select, insert on table public.events to service_role;

create policy "authenticated can read events"
  on public.events
  for select
  to authenticated
  using (true);

-- Events are append-only, also for the table owner. The grants stop the app
-- roles; these triggers stop every role that can reach the table directly.
create function public.refuse_events_change()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $fn$
begin
  raise exception 'events are append-only' using errcode = '42501';
  return null;
end;
$fn$;

revoke all on function public.refuse_events_change()
  from public, anon, authenticated, service_role;

create trigger events_refuse_update_or_delete
  before update or delete on public.events
  for each row
  execute function public.refuse_events_change();

create trigger events_refuse_truncate
  before truncate on public.events
  for each statement
  execute function public.refuse_events_change();

-- Cards are written only through the functions below. The version bump and
-- the events row happen in the function transaction, never in a trigger: the
-- cascade that clears cards.performed_by when a user is deleted is an update
-- and must not create history.

create function public.create_card(
  p_board_id uuid,
  p_card_name text,
  p_description text default ''
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_kanban_id uuid;
  v_board_name text;
  v_position integer;
  v_card_id uuid;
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

  select b.board_name
    into v_board_name
  from public.boards b
  where b.id = p_board_id
    and b.kanban_id = v_kanban_id
    and b.is_deleted = false
  for update;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  select coalesce(max(c.position), 0) + 1000
    into v_position
  from public.cards c
  where c.board_id = p_board_id
    and c.is_deleted = false;

  insert into public.cards (board_id, card_name, description, position, version)
  values (p_board_id, p_card_name, p_description, v_position, 1)
  returning id into v_card_id;

  insert into public.events (card_id, performed_by, event_type, event_detail)
  values (
    v_card_id,
    auth.uid(),
    'created',
    jsonb_build_object(
      'card_name', p_card_name,
      'board_id', p_board_id,
      'board_name', v_board_name
    )
  );

  return v_card_id;
end;
$fn$;

revoke all on function public.create_card(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.create_card(uuid, text, text)
  to authenticated;

create function public.update_card(
  p_card_id uuid,
  p_version integer,
  p_card_name text,
  p_description text
)
returns integer
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_board_id uuid;
  v_kanban_id uuid;
  v_card_name text;
  v_description text;
  v_version integer;
  v_changes jsonb := '{}'::jsonb;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  select c.board_id
    into v_board_id
  from public.cards c
  where c.id = p_card_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select b.kanban_id
    into v_kanban_id
  from public.boards b
  where b.id = v_board_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  -- The card can move between boards until the Kanban lock is held. Read its
  -- current board under that lock, then lock that board and the card.
  select c.board_id
    into v_board_id
  from public.cards c
  where c.id = p_card_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.boards b
  where b.id = v_board_id
    and b.kanban_id = v_kanban_id
    and b.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select c.card_name, c.description, c.version
    into v_card_name, v_description, v_version
  from public.cards c
  where c.id = p_card_id
    and c.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if p_version is null or v_version <> p_version then
    raise exception 'card version is stale' using errcode = 'SB003';
  end if;

  if v_card_name is not distinct from p_card_name
    and v_description is not distinct from p_description then
    return v_version;
  end if;

  if v_card_name is distinct from p_card_name then
    v_changes := v_changes || jsonb_build_object(
      'card_name',
      jsonb_build_object('from', v_card_name, 'to', p_card_name)
    );
  end if;

  if v_description is distinct from p_description then
    v_changes := v_changes || jsonb_build_object(
      'description',
      jsonb_build_object('from', v_description, 'to', p_description)
    );
  end if;

  update public.cards
  set
    card_name = p_card_name,
    description = p_description,
    version = version + 1
  where id = p_card_id;

  insert into public.events (card_id, performed_by, event_type, event_detail)
  values (
    p_card_id,
    auth.uid(),
    'edited',
    jsonb_build_object('changes', v_changes)
  );

  return v_version + 1;
end;
$fn$;

revoke all on function public.update_card(uuid, integer, text, text)
  from public, anon, authenticated;
grant execute on function public.update_card(uuid, integer, text, text)
  to authenticated;

create function public.move_card(
  p_card_id uuid,
  p_version integer,
  p_board_id uuid,
  p_after_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_board_id uuid;
  v_kanban_id uuid;
  v_board_name text;
  v_position integer;
  v_version integer;
  v_target_kanban_id uuid;
  v_target_board_name text;
  v_after_board_id uuid;
  v_after_is_deleted boolean;
  v_after_position integer;
  v_previous_id uuid;
  v_first_position integer;
  v_next_position integer;
  v_new_position integer;
  v_reordered boolean := false;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  select c.board_id
    into v_board_id
  from public.cards c
  where c.id = p_card_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select b.kanban_id
    into v_kanban_id
  from public.boards b
  where b.id = v_board_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  -- Read the current source board under the Kanban lock, then lock it.
  select c.board_id
    into v_board_id
  from public.cards c
  where c.id = p_card_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select b.board_name
    into v_board_name
  from public.boards b
  where b.id = v_board_id
    and b.kanban_id = v_kanban_id
    and b.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  -- Check the target board before locking it, so a board of another Kanban is
  -- refused without taking its row lock.
  select b.kanban_id
    into v_target_kanban_id
  from public.boards b
  where b.id = p_board_id;

  if not found or v_target_kanban_id <> v_kanban_id then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  select b.kanban_id, b.board_name
    into v_target_kanban_id, v_target_board_name
  from public.boards b
  where b.id = p_board_id
    and b.is_deleted = false
  for update;

  if not found or v_target_kanban_id <> v_kanban_id then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  select c.position, c.version
    into v_position, v_version
  from public.cards c
  where c.id = p_card_id
    and c.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if p_version is null or v_version <> p_version then
    raise exception 'card version is stale' using errcode = 'SB003';
  end if;

  if p_after_id is not null and p_after_id = p_card_id then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if p_after_id is not null then
    select c.board_id, c.is_deleted, c.position
      into v_after_board_id, v_after_is_deleted, v_after_position
    from public.cards c
    where c.id = p_after_id
    for update;

    if not found
      or v_after_is_deleted
      or v_after_board_id <> p_board_id then
      raise exception 'card not found' using errcode = 'SB001';
    end if;
  end if;

  select c.id
    into v_previous_id
  from public.cards c
  where c.board_id = v_board_id
    and c.is_deleted = false
    and c.id <> p_card_id
    and (c.position, c.id) < (v_position, p_card_id)
  order by c.position desc, c.id desc
  limit 1;

  if p_board_id = v_board_id
    and v_previous_id is not distinct from p_after_id then
    return v_version;
  end if;

  if p_after_id is null then
    select min(c.position)
      into v_first_position
    from public.cards c
    where c.board_id = p_board_id
      and c.is_deleted = false
      and c.id <> p_card_id;

    if v_first_position is null then
      v_new_position := 1000;
    elsif v_first_position > 1 then
      v_new_position := v_first_position / 2;
    else
      v_reordered := true;
    end if;
  else
    select min(c.position)
      into v_next_position
    from public.cards c
    where c.board_id = p_board_id
      and c.is_deleted = false
      and c.id <> p_card_id
      and c.position > v_after_position;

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
    update public.cards c
    set position = ranked.new_position
    from (
      select
        id,
        (row_number() over (order by position, id) * 1000)::integer as new_position
      from public.cards
      where board_id = p_board_id
        and is_deleted = false
        and id <> p_card_id
    ) ranked
    where c.id = ranked.id;

    if p_after_id is null then
      select min(c.position)
        into v_first_position
      from public.cards c
      where c.board_id = p_board_id
        and c.is_deleted = false
        and c.id <> p_card_id;

      if v_first_position is null then
        v_new_position := 1000;
      else
        v_new_position := v_first_position / 2;
      end if;
    else
      select c.position
        into v_after_position
      from public.cards c
      where c.id = p_after_id;

      select min(c.position)
        into v_next_position
      from public.cards c
      where c.board_id = p_board_id
        and c.is_deleted = false
        and c.id <> p_card_id
        and c.position > v_after_position;

      if v_next_position is null then
        v_new_position := v_after_position + 1000;
      else
        v_new_position := v_after_position + (v_next_position - v_after_position) / 2;
      end if;
    end if;
  end if;

  update public.cards
  set
    board_id = p_board_id,
    position = v_new_position,
    version = version + 1
  where id = p_card_id;

  insert into public.events (card_id, performed_by, event_type, event_detail)
  values (
    p_card_id,
    auth.uid(),
    'moved',
    jsonb_build_object(
      'from_board_id', v_board_id,
      'from_board_name', v_board_name,
      'to_board_id', p_board_id,
      'to_board_name', v_target_board_name
    )
  );

  return v_version + 1;
end;
$fn$;

revoke all on function public.move_card(uuid, integer, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.move_card(uuid, integer, uuid, uuid)
  to authenticated;

create function public.delete_card(p_card_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_board_id uuid;
  v_kanban_id uuid;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  select c.board_id
    into v_board_id
  from public.cards c
  where c.id = p_card_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select b.kanban_id
    into v_kanban_id
  from public.boards b
  where b.id = v_board_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select c.board_id
    into v_board_id
  from public.cards c
  where c.id = p_card_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.boards b
  where b.id = v_board_id
    and b.kanban_id = v_kanban_id
    and b.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.cards c
  where c.id = p_card_id
    and c.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  update public.cards
  set is_deleted = true
  where id = p_card_id;
end;
$fn$;

revoke all on function public.delete_card(uuid)
  from public, anon, authenticated;
grant execute on function public.delete_card(uuid)
  to authenticated;
