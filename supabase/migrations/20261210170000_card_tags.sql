-- Tags per Kanban. A card holds up to 3 tag ids in cards.tag_ids.

create table public.card_tags (
  kanban_id uuid not null references public.kanban (id),
  tag_id uuid not null default public.uuid_v7(),
  tag_name text not null,
  colour text not null,
  position integer not null,
  performed_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  is_deleted boolean not null default false,
  primary key (kanban_id, tag_id),
  constraint card_tags_tag_name_check check (
    char_length(tag_name) between 1 and 12
    and tag_name = btrim(tag_name)
  ),
  constraint card_tags_colour_check check (
    colour in (
      'red', 'orange', 'green', 'teal', 'blue', 'violet', 'pink', 'black'
    )
  )
);

create unique index card_tags_active_name_idx
  on public.card_tags (kanban_id, lower(tag_name))
  where is_deleted = false;
create index card_tags_performed_by_idx on public.card_tags (performed_by);

alter table public.card_tags enable row level security;

revoke all on table public.card_tags from public, anon, authenticated;
grant select on table public.card_tags to authenticated;
grant select, insert, update, delete on table public.card_tags to service_role;

-- The same read rule as boards.
create policy "authenticated can read card tags"
  on public.card_tags
  for select
  to authenticated
  using (true);

create trigger card_tags_set_audit_fields
  before insert or update on public.card_tags
  for each row
  execute function public.set_row_audit_fields();

-- authenticated has no write right on cards, so the column needs no grant.
-- A check cannot use a subquery, so the 3 places are compared one by one.
alter table public.cards
  add column tag_ids uuid[] not null default '{}',
  add constraint cards_tag_ids_check check (
    coalesce(array_ndims(tag_ids), 1) = 1
    and cardinality(tag_ids) <= 3
    and array_position(tag_ids, null) is null
    and (cardinality(tag_ids) < 2 or tag_ids[1] <> tag_ids[2])
    and (
      cardinality(tag_ids) < 3
      or (tag_ids[1] <> tag_ids[3] and tag_ids[2] <> tag_ids[3])
    )
  );

-- Tag writes take the Kanban row lock, as card writes do.

create function public.create_card_tag(
  p_kanban_id uuid,
  p_tag_name text,
  p_colour text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_tag_name text := btrim(p_tag_name);
  v_tag_id uuid;
  v_count integer;
  v_position integer;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if p_kanban_id is null or p_tag_name is null or p_colour is null then
    raise exception 'null argument' using errcode = '23502';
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
  from public.card_tags t
  where t.kanban_id = p_kanban_id
    and t.is_deleted = false;

  if v_count >= 8 then
    raise exception 'too many tags' using errcode = 'SB004';
  end if;

  if exists (
    select 1
    from public.card_tags t
    where t.kanban_id = p_kanban_id
      and t.is_deleted = false
      and lower(t.tag_name) = lower(v_tag_name)
  ) then
    raise exception 'tag name already used' using errcode = 'SB005';
  end if;

  insert into public.card_tags (kanban_id, tag_name, colour, position)
  values (p_kanban_id, v_tag_name, p_colour, v_position)
  returning tag_id into v_tag_id;

  return v_tag_id;
end;
$fn$;

revoke all on function public.create_card_tag(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.create_card_tag(uuid, text, text)
  to authenticated;

create function public.update_card_tag(
  p_kanban_id uuid,
  p_tag_id uuid,
  p_tag_name text,
  p_colour text
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_tag_name text := btrim(p_tag_name);
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if p_kanban_id is null or p_tag_id is null
    or p_tag_name is null or p_colour is null then
    raise exception 'null argument' using errcode = '23502';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.card_tags t
  where t.kanban_id = p_kanban_id
    and t.tag_id = p_tag_id
    and t.is_deleted = false
  for update;

  if not found then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  if exists (
    select 1
    from public.card_tags t
    where t.kanban_id = p_kanban_id
      and t.tag_id <> p_tag_id
      and t.is_deleted = false
      and lower(t.tag_name) = lower(v_tag_name)
  ) then
    raise exception 'tag name already used' using errcode = 'SB005';
  end if;

  update public.card_tags
  set
    tag_name = v_tag_name,
    colour = p_colour
  where kanban_id = p_kanban_id
    and tag_id = p_tag_id;
end;
$fn$;

revoke all on function public.update_card_tag(uuid, uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.update_card_tag(uuid, uuid, text, text)
  to authenticated;

create function public.delete_card_tag(
  p_kanban_id uuid,
  p_tag_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_tag_name text;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if p_kanban_id is null or p_tag_id is null then
    raise exception 'null argument' using errcode = '23502';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  select t.tag_name
    into v_tag_name
  from public.card_tags t
  where t.kanban_id = p_kanban_id
    and t.tag_id = p_tag_id
    and t.is_deleted = false
  for update;

  if not found then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.boards b
  where b.kanban_id = p_kanban_id
  order by b.id
  for update;

  -- Deleted cards lose the id too. The version stays.
  with changed as (
    update public.cards c
    set tag_ids = array_remove(c.tag_ids, p_tag_id)
    from public.boards b
    where b.id = c.board_id
      and b.kanban_id = p_kanban_id
      and p_tag_id = any (c.tag_ids)
    returning c.id
  )
  insert into public.events (card_id, performed_by, event_type, event_detail)
  select
    changed.id,
    auth.uid(),
    'edited',
    jsonb_build_object(
      'changes', jsonb_build_object(),
      'tag', jsonb_build_object(
        'tag_id', p_tag_id,
        'tag_name', v_tag_name,
        'added', false
      )
    )
  from changed;

  update public.card_tags
  set is_deleted = true
  where kanban_id = p_kanban_id
    and tag_id = p_tag_id;
end;
$fn$;

revoke all on function public.delete_card_tag(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.delete_card_tag(uuid, uuid)
  to authenticated;

-- Does not change cards.version, so an open card gets no conflict.
create function public.set_card_tag(
  p_card_id uuid,
  p_tag_id uuid,
  p_on boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_board_id uuid;
  v_kanban_id uuid;
  v_tag_ids uuid[];
  v_tag_name text;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if p_card_id is null or p_tag_id is null or p_on is null then
    raise exception 'null argument' using errcode = '23502';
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

  select c.tag_ids
    into v_tag_ids
  from public.cards c
  where c.id = p_card_id
    and c.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select t.tag_name
    into v_tag_name
  from public.card_tags t
  where t.kanban_id = v_kanban_id
    and t.tag_id = p_tag_id
    and t.is_deleted = false;

  if not found then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  if p_on = (p_tag_id = any (v_tag_ids)) then
    return;
  end if;

  if p_on and cardinality(v_tag_ids) >= 3 then
    raise exception 'too many tags on the card' using errcode = 'SB007';
  end if;

  update public.cards
  set tag_ids = case
    when p_on then array_append(v_tag_ids, p_tag_id)
    else array_remove(v_tag_ids, p_tag_id)
  end
  where id = p_card_id;

  insert into public.events (card_id, performed_by, event_type, event_detail)
  values (
    p_card_id,
    auth.uid(),
    'edited',
    jsonb_build_object(
      'changes', jsonb_build_object(),
      'tag', jsonb_build_object(
        'tag_id', p_tag_id,
        'tag_name', v_tag_name,
        'added', p_on
      )
    )
  );
end;
$fn$;

revoke all on function public.set_card_tag(uuid, uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.set_card_tag(uuid, uuid, boolean)
  to authenticated;
