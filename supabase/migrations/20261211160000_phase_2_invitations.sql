-- Phase 2, slice 2: invitations.
--
-- An invitation is open while it is not accepted, refused, or cancelled, has
-- not expired, and the person who made it can still give what it offers. A
-- member change that takes that right away cancels the invitation for good. The
-- browser reaches the table only with the owner or inviter select policy; the
-- invited person uses my_invitations(). Only the functions below write it.

-- ---------------------------------------------------------------------------
-- The invitation table.
-- ---------------------------------------------------------------------------

create table public.invitations (
  id uuid primary key default public.uuid_v7(),
  kanban_id uuid not null references public.kanban (id) on delete cascade,
  email text not null,
  access text not null,
  can_change_others boolean not null default true,
  can_delete_cards boolean not null default true,
  can_move_done boolean not null default true,
  can_change_columns boolean not null default true,
  can_change_labels boolean not null default true,
  can_invite boolean not null default false,
  invited_by uuid not null references public.profiles (id) on delete cascade,
  expires_at timestamptz not null default (now() + interval '7 days'),
  accepted_at timestamptz,
  refused_at timestamptz,
  cancelled_at timestamptz,
  created_at timestamptz not null default now(),
  constraint invitations_access_check check (access in ('edit', 'view')),
  -- Trimmed, lower case, at most 254, and at least one @ with parts on both
  -- sides and no spaces. A bad address is a 23514 like a bad level.
  constraint invitations_email_check check (
    char_length(email) <= 254
    and email = lower(email)
    and btrim(email) = email
    and email ~ '^[^[:space:]@]+@[^[:space:]@]+$'
  ),
  constraint invitations_state_check check (
    num_nonnulls(accepted_at, refused_at, cancelled_at) <= 1
  )
);

create index invitations_kanban_id_idx on public.invitations (kanban_id);
create index invitations_email_idx on public.invitations (email);
create index invitations_invited_by_idx on public.invitations (invited_by);

alter table public.invitations enable row level security;

revoke all on table public.invitations
  from public, anon, authenticated, service_role;
grant select on table public.invitations to authenticated;
grant select on table public.invitations to service_role;

-- ---------------------------------------------------------------------------
-- The member log learns the invitation events. An invitation event has no
-- account when the function never looked one up, so subject_id may be null.
-- ---------------------------------------------------------------------------

alter table public.member_log
  alter column subject_id drop not null;

alter table public.member_log
  drop constraint member_log_event_type_check;

alter table public.member_log
  add constraint member_log_event_type_check check (
    event_type in (
      'member_added',
      'access_changed',
      'member_removed',
      'member_left',
      'invitation_sent',
      'invitation_accepted',
      'invitation_refused',
      'invitation_cancelled'
    )
  );

-- ---------------------------------------------------------------------------
-- One question, used both by create_invitation and by the open test: can this
-- account give this level and these switches on this Kanban right now?
--
-- The owner can give everything. A member must be current, can edit, and can
-- invite; the level and every switch must be no higher than their own. A
-- removed person, a viewer, and a member without can_invite give nothing.
-- ---------------------------------------------------------------------------

