-- A signed-in user can write their own name without the app, so the database holds the limit.
alter table public.profiles
  add constraint profiles_first_name_length check (char_length(first_name) <= 60),
  add constraint profiles_middle_name_length check (char_length(middle_name) <= 60),
  add constraint profiles_last_name_length check (char_length(last_name) <= 60);
