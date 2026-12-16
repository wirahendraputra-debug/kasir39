-- Fitur Customer & Membership (Diskon Member + Poin Belanja)

-- 1. Tabel customers (RLS aktif, hanya authenticated, grant eksplisit)
create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  member_code text not null default '',
  name text not null,
  phone text not null default '',
  address text not null default '',
  is_member boolean not null default false,
  points_balance numeric(12, 2) not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists customers_owner_member_code_uidx
  on public.customers (owner_id, lower(trim(member_code)))
  where trim(member_code) <> '';

create index if not exists customers_owner_name_idx
  on public.customers (owner_id, is_active, name asc);

alter table public.customers enable row level security;

revoke all on table public.customers from anon;
grant select, insert, update on table public.customers to authenticated;

drop policy if exists "customers_select_authenticated" on public.customers;
drop policy if exists "customers_insert_authenticated" on public.customers;
drop policy if exists "customers_update_authenticated" on public.customers;

create policy "customers_select_authenticated"
  on public.customers
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "customers_insert_authenticated"
  on public.customers
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "customers_update_authenticated"
  on public.customers
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

-- Trigger auto-generate member_code (MBR-0001) jika is_member = true dan member_code kosong
create or replace function public.customers_before_save()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_seq integer;
begin
  new.updated_at := now();
  new.name := trim(coalesce(new.name, ''));
  new.phone := trim(coalesce(new.phone, ''));
  new.address := trim(coalesce(new.address, ''));
  new.member_code := trim(coalesce(new.member_code, ''));

  if new.is_member and new.member_code = '' then
    perform pg_advisory_xact_lock(hashtext('member_code_' || new.owner_id::text));
    select coalesce(max(substring(member_code from '(\d+)$')::integer), 0) + 1
    into v_seq
    from public.customers
    where owner_id = new.owner_id
      and member_code ~ '^MBR-\d+$';
    new.member_code := 'MBR-' || lpad(v_seq::text, 4, '0');
  end if;

  return new;
end;
$$;

drop trigger if exists trg_customers_before_save on public.customers;
create trigger trg_customers_before_save
  before insert or update on public.customers
  for each row
  execute function public.customers_before_save();

-- 2. Tabel customer_point_movements (riwayat perolehan & penukaran poin)
create table if not exists public.customer_point_movements (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  customer_id uuid not null references public.customers(id) on delete cascade,
  sale_id uuid references public.sales(id) on delete set null,
  type text not null check (type in ('earn', 'redeem', 'adjust', 'void_sale')),
  points numeric(12, 2) not null,
  note text not null default '',
  created_at timestamptz not null default now()
);

create index if not exists idx_customer_point_movements_customer
  on public.customer_point_movements (owner_id, customer_id, created_at desc);

alter table public.customer_point_movements enable row level security;

revoke all on table public.customer_point_movements from anon;
grant select on table public.customer_point_movements to authenticated;

drop policy if exists "customer_point_movements_select_authenticated" on public.customer_point_movements;
create policy "customer_point_movements_select_authenticated"
  on public.customer_point_movements
  for select
  to authenticated
  using (auth.uid() = owner_id);

-- 3. Pengaturan Membership di app_settings
alter table public.app_settings
  add column if not exists member_discount_percent numeric(5, 2) not null default 0,
  add column if not exists points_earn_per_amount numeric(14, 2) not null default 10000,
  add column if not exists points_redeem_value numeric(14, 2) not null default 100;

-- 4. Kolom membership di sales
alter table public.sales
  add column if not exists customer_id uuid references public.customers(id) on delete set null,
  add column if not exists subtotal numeric(14, 2) not null default 0,
  add column if not exists member_discount_amount numeric(14, 2) not null default 0,
  add column if not exists points_redeemed numeric(12, 2) not null default 0,
  add column if not exists points_discount_amount numeric(14, 2) not null default 0,
  add column if not exists points_earned numeric(12, 2) not null default 0;

create index if not exists idx_sales_owner_customer
  on public.sales (owner_id, customer_id)
  where customer_id is not null;

-- 5. Perbarui create_sale untuk mendukung customer_id, diskon member, dan tukar/perolehan poin
drop function if exists public.create_sale(uuid, numeric, jsonb, uuid, text, text);

