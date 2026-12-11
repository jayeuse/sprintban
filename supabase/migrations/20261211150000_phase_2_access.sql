-- Phase 2, slice 1: owners, members, switches, and the database access rules.
--
-- The browser holds the publishable key and can call every exposed table and
-- function directly. Every rule below therefore lives in the database.

create schema if not exists private;

revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;

-- ---------------------------------------------------------------------------
-- Owners and card creators on the existing tables.
-- ---------------------------------------------------------------------------

alter table public.kanban
  add column owner_id uuid;

-- The oldest account becomes the owner of every existing Kanban. The account
-- age comes from auth.users: profiles.created_at can be identical for accounts
-- that were created in one batch.
--
-- The audit trigger is off for the backfill: it would otherwise replace every
-- Kanban's performed_by with null (the migration has no signed-in user) and
-- move updated_at.
alter table public.kanban disable trigger kanban_set_audit_fields;

do $fn$
declare
  v_owner_id uuid;
begin
  select p.id
    into v_owner_id
  from public.profiles p
  join auth.users u on u.id = p.id
  where not p.is_deleted
  order by u.created_at, p.id
  limit 1;

  if v_owner_id is not null then
    update public.kanban
    set owner_id = v_owner_id
    where owner_id is null;
  end if;

  if exists (select 1 from public.kanban where owner_id is null) then
    raise exception 'phase 2: an existing Kanban has no account to own it';
  end if;
end;
$fn$;

alter table public.kanban enable trigger kanban_set_audit_fields;

alter table public.kanban
  alter column owner_id set default auth.uid(),
  alter column owner_id set not null,
  add constraint kanban_owner_id_fkey
    foreign key (owner_id) references public.profiles (id);

create index kanban_owner_id_idx on public.kanban (owner_id);

alter table public.cards
  add column created_by uuid references public.profiles (id) on delete set null;

-- Existing cards take the performer of their first created event, when that
-- account still exists. An event by a deleted account keeps no foreign key,
-- so those cards stay without a creator. The audit trigger is off so the
-- existing performed_by and updated_at stay as they were.
alter table public.cards disable trigger cards_set_audit_fields;

update public.cards c
set created_by = first_event.performed_by
from (
  select distinct on (e.card_id)
    e.card_id,
    e.performed_by
  from public.events e
  where e.event_type = 'created'
  order by e.card_id, e.created_at, e.id
) first_event
join public.profiles p on p.id = first_event.performed_by
where first_event.card_id = c.id
  and c.created_by is null;

alter table public.cards enable trigger cards_set_audit_fields;

create index cards_created_by_idx on public.cards (created_by);

-- ---------------------------------------------------------------------------
-- Members and their log.
-- ---------------------------------------------------------------------------

create table public.kanban_members (
  kanban_id uuid not null references public.kanban (id) on delete cascade,
  user_id uuid not null references public.profiles (id) on delete cascade,
  access text not null,
  can_change_others boolean not null default true,
  can_delete_cards boolean not null default true,
  can_move_done boolean not null default true,
  can_change_columns boolean not null default true,
  can_change_labels boolean not null default true,
  can_invite boolean not null default false,
  removed_at timestamptz,
  performed_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (kanban_id, user_id),
  constraint kanban_members_access_check check (access in ('edit', 'view'))
);

create index kanban_members_user_id_idx on public.kanban_members (user_id);
create index kanban_members_performed_by_idx on public.kanban_members (performed_by);

alter table public.kanban_members enable row level security;

revoke all on table public.kanban_members from public, anon, authenticated;
grant select on table public.kanban_members to authenticated;
grant select, insert, update, delete on table public.kanban_members to service_role;

create table public.member_log (
  id uuid primary key default public.uuid_v7(),
  kanban_id uuid not null references public.kanban (id),
  subject_id uuid not null,
  performed_by uuid,
  event_type text not null,
  event_detail jsonb not null,
  created_at timestamptz not null default clock_timestamp(),
  constraint member_log_event_type_check check (
    event_type in ('member_added', 'access_changed', 'member_removed', 'member_left')
  )
);

create index member_log_kanban_id_created_at_id_idx
  on public.member_log (kanban_id, created_at, id);

