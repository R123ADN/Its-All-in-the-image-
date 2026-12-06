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