create or replace function public.create_sale(
  p_request_id uuid,
  p_paid numeric(14, 2),
  p_items jsonb,
  p_session_id uuid default null,
  p_payment_method_code text default 'tunai',
  p_payment_reference text default '',
  p_customer_id uuid default null,
  p_points_redeemed numeric(12, 2) default 0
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
  v_subtotal numeric(14, 2) := 0;
  v_member_discount numeric(14, 2) := 0;
  v_points_redeemed numeric(12, 2) := 0;
  v_points_discount numeric(14, 2) := 0;
  v_points_earned numeric(12, 2) := 0;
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
  v_pm_code text;
  v_pm_ref text;
  v_needs_check boolean := false;
  v_check_reason text := '';
  v_mov jsonb;
  v_cost_amount numeric(16, 2);
  v_unit_cost numeric(16, 4);
  v_customer public.customers%rowtype;
  v_member_disc_pct numeric(5, 2) := 0;
  v_earn_per_amount numeric(14, 2) := 10000;
  v_redeem_val numeric(14, 2) := 100;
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
      'subtotal', v_existing.subtotal,
      'member_discount_amount', v_existing.member_discount_amount,
      'points_redeemed', v_existing.points_redeemed,
      'points_discount_amount', v_existing.points_discount_amount,
      'points_earned', v_existing.points_earned,
      'total', v_existing.total,
      'paid', v_existing.paid,
      'change', v_existing.change,
      'payment_method_code', v_existing.payment_method_code,
      'payment_reference', v_existing.payment_reference,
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

  -- Validasi customer bila dipilih
  if p_customer_id is not null then
    select * into v_customer
    from public.customers
    where id = p_customer_id and owner_id = v_user_id
    for update;

    if not found then
      raise exception 'Data pelanggan tidak ditemukan.';
    end if;
  end if;

  select
    coalesce(member_discount_percent, 0),
    coalesce(points_earn_per_amount, 10000),
    coalesce(points_redeem_value, 100)
  into v_member_disc_pct, v_earn_per_amount, v_redeem_val
  from public.app_settings
  where owner_id = v_user_id;

  v_pm_code := lower(coalesce(nullif(trim(p_payment_method_code), ''), 'tunai'));
  v_pm_ref := coalesce(trim(p_payment_reference), '');

  if v_pm_code <> 'tunai' then
    if not exists (
      select 1 from public.payment_methods
      where owner_id = v_user_id and code = v_pm_code
    ) then
      v_needs_check := true;
      v_check_reason := format('Metode bayar "%s" tidak dikenal, diperlakukan sebagai tunai', v_pm_code);
      v_pm_code := 'tunai';
    end if;
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_unit_id := nullif(trim(coalesce(v_item ->> 'unit_id', '')), '')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);

    if v_product_id is null or v_qty is null or v_qty <= 0 then
      raise exception 'Item keranjang tidak valid.';
    end if;

    select * into v_product
    from public.products
    where id = v_product_id and owner_id = v_user_id
    for update;

    if not found then
      raise exception 'Produk tidak ditemukan.';
    end if;

    if v_unit_id is not null then
      select * into v_pu
      from public.product_units
      where id = v_unit_id and product_id = v_product_id;

      if found then
        v_base_qty := round(v_qty * v_pu.conversion, 2);
        v_base_price := round(v_pu.sell_price / v_pu.conversion, 2);
        v_line_total := round(v_qty * v_pu.sell_price, 2);
      else
        v_base_qty := v_qty;
        v_base_price := v_product.sell_price;
        v_line_total := round(v_qty * v_product.sell_price, 2);
      end if;
    else
      v_base_qty := v_qty;
      v_base_price := v_product.sell_price;
      v_line_total := round(v_qty * v_product.sell_price, 2);
    end if;

    v_subtotal := v_subtotal + v_line_total;
    v_resolved_items := v_resolved_items || jsonb_build_object(
      'product_id', v_product_id,
      'qty', v_base_qty,
      'price', v_base_price,
      'buy_price', v_product.buy_price
    );
  end loop;

  -- Hitung diskon member & tukar poin jika pelanggan adalah member
  if p_customer_id is not null and v_customer.is_member then
    if v_member_disc_pct > 0 then
      v_member_discount := round(v_subtotal * v_member_disc_pct / 100.0, 0);
    end if;

    v_points_redeemed := greatest(0, coalesce(p_points_redeemed, 0));
    if v_points_redeemed > 0 then
      if v_points_redeemed > v_customer.points_balance then
        raise exception 'Poin yang ditukar (%) melebihi saldo poin member (%).',
          v_points_redeemed, v_customer.points_balance;
      end if;
      v_points_discount := round(v_points_redeemed * v_redeem_val, 0);
      if v_points_discount > (v_subtotal - v_member_discount) then
        v_points_discount := greatest(0, v_subtotal - v_member_discount);
      end if;
    end if;
  end if;

  v_total := greatest(0, v_subtotal - v_member_discount - v_points_discount);

  if p_paid < v_total then
    raise exception 'Jumlah bayar kurang dari total belanja.';
  end if;

  if p_customer_id is not null and v_customer.is_member and v_earn_per_amount > 0 then
    v_points_earned := floor(v_total / v_earn_per_amount);
  end if;

  v_change := p_paid - v_total;
  v_number := 'TRX-' || to_char(v_tx_date, 'YYYYMMDD') || '-' ||
    lpad(nextval('public.sales_number_seq')::text, 4, '0');

  insert into public.sales (
    owner_id, number, subtotal, member_discount_amount, points_redeemed,
    points_discount_amount, points_earned, total, paid, change, status,
    request_id, created_by, session_id, transaction_date,
    payment_method_code, payment_reference, needs_check, check_reason, customer_id
  )
  values (
    v_user_id, v_number, v_subtotal, v_member_discount, v_points_redeemed,
    v_points_discount, v_points_earned, v_total, p_paid, v_change, 'completed',
    p_request_id, v_user_id, p_session_id, v_tx_date,
    v_pm_code, v_pm_ref, v_needs_check, v_check_reason, p_customer_id
  )
  returning id into v_sale_id;

  -- Catat pergerakan & saldo poin member
  if p_customer_id is not null and v_customer.is_member then
    if v_points_redeemed > 0 then
      insert into public.customer_point_movements (owner_id, customer_id, sale_id, type, points, note)
      values (v_user_id, p_customer_id, v_sale_id, 'redeem', -v_points_redeemed, 'Tukar poin di ' || v_number);
    end if;
    if v_points_earned > 0 then
      insert into public.customer_point_movements (owner_id, customer_id, sale_id, type, points, note)
      values (v_user_id, p_customer_id, v_sale_id, 'earn', v_points_earned, 'Poin belanja ' || v_number);
    end if;
    if v_points_redeemed <> 0 or v_points_earned <> 0 then
      update public.customers
      set points_balance = greatest(0, points_balance - v_points_redeemed + v_points_earned)
      where id = p_customer_id;
    end if;
  end if;

  for v_item in select * from jsonb_array_elements(v_resolved_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_base_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_base_price := (v_item ->> 'price')::numeric(12, 2);

    v_mov := public.apply_stock_movement(
      v_user_id,
      v_product_id,
      'sale',
      -v_base_qty,
      v_sale_id,
      'Penjualan ' || v_number,
      null,
      null
    );

    v_unit_cost := (v_mov ->> 'unit_cost')::numeric(16, 4);
    v_cost_amount := abs((v_mov ->> 'total_cost')::numeric(16, 2));

    insert into public.sale_items (
      owner_id, sale_id, product_id, qty, price, buy_price, cost_amount, unit_cost
    )
    values (
      v_user_id, v_sale_id, v_product_id, v_base_qty, v_base_price,
      (v_item ->> 'buy_price')::numeric(12, 2), v_cost_amount, v_unit_cost
    );
  end loop;

  begin
    perform public._post_sale_journal(v_sale_id, false);
  exception when others then
    insert into public.accounting_posting_errors (owner_id, source_type, source_id, error_message)
    values (v_user_id, 'sale', v_sale_id::text, sqlerrm);
  end;

  return jsonb_build_object(
    'sale_id', v_sale_id,
    'number', v_number,
    'subtotal', v_subtotal,
    'member_discount_amount', v_member_discount,
    'points_redeemed', v_points_redeemed,
    'points_discount_amount', v_points_discount,
    'points_earned', v_points_earned,
    'total', v_total,
    'paid', p_paid,
    'change', v_change,
    'payment_method_code', v_pm_code,
    'payment_reference', v_pm_ref,
    'duplicate', false
  );
end;
$$;

revoke all on function public.create_sale(uuid, numeric, jsonb, uuid, text, text, uuid, numeric) from public;
grant execute on function public.create_sale(uuid, numeric, jsonb, uuid, text, text, uuid, numeric) to authenticated;

-- 6. Perbarui sync_sale untuk mendukung customer_id, diskon member, dan poin offline
drop function if exists public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric, text, text);

