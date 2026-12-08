create or replace function public.adjust_stock(
  p_product_id uuid,
  p_new_stock numeric(12, 2),
  p_note text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_current_stock numeric(12, 2);
  v_diff numeric(12, 2);
  v_clean_note text;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_product_id is null then
    raise exception 'Produk wajib dipilih.';
  end if;

  if p_new_stock is null or p_new_stock < 0 then
    raise exception 'Stok baru tidak boleh negatif.';
  end if;

  v_clean_note := trim(coalesce(p_note, ''));
  if v_clean_note = '' then
    raise exception 'Alasan penyesuaian stok wajib diisi.';
  end if;

  select stock into v_current_stock
  from public.products
  where id = p_product_id
  for update;

  if not found then
    raise exception 'Produk tidak ditemukan.';
  end if;

  v_diff := p_new_stock - v_current_stock;

  if v_diff = 0 then
    return jsonb_build_object(
      'changed', false,
      'diff', 0,
      'stock', v_current_stock
    );
  end if;

  insert into public.stock_movements (product_id, type, qty, ref_id, note, created_by)
  values (
    p_product_id,
    'adjustment',
    v_diff,
    null,
    v_clean_note,
    v_user_id
  );

  update public.products
  set stock = p_new_stock
  where id = p_product_id;

  return jsonb_build_object(
    'changed', true,
    'diff', v_diff,
    'stock', p_new_stock
  );
end;
$$;

revoke all on function public.adjust_stock(uuid, numeric, text) from public;
grant execute on function public.adjust_stock(uuid, numeric, text) to authenticated;

