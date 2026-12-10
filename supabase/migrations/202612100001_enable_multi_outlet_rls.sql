-- Multi-outlet isolation: setiap akun email memiliki data outlet sendiri berdasarkan owner_id = auth.uid().
-- Data yang sudah ada sebelumnya otomatis dikaitkan ke akun user pertama di auth.users.

do $$
declare
  v_default_owner uuid;
begin
  select id into v_default_owner
  from auth.users
  order by created_at asc
  limit 1;

  -- 1. categories
  alter table public.categories add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.categories set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.categories alter column owner_id set not null;
  alter table public.categories alter column owner_id set default auth.uid();
  drop index if exists public.categories_name_unique_idx;
  create unique index if not exists categories_owner_name_unique_idx
    on public.categories (owner_id, lower(trim(name)));

  -- 2. units
  alter table public.units add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.units set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.units alter column owner_id set not null;
  alter table public.units alter column owner_id set default auth.uid();
  drop index if exists public.units_name_unique_idx;
  create unique index if not exists units_owner_name_unique_idx
    on public.units (owner_id, lower(trim(name)));

  -- 3. products
  alter table public.products add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.products set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.products alter column owner_id set not null;
  alter table public.products alter column owner_id set default auth.uid();
  drop index if exists public.products_code_unique_idx;
  create unique index if not exists products_owner_code_unique_idx
    on public.products (owner_id, lower(trim(code)));

  -- 4. product_units
  alter table public.product_units add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.product_units set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.product_units alter column owner_id set not null;
  alter table public.product_units alter column owner_id set default auth.uid();

  -- 5. suppliers
  alter table public.suppliers add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.suppliers set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.suppliers alter column owner_id set not null;
  alter table public.suppliers alter column owner_id set default auth.uid();

  -- 6. purchases
  alter table public.purchases add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.purchases set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.purchases alter column owner_id set not null;
  alter table public.purchases alter column owner_id set default auth.uid();

  -- 7. purchase_items
  alter table public.purchase_items add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.purchase_items set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.purchase_items alter column owner_id set not null;
  alter table public.purchase_items alter column owner_id set default auth.uid();

  -- 8. stock_movements
  alter table public.stock_movements add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.stock_movements set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.stock_movements alter column owner_id set not null;
  alter table public.stock_movements alter column owner_id set default auth.uid();

  -- 9. sales
  alter table public.sales add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.sales set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.sales alter column owner_id set not null;
  alter table public.sales alter column owner_id set default auth.uid();
  alter table public.sales drop constraint if exists sales_number_key;
  create unique index if not exists sales_owner_number_unique_idx
    on public.sales (owner_id, number);

  -- 10. sale_items
  alter table public.sale_items add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.sale_items set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.sale_items alter column owner_id set not null;
  alter table public.sale_items alter column owner_id set default auth.uid();

  -- 11. app_roles
  alter table public.app_roles add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.app_roles set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.app_roles alter column owner_id set not null;
  alter table public.app_roles alter column owner_id set default auth.uid();
  drop index if exists public.app_roles_name_unique_idx;
  create unique index if not exists app_roles_owner_name_unique_idx
    on public.app_roles (owner_id, lower(trim(name)));

  -- 12. outlet_profile (ubah dari single-row id=1 menjadi per owner_id)
  alter table public.outlet_profile add column if not exists owner_id uuid default auth.uid();
  if v_default_owner is not null then
    update public.outlet_profile set owner_id = v_default_owner where owner_id is null;
  end if;
  alter table public.outlet_profile alter column owner_id set not null;
  alter table public.outlet_profile alter column owner_id set default auth.uid();
  alter table public.outlet_profile drop constraint if exists outlet_profile_id_check;
  alter table public.outlet_profile drop constraint if exists outlet_profile_pkey;
  alter table public.outlet_profile add primary key (owner_id);
end $$;

-- Perbarui RLS Policies semua tabel menjadi terisolasi per owner_id = auth.uid()

