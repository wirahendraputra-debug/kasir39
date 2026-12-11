-- Step 16A: PPN dan diskon pada penerimaan barang + pengaturan PPN (app_settings)

create table if not exists public.app_settings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() unique,
  ppn_default_rate numeric(5, 2) not null default 11 check (ppn_default_rate >= 0 and ppn_default_rate <= 100),
  ppn_as_cost boolean not null default true,
  updated_at timestamptz not null default now()
);

alter table public.app_settings enable row level security;

revoke all on table public.app_settings from anon;
grant select, insert, update on table public.app_settings to authenticated;

drop policy if exists "app_settings_select_authenticated" on public.app_settings;
drop policy if exists "app_settings_insert_authenticated" on public.app_settings;
drop policy if exists "app_settings_update_authenticated" on public.app_settings;

create policy "app_settings_select_authenticated"
  on public.app_settings
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "app_settings_insert_authenticated"
  on public.app_settings
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "app_settings_update_authenticated"
  on public.app_settings
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

-- Tambah kolom diskon & effective_unit_cost pada purchase_items
alter table public.purchase_items
  add column if not exists discount_type text check (discount_type in ('persen', 'nominal')),
  add column if not exists discount_value numeric(14, 2) not null default 0 check (discount_value >= 0),
  add column if not exists discount_amount numeric(14, 2) not null default 0 check (discount_amount >= 0),
  add column if not exists line_total numeric(14, 2) not null default 0 check (line_total >= 0),
  add column if not exists effective_unit_cost numeric(14, 4) not null default 0 check (effective_unit_cost >= 0);

-- Backfill purchase_items lama
update public.purchase_items
set
  discount_amount = 0,
  line_total = round(qty * buy_price, 2),
  effective_unit_cost = round(buy_price, 4)
where line_total = 0 and effective_unit_cost = 0 and (qty > 0 or buy_price > 0);

-- Tambah kolom subtotal, diskon nota, PPN, dan no. faktur pajak pada purchases
alter table public.purchases
  add column if not exists subtotal numeric(14, 2) not null default 0 check (subtotal >= 0),
  add column if not exists discount_type text check (discount_type in ('persen', 'nominal')),
  add column if not exists discount_value numeric(14, 2) not null default 0 check (discount_value >= 0),
  add column if not exists discount_amount numeric(14, 2) not null default 0 check (discount_amount >= 0),
  add column if not exists ppn_mode text not null default 'tanpa' check (ppn_mode in ('tanpa', 'exclude', 'include')),
  add column if not exists ppn_rate numeric(5, 2) not null default 11 check (ppn_rate >= 0 and ppn_rate <= 100),
  add column if not exists dpp numeric(14, 2) not null default 0 check (dpp >= 0),
  add column if not exists ppn_amount numeric(14, 2) not null default 0 check (ppn_amount >= 0),
  add column if not exists supplier_tax_invoice_no text not null default '';

-- Backfill purchases lama (jangan ubah kolom total lama)
update public.purchases
set
  subtotal = total,
  discount_type = null,
  discount_value = 0,
  discount_amount = 0,
  ppn_mode = 'tanpa',
  ppn_rate = 11,
  dpp = total,
  ppn_amount = 0
where subtotal = 0 and dpp = 0 and total > 0;

-- Perbarui RPC create_purchase: satu sumber kebenaran di server
drop function if exists public.create_purchase(uuid, uuid, date, text, jsonb, text, date);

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
  v_cost_basis numeric := 0;

  v_item jsonb;
  v_product_id uuid;
  v_qty numeric(12, 2);
  v_buy_price numeric(12, 2);
  v_item_disc_type text;
  v_item_disc_val numeric(14, 2);
  v_item_gross numeric;
  v_item_disc_amt numeric;
  v_line_total numeric;
  v_allocated_cost numeric;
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

  -- Ambil pengaturan PPN milik user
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

  -- Validasi & hitung subtotal dari tiap item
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

  -- Hitung diskon nota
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

  -- Hitung DPP, PPN, dan TOTAL AKHIR (pembulatan 0 desimal hanya pada dpp dan ppn)
  if v_ppn_mode = 'tanpa' then
    v_dpp := round(v_after_discount, 0);
    v_ppn_amount := 0;
    v_total := v_dpp;
  elsif v_ppn_mode = 'exclude' then
    v_dpp := round(v_after_discount, 0);
    v_ppn_amount := round(v_dpp * v_ppn_rate / 100.0, 0);
    v_total := v_dpp + v_ppn_amount;
  else
    -- include
    v_total := round(v_after_discount, 0);
    v_dpp := round(v_total / (1.0 + v_ppn_rate / 100.0), 0);
    v_ppn_amount := v_total - v_dpp;
  end if;

  v_cost_basis := case when v_ppn_as_cost then v_total else v_dpp end;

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
    owner_id,
    supplier_id,
    date,
    due_date,
    supplier_invoice_no,
    supplier_tax_invoice_no,
    subtotal,
    discount_type,
    discount_value,
    discount_amount,
    ppn_mode,
    ppn_rate,
    dpp,
    ppn_amount,
    total,
    note,
    request_id,
    created_by
  )
  values (
    v_user_id,
    p_supplier_id,
    v_purchase_date,
    v_due_date,
    coalesce(trim(p_supplier_invoice_no), ''),
    coalesce(trim(p_supplier_tax_invoice_no), ''),
    round(v_subtotal, 2),
    v_nota_disc_type,
    v_nota_disc_val,
    round(v_nota_disc_amt, 2),
    v_ppn_mode,
    v_ppn_rate,
    v_dpp,
    v_ppn_amount,
    v_total,
    coalesce(p_note, ''),
    p_request_id,
    v_user_id
  )
  returning id into v_purchase_id;

  -- Simpan purchase_items, hitung effective_unit_cost, dan update products
  for v_item in select * from jsonb_array_elements(p_items)
  loop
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

    if v_subtotal > 0 then
      v_allocated_cost := (v_line_total / v_subtotal) * v_cost_basis;
    else
      v_allocated_cost := 0;
    end if;
    v_effective_unit_cost := round(v_allocated_cost / v_qty, 4);

    update public.products
    set
      stock = stock + v_qty,
      buy_price = v_effective_unit_cost
    where id = v_product_id and owner_id = v_user_id;

    if not found then
      raise exception 'Produk dengan ID % tidak ditemukan.', v_product_id;
    end if;

    insert into public.purchase_items (
      owner_id,
      purchase_id,
      product_id,
      qty,
      buy_price,
      discount_type,
      discount_value,
      discount_amount,
      line_total,
      effective_unit_cost
    )
    values (
      v_user_id,
      v_purchase_id,
      v_product_id,
      v_qty,
      v_buy_price,
      v_item_disc_type,
      v_item_disc_val,
      round(v_item_disc_amt, 2),
      round(v_line_total, 2),
      v_effective_unit_cost
    );

    insert into public.stock_movements (owner_id, product_id, type, qty, ref_id, note, created_by)
    values (
      v_user_id,
      v_product_id,
      'purchase',
      v_qty,
      v_purchase_id,
      coalesce(nullif(trim(p_note), ''), 'Barang masuk'),
      v_user_id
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

-- Tambahkan akses menu /pengaturan untuk role admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/pengaturan')
where role_type = 'admin'
  and not ('/pengaturan' = any(allowed_menus));

