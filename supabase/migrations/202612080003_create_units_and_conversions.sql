create table if not exists public.units (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  default_conversion numeric(12, 2) not null default 1 check (default_conversion > 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create unique index if not exists units_name_unique_idx
  on public.units (lower(trim(name)));

alter table public.units enable row level security;

revoke all on table public.units from anon;
grant select, insert, update on table public.units to authenticated;

create policy "units_select_authenticated"
  on public.units
  for select
  to authenticated
  using (true);

create policy "units_insert_authenticated"
  on public.units
  for insert
  to authenticated
  with check (true);

create policy "units_update_authenticated"
  on public.units
  for update
  to authenticated
  using (true)
  with check (true);

-- Data satuan awal
insert into public.units (name, default_conversion)
values
  ('pcs', 1),
  ('lusin', 12),
  ('dus', 24)
on conflict do nothing;

create table if not exists public.product_units (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  unit_id uuid not null references public.units(id) on delete restrict,
  conversion_qty numeric(12, 2) not null check (conversion_qty > 0),
  sell_price numeric(12, 2) check (sell_price is null or sell_price >= 0),
  created_at timestamptz not null default now(),
  unique (product_id, unit_id)
);

create index if not exists product_units_product_id_idx
  on public.product_units (product_id);

alter table public.product_units enable row level security;

revoke all on table public.product_units from anon;
grant select, insert, update, delete on table public.product_units to authenticated;

create policy "product_units_select_authenticated"
  on public.product_units
  for select
  to authenticated
  using (true);

create policy "product_units_insert_authenticated"
  on public.product_units
  for insert
  to authenticated
  with check (true);

create policy "product_units_update_authenticated"
  on public.product_units
  for update
  to authenticated
  using (true)
  with check (true);

create policy "product_units_delete_authenticated"
  on public.product_units
  for delete
  to authenticated
  using (true);

