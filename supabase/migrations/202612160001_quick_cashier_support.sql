-- Dukungan Kasir Cepat: kolom produk (jasa, favorit, foto opsional),
-- detail item penjualan (item manual, diskon, catatan), jurnal Potongan Penjualan,
-- dan pembaruan create_sale / sync_sale / void_sale agar item jasa & manual tidak mengurangi stok.

-- 1. Kolom tambahan pada products
alter table public.products
  add column if not exists is_service boolean not null default false,
  add column if not exists is_favorite boolean not null default false,
  add column if not exists image_url text;

-- 2. Kolom tambahan pada sale_items
alter table public.sale_items
  alter column product_id drop not null;

alter table public.sale_items
  add column if not exists item_name text,
  add column if not exists discount_amount numeric(14, 2) not null default 0 check (discount_amount >= 0),
  add column if not exists note text not null default '',
  add column if not exists is_manual boolean not null default false,
  add column if not exists is_service boolean not null default false;

-- 3. Perbarui _post_sale_journal agar mencatat Potongan Penjualan (sales_discount)
create or replace function public._post_sale_journal(
  p_sale_id uuid,
  p_allow_late boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_sale public.sales%rowtype;
  v_start_date date;
  v_tx_date date;
  v_cash_acc_id uuid;
  v_sales_acc_id uuid;
  v_discount_acc_id uuid;
  v_cogs_acc_id uuid;
  v_inv_acc_id uuid;
  v_total_cogs numeric(16, 2) := 0;
  v_total_discount numeric(16, 2) := 0;
  v_gross_sales numeric(16, 2) := 0;
  v_lines jsonb := '[]'::jsonb;
begin
  select * into v_sale
  from public.sales
  where id = p_sale_id;

  if not found then
    raise exception 'Data penjualan tidak ditemukan.';
  end if;

  if v_sale.status = 'void' then
    return null;
  end if;

  v_start_date := public._get_accounting_start_date(v_sale.owner_id);
  v_tx_date := coalesce(v_sale.transaction_date, (v_sale.created_at at time zone 'Asia/Makassar')::date);

  if v_start_date is null or v_tx_date < v_start_date then
    return null;
  end if;

  select pm.account_id into v_cash_acc_id
  from public.payment_methods pm
  where pm.owner_id = v_sale.owner_id
    and pm.code = coalesce(nullif(trim(v_sale.payment_method_code), ''), 'tunai')
  limit 1;

  if v_cash_acc_id is null then
    select pm.account_id into v_cash_acc_id
    from public.payment_methods pm
    where pm.owner_id = v_sale.owner_id and pm.code = 'tunai'
    limit 1;
  end if;

  if v_cash_acc_id is null then
    raise exception 'Akun kas/bank untuk metode pembayaran "%" belum diatur.', coalesce(v_sale.payment_method_code, 'tunai');
  end if;

  v_sales_acc_id := public.get_mapped_account('sales');
  v_cogs_acc_id := public.get_mapped_account('cogs');
  v_inv_acc_id := public.get_mapped_account('inventory');

  select
    coalesce(sum(cost_amount), 0)::numeric(16, 2),
    coalesce(sum(discount_amount), 0)::numeric(16, 2)
  into v_total_cogs, v_total_discount
  from public.sale_items
  where sale_id = p_sale_id;

  v_gross_sales := round(coalesce(v_sale.total, 0) + v_total_discount, 2);

  if v_gross_sales > 0 then
    if coalesce(v_sale.total, 0) > 0 then
      v_lines := v_lines || jsonb_build_array(
        jsonb_build_object(
          'account_id', v_cash_acc_id,
          'debit', round(v_sale.total, 2),
          'credit', 0,
          'memo', 'Penerimaan penjualan ' || v_sale.number
        )
      );
    end if;

    if v_total_discount > 0 then
      v_discount_acc_id := public.get_mapped_account('sales_discount');
      v_lines := v_lines || jsonb_build_array(
        jsonb_build_object(
          'account_id', v_discount_acc_id,
          'debit', v_total_discount,
          'credit', 0,
          'memo', 'Potongan penjualan ' || v_sale.number
        )
      );
    end if;

    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object(
        'account_id', v_sales_acc_id,
        'debit', 0,
        'credit', v_gross_sales,
        'memo', 'Penjualan ' || v_sale.number
      )
    );
  end if;

  if v_total_cogs > 0 then
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object(
        'account_id', v_cogs_acc_id,
        'debit', v_total_cogs,
        'credit', 0,
        'memo', 'HPP penjualan ' || v_sale.number
      ),
      jsonb_build_object(
        'account_id', v_inv_acc_id,
        'debit', 0,
        'credit', v_total_cogs,
        'memo', 'Pengurangan persediaan ' || v_sale.number
      )
    );
  end if;

  if jsonb_array_length(v_lines) < 2 then
    return null;
  end if;

  return public.post_journal(
    v_tx_date,
    'Penjualan ' || v_sale.number,
    'sale',
    v_sale.id::text,
    v_lines,
    p_allow_late,
    null
  );
