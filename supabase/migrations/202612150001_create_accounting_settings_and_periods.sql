-- Step 19: Pengaturan akun default dan periode pembukuan

create table if not exists public.accounting_settings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() unique,
  start_date date,
  costing_method text not null default 'moving_average',
  updated_at timestamptz not null default now()
);

alter table public.accounting_settings enable row level security;

revoke all on table public.accounting_settings from anon;
grant select, insert, update on table public.accounting_settings to authenticated;

drop policy if exists "accounting_settings_select_authenticated" on public.accounting_settings;
drop policy if exists "accounting_settings_insert_authenticated" on public.accounting_settings;
drop policy if exists "accounting_settings_update_authenticated" on public.accounting_settings;

create policy "accounting_settings_select_authenticated"
  on public.accounting_settings
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "accounting_settings_insert_authenticated"
  on public.accounting_settings
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "accounting_settings_update_authenticated"
  on public.accounting_settings
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

create table if not exists public.account_mappings (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  key text not null,
  account_id uuid references public.accounts(id) on delete restrict,
  updated_at timestamptz not null default now(),
  constraint account_mappings_owner_key_unique unique (owner_id, key)
);

alter table public.account_mappings enable row level security;

revoke all on table public.account_mappings from anon;
grant select, insert, update on table public.account_mappings to authenticated;

drop policy if exists "account_mappings_select_authenticated" on public.account_mappings;
drop policy if exists "account_mappings_insert_authenticated" on public.account_mappings;
drop policy if exists "account_mappings_update_authenticated" on public.account_mappings;

create policy "account_mappings_select_authenticated"
  on public.account_mappings
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "account_mappings_insert_authenticated"
  on public.account_mappings
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "account_mappings_update_authenticated"
  on public.account_mappings
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

create table if not exists public.accounting_periods (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  year integer not null,
  month integer not null check (month >= 1 and month <= 12),
  start_date date not null,
  end_date date not null,
  status text not null default 'open' check (status in ('open', 'closed')),
  closed_at timestamptz,
  closed_by uuid,
  created_at timestamptz not null default now(),
  constraint accounting_periods_owner_ym_unique unique (owner_id, year, month)
);

create index if not exists accounting_periods_owner_ym_idx
  on public.accounting_periods (owner_id, year desc, month desc);

alter table public.accounting_periods enable row level security;

revoke all on table public.accounting_periods from anon;
grant select, insert, update on table public.accounting_periods to authenticated;

drop policy if exists "accounting_periods_select_authenticated" on public.accounting_periods;
drop policy if exists "accounting_periods_insert_authenticated" on public.accounting_periods;
drop policy if exists "accounting_periods_update_authenticated" on public.accounting_periods;

create policy "accounting_periods_select_authenticated"
  on public.accounting_periods
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "accounting_periods_insert_authenticated"
  on public.accounting_periods
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "accounting_periods_update_authenticated"
  on public.accounting_periods
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

-- Saat ini selalu false; Step 20 akan mengubahnya menjadi true bila sudah ada jurnal
create or replace function public.accounting_locked()
returns boolean
language plpgsql
security invoker
set search_path = public
as $$
begin
  return false;
end;
$$;

revoke all on function public.accounting_locked() from public;
grant execute on function public.accounting_locked() to authenticated;

-- Trigger validasi accounting_settings
create or replace function public.accounting_settings_validate()
returns trigger
language plpgsql
as $$
begin
  if new.start_date is not null and extract(day from new.start_date) <> 1 then
    raise exception 'Tanggal mulai pembukuan harus tanggal 1 suatu bulan.';
  end if;

  if tg_op = 'UPDATE' and old.start_date is distinct from new.start_date then
    if public.accounting_locked() then
      raise exception 'Tanggal mulai pembukuan tidak boleh diubah karena sudah ada jurnal.';
    end if;
  end if;

  new.costing_method := 'moving_average';
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_accounting_settings_validate on public.accounting_settings;
create trigger trg_accounting_settings_validate
  before insert or update on public.accounting_settings
  for each row
  execute function public.accounting_settings_validate();

