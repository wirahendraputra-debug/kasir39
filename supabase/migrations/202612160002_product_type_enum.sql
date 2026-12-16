-- Pisahkan jenis produk menjadi 3:
-- 'retail'  : Produk retail (melacak stok)
-- 'service' : Produk jasa (tanpa stok)
-- 'normal'  : Produk normal tanpa stok (misal menu racikan / tanpa kartu stok)

alter table public.products
  add column if not exists product_type text not null default 'retail';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'products_product_type_check'
      and conrelid = 'public.products'::regclass
  ) then
    alter table public.products
      add constraint products_product_type_check
      check (product_type in ('retail', 'service', 'normal'));
  end if;
end $$;

update public.products
set product_type = 'service'
where is_service = true and product_type = 'retail';

-- Perbarui create_sale agar product_type in ('service', 'normal') juga tidak mengurangi stok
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

      v_is_service := coalesce(v_product.is_service, false)
        or coalesce(v_product.product_type, 'retail') in ('service', 'normal');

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

