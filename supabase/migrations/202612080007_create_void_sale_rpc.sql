alter table public.sales
  add column if not exists void_reason text not null default '',
  add column if not exists voided_at timestamptz;

create or replace function public.void_sale(
  p_sale_id uuid,
  p_reason text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_sale public.sales%rowtype;
  v_item record;
  v_reason text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_sale_id is null then
    raise exception 'ID transaksi wajib diisi.';
  end if;

  select * into v_sale
  from public.sales
  where id = p_sale_id
  for update;

  if not found then
    raise exception 'Transaksi tidak ditemukan.';
  end if;

  if v_sale.status = 'void' then
    raise exception 'Transaksi ini sudah dibatalkan sebelumnya.';
  end if;

  v_reason := trim(coalesce(p_reason, ''));

  for v_item in
    select product_id, qty
    from public.sale_items
    where sale_id = p_sale_id
  loop
    insert into public.stock_movements (product_id, type, qty, ref_id, note, created_by)
    values (
      v_item.product_id,
      'adjustment',
      v_item.qty,
      p_sale_id,
      case
        when v_reason <> '' then 'Batal ' || v_sale.number || ': ' || v_reason
        else 'Batal ' || v_sale.number
      end,
      v_user_id
    );

    update public.products
    set stock = stock + v_item.qty
    where id = v_item.product_id;
  end loop;

  update public.sales
  set
    status = 'void',
    void_reason = v_reason,
    voided_at = now()
  where id = p_sale_id;

  return jsonb_build_object(
    'sale_id', p_sale_id,
    'number', v_sale.number,
    'status', 'void'
  );
end;
$$;

revoke all on function public.void_sale(uuid, text) from public;
grant execute on function public.void_sale(uuid, text) to authenticated;

