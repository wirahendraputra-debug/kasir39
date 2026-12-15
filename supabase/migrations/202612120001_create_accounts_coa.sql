-- Step 18: Master Data COA (accounts) + seed 73 akun standar

create table if not exists public.accounts (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  code text not null check (code ~ '^[0-9]{4,6}$'),
  name text not null check (length(trim(name)) > 0),
  parent_id uuid references public.accounts(id) on delete restrict,
  account_type text not null check (account_type in ('aset', 'kewajiban', 'ekuitas', 'pendapatan', 'beban')),
  report_section text not null check (
    report_section in (
      'aset',
      'aset_lancar',
      'aset_tetap',
      'kewajiban',
      'kewajiban_pendek',
      'kewajiban_panjang',
      'ekuitas',
      'pendapatan',
      'hpp',
      'beban_operasional',
      'pendapatan_lain',
      'beban_lain'
    )
  ),
  normal_balance text not null check (normal_balance in ('D', 'K')),
  is_header boolean not null default false,
  is_active boolean not null default true,
  is_system boolean not null default false,
  system_key text,
  description text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint accounts_owner_code_unique unique (owner_id, code)
);

create unique index if not exists accounts_owner_system_key_uidx
  on public.accounts (owner_id, system_key)
  where system_key is not null;

create index if not exists accounts_owner_parent_idx
  on public.accounts (owner_id, parent_id, code);

alter table public.accounts enable row level security;

revoke all on table public.accounts from anon;
grant select, insert, update on table public.accounts to authenticated;

drop policy if exists "accounts_select_authenticated" on public.accounts;
drop policy if exists "accounts_insert_authenticated" on public.accounts;
drop policy if exists "accounts_update_authenticated" on public.accounts;

create policy "accounts_select_authenticated"
  on public.accounts
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "accounts_insert_authenticated"
  on public.accounts
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create policy "accounts_update_authenticated"
  on public.accounts
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

-- Trigger updated_at otomatis
create or replace function public.accounts_set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_accounts_updated_at on public.accounts;
create trigger trg_accounts_updated_at
  before update on public.accounts
  for each row
  execute function public.accounts_set_updated_at();

-- Trigger validasi aturan COA
create or replace function public.accounts_validate_rules()
returns trigger
language plpgsql
as $$
declare
  v_first_char text;
  v_expected_type text;
  v_parent public.accounts%rowtype;
  v_has_children boolean;
  v_has_active_children boolean;
begin
  new.code := trim(coalesce(new.code, ''));
  new.name := trim(coalesce(new.name, ''));
  new.system_key := nullif(trim(coalesce(new.system_key, '')), '');
  new.description := coalesce(new.description, '');

  if new.code !~ '^[0-9]{4,6}$' then
    raise exception 'Kode akun harus berupa 4 sampai 6 digit angka.';
  end if;

  if new.name = '' then
    raise exception 'Nama akun wajib diisi.';
  end if;

  v_first_char := substr(new.code, 1, 1);
  v_expected_type := case v_first_char
    when '1' then 'aset'
    when '2' then 'kewajiban'
    when '3' then 'ekuitas'
    when '4' then 'pendapatan'
    when '5' then 'beban'
    when '6' then 'beban'
    when '7' then 'pendapatan'
    when '8' then 'beban'
    else null
  end;

  if v_expected_type is null then
    raise exception 'Digit pertama kode akun harus 1 sampai 8.';
  end if;

  if new.account_type <> v_expected_type then
    raise exception 'Kode akun diawali % harus bertipe %, bukan %.', v_first_char, v_expected_type, new.account_type;
  end if;

  if new.parent_id is not null then
    if new.parent_id = new.id then
      raise exception 'Akun tidak boleh menjadi induk bagi dirinya sendiri.';
    end if;

    select * into v_parent
    from public.accounts
    where id = new.parent_id;

    if not found or v_parent.owner_id <> new.owner_id then
      raise exception 'Akun induk tidak ditemukan.';
    end if;

    if not v_parent.is_header then
      raise exception 'Akun induk (%) harus berupa akun header.', v_parent.code;
    end if;

    if v_parent.account_type <> new.account_type then
      raise exception 'Tipe akun anak (%) harus sama dengan tipe induk (%).', new.account_type, v_parent.account_type;
    end if;
  end if;

  if tg_op = 'UPDATE' then
    if old.is_system then
      if not new.is_active then
        raise exception 'Akun sistem tidak boleh dinonaktifkan.';
      end if;

      if new.code <> old.code
        or new.account_type <> old.account_type
        or new.normal_balance <> old.normal_balance
        or new.is_header <> old.is_header
        or new.system_key is distinct from old.system_key
      then
        raise exception 'Akun sistem tidak boleh diubah kode, tipe, saldo normal, atau status header-nya.';
      end if;
    end if;

    if old.is_header and not new.is_header then
      select exists(
        select 1 from public.accounts where parent_id = old.id
      ) into v_has_children;

      if v_has_children then
        raise exception 'Akun header yang sudah memiliki akun anak tidak boleh diubah menjadi non-header.';
      end if;
    end if;

    if old.is_active and not new.is_active then
      select exists(
        select 1 from public.accounts where parent_id = old.id and is_active = true
      ) into v_has_active_children;

      if v_has_active_children then
        raise exception 'Akun tidak boleh dinonaktifkan karena masih memiliki akun anak yang aktif.';
      end if;
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_accounts_validate_rules on public.accounts;
create trigger trg_accounts_validate_rules
  before insert or update on public.accounts
  for each row
  execute function public.accounts_validate_rules();

