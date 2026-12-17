-- Easy Cab Builder: Supabase database
-- Run this once in your Supabase project: SQL Editor > New query > paste all of this > Run.
-- It is safe to run again (it drops and recreates the policies, functions and triggers).
--
-- How the data is kept:
--   customers, quotes, orders, notifications : one row each, the app's own object stored in "data"
--   shared      : the catalogue and settings every signed-in user needs (items, colours, door ranges, settings...)
--   staff_only  : staff-only lists (roles, discount history, the staff list)
--   staff       : which logins are staff (link a Supabase login to a staff member)
-- Row Level Security makes sure a trade customer only ever sees their own account, quotes, orders and messages.

create extension if not exists pgcrypto;

-- ---------- tables ----------
create table if not exists public.staff (
  auth_uid uuid primary key references auth.users(id) on delete cascade,
  id text unique not null,
  role text not null default 'Staff',
  active boolean not null default true,
  data jsonb not null default '{}'::jsonb
);

create table if not exists public.customers (
  id text primary key,
  auth_uid uuid unique references auth.users(id) on delete set null,
  email text,
  active boolean not null default true,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
create index if not exists customers_email_idx on public.customers (lower(email));
create index if not exists customers_updated_idx on public.customers (updated_at);

create table if not exists public.quotes (
  id text primary key,
  customer_id text,
  number text,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
create index if not exists quotes_customer_idx on public.quotes (customer_id);
create index if not exists quotes_updated_idx on public.quotes (updated_at);
create unique index if not exists quotes_number_idx on public.quotes (number);

create table if not exists public.orders (
  id text primary key,
  customer_id text,
  number text unique,
  status text not null default 'Submitted',
  data jsonb not null,
  updated_at timestamptz not null default now()
);
create index if not exists orders_customer_idx on public.orders (customer_id);
create index if not exists orders_updated_idx on public.orders (updated_at);

create table if not exists public.notifications (
  id text primary key,
  to_id text not null,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
create index if not exists notifications_to_idx on public.notifications (to_id);
create index if not exists notifications_updated_idx on public.notifications (updated_at);

create table if not exists public.shared (
  key text primary key,
  data jsonb not null,
  updated_at timestamptz not null default now()
);

create table if not exists public.staff_only (
  key text primary key,
  data jsonb not null,
  updated_at timestamptz not null default now()
);

create sequence if not exists public.quote_no;
create sequence if not exists public.order_no;

-- ---------- who is signed in ----------
create or replace function public.is_staff() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.staff where auth_uid = auth.uid() and active);
$$;

create or replace function public.my_customer_id() returns text
language sql stable security definer set search_path = public as $$
  select id from public.customers where auth_uid = auth.uid();
$$;

create or replace function public.my_staff_id() returns text
language sql stable security definer set search_path = public as $$
  select id from public.staff where auth_uid = auth.uid() and active;
$$;

-- what the app asks after a login: am I staff or a customer, and which record is mine
create or replace function public.whoami() returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'staff', (select jsonb_build_object('id', id, 'role', role, 'data', data) from public.staff where auth_uid = auth.uid() and active),
    'customer', (select id from public.customers where auth_uid = auth.uid())
  );
$$;

-- ---------- housekeeping triggers ----------
create or replace function public.touch_updated() returns trigger
language plpgsql as $$ begin new.updated_at := now(); return new; end $$;

drop trigger if exists customers_touch on public.customers;
create trigger customers_touch before insert or update on public.customers for each row execute function public.touch_updated();
drop trigger if exists quotes_touch on public.quotes;
create trigger quotes_touch before insert or update on public.quotes for each row execute function public.touch_updated();
drop trigger if exists orders_touch on public.orders;
create trigger orders_touch before insert or update on public.orders for each row execute function public.touch_updated();
drop trigger if exists notifications_touch on public.notifications;
create trigger notifications_touch before insert or update on public.notifications for each row execute function public.touch_updated();
drop trigger if exists shared_touch on public.shared;
create trigger shared_touch before insert or update on public.shared for each row execute function public.touch_updated();
drop trigger if exists staff_only_touch on public.staff_only;
create trigger staff_only_touch before insert or update on public.staff_only for each row execute function public.touch_updated();

-- customers: a customer can edit their own details, but never their discount or whether the account is active
create or replace function public.guard_customer() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.email := lower(coalesce(new.data->>'email', new.email));
  if public.is_staff() or auth.uid() is null then
    new.active := coalesce((new.data->>'active')::boolean, new.active);
    return new;
  end if;
  if tg_op = 'UPDATE' then
    new.data := jsonb_set(new.data, '{discount}', coalesce(old.data->'discount', '0'::jsonb));
    new.data := jsonb_set(new.data, '{active}', to_jsonb(old.active));
    new.active := old.active;
    new.auth_uid := old.auth_uid;
    new.id := old.id;
  end if;
  return new;
end $$;
drop trigger if exists customers_guard on public.customers;
create trigger customers_guard before insert or update on public.customers for each row execute function public.guard_customer();

-- quotes: the database gives every new quote its number, so two customers can never get the same one
create or replace function public.guard_quote() returns trigger
language plpgsql security definer set search_path = public as $$
declare p text; n text; staff boolean := public.is_staff();
begin
  if not staff then
    new.customer_id := public.my_customer_id();
    new.data := jsonb_set(new.data, '{customerId}', to_jsonb(new.customer_id));
    new.data := jsonb_set(new.data, '{discountPct}', coalesce((select data->'discount' from public.customers where id = new.customer_id), '0'::jsonb));
    if coalesce(new.data->>'status', 'Draft') not in ('Draft', 'Submitted') then
      new.data := jsonb_set(new.data, '{status}', to_jsonb(case when tg_op = 'UPDATE' then old.data->>'status' else 'Draft' end));
    end if;
  else
    new.customer_id := coalesce(new.data->>'customerId', new.customer_id);
  end if;
  if tg_op = 'UPDATE' then
    new.number := old.number;
    new.data := jsonb_set(new.data, '{number}', to_jsonb(old.number));
    return new;
  end if;
  n := new.data->>'number';
  if n is null or not staff or exists (select 1 from public.quotes where number = n) then
    select coalesce(data->>'prefix', 'CB-2026-') into p from public.shared where key = 'settings';
    p := coalesce(p, 'CB-2026-');
    loop
      n := p || lpad(nextval('public.quote_no')::text, 5, '0');
      exit when not exists (select 1 from public.quotes where number = n);
    end loop;
    new.data := jsonb_set(new.data, '{number}', to_jsonb(n));
  end if;
  new.number := n;
  return new;
end $$;
drop trigger if exists quotes_guard on public.quotes;
create trigger quotes_guard before insert or update on public.quotes for each row execute function public.guard_quote();

-- orders: numbered by the database; a customer can place an order but not change its status, discount or contents afterwards
create or replace function public.guard_order() returns trigger
language plpgsql security definer set search_path = public as $$
declare p text; n text; staff boolean := public.is_staff();
begin
  if not staff then
    new.customer_id := public.my_customer_id();
    new.data := jsonb_set(new.data, '{customerId}', to_jsonb(new.customer_id));
    new.data := jsonb_set(new.data, '{status}', '"Submitted"'::jsonb);
    new.data := jsonb_set(new.data, '{discountPct}', '0'::jsonb);
  else
    new.customer_id := coalesce(new.data->>'customerId', new.customer_id);
  end if;
  new.status := coalesce(new.data->>'status', 'Submitted');
  if tg_op = 'UPDATE' then
    new.number := old.number;
    new.data := jsonb_set(new.data, '{number}', to_jsonb(old.number));
    return new;
  end if;
  n := new.data->>'number';
  if n is null or not staff or exists (select 1 from public.orders where number = n) then
    select coalesce(data->>'orderPrefix', 'OR-2026-') into p from public.shared where key = 'settings';
    p := coalesce(p, 'OR-2026-');
    loop
      n := p || lpad(nextval('public.order_no')::text, 5, '0');
      exit when not exists (select 1 from public.orders where number = n);
    end loop;
    new.data := jsonb_set(new.data, '{number}', to_jsonb(n));
  end if;
  new.number := n;
  return new;
end $$;
drop trigger if exists orders_guard on public.orders;
create trigger orders_guard before insert or update on public.orders for each row execute function public.guard_order();

-- a new trade customer signs up: create their customer record (or link the one staff already made with the same email)
create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare m jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb); cid text;
begin
  if coalesce(m->>'kind', '') <> 'customer' then return new; end if;
  select id into cid from public.customers where lower(email) = lower(new.email) and auth_uid is null limit 1;
  if cid is not null then
    update public.customers set auth_uid = new.id where id = cid;
    return new;
  end if;
  cid := 'c-' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 12);
  insert into public.customers (id, auth_uid, email, active, data) values (cid, new.id, lower(new.email), true,
    jsonb_build_object('id', cid, 'email', new.email, 'name', m->>'contact', 'contact', m->>'contact', 'username', m->>'username',
      'phone', m->>'phone', 'company', m->>'company', 'address', m->>'address', 'city', '', 'postcode', upper(coalesce(m->>'postcode', '')),
      'discount', 0, 'active', true, 'created', to_jsonb(now())));
  insert into public.notifications (id, to_id, data) values ('n-' || substr(md5(random()::text), 1, 12), 'admin',
    jsonb_build_object('to', 'admin', 'text', 'New customer account: ' || coalesce(m->>'company', '') || ' (' || coalesce(m->>'contact', '') || ').', 'at', now(), 'read', false));
  return new;
