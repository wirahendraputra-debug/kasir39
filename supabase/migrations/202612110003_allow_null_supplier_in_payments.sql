-- Izinkan pembayaran hutang untuk nota Tanpa Supplier (supplier_id IS NULL)

alter table public.supplier_payments
  alter column supplier_id drop not null;

create or replace function public.pay_supplier(
  p_client_request_id uuid,
  p_supplier_id uuid,
  p_paid_at date,
  p_method text,
  p_reference text,
  p_note text,
  p_allocations jsonb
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
    total_amount,
    reference,
    note,
    status,
    created_by,
    client_request_id
  )
  values (
    v_user_id,
    v_number,
    p_supplier_id,
    v_paid_at,
    p_method,
    v_total_amount,
    coalesce(trim(p_reference), ''),
    coalesce(trim(p_note), ''),
    'active',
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