-- Trigger validasi account_mappings (hanya akun aktif, non-header, dan tipe sesuai key)
create or replace function public.account_mappings_validate()
returns trigger
language plpgsql
as $$
declare
  v_required_type text;
  v_acc public.accounts%rowtype;
begin
  v_required_type := case new.key
    when 'sales' then 'pendapatan'
    when 'sales_return' then 'pendapatan'
    when 'sales_discount' then 'pendapatan'
    when 'cash_over' then 'pendapatan'
    when 'cogs' then 'beban'
    when 'stock_adjustment' then 'beban'
    when 'stock_damage' then 'beban'
    when 'cash_short' then 'beban'
    when 'bank_fee' then 'beban'
    when 'inventory' then 'aset'
    when 'ppn_input' then 'aset'
    when 'ap' then 'kewajiban'
    when 'ppn_output' then 'kewajiban'
    when 'opening_balance_equity' then 'ekuitas'
    when 'retained_earnings' then 'ekuitas'
    else null
  end;

  if v_required_type is null then
    raise exception 'Key pemetaan akun "%" tidak dikenal.', new.key;
  end if;

  if new.account_id is not null then
    select * into v_acc
    from public.accounts
    where id = new.account_id;

    if not found or v_acc.owner_id <> new.owner_id then
      raise exception 'Akun yang dipilih tidak ditemukan.';
    end if;

    if not v_acc.is_active then
      raise exception 'Akun "%" tidak aktif dan tidak dapat dipilih.', v_acc.name;
    end if;

    if v_acc.is_header then
      raise exception 'Akun "%" adalah akun header dan tidak dapat dipilih.', v_acc.name;
    end if;

    if v_acc.account_type <> v_required_type then
      raise exception 'Akun untuk "%" harus bertipe %, bukan %.', new.key, v_required_type, v_acc.account_type;
    end if;
  end if;

  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_account_mappings_validate on public.account_mappings;
create trigger trg_account_mappings_validate
  before insert or update on public.account_mappings
  for each row
  execute function public.account_mappings_validate();

-- Trigger validasi payment_methods.account_id (anak dari 1110, aktif, non-header)
create or replace function public.payment_methods_validate_account()
returns trigger
language plpgsql
as $$
declare
  v_cash_header_id uuid;
  v_acc public.accounts%rowtype;
begin
  if new.account_id is not null then
    select id into v_cash_header_id
    from public.accounts
    where owner_id = new.owner_id and code = '1110';

    select * into v_acc
    from public.accounts
    where id = new.account_id;

    if not found or v_acc.owner_id <> new.owner_id then
      raise exception 'Akun kas/bank tidak ditemukan.';
    end if;

    if not v_acc.is_active or v_acc.is_header then
      raise exception 'Akun kas/bank harus aktif dan bukan akun header.';
    end if;

    if v_cash_header_id is null or v_acc.parent_id is distinct from v_cash_header_id then
      raise exception 'Akun metode pembayaran harus anak dari "Kas dan Setara Kas" (1110).';
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_payment_methods_validate_account on public.payment_methods;
create trigger trg_payment_methods_validate_account
  before insert or update on public.payment_methods
  for each row
  execute function public.payment_methods_validate_account();