end $$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users for each row execute function public.handle_new_user();

-- after importing old data: start the quote and order numbers after the highest one already used
create or replace function public.sync_counters() returns void
language plpgsql security definer set search_path = public as $$
declare q bigint; o bigint;
begin
  if not public.is_staff() then raise exception 'Staff only'; end if;
  select coalesce(max(right(number, 5)::bigint), 0) into q from public.quotes where number ~ '\d{5}$';
  select coalesce(max(right(number, 5)::bigint), 0) into o from public.orders where number ~ '\d{5}$';
  if q > 0 then perform setval('public.quote_no', q, true); end if;
  if o > 0 then perform setval('public.order_no', o, true); end if;
end $$;

grant execute on function public.is_staff(), public.my_customer_id(), public.my_staff_id(), public.whoami(), public.sync_counters() to authenticated;

-- let the app reach these tables through the Data API (needed when "Grant API access to new tables automatically" was left off).
-- Signed-in users only; Row Level Security below still decides which rows each person sees.
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on public.customers, public.quotes, public.orders, public.notifications, public.shared, public.staff_only to authenticated;
grant select, update on public.staff to authenticated;
-- the server functions (staff-admin) use the service role: give it full access to these tables too
grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
alter default privileges in schema public grant all on tables to service_role;
alter default privileges in schema public grant all on sequences to service_role;
revoke all on public.customers, public.quotes, public.orders, public.notifications, public.shared, public.staff_only, public.staff from anon;

