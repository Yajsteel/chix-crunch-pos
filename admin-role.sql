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



-- Admins may also process sales. Inventory remains Owner-only.
create or replace function public.pos_complete_sale(
  p_receipt_no text,
  p_shift_id uuid,
  p_payment text,
  p_items jsonb,
  p_subtotal numeric,
  p_discount_type text default null,
  p_discount_rate numeric default 0,
  p_discount_amount numeric default 0,
  p_customer_name text default null,
  p_id_number text default null,
  p_cash_received numeric default 0
) returns public.pos_sales
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_item jsonb;
  v_product public.pos_products%rowtype;
  v_subtotal numeric(12,2) := 0;
  v_discount numeric(12,2) := 0;
  v_total numeric(12,2);
  v_cost numeric(12,2) := 0;
  v_count integer := 0;
  v_trusted_items jsonb := '[]'::jsonb;
  v_change numeric(12,2) := 0;
  v_sale public.pos_sales%rowtype;
begin
  if v_uid is null then raise exception 'Please sign in first'; end if;
  if not exists (select 1 from public.profiles p where p.id = v_uid and p.role in ('owner','admin','cashier')) then
    raise exception 'Your POS profile is not authorized';
  end if;
  if p_discount_type is not null and (coalesce(trim(p_customer_name),'') = '' or coalesce(trim(p_id_number),'') = '') then
    raise exception 'Customer name and valid ID number are required for this discount';
  end if;
  if p_discount_type is not null and p_discount_type not in ('Senior Citizen','PWD') then
    raise exception 'Invalid discount type';
  end if;
  if p_discount_type is not null and p_discount_rate <> 0.20 then raise exception 'Discount must be 20 percent'; end if;
  if p_discount_type is null and coalesce(p_discount_rate,0) <> 0 then raise exception 'Invalid discount rate'; end if;
  if not exists (select 1 from public.pos_shifts s where s.id=p_shift_id and s.user_id=v_uid and s.status='open') then
    raise exception 'No open shift found';
  end if;

  for v_item in select value from jsonb_array_elements(p_items) loop
    select * into v_product from public.pos_products where id=(v_item->>'product_id')::uuid and active=true for update;
    if not found then raise exception 'A product is unavailable'; end if;
    if (v_item->>'qty')::integer < 1 then raise exception 'Invalid item quantity'; end if;
    if v_product.stock < (v_item->>'qty')::integer then raise exception 'Insufficient stock for %', v_product.name; end if;
    update public.pos_products set stock=stock-(v_item->>'qty')::integer, updated_at=now() where id=v_product.id;
    v_cost := v_cost + v_product.cost * (v_item->>'qty')::integer;
    v_subtotal := v_subtotal + v_product.price * (v_item->>'qty')::integer;
    v_count := v_count + (v_item->>'qty')::integer;
    v_trusted_items := v_trusted_items || jsonb_build_array(jsonb_build_object('product_id',v_product.id,'name',v_product.name,'qty',(v_item->>'qty')::integer,'price',v_product.price,'cost',v_product.cost));
  end loop;
  v_discount := case when p_discount_type is not null then round(v_subtotal * 0.20, 2) else 0 end;
  v_total := greatest(0, round(v_subtotal - v_discount, 2));
  if p_payment = 'Cash' and p_cash_received < v_total then raise exception 'Cash received is less than total'; end if;
  insert into public.pos_sales(user_id,shift_id,receipt_no,payment,items,subtotal,discount_type,discount_rate,discount_amount,customer_name,id_number,total,cost,item_count,cash_received,change_due)
  values(v_uid,p_shift_id,p_receipt_no,p_payment,v_trusted_items,v_subtotal,p_discount_type,case when p_discount_type is not null then 0.20 else 0 end,v_discount,p_customer_name,p_id_number,v_total,v_cost,v_count,coalesce(p_cash_received,0),greatest(0,coalesce(p_cash_received,0)-v_total))
  returning * into v_sale;
  update public.pos_shifts set sales_count=sales_count+1,sales_total=sales_total+v_total,
    cash_sales=cash_sales+case when p_payment='Cash' then v_total else 0 end,
    other_sales=other_sales+case when p_payment='Cash' then 0 else v_total end,
    expected_cash=opening_cash+cash_sales+case when p_payment='Cash' then v_total else 0 end
  where id=p_shift_id;
  return v_sale;
end;
$$;
revoke all on function public.pos_complete_sale(text,uuid,text,jsonb,numeric,text,numeric,numeric,text,text,numeric) from public;
grant execute on function public.pos_complete_sale(text,uuid,text,jsonb,numeric,text,numeric,numeric,text,text,numeric) to authenticated;
