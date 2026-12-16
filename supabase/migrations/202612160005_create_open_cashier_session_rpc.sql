create or replace function public.open_cashier_session(
  p_transaction_date date default (now() at time zone 'Asia/Makassar')::date,
  p_opening_cash numeric(14, 2) default 0
)
returns public.cashier_sessions
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_tx_date date;
  v_opening numeric(14, 2);
  v_session public.cashier_sessions%rowtype;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  v_tx_date := coalesce(p_transaction_date, (now() at time zone 'Asia/Makassar')::date);
  v_opening := coalesce(p_opening_cash, 0);

  if v_opening < 0 then
    raise exception 'Modal awal kasir tidak boleh negatif.';
  end if;

  -- Jika user masih punya sesi open, kembalikan sesi yang aktif
  select * into v_session
  from public.cashier_sessions
  where user_id = v_user_id
    and status = 'open'
  order by opened_at desc
  limit 1;

  if found then
    return v_session;
  end if;

  insert into public.cashier_sessions (
    user_id,
    transaction_date,
    opening_cash,
    status
  )
  values (
    v_user_id,
    v_tx_date,
    v_opening,
    'open'
  )
  returning * into v_session;

  return v_session;
end;
$$;

revoke all on function public.open_cashier_session(date, numeric) from public;
grant execute on function public.open_cashier_session(date, numeric) to authenticated;

notify pgrst, 'reload schema';