alter table public.member_log enable row level security;

revoke all on table public.member_log
  from public, anon, authenticated, service_role;
grant select on table public.member_log to authenticated;
grant select, insert on table public.member_log to service_role;

-- Append-only for every role that can reach the table directly, as events.
create function public.refuse_member_log_change()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $fn$
begin
  raise exception 'member_log is append-only' using errcode = '42501';
  return null;
end;
$fn$;

revoke all on function public.refuse_member_log_change()
  from public, anon, authenticated, service_role;

create trigger member_log_refuse_update_or_delete
  before update or delete on public.member_log
  for each row
  execute function public.refuse_member_log_change();

create trigger member_log_refuse_truncate
  before truncate on public.member_log
  for each statement
  execute function public.refuse_member_log_change();

-- The owner has no membership row, so switches can never outrank the owner.
create function private.refuse_owner_membership()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
begin
  if exists (
    select 1
    from public.kanban k
    where k.id = new.kanban_id
      and k.owner_id = new.user_id
  ) then
    raise exception 'the owner is not a member' using errcode = '23514';
  end if;

  return new;
end;
$fn$;

revoke all on function private.refuse_owner_membership()
  from public, anon, authenticated;

create trigger kanban_members_refuse_owner
  before insert or update on public.kanban_members
  for each row
  execute function private.refuse_owner_membership();

create trigger kanban_members_set_audit_fields
  before insert or update on public.kanban_members
  for each row
  execute function public.set_row_audit_fields();

-- ---------------------------------------------------------------------------
-- The one permission question: may this caller do this on this Kanban?
--
-- It runs as its owner so policies never recurse into the tables they guard.
-- It only answers about auth.uid(); a caller cannot ask about another person.
-- ---------------------------------------------------------------------------

