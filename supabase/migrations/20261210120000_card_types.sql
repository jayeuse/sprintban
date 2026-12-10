-- Card type: task, bug, story, or chore.

alter table public.cards
  add column card_type text not null default 'task',
  add constraint cards_card_type_check check (
    card_type in ('task', 'bug', 'story', 'chore')
  );

-- Dropped, not replaced: a new parameter would leave an overload that
-- PostgREST cannot choose between.
drop function public.create_card(uuid, text, text);
drop function public.update_card(uuid, integer, text, text);

create function public.create_card(
  p_board_id uuid,
  p_card_name text,
  p_description text default '',
  p_card_type text default 'task'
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

  insert into public.cards (board_id, card_name, description, card_type, position, version)
  values (p_board_id, p_card_name, p_description, p_card_type, v_position, 1)
  returning id into v_card_id;

  insert into public.events (card_id, performed_by, event_type, event_detail)
  values (
    v_card_id,
    auth.uid(),
    'created',
    jsonb_build_object(
      'card_name', p_card_name,
      'board_id', p_board_id,
      'board_name', v_board_name,
      'card_type', p_card_type
    )
  );

  return v_card_id;
end;
$fn$;

revoke all on function public.create_card(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.create_card(uuid, text, text, text)
  to authenticated;

create function public.update_card(
  p_card_id uuid,
  p_version integer,
  p_card_name text,
  p_description text,
  p_card_type text default null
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
  v_card_type text;
  v_new_card_type text;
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

  select c.card_name, c.description, c.card_type, c.version
    into v_card_name, v_description, v_card_type, v_version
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

  v_new_card_type := coalesce(p_card_type, v_card_type);

  if v_card_name is not distinct from p_card_name
    and v_description is not distinct from p_description
    and v_card_type = v_new_card_type then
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

  if v_card_type <> v_new_card_type then
    v_changes := v_changes || jsonb_build_object(
      'card_type',
      jsonb_build_object('from', v_card_type, 'to', v_new_card_type)
    );
  end if;

  update public.cards
  set
    card_name = p_card_name,
    description = p_description,
    card_type = v_new_card_type,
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

revoke all on function public.update_card(uuid, integer, text, text, text)
  from public, anon, authenticated;
grant execute on function public.update_card(uuid, integer, text, text, text)
  to authenticated;
