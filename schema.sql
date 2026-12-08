-- CHIX & CRUNCH POS cloud tables (keeps your existing tables untouched)
create extension if not exists pgcrypto;

create table if not exists public.pos_products (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  price numeric(12,2) not null default 0 check (price >= 0),
  cost numeric(12,2) not null default 0 check (cost >= 0),
  stock integer not null default 0 check (stock >= 0),
  low_stock integer not null default 0 check (low_stock >= 0),
  emoji text not null default '🍽️',
  image_data text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.pos_shifts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  shift_no integer not null,
  shift_date date not null default current_date,
  opening_cash numeric(12,2) not null default 0,
  status text not null default 'open' check (status in ('open','closed')),
  sales_count integer not null default 0,
  sales_total numeric(12,2) not null default 0,
  cash_sales numeric(12,2) not null default 0,
  other_sales numeric(12,2) not null default 0,
  expected_cash numeric(12,2) not null default 0,
  actual_cash numeric(12,2),
  difference numeric(12,2),
  created_at timestamptz not null default now(),
  closed_at timestamptz,
  unique(user_id, shift_no)
);

create table if not exists public.pos_sales (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  shift_id uuid references public.pos_shifts(id) on delete set null,
  receipt_no text not null unique,
  payment text not null,
  items jsonb not null default '[]'::jsonb,
  subtotal numeric(12,2) not null,
  discount_type text,
  discount_rate numeric(5,4) not null default 0,
  discount_amount numeric(12,2) not null default 0,
  customer_name text,
  id_number text,
  total numeric(12,2) not null,
  cost numeric(12,2) not null default 0,
  item_count integer not null default 0,
  cash_received numeric(12,2) not null default 0,
  change_due numeric(12,2) not null default 0,
  created_at timestamptz not null default now()
);

create index if not exists pos_sales_created_at_idx on public.pos_sales(created_at);
create index if not exists pos_sales_user_id_idx on public.pos_sales(user_id);
create index if not exists pos_shifts_user_id_idx on public.pos_shifts(user_id);

alter table public.pos_products enable row level security;
alter table public.pos_sales enable row level security;
alter table public.pos_shifts enable row level security;

drop policy if exists "Authenticated read POS products" on public.pos_products;
create policy "Authenticated read POS products" on public.pos_products
for select to authenticated using (true);
drop policy if exists "Owner manages POS products" on public.pos_products;
create policy "Owner manages POS products" on public.pos_products
for all to authenticated using ((select public.is_owner())) with check ((select public.is_owner()));

drop policy if exists "Owner reads all POS sales" on public.pos_sales;
create policy "Owner reads all POS sales" on public.pos_sales
for select to authenticated using ((select public.is_owner()));
drop policy if exists "Cashier reads own POS sales" on public.pos_sales;
create policy "Cashier reads own POS sales" on public.pos_sales
for select to authenticated using (user_id = (select auth.uid()));

drop policy if exists "Owner reads all POS shifts" on public.pos_shifts;
create policy "Owner reads all POS shifts" on public.pos_shifts
for select to authenticated using ((select public.is_owner()));
drop policy if exists "Cashier reads own POS shifts" on public.pos_shifts;
create policy "Cashier reads own POS shifts" on public.pos_shifts
for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "Cashier creates own POS shifts" on public.pos_shifts;
create policy "Cashier creates own POS shifts" on public.pos_shifts
for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists "Cashier updates own POS shifts" on public.pos_shifts;
create policy "Cashier updates own POS shifts" on public.pos_shifts
for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- New self-service registrations are always cashiers; the client cannot choose owner.
create or replace function public.pos_handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles(id, full_name, role)
  values (new.id, coalesce(nullif(new.raw_user_meta_data->>'full_name',''), split_part(new.email,'@',1)), 'cashier')
  on conflict (id) do nothing;
  return new;
end;
$$;
drop trigger if exists pos_on_auth_user_created on auth.users;
create trigger pos_on_auth_user_created
after insert on auth.users
for each row execute function public.pos_handle_new_user();

-- Atomic checkout: verifies stock and deducts it in one database transaction.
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
  if not exists (select 1 from public.profiles p where p.id = v_uid and p.role in ('owner','cashier')) then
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

grant select on public.pos_products, public.pos_sales, public.pos_shifts to authenticated;
grant insert, update on public.pos_shifts to authenticated;
grant insert, update, delete on public.pos_products to authenticated;