create function private.kanban_permission(
  p_kanban_id uuid,
  p_permission text
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_user_id uuid := auth.uid();
  v_owner_id uuid;
  v_access text;
  v_can_change_others boolean;
  v_can_delete_cards boolean;
  v_can_move_done boolean;
  v_can_change_columns boolean;
  v_can_change_labels boolean;
  v_can_invite boolean;
begin
  if v_user_id is null or p_kanban_id is null or p_permission is null then
    return false;
  end if;

  select k.owner_id
    into v_owner_id
  from public.kanban k
  where k.id = p_kanban_id;

  if not found then
    return false;
  end if;

  if v_owner_id = v_user_id then
    return true;
  end if;

  select
    m.access,
    m.can_change_others,
    m.can_delete_cards,
    m.can_move_done,
    m.can_change_columns,
    m.can_change_labels,
    m.can_invite
  into
    v_access,
    v_can_change_others,
    v_can_delete_cards,
    v_can_move_done,
    v_can_change_columns,
    v_can_change_labels,
    v_can_invite
  from public.kanban_members m
  where m.kanban_id = p_kanban_id
    and m.user_id = v_user_id
    and m.removed_at is null;

  if not found then
    return false;
  end if;

  if p_permission = 'read' then
    return true;
  end if;

  -- A switch has an effect only when the member can edit.
  if v_access <> 'edit' then
    return false;
  end if;

  case p_permission
    when 'write' then
      return true;
    when 'change_others' then
      return v_can_change_others;
    when 'delete_cards' then
      return v_can_delete_cards;
    when 'move_done' then
      return v_can_move_done;
    when 'change_columns' then
      return v_can_change_columns;
    when 'change_labels' then
      return v_can_change_labels;
    when 'invite' then
      return v_can_invite;
    else
      return false;
  end case;
end;
$fn$;

revoke all on function private.kanban_permission(uuid, text)
  from public, anon, authenticated;
grant execute on function private.kanban_permission(uuid, text)
  to authenticated;

create function private.card_permission(
  p_card_id uuid,
  p_permission text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $fn$
  select coalesce(
    (
      select private.kanban_permission(b.kanban_id, p_permission)
      from public.cards c
      join public.boards b on b.id = c.board_id
      where c.id = p_card_id
    ),
    false
  );
$fn$;

revoke all on function private.card_permission(uuid, text)
  from public, anon, authenticated;
grant execute on function private.card_permission(uuid, text)
  to authenticated;

-- A person sees their own name. The owner and the current members of a Kanban
-- also see the names of everyone who is or was on it, for its history.
create function private.profile_visible(p_profile_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $fn$
  select p_profile_id is not null
    and (
      p_profile_id = auth.uid()
      or exists (
        select 1
        from public.kanban k
        where (
          k.owner_id = auth.uid()
          or exists (
            select 1
            from public.kanban_members me
            where me.kanban_id = k.id
              and me.user_id = auth.uid()
              and me.removed_at is null
          )
        )
        and (
          k.owner_id = p_profile_id
          or exists (
            select 1
            from public.kanban_members them
            where them.kanban_id = k.id
              and them.user_id = p_profile_id
          )
        )
      )
    );
$fn$;

revoke all on function private.profile_visible(uuid)
  from public, anon, authenticated;
grant execute on function private.profile_visible(uuid)
  to authenticated;

-- 20 owned Kanbans that are not deleted. The profile row lock serializes
-- concurrent creates for one owner, so two requests cannot both pass the count.
create function private.enforce_kanban_limit()
returns trigger
language plpgsql
volatile
security definer
set search_path = ''
as $fn$
declare
  v_user_id uuid := auth.uid();
begin
  -- The system and migrations may seed rows; signed-in people may not.
  if v_user_id is null then
    return new;
  end if;

  -- Of the updates, only restoring a deleted Kanban takes a slot.
  if tg_op = 'UPDATE' then
    if not (old.is_deleted and not new.is_deleted) then
      return new;
    end if;
  end if;

  if new.owner_id is distinct from v_user_id then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.profiles p
  where p.id = v_user_id
  for update;

  if not found then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if (
    select count(*)
    from public.kanban k
    where k.owner_id = v_user_id
      and k.is_deleted = false
  ) >= 20 then
    raise exception 'kanban limit reached' using errcode = 'SB009';
  end if;

  return new;
end;
$fn$;

revoke all on function private.enforce_kanban_limit()
  from public, anon, authenticated;

create trigger kanban_enforce_limit
  before insert or update of is_deleted on public.kanban
  for each row
  execute function private.enforce_kanban_limit();

-- Adding, renaming, moving, or deleting a column needs the switch on. Marking
-- or unmarking Done, and creating a Done column, is for the owner alone.
create function private.enforce_board_action()
returns trigger
language plpgsql
volatile
security definer
set search_path = ''
as $fn$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    return new;
  end if;

  if tg_op = 'INSERT' then
    -- Refuse a stranger before taking a lock on someone else's Kanban.
    if not private.kanban_permission(new.kanban_id, 'read') then
      raise exception 'kanban not found' using errcode = 'SB001';
    end if;

    perform 1
    from public.kanban k
    where k.id = new.kanban_id
      and k.is_deleted = false
    for update;

    if not found then
      raise exception 'kanban not found' using errcode = 'SB001';
    end if;

    if not private.kanban_permission(new.kanban_id, 'read') then
      raise exception 'kanban not found' using errcode = 'SB001';
    end if;

    if not private.kanban_permission(new.kanban_id, 'change_columns') then
      raise exception 'not allowed' using errcode = 'SB008';
    end if;

    if new.is_done_column
      and not private.kanban_permission(new.kanban_id, 'owner') then
      raise exception 'not allowed' using errcode = 'SB008';
    end if;

    return new;
  end if;

  if not private.kanban_permission(old.kanban_id, 'read') then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = old.kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(old.kanban_id, 'read') then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if new.kanban_id is distinct from old.kanban_id then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(old.kanban_id, 'change_columns') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if new.is_done_column is distinct from old.is_done_column
    and not private.kanban_permission(old.kanban_id, 'owner') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  return new;
end;
$fn$;

revoke all on function private.enforce_board_action()
  from public, anon, authenticated;

create trigger boards_enforce_action
  before insert or update on public.boards
  for each row
  execute function private.enforce_board_action();

-- ---------------------------------------------------------------------------
-- Row level security. Grants decide the role; these policies decide the rows.
-- ---------------------------------------------------------------------------

drop policy if exists "authenticated can read kanbans" on public.kanban;
drop policy if exists "authenticated can create kanbans" on public.kanban;
drop policy if exists "authenticated can update kanbans" on public.kanban;

-- The owner comparison is on the row itself, so `insert ... returning` works.
create policy "kanbans visible to owner or member"
  on public.kanban
  for select
  to authenticated
  using (
    owner_id = (select auth.uid())
    or private.kanban_permission(id, 'read')
  );

create policy "kanbans created by the signed-in person"
  on public.kanban
  for insert
  to authenticated
  with check (owner_id = (select auth.uid()));

create policy "kanbans changed by the owner"
  on public.kanban
  for update
  to authenticated
  using (owner_id = (select auth.uid()))
  with check (owner_id = (select auth.uid()));

drop policy if exists "authenticated can read boards" on public.boards;
drop policy if exists "authenticated can create boards" on public.boards;
drop policy if exists "authenticated can update boards" on public.boards;

create policy "boards visible to kanban people"
  on public.boards
  for select
  to authenticated
  using (private.kanban_permission(kanban_id, 'read'));

create policy "boards created by kanban people"
  on public.boards
  for insert
  to authenticated
  with check (private.kanban_permission(kanban_id, 'read'));

create policy "boards changed by kanban people"
  on public.boards
  for update
  to authenticated
  using (private.kanban_permission(kanban_id, 'read'))
  with check (private.kanban_permission(kanban_id, 'read'));

drop policy if exists "authenticated can read cards" on public.cards;

create policy "cards visible to kanban people"
  on public.cards
  for select
  to authenticated
  using (private.card_permission(id, 'read'));

drop policy if exists "authenticated can read events" on public.events;

create policy "events visible to kanban people"
  on public.events
  for select
  to authenticated
  using (private.card_permission(card_id, 'read'));

drop policy if exists "authenticated can read card types" on public.card_types;

create policy "card types visible to kanban people"
  on public.card_types
  for select
  to authenticated
  using (private.kanban_permission(kanban_id, 'read'));

drop policy if exists "authenticated can read card tags" on public.card_tags;

create policy "card tags visible to kanban people"
  on public.card_tags
  for select
  to authenticated
  using (private.kanban_permission(kanban_id, 'read'));

create policy "kanban members visible to kanban people"
  on public.kanban_members
  for select
  to authenticated
  using (private.kanban_permission(kanban_id, 'read'));

create policy "member log visible to the owner"
  on public.member_log
  for select
  to authenticated
  using (private.kanban_permission(kanban_id, 'owner'));

drop policy if exists "authenticated users can view all profiles" on public.profiles;

create policy "profiles visible to self and shared kanban people"
  on public.profiles
  for select
  to authenticated
  using (
    id = (select auth.uid())
    or private.profile_visible(id)
  );

-- ---------------------------------------------------------------------------
-- Member management. Only the owner changes a member; a member may leave.
-- ---------------------------------------------------------------------------

create function public.update_member(
  p_kanban_id uuid,
  p_user_id uuid,
  p_access text,
  p_can_change_others boolean,
  p_can_delete_cards boolean,
  p_can_move_done boolean,
  p_can_change_columns boolean,
  p_can_change_labels boolean,
  p_can_invite boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_access text;
  v_can_change_others boolean;
  v_can_delete_cards boolean;
  v_can_move_done boolean;
  v_can_change_columns boolean;
  v_can_change_labels boolean;
  v_can_invite boolean;
  v_old jsonb;
  v_new jsonb;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'owner') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'owner') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  select
    m.access,
    m.can_change_others,
    m.can_delete_cards,
    m.can_move_done,
    m.can_change_columns,
    m.can_change_labels,
    m.can_invite
  into
    v_access,
    v_can_change_others,
    v_can_delete_cards,
    v_can_move_done,
    v_can_change_columns,
    v_can_change_labels,
    v_can_invite
  from public.kanban_members m
  where m.kanban_id = p_kanban_id
    and m.user_id = p_user_id
    and m.removed_at is null
  for update;

  if not found then
    raise exception 'member not found' using errcode = 'SB001';
  end if;

  if v_access = p_access
    and v_can_change_others = p_can_change_others
    and v_can_delete_cards = p_can_delete_cards
    and v_can_move_done = p_can_move_done
    and v_can_change_columns = p_can_change_columns
    and v_can_change_labels = p_can_change_labels
    and v_can_invite = p_can_invite then
    return;
  end if;

  v_old := jsonb_build_object(
    'access', v_access,
    'can_change_others', v_can_change_others,
    'can_delete_cards', v_can_delete_cards,
    'can_move_done', v_can_move_done,
    'can_change_columns', v_can_change_columns,
    'can_change_labels', v_can_change_labels,
    'can_invite', v_can_invite,
    'removed_at', null
  );

  update public.kanban_members
  set
    access = p_access,
    can_change_others = p_can_change_others,
    can_delete_cards = p_can_delete_cards,
    can_move_done = p_can_move_done,
    can_change_columns = p_can_change_columns,
    can_change_labels = p_can_change_labels,
    can_invite = p_can_invite,
    performed_by = auth.uid()
  where kanban_id = p_kanban_id
    and user_id = p_user_id;

  v_new := jsonb_build_object(
    'access', p_access,
    'can_change_others', p_can_change_others,
    'can_delete_cards', p_can_delete_cards,
    'can_move_done', p_can_move_done,
    'can_change_columns', p_can_change_columns,
    'can_change_labels', p_can_change_labels,
    'can_invite', p_can_invite,
    'removed_at', null
  );

  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  values (
    p_kanban_id,
    p_user_id,
    auth.uid(),
    'access_changed',
    jsonb_build_object('from', v_old, 'to', v_new)
  );
end;
$fn$;

revoke all on function public.update_member(
  uuid, uuid, text, boolean, boolean, boolean, boolean, boolean, boolean
) from public, anon, authenticated;
grant execute on function public.update_member(
  uuid, uuid, text, boolean, boolean, boolean, boolean, boolean, boolean
) to authenticated;

create function public.remove_member(
  p_kanban_id uuid,
  p_user_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_access text;
  v_can_change_others boolean;
  v_can_delete_cards boolean;
  v_can_move_done boolean;
  v_can_change_columns boolean;
  v_can_change_labels boolean;
  v_can_invite boolean;
  v_removed_at timestamptz := clock_timestamp();
  v_old jsonb;
  v_new jsonb;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'owner') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'owner') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  select
    m.access,
    m.can_change_others,
    m.can_delete_cards,
    m.can_move_done,
    m.can_change_columns,
    m.can_change_labels,
    m.can_invite
  into
    v_access,
    v_can_change_others,
    v_can_delete_cards,
    v_can_move_done,
    v_can_change_columns,
    v_can_change_labels,
    v_can_invite
  from public.kanban_members m
  where m.kanban_id = p_kanban_id
    and m.user_id = p_user_id
    and m.removed_at is null
  for update;

  if not found then
    raise exception 'member not found' using errcode = 'SB001';
  end if;

  v_old := jsonb_build_object(
    'access', v_access,
    'can_change_others', v_can_change_others,
    'can_delete_cards', v_can_delete_cards,
    'can_move_done', v_can_move_done,
    'can_change_columns', v_can_change_columns,
    'can_change_labels', v_can_change_labels,
    'can_invite', v_can_invite,
    'removed_at', null
  );

  update public.kanban_members
  set
    removed_at = v_removed_at,
    performed_by = auth.uid()
  where kanban_id = p_kanban_id
    and user_id = p_user_id;

  v_new := jsonb_build_object(
    'access', v_access,
    'can_change_others', v_can_change_others,
    'can_delete_cards', v_can_delete_cards,
    'can_move_done', v_can_move_done,
    'can_change_columns', v_can_change_columns,
    'can_change_labels', v_can_change_labels,
    'can_invite', v_can_invite,
    'removed_at', v_removed_at
  );

  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  values (
    p_kanban_id,
    p_user_id,
    auth.uid(),
    'member_removed',
    jsonb_build_object('from', v_old, 'to', v_new)
  );
end;
$fn$;

revoke all on function public.remove_member(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.remove_member(uuid, uuid)
  to authenticated;

create function public.leave_kanban(p_kanban_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_user_id uuid := auth.uid();
  v_access text;
  v_can_change_others boolean;
  v_can_delete_cards boolean;
  v_can_move_done boolean;
  v_can_change_columns boolean;
  v_can_change_labels boolean;
  v_can_invite boolean;
  v_removed_at timestamptz := clock_timestamp();
  v_old jsonb;
  v_new jsonb;
begin
  if v_user_id is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if private.kanban_permission(p_kanban_id, 'owner') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if private.kanban_permission(p_kanban_id, 'owner') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  select
    m.access,
    m.can_change_others,
    m.can_delete_cards,
    m.can_move_done,
    m.can_change_columns,
    m.can_change_labels,
    m.can_invite
  into
    v_access,
    v_can_change_others,
    v_can_delete_cards,
    v_can_move_done,
    v_can_change_columns,
    v_can_change_labels,
    v_can_invite
  from public.kanban_members m
  where m.kanban_id = p_kanban_id
    and m.user_id = v_user_id
    and m.removed_at is null
  for update;

  if not found then
    raise exception 'member not found' using errcode = 'SB001';
  end if;

  v_old := jsonb_build_object(
    'access', v_access,
    'can_change_others', v_can_change_others,
    'can_delete_cards', v_can_delete_cards,
    'can_move_done', v_can_move_done,
    'can_change_columns', v_can_change_columns,
    'can_change_labels', v_can_change_labels,
    'can_invite', v_can_invite,
    'removed_at', null
  );

  update public.kanban_members
  set
    removed_at = v_removed_at,
    performed_by = v_user_id
  where kanban_id = p_kanban_id
    and user_id = v_user_id;

  v_new := jsonb_build_object(
    'access', v_access,
    'can_change_others', v_can_change_others,
    'can_delete_cards', v_can_delete_cards,
    'can_move_done', v_can_move_done,
    'can_change_columns', v_can_change_columns,
    'can_change_labels', v_can_change_labels,
    'can_invite', v_can_invite,
    'removed_at', v_removed_at
  );

  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  values (
    p_kanban_id,
    v_user_id,
    v_user_id,
    'member_left',
    jsonb_build_object('from', v_old, 'to', v_new)
  );
end;
$fn$;

revoke all on function public.leave_kanban(uuid)
  from public, anon, authenticated;
grant execute on function public.leave_kanban(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- Board writes keep the existing lock order: the Kanban row first, then the
-- board. Permission is refused before any state, so a stranger learns nothing.
-- ---------------------------------------------------------------------------

create or replace function public.delete_board(p_board_id uuid)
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

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(v_kanban_id, 'change_columns') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write')
    or not private.kanban_permission(v_kanban_id, 'change_columns') then
    raise exception 'not allowed' using errcode = 'SB008';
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

create or replace function public.move_board(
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

  select b.kanban_id
    into v_kanban_id
  from public.boards b
  where b.id = p_board_id;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(v_kanban_id, 'change_columns') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write')
    or not private.kanban_permission(v_kanban_id, 'change_columns') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if p_after_id is not null and p_after_id = p_board_id then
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

-- ---------------------------------------------------------------------------
-- Card functions. They lock the Kanban first, as before, and set created_by.
-- ---------------------------------------------------------------------------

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
  v_board_is_done boolean;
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

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  select b.board_name, b.is_done_column
    into v_board_name, v_board_is_done
  from public.boards b
  where b.id = p_board_id
    and b.kanban_id = v_kanban_id
    and b.is_deleted = false
  for key share;

  if not found then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  -- A new card in a Done column needs the Done switch as well.
  if v_board_is_done and not private.kanban_permission(v_kanban_id, 'move_done') then
    raise exception 'not allowed' using errcode = 'SB008';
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

  insert into public.cards (
    board_id,
    card_name,
    description,
    card_type,
    position,
    version,
    created_by
  )
  values (
    p_board_id,
    p_card_name,
    p_description,
    p_card_type,
    v_position,
    1,
    auth.uid()
  )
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

revoke all on function public.create_card(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.create_card(uuid, text, text, text)
  to authenticated;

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
  v_created_by uuid;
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

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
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
  for key share;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select
    c.card_name,
    c.description,
    c.card_type,
    c.version,
    c.created_by
  into
    v_card_name,
    v_description,
    v_card_type,
    v_version,
    v_created_by
  from public.cards c
  where c.id = p_card_id
    and c.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if v_created_by is distinct from auth.uid()
    and not private.kanban_permission(v_kanban_id, 'change_others') then
    raise exception 'not allowed' using errcode = 'SB008';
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

revoke all on function public.update_card(uuid, integer, text, text, text)
  from public, anon, authenticated;
grant execute on function public.update_card(uuid, integer, text, text, text)
  to authenticated;

create or replace function public.move_card(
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
  v_board_is_done boolean;
  v_position integer;
  v_version integer;
  v_created_by uuid;
  v_target_kanban_id uuid;
  v_target_board_name text;
  v_target_is_done boolean;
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

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  -- Read the current source board under the Kanban lock, then lock it.
  select c.board_id
    into v_board_id
  from public.cards c
  where c.id = p_card_id;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select b.board_name, b.is_done_column
    into v_board_name, v_board_is_done
  from public.boards b
  where b.id = v_board_id
    and b.kanban_id = v_kanban_id
    and b.is_deleted = false
  for key share;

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

  select b.kanban_id, b.board_name, b.is_done_column
    into v_target_kanban_id, v_target_board_name, v_target_is_done
  from public.boards b
  where b.id = p_board_id
    and b.is_deleted = false
  for key share;

  if not found or v_target_kanban_id <> v_kanban_id then
    raise exception 'board not found' using errcode = 'SB001';
  end if;

  select c.position, c.version, c.created_by
    into v_position, v_version, v_created_by
  from public.cards c
  where c.id = p_card_id
    and c.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if v_created_by is distinct from auth.uid()
    and not private.kanban_permission(v_kanban_id, 'change_others') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  -- Crossing the Done boundary in either direction needs the Done switch.
  if v_board_is_done is distinct from v_target_is_done
    and not private.kanban_permission(v_kanban_id, 'move_done') then
    raise exception 'not allowed' using errcode = 'SB008';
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

create or replace function public.delete_card(p_card_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_board_id uuid;
  v_kanban_id uuid;
  v_created_by uuid;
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

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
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
  for key share;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select c.created_by
    into v_created_by
  from public.cards c
  where c.id = p_card_id
    and c.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'delete_cards') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if v_created_by is distinct from auth.uid()
    and not private.kanban_permission(v_kanban_id, 'change_others') then
    raise exception 'not allowed' using errcode = 'SB008';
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

-- ---------------------------------------------------------------------------
-- Types and tags. Changing the list needs can_change_labels; using a tag on a
-- card follows the card rules.
-- ---------------------------------------------------------------------------

create or replace function public.create_card_type(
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

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write')
    or not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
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

create or replace function public.update_card_type(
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

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write')
    or not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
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

create or replace function public.delete_card_type(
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

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'card type not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write')
    or not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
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
  for key share;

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

create or replace function public.create_card_tag(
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

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write')
    or not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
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

create or replace function public.update_card_tag(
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

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write')
    or not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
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

create or replace function public.delete_card_tag(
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

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = p_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'tag not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'write')
    or not private.kanban_permission(p_kanban_id, 'change_labels') then
    raise exception 'not allowed' using errcode = 'SB008';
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
  for key share;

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

create or replace function public.set_card_tag(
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
  v_created_by uuid;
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

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'read') then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(v_kanban_id, 'write') then
    raise exception 'not allowed' using errcode = 'SB008';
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
  for key share;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  select c.tag_ids, c.created_by
    into v_tag_ids, v_created_by
  from public.cards c
  where c.id = p_card_id
    and c.is_deleted = false
  for update;

  if not found then
    raise exception 'card not found' using errcode = 'SB001';
  end if;

  if v_created_by is distinct from auth.uid()
    and not private.kanban_permission(v_kanban_id, 'change_others') then
    raise exception 'not allowed' using errcode = 'SB008';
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
