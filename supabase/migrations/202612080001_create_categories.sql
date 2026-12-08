create table if not exists public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create unique index if not exists categories_name_unique_idx
  on public.categories (lower(trim(name)));

alter table public.categories enable row level security;

revoke all on table public.categories from anon;
grant select, insert, update on table public.categories to authenticated;

create policy "categories_select_authenticated"
  on public.categories
  for select
  to authenticated
  using (true);

create policy "categories_insert_authenticated"
  on public.categories
  for insert
  to authenticated
  with check (true);

create policy "categories_update_authenticated"
  on public.categories
  for update
  to authenticated
  using (true)
  with check (true);

