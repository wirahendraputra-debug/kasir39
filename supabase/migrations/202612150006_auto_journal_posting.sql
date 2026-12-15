-- Step 22: Posting Jurnal Otomatis

-- 1. Tabel accounting_posting_errors (RLS aktif, hanya authenticated, grant eksplisit)
create table if not exists public.accounting_posting_errors (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  source_type text not null,
  source_id text not null,
  error_message text not null,
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);

create index if not exists idx_accounting_posting_errors_owner_unresolved
  on public.accounting_posting_errors (owner_id, resolved_at, created_at desc);

alter table public.accounting_posting_errors enable row level security;

revoke all on table public.accounting_posting_errors from anon;
grant select, insert, update on table public.accounting_posting_errors to authenticated;

drop policy if exists "accounting_posting_errors_select_authenticated" on public.accounting_posting_errors;
drop policy if exists "accounting_posting_errors_insert_authenticated" on public.accounting_posting_errors;
drop policy if exists "accounting_posting_errors_update_authenticated" on public.accounting_posting_errors;

create policy "accounting_posting_errors_select_authenticated"
  on public.accounting_posting_errors
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "accounting_posting_errors_insert_authenticated"
  on public.accounting_posting_errors
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "accounting_posting_errors_update_authenticated"
  on public.accounting_posting_errors
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

-- 2. Kolom supplier_payments.cash_account_id & stock_movements.adjustment_kind
alter table public.supplier_payments
  add column if not exists cash_account_id uuid references public.cash_accounts(id) on delete restrict;

alter table public.stock_movements
  add column if not exists adjustment_kind text not null default 'selisih';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'stock_movements_adjustment_kind_check'
      and conrelid = 'public.stock_movements'::regclass
  ) then
    alter table public.stock_movements
      add constraint stock_movements_adjustment_kind_check
      check (adjustment_kind in ('selisih', 'rusak_kedaluwarsa'));
  end if;
end $$;

-- 3. Perbarui apply_stock_movement agar mengembalikan movement_id
drop function if exists public.apply_stock_movement(uuid, uuid, text, numeric, uuid, text, numeric, numeric, timestamptz);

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
  v_old_stock numeric(12, 2);
  v_old_value numeric(18, 2);
  v_old_avg numeric(16, 4);
  v_new_stock numeric(12, 2);
  v_new_value numeric(18, 2);
  v_new_avg numeric(16, 4);
  v_unit_cost numeric(16, 4);
  v_total_cost numeric(16, 2);
  v_out_qty numeric(12, 2);
  v_out_cost numeric(16, 2);
  v_movement_id uuid;
begin
  if p_qty is null or p_qty = 0 then
    raise exception 'Perubahan kuantiti stok tidak boleh nol.';
  end if;

  select * into v_prod
  from public.products
  where id = p_product_id and owner_id = p_owner_id
  for update;

  if not found then
    raise exception 'Produk tidak ditemukan.';
  end if;

  v_old_stock := coalesce(v_prod.stock, 0);
  v_old_value := coalesce(v_prod.inventory_value, 0);
  v_old_avg := coalesce(v_prod.avg_cost, 0);

  if p_qty > 0 then
    if p_total_cost is not null then
      v_total_cost := round(p_total_cost, 2);
      v_unit_cost := coalesce(p_unit_cost, round(v_total_cost / p_qty, 4));
    elsif p_unit_cost is not null then
      v_unit_cost := round(p_unit_cost, 4);
      v_total_cost := round(p_qty * v_unit_cost, 2);
    else
      v_unit_cost := case when v_old_avg > 0 then v_old_avg else coalesce(v_prod.buy_price, 0) end;
      v_total_cost := round(p_qty * v_unit_cost, 2);
    end if;

    v_new_stock := v_old_stock + p_qty;
    v_new_value := round(v_old_value + v_total_cost, 2);
    if v_new_stock > 0 then
      v_new_avg := round(v_new_value / v_new_stock, 4);
    else
      v_new_avg := v_old_avg;
    end if;
  else
    v_out_qty := abs(p_qty);
    if v_old_stock > 0 then
      if v_out_qty >= v_old_stock then
        v_out_cost := v_old_value;
      else
        v_out_cost := round(v_old_value * v_out_qty / v_old_stock, 2);
      end if;
    else
      v_out_cost := round(v_out_qty * v_old_avg, 2);
    end if;

    v_total_cost := -v_out_cost;
    v_unit_cost := round(v_out_cost / v_out_qty, 4);
    v_new_stock := v_old_stock - v_out_qty;
    v_new_value := round(v_old_value - v_out_cost, 2);
    if v_new_stock > 0 then
      v_new_avg := round(v_new_value / v_new_stock, 4);
    else
      v_new_avg := v_old_avg;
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
  )
  returning id into v_movement_id;

  return jsonb_build_object(
    'movement_id', v_movement_id,
    'stock', v_new_stock,
    'inventory_value', v_new_value,
    'avg_cost', v_new_avg,
    'unit_cost', v_unit_cost,
    'total_cost', v_total_cost
  );
end;
$$;

revoke all on function public.apply_stock_movement(uuid, uuid, text, numeric, uuid, text, numeric, numeric, timestamptz) from public, anon, authenticated;

-- 4. Helper internal posting per jenis transaksi (server-side only)

-- 4a. Helper cek start_date
create or replace function public._get_accounting_start_date(p_owner_id uuid)
returns date
language plpgsql
security definer
set search_path = public
as $$
declare
  v_start_date date;
begin
  select start_date into v_start_date
  from public.accounting_settings
  where owner_id = p_owner_id;

  return v_start_date;