-- Fungsi get_mapped_account(key)
create or replace function public.get_mapped_account(p_key text)
returns uuid
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid;
  v_account_id uuid;
  v_label text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  v_label := case p_key
    when 'sales' then 'Penjualan'
    when 'sales_return' then 'Retur Penjualan'
    when 'sales_discount' then 'Potongan Penjualan'
    when 'cogs' then 'HPP Barang Dagang'
    when 'inventory' then 'Persediaan Barang Dagang'
    when 'ap' then 'Hutang Usaha'
    when 'ppn_input' then 'PPN Masukan'
    when 'ppn_output' then 'PPN Keluaran'
    when 'stock_adjustment' then 'Selisih Persediaan (Stok Opname)'
    when 'stock_damage' then 'Barang Rusak dan Kedaluwarsa'
    when 'cash_over' then 'Selisih Kas Lebih'
    when 'cash_short' then 'Selisih Kas Kurang'
    when 'bank_fee' then 'Beban Administrasi Bank dan QRIS'
    when 'opening_balance_equity' then 'Ekuitas Saldo Awal'
    when 'retained_earnings' then 'Laba Ditahan'
    else p_key
  end;

  select am.account_id into v_account_id
  from public.account_mappings am
  where am.owner_id = v_user_id and am.key = p_key;

  if v_account_id is null then
    raise exception 'Pengaturan akun "%" belum diisi.', v_label;
  end if;

  return v_account_id;
end;
$$;

revoke all on function public.get_mapped_account(text) from public;
grant execute on function public.get_mapped_account(text) to authenticated;

-- Fungsi ensure_period(tanggal)
create or replace function public.ensure_period(p_date date)
returns public.accounting_periods
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_start_date date;
  v_year integer;
  v_month integer;
  v_p_start date;
  v_p_end date;
  v_period public.accounting_periods%rowtype;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_date is null then
    raise exception 'Tanggal transaksi wajib diisi.';
  end if;

  select start_date into v_start_date
  from public.accounting_settings
  where owner_id = v_user_id;

  if v_start_date is null then
    raise exception 'Tanggal mulai pembukuan belum diisi.';
  end if;

  if p_date < v_start_date then
    raise exception 'Tanggal % berada sebelum tanggal mulai pembukuan (%).', p_date, v_start_date;
  end if;

  v_year := extract(year from p_date)::integer;
  v_month := extract(month from p_date)::integer;
  v_p_start := date_trunc('month', p_date)::date;
  v_p_end := (v_p_start + interval '1 month - 1 day')::date;

  insert into public.accounting_periods (owner_id, year, month, start_date, end_date, status)
  values (v_user_id, v_year, v_month, v_p_start, v_p_end, 'open')
  on conflict (owner_id, year, month) do nothing;

  select * into v_period
  from public.accounting_periods
  where owner_id = v_user_id and year = v_year and month = v_month;

  return v_period;
end;
$$;

revoke all on function public.ensure_period(date) from public;
grant execute on function public.ensure_period(date) to authenticated;

-- RPC simpan start_date + buat periode dari bulan start_date sampai bulan berjalan + 1 bulan ke depan
create or replace function public.save_accounting_start_date(p_start_date date)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_today date;
  v_target_end date;
  v_cur date;
  v_count integer := 0;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_start_date is null then
    raise exception 'Tanggal mulai pembukuan wajib diisi.';
  end if;

  if extract(day from p_start_date) <> 1 then
    raise exception 'Tanggal mulai pembukuan harus tanggal 1 suatu bulan.';
  end if;

  if public.accounting_locked() then
    raise exception 'Tanggal mulai pembukuan tidak boleh diubah karena sudah ada jurnal.';
  end if;

  insert into public.accounting_settings (owner_id, start_date, costing_method)
  values (v_user_id, p_start_date, 'moving_average')
  on conflict (owner_id) do update
    set start_date = excluded.start_date,
        updated_at = now();

  v_today := (now() at time zone 'Asia/Makassar')::date;
  v_target_end := (date_trunc('month', v_today) + interval '1 month')::date;

  v_cur := p_start_date;
  if v_cur > v_target_end then
    perform public.ensure_period(v_cur);
    v_count := 1;
  else
    while v_cur <= v_target_end loop
      perform public.ensure_period(v_cur);
      v_count := v_count + 1;
      v_cur := (v_cur + interval '1 month')::date;
    end loop;
  end if;

  return jsonb_build_object(
    'start_date', p_start_date,
    'periods_ensured', v_count
  );