drop policy if exists "categories_select_authenticated" on public.categories;
drop policy if exists "categories_insert_authenticated" on public.categories;
drop policy if exists "categories_update_authenticated" on public.categories;
create policy "categories_select_authenticated" on public.categories for select to authenticated using (auth.uid() = owner_id);
create policy "categories_insert_authenticated" on public.categories for insert to authenticated with check (auth.uid() = owner_id);
create policy "categories_update_authenticated" on public.categories for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

drop policy if exists "units_select_authenticated" on public.units;
drop policy if exists "units_insert_authenticated" on public.units;
drop policy if exists "units_update_authenticated" on public.units;
create policy "units_select_authenticated" on public.units for select to authenticated using (auth.uid() = owner_id);
create policy "units_insert_authenticated" on public.units for insert to authenticated with check (auth.uid() = owner_id);
create policy "units_update_authenticated" on public.units for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

drop policy if exists "products_select_authenticated" on public.products;
drop policy if exists "products_insert_authenticated" on public.products;
drop policy if exists "products_update_authenticated" on public.products;
create policy "products_select_authenticated" on public.products for select to authenticated using (auth.uid() = owner_id);
create policy "products_insert_authenticated" on public.products for insert to authenticated with check (auth.uid() = owner_id);
create policy "products_update_authenticated" on public.products for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

drop policy if exists "product_units_select_authenticated" on public.product_units;
drop policy if exists "product_units_insert_authenticated" on public.product_units;
drop policy if exists "product_units_update_authenticated" on public.product_units;
drop policy if exists "product_units_delete_authenticated" on public.product_units;
create policy "product_units_select_authenticated" on public.product_units for select to authenticated using (auth.uid() = owner_id);
create policy "product_units_insert_authenticated" on public.product_units for insert to authenticated with check (auth.uid() = owner_id);
create policy "product_units_update_authenticated" on public.product_units for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);
create policy "product_units_delete_authenticated" on public.product_units for delete to authenticated using (auth.uid() = owner_id);

drop policy if exists "suppliers_select_authenticated" on public.suppliers;
drop policy if exists "suppliers_insert_authenticated" on public.suppliers;
drop policy if exists "suppliers_update_authenticated" on public.suppliers;
create policy "suppliers_select_authenticated" on public.suppliers for select to authenticated using (auth.uid() = owner_id);
create policy "suppliers_insert_authenticated" on public.suppliers for insert to authenticated with check (auth.uid() = owner_id);
create policy "suppliers_update_authenticated" on public.suppliers for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

drop policy if exists "purchases_select_authenticated" on public.purchases;
drop policy if exists "purchases_insert_authenticated" on public.purchases;
create policy "purchases_select_authenticated" on public.purchases for select to authenticated using (auth.uid() = owner_id);
create policy "purchases_insert_authenticated" on public.purchases for insert to authenticated with check (auth.uid() = owner_id);

drop policy if exists "purchase_items_select_authenticated" on public.purchase_items;
drop policy if exists "purchase_items_insert_authenticated" on public.purchase_items;
create policy "purchase_items_select_authenticated" on public.purchase_items for select to authenticated using (auth.uid() = owner_id);
create policy "purchase_items_insert_authenticated" on public.purchase_items for insert to authenticated with check (auth.uid() = owner_id);

drop policy if exists "stock_movements_select_authenticated" on public.stock_movements;
drop policy if exists "stock_movements_insert_authenticated" on public.stock_movements;
create policy "stock_movements_select_authenticated" on public.stock_movements for select to authenticated using (auth.uid() = owner_id);
create policy "stock_movements_insert_authenticated" on public.stock_movements for insert to authenticated with check (auth.uid() = owner_id);

drop policy if exists "sales_select_authenticated" on public.sales;
drop policy if exists "sales_insert_authenticated" on public.sales;
drop policy if exists "sales_update_authenticated" on public.sales;
create policy "sales_select_authenticated" on public.sales for select to authenticated using (auth.uid() = owner_id);
create policy "sales_insert_authenticated" on public.sales for insert to authenticated with check (auth.uid() = owner_id);
create policy "sales_update_authenticated" on public.sales for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