-- Fungsi seed COA standar (idempotent, ON CONFLICT DO NOTHING)
create or replace function public.seed_default_coa_for_owner(p_owner_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_parent_id uuid;
begin
  if p_owner_id is null then
    return;
  end if;

  for v_row in
    select *
    from (
      values
        ('1000', 'ASET', null, 'aset', 'aset', 'D', true, null),
        ('1100', 'Aset Lancar', '1000', 'aset', 'aset_lancar', 'D', true, null),
        ('1110', 'Kas dan Setara Kas', '1100', 'aset', 'aset_lancar', 'D', true, null),
        ('1111', 'Kas Kasir', '1110', 'aset', 'aset_lancar', 'D', false, 'cash_register'),
        ('1112', 'Kas Kecil', '1110', 'aset', 'aset_lancar', 'D', false, 'petty_cash'),
        ('1121', 'Bank Utama', '1110', 'aset', 'aset_lancar', 'D', false, null),
        ('1122', 'Bank Lainnya', '1110', 'aset', 'aset_lancar', 'D', false, null),
        ('1123', 'Saldo QRIS dan Dompet Digital', '1110', 'aset', 'aset_lancar', 'D', false, null),
        ('1200', 'Piutang', '1100', 'aset', 'aset_lancar', 'D', true, null),
        ('1210', 'Piutang Usaha', '1200', 'aset', 'aset_lancar', 'D', false, 'ar'),
        ('1220', 'Piutang Karyawan', '1200', 'aset', 'aset_lancar', 'D', false, null),
        ('1230', 'Piutang Lain-lain', '1200', 'aset', 'aset_lancar', 'D', false, null),
        ('1300', 'Persediaan', '1100', 'aset', 'aset_lancar', 'D', true, null),
        ('1310', 'Persediaan Barang Dagang', '1300', 'aset', 'aset_lancar', 'D', false, 'inventory'),
        ('1320', 'Persediaan Perlengkapan', '1300', 'aset', 'aset_lancar', 'D', false, null),
        ('1400', 'Pajak Dibayar Dimuka', '1100', 'aset', 'aset_lancar', 'D', true, null),
        ('1410', 'PPN Masukan', '1400', 'aset', 'aset_lancar', 'D', false, 'ppn_input'),
        ('1420', 'Pajak Dibayar Dimuka Lainnya', '1400', 'aset', 'aset_lancar', 'D', false, null),
        ('1500', 'Biaya Dibayar Dimuka dan Uang Muka', '1100', 'aset', 'aset_lancar', 'D', true, null),
        ('1510', 'Biaya Dibayar Dimuka', '1500', 'aset', 'aset_lancar', 'D', false, null),
        ('1520', 'Uang Muka Pembelian', '1500', 'aset', 'aset_lancar', 'D', false, null),
        ('1600', 'Aset Tetap', '1000', 'aset', 'aset_tetap', 'D', true, null),
        ('1610', 'Tanah', '1600', 'aset', 'aset_tetap', 'D', false, null),
        ('1620', 'Bangunan', '1600', 'aset', 'aset_tetap', 'D', false, null),
        ('1630', 'Peralatan Toko', '1600', 'aset', 'aset_tetap', 'D', false, null),
        ('1640', 'Kendaraan', '1600', 'aset', 'aset_tetap', 'D', false, null),
        ('1650', 'Komputer dan Peralatan Kantor', '1600', 'aset', 'aset_tetap', 'D', false, null),
        ('1691', 'Akumulasi Penyusutan Bangunan', '1600', 'aset', 'aset_tetap', 'K', false, null),
        ('1692', 'Akumulasi Penyusutan Peralatan Toko', '1600', 'aset', 'aset_tetap', 'K', false, null),
        ('1693', 'Akumulasi Penyusutan Kendaraan', '1600', 'aset', 'aset_tetap', 'K', false, null),
        ('1694', 'Akumulasi Penyusutan Komputer dan Peralatan Kantor', '1600', 'aset', 'aset_tetap', 'K', false, null),
        ('2000', 'KEWAJIBAN', null, 'kewajiban', 'kewajiban', 'K', true, null),
        ('2100', 'Kewajiban Jangka Pendek', '2000', 'kewajiban', 'kewajiban_pendek', 'K', true, null),
        ('2110', 'Hutang Usaha', '2100', 'kewajiban', 'kewajiban_pendek', 'K', false, 'ap'),
        ('2120', 'Hutang Gaji dan Upah', '2100', 'kewajiban', 'kewajiban_pendek', 'K', false, null),
        ('2130', 'Hutang Pajak', '2100', 'kewajiban', 'kewajiban_pendek', 'K', true, null),
        ('2131', 'PPN Keluaran', '2130', 'kewajiban', 'kewajiban_pendek', 'K', false, 'ppn_output'),
        ('2132', 'Hutang Pajak Penghasilan', '2130', 'kewajiban', 'kewajiban_pendek', 'K', false, null),
        ('2140', 'Pendapatan Diterima Dimuka', '2100', 'kewajiban', 'kewajiban_pendek', 'K', false, null),
        ('2150', 'Hutang Lain-lain', '2100', 'kewajiban', 'kewajiban_pendek', 'K', false, null),
        ('2200', 'Kewajiban Jangka Panjang', '2000', 'kewajiban', 'kewajiban_panjang', 'K', true, null),
        ('2210', 'Hutang Bank', '2200', 'kewajiban', 'kewajiban_panjang', 'K', false, null),
        ('2220', 'Hutang kepada Pemilik', '2200', 'kewajiban', 'kewajiban_panjang', 'K', false, null),
        ('3000', 'EKUITAS', null, 'ekuitas', 'ekuitas', 'K', true, null),
        ('3100', 'Modal Pemilik', '3000', 'ekuitas', 'ekuitas', 'K', false, 'owner_capital'),
        ('3200', 'Prive (Penarikan Pemilik)', '3000', 'ekuitas', 'ekuitas', 'D', false, 'owner_drawing'),
        ('3300', 'Laba Ditahan', '3000', 'ekuitas', 'ekuitas', 'K', false, 'retained_earnings'),
        ('3400', 'Laba (Rugi) Tahun Berjalan', '3000', 'ekuitas', 'ekuitas', 'K', false, 'current_earnings'),
        ('3900', 'Ekuitas Saldo Awal', '3000', 'ekuitas', 'ekuitas', 'K', false, 'opening_balance_equity'),
        ('4000', 'PENDAPATAN', null, 'pendapatan', 'pendapatan', 'K', true, null),
        ('4100', 'Penjualan', '4000', 'pendapatan', 'pendapatan', 'K', true, null),
        ('4110', 'Penjualan Barang Dagang', '4100', 'pendapatan', 'pendapatan', 'K', false, 'sales'),
        ('4120', 'Retur Penjualan', '4100', 'pendapatan', 'pendapatan', 'D', false, 'sales_return'),
        ('4130', 'Potongan Penjualan', '4100', 'pendapatan', 'pendapatan', 'D', false, 'sales_discount'),
        ('5000', 'HARGA POKOK PENJUALAN', null, 'beban', 'hpp', 'D', true, null),
        ('5100', 'Harga Pokok Penjualan', '5000', 'beban', 'hpp', 'D', true, null),
        ('5110', 'HPP Barang Dagang', '5100', 'beban', 'hpp', 'D', false, 'cogs'),
        ('5120', 'Selisih Persediaan (Stok Opname)', '5100', 'beban', 'hpp', 'D', false, 'stock_adjustment'),
        ('5130', 'Barang Rusak dan Kedaluwarsa', '5100', 'beban', 'hpp', 'D', false, 'stock_damage'),
        ('6000', 'BEBAN OPERASIONAL', null, 'beban', 'beban_operasional', 'D', true, null),
        ('6100', 'Beban Penjualan', '6000', 'beban', 'beban_operasional', 'D', true, null),
        ('6110', 'Beban Kemasan dan Plastik', '6100', 'beban', 'beban_operasional', 'D', false, null),
        ('6120', 'Beban Promosi dan Iklan', '6100', 'beban', 'beban_operasional', 'D', false, null),
        ('6130', 'Beban Pengiriman', '6100', 'beban', 'beban_operasional', 'D', false, null),
        ('6200', 'Beban Umum dan Administrasi', '6000', 'beban', 'beban_operasional', 'D', true, null),
        ('6210', 'Beban Gaji dan Upah', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('6220', 'Beban Listrik, Air, dan Internet', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('6230', 'Beban Sewa', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('6240', 'Beban ATK dan Perlengkapan', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('6250', 'Beban Perbaikan dan Pemeliharaan', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('6260', 'Beban Penyusutan', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('6270', 'Beban Administrasi Bank dan QRIS', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('6280', 'Beban Iuran dan Retribusi', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('6290', 'Beban Operasional Lainnya', '6200', 'beban', 'beban_operasional', 'D', false, null),
        ('7000', 'PENDAPATAN LAIN-LAIN', null, 'pendapatan', 'pendapatan_lain', 'K', true, null),
        ('7100', 'Pendapatan Bunga dan Jasa Giro', '7000', 'pendapatan', 'pendapatan_lain', 'K', false, null),
        ('7200', 'Selisih Kas Lebih', '7000', 'pendapatan', 'pendapatan_lain', 'K', false, 'cash_over'),
        ('7300', 'Pendapatan Lain-lain', '7000', 'pendapatan', 'pendapatan_lain', 'K', false, null),
        ('8000', 'BEBAN LAIN-LAIN', null, 'beban', 'beban_lain', 'D', true, null),
        ('8100', 'Beban Bunga', '8000', 'beban', 'beban_lain', 'D', false, null),
        ('8200', 'Selisih Kas Kurang', '8000', 'beban', 'beban_lain', 'D', false, 'cash_short'),
        ('8300', 'Beban Pajak Penghasilan Final', '8000', 'beban', 'beban_lain', 'D', false, null),
        ('8400', 'Beban Lain-lain', '8000', 'beban', 'beban_lain', 'D', false, null)
    ) as t(code, name, parent_code, account_type, report_section, normal_balance, is_header, system_key)
  loop
    v_parent_id := null;
    if v_row.parent_code is not null then
      select id into v_parent_id
      from public.accounts
      where owner_id = p_owner_id and code = v_row.parent_code;
    end if;

    insert into public.accounts (
      owner_id,
      code,
      name,
      parent_id,
      account_type,
      report_section,
      normal_balance,
      is_header,
      is_active,
      is_system,
      system_key,
      description
    )
    values (
      p_owner_id,
      v_row.code,
      v_row.name,
      v_parent_id,
      v_row.account_type,
      v_row.report_section,
      v_row.normal_balance,
      v_row.is_header,
      true,
      v_row.system_key is not null,
      v_row.system_key,
      ''
    )
    on conflict (owner_id, code) do nothing;
  end loop;
end;
$$;

-- RPC untuk memastikan user/outlet baru memiliki COA standar
create or replace function public.ensure_default_coa()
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

  if not exists (select 1 from public.accounts where owner_id = v_user_id) then
    perform public.seed_default_coa_for_owner(v_user_id);
  end if;
end;
$$;

revoke all on function public.seed_default_coa_for_owner(uuid) from public;
revoke all on function public.ensure_default_coa() from public;
grant execute on function public.ensure_default_coa() to authenticated;

-- Seed untuk semua user yang sudah terdaftar saat migration dijalankan
do $$
declare
  v_user record;
begin
  for v_user in select id from auth.users
  loop
    perform public.seed_default_coa_for_owner(v_user.id);
  end loop;
end $$;

-- Tambahkan akses menu /coa untuk role admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/coa')
where role_type = 'admin'
  and not ('/coa' = any(allowed_menus));

