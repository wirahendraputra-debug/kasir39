create table if not exists public.products (
  id uuid primary key default gen_random_uuid(),
  code text not null,
  name text not null,
  category_id uuid references public.categories(id) on delete restrict,
  unit text not null default 'pcs',
  buy_price numeric(12, 2) not null default 0 check (buy_price >= 0),
  sell_price numeric(12, 2) not null default 0 check (sell_price >= 0),
  stock numeric(12, 2) not null default 0,
  min_stock numeric(12, 2) not null default 0 check (min_stock >= 0),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create unique index if not exists products_code_unique_idx
  on public.products (lower(trim(code)));

create index if not exists products_name_idx
  on public.products (name);

create index if not exists products_category_id_idx
  on public.products (category_id);

alter table public.products enable row level security;

revoke all on table public.products from anon;
grant select, insert, update on table public.products to authenticated;

create policy "products_select_authenticated"
  on public.products
  for select
  to authenticated
  using (true);

create policy "products_insert_authenticated"
  on public.products
  for insert
  to authenticated
  with check (true);

create policy "products_update_authenticated"
  on public.products
  for update
  to authenticated
  using (true)
  with check (true);