end;
$$;

revoke all on function public._get_accounting_start_date(uuid) from public, anon, authenticated;

-- 4b. Helper posting penjualan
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
  v_cogs_acc_id uuid;
  v_inv_acc_id uuid;
  v_total_cogs numeric(16, 2) := 0;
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

  select coalesce(sum(cost_amount), 0)::numeric(16, 2)
  into v_total_cogs
  from public.sale_items
  where sale_id = p_sale_id;

  if coalesce(v_sale.total, 0) > 0 then
    v_lines := v_lines || jsonb_build_array(
      jsonb_build_object(
        'account_id', v_cash_acc_id,
        'debit', round(v_sale.total, 2),
        'credit', 0,
        'memo', 'Penerimaan penjualan ' || v_sale.number
      ),
      jsonb_build_object(
        'account_id', v_sales_acc_id,
        'debit', 0,
        'credit', round(v_sale.total, 2),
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

-- 4c. Helper posting pembelian (barang masuk kind = 'barang')
create or replace function public._post_purchase_journal(
  p_purchase_id uuid,
  p_allow_late boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_purchase public.purchases%rowtype;
  v_start_date date;
  v_inv_acc_id uuid;
  v_ppn_acc_id uuid;
  v_ap_acc_id uuid;
  v_inv_amount numeric(16, 2);
  v_ppn_amount numeric(16, 2);
  v_total numeric(16, 2);
  v_lines jsonb := '[]'::jsonb;
  v_desc text;
begin
  select * into v_purchase
  from public.purchases
  where id = p_purchase_id;

  if not found then
    raise exception 'Data penerimaan barang tidak ditemukan.';
  end if;

  if coalesce(v_purchase.kind, 'barang') <> 'barang' then
    return null;
  end if;

  v_start_date := public._get_accounting_start_date(v_purchase.owner_id);
  if v_start_date is null or v_purchase.date < v_start_date then
    return null;
  end if;

  select coalesce(sum(round(coalesce(qty, 0) * coalesce(effective_unit_cost, 0), 2)), 0)
  into v_inv_amount
  from public.purchase_items
  where purchase_id = p_purchase_id;

  -- Pastikan presisi sama persis dengan total - ppn_input
  v_total := round(coalesce(v_purchase.total, 0), 2);
  v_ppn_amount := round(coalesce(v_purchase.ppn_amount, 0), 2);

  if v_inv_amount = 0 and v_total > 0 then
    v_inv_amount := v_total;
  end if;

  -- Jika ppn_as_cost aktif saat transaksi, v_inv_amount sudah mendekati v_total (dpp + ppn);
  -- jika tidak, v_inv_amount mendekati dpp dan selisih terhadap total adalah ppn_input.
  if abs((v_inv_amount + v_ppn_amount) - v_total) <= 1 then
    v_inv_amount := v_total - v_ppn_amount;
  else
    v_inv_amount := v_total;
    v_ppn_amount := 0;
  end if;

  if v_total <= 0 then
    return null;
  end if;

  v_inv_acc_id := public.get_mapped_account('inventory');
  v_ap_acc_id := public.get_mapped_account('ap');

  if v_inv_amount > 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_inv_acc_id,
      'debit', v_inv_amount,
      'credit', 0,
      'memo', 'Persediaan barang masuk'
    ));
  end if;

  if v_ppn_amount > 0 then
    v_ppn_acc_id := public.get_mapped_account('ppn_input');
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_ppn_acc_id,
      'debit', v_ppn_amount,
      'credit', 0,
      'memo', 'PPN Masukan barang masuk'
    ));
  end if;

  v_lines := v_lines || jsonb_build_array(jsonb_build_object(
    'account_id', v_ap_acc_id,
    'debit', 0,
    'credit', v_total,
    'memo', 'Hutang usaha barang masuk'
  ));

  v_desc := 'Barang masuk';
  if nullif(trim(v_purchase.supplier_invoice_no), '') is not null then
    v_desc := v_desc || ' (Faktur ' || trim(v_purchase.supplier_invoice_no) || ')';
  end if;

  return public.post_journal(
    v_purchase.date,
    v_desc,
    'purchase',
    v_purchase.id::text,
    v_lines,
    p_allow_late,
    null
  );
end;
$$;

revoke all on function public._post_purchase_journal(uuid, boolean) from public, anon, authenticated;

