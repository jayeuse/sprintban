-- Custom card types per Kanban. cards.card_type holds the type_key.

create table public.card_types (
  kanban_id uuid not null references public.kanban (id),
  type_key text not null,
  type_name text not null,
  paper text not null,
  position integer not null,
  performed_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  is_deleted boolean not null default false,
  primary key (kanban_id, type_key),
  constraint card_types_type_name_check check (
    char_length(type_name) between 1 and 24
    and type_name = btrim(type_name)
  ),
  constraint card_types_paper_check check (
    paper in (
      'yellow', 'pink', 'blue', 'green', 'orange',
      'purple', 'mint', 'coral', 'white', 'kraft'
    )
  )
);

create unique index card_types_active_name_idx
  on public.card_types (kanban_id, lower(type_name))
  where is_deleted = false;
create index card_types_performed_by_idx on public.card_types (performed_by);

alter table public.card_types enable row level security;

revoke all on table public.card_types from public, anon, authenticated;
grant select on table public.card_types to authenticated;
grant select, insert, update, delete on table public.card_types to service_role;

-- The same read rule as boards.
create policy "authenticated can read card types"
  on public.card_types
  for select
  to authenticated
  using (true);

create trigger card_types_set_audit_fields
  before insert or update on public.card_types
  for each row
  execute function public.set_row_audit_fields();

-- Security definer: the app inserts a Kanban directly and has no insert right
-- on card_types.
create function public.seed_card_types()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
begin
  insert into public.card_types (kanban_id, type_key, type_name, paper, position)
  values
    (new.id, 'task', 'Task', 'yellow', 1000),
    (new.id, 'bug', 'Bug', 'pink', 2000),
    (new.id, 'story', 'Story', 'blue', 3000),
    (new.id, 'chore', 'Chore', 'green', 4000);
  return new;
end;
$fn$;

revoke all on function public.seed_card_types() from public, anon, authenticated;

create trigger kanban_seed_card_types
  after insert on public.kanban
  for each row
  execute function public.seed_card_types();

insert into public.card_types (kanban_id, type_key, type_name, paper, position)
select k.id, s.type_key, s.type_name, s.paper, s.position
from public.kanban k
cross join (
  values
    ('task', 'Task', 'yellow', 1000),
    ('bug', 'Bug', 'pink', 2000),
    ('story', 'Story', 'blue', 3000),
    ('chore', 'Chore', 'green', 4000)
) as s (type_key, type_name, paper, position);

alter table public.cards drop constraint cards_card_type_check;

-- Type writes take the Kanban row lock, as card writes do.

create function public.create_card_type(
  p_kanban_id uuid,
  p_type_name text,
  p_paper text
)
returns text
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_type_name text := btrim(p_type_name);
  v_type_key text := gen_random_uuid()::text;
  v_count integer;
  v_position integer;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  select count(*), coalesce(max(t.position), 0) + 1000
    into v_count, v_position
  from public.card_types t
  where t.kanban_id = p_kanban_id
    and t.is_deleted = false;

  if v_count >= 8 then
    raise exception 'too many card types' using errcode = 'SB004';
  end if;

  if exists (
    select 1
    from public.card_types t
    where t.kanban_id = p_kanban_id
      and t.is_deleted = false
      and lower(t.type_name) = lower(v_type_name)
  ) then
    raise exception 'card type name already used' using errcode = 'SB005';
  end if;

  insert into public.card_types (kanban_id, type_key, type_name, paper, position)
  values (p_kanban_id, v_type_key, v_type_name, p_paper, v_position);

  return v_type_key;
end;
$fn$;

revoke all on function public.create_card_type(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.create_card_type(uuid, text, text)
  to authenticated;

create function public.update_card_type(
  p_kanban_id uuid,
  p_type_key text,
  p_type_name text,
  p_paper text
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_type_name text := btrim(p_type_name);
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.card_types t
  where t.kanban_id = p_kanban_id
    and t.type_key = p_type_key
    and t.is_deleted = false
  for update;

  if not found then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  if exists (
    select 1
    from public.card_types t
    where t.kanban_id = p_kanban_id
      and t.type_key <> p_type_key
      and t.is_deleted = false
      and lower(t.type_name) = lower(v_type_name)
  ) then
    raise exception 'card type name already used' using errcode = 'SB005';
  end if;

  update public.card_types
  set
    type_name = v_type_name,
    paper = p_paper
  where kanban_id = p_kanban_id
    and type_key = p_type_key;
end;
$fn$;

revoke all on function public.update_card_type(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.update_card_type(uuid, text, text, text)
  to authenticated;

create function public.delete_card_type(
  p_kanban_id uuid,
  p_type_key text
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_type_name text;
  v_task_name text;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  select t.type_name
    into v_type_name
  from public.card_types t
  where t.kanban_id = p_kanban_id
    and t.type_key = p_type_key
    and t.is_deleted = false
  for update;

  if not found then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  if p_type_key = 'task' then
    raise exception 'the task type cannot be deleted' using errcode = 'SB006';
  end if;

  select t.type_name
    into v_task_name
  from public.card_types t
  where t.kanban_id = p_kanban_id
    and t.type_key = 'task';

  perform 1
  from public.boards b
  where b.kanban_id = p_kanban_id
  order by b.id
  for update;

  with changed as (
    update public.cards c
    set
      card_type = 'task',
      version = c.version + 1
    from public.boards b
    where b.id = c.board_id
      and b.kanban_id = p_kanban_id
      and c.card_type = p_type_key
      and c.is_deleted = false
    returning c.id
  )
  insert into public.events (card_id, performed_by, event_type, event_detail)
  select
    changed.id,
    auth.uid(),
    'edited',
    jsonb_build_object(
      'changes',
      jsonb_build_object(
        'card_type',
        jsonb_build_object(
          'from', p_type_key,
          'to', 'task',
          'from_name', v_type_name,
          'to_name', v_task_name
        )
      )
    )
  from changed;

  update public.card_types
  set is_deleted = true
  where kanban_id = p_kanban_id
    and type_key = p_type_key;
end;
$fn$;

revoke all on function public.delete_card_type(uuid, text)
  from public, anon, authenticated;
grant execute on function public.delete_card_type(uuid, text)
  to authenticated;

-- Same signatures, so the grants of create_card and update_card stay.

create or replace function public.create_card(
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
  v_card_type_name text;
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

  -- A null type is left to the not-null constraint of cards.card_type.
  select t.type_name
    into v_card_type_name
  from public.card_types t
  where t.kanban_id = v_kanban_id
    and t.type_key = p_card_type
    and t.is_deleted = false;

  if not found and p_card_type is not null then
    raise exception 'unknown card type' using errcode = '23514';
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
      'card_type', p_card_type,
      'card_type_name', v_card_type_name
    )
  );

  return v_card_id;
end;
$fn$;

create or replace function public.update_card(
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
  v_card_type_name text;
  v_new_card_type_name text;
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

  select t.type_name
    into v_new_card_type_name
  from public.card_types t
  where t.kanban_id = v_kanban_id
    and t.type_key = v_new_card_type
    and t.is_deleted = false;

  if not found and p_card_type is not null then
    raise exception 'unknown card type' using errcode = '23514';
  end if;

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
    select t.type_name
      into v_card_type_name
    from public.card_types t
    where t.kanban_id = v_kanban_id
      and t.type_key = v_card_type;

    v_changes := v_changes || jsonb_build_object(
      'card_type',
      jsonb_build_object(
        'from', v_card_type,
        'to', v_new_card_type,
        'from_name', v_card_type_name,
        'to_name', v_new_card_type_name
      )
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
