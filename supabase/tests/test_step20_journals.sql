-- Tes SQL Step 20: Mesin Jurnal & Buku Besar (dijalankan dalam transaksi ROLLBACK agar data bersih)
-- Jalankan di Supabase SQL Editor (atau psql dengan user authenticated).

begin;

do $$
declare
  v_user_id uuid;
  v_cash_id uuid;
  v_expense_id uuid;
  v_header_id uuid;
  v_j1 uuid;
  v_j1_dup uuid;
  v_rev1 uuid;
  v_ledger jsonb;
  v_open_bal numeric;
  v_close_bal numeric;
  v_failed boolean;
begin
  select id into v_user_id from auth.users limit 1;
  if v_user_id is null then
    raise exception 'Tidak ada user di auth.users untuk pengujian.';
  end if;

  -- Simulasikan konteks JWT auth.uid()
  perform set_config('request.jwt.claim.sub', v_user_id::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);

  perform public.ensure_accounting_setup();
  perform public.save_accounting_start_date('2026-12-01');

  select id into v_cash_id from public.accounts where owner_id = v_user_id and code = '1111';
  select id into v_expense_id from public.accounts where owner_id = v_user_id and code = '6220';
  select id into v_header_id from public.accounts where owner_id = v_user_id and code = '1110';

  -- 1. Jurnal tidak seimbang ditolak
  v_failed := false;
  begin
    perform public.post_journal(
      '2026-12-10',
      'Tes tidak seimbang',
      'manual',
      '',
      jsonb_build_array(
        jsonb_build_object('account_id', v_expense_id, 'debit', 10000, 'credit', 0, 'memo', ''),
        jsonb_build_object('account_id', v_cash_id, 'debit', 0, 'credit', 5000, 'memo', '')
      )
    );
  exception when others then
    v_failed := true;
  end;
  assert v_failed, 'TES 1 GAGAL: Jurnal tidak seimbang seharusnya ditolak.';

  -- 2. Akun header ditolak
  v_failed := false;
  begin
    perform public.post_journal(
      '2026-12-10',
      'Tes akun header',
      'manual',
      '',
      jsonb_build_array(
        jsonb_build_object('account_id', v_expense_id, 'debit', 10000, 'credit', 0, 'memo', ''),
        jsonb_build_object('account_id', v_header_id, 'debit', 0, 'credit', 10000, 'memo', '')
      )
    );
  exception when others then
    v_failed := true;
  end;
  assert v_failed, 'TES 2 GAGAL: Akun header seharusnya ditolak.';

  -- 3. Periode closed ditolak (saat p_allow_late = false)
  update public.accounting_periods
  set status = 'closed'
  where owner_id = v_user_id and year = 2026 and month = 12;

  v_failed := false;
  begin
    perform public.post_journal(
      '2026-12-10',
      'Tes periode closed',
      'manual',
      '',
      jsonb_build_array(
        jsonb_build_object('account_id', v_expense_id, 'debit', 10000, 'credit', 0, 'memo', ''),
        jsonb_build_object('account_id', v_cash_id, 'debit', 0, 'credit', 10000, 'memo', '')
      ),
      false
    );
  exception when others then
    v_failed := true;
  end;
  assert v_failed, 'TES 3 GAGAL: Periode closed seharusnya ditolak.';

  update public.accounting_periods
  set status = 'open'
  where owner_id = v_user_id and year = 2026 and month = 12;

  -- 4. Posting dua kali dengan sumber sama tidak membuat jurnal kedua (idempotent)
  v_j1 := public.post_journal(
    '2026-12-10',
    'Tes idempotent',
    'cash_out',
    'TEST-SRC-001',
    jsonb_build_array(
      jsonb_build_object('account_id', v_expense_id, 'debit', 25000, 'credit', 0, 'memo', 'Listrik'),
      jsonb_build_object('account_id', v_cash_id, 'debit', 0, 'credit', 25000, 'memo', 'Kas')
    )
  );
  v_j1_dup := public.post_journal(
    '2026-12-10',
    'Tes idempotent ulang',
    'cash_out',
    'TEST-SRC-001',
    jsonb_build_array(
      jsonb_build_object('account_id', v_expense_id, 'debit', 25000, 'credit', 0, 'memo', 'Listrik'),
      jsonb_build_object('account_id', v_cash_id, 'debit', 0, 'credit', 25000, 'memo', 'Kas')
    )
  );
  assert v_j1 = v_j1_dup, 'TES 4 GAGAL: Posting ulang dengan sumber sama seharusnya mengembalikan ID yang sama.';

  -- 5. Jurnal tidak bisa diubah atau dihapus
  v_failed := false;
  begin
    update public.journals set description = 'Ubah paksa' where id = v_j1;
  exception when others then
    v_failed := true;
  end;
  assert v_failed, 'TES 5a GAGAL: UPDATE pada journals seharusnya ditolak.';

  v_failed := false;
  begin
    delete from public.journal_lines where journal_id = v_j1;
  exception when others then
    v_failed := true;
  end;
  assert v_failed, 'TES 5b GAGAL: DELETE pada journal_lines seharusnya ditolak.';

  -- 6. Reversal membuat saldo akun kembali ke semula
  v_ledger := public.get_ledger(v_expense_id, '2026-12-01', '2026-12-31');
  v_open_bal := (v_ledger ->> 'opening_balance')::numeric;

  v_rev1 := (public.reverse_journal(v_j1, 'Koreksi tes') ->> 'journal_id')::uuid;
  assert v_rev1 is not null, 'TES 6a GAGAL: Reversal gagal dibuat.';

  v_ledger := public.get_ledger(v_expense_id, '2026-12-01', '2026-12-31');
  v_close_bal := (v_ledger ->> 'closing_balance')::numeric;
  assert v_close_bal = v_open_bal, format('TES 6b GAGAL: Saldo setelah reversal (%s) seharusnya sama dengan saldo awal (%s).', v_close_bal, v_open_bal);

  -- 7. Reversal tidak bisa dilakukan dua kali
  v_failed := false;
  begin
    perform public.reverse_journal(v_j1, 'Balik kedua kali');
  exception when others then
    v_failed := true;
  end;
  assert v_failed, 'TES 7 GAGAL: Reversal dua kali seharusnya ditolak.';

  raise notice 'SEMUA 7 TES SQL STEP 20 LULUS!';
end $$;

rollback;

