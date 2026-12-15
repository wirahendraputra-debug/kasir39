-- Tes SQL Step 21B: Nilai Persediaan Rata-Rata Bergerak (dalam transaksi ROLLBACK agar data bersih)
-- Jalankan di Supabase SQL Editor.

begin;

do $$
declare
  v_user_id uuid;
  v_prod_id uuid;
  v_mov jsonb;
  v_sale_id uuid;
  v_cons jsonb;
  v_prod public.products%rowtype;
begin
  select id into v_user_id from auth.users limit 1;
  if v_user_id is null then
    raise exception 'Tidak ada user di auth.users untuk pengujian.';
  end if;

  perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  -- Buat produk uji sementara
  insert into public.products (owner_id, code, name, unit, buy_price, sell_price, stock, min_stock, inventory_value, avg_cost)
  values (v_user_id, 'TEST-MA-01', 'Produk Uji Moving Avg', 'pcs', 0, 15000, 0, 0, 0, 0)
  returning id into v_prod_id;

  -- 1. Masuk 10 pcs @ Rp 10.000 -> stock=10, value=100.000, avg_cost=10.000
  v_mov := public.apply_stock_movement(v_user_id, v_prod_id, 'purchase', 10, null, 'Beli 1', 10000, 100000);
  assert (v_mov ->> 'stock')::numeric = 10 and (v_mov ->> 'inventory_value')::numeric = 100000 and (v_mov ->> 'avg_cost')::numeric = 10000,
    'TES 1 GAGAL: Beli pertama salah.';

  -- 2. Masuk lagi 10 pcs @ Rp 12.000 -> stock=20, value=220.000, avg_cost=11.000
  v_mov := public.apply_stock_movement(v_user_id, v_prod_id, 'purchase', 10, null, 'Beli 2', 12000, 120000);
  assert (v_mov ->> 'stock')::numeric = 20 and (v_mov ->> 'inventory_value')::numeric = 220000 and (v_mov ->> 'avg_cost')::numeric = 11000,
    'TES 2 GAGAL: Moving average salah.';

  -- 3. Keluar 5 pcs -> biaya = round(220.000 * 5 / 20) = 55.000 -> stock=15, value=165.000, avg_cost=11.000
  v_mov := public.apply_stock_movement(v_user_id, v_prod_id, 'sale', -5, null, 'Jual 5', null, null);
  assert (v_mov ->> 'total_cost')::numeric = -55000 and (v_mov ->> 'inventory_value')::numeric = 165000,
    'TES 3 GAGAL: Keluar sebagian salah.';

  -- 4. Penjualan lewat create_sale (2 pcs -> biaya 22.000) & void_sale (kembali 22.000)
  v_sale_id := (public.create_sale(
    gen_random_uuid(),
    30000,
    jsonb_build_array(jsonb_build_object('product_id', v_prod_id, 'unit_id', '', 'qty', 2)),
    null,
    'tunai',
    ''
  ) ->> 'sale_id')::uuid;

  select * into v_prod from public.products where id = v_prod_id;
  assert v_prod.stock = 13 and v_prod.inventory_value = 143000,
    format('TES 4a GAGAL: Setelah create_sale, stock=%s value=%s', v_prod.stock, v_prod.inventory_value);

  perform public.void_sale(v_sale_id, 'Tes batal jual');
  select * into v_prod from public.products where id = v_prod_id;
  assert v_prod.stock = 15 and v_prod.inventory_value = 165000,
    format('TES 4b GAGAL: Setelah void_sale, stock=%s value=%s', v_prod.stock, v_prod.inventory_value);

  -- 5. Keluar melebihi stok (stok=15, keluar 18 -> 15 habiskan 165.000? Aturan: abs_qty >= stock -> seluruh inventory_value = 165.000, lalu stok menjadi -3, value=0; keluar lagi 2 saat stok<=0 -> biaya 2*11.000=22.000 -> value=-22.000)
  v_mov := public.apply_stock_movement(v_user_id, v_prod_id, 'sale', -18, null, 'Jual habis', null, null);
  assert (v_mov ->> 'total_cost')::numeric = -165000 and (v_mov ->> 'inventory_value')::numeric = 0 and (v_mov ->> 'stock')::numeric = -3,
    'TES 5a GAGAL: Keluar habiskan stok salah.';

  v_mov := public.apply_stock_movement(v_user_id, v_prod_id, 'sale', -2, null, 'Jual saat minus', null, null);
  assert (v_mov ->> 'total_cost')::numeric = -22000 and (v_mov ->> 'inventory_value')::numeric = -22000 and (v_mov ->> 'stock')::numeric = -5,
    'TES 5b GAGAL: Keluar saat stok minus salah.';

  -- 6. Cek konsistensi: total products.inventory_value harus sama dengan sum(stock_movements.total_cost)
  v_cons := public.check_inventory_consistency();
  assert (v_cons ->> 'is_consistent')::boolean = true,
    format('TES 6 GAGAL: Konsistensi selisih %s', v_cons ->> 'diff');

  raise notice 'SEMUA 6 TES SQL STEP 21B LULUS!';
end $$;

rollback;