-- ---------- Row Level Security ----------
alter table public.staff enable row level security;
alter table public.customers enable row level security;
alter table public.quotes enable row level security;
alter table public.orders enable row level security;
alter table public.notifications enable row level security;
alter table public.shared enable row level security;
alter table public.staff_only enable row level security;

drop policy if exists staff_read on public.staff;
create policy staff_read on public.staff for select to authenticated using (auth_uid = auth.uid() or public.is_staff());
drop policy if exists staff_write on public.staff;
create policy staff_write on public.staff for update to authenticated using (public.is_staff()) with check (public.is_staff());

drop policy if exists shared_read on public.shared;
create policy shared_read on public.shared for select to authenticated using (true);
drop policy if exists shared_write on public.shared;
create policy shared_write on public.shared for all to authenticated using (public.is_staff()) with check (public.is_staff());

drop policy if exists staff_only_all on public.staff_only;
create policy staff_only_all on public.staff_only for all to authenticated using (public.is_staff()) with check (public.is_staff());

drop policy if exists customers_read on public.customers;
create policy customers_read on public.customers for select to authenticated using (auth_uid = auth.uid() or public.is_staff());
drop policy if exists customers_insert on public.customers;
create policy customers_insert on public.customers for insert to authenticated with check (public.is_staff());
drop policy if exists customers_update on public.customers;
create policy customers_update on public.customers for update to authenticated using (auth_uid = auth.uid() or public.is_staff()) with check (auth_uid = auth.uid() or public.is_staff());
drop policy if exists customers_delete on public.customers;
create policy customers_delete on public.customers for delete to authenticated using (public.is_staff());

