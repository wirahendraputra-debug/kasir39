-- Pemisahan Role Akses (app_roles) dan User Akses (app_users)
-- Satu Role bisa dipakai banyak User; satu User hanya memiliki satu Role dan login memakai PIN.

create table if not exists public.app_users (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  name text not null,
  pin_code text not null default '123456',
  role_id uuid not null references public.app_roles(id) on delete restrict,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists app_users_owner_name_unique_idx
  on public.app_users (owner_id, lower(trim(name)));

create index if not exists app_users_owner_role_idx
  on public.app_users (owner_id, role_id);

alter table public.app_users enable row level security;

revoke all on table public.app_users from anon;
grant select, insert, update on table public.app_users to authenticated;

drop policy if exists "app_users_select_authenticated" on public.app_users;
drop policy if exists "app_users_insert_authenticated" on public.app_users;
drop policy if exists "app_users_update_authenticated" on public.app_users;

create policy "app_users_select_authenticated"
  on public.app_users
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "app_users_insert_authenticated"
  on public.app_users
  for insert
  to authenticated
  with check (
    auth.uid() = owner_id
    and exists (
      select 1 from public.app_roles r
      where r.id = role_id and r.owner_id = auth.uid()
    )
  );

create policy "app_users_update_authenticated"
  on public.app_users
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (
    auth.uid() = owner_id
    and exists (
      select 1 from public.app_roles r
      where r.id = role_id and r.owner_id = auth.uid()
    )
  );

-- Trigger updated_at
create or replace function public.set_app_users_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists trg_app_users_updated_at on public.app_users;
create trigger trg_app_users_updated_at
  before update on public.app_users
  for each row
  execute function public.set_app_users_updated_at();

-- Migrasi idempotent: setiap role yang belum punya user dibuatkan 1 user default
-- dengan nama & PIN yang sama agar akun lama langsung bisa masuk.
insert into public.app_users (owner_id, name, pin_code, role_id, is_active)
select
  r.owner_id,
  r.name,
  coalesce(nullif(trim(r.pin_code), ''), '123456'),
  r.id,
  r.is_active
from public.app_roles r
where r.owner_id is not null
  and not exists (
    select 1 from public.app_users u
    where u.owner_id = r.owner_id
      and (u.role_id = r.id or lower(trim(u.name)) = lower(trim(r.name)))
  )
on conflict do nothing;

-- Perbarui ensure_outlet_defaults agar otomatis membuat user default jika belum ada
create or replace function public.ensure_outlet_defaults()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_admin_role_id uuid;
  v_cashier_role_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if not exists (select 1 from public.app_roles where owner_id = v_user_id) then
    insert into public.app_roles (owner_id, name, role_type, pin_code, allowed_menus, can_void_sale)
    values
      (
        v_user_id,
        'Admin',
        'admin',
        '123456',
        array[
          '/', '/kategori', '/produk', '/satuan', '/supplier', '/barang-masuk',
          '/hutang', '/bayar-hutang', '/riwayat-pembayaran',
          '/coa', '/pengaturan-akuntansi', '/jurnal-umum', '/jurnal-manual',
          '/buku-besar', '/kas-bank', '/nilai-persediaan', '/saldo-awal',
          '/posting-ulang', '/pemeriksaan-akuntansi', '/laporan-keuangan', '/tutup-buku',
          '/stok', '/laporan', '/riwayat', '/role-akses', '/profil-outlet', '/pengaturan'
        ],
        true
      ),
      (
        v_user_id,
        'Kasir',
        'cashier',
        '123456',
        array['/', '/riwayat'],
        false
      )
    on conflict do nothing;
  end if;

  if not exists (select 1 from public.app_users where owner_id = v_user_id) then
    select id into v_admin_role_id
    from public.app_roles
    where owner_id = v_user_id and role_type = 'admin'
    order by created_at asc
    limit 1;

    select id into v_cashier_role_id
    from public.app_roles
    where owner_id = v_user_id and role_type = 'cashier'
    order by created_at asc
    limit 1;

    if v_admin_role_id is not null then
      insert into public.app_users (owner_id, name, pin_code, role_id, is_active)
      values (v_user_id, 'Admin', '123456', v_admin_role_id, true)
      on conflict do nothing;
    end if;

    if v_cashier_role_id is not null then
      insert into public.app_users (owner_id, name, pin_code, role_id, is_active)
      values (v_user_id, 'Kasir', '123456', v_cashier_role_id, true)
      on conflict do nothing;
    end if;
  end if;

  if not exists (select 1 from public.outlet_profiles where owner_id = v_user_id) then
    insert into public.outlet_profiles (owner_id, name, address, phone, logo_url)
    values (v_user_id, 'Kasir Warung', '', '', '')
    on conflict do nothing;
  end if;
end;
$$;

grant execute on function public.ensure_outlet_defaults() to authenticated;

-- RPC verifikasi PIN User Akses (1 user = 1 role)
create or replace function public.verify_user_pin(
  p_user_id uuid,
  p_pin text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner_id uuid := auth.uid();
  v_app_user public.app_users%rowtype;
  v_role public.app_roles%rowtype;
begin
  if v_owner_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_user_id is null then
    raise exception 'User wajib dipilih.';
  end if;

  select * into v_app_user
  from public.app_users
  where id = p_user_id
    and owner_id = v_owner_id
    and is_active = true;

  if not found then
    raise exception 'User tidak ditemukan atau sudah nonaktif.';
  end if;

  select * into v_role
  from public.app_roles
  where id = v_app_user.role_id
    and owner_id = v_owner_id
    and is_active = true;

  if not found then
    raise exception 'Role milik user ini sedang nonaktif atau tidak ditemukan.';
  end if;

  if trim(coalesce(p_pin, '')) <> v_app_user.pin_code then
    raise exception 'PIN salah.';
  end if;

  return jsonb_build_object(
    'user_id', v_app_user.id,
    'user_name', v_app_user.name,
    'id', v_role.id,
    'name', v_role.name,
    'role_type', v_role.role_type,
    'allowed_menus', v_role.allowed_menus,
    'can_void_sale', coalesce(v_role.can_void_sale, false)
  );
end;
$$;

revoke all on function public.verify_user_pin(uuid, text) from public;
grant execute on function public.verify_user_pin(uuid, text) to authenticated;

-- Perbarui verify_admin_pin agar mengecek PIN dari app_users yang rolenya punya hak admin/void
create or replace function public.verify_admin_pin(
  p_pin text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_clean_pin text := trim(coalesce(p_pin, ''));
  v_exists boolean;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  select exists (
    select 1
    from public.app_users u
    join public.app_roles r on r.id = u.role_id
    where u.owner_id = v_user_id
      and u.is_active = true
      and r.owner_id = v_user_id
      and r.is_active = true
      and (r.role_type = 'admin' or coalesce(r.can_void_sale, false) = true)
      and u.pin_code = v_clean_pin
  ) into v_exists;

  if not v_exists then
    raise exception 'PIN Admin salah.';
  end if;

  return true;
end;
$$;

revoke all on function public.verify_admin_pin(text) from public;
grant execute on function public.verify_admin_pin(text) to authenticated;

