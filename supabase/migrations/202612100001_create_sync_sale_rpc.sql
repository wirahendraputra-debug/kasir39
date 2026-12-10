-- Migration Step 14: RPC sync_sale untuk sinkronisasi transaksi offline (pending_sales)
-- Tidak mengubah RPC create_sale yang dipakai saat online.

alter table public.sales
  add column if not exists local_number text,
  add column if not exists occurred_at timestamptz,
  add column if not exists needs_check boolean not null default false,
  add column if not exists check_reason text not null default '';

alter table public.sale_items
  alter column product_id drop not null,
  add column if not exists raw_product_id uuid;

create or replace function public.sync_sale(
  p_client_request_id uuid,
  p_local_number text,
  p_occurred_at timestamptz,
  p_items jsonb,
  p_total numeric(14, 2),
  p_paid numeric(14, 2),
  p_change numeric(14, 2)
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
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_client_request_id is null then
    raise exception 'Client request ID wajib diisi.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_client_request_id::text));

  -- Idempotent: jika client_request_id sudah ada, kembalikan hasil yang sama
  select * into v_existing
  from public.sales
  where request_id = p_client_request_id;

  if found then
    return jsonb_build_object(
      'sale_id', v_existing.id,
      'number', v_existing.number,
      'local_number', v_existing.local_number,
      'total', v_existing.total,
      'paid', v_existing.paid,
      'change', v_existing.change,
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

  v_occurred_at := coalesce(p_occurred_at, now());
  v_tx_date := (v_occurred_at at time zone 'Asia/Makassar')::date;
  v_clean_local_number := nullif(trim(coalesce(p_local_number, '')), '');

  -- Gunakan nomor struk lokal jika belum dipakai; jika bentrok, buat nomor baru agar tidak gagal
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
    needs_check,
    check_reason
  )
  values (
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
      where id = v_product_id
      for update;
    else
      -- Pastikan FOUND bernilai false jika product_id null
      perform 1 where false;
    end if;

    if v_product_id is null or not found then
      -- Produk tidak ditemukan: simpan item apa adanya tanpa membuang transaksi
      insert into public.sale_items (sale_id, product_id, raw_product_id, qty, price, buy_price, created_at)
      values (v_sale_id, null, v_product_id, v_qty, v_price, v_buy_price, v_occurred_at);

      v_needs_check := true;
      v_reasons := array_append(
        v_reasons,
        format('Produk ID %s tidak ditemukan di server', coalesce(v_item ->> 'product_id', '-'))
      );
    else
      insert into public.sale_items (sale_id, product_id, raw_product_id, qty, price, buy_price, created_at)
      values (v_sale_id, v_product_id, v_product_id, v_qty, v_price, v_buy_price, v_occurred_at);

      v_new_stock := v_product.stock - v_qty;

      update public.products
      set stock = v_new_stock
      where id = v_product_id;

      insert into public.stock_movements (product_id, type, qty, ref_id, note, created_by, created_at)
      values (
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
    'duplicate', false,
    'status', case when v_needs_check then 'perlu_dicek' else 'ok' end,
    'needs_check', v_needs_check,
    'reason', nullif(v_reason_text, '')
  );
end;
$$;

revoke all on function public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric) from public;
grant execute on function public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric) to authenticated;
