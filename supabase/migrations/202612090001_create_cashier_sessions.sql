create table if not exists public.cashier_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid(),
  transaction_date date not null default (now() at time zone 'Asia/Makassar')::date,
  opening_cash numeric(14, 2) not null default 0 check (opening_cash >= 0),
  closing_cash numeric(14, 2),
  status text not null default 'open' check (status in ('open', 'closed')),
  opened_at timestamptz not null default now(),
  closed_at timestamptz
);

create index if not exists cashier_sessions_user_status_idx
  on public.cashier_sessions (user_id, status, opened_at desc);

alter table public.cashier_sessions enable row level security;

revoke all on table public.cashier_sessions from anon;
grant select, insert, update on table public.cashier_sessions to authenticated;

create policy "cashier_sessions_select_authenticated"
  on public.cashier_sessions
  for select
  to authenticated
  using (auth.uid() = user_id);

create policy "cashier_sessions_insert_authenticated"
  on public.cashier_sessions
  for insert
  to authenticated
  with check (auth.uid() = user_id);

create policy "cashier_sessions_update_authenticated"
  on public.cashier_sessions
  for update
  to authenticated
  using (auth.uid() = user_id)
  with check (auth.uid() = user_id);

alter table public.sales
  add column if not exists session_id uuid references public.cashier_sessions(id) on delete set null,
  add column if not exists transaction_date date;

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
  where request_id = p_request_id;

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
    where id = v_product_id
    for update;

    if not found or not v_product.is_active then
      raise exception 'Produk tidak ditemukan atau sudah nonaktif.';
    end if;

    if v_unit_id is not null then
      select * into v_pu
      from public.product_units
      where product_id = v_product_id and unit_id = v_unit_id;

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

    if v_product.stock < v_base_qty then
      raise exception 'Stok "%" tidak mencukupi (sisa: %).', v_product.name, v_product.stock;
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

  insert into public.sales (number, total, paid, change, status, request_id, created_by, session_id, transaction_date)
  values (v_number, v_total, p_paid, v_change, 'completed', p_request_id, v_user_id, p_session_id, v_tx_date)
  returning id into v_sale_id;

  for v_item in select * from jsonb_array_elements(v_resolved_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_base_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_base_price := (v_item ->> 'price')::numeric(12, 2);

    insert into public.sale_items (sale_id, product_id, qty, price, buy_price)
    values (
      v_sale_id,
      v_product_id,
      v_base_qty,
      v_base_price,
      (v_item ->> 'buy_price')::numeric(12, 2)
    );

    insert into public.stock_movements (product_id, type, qty, ref_id, note, created_by)
    values (
      v_product_id,
      'sale',
      -v_base_qty,
      v_sale_id,
      'Penjualan ' || v_number,
      v_user_id
    );

    update public.products
    set stock = stock - v_base_qty
    where id = v_product_id;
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

revoke all on function public.create_sale(uuid, numeric, jsonb, uuid) from public;
grant execute on function public.create_sale(uuid, numeric, jsonb, uuid) to authenticated;

