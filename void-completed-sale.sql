-- CHIX & CRUNCH POS: admin/owner void completed sale
-- Run once in Supabase SQL Editor. Existing sales are preserved.

alter table public.pos_sales
  add column if not exists voided_at timestamptz,
  add column if not exists voided_by uuid references auth.users(id),
  add column if not exists void_reason text;

create index if not exists pos_sales_voided_at_idx
  on public.pos_sales(voided_at);

create or replace function public.pos_void_sale(
  p_sale_id uuid,
  p_reason text
) returns public.pos_sales
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_sale public.pos_sales%rowtype;
  v_item jsonb;
  v_product_id uuid;
  v_qty integer;
begin
  if v_uid is null then raise exception 'Please sign in first'; end if;
  if not exists (select 1 from public.profiles where id = v_uid and role in ('owner','admin')) then
    raise exception 'Only an admin or owner can void completed sales';
  end if;
  if coalesce(length(trim(p_reason)), 0) = 0 then
    raise exception 'A reason is required to void a sale';
  end if;

  select * into v_sale from public.pos_sales where id = p_sale_id for update;
  if not found then raise exception 'Sale not found'; end if;
  if v_sale.voided_at is not null then raise exception 'This sale has already been voided'; end if;

  for v_item in select value from jsonb_array_elements(v_sale.items)
  loop
    v_product_id := nullif(v_item->>'product_id','')::uuid;
    v_qty := (v_item->>'qty')::integer;
    if v_product_id is not null and v_qty > 0 then
      update public.pos_products set stock = stock + v_qty, updated_at = now()
      where id = v_product_id;
    end if;
  end loop;

  if v_sale.shift_id is not null then
    update public.pos_shifts
    set sales_count = greatest(0, sales_count - 1),
        sales_total = greatest(0, sales_total - v_sale.total),
        cash_sales = greatest(0, cash_sales - case when v_sale.payment = 'Cash' then v_sale.total else 0 end),
        other_sales = greatest(0, other_sales - case when v_sale.payment = 'Cash' then 0 else v_sale.total end),
        expected_cash = opening_cash + greatest(0, cash_sales - case when v_sale.payment = 'Cash' then v_sale.total else 0 end),
        difference = case when actual_cash is null then difference
          else actual_cash - (opening_cash + greatest(0, cash_sales - case when v_sale.payment = 'Cash' then v_sale.total else 0 end)) end
    where id = v_sale.shift_id;
  end if;

  update public.pos_sales set voided_at = now(), voided_by = v_uid, void_reason = trim(p_reason)
  where id = p_sale_id returning * into v_sale;
  return v_sale;
end;
$$;

revoke all on function public.pos_void_sale(uuid,text) from public;
grant execute on function public.pos_void_sale(uuid,text) to authenticated;
