-- Sales User lock (17 Dec 2026)
-- A staff member with the role 'Sales User' can place orders and quotes for customers,
-- but cannot change the catalogue, prices, settings, staff, customers (or their discounts),
-- or change an order or quote after it is made. Every other staff role is unchanged.
-- Safe to run more than once. Run it in Supabase > SQL Editor.

create or replace function public.is_manager() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.staff where auth_uid = auth.uid() and active and role <> 'Sales User');
$$;
grant execute on function public.is_manager() to authenticated;

-- catalogue, prices and settings
drop policy if exists shared_write on public.shared;
create policy shared_write on public.shared for all to authenticated using (public.is_manager()) with check (public.is_manager());

-- staff-only lists (roles, discount history, staff list): every staff member can read, only managers can change
drop policy if exists staff_only_all on public.staff_only;
drop policy if exists staff_only_read on public.staff_only;
drop policy if exists staff_only_write on public.staff_only;
create policy staff_only_read on public.staff_only for select to authenticated using (public.is_staff());
create policy staff_only_write on public.staff_only for all to authenticated using (public.is_manager()) with check (public.is_manager());

-- the staff table
drop policy if exists staff_write on public.staff;
create policy staff_write on public.staff for update to authenticated using (public.is_manager()) with check (public.is_manager());

-- customers (and their discounts): a customer can still update their own record
drop policy if exists customers_insert on public.customers;
create policy customers_insert on public.customers for insert to authenticated with check (public.is_staff());   -- Sales Users may add a new customer on an order; see sales-user-customers.sql (discount forced to 0)
drop policy if exists customers_update on public.customers;
create policy customers_update on public.customers for update to authenticated using (auth_uid = auth.uid() or public.is_manager()) with check (auth_uid = auth.uid() or public.is_manager());
drop policy if exists customers_delete on public.customers;
create policy customers_delete on public.customers for delete to authenticated using (public.is_manager());

-- quotes: a Sales User can create one, but only managers change or delete it afterwards
drop policy if exists quotes_update on public.quotes;
create policy quotes_update on public.quotes for update to authenticated
  using (public.is_manager() or (customer_id = public.my_customer_id() and data->>'status' in ('Draft', 'Revision Required', 'Submitted')))
  with check (public.is_manager() or customer_id = public.my_customer_id());
drop policy if exists quotes_delete on public.quotes;
create policy quotes_delete on public.quotes for delete to authenticated using (public.is_manager() or (customer_id = public.my_customer_id() and data->>'status' = 'Draft'));

-- orders: a Sales User can place one, but only managers change status, discount or delivery
drop policy if exists orders_update on public.orders;
create policy orders_update on public.orders for update to authenticated using (public.is_manager()) with check (public.is_manager());
drop policy if exists orders_delete on public.orders;
create policy orders_delete on public.orders for delete to authenticated using (public.is_manager());