end;
$$;

revoke all on function public._post_sale_journal(uuid, boolean) from public, anon, authenticated;

-- 4. Perbarui create_sale agar mendukung item manual, jasa (non-stok), diskon item, dan catatan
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
  v_is_manual boolean;
  v_is_service boolean;
  v_item_name text;
  v_note text;
  v_discount numeric(14, 2);
  v_manual_price numeric(12, 2);
  v_product public.products%rowtype;
  v_pu public.product_units%rowtype;
  v_base_qty numeric(12, 2);
  v_base_price numeric(12, 2);
  v_line_gross numeric(14, 2);
  v_line_total numeric(14, 2);
  v_resolved_items jsonb := '[]'::jsonb;
  v_pm_code text;
  v_pm_ref text;
  v_needs_check boolean := false;
  v_check_reason text := '';
  v_mov jsonb;
  v_cost_amount numeric(16, 2);
  v_unit_cost numeric(16, 4);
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
    v_is_manual := coalesce((v_item ->> 'is_manual')::boolean, false);
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_discount := greatest(0, coalesce((v_item ->> 'discount_amount')::numeric(14, 2), 0));
    v_note := coalesce(trim(v_item ->> 'note'), '');

    if v_qty is null or v_qty <= 0 then
      raise exception 'Jumlah item harus lebih dari 0.';
    end if;

    if v_is_manual then
      v_item_name := trim(coalesce(v_item ->> 'item_name', ''));
      v_manual_price := coalesce((v_item ->> 'price')::numeric(12, 2), 0);

      if v_item_name = '' then
        raise exception 'Nama item manual wajib diisi.';
      end if;
      if v_manual_price < 0 then
        raise exception 'Harga item manual tidak boleh negatif.';
      end if;

      v_product_id := null;
      v_is_service := true;
      v_base_qty := v_qty;
      v_base_price := v_manual_price;
      v_line_gross := round(v_qty * v_manual_price, 2);
      if v_discount > v_line_gross then
        v_discount := v_line_gross;
      end if;
      v_line_total := v_line_gross - v_discount;

      v_total := v_total + v_line_total;
      v_resolved_items := v_resolved_items || jsonb_build_object(
        'product_id', null,
        'item_name', v_item_name,
        'qty', v_base_qty,
        'price', v_base_price,
        'buy_price', 0,
        'discount_amount', v_discount,
        'note', v_note,
        'is_manual', true,
        'is_service', true
      );
    else
      v_product_id := nullif(trim(coalesce(v_item ->> 'product_id', '')), '')::uuid;
      v_unit_id := nullif(trim(coalesce(v_item ->> 'unit_id', '')), '')::uuid;

      if v_product_id is null then
        raise exception 'Item keranjang tidak valid.';
      end if;

      select * into v_product
      from public.products
      where id = v_product_id and owner_id = v_user_id
      for update;

      if not found then
        raise exception 'Produk tidak ditemukan.';
      end if;

      v_is_service := coalesce(v_product.is_service, false);

      if v_unit_id is not null then
        select * into v_pu
        from public.product_units
        where id = v_unit_id and product_id = v_product_id;

        if found then
          v_base_qty := round(v_qty * v_pu.conversion, 2);
          v_base_price := round(v_pu.sell_price / v_pu.conversion, 2);
          v_line_gross := round(v_qty * v_pu.sell_price, 2);
        else
          v_base_qty := v_qty;
          v_base_price := v_product.sell_price;
          v_line_gross := round(v_qty * v_product.sell_price, 2);
        end if;
      else
        v_base_qty := v_qty;
        v_base_price := v_product.sell_price;
        v_line_gross := round(v_qty * v_product.sell_price, 2);
      end if;

      if v_discount > v_line_gross then
        v_discount := v_line_gross;
      end if;
      v_line_total := v_line_gross - v_discount;

      v_total := v_total + v_line_total;
      v_resolved_items := v_resolved_items || jsonb_build_object(
        'product_id', v_product_id,
        'item_name', v_product.name,
        'qty', v_base_qty,
        'price', v_base_price,
        'buy_price', v_product.buy_price,
        'discount_amount', v_discount,
        'note', v_note,
        'is_manual', false,
        'is_service', v_is_service
      );
    end if;
  end loop;

  if p_paid < v_total then
    raise exception 'Jumlah bayar kurang dari total belanja.';
  end if;

  v_change := p_paid - v_total;
  v_number := 'TRX-' || to_char(v_tx_date, 'YYYYMMDD') || '-' ||
    lpad(nextval('public.sales_number_seq')::text, 4, '0');

  insert into public.sales (
    owner_id, number, total, paid, change, status, request_id, created_by,
    session_id, transaction_date, payment_method_code, payment_reference, needs_check, check_reason
  )
  values (
    v_user_id, v_number, v_total, p_paid, v_change, 'completed', p_request_id, v_user_id,
    p_session_id, v_tx_date, v_pm_code, v_pm_ref, v_needs_check, v_check_reason
  )
  returning id into v_sale_id;

  for v_item in select * from jsonb_array_elements(v_resolved_items)
  loop
    v_product_id := nullif(v_item ->> 'product_id', '')::uuid;
    v_base_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_base_price := (v_item ->> 'price')::numeric(12, 2);
    v_is_manual := coalesce((v_item ->> 'is_manual')::boolean, false);
    v_is_service := coalesce((v_item ->> 'is_service')::boolean, false);
    v_discount := coalesce((v_item ->> 'discount_amount')::numeric(14, 2), 0);
    v_note := coalesce(v_item ->> 'note', '');
    v_item_name := nullif(v_item ->> 'item_name', '');

    if v_is_manual or v_is_service or v_product_id is null then
      v_unit_cost := 0;
      v_cost_amount := 0;
    else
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
    end if;

    insert into public.sale_items (
      owner_id, sale_id, product_id, item_name, qty, price, buy_price,
      cost_amount, unit_cost, discount_amount, note, is_manual, is_service
    )
    values (
      v_user_id, v_sale_id, v_product_id, v_item_name, v_base_qty, v_base_price,
      (v_item ->> 'buy_price')::numeric(12, 2), v_cost_amount, v_unit_cost,
      v_discount, v_note, v_is_manual, v_is_service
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
    'total', v_total,
    'paid', p_paid,
    'change', v_change,
    'payment_method_code', v_pm_code,
    'payment_reference', v_pm_ref,
    'duplicate', false
  );
