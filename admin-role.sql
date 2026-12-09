-- CHIX & CRUNCH POS: enable Admin role (inventory remains Owner-only)
-- Run this once in Supabase SQL Editor AFTER deploying the updated app.
-- New accounts still register as Cashier. The Owner promotes a chosen account
-- to Admin by running the UPDATE statement at the bottom with that account's email.

create or replace function public.is_admin_or_owner()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.profiles
    where id = (select auth.uid()) and role in ('owner','admin')
  );
$$;

revoke all on function public.is_admin_or_owner() from public;
grant execute on function public.is_admin_or_owner() to authenticated;

-- Admins can view all sales and shifts; cashiers retain own-record access.
drop policy if exists "Owner reads all POS sales" on public.pos_sales;
drop policy if exists "Admin and owner read all POS sales" on public.pos_sales;
create policy "Admin and owner read all POS sales" on public.pos_sales
for select to authenticated using ((select public.is_admin_or_owner()));

drop policy if exists "Owner reads all POS shifts" on public.pos_shifts;
drop policy if exists "Admin and owner read all POS shifts" on public.pos_shifts;
create policy "Admin and owner read all POS shifts" on public.pos_shifts
for select to authenticated using ((select public.is_admin_or_owner()));

-- Admins need profile/email visibility to filter sales by cashier.
drop policy if exists "Admin reads profiles for POS reports" on public.profiles;
create policy "Admin reads profiles for POS reports" on public.profiles
for select to authenticated using ((select public.is_admin_or_owner()));

-- Product write policy intentionally remains Owner-only.
-- Existing "Owner manages POS products" policy is NOT changed.

-- After the intended user has registered and confirmed their email,
-- replace the email below and run this statement as the project owner:
-- update public.profiles p
-- set role = 'admin'
-- from auth.users u
-- where p.id = u.id and lower(u.email) = lower('ADMIN_EMAIL_HERE');

