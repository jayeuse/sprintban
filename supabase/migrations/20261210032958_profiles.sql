create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  first_name text not null default '',
  middle_name text,
  last_name text not null default '',
  performed_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  is_deleted boolean not null default false
);

create index profiles_performed_by_idx on public.profiles (performed_by);

alter table public.profiles enable row level security;

revoke all on table public.profiles from public, anon, authenticated;
grant select on table public.profiles to authenticated;
grant update (first_name, middle_name, last_name) on table public.profiles to authenticated;
grant select, insert, update, delete on table public.profiles to service_role;

create policy "authenticated users can view all profiles"
  on public.profiles
  for select
  to authenticated
  using (true);

create policy "users can update their own profile"
  on public.profiles
  for update
  to authenticated
  using ((select auth.uid()) = id)
  with check ((select auth.uid()) = id);

create function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id)
  values (new.id)
  on conflict (id) do nothing;
  return new;
end;
$$;

revoke all on function public.handle_new_user() from public, anon, authenticated;

create trigger on_auth_user_created
  after insert on auth.users
  for each row
  execute function public.handle_new_user();

create function public.set_profiles_audit_fields()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  new.updated_at := pg_catalog.clock_timestamp();
  new.performed_by := auth.uid();
  return new;
end;
$$;

revoke all on function public.set_profiles_audit_fields() from public, anon, authenticated;

create trigger profiles_set_audit_fields
  before update on public.profiles
  for each row
  execute function public.set_profiles_audit_fields();

insert into public.profiles (id)
select id
from auth.users
on conflict (id) do nothing;
