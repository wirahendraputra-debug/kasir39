drop function if exists public.void_sale_item(uuid, uuid, text);

create or replace function public.void_sale_item(
  p_sale_id uuid,
  p_sale_item_id uuid,
  p_qty numeric(12, 2) default null,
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
  v_item public.sale_items%rowtype;
  v_product_name text;
  v_remaining_count integer;
  v_remove_qty numeric(12, 2);
  v_new_total numeric(14, 2);
  v_new_change numeric(14, 2);
  v_reason text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_sale_id is null or p_sale_item_id is null then
    raise exception 'ID transaksi dan item wajib diisi.';
  end if;

  select * into v_sale
  from public.sales
  where id = p_sale_id
  for update;

  if not found then
    raise exception 'Transaksi tidak ditemukan.';
  end if;

  if v_sale.status = 'void' then
    raise exception 'Transaksi sudah dibatalkan, item tidak dapat dihapus.';
  end if;

  select * into v_item
  from public.sale_items
  where id = p_sale_item_id and sale_id = p_sale_id
  for update;

  if not found then
    raise exception 'Item transaksi tidak ditemukan.';
  end if;

  if p_qty is not null and p_qty <= 0 then
    raise exception 'Jumlah yang dihapus harus lebih dari 0.';
  end if;

  if p_qty is null or p_qty >= v_item.qty then
    v_remove_qty := v_item.qty;
  else
    v_remove_qty := p_qty;
  end if;

  select name into v_product_name
  from public.products
  where id = v_item.product_id;

  select count(*) into v_remaining_count
  from public.sale_items
  where sale_id = p_sale_id;

  v_reason := trim(coalesce(p_reason, ''));

  -- Kembalikan stok sesuai qty yang dihapus
  insert into public.stock_movements (product_id, type, qty, ref_id, note, created_by)
  values (
    v_item.product_id,
    'adjustment',
    v_remove_qty,
    p_sale_id,
    'Hapus ' || v_remove_qty || ' ' || coalesce(v_product_name, 'item') || ' dari ' || v_sale.number,
    v_user_id
  );

  update public.products
  set stock = stock + v_remove_qty
  where id = v_item.product_id;

  if v_remove_qty >= v_item.qty then
    if v_remaining_count <= 1 then
      update public.sales
      set
        status = 'void',
        void_reason = case when v_reason <> '' then v_reason else 'Semua item dihapus' end,
        voided_at = now()
      where id = p_sale_id;

      return jsonb_build_object(
        'sale_id', p_sale_id,
        'status', 'void',
        'total', v_sale.total
      );
    end if;

    delete from public.sale_items
    where id = p_sale_item_id;
  else
    update public.sale_items
    set qty = qty - v_remove_qty
    where id = p_sale_item_id;
  end if;

  select coalesce(sum(round(qty * price, 2)), 0) into v_new_total
  from public.sale_items
  where sale_id = p_sale_id;

  v_new_change := greatest(0, v_sale.paid - v_new_total);

  update public.sales
  set
    total = v_new_total,
    change = v_new_change
  where id = p_sale_id;

  return jsonb_build_object(
    'sale_id', p_sale_id,
    'status', 'completed',
    'total', v_new_total,
    'change', v_new_change
  );
end;
$$;

revoke all on function public.void_sale_item(uuid, uuid, numeric, text) from public;
grant execute on function public.void_sale_item(uuid, uuid, numeric, text) to authenticated;
