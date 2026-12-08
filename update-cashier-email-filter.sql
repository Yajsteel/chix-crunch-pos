-- CHIX & CRUNCH POS: cashier email lookup for owner sales filtering
-- Safe to run more than once.
alter table public.profiles add column if not exists email text;

-- Backfill email addresses for existing POS profiles from Supabase Auth.
update public.profiles p
set email = u.email
from auth.users u
where u.id = p.id
  and p.email is distinct from u.email;

-- Keep profile email synchronized when a user registers or changes email.
create or replace function public.sync_pos_profile_email()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.profiles
     set email = new.email
   where id = new.id;
  return new;
end;
$$;

drop trigger if exists sync_pos_profile_email on auth.users;
create trigger sync_pos_profile_email
after insert or update of email on auth.users
for each row execute function public.sync_pos_profile_email();

-- Owner's existing profile-read policy should permit reading all profiles.
-- Cashiers remain restricted to their own profile by existing RLS policies.