end;
$$;

revoke all on function public.save_accounting_start_date(date) from public;
grant execute on function public.save_accounting_start_date(date) to authenticated;

-- Seed default accounting settings, mappings, and payment method accounts
create or replace function public.seed_default_accounting_for_owner(p_owner_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_acc_id uuid;
begin
  if p_owner_id is null then
    return;
  end if;

  perform public.seed_default_coa_for_owner(p_owner_id);
  perform public.seed_default_payment_methods_for_owner(p_owner_id);

  insert into public.accounting_settings (owner_id, costing_method)
  values (p_owner_id, 'moving_average')
  on conflict (owner_id) do nothing;

  for v_row in
    select * from (
      values
        ('sales', 'sales', null),
        ('sales_return', 'sales_return', null),
        ('sales_discount', 'sales_discount', null),
        ('cogs', 'cogs', null),
        ('inventory', 'inventory', null),
        ('ap', 'ap', null),
        ('ppn_input', 'ppn_input', null),
        ('ppn_output', 'ppn_output', null),
        ('stock_adjustment', 'stock_adjustment', null),
        ('stock_damage', 'stock_damage', null),
        ('cash_over', 'cash_over', null),
        ('cash_short', 'cash_short', null),
        ('bank_fee', null, '6270'),
        ('opening_balance_equity', 'opening_balance_equity', null),
        ('retained_earnings', 'retained_earnings', null)
    ) as t(map_key, sys_key, acc_code)
  loop
    v_acc_id := null;
    if v_row.sys_key is not null then
      select id into v_acc_id
      from public.accounts
      where owner_id = p_owner_id and system_key = v_row.sys_key and is_active = true and is_header = false;
    elsif v_row.acc_code is not null then
      select id into v_acc_id
      from public.accounts
      where owner_id = p_owner_id and code = v_row.acc_code and is_active = true and is_header = false;
    end if;

    insert into public.account_mappings (owner_id, key, account_id)
    values (p_owner_id, v_row.map_key, v_acc_id)
    on conflict (owner_id, key) do nothing;
  end loop;

  -- Default account_id pada payment_methods bila masih kosong
  update public.payment_methods pm
  set account_id = (
    select a.id from public.accounts a
    where a.owner_id = p_owner_id and a.system_key = 'cash_register' and a.is_active = true and a.is_header = false
    limit 1
  )
  where pm.owner_id = p_owner_id and pm.code = 'tunai' and pm.account_id is null;

  update public.payment_methods pm
  set account_id = (
    select a.id from public.accounts a
    where a.owner_id = p_owner_id and a.code = '1123' and a.is_active = true and a.is_header = false
    limit 1
  )
  where pm.owner_id = p_owner_id and pm.code = 'qris' and pm.account_id is null;

  update public.payment_methods pm
  set account_id = (
    select a.id from public.accounts a
    where a.owner_id = p_owner_id and a.code = '1121' and a.is_active = true and a.is_header = false
    limit 1
  )
  where pm.owner_id = p_owner_id and pm.code = 'transfer' and pm.account_id is null;
end;
$$;

create or replace function public.ensure_accounting_setup()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  perform public.seed_default_accounting_for_owner(v_user_id);
end;
$$;

revoke all on function public.seed_default_accounting_for_owner(uuid) from public;
revoke all on function public.ensure_accounting_setup() from public;
grant execute on function public.ensure_accounting_setup() to authenticated;

do $$
declare
  v_user record;
begin
  for v_user in select id from auth.users
  loop
    perform public.seed_default_accounting_for_owner(v_user.id);
  end loop;
end $$;

-- Tambahkan akses menu /pengaturan-akuntansi untuk role admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/pengaturan-akuntansi')
where role_type = 'admin'
  and not ('/pengaturan-akuntansi' = any(allowed_menus));