-- 4d. Helper posting pembayaran hutang
create or replace function public._post_supplier_payment_journal(
  p_payment_id uuid,
  p_allow_late boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_payment public.supplier_payments%rowtype;
  v_start_date date;
  v_ap_acc_id uuid;
  v_cash_acc_id uuid;
  v_lines jsonb;
begin
  select * into v_payment
  from public.supplier_payments
  where id = p_payment_id;

  if not found then
    raise exception 'Data pembayaran hutang tidak ditemukan.';
  end if;

  if v_payment.status = 'void' then
    return null;
  end if;

  v_start_date := public._get_accounting_start_date(v_payment.owner_id);
  if v_start_date is null or v_payment.paid_at < v_start_date then
    return null;
  end if;

  if v_payment.total_amount <= 0 then
    return null;
  end if;

  if v_payment.cash_account_id is not null then
    select ca.account_id into v_cash_acc_id
    from public.cash_accounts ca
    where ca.id = v_payment.cash_account_id
      and ca.owner_id = v_payment.owner_id;
  end if;

  -- Fallback untuk pembayaran lama sebelum kolom cash_account_id ada
  if v_cash_acc_id is null then
    select ca.account_id into v_cash_acc_id
    from public.cash_accounts ca
    join public.accounts a on a.id = ca.account_id
    where ca.owner_id = v_payment.owner_id
      and ca.is_active = true
      and (a.system_key = 'cash_register' or a.code = '1111')
    order by a.code
    limit 1;
  end if;

  if v_cash_acc_id is null then
    raise exception 'Akun kas/bank pembayaran ("Dibayar dari") belum dipilih atau tidak ditemukan.';
  end if;

  v_ap_acc_id := public.get_mapped_account('ap');

  v_lines := jsonb_build_array(
    jsonb_build_object(
      'account_id', v_ap_acc_id,
      'debit', round(v_payment.total_amount, 2),
      'credit', 0,
      'memo', 'Pelunasan hutang ' || v_payment.number
    ),
    jsonb_build_object(
      'account_id', v_cash_acc_id,
      'debit', 0,
      'credit', round(v_payment.total_amount, 2),
      'memo', 'Pembayaran hutang ' || v_payment.number
    )
  );

  return public.post_journal(
    v_payment.paid_at,
    'Pembayaran hutang ' || v_payment.number,
    'supplier_payment',
    v_payment.id::text,
    v_lines,
    p_allow_late,
    null
  );
end;
$$;

revoke all on function public._post_supplier_payment_journal(uuid, boolean) from public, anon, authenticated;

-- 4e. Helper posting penyesuaian stok
create or replace function public._post_stock_adjustment_journal(
  p_movement_id uuid,
  p_allow_late boolean default false
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_mov public.stock_movements%rowtype;
  v_start_date date;
  v_tx_date date;
  v_inv_acc_id uuid;
  v_adj_acc_id uuid;
  v_amount numeric(16, 2);
  v_lines jsonb;
  v_desc text;
begin
  select * into v_mov
  from public.stock_movements
  where id = p_movement_id;

  if not found then
    raise exception 'Data pergerakan stok tidak ditemukan.';
  end if;

  if v_mov.type <> 'adjustment' then
    return null;
  end if;

  v_start_date := public._get_accounting_start_date(v_mov.owner_id);
  v_tx_date := (v_mov.created_at at time zone 'Asia/Makassar')::date;

  if v_start_date is null or v_tx_date < v_start_date then
    return null;
  end if;

  v_amount := round(abs(coalesce(v_mov.total_cost, 0)), 2);
  if v_amount <= 0 then
    return null;
  end if;

  v_inv_acc_id := public.get_mapped_account('inventory');

  if v_mov.qty > 0 then
    v_adj_acc_id := public.get_mapped_account('stock_adjustment');
    v_lines := jsonb_build_array(
      jsonb_build_object(
        'account_id', v_inv_acc_id,
        'debit', v_amount,
        'credit', 0,
        'memo', coalesce(nullif(trim(v_mov.note), ''), 'Penyesuaian stok masuk')
      ),
      jsonb_build_object(
        'account_id', v_adj_acc_id,
        'debit', 0,
        'credit', v_amount,
        'memo', coalesce(nullif(trim(v_mov.note), ''), 'Selisih persediaan masuk')
      )
    );
  else
    if coalesce(v_mov.adjustment_kind, 'selisih') = 'rusak_kedaluwarsa' then
      v_adj_acc_id := public.get_mapped_account('stock_damage');
    else
      v_adj_acc_id := public.get_mapped_account('stock_adjustment');
    end if;

    v_lines := jsonb_build_array(
      jsonb_build_object(
        'account_id', v_adj_acc_id,
        'debit', v_amount,
        'credit', 0,
        'memo', coalesce(nullif(trim(v_mov.note), ''), 'Penyesuaian stok keluar')
      ),
      jsonb_build_object(
        'account_id', v_inv_acc_id,
        'debit', 0,
        'credit', v_amount,
        'memo', coalesce(nullif(trim(v_mov.note), ''), 'Pengurangan persediaan')
      )
    );
  end if;

  v_desc := 'Penyesuaian stok: ' || coalesce(nullif(trim(v_mov.note), ''), '-');

  return public.post_journal(
    v_tx_date,
    v_desc,
    'stock_adjustment',
    v_mov.id::text,
    v_lines,
    p_allow_late,
    null
  );
end;
$$;

revoke all on function public._post_stock_adjustment_journal(uuid, boolean) from public, anon, authenticated;

-- 5. Perbarui RPC transaksi agar memanggil posting jurnal otomatis

-- 5a. create_purchase: p_allow_late = false, gagal posting membatalkan transaksi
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

    if v_product_id is null or v_qty is null or v_qty <= 0 or v_buy_price is null or v_buy_price < 0 then
      raise exception 'Data item barang masuk tidak valid.';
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
      if v_item_disc_val < 0 or v_item_disc_val > v_item_gross then
        raise exception 'Diskon nominal item tidak boleh melebihi nilai item.';
      end if;
      v_item_disc_amt := v_item_disc_val;
    else
      raise exception 'Tipe diskon item harus persen atau nominal.';
    end if;

    v_subtotal := v_subtotal + (v_item_gross - v_item_disc_amt);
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
    if v_nota_disc_val < 0 or v_nota_disc_val > v_subtotal then
      raise exception 'Diskon nominal nota tidak boleh melebihi subtotal.';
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

  v_purchase_date := coalesce(p_date, (now() at time zone 'Asia/Makassar')::date);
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
    ppn_mode, ppn_rate, dpp, ppn_amount, total, note, request_id, created_by, kind
  )
  values (
    v_user_id, p_supplier_id, v_purchase_date, v_due_date,
    coalesce(trim(p_supplier_invoice_no), ''), coalesce(trim(p_supplier_tax_invoice_no), ''),
    round(v_subtotal, 2), v_nota_disc_type, v_nota_disc_val, round(v_nota_disc_amt, 2),
    v_ppn_mode, v_ppn_rate, v_dpp, v_ppn_amount, v_total, coalesce(p_note, ''), p_request_id, v_user_id, 'barang'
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

  -- Posting jurnal otomatis (gagal -> rollback transaksi)
  perform public._post_purchase_journal(v_purchase_id, false);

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

-- 5b. pay_supplier: tambah p_cash_account_id & posting jurnal otomatis
drop function if exists public.pay_supplier(uuid, uuid, date, text, text, text, jsonb);

create or replace function public.pay_supplier(
  p_client_request_id uuid,
  p_supplier_id uuid,
  p_paid_at date,
  p_method text,
  p_reference text,
  p_note text,
  p_allocations jsonb,
  p_cash_account_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing public.supplier_payments%rowtype;
  v_supplier_exists boolean;
  v_paid_at date;
  v_ymd text;
  v_prefix text;
  v_next_seq integer;
  v_number text;
  v_payment_id uuid;
  v_total_amount numeric(14, 2) := 0;
  v_purchase_ids uuid[];
  v_alloc jsonb;
  v_purchase_id uuid;
  v_alloc_amount numeric(14, 2);
  v_purchase record;
  v_already_paid numeric(14, 2);
  v_outstanding numeric(14, 2);
  v_locked_id uuid;
  v_cash_account_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_client_request_id is null then
    raise exception 'Request ID pembayaran wajib diisi.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_client_request_id::text));

  select * into v_existing
  from public.supplier_payments
  where client_request_id = p_client_request_id
    and owner_id = v_user_id;

  if found then
    return jsonb_build_object(
      'payment_id', v_existing.id,
      'number', v_existing.number,
      'total_amount', v_existing.total_amount,
      'paid_at', v_existing.paid_at,
      'method', v_existing.method,
      'status', v_existing.status,
      'duplicate', true
    );
  end if;

  if p_cash_account_id is null then
    raise exception 'Akun kas/bank pembayaran ("Dibayar dari") wajib dipilih.';
  end if;

  select ca.id into v_cash_account_id
  from public.cash_accounts ca
  where ca.id = p_cash_account_id
    and ca.owner_id = v_user_id
    and ca.is_active = true;

  if v_cash_account_id is null then
    raise exception 'Akun kas/bank pembayaran tidak ditemukan atau tidak aktif.';
  end if;

  if p_supplier_id is not null then
    select exists(
      select 1 from public.suppliers
      where id = p_supplier_id and owner_id = v_user_id
    ) into v_supplier_exists;

    if not v_supplier_exists then
      raise exception 'Supplier tidak ditemukan.';
    end if;
  end if;

  if p_method is null or p_method not in ('tunai', 'transfer', 'lainnya') then
    raise exception 'Metode pembayaran harus tunai, transfer, atau lainnya.';
  end if;

  if p_allocations is null or jsonb_typeof(p_allocations) <> 'array' or jsonb_array_length(p_allocations) = 0 then
    raise exception 'Alokasi pembayaran minimal 1 nota penerimaan.';
  end if;

  for v_alloc in select * from jsonb_array_elements(p_allocations)
  loop
    v_purchase_id := (v_alloc ->> 'purchase_id')::uuid;
    v_alloc_amount := (v_alloc ->> 'amount')::numeric(14, 2);

    if v_purchase_id is null then
      raise exception 'Nota penerimaan pada alokasi tidak valid.';
    end if;
    if v_alloc_amount is null or v_alloc_amount <= 0 then
      raise exception 'Jumlah alokasi harus lebih dari 0.';
    end if;
  end loop;

  select array_agg(distinct (elem ->> 'purchase_id')::uuid order by (elem ->> 'purchase_id')::uuid)
  into v_purchase_ids
  from jsonb_array_elements(p_allocations) as elem;

  for v_locked_id in
    select id
    from public.purchases
    where id = any(v_purchase_ids)
    order by id
    for update
  loop
    null;
  end loop;

  for v_purchase_id, v_alloc_amount in
    select
      (elem ->> 'purchase_id')::uuid as pid,
      sum((elem ->> 'amount')::numeric(14, 2)) as amt
    from jsonb_array_elements(p_allocations) as elem
    group by (elem ->> 'purchase_id')::uuid
  loop
    select id, owner_id, supplier_id, total
    into v_purchase
    from public.purchases
    where id = v_purchase_id;

    if not found or v_purchase.owner_id <> v_user_id then
      raise exception 'Nota penerimaan tidak ditemukan.';
    end if;

    if v_purchase.supplier_id is distinct from p_supplier_id then
      raise exception 'Nota #% tidak sesuai dengan supplier yang dipilih.', upper(left(v_purchase.id::text, 8));
    end if;

    select coalesce(sum(spa.amount), 0)::numeric(14, 2)
    into v_already_paid
    from public.supplier_payment_allocations spa
    join public.supplier_payments sp on sp.id = spa.payment_id
    where spa.purchase_id = v_purchase_id
      and sp.status = 'active';

    v_outstanding := (v_purchase.total - v_already_paid)::numeric(14, 2);

    if v_outstanding <= 0 then
      raise exception 'Nota #% sudah lunas dan tidak memiliki sisa hutang.', upper(left(v_purchase.id::text, 8));
    end if;

    if v_alloc_amount > v_outstanding then
      raise exception 'Pembayaran nota #% melebihi sisa hutang (sisa: Rp %, dibayar: Rp %).',
        upper(left(v_purchase.id::text, 8)),
        to_char(v_outstanding, 'FM999,999,999,990'),
        to_char(v_alloc_amount, 'FM999,999,999,990');
    end if;

    v_total_amount := v_total_amount + v_alloc_amount;
  end loop;

  if v_total_amount <= 0 then
    raise exception 'Total pembayaran harus lebih dari 0.';
  end if;

  v_paid_at := coalesce(p_paid_at, (now() at time zone 'Asia/Makassar')::date);
  v_ymd := to_char(v_paid_at, 'YYYYMMDD');
  v_prefix := 'BYR-' || v_ymd || '-';

  perform pg_advisory_xact_lock(hashtext('supplier_payment_number_' || v_ymd));

  select coalesce(max(substring(number from 14)::integer), 0) + 1
  into v_next_seq
  from public.supplier_payments
  where number like v_prefix || '%';

  v_number := v_prefix || lpad(v_next_seq::text, 4, '0');

  insert into public.supplier_payments (
    owner_id,
    number,
    supplier_id,
    paid_at,
    method,
    reference,
    note,
    total_amount,
    status,
    cash_account_id,
    created_by,
    client_request_id
  )
  values (
    v_user_id,
    v_number,
    p_supplier_id,
    v_paid_at,
    p_method,
    coalesce(trim(p_reference), ''),
    coalesce(trim(p_note), ''),
    v_total_amount,
    'active',
    v_cash_account_id,
    v_user_id,
    p_client_request_id
  )
  returning id into v_payment_id;

  insert into public.supplier_payment_allocations (
    owner_id,
    payment_id,
    purchase_id,
    amount
  )
  select
    v_user_id,
    v_payment_id,
    (elem ->> 'purchase_id')::uuid,
    sum((elem ->> 'amount')::numeric(14, 2))
  from jsonb_array_elements(p_allocations) as elem
  group by (elem ->> 'purchase_id')::uuid;

  -- Posting jurnal otomatis (gagal -> rollback transaksi)
  perform public._post_supplier_payment_journal(v_payment_id, false);

  return jsonb_build_object(
    'payment_id', v_payment_id,
    'number', v_number,
    'total_amount', v_total_amount,
    'paid_at', v_paid_at,
    'method', p_method,
    'status', 'active',
    'duplicate', false
  );
end;
$$;

revoke all on function public.pay_supplier(uuid, uuid, date, text, text, text, jsonb, uuid) from public;
grant execute on function public.pay_supplier(uuid, uuid, date, text, text, text, jsonb, uuid) to authenticated;

-- 5c. void_supplier_payment: balik jurnal pembayaran bila ada
create or replace function public.void_supplier_payment(
  p_payment_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_payment public.supplier_payments%rowtype;
  v_reason text;
  v_journal_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_payment_id is null then
    raise exception 'ID pembayaran tidak valid.';
  end if;

  v_reason := trim(coalesce(p_reason, ''));
  if v_reason = '' then
    raise exception 'Alasan pembatalan wajib diisi.';
  end if;

  select * into v_payment
  from public.supplier_payments
  where id = p_payment_id
    and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Data pembayaran tidak ditemukan.';
  end if;

  if v_payment.status = 'void' then
    raise exception 'Pembayaran ini sudah dibatalkan sebelumnya.';
  end if;

  update public.supplier_payments
  set
    status = 'void',
    void_reason = v_reason,
    voided_at = now()
  where id = p_payment_id;

  select j.id into v_journal_id
  from public.journals j
  where j.owner_id = v_user_id
    and j.source_type = 'supplier_payment'
    and j.source_id = p_payment_id::text
    and not exists (
      select 1 from public.journals r where r.reverses_journal_id = j.id
    )
  limit 1;

  if v_journal_id is not null then
    perform public.reverse_journal(v_journal_id, v_reason);
  end if;

  return jsonb_build_object(
    'payment_id', p_payment_id,
    'number', v_payment.number,
    'status', 'void'
  );
end;
$$;

revoke all on function public.void_supplier_payment(uuid, text) from public;
grant execute on function public.void_supplier_payment(uuid, text) to authenticated;

-- 5d. adjust_stock: tambah p_adjustment_kind & posting jurnal otomatis
drop function if exists public.adjust_stock(uuid, numeric, text, numeric);

create or replace function public.adjust_stock(
  p_product_id uuid,
  p_new_stock numeric(12, 2),
  p_note text,
  p_unit_cost numeric(16, 4) default null,
  p_adjustment_kind text default 'selisih'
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
  v_kind text;
  v_mov jsonb;
  v_movement_id uuid;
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

  v_kind := coalesce(nullif(trim(p_adjustment_kind), ''), 'selisih');
  if v_kind not in ('selisih', 'rusak_kedaluwarsa') then
    raise exception 'Jenis penyesuaian harus selisih atau rusak_kedaluwarsa.';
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

  v_movement_id := (v_mov ->> 'movement_id')::uuid;

  update public.stock_movements
  set adjustment_kind = v_kind
  where id = v_movement_id;

  -- Posting jurnal otomatis (gagal -> rollback transaksi)
  perform public._post_stock_adjustment_journal(v_movement_id, false);

  return jsonb_build_object(
    'changed', true,
    'diff', v_diff,
    'stock', (v_mov ->> 'stock')::numeric,
    'inventory_value', (v_mov ->> 'inventory_value')::numeric,
    'avg_cost', (v_mov ->> 'avg_cost')::numeric
  );
end;
$$;

revoke all on function public.adjust_stock(uuid, numeric, text, numeric, text) from public;
grant execute on function public.adjust_stock(uuid, numeric, text, numeric, text) to authenticated;

-- 5e. create_sale: savepoint untuk posting jurnal (kegagalan tidak menggagalkan penjualan)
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

  -- Posting jurnal otomatis dalam savepoint (error tidak membatalkan penjualan)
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

revoke all on function public.create_sale(uuid, numeric, jsonb, uuid, text, text) from public;
grant execute on function public.create_sale(uuid, numeric, jsonb, uuid, text, text) to authenticated;

-- 5f. sync_sale: p_allow_late = true dalam savepoint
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

  -- Posting jurnal otomatis (p_allow_late = true) dalam savepoint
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

revoke all on function public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric, text, text) from public;
grant execute on function public.sync_sale(uuid, text, timestamptz, jsonb, numeric, numeric, numeric, text, text) to authenticated;

-- 5g. void_sale & void_sale_item: balik jurnal penjualan saat transaksi dibatalkan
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
  v_journal_id uuid;
  v_removed_sales numeric(14, 2);
  v_cash_acc_id uuid;
  v_sales_acc_id uuid;
  v_cogs_acc_id uuid;
  v_inv_acc_id uuid;
  v_partial_lines jsonb := '[]'::jsonb;
  v_tx_date date;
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
        coalesce(nullif(v_reason, ''), 'Semua item dihapus dari ' || v_sale.number)
      );
    end if;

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

  -- Jika jurnal penjualan asal ada, buat jurnal penyesuaian untuk item yang dihapus sebagian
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
    v_removed_sales := round(greatest(0, v_sale.total - v_new_total), 2);
    v_tx_date := coalesce(v_sale.transaction_date, (v_sale.created_at at time zone 'Asia/Makassar')::date);

    select pm.account_id into v_cash_acc_id
    from public.payment_methods pm
    where pm.owner_id = v_user_id
      and pm.code = coalesce(nullif(trim(v_sale.payment_method_code), ''), 'tunai')
    limit 1;

    v_sales_acc_id := public.get_mapped_account('sales');
    v_cogs_acc_id := public.get_mapped_account('cogs');
    v_inv_acc_id := public.get_mapped_account('inventory');

    if v_removed_sales > 0 and v_cash_acc_id is not null then
      v_partial_lines := v_partial_lines || jsonb_build_array(
        jsonb_build_object('account_id', v_sales_acc_id, 'debit', v_removed_sales, 'credit', 0, 'memo', 'Hapus item ' || v_sale.number),
        jsonb_build_object('account_id', v_cash_acc_id, 'debit', 0, 'credit', v_removed_sales, 'memo', 'Pengembalian item ' || v_sale.number)
      );
    end if;

    if v_return_cost > 0 then
      v_partial_lines := v_partial_lines || jsonb_build_array(
        jsonb_build_object('account_id', v_inv_acc_id, 'debit', v_return_cost, 'credit', 0, 'memo', 'Retur persediaan ' || v_sale.number),
        jsonb_build_object('account_id', v_cogs_acc_id, 'debit', 0, 'credit', v_return_cost, 'memo', 'Koreksi HPP ' || v_sale.number)
      );
    end if;

    if jsonb_array_length(v_partial_lines) >= 2 then
      perform public.post_journal(
        v_tx_date,
        'Hapus item dari ' || v_sale.number,
        'sale',
        p_sale_id::text || ':item:' || gen_random_uuid()::text,
        v_partial_lines,
        true,
        null
      );
    end if;
  end if;

  return jsonb_build_object(
    'sale_id', p_sale_id,
    'sale_voided', false,
    'total', v_new_total,
    'change', v_new_change
  );
end;
$$;

-- 6. RPC Alat Bantu: Posting Ulang (Preview & Eksekusi)

create or replace function public.preview_repost_transactions()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_start_date date;
  v_sale_count integer := 0;
  v_purchase_count integer := 0;
  v_payment_count integer := 0;
  v_adj_count integer := 0;
  v_error_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  v_start_date := public._get_accounting_start_date(v_user_id);
  if v_start_date is null then
    return jsonb_build_object(
      'start_date', null,
      'sale', 0,
      'purchase', 0,
      'supplier_payment', 0,
      'stock_adjustment', 0,
      'unresolved_errors', 0,
      'total', 0
    );
  end if;

  select count(*) into v_sale_count
  from public.sales s
  where s.owner_id = v_user_id
    and s.status <> 'void'
    and coalesce(s.transaction_date, (s.created_at at time zone 'Asia/Makassar')::date) >= v_start_date
    and (s.total > 0 or exists (select 1 from public.sale_items si where si.sale_id = s.id and si.cost_amount > 0))
    and not exists (
      select 1 from public.journals j
      where j.owner_id = v_user_id and j.source_type = 'sale' and j.source_id = s.id::text
    );

  select count(*) into v_purchase_count
  from public.purchases pu
  where pu.owner_id = v_user_id
    and coalesce(pu.kind, 'barang') = 'barang'
    and pu.date >= v_start_date
    and pu.total > 0
    and not exists (
      select 1 from public.journals j
      where j.owner_id = v_user_id and j.source_type = 'purchase' and j.source_id = pu.id::text
    );

  select count(*) into v_payment_count
  from public.supplier_payments sp
  where sp.owner_id = v_user_id
    and sp.status = 'active'
    and sp.paid_at >= v_start_date
    and sp.total_amount > 0
    and not exists (
      select 1 from public.journals j
      where j.owner_id = v_user_id and j.source_type = 'supplier_payment' and j.source_id = sp.id::text
    );

  select count(*) into v_adj_count
  from public.stock_movements sm
  where sm.owner_id = v_user_id
    and sm.type = 'adjustment'
    and (sm.created_at at time zone 'Asia/Makassar')::date >= v_start_date
    and abs(coalesce(sm.total_cost, 0)) > 0
    and not exists (
      select 1 from public.journals j
      where j.owner_id = v_user_id and j.source_type = 'stock_adjustment' and j.source_id = sm.id::text
    );

  select count(*) into v_error_count
  from public.accounting_posting_errors ape
  where ape.owner_id = v_user_id
    and ape.resolved_at is null;

  return jsonb_build_object(
    'start_date', v_start_date,
    'sale', v_sale_count,
    'purchase', v_purchase_count,
    'supplier_payment', v_payment_count,
    'stock_adjustment', v_adj_count,
    'unresolved_errors', v_error_count,
    'total', v_sale_count + v_purchase_count + v_payment_count + v_adj_count
  );
end;
$$;

grant execute on function public.preview_repost_transactions() to authenticated;

create or replace function public.execute_repost_transactions()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_start_date date;
  v_rec record;
  v_journal_id uuid;
  v_results jsonb := '[]'::jsonb;
  v_success_count integer := 0;
  v_error_count integer := 0;
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  v_start_date := public._get_accounting_start_date(v_user_id);
  if v_start_date is null then
    raise exception 'Tanggal mulai pembukuan belum diisi di Pengaturan Akuntansi.';
  end if;

  -- Proses berurutan dari yang tertua lintas semua jenis transaksi
  for v_rec in
    select * from (
      select
        'sale'::text as source_type,
        s.id as rec_id,
        s.number as label,
        coalesce(s.transaction_date, (s.created_at at time zone 'Asia/Makassar')::date) as tx_date,
        s.created_at as sort_ts
      from public.sales s
      where s.owner_id = v_user_id
        and s.status <> 'void'
        and coalesce(s.transaction_date, (s.created_at at time zone 'Asia/Makassar')::date) >= v_start_date
        and (s.total > 0 or exists (select 1 from public.sale_items si where si.sale_id = s.id and si.cost_amount > 0))
        and not exists (
          select 1 from public.journals j
          where j.owner_id = v_user_id and j.source_type = 'sale' and j.source_id = s.id::text
        )

      union all

      select
        'purchase'::text as source_type,
        pu.id as rec_id,
        coalesce(nullif(trim(pu.supplier_invoice_no), ''), left(pu.id::text, 8)) as label,
        pu.date as tx_date,
        pu.created_at as sort_ts
      from public.purchases pu
      where pu.owner_id = v_user_id
        and coalesce(pu.kind, 'barang') = 'barang'
        and pu.date >= v_start_date
        and pu.total > 0
        and not exists (
          select 1 from public.journals j
          where j.owner_id = v_user_id and j.source_type = 'purchase' and j.source_id = pu.id::text
        )

      union all

      select
        'supplier_payment'::text as source_type,
        sp.id as rec_id,
        sp.number as label,
        sp.paid_at as tx_date,
        sp.created_at as sort_ts
      from public.supplier_payments sp
      where sp.owner_id = v_user_id
        and sp.status = 'active'
        and sp.paid_at >= v_start_date
        and sp.total_amount > 0
        and not exists (
          select 1 from public.journals j
          where j.owner_id = v_user_id and j.source_type = 'supplier_payment' and j.source_id = sp.id::text
        )

      union all

      select
        'stock_adjustment'::text as source_type,
        sm.id as rec_id,
        coalesce(nullif(trim(sm.note), ''), 'Penyesuaian stok') as label,
        (sm.created_at at time zone 'Asia/Makassar')::date as tx_date,
        sm.created_at as sort_ts
      from public.stock_movements sm
      where sm.owner_id = v_user_id
        and sm.type = 'adjustment'
        and (sm.created_at at time zone 'Asia/Makassar')::date >= v_start_date
        and abs(coalesce(sm.total_cost, 0)) > 0
        and not exists (
          select 1 from public.journals j
          where j.owner_id = v_user_id and j.source_type = 'stock_adjustment' and j.source_id = sm.id::text
        )
    ) t
    order by t.tx_date asc, t.sort_ts asc
  loop
    begin
      if v_rec.source_type = 'sale' then
        v_journal_id := public._post_sale_journal(v_rec.rec_id, true);
      elsif v_rec.source_type = 'purchase' then
        v_journal_id := public._post_purchase_journal(v_rec.rec_id, true);
      elsif v_rec.source_type = 'supplier_payment' then
        v_journal_id := public._post_supplier_payment_journal(v_rec.rec_id, true);
      elsif v_rec.source_type = 'stock_adjustment' then
        v_journal_id := public._post_stock_adjustment_journal(v_rec.rec_id, true);
      end if;

      update public.accounting_posting_errors
      set resolved_at = now()
      where owner_id = v_user_id
        and source_type = v_rec.source_type
        and source_id = v_rec.rec_id::text
        and resolved_at is null;

      v_success_count := v_success_count + 1;
      v_results := v_results || jsonb_build_array(jsonb_build_object(
        'source_type', v_rec.source_type,
        'source_id', v_rec.rec_id,
        'label', v_rec.label,
        'tx_date', v_rec.tx_date,
        'status', 'ok',
        'journal_id', v_journal_id,
        'error', null
      ));
    exception when others then
      v_error_count := v_error_count + 1;
      v_results := v_results || jsonb_build_array(jsonb_build_object(
        'source_type', v_rec.source_type,
        'source_id', v_rec.rec_id,
        'label', v_rec.label,
        'tx_date', v_rec.tx_date,
        'status', 'error',
        'journal_id', null,
        'error', sqlerrm
      ));
    end;
  end loop;

  -- Tandai error yang jurnalnya ternyata sudah ada sebelumnya
  update public.accounting_posting_errors ape
  set resolved_at = now()
  where ape.owner_id = v_user_id
    and ape.resolved_at is null
    and exists (
      select 1 from public.journals j
      where j.owner_id = v_user_id
        and j.source_type = ape.source_type
        and j.source_id = ape.source_id
    );

  return jsonb_build_object(
    'processed', v_success_count + v_error_count,
    'success_count', v_success_count,
    'error_count', v_error_count,
    'items', v_results
  );
end;
$$;

grant execute on function public.execute_repost_transactions() to authenticated;

-- 7. RPC Alat Bantu: Pemeriksaan Akuntansi (dihitung penuh di server)
create or replace function public.get_accounting_audit()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_start_date date;
  v_inv_acc_id uuid;
  v_ap_acc_id uuid;
  v_sales_acc_id uuid;

  v_inv_ledger numeric(18, 2) := 0;
  v_inv_products numeric(18, 2) := 0;

  v_ap_ledger numeric(18, 2) := 0;
  v_ap_outstanding numeric(18, 2) := 0;

  v_sales_ledger numeric(18, 2) := 0;
  v_sales_active numeric(18, 2) := 0;

  v_unbalanced_journals integer := 0;
  v_unposted_preview jsonb;
  v_unposted_count integer := 0;
  v_late_journals integer := 0;
  v_posting_errors integer := 0;
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  v_start_date := public._get_accounting_start_date(v_user_id);

  select account_id into v_inv_acc_id
  from public.account_mappings where owner_id = v_user_id and key = 'inventory';

  select account_id into v_ap_acc_id
  from public.account_mappings where owner_id = v_user_id and key = 'ap';

  select account_id into v_sales_acc_id
  from public.account_mappings where owner_id = v_user_id and key = 'sales';

  if v_inv_acc_id is not null then
    select coalesce(sum(jl.debit - jl.credit), 0)::numeric(18, 2)
    into v_inv_ledger
    from public.journal_lines jl
    where jl.owner_id = v_user_id and jl.account_id = v_inv_acc_id;
  end if;

  select coalesce(sum(p.inventory_value), 0)::numeric(18, 2)
  into v_inv_products
  from public.products p
  where p.owner_id = v_user_id;

  if v_ap_acc_id is not null then
    select coalesce(sum(jl.credit - jl.debit), 0)::numeric(18, 2)
    into v_ap_ledger
    from public.journal_lines jl
    where jl.owner_id = v_user_id and jl.account_id = v_ap_acc_id;
  end if;

  select coalesce(sum(pb.outstanding), 0)::numeric(18, 2)
  into v_ap_outstanding
  from public.purchase_balances pb
  where pb.owner_id = v_user_id;

  if v_sales_acc_id is not null and v_start_date is not null then
    select coalesce(sum(jl.credit - jl.debit), 0)::numeric(18, 2)
    into v_sales_ledger
    from public.journal_lines jl
    join public.journals j on j.id = jl.journal_id
    where jl.owner_id = v_user_id
      and jl.account_id = v_sales_acc_id
      and j.journal_date >= v_start_date;
  end if;

  if v_start_date is not null then
    select coalesce(sum(s.total), 0)::numeric(18, 2)
    into v_sales_active
    from public.sales s
    where s.owner_id = v_user_id
      and s.status <> 'void'
      and coalesce(s.transaction_date, (s.created_at at time zone 'Asia/Makassar')::date) >= v_start_date;
  end if;

  select count(*) into v_unbalanced_journals
  from (
    select j.id
    from public.journals j
    join public.journal_lines jl on jl.journal_id = j.id
    where j.owner_id = v_user_id
    group by j.id
    having sum(jl.debit) <> sum(jl.credit)
  ) ub;

  v_unposted_preview := public.preview_repost_transactions();
  v_unposted_count := coalesce((v_unposted_preview ->> 'total')::integer, 0);

  select count(*) into v_late_journals
  from public.journals j
  where j.owner_id = v_user_id and j.is_late = true;

  select count(*) into v_posting_errors
  from public.accounting_posting_errors ape
  where ape.owner_id = v_user_id and ape.resolved_at is null;

  return jsonb_build_object(
    'start_date', v_start_date,
    'inventory', jsonb_build_object(
      'ledger', v_inv_ledger,
      'source', v_inv_products,
      'diff', round(v_inv_ledger - v_inv_products, 2)
    ),
    'ap', jsonb_build_object(
      'ledger', v_ap_ledger,
      'source', v_ap_outstanding,
      'diff', round(v_ap_ledger - v_ap_outstanding, 2)
    ),
    'sales', jsonb_build_object(
      'ledger', v_sales_ledger,
      'source', v_sales_active,
      'diff', round(v_sales_ledger - v_sales_active, 2)
    ),
    'unbalanced_journals', v_unbalanced_journals,
    'unposted_transactions', v_unposted_count,
    'late_journals', v_late_journals,
    'unresolved_posting_errors', v_posting_errors
  );
end;
$$;

grant execute on function public.get_accounting_audit() to authenticated;

-- 8. Tambahkan rute baru ke role Admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/posting-ulang')
where role_type = 'admin'
  and not ('/posting-ulang' = any(allowed_menus));

update public.app_roles
set allowed_menus = array_append(allowed_menus, '/pemeriksaan-akuntansi')
where role_type = 'admin'
  and not ('/pemeriksaan-akuntansi' = any(allowed_menus));

