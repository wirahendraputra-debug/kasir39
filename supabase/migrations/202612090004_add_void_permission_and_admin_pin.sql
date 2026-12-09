alter table public.app_roles
  add column if not exists can_void_sale boolean not null default false;

update public.app_roles
set can_void_sale = true
where role_type = 'admin';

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
    'allowed_menus', v_role.allowed_menus,
    'can_void_sale', (v_role.role_type = 'admin' or v_role.can_void_sale)
  );
end;
$$;

create or replace function public.verify_admin_pin(
  p_pin text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_exists boolean;
begin
  if auth.uid() is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  select exists (
    select 1
    from public.app_roles
    where is_active = true
      and (role_type = 'admin' or can_void_sale = true)
      and pin_code = trim(coalesce(p_pin, ''))
  ) into v_exists;

  if not v_exists then
    raise exception 'PIN Admin salah.';
  end if;

  return true;
end;
$$;

revoke all on function public.verify_admin_pin(text) from public;
grant execute on function public.verify_admin_pin(text) to authenticated;