create or replace function public.sync_sale(
  p_client_request_id uuid,
  p_local_number text,
  p_occurred_at timestamptz,
  p_items jsonb,
  p_total numeric(14, 2),
  p_paid numeric(14, 2),
  p_change numeric(14, 2),
  p_payment_method_code text default 'tunai',
  p_payment_reference text default '',
  p_customer_id uuid default null,
  p_points_redeemed numeric(12, 2) default 0,
  p_member_discount_amount numeric(14, 2) default 0,
  p_points_discount_amount numeric(14, 2) default 0,
  p_subtotal numeric(14, 2) default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing public.sales%rowtype;
  v_sale_id uuid;
  v_number text;
  v_clean_local_number text;
  v_occurred_at timestamptz;
  v_tx_date date;
  v_item jsonb;
  v_product_id uuid;
  v_qty numeric(12, 2);
  v_price numeric(12, 2);
  v_buy_price numeric(12, 2);
  v_product public.products%rowtype;
  v_new_stock numeric(12, 2);
  v_needs_check boolean := false;
  v_reasons text[] := array[]::text[];
  v_reason_text text := '';
  v_pm_code text;
  v_pm_ref text;
  v_mov jsonb;
  v_unit_cost numeric(16, 4);
  v_cost_amount numeric(16, 2);
  v_customer public.customers%rowtype;
  v_valid_customer_id uuid := null;
  v_earn_per_amount numeric(14, 2) := 10000;
  v_points_earned numeric(12, 2) := 0;
  v_points_redeemed numeric(12, 2) := greatest(0, coalesce(p_points_redeemed, 0));
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_client_request_id is null then
    raise exception 'Client request ID wajib diisi.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_client_request_id::text));

  select * into v_existing
  from public.sales
  where request_id = p_client_request_id and owner_id = v_user_id;

  if found then
    return jsonb_build_object(
      'sale_id', v_existing.id,
      'number', v_existing.number,
      'local_number', v_existing.local_number,
      'total', v_existing.total,
      'paid', v_existing.paid,
      'change', v_existing.change,
      'payment_method_code', v_existing.payment_method_code,
      'payment_reference', v_existing.payment_reference,
      'duplicate', true,
      'status', case when v_existing.needs_check then 'perlu_dicek' else 'ok' end,
      'needs_check', v_existing.needs_check,
      'reason', nullif(v_existing.check_reason, '')
    );
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Daftar item transaksi tidak boleh kosong.';
  end if;

  if p_total is null or p_total < 0 or p_paid is null or p_paid < 0 or p_change is null or p_change < 0 then
    raise exception 'Nilai total, bayar, atau kembalian tidak valid.';
  end if;

  if p_customer_id is not null then
    select * into v_customer
    from public.customers
    where id = p_customer_id and owner_id = v_user_id
    for update;

    if found then
      v_valid_customer_id := v_customer.id;
      if v_customer.is_member then
        select coalesce(points_earn_per_amount, 10000) into v_earn_per_amount
        from public.app_settings where owner_id = v_user_id;
        if v_earn_per_amount > 0 then
          v_points_earned := floor(p_total / v_earn_per_amount);
        end if;
      end if;
    else
      v_needs_check := true;
      v_reasons := array_append(v_reasons, 'Data pelanggan tidak ditemukan saat sinkronisasi');
    end if;
  end if;

  v_pm_code := lower(coalesce(nullif(trim(p_payment_method_code), ''), 'tunai'));
  v_pm_ref := coalesce(trim(p_payment_reference), '');

  if v_pm_code <> 'tunai' then
    if not exists (
      select 1 from public.payment_methods
      where owner_id = v_user_id and code = v_pm_code
    ) then
      v_reasons := array_append(
        v_reasons,
        format('Metode bayar "%s" tidak dikenal, diperlakukan sebagai tunai', v_pm_code)
      );
      v_needs_check := true;
      v_pm_code := 'tunai';
    end if;
  end if;

  v_occurred_at := coalesce(p_occurred_at, now());
  v_tx_date := (v_occurred_at at time zone 'Asia/Makassar')::date;
  v_clean_local_number := nullif(trim(coalesce(p_local_number, '')), '');

  if v_clean_local_number is not null and not exists (
    select 1 from public.sales where number = v_clean_local_number
  ) then
    v_number := v_clean_local_number;
  else
    v_number := 'TRX-' || to_char(v_tx_date, 'YYYYMMDD') || '-' ||
      lpad(nextval('public.sales_number_seq')::text, 4, '0');
    if v_clean_local_number is not null then
      v_reasons := array_append(
        v_reasons,
        format('Nomor struk lokal %s sudah terpakai, diganti menjadi %s', v_clean_local_number, v_number)
      );
      v_needs_check := true;
    end if;
  end if;

  insert into public.sales (
    owner_id, number, local_number, subtotal, member_discount_amount,
    points_redeemed, points_discount_amount, points_earned,
    total, paid, change, status, request_id,
    created_by, created_at, transaction_date, payment_method_code, payment_reference,
    needs_check, check_reason, customer_id
  )
  values (
    v_user_id, v_number, v_clean_local_number,
    coalesce(p_subtotal, p_total), coalesce(p_member_discount_amount, 0),
    v_points_redeemed, coalesce(p_points_discount_amount, 0), v_points_earned,
    p_total, p_paid, p_change, 'completed', p_client_request_id,
    v_user_id, v_occurred_at, v_tx_date, v_pm_code, v_pm_ref,
    false, '', v_valid_customer_id
  )
  returning id into v_sale_id;

  if v_valid_customer_id is not null and v_customer.is_member then
    if v_points_redeemed > 0 then
      insert into public.customer_point_movements (owner_id, customer_id, sale_id, type, points, note)
      values (v_user_id, v_valid_customer_id, v_sale_id, 'redeem', -v_points_redeemed, 'Tukar poin (offline) ' || v_number);
    end if;
    if v_points_earned > 0 then
      insert into public.customer_point_movements (owner_id, customer_id, sale_id, type, points, note)
      values (v_user_id, v_valid_customer_id, v_sale_id, 'earn', v_points_earned, 'Poin belanja (offline) ' || v_number);
    end if;
    if v_points_redeemed <> 0 or v_points_earned <> 0 then
      update public.customers
      set points_balance = greatest(0, points_balance - v_points_redeemed + v_points_earned)
      where id = v_valid_customer_id;
    end if;
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_price := (v_item ->> 'price')::numeric(12, 2);
    v_buy_price := coalesce((v_item ->> 'buy_price')::numeric(12, 2), 0);

    if v_qty is null or v_qty <= 0 or v_price is null or v_price < 0 then
      raise exception 'Item sinkronisasi tidak valid.';
    end if;

    select * into v_product
    from public.products
    where id = v_product_id and owner_id = v_user_id
    for update;

    if not found then
      v_needs_check := true;
      v_reasons := array_append(v_reasons, format('Produk %s sudah tidak ada', coalesce(v_product_id::text, '-')));

      insert into public.sale_items (
        owner_id, sale_id, product_id, raw_product_id, qty, price, buy_price, cost_amount, unit_cost, created_at
      )
      values (
        v_user_id, v_sale_id, null, v_product_id, v_qty, v_price, v_buy_price, 0, 0, v_occurred_at
      );
    else
      v_mov := public.apply_stock_movement(
        v_user_id,
        v_product_id,
        'sale',
        -v_qty,
        v_sale_id,
        'Sync penjualan ' || v_number,
        null,
        null,
        v_occurred_at
      );

      v_new_stock := (v_mov ->> 'stock')::numeric(12, 2);
      v_unit_cost := (v_mov ->> 'unit_cost')::numeric(16, 4);
      v_cost_amount := abs((v_mov ->> 'total_cost')::numeric(16, 2));

      insert into public.sale_items (
        owner_id, sale_id, product_id, raw_product_id, qty, price, buy_price, cost_amount, unit_cost, created_at
      )
      values (
        v_user_id, v_sale_id, v_product_id, v_product_id, v_qty, v_price,
        v_product.buy_price, v_cost_amount, v_unit_cost, v_occurred_at
      );

      if v_new_stock < 0 then
        v_needs_check := true;
        v_reasons := array_append(
          v_reasons,
          format('Stok "%s" menjadi minus (%s)', v_product.name, v_new_stock)
        );
      end if;
    end if;
  end loop;

  v_reason_text := array_to_string(v_reasons, '; ');

  if v_needs_check then
    update public.sales
    set needs_check = true,
        check_reason = v_reason_text
    where id = v_sale_id;
  end if;

  begin
    perform public._post_sale_journal(v_sale_id, true);
  exception when others then
    insert into public.accounting_posting_errors (owner_id, source_type, source_id, error_message)
    values (v_user_id, 'sale', v_sale_id::text, sqlerrm);
  end;

  return jsonb_build_object(
    'sale_id', v_sale_id,
    'number', v_number,
    'local_number', v_clean_local_number,
    'total', p_total,
    'paid', p_paid,
    'change', p_change,
    'payment_method_code', v_pm_code,
    'payment_reference', v_pm_ref,
    'duplicate', false,
    'status', case when v_needs_check then 'perlu_dicek' else 'ok' end,
    'needs_check', v_needs_check,
    'reason', nullif(v_reason_text, '')
  );
end;
$$;

revoke all on function public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric, text, text, uuid, numeric, numeric, numeric, numeric) from public;
grant execute on function public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric, text, text, uuid, numeric, numeric, numeric, numeric) to authenticated;

