-- Sales User may add a NEW customer while placing an order (18 Dec 2026).
-- They still cannot change existing customers, and a customer they add always starts at 0% discount.
-- Run AFTER sales-user.sql. Safe to run more than once. Supabase > SQL Editor > paste > Run.

drop policy if exists customers_insert on public.customers;
create policy customers_insert on public.customers for insert to authenticated with check (public.is_staff());

create or replace function public.guard_customer() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.email := lower(coalesce(new.data->>'email', new.email));
  if public.is_staff() or auth.uid() is null then
    new.active := coalesce((new.data->>'active')::boolean, new.active);
    if tg_op = 'INSERT' and auth.uid() is not null and not public.is_manager() then
      new.data := jsonb_set(new.data, '{discount}', '0'::jsonb);   -- a Sales User never sets a discount
      new.active := true;
    end if;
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