create function private.invitation_grant_allowed(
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
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $fn$
declare
  v_owner_id uuid;
  v_access text;
  v_can_change_others boolean;
  v_can_delete_cards boolean;
  v_can_move_done boolean;
  v_can_change_columns boolean;
  v_can_change_labels boolean;
  v_can_invite boolean;
begin
  if p_kanban_id is null or p_user_id is null then
    return false;
  end if;

  select k.owner_id
    into v_owner_id
  from public.kanban k
  where k.id = p_kanban_id;

  if not found then
    return false;
  end if;

  if v_owner_id = p_user_id then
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
    and m.user_id = p_user_id
    and m.removed_at is null;

  if not found then
    return false;
  end if;

  -- A switch only has an effect for a member who can edit, and a person who
  -- cannot invite gives no level at all.
  if v_access <> 'edit' or not v_can_invite then
    return false;
  end if;

  if p_access is null or p_access not in ('edit', 'view') then
    return false;
  end if;

  -- An editor gives edit or view. The level is never above their own.
  if p_can_change_others and not v_can_change_others then
    return false;
  end if;

  if p_can_delete_cards and not v_can_delete_cards then
    return false;
  end if;

  if p_can_move_done and not v_can_move_done then
    return false;
  end if;

  if p_can_change_columns and not v_can_change_columns then
    return false;
  end if;

  if p_can_change_labels and not v_can_change_labels then
    return false;
  end if;

  if p_can_invite and not v_can_invite then
    return false;
  end if;

  return true;
end;
$fn$;

revoke all on function private.invitation_grant_allowed(
  uuid, uuid, text, boolean, boolean, boolean, boolean, boolean, boolean
) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Open: not accepted, refused, or cancelled, not expired, and the inviter can
-- still give it. A member change also cancels what it closes (see the trigger
-- at the end); the live check stays as a second guard.
-- ---------------------------------------------------------------------------

create function private.invitation_is_open(p_invitation_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $fn$
  select coalesce(
    (
      select
        i.accepted_at is null
        and i.refused_at is null
        and i.cancelled_at is null
        and i.expires_at > now()
        and private.invitation_grant_allowed(
          i.kanban_id,
          i.invited_by,
          i.access,
          i.can_change_others,
          i.can_delete_cards,
          i.can_move_done,
          i.can_change_columns,
          i.can_change_labels,
          i.can_invite
        )
      from public.invitations i
      where i.id = p_invitation_id
    ),
    false
  );
$fn$;

revoke all on function private.invitation_is_open(uuid)
  from public, anon, authenticated;
-- The select policies call it. The schema is not exposed to the Data API.
grant execute on function private.invitation_is_open(uuid)
  to authenticated;

-- The owner reads every open invitation of the Kanban. A current member reads
-- the open ones that they made. The history of closed ones is in member_log.
-- The invited person has no table access at all: no policy names their
-- address, so their select returns no row.
create policy "open invitations visible to the owner"
  on public.invitations
  for select
  to authenticated
  using (
    private.kanban_permission(kanban_id, 'owner')
    and private.invitation_is_open(id)
  );

create policy "open invitations visible to their inviter"
  on public.invitations
  for select
  to authenticated
  using (
    invited_by = (select auth.uid())
    and private.kanban_permission(kanban_id, 'read')
    and private.invitation_is_open(id)
  );

-- The caller's own confirmed address, lower case, or null. auth.users is not
-- reachable by the app; every invitation question goes through this.
create function private.confirmed_email()
returns text
language sql
stable
security definer
set search_path = ''
as $fn$
  select lower(btrim(u.email))
  from auth.users u
  where u.id = auth.uid()
    and u.email is not null
    and u.email_confirmed_at is not null
    and btrim(u.email) <> '';
$fn$;

revoke all on function private.confirmed_email()
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Create. The permission and the ceiling come before any state, so a stranger
-- learns nothing. The function never looks for an account: the answer is the
-- same for a registered and an unknown address.
-- ---------------------------------------------------------------------------

create function public.create_invitation(
  p_kanban_id uuid,
  p_email text,
  p_access text,
  p_can_change_others boolean,
  p_can_delete_cards boolean,
  p_can_move_done boolean,
  p_can_change_columns boolean,
  p_can_change_labels boolean,
  p_can_invite boolean
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_user_id uuid := auth.uid();
  v_email text := lower(btrim(p_email));
  v_now timestamptz := clock_timestamp();
  v_invitation_id uuid;
begin
  if v_user_id is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  if not private.kanban_permission(p_kanban_id, 'read') then
    raise exception 'kanban not found' using errcode = 'SB001';
  end if;

  if not private.kanban_permission(p_kanban_id, 'invite') then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if p_email is null
    or v_email = ''
    or char_length(v_email) > 254
    or v_email !~ '^[^[:space:]@]+@[^[:space:]@]+$' then
    raise exception 'bad email address' using errcode = '23514';
  end if;

  if p_access is null or p_access not in ('edit', 'view') then
    raise exception 'bad access level' using errcode = '23514';
  end if;

  if not private.invitation_grant_allowed(
    p_kanban_id,
    v_user_id,
    p_access,
    p_can_change_others,
    p_can_delete_cards,
    p_can_move_done,
    p_can_change_columns,
    p_can_change_labels,
    p_can_invite
  ) then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  -- The Kanban row is the first lock, as in every slice 1 function. Holding
  -- it makes the counts below exact: a parallel create, accept, cancel, or
  -- member change waits here and cannot pass the same check.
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

  if not private.kanban_permission(p_kanban_id, 'invite')
    or not private.invitation_grant_allowed(
      p_kanban_id,
      v_user_id,
      p_access,
      p_can_change_others,
      p_can_delete_cards,
      p_can_move_done,
      p_can_change_columns,
      p_can_change_labels,
      p_can_invite
    ) then
    raise exception 'not allowed' using errcode = 'SB008';
  end if;

  if (
    select count(*)
    from public.kanban_members m
    where m.kanban_id = p_kanban_id
      and m.removed_at is null
  ) >= 50 then
    raise exception 'member limit reached' using errcode = 'SB012';
  end if;

  if exists (
    select 1
    from public.invitations i
    where i.kanban_id = p_kanban_id
      and i.email = v_email
      and private.invitation_is_open(i.id)
  ) then
    raise exception 'invitation already open' using errcode = 'SB010';
  end if;

  if (
    select count(*)
    from public.invitations i
    where i.kanban_id = p_kanban_id
      and private.invitation_is_open(i.id)
  ) >= 20 then
    raise exception 'invitation limit reached' using errcode = 'SB011';
  end if;

  insert into public.invitations (
    kanban_id,
    email,
    access,
    can_change_others,
    can_delete_cards,
    can_move_done,
    can_change_columns,
    can_change_labels,
    can_invite,
    invited_by,
    expires_at,
    created_at
  )
  values (
    p_kanban_id,
    v_email,
    p_access,
    p_can_change_others,
    p_can_delete_cards,
    p_can_move_done,
    p_can_change_columns,
    p_can_change_labels,
    p_can_invite,
    v_user_id,
    v_now + interval '7 days',
    v_now
  )
  returning id into v_invitation_id;

  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  values (
    p_kanban_id,
    null,
    v_user_id,
    'invitation_sent',
    jsonb_build_object(
      'email', v_email,
      'access', p_access,
      'can_change_others', p_can_change_others,
      'can_delete_cards', p_can_delete_cards,
      'can_move_done', p_can_move_done,
      'can_change_columns', p_can_change_columns,
      'can_change_labels', p_can_change_labels,
      'can_invite', p_can_invite
    )
  );

  return v_invitation_id;
end;
$fn$;

revoke all on function public.create_invitation(
  uuid, text, text, boolean, boolean, boolean, boolean, boolean, boolean
) from public, anon, authenticated;
grant execute on function public.create_invitation(
  uuid, text, text, boolean, boolean, boolean, boolean, boolean, boolean
) to authenticated;

-- ---------------------------------------------------------------------------
-- The invited person's list. Only open invitations, only on a Kanban that is
-- not deleted, only for the caller's confirmed address.
-- ---------------------------------------------------------------------------

create function public.my_invitations()
returns table (
  id uuid,
  kanban_name text,
  invited_by_name text,
  access text,
  expires_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $fn$
  select
    i.id,
    k.kanban_name,
    btrim(coalesce(p.first_name, '') || ' ' || coalesce(p.last_name, '')),
    i.access,
    i.expires_at
  from public.invitations i
  join public.kanban k on k.id = i.kanban_id
  join public.profiles p on p.id = i.invited_by
  where i.email = private.confirmed_email()
    and k.is_deleted = false
    and private.invitation_is_open(i.id)
  order by i.expires_at, i.id;
$fn$;

revoke all on function public.my_invitations()
  from public, anon, authenticated;
grant execute on function public.my_invitations()
  to authenticated;

-- ---------------------------------------------------------------------------
-- Accept. Only the confirmed address. A current member and the owner keep
-- what they have; anyone else gets the invitation's level and switches. A
-- removed member comes back with the new level. An accept that adds a member
-- writes member_added as well as invitation_accepted.
-- ---------------------------------------------------------------------------

create function public.accept_invitation(p_invitation_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_kanban_id uuid;
  v_invitation_email text;
  v_invitation public.invitations%rowtype;
  v_owner_id uuid;
  v_member public.kanban_members%rowtype;
  v_member_found boolean := false;
  v_accepted_at timestamptz := clock_timestamp();
  v_old jsonb;
  v_new jsonb;
begin
  if v_user_id is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  v_email := private.confirmed_email();

  if v_email is null then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  select i.kanban_id, i.email
    into v_kanban_id, v_invitation_email
  from public.invitations i
  where i.id = p_invitation_id;

  if not found or v_invitation_email <> v_email then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  select *
    into v_invitation
  from public.invitations i
  where i.id = p_invitation_id
  for update;

  if not found
    or v_invitation.email <> v_email
    or not private.invitation_is_open(p_invitation_id) then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  select k.owner_id
    into v_owner_id
  from public.kanban k
  where k.id = v_kanban_id;

  if v_owner_id <> v_user_id then
    select *
      into v_member
    from public.kanban_members m
    where m.kanban_id = v_kanban_id
      and m.user_id = v_user_id
    for update;

    v_member_found := found;
  end if;

  -- A current member and the owner keep their row untouched.
  if v_owner_id = v_user_id
    or (v_member_found and v_member.removed_at is null) then
    update public.invitations
    set accepted_at = v_accepted_at
    where id = p_invitation_id;

    insert into public.member_log (
      kanban_id,
      subject_id,
      performed_by,
      event_type,
      event_detail
    )
    values (
      v_kanban_id,
      v_user_id,
      v_user_id,
      'invitation_accepted',
      jsonb_build_object(
        'email', v_invitation.email,
        'access', v_invitation.access,
        'can_change_others', v_invitation.can_change_others,
        'can_delete_cards', v_invitation.can_delete_cards,
        'can_move_done', v_invitation.can_move_done,
        'can_change_columns', v_invitation.can_change_columns,
        'can_change_labels', v_invitation.can_change_labels,
        'can_invite', v_invitation.can_invite
      )
    );

    return v_kanban_id;
  end if;

  -- A new or returning member takes a slot. The Kanban lock makes the count
  -- exact: a parallel accept or member change waits.
  if (
    select count(*)
    from public.kanban_members m
    where m.kanban_id = v_kanban_id
      and m.removed_at is null
  ) >= 50 then
    raise exception 'member limit reached' using errcode = 'SB012';
  end if;

  if v_member_found then
    v_old := jsonb_build_object(
      'access', v_member.access,
      'can_change_others', v_member.can_change_others,
      'can_delete_cards', v_member.can_delete_cards,
      'can_move_done', v_member.can_move_done,
      'can_change_columns', v_member.can_change_columns,
      'can_change_labels', v_member.can_change_labels,
      'can_invite', v_member.can_invite,
      'removed_at', v_member.removed_at
    );

    update public.kanban_members
    set
      access = v_invitation.access,
      can_change_others = v_invitation.can_change_others,
      can_delete_cards = v_invitation.can_delete_cards,
      can_move_done = v_invitation.can_move_done,
      can_change_columns = v_invitation.can_change_columns,
      can_change_labels = v_invitation.can_change_labels,
      can_invite = v_invitation.can_invite,
      removed_at = null,
      performed_by = v_user_id
    where kanban_id = v_kanban_id
      and user_id = v_user_id;
  else
    v_old := null;

    insert into public.kanban_members (
      kanban_id,
      user_id,
      access,
      can_change_others,
      can_delete_cards,
      can_move_done,
      can_change_columns,
      can_change_labels,
      can_invite,
      performed_by
    )
    values (
      v_kanban_id,
      v_user_id,
      v_invitation.access,
      v_invitation.can_change_others,
      v_invitation.can_delete_cards,
      v_invitation.can_move_done,
      v_invitation.can_change_columns,
      v_invitation.can_change_labels,
      v_invitation.can_invite,
      v_user_id
    );
  end if;

  v_new := jsonb_build_object(
    'access', v_invitation.access,
    'can_change_others', v_invitation.can_change_others,
    'can_delete_cards', v_invitation.can_delete_cards,
    'can_move_done', v_invitation.can_move_done,
    'can_change_columns', v_invitation.can_change_columns,
    'can_change_labels', v_invitation.can_change_labels,
    'can_invite', v_invitation.can_invite,
    'removed_at', null
  );

  update public.invitations
  set accepted_at = v_accepted_at
  where id = p_invitation_id;

  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  values (
    v_kanban_id,
    v_user_id,
    v_user_id,
    'invitation_accepted',
    jsonb_build_object(
      'email', v_invitation.email,
      'access', v_invitation.access,
      'can_change_others', v_invitation.can_change_others,
      'can_delete_cards', v_invitation.can_delete_cards,
      'can_move_done', v_invitation.can_move_done,
      'can_change_columns', v_invitation.can_change_columns,
      'can_change_labels', v_invitation.can_change_labels,
      'can_invite', v_invitation.can_invite
    )
  );

  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  values (
    v_kanban_id,
    v_user_id,
    v_user_id,
    'member_added',
    jsonb_build_object('from', v_old, 'to', v_new)
  );

  return v_kanban_id;
end;
$fn$;

revoke all on function public.accept_invitation(uuid)
  from public, anon, authenticated;
grant execute on function public.accept_invitation(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- Refuse. Only the confirmed address, only an open invitation.
-- ---------------------------------------------------------------------------

create function public.refuse_invitation(p_invitation_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_user_id uuid := auth.uid();
  v_email text;
  v_kanban_id uuid;
  v_invitation_email text;
  v_invitation public.invitations%rowtype;
begin
  if v_user_id is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  v_email := private.confirmed_email();

  if v_email is null then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  select i.kanban_id, i.email
    into v_kanban_id, v_invitation_email
  from public.invitations i
  where i.id = p_invitation_id;

  if not found or v_invitation_email <> v_email then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  select *
    into v_invitation
  from public.invitations i
  where i.id = p_invitation_id
  for update;

  if not found
    or v_invitation.email <> v_email
    or not private.invitation_is_open(p_invitation_id) then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  update public.invitations
  set refused_at = clock_timestamp()
  where id = p_invitation_id;

  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  values (
    v_kanban_id,
    v_user_id,
    v_user_id,
    'invitation_refused',
    jsonb_build_object(
      'email', v_invitation.email,
      'access', v_invitation.access,
      'can_change_others', v_invitation.can_change_others,
      'can_delete_cards', v_invitation.can_delete_cards,
      'can_move_done', v_invitation.can_move_done,
      'can_change_columns', v_invitation.can_change_columns,
      'can_change_labels', v_invitation.can_change_labels,
      'can_invite', v_invitation.can_invite
    )
  );
end;
$fn$;

revoke all on function public.refuse_invitation(uuid)
  from public, anon, authenticated;
grant execute on function public.refuse_invitation(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- Cancel. The owner, or the inviter while a current member, and only while
-- the invitation is open. A removed inviter gives SB001 like a stranger.
-- ---------------------------------------------------------------------------

create function public.cancel_invitation(p_invitation_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_user_id uuid := auth.uid();
  v_kanban_id uuid;
  v_invited_by uuid;
  v_invitation public.invitations%rowtype;
  v_is_owner boolean;
  v_is_inviter boolean;
begin
  if v_user_id is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;

  select i.kanban_id, i.invited_by
    into v_kanban_id, v_invited_by
  from public.invitations i
  where i.id = p_invitation_id;

  if not found then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  v_is_owner := private.kanban_permission(v_kanban_id, 'owner');
  v_is_inviter := v_invited_by = v_user_id
    and private.kanban_permission(v_kanban_id, 'read');

  if not v_is_owner and not v_is_inviter then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  perform 1
  from public.kanban k
  where k.id = v_kanban_id
    and k.is_deleted = false
  for update;

  if not found then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  select *
    into v_invitation
  from public.invitations i
  where i.id = p_invitation_id
  for update;

  if not found then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  v_is_owner := private.kanban_permission(v_kanban_id, 'owner');
  v_is_inviter := v_invitation.invited_by = v_user_id
    and private.kanban_permission(v_kanban_id, 'read');

  if (not v_is_owner and not v_is_inviter)
    or not private.invitation_is_open(p_invitation_id) then
    raise exception 'invitation not found' using errcode = 'SB001';
  end if;

  update public.invitations
  set cancelled_at = clock_timestamp()
  where id = p_invitation_id;

  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  values (
    v_kanban_id,
    null,
    v_user_id,
    'invitation_cancelled',
    jsonb_build_object(
      'email', v_invitation.email,
      'access', v_invitation.access,
      'can_change_others', v_invitation.can_change_others,
      'can_delete_cards', v_invitation.can_delete_cards,
      'can_move_done', v_invitation.can_move_done,
      'can_change_columns', v_invitation.can_change_columns,
      'can_change_labels', v_invitation.can_change_labels,
      'can_invite', v_invitation.can_invite
    )
  );
end;
$fn$;

revoke all on function public.cancel_invitation(uuid)
  from public, anon, authenticated;
grant execute on function public.cancel_invitation(uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- An invitation closed by a member change stays closed. Two kinds close:
-- those that a person can no longer give (removed, left, or lowered), and,
-- on removal, those that wait for that person's own address, which would
-- otherwise bring them back.
-- ---------------------------------------------------------------------------

create function private.cancel_invitations_on_member_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $fn$
declare
  v_removed boolean := old.removed_at is null and new.removed_at is not null;
  v_email text;
begin
  select lower(btrim(u.email))
    into v_email
  from auth.users u
  where u.id = new.user_id;

  with cancelled as (
    update public.invitations i
    set cancelled_at = clock_timestamp()
    where i.kanban_id = new.kanban_id
      and i.accepted_at is null
      and i.refused_at is null
      and i.cancelled_at is null
      and i.expires_at > now()
      and (
        (v_removed and coalesce(i.email = v_email, false))
        or (
          i.invited_by = new.user_id
          and not private.invitation_grant_allowed(
            i.kanban_id,
            i.invited_by,
            i.access,
            i.can_change_others,
            i.can_delete_cards,
            i.can_move_done,
            i.can_change_columns,
            i.can_change_labels,
            i.can_invite
          )
        )
      )
    returning i.*
  )
  insert into public.member_log (
    kanban_id,
    subject_id,
    performed_by,
    event_type,
    event_detail
  )
  select
    c.kanban_id,
    case when c.email = v_email then new.user_id end,
    auth.uid(),
    'invitation_cancelled',
    jsonb_build_object(
      'email', c.email,
      'access', c.access,
      'can_change_others', c.can_change_others,
      'can_delete_cards', c.can_delete_cards,
      'can_move_done', c.can_move_done,
      'can_change_columns', c.can_change_columns,
      'can_change_labels', c.can_change_labels,
      'can_invite', c.can_invite
    )
  from cancelled c;

  return new;
end;
$fn$;

revoke all on function private.cancel_invitations_on_member_change()
  from public, anon, authenticated;

create trigger kanban_members_cancel_invitations
  after update of access, can_change_others, can_delete_cards, can_move_done,
    can_change_columns, can_change_labels, can_invite, removed_at
  on public.kanban_members
  for each row
  execute function private.cancel_invitations_on_member_change();