-- 7. Perbarui void_sale: kembalikan poin yang ditukar/diperoleh bila transaksi punya member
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
  v_return_cost numeric(16, 2);
  v_return_unit numeric(16, 4);
  v_journal_id uuid;
  v_point_delta numeric(12, 2);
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
    select product_id, qty, cost_amount, unit_cost
    from public.sale_items
    where sale_id = p_sale_id and owner_id = v_user_id
  loop
    if v_item.product_id is not null then
      v_return_cost := coalesce(v_item.cost_amount, 0);
      v_return_unit := coalesce(v_item.unit_cost, round(v_return_cost / v_item.qty, 4));

      perform public.apply_stock_movement(
        v_user_id,
        v_item.product_id,
        'void_sale',
        v_item.qty,
        p_sale_id,
        case
          when v_reason <> '' then 'Batal ' || v_sale.number || ': ' || v_reason
          else 'Batal ' || v_sale.number
        end,
        v_return_unit,
        v_return_cost
      );
    end if;
  end loop;

  -- Kembalikan poin member bila ada
  if v_sale.customer_id is not null and (coalesce(v_sale.points_redeemed, 0) <> 0 or coalesce(v_sale.points_earned, 0) <> 0) then
    v_point_delta := coalesce(v_sale.points_redeemed, 0) - coalesce(v_sale.points_earned, 0);
    if v_point_delta <> 0 then
      insert into public.customer_point_movements (owner_id, customer_id, sale_id, type, points, note)
      values (v_user_id, v_sale.customer_id, p_sale_id, 'void_sale', v_point_delta, 'Batal ' || v_sale.number);

      update public.customers
      set points_balance = greatest(0, points_balance + v_point_delta)
      where id = v_sale.customer_id and owner_id = v_user_id;
    end if;
  end if;

  update public.sales
  set
    status = 'void',
    void_reason = v_reason,
    voided_at = now()
  where id = p_sale_id and owner_id = v_user_id;

  select j.id into v_journal_id
  from public.journals j
  where j.owner_id = v_user_id
    and j.source_type = 'sale'
    and j.source_id = p_sale_id::text
    and not exists (
      select 1 from public.journals r where r.reverses_journal_id = j.id
    )
  limit 1;

  if v_journal_id is not null then
    perform public.reverse_journal(
      v_journal_id,
      coalesce(nullif(v_reason, ''), 'Pembatalan penjualan ' || v_sale.number)
    );
  end if;

  return jsonb_build_object(
    'sale_id', p_sale_id,
    'number', v_sale.number,
    'status', 'void'
  );
end;
$$;

-- 8. Tambahkan akses menu /pelanggan ke role Admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/pelanggan')
where role_type = 'admin'
  and not ('/pelanggan' = any(allowed_menus));