drop policy if exists "sale_items_select_authenticated" on public.sale_items;
drop policy if exists "sale_items_insert_authenticated" on public.sale_items;
create policy "sale_items_select_authenticated" on public.sale_items for select to authenticated using (auth.uid() = owner_id);
create policy "sale_items_insert_authenticated" on public.sale_items for insert to authenticated with check (auth.uid() = owner_id);

drop policy if exists "app_roles_select_authenticated" on public.app_roles;
drop policy if exists "app_roles_insert_authenticated" on public.app_roles;
drop policy if exists "app_roles_update_authenticated" on public.app_roles;
create policy "app_roles_select_authenticated" on public.app_roles for select to authenticated using (auth.uid() = owner_id);
create policy "app_roles_insert_authenticated" on public.app_roles for insert to authenticated with check (auth.uid() = owner_id);
create policy "app_roles_update_authenticated" on public.app_roles for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

drop policy if exists "outlet_profile_select_authenticated" on public.outlet_profile;
drop policy if exists "outlet_profile_insert_authenticated" on public.outlet_profile;
drop policy if exists "outlet_profile_update_authenticated" on public.outlet_profile;
create policy "outlet_profile_select_authenticated" on public.outlet_profile for select to authenticated using (auth.uid() = owner_id);
create policy "outlet_profile_insert_authenticated" on public.outlet_profile for insert to authenticated with check (auth.uid() = owner_id);
create policy "outlet_profile_update_authenticated" on public.outlet_profile for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

-- RPC untuk membuat data default (role, satuan, profil outlet) saat akun email baru pertama kali masuk
create or replace function public.ensure_outlet_defaults()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if not exists (select 1 from public.app_roles where owner_id = v_user_id) then
    insert into public.app_roles (owner_id, name, role_type, pin_code, allowed_menus, can_void_sale)
    values
      (
        v_user_id,
        'Admin',
        'admin',
        '123456',
        array['/', '/kategori', '/produk', '/satuan', '/supplier', '/barang-masuk', '/stok', '/laporan', '/riwayat', '/role-akses', '/profil-outlet'],
        true
      ),
      (
        v_user_id,
        'Kasir',
        'cashier',
        '123456',
        array['/', '/riwayat'],
        false
      )
    on conflict do nothing;
  end if;

  if not exists (select 1 from public.units where owner_id = v_user_id) then
    insert into public.units (owner_id, name, default_conversion)
    values
      (v_user_id, 'pcs', 1),
      (v_user_id, 'lusin', 12),
      (v_user_id, 'dus', 24)
    on conflict do nothing;
  end if;

  insert into public.outlet_profile (owner_id, id, name, address, phone, logo_url)
  values (v_user_id, 1, 'Kasir Warung', '', '', '')
  on conflict (owner_id) do nothing;
end;
$$;

revoke all on function public.ensure_outlet_defaults() from public;
grant execute on function public.ensure_outlet_defaults() to authenticated;

-- Update semua RPC agar memfilter & mengisi owner_id = auth.uid()

