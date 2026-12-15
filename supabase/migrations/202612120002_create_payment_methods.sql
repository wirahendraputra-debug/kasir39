-- Step 18B: Metode Pembayaran (payment_methods, sales.payment_method_code, create_sale & sync_sale)

create table if not exists public.payment_methods (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  code text not null check (length(trim(code)) > 0),
  name text not null check (length(trim(name)) > 0),
  kind text not null check (kind in ('tunai', 'bank', 'digital')),
  is_active boolean not null default true,
  sort_order integer not null default 0,
  account_id uuid references public.accounts(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint payment_methods_owner_code_unique unique (owner_id, code)
);

create index if not exists payment_methods_owner_sort_idx
  on public.payment_methods (owner_id, sort_order asc, name asc);

alter table public.payment_methods enable row level security;

revoke all on table public.payment_methods from anon;
grant select, insert, update on table public.payment_methods to authenticated;

drop policy if exists "payment_methods_select_authenticated" on public.payment_methods;
drop policy if exists "payment_methods_insert_authenticated" on public.payment_methods;
drop policy if exists "payment_methods_update_authenticated" on public.payment_methods;

create policy "payment_methods_select_authenticated"
  on public.payment_methods
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "payment_methods_insert_authenticated"
  on public.payment_methods
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "payment_methods_update_authenticated"
  on public.payment_methods
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

-- Seed idempotent metode pembayaran standar
create or replace function public.seed_default_payment_methods_for_owner(p_owner_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if p_owner_id is null then
    return;
  end if;

  insert into public.payment_methods (owner_id, code, name, kind, is_active, sort_order)
  values
    (p_owner_id, 'tunai', 'Tunai', 'tunai', true, 1),
    (p_owner_id, 'qris', 'QRIS', 'digital', true, 2),
    (p_owner_id, 'transfer', 'Transfer Bank', 'bank', true, 3)
  on conflict (owner_id, code) do nothing;
end;
$$;

create or replace function public.ensure_default_payment_methods()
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

  perform public.seed_default_payment_methods_for_owner(v_user_id);
end;
$$;

revoke all on function public.seed_default_payment_methods_for_owner(uuid) from public;
revoke all on function public.ensure_default_payment_methods() from public;
grant execute on function public.ensure_default_payment_methods() to authenticated;

do $$
declare
  v_user record;
begin
  for v_user in select id from auth.users
  loop
    perform public.seed_default_payment_methods_for_owner(v_user.id);
  end loop;
end $$;

-- Tambah kolom payment_method_code & payment_reference pada sales
alter table public.sales
  add column if not exists payment_method_code text not null default 'tunai',
  add column if not exists payment_reference text not null default '';

create index if not exists sales_payment_method_idx
  on public.sales (owner_id, payment_method_code);

-- Perbarui create_sale agar menerima p_payment_method_code & p_payment_reference
drop function if exists public.create_sale(uuid, numeric, jsonb, uuid);

create or replace function public.create_sale(
  p_request_id uuid,
  p_paid numeric(14, 2),
  p_items jsonb,
  p_session_id uuid default null,
  p_payment_method_code text default 'tunai',
  p_payment_reference text default ''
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
  v_pm_code text;
  v_pm_ref text;
  v_needs_check boolean := false;
  v_check_reason text := '';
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

  insert into public.sales (
    owner_id,
    number,
    total,
    paid,
    change,
    status,
    request_id,
    created_by,
    session_id,
    transaction_date,
    payment_method_code,
    payment_reference,
    needs_check,
    check_reason
  )
  values (
    v_user_id,
    v_number,
    v_total,
    p_paid,
    v_change,
    'completed',
    p_request_id,
    v_user_id,
    p_session_id,
    v_tx_date,
    v_pm_code,
    v_pm_ref,
    v_needs_check,
    v_check_reason
  )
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
    'payment_method_code', v_pm_code,
    'payment_reference', v_pm_ref,
    'duplicate', false
  );
end;
$$;

revoke all on function public.create_sale(uuid, numeric, jsonb, uuid, text, text) from public;
grant execute on function public.create_sale(uuid, numeric, jsonb, uuid, text, text) to authenticated;

-- Perbarui sync_sale agar menerima p_payment_method_code & p_payment_reference
drop function if exists public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric);

create or replace function public.sync_sale(
  p_client_request_id uuid,
  p_local_number text,
  p_occurred_at timestamptz,
  p_items jsonb,
  p_total numeric(14, 2),
  p_paid numeric(14, 2),
  p_change numeric(14, 2),
  p_payment_method_code text default 'tunai',
  p_payment_reference text default ''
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
    owner_id,
    number,
    local_number,
    total,
    paid,
    change,
    status,
    request_id,
    created_by,
    created_at,
    occurred_at,
    transaction_date,
    payment_method_code,
    payment_reference,
    needs_check,
    check_reason
  )
  values (
    v_user_id,
    v_number,
    v_clean_local_number,
    p_total,
    p_paid,
    p_change,
    'completed',
    p_client_request_id,
    v_user_id,
    v_occurred_at,
    v_occurred_at,
    v_tx_date,
    v_pm_code,
    v_pm_ref,
    false,
    ''
  )
  returning id into v_sale_id;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := null;
    begin
      v_product_id := nullif(v_item ->> 'product_id', '')::uuid;
    exception when invalid_text_representation then
      v_product_id := null;
    end;

    v_qty := coalesce((v_item ->> 'qty')::numeric(12, 2), 0);
    v_price := greatest(coalesce((v_item ->> 'price')::numeric(12, 2), 0), 0);
    v_buy_price := greatest(coalesce((v_item ->> 'buy_price')::numeric(12, 2), 0), 0);

    if v_qty <= 0 then
      raise exception 'Jumlah barang harus lebih dari 0.';
    end if;

    if v_product_id is not null then
      select * into v_product
      from public.products
      where id = v_product_id and owner_id = v_user_id
      for update;
    else
      perform 1 where false;
    end if;

    if v_product_id is null or not found then
      insert into public.sale_items (owner_id, sale_id, product_id, raw_product_id, qty, price, buy_price, created_at)
      values (v_user_id, v_sale_id, null, v_product_id, v_qty, v_price, v_buy_price, v_occurred_at);

      v_needs_check := true;
      v_reasons := array_append(
        v_reasons,
        format('Produk ID %s tidak ditemukan di server', coalesce(v_item ->> 'product_id', '-'))
      );
    else
      insert into public.sale_items (owner_id, sale_id, product_id, raw_product_id, qty, price, buy_price, created_at)
      values (v_user_id, v_sale_id, v_product_id, v_product_id, v_qty, v_price, v_buy_price, v_occurred_at);

      v_new_stock := v_product.stock - v_qty;

      update public.products
      set stock = v_new_stock
      where id = v_product_id and owner_id = v_user_id;

      insert into public.stock_movements (owner_id, product_id, type, qty, ref_id, note, created_by, created_at)
      values (
        v_user_id,
        v_product_id,
        'sale',
        -v_qty,
        v_sale_id,
        'Penjualan Offline ' || v_number,
        v_user_id,
        v_occurred_at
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

revoke all on function public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric, text, text) from public;
grant execute on function public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric, text, text) to authenticated;

