-- Step 17: Pembayaran Hutang Supplier (supplier_payments, supplier_payment_allocations, pay_supplier, void_supplier_payment)

create table if not exists public.supplier_payments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  number text not null unique,
  supplier_id uuid not null references public.suppliers(id) on delete restrict,
  paid_at date not null default current_date,
  method text not null check (method in ('tunai', 'transfer', 'lainnya')),
  total_amount numeric(14, 2) not null check (total_amount > 0),
  reference text not null default '',
  note text not null default '',
  status text not null default 'active' check (status in ('active', 'void')),
  void_reason text not null default '',
  voided_at timestamptz,
  created_by uuid not null default auth.uid(),
  client_request_id uuid not null unique,
  created_at timestamptz not null default now()
);

create index if not exists supplier_payments_owner_paid_idx
  on public.supplier_payments (owner_id, paid_at desc, created_at desc);

create index if not exists supplier_payments_owner_supplier_idx
  on public.supplier_payments (owner_id, supplier_id, paid_at desc);

alter table public.supplier_payments enable row level security;

revoke all on table public.supplier_payments from anon;
grant select, insert, update on table public.supplier_payments to authenticated;

drop policy if exists "supplier_payments_select_authenticated" on public.supplier_payments;
drop policy if exists "supplier_payments_insert_authenticated" on public.supplier_payments;
drop policy if exists "supplier_payments_update_authenticated" on public.supplier_payments;

create policy "supplier_payments_select_authenticated"
  on public.supplier_payments
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "supplier_payments_insert_authenticated"
  on public.supplier_payments
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "supplier_payments_update_authenticated"
  on public.supplier_payments
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

create table if not exists public.supplier_payment_allocations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  payment_id uuid not null references public.supplier_payments(id) on delete cascade,
  purchase_id uuid not null references public.purchases(id) on delete restrict,
  amount numeric(14, 2) not null check (amount > 0),
  created_at timestamptz not null default now()
);

create index if not exists supplier_payment_allocations_payment_idx
  on public.supplier_payment_allocations (payment_id);

create index if not exists supplier_payment_allocations_purchase_idx
  on public.supplier_payment_allocations (purchase_id);

alter table public.supplier_payment_allocations enable row level security;

revoke all on table public.supplier_payment_allocations from anon;
grant select, insert on table public.supplier_payment_allocations to authenticated;

drop policy if exists "supplier_payment_allocations_select_authenticated" on public.supplier_payment_allocations;
drop policy if exists "supplier_payment_allocations_insert_authenticated" on public.supplier_payment_allocations;

create policy "supplier_payment_allocations_select_authenticated"
  on public.supplier_payment_allocations
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "supplier_payment_allocations_insert_authenticated"
  on public.supplier_payment_allocations
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

-- Perbarui VIEW purchase_balances: paid = jumlah alokasi dari pembayaran berstatus active
create or replace view public.purchase_balances
with (security_invoker = true) as
with active_paid as (
  select
    spa.purchase_id,
    coalesce(sum(spa.amount), 0)::numeric(14, 2) as paid_amount
  from public.supplier_payment_allocations spa
  join public.supplier_payments sp on sp.id = spa.payment_id
  where sp.status = 'active'
  group by spa.purchase_id
)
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
  coalesce(ap.paid_amount, 0)::numeric(14, 2) as paid,
  (p.total - coalesce(ap.paid_amount, 0))::numeric(14, 2) as outstanding,
  case
    when (p.total - coalesce(ap.paid_amount, 0)) <= 0 then 'lunas'
    when p.due_date < (now() at time zone 'Asia/Makassar')::date then 'lewat_tempo'
    when coalesce(ap.paid_amount, 0) > 0 and (p.total - coalesce(ap.paid_amount, 0)) > 0 then 'sebagian'
    else 'belum_bayar'
  end as status,
  p.created_at
from public.purchases p
left join public.suppliers s on s.id = p.supplier_id
left join active_paid ap on ap.purchase_id = p.id;

revoke all on public.purchase_balances from anon;
grant select on public.purchase_balances to authenticated;

-- RPC atomik pembayaran hutang supplier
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

  if p_supplier_id is null then
    raise exception 'Supplier wajib dipilih.';
  end if;

  select exists(
    select 1 from public.suppliers
    where id = p_supplier_id and owner_id = v_user_id
  ) into v_supplier_exists;

  if not v_supplier_exists then
    raise exception 'Supplier tidak ditemukan.';
  end if;

  if p_method is null or p_method not in ('tunai', 'transfer', 'lainnya') then
    raise exception 'Metode pembayaran harus tunai, transfer, atau lainnya.';
  end if;

  if p_allocations is null or jsonb_typeof(p_allocations) <> 'array' or jsonb_array_length(p_allocations) = 0 then
    raise exception 'Alokasi pembayaran minimal 1 nota penerimaan.';
  end if;

  -- Kumpulkan & validasi input alokasi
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

  -- Kunci seluruh baris purchases yang terlibat dengan urutan konsisten (FOR UPDATE)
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

  -- Validasi per nota setelah dikunci (agregat per purchase_id jika muncul > 1x di payload)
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
      raise exception 'Nota #% bukan milik supplier yang dipilih.', upper(left(v_purchase.id::text, 8));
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

  -- Kunci generator nomor pembayaran harian agar aman dari duplikat saat request bersamaan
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

revoke all on function public.pay_supplier(uuid, uuid, date, text, text, text, jsonb) from public;
grant execute on function public.pay_supplier(uuid, uuid, date, text, text, text, jsonb) to authenticated;

-- RPC pembatalan pembayaran hutang supplier (alasan wajib, tidak bisa void 2x)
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

  return jsonb_build_object(
    'payment_id', p_payment_id,
    'number', v_payment.number,
    'status', 'void'
  );
end;
$$;

revoke all on function public.void_supplier_payment(uuid, text) from public;
grant execute on function public.void_supplier_payment(uuid, text) to authenticated;

-- Tambahkan akses menu /bayar-hutang & /riwayat-pembayaran untuk role admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/bayar-hutang')
where role_type = 'admin'
  and not ('/bayar-hutang' = any(allowed_menus));

update public.app_roles
set allowed_menus = array_append(allowed_menus, '/riwayat-pembayaran')
where role_type = 'admin'
  and not ('/riwayat-pembayaran' = any(allowed_menus));

