-- Saved drafts (18 Dec 2026): a customer (or staff member) saves their basket and finishes the order later.
-- Each login sees and changes only its own drafts. Safe to run more than once.
-- Supabase > SQL Editor > New query > paste > Run.

create table if not exists public.drafts (
  id text primary key,
  owner uuid not null default auth.uid() references auth.users (id) on delete cascade,
  data jsonb not null,
  updated_at timestamptz not null default now()
);
create index if not exists drafts_owner_idx on public.drafts (owner);

alter table public.drafts enable row level security;
revoke all on public.drafts from anon;
grant select, insert, update, delete on public.drafts to authenticated;

drop policy if exists drafts_own on public.drafts;
create policy drafts_own on public.drafts for all to authenticated
  using (owner = auth.uid()) with check (owner = auth.uid());

drop trigger if exists drafts_touch on public.drafts;
create trigger drafts_touch before insert or update on public.drafts for each row execute function public.touch_updated();
