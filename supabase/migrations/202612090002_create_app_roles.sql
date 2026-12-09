create table if not exists public.app_roles (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  role_type text not null default 'cashier' check (role_type in ('admin', 'cashier')),
  pin_code text not null default '123456',
  allowed_menus text[] not null default array['/'],
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create unique index if not exists app_roles_name_unique_idx
  on public.app_roles (lower(trim(name)));

alter table public.app_roles enable row level security;

revoke all on table public.app_roles from anon;
grant select, insert, update on table public.app_roles to authenticated;

create policy "app_roles_select_authenticated"
  on public.app_roles
  for select
  to authenticated
  using (true);

create policy "app_roles_insert_authenticated"
  on public.app_roles
  for insert
  to authenticated
  with check (true);

create policy "app_roles_update_authenticated"
  on public.app_roles
  for update
  to authenticated
  using (true)
  with check (true);

-- Seed default role: Admin (PIN 123456) & Kasir (PIN 123456)
insert into public.app_roles (name, role_type, pin_code, allowed_menus)
values
  (
    'Admin',
    'admin',
    '123456',
    array['/', '/kategori', '/produk', '/satuan', '/supplier', '/barang-masuk', '/stok', '/laporan', '/riwayat', '/role-akses']
  ),
  (
    'Kasir',
    'cashier',
    '123456',
    array['/', '/riwayat']
  )
on conflict do nothing;

create or replace function public.verify_role_pin(
  p_role_id uuid,
  p_pin text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role public.app_roles%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_role_id is null then
    raise exception 'Role wajib dipilih.';
  end if;

  select * into v_role
  from public.app_roles
  where id = p_role_id and is_active = true;

  if not found then
    raise exception 'Role tidak ditemukan atau sudah nonaktif.';
  end if;

  if trim(coalesce(p_pin, '')) <> v_role.pin_code then
    raise exception 'PIN salah.';
  end if;

  return jsonb_build_object(
    'id', v_role.id,
    'name', v_role.name,
    'role_type', v_role.role_type,
    'allowed_menus', v_role.allowed_menus
  );
end;
$$;

revoke all on function public.verify_role_pin(uuid, text) from public;
grant execute on function public.verify_role_pin(uuid, text) to authenticated;

