-- Tes SQL Step 24: Tutup Buku Bulanan dan Tahunan (dijalankan dalam transaksi ROLLBACK agar data bersih)
-- Jalankan di Supabase SQL Editor atau psql.

begin;

do $$
declare
  v_user_id uuid;
  v_p11_id uuid;
  v_sale_id uuid;
  v_cash_id uuid;
  v_sales_id uuid;
  v_cogs_id uuid;
  v_inv_id uuid;
  v_exp_id uuid;
  v_prive_id uuid;
  v_cap_id uuid;
  v_failed boolean;
  v_close_year_res jsonb;
  v_nonzero_4_to_8 integer;
  v_bs jsonb;
  v_is_before jsonb;
  v_is_after jsonb;
begin
  select id into v_user_id from auth.users limit 1;
  if v_user_id is null then
    raise exception 'Tidak ada user di auth.users untuk pengujian.';
  end if;

  perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  perform public.ensure_accounting_setup();
  perform public.save_accounting_start_date('2026-11-01');

  select id into v_cash_id from public.accounts where owner_id = v_user_id and code = '1111';
  select id into v_inv_id from public.accounts where owner_id = v_user_id and code = '1310';
  select id into v_cap_id from public.accounts where owner_id = v_user_id and code = '3100';
  select id into v_prive_id from public.accounts where owner_id = v_user_id and code = '3200';
  select id into v_sales_id from public.accounts where owner_id = v_user_id and code = '4110';
  select id into v_cogs_id from public.accounts where owner_id = v_user_id and code = '5110';
  select id into v_exp_id from public.accounts where owner_id = v_user_id and code = '6220';

  -- Pastikan periode Nov & Des 2026 ada
  perform public.ensure_period('2026-11-01');
  perform public.ensure_period('2026-12-01');

  select id into v_p11_id
  from public.accounting_periods
  where owner_id = v_user_id and year = 2026 and month = 11;

  -- Buat transaksi penjualan agar sinkron dengan Pemeriksaan Akuntansi (sales)
  insert into public.sales (
    owner_id, number, total, paid, change, status, request_id, created_by, transaction_date, payment_method_code
  )
  values (
    v_user_id, 'TRX-TST-S24-001', 200000, 200000, 0, 'completed', gen_random_uuid(), v_user_id, '2026-11-10', 'tunai'
  )
  returning id into v_sale_id;

  -- Posting transaksi di bulan Nov 2026
  perform public.post_journal(
    '2026-11-10',
    'Modal, Beban & Prive Nov',
    'manual',
    '',
    jsonb_build_array(
      jsonb_build_object('account_id', v_cash_id, 'debit', 500000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_cap_id, 'debit', 0, 'credit', 500000, 'memo', ''),
      jsonb_build_object('account_id', v_exp_id, 'debit', 50000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_cash_id, 'debit', 0, 'credit', 50000, 'memo', ''),
      jsonb_build_object('account_id', v_prive_id, 'debit', 25000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_cash_id, 'debit', 0, 'credit', 25000, 'memo', '')
    ),
    false,
    null
  );

  perform public.post_journal(
    '2026-11-10',
    'Penjualan Nov',
    'sale',
    v_sale_id::text,
    jsonb_build_array(
      jsonb_build_object('account_id', v_cash_id, 'debit', 200000, 'credit', 0, 'memo', ''),
      jsonb_build_object('account_id', v_sales_id, 'debit', 0, 'credit', 200000, 'memo', '')
    ),
    false,
    null
  );

  v_is_before := public.get_income_statement('2026-11-01', '2026-12-31', null, null);

  -- 1. Tutup bulan 11
  perform public.close_period(v_p11_id);

  -- 2. Posting ke bulan 11 ditolak
  v_failed := false;
  begin
    perform public.create_manual_journal(
      '2026-11-15',
      'Seharusnya ditolak karena sudah ditutup',
      jsonb_build_array(
        jsonb_build_object('account_id', v_exp_id, 'debit', 10000, 'credit', 0, 'memo', ''),
        jsonb_build_object('account_id', v_cash_id, 'debit', 0, 'credit', 10000, 'memo', '')
      )
    );
  exception when others then
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'Posting manual ke periode tertutup seharusnya ditolak.';
  end if;

  -- 3. Reopen & tutup kembali bulan 11
  perform public.reopen_period(v_p11_id, 'Tes buka kembali periode');
  perform public.close_period(v_p11_id);

  -- 4. Tutup tahun 2026 -> semua akun golongan 4..8 menjadi 0 dan neraca tetap seimbang
  v_close_year_res := public.close_year(2026);

  select count(*) into v_nonzero_4_to_8
  from (
    select a.id, coalesce(sum(jl.credit - jl.debit), 0) as bal
    from public.accounts a
    join public.journal_lines jl on jl.account_id = a.id and jl.owner_id = v_user_id
    join public.journals j on j.id = jl.journal_id and j.owner_id = v_user_id
    where a.owner_id = v_user_id
      and a.account_type in ('pendapatan', 'beban')
      and j.journal_date <= '2026-12-31'
    group by a.id
    having coalesce(sum(jl.credit - jl.debit), 0) <> 0
  ) nz;

  if v_nonzero_4_to_8 <> 0 then
    raise exception 'Setelah tutup tahun, masih ada % akun pendapatan/beban yang belum nol.', v_nonzero_4_to_8;
  end if;

  v_bs := public.get_balance_sheet('2026-12-31');
  if (v_bs ->> 'diff')::numeric <> 0 then
    raise exception 'Neraca setelah tutup tahun tidak seimbang: %', v_bs ->> 'diff';
  end if;

  -- 5. Laba Rugi periode sebelum penutupan tetap sama setelah tutup tahun
  v_is_after := public.get_income_statement('2026-11-01', '2026-12-31', null, null);
  if (v_is_before ->> 'net_profit')::numeric <> (v_is_after ->> 'net_profit')::numeric then
    raise exception 'Laba rugi berubah setelah tutup tahun (% vs %)',
      v_is_before ->> 'net_profit', v_is_after ->> 'net_profit';
  end if;

  raise notice 'TES STEP 24 BERHASIL! Closing journal = %, Laba Bersih = %',
    v_close_year_res ->> 'journal_number', v_is_after ->> 'net_profit';
end $$;

rollback;