end;
$$;

-- 5. Perbarui sync_sale untuk offline sync item manual, jasa, diskon, dan catatan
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
  v_discount numeric(14, 2);
  v_note text;
  v_item_name text;
  v_is_manual boolean;
  v_is_service boolean;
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
    owner_id, number, local_number, total, paid, change, status, request_id,
    created_by, created_at, transaction_date, payment_method_code, payment_reference,
    needs_check, check_reason
  )
  values (
    v_user_id, v_number, v_clean_local_number, p_total, p_paid, p_change, 'completed', p_client_request_id,
    v_user_id, v_occurred_at, v_tx_date, v_pm_code, v_pm_ref,
    false, ''
  )
  returning id into v_sale_id;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_is_manual := coalesce((v_item ->> 'is_manual')::boolean, false);
    v_is_service := coalesce((v_item ->> 'is_service')::boolean, false);
    v_product_id := nullif(trim(coalesce(v_item ->> 'product_id', '')), '')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_price := (v_item ->> 'price')::numeric(12, 2);
    v_buy_price := coalesce((v_item ->> 'buy_price')::numeric(12, 2), 0);
    v_discount := greatest(0, coalesce((v_item ->> 'discount_amount')::numeric(14, 2), 0));
    v_note := coalesce(trim(v_item ->> 'note'), '');
    v_item_name := nullif(trim(coalesce(v_item ->> 'item_name', v_item ->> 'product_name', '')), '');

    if v_qty is null or v_qty <= 0 or v_price is null or v_price < 0 then
      raise exception 'Item sinkronisasi tidak valid.';
    end if;

    if v_is_manual or v_product_id is null then
      insert into public.sale_items (
        owner_id, sale_id, product_id, raw_product_id, item_name, qty, price, buy_price,
        cost_amount, unit_cost, discount_amount, note, is_manual, is_service, created_at
      )
      values (
        v_user_id, v_sale_id, null, null, coalesce(v_item_name, 'Item Manual'), v_qty, v_price, 0,
        0, 0, v_discount, v_note, true, true, v_occurred_at
      );
    else
      select * into v_product
      from public.products
      where id = v_product_id and owner_id = v_user_id
      for update;

      if not found then
        v_needs_check := true;
        v_reasons := array_append(v_reasons, format('Produk %s sudah tidak ada', coalesce(v_product_id::text, '-')));

        insert into public.sale_items (
          owner_id, sale_id, product_id, raw_product_id, item_name, qty, price, buy_price,
          cost_amount, unit_cost, discount_amount, note, is_manual, is_service, created_at
        )
        values (
          v_user_id, v_sale_id, null, v_product_id, v_item_name, v_qty, v_price, v_buy_price,
          0, 0, v_discount, v_note, false, v_is_service, v_occurred_at
        );
      elsif coalesce(v_product.is_service, v_is_service) then
        insert into public.sale_items (
          owner_id, sale_id, product_id, raw_product_id, item_name, qty, price, buy_price,
          cost_amount, unit_cost, discount_amount, note, is_manual, is_service, created_at
        )
        values (
          v_user_id, v_sale_id, v_product_id, v_product_id, coalesce(v_item_name, v_product.name), v_qty, v_price, 0,
          0, 0, v_discount, v_note, false, true, v_occurred_at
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
          owner_id, sale_id, product_id, raw_product_id, item_name, qty, price, buy_price,
          cost_amount, unit_cost, discount_amount, note, is_manual, is_service, created_at
        )
        values (
          v_user_id, v_sale_id, v_product_id, v_product_id, coalesce(v_item_name, v_product.name), v_qty, v_price,
          v_product.buy_price, v_cost_amount, v_unit_cost, v_discount, v_note, false, false, v_occurred_at
        );

        if v_new_stock < 0 then
          v_needs_check := true;
          v_reasons := array_append(
            v_reasons,
            format('Stok "%s" menjadi minus (%s)', v_product.name, v_new_stock)
          );
        end if;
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

-- 6. Perbarui void_sale agar item jasa/manual tidak menambah stok saat dibatalkan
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
    select product_id, qty, cost_amount, unit_cost, is_service, is_manual
    from public.sale_items
    where sale_id = p_sale_id and owner_id = v_user_id
  loop
    if v_item.product_id is not null and not coalesce(v_item.is_service, false) and not coalesce(v_item.is_manual, false) then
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

