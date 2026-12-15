-- Tes SQL Step 23: Laporan Keuangan (dijalankan dalam transaksi ROLLBACK agar data bersih)
-- Jalankan di Supabase SQL Editor atau psql.

begin;

do $$
declare
  v_user_id uuid;
  v_tb jsonb;
  v_is jsonb;
  v_bs_before jsonb;
  v_bs_after jsonb;
  v_cf jsonb;
  v_cash_id uuid;
  v_sales_id uuid;
  v_cogs_id uuid;
  v_inv_id uuid;
  v_exp_id uuid;
  v_cap_id uuid;
  v_net_profit numeric(16, 2);
  v_equity_change numeric(16, 2);
begin
  select id into v_user_id from auth.users limit 1;
  if v_user_id is null then
    raise exception 'Tidak ada user di auth.users untuk pengujian.';
  end if;

  perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  perform public.ensure_accounting_setup();
  perform public.save_accounting_start_date('2026-12-01');

  select id into v_cash_id from public.accounts where owner_id = v_user_id and code = '1111';
  select id into v_inv_id from public.accounts where owner_id = v_user_id and code = '1310';
  select id into v_cap_id from public.accounts where owner_id = v_user_id and code = '3100';
  select id into v_sales_id from public.accounts where owner_id = v_user_id and code = '4110';
  select id into v_cogs_id from public.accounts where owner_id = v_user_id and code = '5110';
  select id into v_exp_id from public.accounts where owner_id = v_user_id and code = '6220';

  -- Modal awal sebelum transaksi operasional
  perform public.post_journal(
    '2026-12-01',
    'Modal awal tes step 23',
    'manual',
    '',
    jsonb_build_array(
      jsonb_build_object('account_id', v_cash_id, 'debit', 1000000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_inv_id, 'debit', 500000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_cap_id, 'debit', 0, 'credit', 1500000, 'memo', '')
    ),
    false,
    null
  );

  v_bs_before := public.get_balance_sheet('2026-12-01');

  -- Penjualan & HPP + Beban Operasional pada 2026-12-10
  perform public.post_journal(
    '2026-12-10',
    'Penjualan tes step 23',
    'manual',
    '',
    jsonb_build_array(
      jsonb_build_object('account_id', v_cash_id, 'debit', 300000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_sales_id, 'debit', 0, 'credit', 300000, 'memo', ''),
      jsonb_build_object('account_id', v_cogs_id, 'debit', 200000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_inv_id, 'debit', 0, 'credit', 200000, 'memo', '')
    ),
    false,
    null
  );

  perform public.post_journal(
    '2026-12-10',
    'Beban listrik tes step 23',
    'manual',
    '',
    jsonb_build_array(
      jsonb_build_object('account_id', v_exp_id, 'debit', 40000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_cash_id, 'debit', 0, 'credit', 40000, 'memo', '')
    ),
    false,
    null
  );

  -- 1. Neraca Saldo seimbang
  v_tb := public.get_trial_balance('2026-12-01', '2026-12-31');
  if (v_tb -> 'totals' ->> 'closing_debit')::numeric <> (v_tb -> 'totals' ->> 'closing_credit')::numeric then
    raise exception 'Neraca Saldo tidak seimbang: %', v_tb -> 'totals';
  end if;

  -- 2. Neraca seimbang
  v_bs_after := public.get_balance_sheet('2026-12-31');
  if (v_bs_after ->> 'diff')::numeric <> 0 then
    raise exception 'Neraca tidak seimbang: selisih = %', v_bs_after ->> 'diff';
  end if;

  -- 3. Laba bersih Laba Rugi = perubahan ekuitas (dari 2026-12-01 ke 2026-12-31)
  v_is := public.get_income_statement('2026-12-02', '2026-12-31', null, null);
  v_net_profit := (v_is ->> 'net_profit')::numeric;
  v_equity_change := (v_bs_after ->> 'total_equity')::numeric - (v_bs_before ->> 'total_equity')::numeric;

  if v_net_profit <> v_equity_change then
    raise exception 'Laba bersih (%) != perubahan ekuitas (%)', v_net_profit, v_equity_change;
  end if;

  -- 4. Saldo akhir Arus Kas = jumlah saldo kas dan bank
  v_cf := public.get_cash_flow_statement('2026-12-01', '2026-12-31');
  if (v_cf ->> 'diff')::numeric <> 0 then
    raise exception 'Saldo akhir arus kas != saldo kas dan bank: selisih = %', v_cf ->> 'diff';
  end if;

  raise notice 'TES STEP 23 BERHASIL! Laba Bersih = %, Saldo Akhir Kas = %',
    v_net_profit, v_cf ->> 'closing_balance';
end $$;

rollback;

