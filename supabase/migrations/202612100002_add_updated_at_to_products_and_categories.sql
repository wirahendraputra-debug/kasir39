-- Migration Step 13: tambah kolom updated_at & trigger pembaruan otomatis di products dan categories

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

alter table public.categories
  add column if not exists updated_at timestamptz not null default now();

create index if not exists categories_updated_at_idx
  on public.categories (updated_at asc);

drop trigger if exists set_categories_updated_at on public.categories;
create trigger set_categories_updated_at
  before update on public.categories
  for each row
  execute function public.set_updated_at();

alter table public.products
  add column if not exists updated_at timestamptz not null default now();

create index if not exists products_updated_at_idx
  on public.products (updated_at asc);

drop trigger if exists set_products_updated_at on public.products;
create trigger set_products_updated_at
  before update on public.products
  for each row
  execute function public.set_updated_at();