create or replace function public.verify_role_pin(
  p_role_id uuid,
  p_pin text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_role public.app_roles%rowtype;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_role_id is null then
    raise exception 'Role wajib dipilih.';
  end if;

  select * into v_role
  from public.app_roles
  where id = p_role_id and owner_id = v_user_id and is_active = true;

  if not found then
    raise exception 'Role tidak ditemukan atau sudah nonaktif.';
  end if;

  if trim(coalesce(p_pin, '')) <> v_role.pin_code then
    raise exception 'PIN salah.';
  end if;

  return jsonb_build_object(
    'id', v_role.id,
    'name', v_role.name,
    'role_type', v_role.role_type,
    'allowed_menus', v_role.allowed_menus,
    'can_void_sale', (v_role.role_type = 'admin' or v_role.can_void_sale)
  );
end;
$$;

create or replace function public.verify_admin_pin(
  p_pin text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_exists boolean;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  select exists (
    select 1
    from public.app_roles
    where owner_id = v_user_id
      and is_active = true
      and (role_type = 'admin' or can_void_sale = true)
      and pin_code = trim(coalesce(p_pin, ''))
  ) into v_exists;

  if not v_exists then
    raise exception 'PIN Admin salah.';
  end if;

  return true;
end;
$$;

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

  perform pg_advisory_xact_lock(hashtext(p_request_id::text));

  select id into v_existing_id
  from public.purchases
  where request_id = p_request_id and owner_id = v_user_id;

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

  insert into public.purchases (owner_id, supplier_id, date, total, note, request_id, created_by)
  values (
    v_user_id,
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

    update public.products
    set
      stock = stock + v_qty,
      buy_price = v_buy_price
    where id = v_product_id and owner_id = v_user_id;

    if not found then
      raise exception 'Produk dengan ID % tidak ditemukan.', v_product_id;
    end if;

    insert into public.purchase_items (owner_id, purchase_id, product_id, qty, buy_price)
    values (v_user_id, v_purchase_id, v_product_id, v_qty, v_buy_price);

    insert into public.stock_movements (owner_id, product_id, type, qty, ref_id, note, created_by)
    values (
      v_user_id,
      v_product_id,
      'purchase',
      v_qty,
      v_purchase_id,
      coalesce(nullif(trim(p_note), ''), 'Barang masuk'),
      v_user_id
    );
  end loop;

  return jsonb_build_object(
    'purchase_id', v_purchase_id,
    'duplicate', false
  );
end;
$$;

create or replace function public.adjust_stock(
  p_product_id uuid,
  p_new_stock numeric(12, 2),
  p_note text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_current_stock numeric(12, 2);
  v_diff numeric(12, 2);
  v_clean_note text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_product_id is null then
    raise exception 'Produk wajib dipilih.';
  end if;

  if p_new_stock is null or p_new_stock < 0 then
    raise exception 'Stok baru tidak boleh negatif.';
  end if;

  v_clean_note := trim(coalesce(p_note, ''));
  if v_clean_note = '' then
    raise exception 'Alasan penyesuaian stok wajib diisi.';
  end if;

  select stock into v_current_stock
  from public.products
  where id = p_product_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Produk tidak ditemukan.';
  end if;

  v_diff := p_new_stock - v_current_stock;

  if v_diff = 0 then
    return jsonb_build_object(
      'changed', false,
      'diff', 0,
      'stock', v_current_stock
    );
  end if;

  insert into public.stock_movements (owner_id, product_id, type, qty, ref_id, note, created_by)
  values (
    v_user_id,
    p_product_id,
    'adjustment',
    v_diff,
    null,
    v_clean_note,
    v_user_id
  );

  update public.products
  set stock = p_new_stock
  where id = p_product_id and owner_id = v_user_id;

  return jsonb_build_object(
    'changed', true,
    'diff', v_diff,
    'stock', p_new_stock
  );
end;
$$;

create or replace function public.create_sale(
  p_request_id uuid,
  p_paid numeric(14, 2),
  p_items jsonb,
  p_session_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing public.sales%rowtype;
  v_session public.cashier_sessions%rowtype;
  v_tx_date date;
  v_sale_id uuid;
  v_number text;
  v_total numeric(14, 2) := 0;
  v_change numeric(14, 2) := 0;
  v_item jsonb;
  v_product_id uuid;
  v_unit_id uuid;
  v_qty numeric(12, 2);
  v_product public.products%rowtype;
  v_pu public.product_units%rowtype;
  v_base_qty numeric(12, 2);
  v_base_price numeric(12, 2);
  v_line_total numeric(14, 2);
  v_resolved_items jsonb := '[]'::jsonb;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_request_id is null then
    raise exception 'Request ID wajib diisi.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_request_id::text));

  select * into v_existing
  from public.sales
  where request_id = p_request_id and owner_id = v_user_id;

  if found then
    return jsonb_build_object(
      'sale_id', v_existing.id,
      'number', v_existing.number,
      'total', v_existing.total,
      'paid', v_existing.paid,
      'change', v_existing.change,
      'duplicate', true
    );
  end if;

  v_tx_date := (now() at time zone 'Asia/Makassar')::date;

  if p_session_id is not null then
    select * into v_session
    from public.cashier_sessions
    where id = p_session_id and user_id = v_user_id and status = 'open';

    if not found then
      raise exception 'Sesi kasir belum dibuka atau sudah ditutup.';
    end if;

    v_tx_date := v_session.transaction_date;
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Keranjang belanja masih kosong.';
  end if;

  if p_paid is null or p_paid < 0 then
    raise exception 'Jumlah pembayaran tidak valid.';
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_unit_id := nullif(v_item ->> 'unit_id', '')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);

    if v_product_id is null then
      raise exception 'Produk tidak valid.';
    end if;
    if v_qty is null or v_qty <= 0 then
      raise exception 'Jumlah barang harus lebih dari 0.';
    end if;

    select * into v_product
    from public.products
    where id = v_product_id and owner_id = v_user_id
    for update;

    if not found or not v_product.is_active then
      raise exception 'Produk tidak ditemukan atau sudah nonaktif.';
    end if;

    if v_unit_id is not null then
      select * into v_pu
      from public.product_units
      where product_id = v_product_id and unit_id = v_unit_id and owner_id = v_user_id;

      if not found then
        raise exception 'Satuan konversi untuk produk "%" tidak ditemukan.', v_product.name;
      end if;

      v_base_qty := round(v_qty * v_pu.conversion_qty, 2);
      if v_pu.sell_price is not null then
        v_line_total := round(v_qty * v_pu.sell_price, 2);
        v_base_price := round(v_pu.sell_price / v_pu.conversion_qty, 2);
      else
        v_base_price := v_product.sell_price;
        v_line_total := round(v_base_qty * v_base_price, 2);
      end if;
    else
      v_base_qty := v_qty;
      v_base_price := v_product.sell_price;
      v_line_total := round(v_base_qty * v_base_price, 2);
    end if;

    v_total := v_total + v_line_total;
    v_resolved_items := v_resolved_items || jsonb_build_object(
      'product_id', v_product_id,
      'qty', v_base_qty,
      'price', v_base_price,
      'buy_price', v_product.buy_price
    );
  end loop;

  if p_paid < v_total then
    raise exception 'Jumlah bayar kurang dari total belanja.';
  end if;

  v_change := p_paid - v_total;
  v_number := 'TRX-' || to_char(v_tx_date, 'YYYYMMDD') || '-' ||
    lpad(nextval('public.sales_number_seq')::text, 4, '0');

  insert into public.sales (owner_id, number, total, paid, change, status, request_id, created_by, session_id, transaction_date)
  values (v_user_id, v_number, v_total, p_paid, v_change, 'completed', p_request_id, v_user_id, p_session_id, v_tx_date)
  returning id into v_sale_id;

  for v_item in select * from jsonb_array_elements(v_resolved_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_base_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_base_price := (v_item ->> 'price')::numeric(12, 2);

    insert into public.sale_items (owner_id, sale_id, product_id, qty, price, buy_price)
    values (
      v_user_id,
      v_sale_id,
      v_product_id,
      v_base_qty,
      v_base_price,
      (v_item ->> 'buy_price')::numeric(12, 2)
    );

    insert into public.stock_movements (owner_id, product_id, type, qty, ref_id, note, created_by)
    values (
      v_user_id,
      v_product_id,
      'sale',
      -v_base_qty,
      v_sale_id,
      'Penjualan ' || v_number,
      v_user_id
    );

    update public.products
    set stock = stock - v_base_qty
    where id = v_product_id and owner_id = v_user_id;
  end loop;

  return jsonb_build_object(
    'sale_id', v_sale_id,
    'number', v_number,
    'total', v_total,
    'paid', p_paid,
    'change', v_change,
    'duplicate', false
  );
end;
$$;

create or replace function public.void_sale(
  p_sale_id uuid,
  p_reason text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_sale public.sales%rowtype;
  v_item record;
  v_reason text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_sale_id is null then
    raise exception 'ID transaksi wajib diisi.';
  end if;

  select * into v_sale
  from public.sales
  where id = p_sale_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Transaksi tidak ditemukan.';
  end if;

  if v_sale.status = 'void' then
    raise exception 'Transaksi ini sudah dibatalkan sebelumnya.';
  end if;

  v_reason := trim(coalesce(p_reason, ''));

  for v_item in
    select product_id, qty
    from public.sale_items
    where sale_id = p_sale_id and owner_id = v_user_id
  loop
    insert into public.stock_movements (owner_id, product_id, type, qty, ref_id, note, created_by)
    values (
      v_user_id,
      v_item.product_id,
      'adjustment',
      v_item.qty,
      p_sale_id,
      case
        when v_reason <> '' then 'Batal ' || v_sale.number || ': ' || v_reason
        else 'Batal ' || v_sale.number
      end,
      v_user_id
    );

    update public.products
    set stock = stock + v_item.qty
    where id = v_item.product_id and owner_id = v_user_id;
  end loop;

  update public.sales
  set
    status = 'void',
    void_reason = v_reason,
    voided_at = now()
  where id = p_sale_id and owner_id = v_user_id;

  return jsonb_build_object(
    'sale_id', p_sale_id,
    'number', v_sale.number,
    'status', 'void'
  );
end;
$$;

create or replace function public.void_sale_item(
  p_sale_id uuid,
  p_sale_item_id uuid,
  p_qty numeric(12, 2) default null,
  p_reason text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_sale public.sales%rowtype;
  v_item public.sale_items%rowtype;
  v_product_name text;
  v_remaining_count integer;
  v_remove_qty numeric(12, 2);
  v_new_total numeric(14, 2);
  v_new_change numeric(14, 2);
  v_reason text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_sale_id is null or p_sale_item_id is null then
    raise exception 'ID transaksi dan item wajib diisi.';
  end if;

  select * into v_sale
  from public.sales
  where id = p_sale_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Transaksi tidak ditemukan.';
  end if;

  if v_sale.status = 'void' then
    raise exception 'Transaksi sudah dibatalkan, item tidak dapat dihapus.';
  end if;

  select * into v_item
  from public.sale_items
  where id = p_sale_item_id and sale_id = p_sale_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Item transaksi tidak ditemukan.';
  end if;

  if p_qty is not null and p_qty <= 0 then
    raise exception 'Jumlah yang dihapus harus lebih dari 0.';
  end if;

  if p_qty is null or p_qty >= v_item.qty then
    v_remove_qty := v_item.qty;
  else
    v_remove_qty := p_qty;
  end if;

  select name into v_product_name
  from public.products
  where id = v_item.product_id and owner_id = v_user_id;

  select count(*) into v_remaining_count
  from public.sale_items
  where sale_id = p_sale_id and owner_id = v_user_id;

  v_reason := trim(coalesce(p_reason, ''));

  insert into public.stock_movements (owner_id, product_id, type, qty, ref_id, note, created_by)
  values (
    v_user_id,
    v_item.product_id,
    'adjustment',
    v_remove_qty,
    p_sale_id,
    'Hapus ' || v_remove_qty || ' ' || coalesce(v_product_name, 'item') || ' dari ' || v_sale.number,
    v_user_id
  );

  update public.products
  set stock = stock + v_remove_qty
  where id = v_item.product_id and owner_id = v_user_id;

  if v_remove_qty >= v_item.qty then
    if v_remaining_count <= 1 then
      update public.sales
      set
        status = 'void',
        void_reason = case when v_reason <> '' then v_reason else 'Semua item dihapus' end,
        voided_at = now()
      where id = p_sale_id and owner_id = v_user_id;

      return jsonb_build_object(
        'sale_id', p_sale_id,
        'status', 'void',
        'total', v_sale.total
      );
    end if;

    delete from public.sale_items
    where id = p_sale_item_id and owner_id = v_user_id;
  else
    update public.sale_items
    set qty = qty - v_remove_qty
    where id = p_sale_item_id and owner_id = v_user_id;
  end if;

  select coalesce(sum(round(qty * price, 2)), 0) into v_new_total
  from public.sale_items
  where sale_id = p_sale_id and owner_id = v_user_id;

  v_new_change := greatest(0, v_sale.paid - v_new_total);

  update public.sales
  set
    total = v_new_total,
    change = v_new_change
  where id = p_sale_id and owner_id = v_user_id;

  return jsonb_build_object(
    'sale_id', p_sale_id,
    'status', 'completed',
    'total', v_new_total,
    'change', v_new_change
  );
end;
$$;

