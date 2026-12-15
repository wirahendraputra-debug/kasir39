-- Step 21B: Nilai persediaan dengan metode rata-rata bergerak (moving average)

-- 1. Tambah kolom pada products, stock_movements, dan sale_items
alter table public.products
  add column if not exists inventory_value numeric(18, 2) not null default 0,
  add column if not exists avg_cost numeric(16, 4) not null default 0;

alter table public.stock_movements
  add column if not exists unit_cost numeric(16, 4) not null default 0,
  add column if not exists total_cost numeric(16, 2) not null default 0;

-- Perluas check constraint type pada stock_movements
do $$
declare
  v_con record;
begin
  for v_con in
    select conname
    from pg_constraint
    where conrelid = 'public.stock_movements'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%type%'
  loop
    execute format('alter table public.stock_movements drop constraint if exists %I', v_con.conname);
  end loop;
end $$;

alter table public.stock_movements
  add constraint stock_movements_type_check
  check (type in ('purchase', 'sale', 'adjustment', 'init', 'void_sale'));

alter table public.sale_items
  add column if not exists cost_amount numeric(16, 2) not null default 0,
  add column if not exists unit_cost numeric(16, 4) not null default 0;

-- 2. Fungsi inti apply_stock_movement (satu pintu perubahan stok & nilai persediaan)
create or replace function public.apply_stock_movement(
  p_owner_id uuid,
  p_product_id uuid,
  p_type text,
  p_qty numeric(12, 2),
  p_ref_id uuid default null,
  p_note text default '',
  p_unit_cost numeric(16, 4) default null,
  p_total_cost numeric(16, 2) default null,
  p_created_at timestamptz default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prod public.products%rowtype;
  v_abs_qty numeric(12, 2);
  v_cost numeric(16, 2);
  v_total_cost numeric(16, 2);
  v_unit_cost numeric(16, 4);
  v_new_stock numeric(12, 2);
  v_new_value numeric(18, 2);
  v_new_avg numeric(16, 4);
begin
  if p_owner_id is null or p_product_id is null then
    raise exception 'Owner dan produk wajib diisi untuk pergerakan stok.';
  end if;

  if p_qty is null or p_qty = 0 then
    raise exception 'Jumlah pergerakan stok tidak boleh 0.';
  end if;

  select * into v_prod
  from public.products
  where id = p_product_id and owner_id = p_owner_id
  for update;

  if not found then
    raise exception 'Produk tidak ditemukan.';
  end if;

  if p_qty > 0 then
    -- Barang MASUK
    if p_total_cost is not null then
      v_total_cost := round(p_total_cost, 2);
    else
      v_total_cost := round(p_qty * coalesce(p_unit_cost, nullif(v_prod.avg_cost, 0), v_prod.buy_price, 0), 2);
    end if;

    v_unit_cost := coalesce(p_unit_cost, round(v_total_cost / p_qty, 4));
    v_new_stock := v_prod.stock + p_qty;
    v_new_value := v_prod.inventory_value + v_total_cost;

    if v_new_stock > 0 then
      v_new_avg := round(v_new_value / v_new_stock, 4);
    else
      v_new_avg := v_prod.avg_cost;
    end if;
  else
    -- Barang KELUAR
    v_abs_qty := abs(p_qty);
    if v_prod.stock > 0 then
      if v_abs_qty >= v_prod.stock then
        v_cost := v_prod.inventory_value;
      else
        v_cost := round(v_prod.inventory_value * v_abs_qty / v_prod.stock, 2);
      end if;
    else
      v_cost := round(v_abs_qty * coalesce(nullif(v_prod.avg_cost, 0), v_prod.buy_price, 0), 2);
    end if;

    v_total_cost := -v_cost;
    v_unit_cost := round(v_cost / v_abs_qty, 4);
    v_new_stock := v_prod.stock + p_qty;
    v_new_value := v_prod.inventory_value - v_cost;

    if v_new_stock > 0 then
      v_new_avg := round(v_new_value / v_new_stock, 4);
    else
      v_new_avg := v_prod.avg_cost;
    end if;
  end if;

  update public.products
  set
    stock = v_new_stock,
    inventory_value = v_new_value,
    avg_cost = v_new_avg
  where id = p_product_id and owner_id = p_owner_id;

  insert into public.stock_movements (
    owner_id,
    product_id,
    type,
    qty,
    ref_id,
    note,
    unit_cost,
    total_cost,
    created_by,
    created_at
  )
  values (
    p_owner_id,
    p_product_id,
    p_type,
    p_qty,
    p_ref_id,
    coalesce(p_note, ''),
    v_unit_cost,
    v_total_cost,
    p_owner_id,
    coalesce(p_created_at, now())
  );

  return jsonb_build_object(
    'stock', v_new_stock,
    'inventory_value', v_new_value,
    'avg_cost', v_new_avg,
    'unit_cost', v_unit_cost,
    'total_cost', v_total_cost
  );
end;
$$;

revoke all on function public.apply_stock_movement(uuid, uuid, text, numeric, uuid, text, numeric, numeric, timestamptz) from public, anon, authenticated;

-- 3. Perbarui create_purchase: alokasi total modal nota (sisa pembulatan di baris terakhir) & pakai apply_stock_movement
drop function if exists public.create_purchase(uuid, uuid, date, text, jsonb, text, date, text, numeric, text, numeric, text);

create or replace function public.create_purchase(
  p_request_id uuid,
  p_supplier_id uuid,
  p_date date,
  p_note text,
  p_items jsonb,
  p_supplier_invoice_no text default '',
  p_due_date date default null,
  p_discount_type text default null,
  p_discount_value numeric default 0,
  p_ppn_mode text default 'tanpa',
  p_ppn_rate numeric default null,
  p_supplier_tax_invoice_no text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing public.purchases%rowtype;
  v_purchase_id uuid;
  v_purchase_date date;
  v_due_date date;
  v_term_days integer := 0;

  v_ppn_default_rate numeric(5, 2) := 11;
  v_ppn_as_cost boolean := true;
  v_ppn_mode text;
  v_ppn_rate numeric(5, 2);

  v_nota_disc_type text;
  v_nota_disc_val numeric(14, 2);
  v_nota_disc_amt numeric := 0;

  v_subtotal numeric := 0;
  v_after_discount numeric := 0;
  v_dpp numeric(14, 2) := 0;
  v_ppn_amount numeric(14, 2) := 0;
  v_total numeric(14, 2) := 0;
  v_cost_basis numeric(16, 2) := 0;

  v_item jsonb;
  v_item_count integer;
  v_idx integer := 0;
  v_allocated_so_far numeric(16, 2) := 0;
  v_item_total_cost numeric(16, 2);
  v_product_id uuid;
  v_qty numeric(12, 2);
  v_buy_price numeric(12, 2);
  v_item_disc_type text;
  v_item_disc_val numeric(14, 2);
  v_item_gross numeric;
  v_item_disc_amt numeric;
  v_line_total numeric;
  v_effective_unit_cost numeric(14, 4);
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
  from public.purchases
  where request_id = p_request_id and owner_id = v_user_id;

  if found then
    return jsonb_build_object(
      'purchase_id', v_existing.id,
      'duplicate', true,
      'subtotal', v_existing.subtotal,
      'discount_amount', v_existing.discount_amount,
      'dpp', v_existing.dpp,
      'ppn_amount', v_existing.ppn_amount,
      'total', v_existing.total
    );
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Daftar barang masuk tidak boleh kosong.';
  end if;

  v_item_count := jsonb_array_length(p_items);

  select ppn_default_rate, ppn_as_cost
  into v_ppn_default_rate, v_ppn_as_cost
  from public.app_settings
  where owner_id = v_user_id;

  if not found then
    v_ppn_default_rate := 11;
    v_ppn_as_cost := true;
  end if;

  v_ppn_mode := coalesce(nullif(trim(p_ppn_mode), ''), 'tanpa');
  if v_ppn_mode not in ('tanpa', 'exclude', 'include') then
    raise exception 'Mode PPN harus tanpa, exclude, atau include.';
  end if;

  v_ppn_rate := coalesce(p_ppn_rate, v_ppn_default_rate);
  if v_ppn_rate < 0 or v_ppn_rate > 100 then
    raise exception 'Tarif PPN harus antara 0 sampai 100.';
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_buy_price := (v_item ->> 'buy_price')::numeric(12, 2);
    v_item_disc_type := nullif(trim(coalesce(v_item ->> 'discount_type', '')), '');
    v_item_disc_val := coalesce((v_item ->> 'discount_value')::numeric(14, 2), 0);

    if v_product_id is null then
      raise exception 'Produk tidak valid.';
    end if;
    if v_qty is null or v_qty <= 0 then
      raise exception 'Jumlah barang harus lebih dari 0.';
    end if;
    if v_buy_price is null or v_buy_price < 0 then
      raise exception 'Harga beli tidak boleh negatif.';
    end if;

    v_item_gross := v_qty * v_buy_price;

    if v_item_disc_type is null then
      v_item_disc_val := 0;
      v_item_disc_amt := 0;
    elsif v_item_disc_type = 'persen' then
      if v_item_disc_val < 0 or v_item_disc_val > 100 then
        raise exception 'Diskon persen item harus antara 0 sampai 100.';
      end if;
      v_item_disc_amt := v_item_gross * v_item_disc_val / 100.0;
    elsif v_item_disc_type = 'nominal' then
      if v_item_disc_val < 0 then
        raise exception 'Diskon nominal item tidak boleh negatif.';
      end if;
      if v_item_disc_val > v_item_gross then
        raise exception 'Diskon item tidak boleh melebihi nilai baris (%).', round(v_item_gross, 0);
      end if;
      v_item_disc_amt := v_item_disc_val;
    else
      raise exception 'Tipe diskon item harus persen atau nominal.';
    end if;

    v_line_total := v_item_gross - v_item_disc_amt;
    v_subtotal := v_subtotal + v_line_total;
  end loop;

  v_nota_disc_type := nullif(trim(coalesce(p_discount_type, '')), '');
  v_nota_disc_val := coalesce(p_discount_value, 0);

  if v_nota_disc_type is null then
    v_nota_disc_val := 0;
    v_nota_disc_amt := 0;
  elsif v_nota_disc_type = 'persen' then
    if v_nota_disc_val < 0 or v_nota_disc_val > 100 then
      raise exception 'Diskon persen nota harus antara 0 sampai 100.';
    end if;
    v_nota_disc_amt := v_subtotal * v_nota_disc_val / 100.0;
  elsif v_nota_disc_type = 'nominal' then
    if v_nota_disc_val < 0 then
      raise exception 'Diskon nominal nota tidak boleh negatif.';
    end if;
    if v_nota_disc_val > v_subtotal then
      raise exception 'Diskon nota tidak boleh melebihi subtotal (%).', round(v_subtotal, 0);
    end if;
    v_nota_disc_amt := v_nota_disc_val;
  else
    raise exception 'Tipe diskon nota harus persen atau nominal.';
  end if;

  v_after_discount := v_subtotal - v_nota_disc_amt;

  if v_ppn_mode = 'tanpa' then
    v_dpp := round(v_after_discount, 0);
    v_ppn_amount := 0;
    v_total := v_dpp;
  elsif v_ppn_mode = 'exclude' then
    v_dpp := round(v_after_discount, 0);
    v_ppn_amount := round(v_dpp * v_ppn_rate / 100.0, 0);
    v_total := v_dpp + v_ppn_amount;
  else
    v_total := round(v_after_discount, 0);
    v_dpp := round(v_total / (1.0 + v_ppn_rate / 100.0), 0);
    v_ppn_amount := v_total - v_dpp;
  end if;

  v_cost_basis := case when v_ppn_as_cost then (v_dpp + v_ppn_amount) else v_dpp end;

  v_purchase_date := coalesce(p_date, current_date);
  if p_due_date is not null then
    v_due_date := p_due_date;
  elsif p_supplier_id is not null then
    select coalesce(payment_term_days, 0) into v_term_days
    from public.suppliers
    where id = p_supplier_id and owner_id = v_user_id;

    v_due_date := v_purchase_date + coalesce(v_term_days, 0);
  else
    v_due_date := v_purchase_date;
  end if;

  insert into public.purchases (
    owner_id, supplier_id, date, due_date, supplier_invoice_no, supplier_tax_invoice_no,
    subtotal, discount_type, discount_value, discount_amount,
    ppn_mode, ppn_rate, dpp, ppn_amount, total, note, request_id, created_by
  )
  values (
    v_user_id, p_supplier_id, v_purchase_date, v_due_date,
    coalesce(trim(p_supplier_invoice_no), ''), coalesce(trim(p_supplier_tax_invoice_no), ''),
    round(v_subtotal, 2), v_nota_disc_type, v_nota_disc_val, round(v_nota_disc_amt, 2),
    v_ppn_mode, v_ppn_rate, v_dpp, v_ppn_amount, v_total, coalesce(p_note, ''), p_request_id, v_user_id
  )
  returning id into v_purchase_id;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_idx := v_idx + 1;
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_buy_price := (v_item ->> 'buy_price')::numeric(12, 2);
    v_item_disc_type := nullif(trim(coalesce(v_item ->> 'discount_type', '')), '');
    v_item_disc_val := coalesce((v_item ->> 'discount_value')::numeric(14, 2), 0);

    v_item_gross := v_qty * v_buy_price;
    if v_item_disc_type is null then
      v_item_disc_val := 0;
      v_item_disc_amt := 0;
    elsif v_item_disc_type = 'persen' then
      v_item_disc_amt := v_item_gross * v_item_disc_val / 100.0;
    else
      v_item_disc_amt := v_item_disc_val;
    end if;

    v_line_total := v_item_gross - v_item_disc_amt;

    -- Sisa pembulatan masuk ke baris terakhir agar jumlah nilai baris = v_cost_basis
    if v_idx = v_item_count then
      v_item_total_cost := v_cost_basis - v_allocated_so_far;
    elsif v_subtotal > 0 then
      v_item_total_cost := round((v_line_total / v_subtotal) * v_cost_basis, 2);
      v_allocated_so_far := v_allocated_so_far + v_item_total_cost;
    else
      v_item_total_cost := 0;
    end if;

    v_effective_unit_cost := round(v_item_total_cost / v_qty, 4);

    perform public.apply_stock_movement(
      v_user_id,
      v_product_id,
      'purchase',
      v_qty,
      v_purchase_id,
      coalesce(nullif(trim(p_note), ''), 'Barang masuk'),
      v_effective_unit_cost,
      v_item_total_cost
    );

    update public.products
    set buy_price = v_effective_unit_cost
    where id = v_product_id and owner_id = v_user_id;

    insert into public.purchase_items (
      owner_id, purchase_id, product_id, qty, buy_price,
      discount_type, discount_value, discount_amount, line_total, effective_unit_cost
    )
    values (
      v_user_id, v_purchase_id, v_product_id, v_qty, v_buy_price,
      v_item_disc_type, v_item_disc_val, round(v_item_disc_amt, 2), round(v_line_total, 2), v_effective_unit_cost
    );
  end loop;

  return jsonb_build_object(
    'purchase_id', v_purchase_id,
    'duplicate', false,
    'subtotal', round(v_subtotal, 2),
    'discount_amount', round(v_nota_disc_amt, 2),
    'dpp', v_dpp,
    'ppn_amount', v_ppn_amount,
    'total', v_total
  );
end;
$$;

revoke all on function public.create_purchase(uuid, uuid, date, text, jsonb, text, date, text, numeric, text, numeric, text) from public;
grant execute on function public.create_purchase(uuid, uuid, date, text, jsonb, text, date, text, numeric, text, numeric, text) to authenticated;

-- 4. Perbarui adjust_stock: pakai apply_stock_movement & wajib/dukung p_unit_cost untuk stok masuk
drop function if exists public.adjust_stock(uuid, numeric, text);

create or replace function public.adjust_stock(
  p_product_id uuid,
  p_new_stock numeric(12, 2),
  p_note text,
  p_unit_cost numeric(16, 4) default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_prod public.products%rowtype;
  v_diff numeric(12, 2);
  v_clean_note text;
  v_unit_cost numeric(16, 4);
  v_mov jsonb;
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

  select * into v_prod
  from public.products
  where id = p_product_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Produk tidak ditemukan.';
  end if;

  v_diff := p_new_stock - v_prod.stock;

  if v_diff = 0 then
    return jsonb_build_object(
      'changed', false,
      'diff', 0,
      'stock', v_prod.stock
    );
  end if;

  if v_diff > 0 then
    v_unit_cost := coalesce(p_unit_cost, nullif(v_prod.avg_cost, 0), v_prod.buy_price, 0);
    if v_unit_cost < 0 then
      raise exception 'Harga modal per satuan tidak boleh negatif.';
    end if;

    v_mov := public.apply_stock_movement(
      v_user_id,
      p_product_id,
      'adjustment',
      v_diff,
      null,
      v_clean_note,
      v_unit_cost,
      round(v_diff * v_unit_cost, 2)
    );
  else
    v_mov := public.apply_stock_movement(
      v_user_id,
      p_product_id,
      'adjustment',
      v_diff,
      null,
      v_clean_note,
      null,
      null
    );
  end if;

  return jsonb_build_object(
    'changed', true,
    'diff', v_diff,
    'stock', (v_mov ->> 'stock')::numeric,
    'inventory_value', (v_mov ->> 'inventory_value')::numeric,
    'avg_cost', (v_mov ->> 'avg_cost')::numeric
  );
end;
$$;

revoke all on function public.adjust_stock(uuid, numeric, text, numeric) from public;
grant execute on function public.adjust_stock(uuid, numeric, text, numeric) to authenticated;

-- 5. Perbarui create_sale: hitung cost_amount & unit_cost di server lewat apply_stock_movement
drop function if exists public.create_sale(uuid, numeric, jsonb, uuid, text, text);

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

-- 6. Perbarui sync_sale: abaikan buy_price klien untuk biaya, hitung di server lewat apply_stock_movement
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
    created_by, created_at, occurred_at, transaction_date,
    payment_method_code, payment_reference, needs_check, check_reason
  )
  values (
    v_user_id, v_number, v_clean_local_number, p_total, p_paid, p_change, 'completed', p_client_request_id,
    v_user_id, v_occurred_at, v_occurred_at, v_tx_date,
    v_pm_code, v_pm_ref, false, ''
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
      insert into public.sale_items (
        owner_id, sale_id, product_id, raw_product_id, qty, price, buy_price, cost_amount, unit_cost, created_at
      )
      values (
        v_user_id, v_sale_id, null, v_product_id, v_qty, v_price, v_buy_price, 0, 0, v_occurred_at
      );

      v_needs_check := true;
      v_reasons := array_append(
        v_reasons,
        format('Produk ID %s tidak ditemukan di server', coalesce(v_item ->> 'product_id', '-'))
      );
    else
      v_mov := public.apply_stock_movement(
        v_user_id,
        v_product_id,
        'sale',
        -v_qty,
        v_sale_id,
        'Penjualan Offline ' || v_number,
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

-- 7. Perbarui void_sale & void_sale_item: kembalikan stok dengan nilai biaya penjualan asal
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
  v_return_cost numeric(16, 2);
  v_return_unit numeric(16, 4);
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
  where id = p_sale_item_id and sale_id = p_sale_id
  for update;

  if not found then
    raise exception 'Item transaksi tidak ditemukan.';
  end if;

  if p_qty is not null and p_qty <= 0 then
    raise exception 'Jumlah yang dihapus harus lebih dari 0.';
  end if;

  if p_qty is null or p_qty >= v_item.qty then
    v_remove_qty := v_item.qty;
    v_return_cost := coalesce(v_item.cost_amount, 0);
  else
    v_remove_qty := p_qty;
    v_return_cost := round(coalesce(v_item.cost_amount, 0) * v_remove_qty / v_item.qty, 2);
  end if;

  v_return_unit := coalesce(nullif(v_item.unit_cost, 0), round(v_return_cost / v_remove_qty, 4));

  select name into v_product_name
  from public.products
  where id = v_item.product_id;

  select count(*) into v_remaining_count
  from public.sale_items
  where sale_id = p_sale_id;

  v_reason := trim(coalesce(p_reason, ''));

  if v_item.product_id is not null then
    perform public.apply_stock_movement(
      v_user_id,
      v_item.product_id,
      'void_sale',
      v_remove_qty,
      p_sale_id,
      'Hapus ' || v_remove_qty || ' ' || coalesce(v_product_name, 'item') || ' dari ' || v_sale.number,
      v_return_unit,
      v_return_cost
    );
  end if;

  if v_remove_qty < v_item.qty then
    update public.sale_items
    set
      qty = qty - v_remove_qty,
      cost_amount = greatest(0, coalesce(cost_amount, 0) - v_return_cost)
    where id = p_sale_item_id;
  elsif v_remaining_count <= 1 then
    update public.sales
    set
      status = 'void',
      void_reason = case
        when v_reason <> '' then v_reason
        else 'Semua item dihapus (' || coalesce(v_product_name, 'item') || ')'
      end,
      voided_at = now()
    where id = p_sale_id;

    return jsonb_build_object(
      'sale_id', p_sale_id,
      'sale_voided', true,
      'total', v_sale.total
    );
  else
    delete from public.sale_items where id = p_sale_item_id;
  end if;

  select coalesce(sum(qty * price), 0) into v_new_total
  from public.sale_items
  where sale_id = p_sale_id;

  v_new_change := greatest(0, v_sale.paid - v_new_total);

  update public.sales
  set
    total = v_new_total,
    change = v_new_change
  where id = p_sale_id;

  return jsonb_build_object(
    'sale_id', p_sale_id,
    'sale_voided', false,
    'total', v_new_total,
    'change', v_new_change
  );
end;
$$;

-- 8. Fungsi inisialisasi nilai persediaan satu kali jalan & cek konsistensi
create or replace function public.init_inventory_values()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_prod record;
  v_target_value numeric(18, 2);
  v_mov_sum numeric(18, 2);
  v_diff_val numeric(18, 2);
  v_initialized_count integer := 0;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  for v_prod in
    select *
    from public.products
    where owner_id = v_user_id
    for update
  loop
    if exists (
      select 1 from public.stock_movements
      where owner_id = v_user_id and product_id = v_prod.id and type = 'init'
    ) then
      continue;
    end if;

    v_target_value := round(v_prod.stock * v_prod.buy_price, 2);

    select coalesce(sum(total_cost), 0)::numeric(18, 2)
    into v_mov_sum
    from public.stock_movements
    where owner_id = v_user_id and product_id = v_prod.id;

    v_diff_val := v_target_value - v_mov_sum;

    update public.products
    set
      inventory_value = v_target_value,
      avg_cost = v_prod.buy_price
    where id = v_prod.id;

    if v_diff_val <> 0 or v_prod.stock <> 0 then
      insert into public.stock_movements (
        owner_id, product_id, type, qty, ref_id, note, unit_cost, total_cost, created_by
      )
      values (
        v_user_id, v_prod.id, 'init', 0, null,
        'Inisialisasi nilai persediaan awal',
        v_prod.buy_price, v_diff_val, v_user_id
      );
    end if;

    v_initialized_count := v_initialized_count + 1;
  end loop;

  return jsonb_build_object(
    'initialized_count', v_initialized_count
  );
end;
$$;

revoke all on function public.init_inventory_values() from public, anon;
grant execute on function public.init_inventory_values() to authenticated;

create or replace function public.check_inventory_consistency()
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid;
  v_total_products numeric(18, 2);
  v_total_movements numeric(18, 2);
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  select coalesce(sum(inventory_value), 0)::numeric(18, 2)
  into v_total_products
  from public.products
  where owner_id = v_user_id;

  select coalesce(sum(total_cost), 0)::numeric(18, 2)
  into v_total_movements
  from public.stock_movements
  where owner_id = v_user_id;

  return jsonb_build_object(
    'total_products_value', v_total_products,
    'total_movements_cost', v_total_movements,
    'diff', (v_total_products - v_total_movements),
    'is_consistent', (v_total_products = v_total_movements)
  );
end;
$$;

revoke all on function public.check_inventory_consistency() from public, anon;
grant execute on function public.check_inventory_consistency() to authenticated;

-- Tambahkan akses menu /nilai-persediaan untuk role admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/nilai-persediaan')
where role_type = 'admin' and not ('/nilai-persediaan' = any(allowed_menus));

