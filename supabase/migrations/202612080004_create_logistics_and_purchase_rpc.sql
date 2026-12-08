create table if not exists public.suppliers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text not null default '',
  address text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create index if not exists suppliers_name_idx on public.suppliers (name);

alter table public.suppliers enable row level security;

revoke all on table public.suppliers from anon;
grant select, insert, update on table public.suppliers to authenticated;

create policy "suppliers_select_authenticated"
  on public.suppliers
  for select
  to authenticated
  using (true);

create policy "suppliers_insert_authenticated"
  on public.suppliers
  for insert
  to authenticated
  with check (true);

create policy "suppliers_update_authenticated"
  on public.suppliers
  for update
  to authenticated
  using (true)
  with check (true);

create table if not exists public.purchases (
  id uuid primary key default gen_random_uuid(),
  supplier_id uuid references public.suppliers(id) on delete restrict,
  date date not null default current_date,
  total numeric(14, 2) not null default 0 check (total >= 0),
  note text not null default '',
  request_id uuid not null unique,
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now()
);

create index if not exists purchases_date_idx on public.purchases (date desc, created_at desc);

alter table public.purchases enable row level security;

revoke all on table public.purchases from anon;
grant select, insert on table public.purchases to authenticated;

create policy "purchases_select_authenticated"
  on public.purchases
  for select
  to authenticated
  using (true);

create policy "purchases_insert_authenticated"
  on public.purchases
  for insert
  to authenticated
  with check (true);

create table if not exists public.purchase_items (
  id uuid primary key default gen_random_uuid(),
  purchase_id uuid not null references public.purchases(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete restrict,
  qty numeric(12, 2) not null check (qty > 0),
  buy_price numeric(12, 2) not null check (buy_price >= 0),
  created_at timestamptz not null default now()
);

create index if not exists purchase_items_purchase_id_idx on public.purchase_items (purchase_id);

alter table public.purchase_items enable row level security;

revoke all on table public.purchase_items from anon;
grant select, insert on table public.purchase_items to authenticated;

create policy "purchase_items_select_authenticated"
  on public.purchase_items
  for select
  to authenticated
  using (true);

create policy "purchase_items_insert_authenticated"
  on public.purchase_items
  for insert
  to authenticated
  with check (true);

create table if not exists public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete restrict,
  type text not null check (type in ('purchase', 'sale', 'adjustment')),
  qty numeric(12, 2) not null,
  ref_id uuid,
  note text not null default '',
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now()
);

create index if not exists stock_movements_product_id_idx
  on public.stock_movements (product_id, created_at desc);

alter table public.stock_movements enable row level security;

revoke all on table public.stock_movements from anon;
grant select, insert on table public.stock_movements to authenticated;

create policy "stock_movements_select_authenticated"
  on public.stock_movements
  for select
  to authenticated
  using (true);

create policy "stock_movements_insert_authenticated"
  on public.stock_movements
  for insert
  to authenticated
  with check (true);

create or replace function public.create_purchase(
  p_request_id uuid,
  p_supplier_id uuid,
  p_date date,
  p_note text,
  p_items jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing_id uuid;
  v_purchase_id uuid;
  v_total numeric(14, 2) := 0;
  v_item jsonb;
  v_product_id uuid;
  v_qty numeric(12, 2);
  v_buy_price numeric(12, 2);
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_request_id is null then
    raise exception 'Request ID wajib diisi.';
  end if;

  -- Kunci berdasarkan request_id untuk mencegah simpan dobel saat request bersamaan
  perform pg_advisory_xact_lock(hashtext(p_request_id::text));

  select id into v_existing_id
  from public.purchases
  where request_id = p_request_id;

  if v_existing_id is not null then
    return jsonb_build_object(
      'purchase_id', v_existing_id,
      'duplicate', true
    );
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Daftar barang masuk tidak boleh kosong.';
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_buy_price := (v_item ->> 'buy_price')::numeric(12, 2);

    if v_product_id is null then
      raise exception 'Produk tidak valid.';
    end if;
    if v_qty is null or v_qty <= 0 then
      raise exception 'Jumlah barang harus lebih dari 0.';
    end if;
    if v_buy_price is null or v_buy_price < 0 then
      raise exception 'Harga beli tidak boleh negatif.';
    end if;

    v_total := v_total + (v_qty * v_buy_price);
  end loop;

  insert into public.purchases (supplier_id, date, total, note, request_id, created_by)
  values (
    p_supplier_id,
    coalesce(p_date, current_date),
    v_total,
    coalesce(p_note, ''),
    p_request_id,
    v_user_id
  )
  returning id into v_purchase_id;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_buy_price := (v_item ->> 'buy_price')::numeric(12, 2);

    insert into public.purchase_items (purchase_id, product_id, qty, buy_price)
    values (v_purchase_id, v_product_id, v_qty, v_buy_price);

    insert into public.stock_movements (product_id, type, qty, ref_id, note, created_by)
    values (
      v_product_id,
      'purchase',
      v_qty,
      v_purchase_id,
      coalesce(nullif(trim(p_note), ''), 'Barang masuk'),
      v_user_id
    );

    update public.products
    set
      stock = stock + v_qty,
      buy_price = v_buy_price
    where id = v_product_id;

    if not found then
      raise exception 'Produk dengan ID % tidak ditemukan.', v_product_id;
    end if;
  end loop;

  return jsonb_build_object(
    'purchase_id', v_purchase_id,
    'duplicate', false
  );
end;
$$;

revoke all on function public.create_purchase(uuid, uuid, date, text, jsonb) from public;
grant execute on function public.create_purchase(uuid, uuid, date, text, jsonb) to authenticated;