drop policy if exists quotes_read on public.quotes;
create policy quotes_read on public.quotes for select to authenticated using (public.is_staff() or customer_id = public.my_customer_id());
drop policy if exists quotes_insert on public.quotes;
create policy quotes_insert on public.quotes for insert to authenticated with check (public.is_staff() or customer_id = public.my_customer_id());
drop policy if exists quotes_update on public.quotes;
create policy quotes_update on public.quotes for update to authenticated
  using (public.is_staff() or (customer_id = public.my_customer_id() and data->>'status' in ('Draft', 'Revision Required', 'Submitted')))
  with check (public.is_staff() or customer_id = public.my_customer_id());
drop policy if exists quotes_delete on public.quotes;
create policy quotes_delete on public.quotes for delete to authenticated using (public.is_staff() or (customer_id = public.my_customer_id() and data->>'status' = 'Draft'));

drop policy if exists orders_read on public.orders;
create policy orders_read on public.orders for select to authenticated using (public.is_staff() or customer_id = public.my_customer_id());
drop policy if exists orders_insert on public.orders;
create policy orders_insert on public.orders for insert to authenticated with check (public.is_staff() or customer_id = public.my_customer_id());
drop policy if exists orders_update on public.orders;
create policy orders_update on public.orders for update to authenticated using (public.is_staff()) with check (public.is_staff());
drop policy if exists orders_delete on public.orders;
create policy orders_delete on public.orders for delete to authenticated using (public.is_staff());

drop policy if exists notifications_read on public.notifications;
create policy notifications_read on public.notifications for select to authenticated
  using ((public.is_staff() and (to_id = 'admin' or to_id = public.my_staff_id())) or to_id = public.my_customer_id());
drop policy if exists notifications_insert on public.notifications;
create policy notifications_insert on public.notifications for insert to authenticated with check (auth.uid() is not null);
drop policy if exists notifications_update on public.notifications;
create policy notifications_update on public.notifications for update to authenticated
  using ((public.is_staff() and (to_id = 'admin' or to_id = public.my_staff_id())) or to_id = public.my_customer_id());
drop policy if exists notifications_delete on public.notifications;
create policy notifications_delete on public.notifications for delete to authenticated using (public.is_staff());

-- Contact form messages ("Talk to the team"). Run once in the SQL Editor (it is also at the end of schema.sql).
-- Anyone on the website can send a message (no login needed); only staff can read them.
-- Every message also lands in the staff notification bell. It records the address it is meant for
-- (Admin > Settings, "Contact form messages go to", queries@itsonlineportal.co.uk), ready for emailing once that mailbox exists.

create table if not exists public.enquiries (
  id uuid primary key default gen_random_uuid(),
  created_at timestamptz not null default now(),
  name text not null check (length(name) between 1 and 200),
  company text check (length(company) <= 200),
  email text not null check (length(email) between 3 and 200),
  phone text check (length(phone) <= 60),
  message text not null check (length(message) between 1 and 5000),
  send_to text,
  handled boolean not null default false
);

alter table public.enquiries enable row level security;
drop policy if exists enquiries_insert on public.enquiries;
create policy enquiries_insert on public.enquiries for insert to anon, authenticated with check (true);
drop policy if exists enquiries_staff on public.enquiries;
create policy enquiries_staff on public.enquiries for all to authenticated using (public.is_staff()) with check (public.is_staff());
grant insert on public.enquiries to anon, authenticated;
grant select, update, delete on public.enquiries to authenticated;

create or replace function public.enquiry_notify() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.send_to := coalesce((select data->>'enquiryEmail' from public.shared where key = 'settings'), 'queries@itsonlineportal.co.uk');
  new.handled := false;
  insert into public.notifications (id, to_id, data) values ('n-' || substr(md5(random()::text), 1, 12), 'admin',
    jsonb_build_object('to', 'admin', 'at', now(), 'read', false, 'enquiryId', new.id,
      'text', 'Website enquiry from ' || new.name || coalesce(' (' || nullif(new.company, '') || ')', '') || ', ' || new.email
        || coalesce(', ' || nullif(new.phone, ''), '') || ': ' || left(new.message, 400)));
  return new;
end $$;
drop trigger if exists enquiries_notify on public.enquiries;
create trigger enquiries_notify before insert on public.enquiries for each row execute function public.enquiry_notify();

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
create policy customers_insert on public.customers for insert to authenticated with check (public.is_manager());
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

