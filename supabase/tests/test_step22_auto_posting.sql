-- Tes SQL Step 22: Posting Jurnal Otomatis (dijalankan dalam transaksi ROLLBACK agar data bersih)
-- Jalankan di Supabase SQL Editor atau psql.

begin;

do $$
declare
  v_user_id uuid;
  v_supplier_id uuid;
  v_product_id uuid;
  v_cash_acc_id uuid;
  v_purchase_res jsonb;
  v_purchase_id uuid;
  v_pay_res jsonb;
  v_payment_id uuid;
  v_sale_res jsonb;
  v_sale_id uuid;
  v_sale2_res jsonb;
  v_sale2_id uuid;
  v_adj_res jsonb;
  v_repost_res jsonb;
  v_audit jsonb;
  v_j_count integer;
  v_err_count integer;
  v_period_id uuid;
begin
  select id into v_user_id from auth.users limit 1;
  if v_user_id is null then
    raise exception 'Tidak ada user di auth.users untuk pengujian.';
  end if;

  perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  perform public.ensure_accounting_setup();
  perform public.save_accounting_start_date('2026-12-01');

  select ca.id into v_cash_acc_id
  from public.cash_accounts ca
  join public.accounts a on a.id = ca.account_id
  where ca.owner_id = v_user_id and ca.is_active = true
  order by a.code
  limit 1;

  insert into public.suppliers (owner_id, name, phone, address, payment_term_days, is_active)
  values (v_user_id, 'Supplier Tes Step 22', '08123', 'Jl Tes', 7, true)
  returning id into v_supplier_id;

  insert into public.products (owner_id, code, name, unit, buy_price, sell_price, stock, min_stock, is_active)
  values (v_user_id, 'TST-S22-001', 'Produk Tes Step 22', 'pcs', 10000, 15000, 0, 5, true)
  returning id into v_product_id;

  -- 1. Tes Barang Masuk (create_purchase) -> otomatis membuat jurnal purchase
  v_purchase_res := public.create_purchase(
    gen_random_uuid(),
    v_supplier_id,
    '2026-12-10',
    'Pembelian tes step 22',
    jsonb_build_array(jsonb_build_object(
      'product_id', v_product_id,
      'qty', 10,
      'buy_price', 10000
    )),
    'INV-S22-01',
    '2026-12-17',
    null,
    0,
    'exclude',
    11,
    ''
  );
  v_purchase_id := (v_purchase_res ->> 'purchase_id')::uuid;

  select count(*) into v_j_count
  from public.journals
  where owner_id = v_user_id and source_type = 'purchase' and source_id = v_purchase_id::text;

  if v_j_count <> 1 then
    raise exception 'Jurnal barang masuk seharusnya terbentuk otomatis (count = %).', v_j_count;
  end if;

  -- 2. Tes Pembayaran Hutang & Void Pembayaran
  v_pay_res := public.pay_supplier(
    gen_random_uuid(),
    v_supplier_id,
    '2026-12-11',
    'tunai',
    '',
    'Bayar sebagian',
    jsonb_build_array(jsonb_build_object('purchase_id', v_purchase_id, 'amount', 50000)),
    v_cash_acc_id
  );
  v_payment_id := (v_pay_res ->> 'payment_id')::uuid;

  select count(*) into v_j_count
  from public.journals
  where owner_id = v_user_id and source_type = 'supplier_payment' and source_id = v_payment_id::text;

  if v_j_count <> 1 then
    raise exception 'Jurnal pembayaran hutang seharusnya terbentuk otomatis.';
  end if;

  perform public.void_supplier_payment(v_payment_id, 'Tes batal bayar');

  select count(*) into v_j_count
  from public.journals
  where owner_id = v_user_id
    and source_type = 'reversal'
    and source_id = (
      select id::text from public.journals
      where owner_id = v_user_id and source_type = 'supplier_payment' and source_id = v_payment_id::text
    );

  if v_j_count <> 1 then
    raise exception 'Jurnal pembalik pembayaran hutang seharusnya terbentuk.';
  end if;

  -- 3. Tes Penjualan Online + Void Penjualan
  v_sale_res := public.create_sale(
    gen_random_uuid(),
    30000,
    jsonb_build_array(jsonb_build_object('product_id', v_product_id, 'qty', 2)),
    null,
    'tunai',
    ''
  );
  v_sale_id := (v_sale_res ->> 'sale_id')::uuid;

  select count(*) into v_j_count
  from public.journals
  where owner_id = v_user_id and source_type = 'sale' and source_id = v_sale_id::text;

  if v_j_count <> 1 then
    raise exception 'Jurnal penjualan seharusnya terbentuk otomatis.';
  end if;

  perform public.void_sale(v_sale_id, 'Tes batal penjualan');

  -- 4. Tes Penyesuaian Stok (rusak_kedaluwarsa)
  v_adj_res := public.adjust_stock(
    v_product_id,
    9,
    'Barang rusak tes',
    null,
    'rusak_kedaluwarsa'
  );

  if not ((v_adj_res ->> 'changed')::boolean) then
    raise exception 'Penyesuaian stok seharusnya mencatat perubahan.';
  end if;

  -- 5. Tes Savepoint pada Penjualan saat periode ditutup -> penjualan tetap berhasil, error tercatat, lalu Posting Ulang berhasil
  select id into v_period_id
  from public.accounting_periods
  where owner_id = v_user_id and year = 2026 and month = 12;

  update public.accounting_periods set status = 'closed' where id = v_period_id;

  v_sale2_res := public.create_sale(
    gen_random_uuid(),
    15000,
    jsonb_build_array(jsonb_build_object('product_id', v_product_id, 'qty', 1)),
    null,
    'tunai',
    ''
  );
  v_sale2_id := (v_sale2_res ->> 'sale_id')::uuid;

  select count(*) into v_err_count
  from public.accounting_posting_errors
  where owner_id = v_user_id and source_type = 'sale' and source_id = v_sale2_id::text and resolved_at is null;

  if v_err_count <> 1 then
    raise exception 'Kegagalan posting penjualan seharusnya tercatat di accounting_posting_errors.';
  end if;

  update public.accounting_periods set status = 'open' where id = v_period_id;

  v_repost_res := public.execute_repost_transactions();
  if (v_repost_res ->> 'error_count')::integer <> 0 then
    raise exception 'Posting ulang seharusnya berhasil tanpa error: %', v_repost_res;
  end if;

  -- 6. Tes Pemeriksaan Akuntansi (Audit)
  v_audit := public.get_accounting_audit();
  if (v_audit ->> 'unbalanced_journals')::integer <> 0 then
    raise exception 'Ditemukan jurnal tidak seimbang: %', v_audit;
  end if;

  raise notice 'TES STEP 22 BERHASIL! Audit: %', v_audit;
end $$;

rollback;

