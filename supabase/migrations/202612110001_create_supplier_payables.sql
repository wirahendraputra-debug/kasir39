-- Step 16: Hutang Supplier (suppliers.payment_term_days, purchases.due_date & supplier_invoice_no, VIEW purchase_balances)

alter table public.suppliers
  add column if not exists payment_term_days integer not null default 0 check (payment_term_days >= 0);

alter table public.purchases
  add column if not exists supplier_invoice_no text not null default '',
  add column if not exists due_date date;

-- Backfill due_date untuk data purchases lama (dianggap belum bayar sesuai konfirmasi)
update public.purchases p
set due_date = p.date + coalesce(
  (select s.payment_term_days from public.suppliers s where s.id = p.supplier_id),
  0
)
where p.due_date is null;

alter table public.purchases
  alter column due_date set default current_date,
  alter column due_date set not null;

create index if not exists purchases_due_date_idx
  on public.purchases (due_date asc, created_at desc);

create index if not exists purchases_supplier_due_date_idx
  on public.purchases (supplier_id, due_date asc);

-- VIEW purchase_balances:
-- paid saat ini 0 (tabel alokasi pembayaran dibuat di Step 17).
create or replace view public.purchase_balances
with (security_invoker = true) as
select
  p.id as purchase_id,
  p.owner_id,
  p.supplier_id,
  coalesce(s.name, 'Tanpa Supplier') as supplier_name,
  p.date,
  p.due_date,
  p.supplier_invoice_no,
  p.note,
  p.total,
  0::numeric(14, 2) as paid,
  (p.total - 0::numeric(14, 2))::numeric(14, 2) as outstanding,
  case
    when (p.total - 0::numeric(14, 2)) <= 0 then 'lunas'
    when p.due_date < (now() at time zone 'Asia/Makassar')::date then 'lewat_tempo'
    when 0::numeric(14, 2) > 0 and (p.total - 0::numeric(14, 2)) > 0 then 'sebagian'
    else 'belum_bayar'
  end as status,
  p.created_at
from public.purchases p
left join public.suppliers s on s.id = p.supplier_id;

revoke all on public.purchase_balances from anon;
grant select on public.purchase_balances to authenticated;

-- Ringkasan hutang di atas halaman Hutang
create or replace function public.get_payable_summary()
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid;
  v_today date;
  v_next_7 date;
  v_total_outstanding numeric(14, 2);
  v_overdue_outstanding numeric(14, 2);
  v_due_7_days numeric(14, 2);
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  v_today := (now() at time zone 'Asia/Makassar')::date;
  v_next_7 := v_today + 7;

  select
    coalesce(sum(outstanding), 0)::numeric(14, 2),
    coalesce(sum(case when due_date < v_today then outstanding else 0 end), 0)::numeric(14, 2),
    coalesce(sum(case when due_date >= v_today and due_date <= v_next_7 then outstanding else 0 end), 0)::numeric(14, 2)
  into v_total_outstanding, v_overdue_outstanding, v_due_7_days
  from public.purchase_balances
  where owner_id = v_user_id
    and outstanding > 0;

  return jsonb_build_object(
    'total_outstanding', v_total_outstanding,
    'overdue_outstanding', v_overdue_outstanding,
    'due_next_7_days', v_due_7_days
  );
end;
$$;

revoke all on function public.get_payable_summary() from public;
grant execute on function public.get_payable_summary() to authenticated;

-- Ringkasan sisa hutang per supplier (hanya yang masih punya sisa hutang > 0)
create or replace function public.get_supplier_payables_summary()
returns table (
  supplier_id uuid,
  supplier_name text,
  unpaid_count bigint,
  total_outstanding numeric(14, 2),
  overdue_outstanding numeric(14, 2),
  nearest_due_date date
)
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid;
  v_today date;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  v_today := (now() at time zone 'Asia/Makassar')::date;

  return query
  select
    pb.supplier_id,
    pb.supplier_name,
    count(*)::bigint as unpaid_count,
    coalesce(sum(pb.outstanding), 0)::numeric(14, 2) as total_outstanding,
    coalesce(sum(case when pb.due_date < v_today then pb.outstanding else 0 end), 0)::numeric(14, 2) as overdue_outstanding,
    min(pb.due_date) as nearest_due_date
  from public.purchase_balances pb
  where pb.owner_id = v_user_id
    and pb.outstanding > 0
  group by pb.supplier_id, pb.supplier_name
  order by min(pb.due_date) asc nulls last, sum(pb.outstanding) desc;
end;
$$;

revoke all on function public.get_supplier_payables_summary() from public;
grant execute on function public.get_supplier_payables_summary() to authenticated;

-- Update RPC create_purchase untuk menyimpan supplier_invoice_no & due_date
drop function if exists public.create_purchase(uuid, uuid, date, text, jsonb);

create or replace function public.create_purchase(
  p_request_id uuid,
  p_supplier_id uuid,
  p_date date,
  p_note text,
  p_items jsonb,
  p_supplier_invoice_no text default '',
  p_due_date date default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing_id uuid;
  v_purchase_id uuid;
  v_purchase_date date;
  v_due_date date;
  v_term_days integer := 0;
  v_total numeric(14, 2) := 0;
  v_item jsonb;
  v_product_id uuid;
  v_qty numeric(12, 2);
  v_buy_price numeric(12, 2);
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_request_id is null then
    raise exception 'Request ID wajib diisi.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_request_id::text));

  select id into v_existing_id
  from public.purchases
  where request_id = p_request_id and owner_id = v_user_id;

  if v_existing_id is not null then
    return jsonb_build_object(
      'purchase_id', v_existing_id,
      'duplicate', true
    );
  end if;

  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Daftar barang masuk tidak boleh kosong.';
  end if;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_buy_price := (v_item ->> 'buy_price')::numeric(12, 2);

    if v_product_id is null then
      raise exception 'Produk tidak valid.';
    end if;
    if v_qty is null or v_qty <= 0 then
      raise exception 'Jumlah barang harus lebih dari 0.';
    end if;
    if v_buy_price is null or v_buy_price < 0 then
      raise exception 'Harga beli tidak boleh negatif.';
    end if;

    v_total := v_total + (v_qty * v_buy_price);
  end loop;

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
    v_total,
    coalesce(p_note, ''),
    p_request_id,
    v_user_id
  )
  returning id into v_purchase_id;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item ->> 'product_id')::uuid;
    v_qty := (v_item ->> 'qty')::numeric(12, 2);
    v_buy_price := (v_item ->> 'buy_price')::numeric(12, 2);

    update public.products
    set
      stock = stock + v_qty,
      buy_price = v_buy_price
    where id = v_product_id and owner_id = v_user_id;

    if not found then
      raise exception 'Produk dengan ID % tidak ditemukan.', v_product_id;
    end if;

    insert into public.purchase_items (owner_id, purchase_id, product_id, qty, buy_price)
    values (v_user_id, v_purchase_id, v_product_id, v_qty, v_buy_price);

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
    'duplicate', false
  );
end;
$$;

revoke all on function public.create_purchase(uuid, uuid, date, text, jsonb, text, date) from public;
grant execute on function public.create_purchase(uuid, uuid, date, text, jsonb, text, date) to authenticated;

-- Tambahkan akses menu /hutang ke role admin yang sudah ada
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/hutang')
where role_type = 'admin'
  and not ('/hutang' = any(allowed_menus));

