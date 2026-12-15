-- Step 23: Laporan Keuangan (Neraca Saldo, Laba Rugi, Neraca, Arus Kas)
-- Semua fungsi menggunakan security invoker agar mengikuti RLS auth.uid() = owner_id,
-- seluruh agregasi dihitung di server, zona waktu Asia/Makassar, 2 desimal.

-- 1. Neraca Saldo (Trial Balance)
create or replace function public.get_trial_balance(
  p_from date default null,
  p_to date default null
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_today date := (now() at time zone 'Asia/Makassar')::date;
  v_from date := coalesce(p_from, date_trunc('month', v_today)::date);
  v_to date := coalesce(p_to, v_today);
  v_rows jsonb := '[]'::jsonb;
  v_totals jsonb;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if v_from > v_to then
    raise exception 'Tanggal awal tidak boleh melebihi tanggal akhir.';
  end if;

  with agg as (
    select
      a.id as account_id,
      a.code,
      a.name,
      a.account_type,
      a.report_section,
      a.normal_balance,
      coalesce(sum(case when j.journal_date < v_from then jl.debit - jl.credit else 0 end), 0)::numeric(16, 2) as open_raw,
      coalesce(sum(case when j.journal_date >= v_from and j.journal_date <= v_to then jl.debit else 0 end), 0)::numeric(16, 2) as mut_debit,
      coalesce(sum(case when j.journal_date >= v_from and j.journal_date <= v_to then jl.credit else 0 end), 0)::numeric(16, 2) as mut_credit
    from public.accounts a
    left join public.journal_lines jl
      on jl.account_id = a.id
      and jl.owner_id = v_user_id
    left join public.journals j
      on j.id = jl.journal_id
      and j.owner_id = v_user_id
    where a.owner_id = v_user_id
      and a.is_header = false
    group by a.id, a.code, a.name, a.account_type, a.report_section, a.normal_balance
  ),
  computed as (
    select
      account_id,
      code,
      name,
      account_type,
      report_section,
      normal_balance,
      (case when normal_balance = 'D' then open_raw else -open_raw end)::numeric(16, 2) as opening_balance,
      greatest(open_raw, 0)::numeric(16, 2) as opening_debit,
      greatest(-open_raw, 0)::numeric(16, 2) as opening_credit,
      mut_debit,
      mut_credit,
      (open_raw + mut_debit - mut_credit)::numeric(16, 2) as close_raw,
      (case when normal_balance = 'D' then (open_raw + mut_debit - mut_credit) else -(open_raw + mut_debit - mut_credit) end)::numeric(16, 2) as closing_balance,
      greatest(open_raw + mut_debit - mut_credit, 0)::numeric(16, 2) as closing_debit,
      greatest(-(open_raw + mut_debit - mut_credit), 0)::numeric(16, 2) as closing_credit
    from agg
  )
  select
    coalesce(jsonb_agg(
      jsonb_build_object(
        'account_id', account_id,
        'code', code,
        'name', name,
        'account_type', account_type,
        'report_section', report_section,
        'normal_balance', normal_balance,
        'opening_balance', opening_balance,
        'opening_debit', opening_debit,
        'opening_credit', opening_credit,
        'mutation_debit', mut_debit,
        'mutation_credit', mut_credit,
        'closing_balance', closing_balance,
        'closing_debit', closing_debit,
        'closing_credit', closing_credit
      ) order by code asc
    ), '[]'::jsonb),
    jsonb_build_object(
      'opening_debit', coalesce(sum(opening_debit), 0)::numeric(16, 2),
      'opening_credit', coalesce(sum(opening_credit), 0)::numeric(16, 2),
      'mutation_debit', coalesce(sum(mut_debit), 0)::numeric(16, 2),
      'mutation_credit', coalesce(sum(mut_credit), 0)::numeric(16, 2),
      'closing_debit', coalesce(sum(closing_debit), 0)::numeric(16, 2),
      'closing_credit', coalesce(sum(closing_credit), 0)::numeric(16, 2)
    )
  into v_rows, v_totals
  from computed;

  return jsonb_build_object(
    'from', v_from,
    'to', v_to,
    'rows', v_rows,
    'totals', v_totals
  );
end;
$$;

revoke all on function public.get_trial_balance(date, date) from public, anon;
grant execute on function public.get_trial_balance(date, date) to authenticated;

-- 2. Laba Rugi (Income Statement)
create or replace function public.get_income_statement(
  p_from date default null,
  p_to date default null,
  p_compare_from date default null,
  p_compare_to date default null
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_today date := (now() at time zone 'Asia/Makassar')::date;
  v_from date := coalesce(p_from, date_trunc('month', v_today)::date);
  v_to date := coalesce(p_to, v_today);
  v_has_compare boolean := (p_compare_from is not null and p_compare_to is not null);

  v_sales_rows jsonb := '[]'::jsonb;
  v_cogs_rows jsonb := '[]'::jsonb;
  v_opex_rows jsonb := '[]'::jsonb;
  v_other_inc_rows jsonb := '[]'::jsonb;
  v_other_exp_rows jsonb := '[]'::jsonb;
  v_tax_rows jsonb := '[]'::jsonb;

  v_net_sales numeric(16, 2) := 0;
  v_cmp_net_sales numeric(16, 2) := 0;
  v_total_cogs numeric(16, 2) := 0;
  v_cmp_total_cogs numeric(16, 2) := 0;
  v_total_opex numeric(16, 2) := 0;
  v_cmp_total_opex numeric(16, 2) := 0;
  v_total_other_inc numeric(16, 2) := 0;
  v_cmp_total_other_inc numeric(16, 2) := 0;
  v_total_other_exp numeric(16, 2) := 0;
  v_cmp_total_other_exp numeric(16, 2) := 0;
  v_total_tax numeric(16, 2) := 0;
  v_cmp_total_tax numeric(16, 2) := 0;

  v_gross_profit numeric(16, 2);
  v_cmp_gross_profit numeric(16, 2);
  v_op_profit numeric(16, 2);
  v_cmp_op_profit numeric(16, 2);
  v_ebt numeric(16, 2);
  v_cmp_ebt numeric(16, 2);
  v_net_profit numeric(16, 2);
  v_cmp_net_profit numeric(16, 2);
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if v_from > v_to then
    raise exception 'Tanggal awal tidak boleh melebihi tanggal akhir.';
  end if;

  if v_has_compare and p_compare_from > p_compare_to then
    raise exception 'Tanggal awal perbandingan tidak boleh melebihi tanggal akhir perbandingan.';
  end if;

  with base as (
    select
      a.id as account_id,
      a.code,
      a.name,
      a.report_section,
      a.normal_balance,
      case
        when a.report_section in ('pendapatan', 'pendapatan_lain') then
          coalesce(sum(case when j.journal_date >= v_from and j.journal_date <= v_to then jl.credit - jl.debit else 0 end), 0)::numeric(16, 2)
        else
          coalesce(sum(case when j.journal_date >= v_from and j.journal_date <= v_to then jl.debit - jl.credit else 0 end), 0)::numeric(16, 2)
      end as amount,
      case
        when not v_has_compare then 0::numeric(16, 2)
        when a.report_section in ('pendapatan', 'pendapatan_lain') then
          coalesce(sum(case when j.journal_date >= p_compare_from and j.journal_date <= p_compare_to then jl.credit - jl.debit else 0 end), 0)::numeric(16, 2)
        else
          coalesce(sum(case when j.journal_date >= p_compare_from and j.journal_date <= p_compare_to then jl.debit - jl.credit else 0 end), 0)::numeric(16, 2)
      end as compare_amount
    from public.accounts a
    left join public.journal_lines jl
      on jl.account_id = a.id
      and jl.owner_id = v_user_id
    left join public.journals j
      on j.id = jl.journal_id
      and j.owner_id = v_user_id
      and j.source_type <> 'closing'
    where a.owner_id = v_user_id
      and a.is_header = false
      and a.account_type in ('pendapatan', 'beban')
    group by a.id, a.code, a.name, a.report_section, a.normal_balance
  )
  select
    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount, 'compare_amount', compare_amount) order by code) filter (where report_section = 'pendapatan'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'pendapatan'), 0)::numeric(16, 2),
    coalesce(sum(compare_amount) filter (where report_section = 'pendapatan'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount, 'compare_amount', compare_amount) order by code) filter (where report_section = 'hpp'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'hpp'), 0)::numeric(16, 2),
    coalesce(sum(compare_amount) filter (where report_section = 'hpp'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount, 'compare_amount', compare_amount) order by code) filter (where report_section = 'beban_operasional'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'beban_operasional'), 0)::numeric(16, 2),
    coalesce(sum(compare_amount) filter (where report_section = 'beban_operasional'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount, 'compare_amount', compare_amount) order by code) filter (where report_section = 'pendapatan_lain'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'pendapatan_lain'), 0)::numeric(16, 2),
    coalesce(sum(compare_amount) filter (where report_section = 'pendapatan_lain'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount, 'compare_amount', compare_amount) order by code) filter (where report_section = 'beban_lain' and code <> '8300'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'beban_lain' and code <> '8300'), 0)::numeric(16, 2),
    coalesce(sum(compare_amount) filter (where report_section = 'beban_lain' and code <> '8300'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount, 'compare_amount', compare_amount) order by code) filter (where code = '8300'), '[]'::jsonb),
    coalesce(sum(amount) filter (where code = '8300'), 0)::numeric(16, 2),
    coalesce(sum(compare_amount) filter (where code = '8300'), 0)::numeric(16, 2)
  into
    v_sales_rows, v_net_sales, v_cmp_net_sales,
    v_cogs_rows, v_total_cogs, v_cmp_total_cogs,
    v_opex_rows, v_total_opex, v_cmp_total_opex,
    v_other_inc_rows, v_total_other_inc, v_cmp_total_other_inc,
    v_other_exp_rows, v_total_other_exp, v_cmp_total_other_exp,
    v_tax_rows, v_total_tax, v_cmp_total_tax
  from base;

  v_gross_profit := v_net_sales - v_total_cogs;
  v_cmp_gross_profit := v_cmp_net_sales - v_cmp_total_cogs;

  v_op_profit := v_gross_profit - v_total_opex;
  v_cmp_op_profit := v_cmp_gross_profit - v_cmp_total_opex;

  v_ebt := v_op_profit + v_total_other_inc - v_total_other_exp;
  v_cmp_ebt := v_cmp_op_profit + v_cmp_total_other_inc - v_cmp_total_other_exp;

  v_net_profit := v_ebt - v_total_tax;
  v_cmp_net_profit := v_cmp_ebt - v_cmp_total_tax;

  return jsonb_build_object(
    'from', v_from,
    'to', v_to,
    'has_compare', v_has_compare,
    'compare_from', p_compare_from,
    'compare_to', p_compare_to,
    'sales_accounts', v_sales_rows,
    'net_sales', v_net_sales,
    'compare_net_sales', v_cmp_net_sales,
    'cogs_accounts', v_cogs_rows,
    'total_cogs', v_total_cogs,
    'compare_total_cogs', v_cmp_total_cogs,
    'gross_profit', v_gross_profit,
    'compare_gross_profit', v_cmp_gross_profit,
    'operating_expense_accounts', v_opex_rows,
    'total_operating_expenses', v_total_opex,
    'compare_total_operating_expenses', v_cmp_total_opex,
    'operating_profit', v_op_profit,
    'compare_operating_profit', v_cmp_op_profit,
    'other_income_accounts', v_other_inc_rows,
    'total_other_income', v_total_other_inc,
    'compare_total_other_income', v_cmp_total_other_inc,
    'other_expense_accounts', v_other_exp_rows,
    'total_other_expense', v_total_other_exp,
    'compare_total_other_expense', v_cmp_total_other_exp,
    'profit_before_tax', v_ebt,
    'compare_profit_before_tax', v_cmp_ebt,
    'tax_accounts', v_tax_rows,
    'total_tax', v_total_tax,
    'compare_total_tax', v_cmp_total_tax,
    'net_profit', v_net_profit,
    'compare_net_profit', v_cmp_net_profit
  );
end;
$$;

revoke all on function public.get_income_statement(date, date, date, date) from public, anon;
grant execute on function public.get_income_statement(date, date, date, date) to authenticated;

-- 3. Neraca / Laporan Posisi Keuangan (Balance Sheet)
create or replace function public.get_balance_sheet(
  p_as_of date default null
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_today date := (now() at time zone 'Asia/Makassar')::date;
  v_as_of date := coalesce(p_as_of, v_today);

  v_curr_assets jsonb := '[]'::jsonb;
  v_fixed_assets jsonb := '[]'::jsonb;
  v_st_liab jsonb := '[]'::jsonb;
  v_lt_liab jsonb := '[]'::jsonb;
  v_equity_rows jsonb := '[]'::jsonb;

  v_total_curr_assets numeric(16, 2) := 0;
  v_total_fixed_assets numeric(16, 2) := 0;
  v_total_assets numeric(16, 2) := 0;
  v_total_st_liab numeric(16, 2) := 0;
  v_total_lt_liab numeric(16, 2) := 0;
  v_total_liab numeric(16, 2) := 0;
  v_total_equity_accounts numeric(16, 2) := 0;
  v_current_earnings numeric(16, 2) := 0;
  v_total_equity numeric(16, 2) := 0;
  v_total_liab_equity numeric(16, 2) := 0;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  with bal as (
    select
      a.id as account_id,
      a.code,
      a.name,
      a.account_type,
      a.report_section,
      a.system_key,
      case
        when a.account_type = 'aset' then
          coalesce(sum(jl.debit - jl.credit), 0)::numeric(16, 2)
        else
          coalesce(sum(jl.credit - jl.debit), 0)::numeric(16, 2)
      end as amount
    from public.accounts a
    left join public.journal_lines jl
      on jl.account_id = a.id
      and jl.owner_id = v_user_id
    left join public.journals j
      on j.id = jl.journal_id
      and j.owner_id = v_user_id
      and j.journal_date <= v_as_of
    where a.owner_id = v_user_id
      and a.is_header = false
      and a.account_type in ('aset', 'kewajiban', 'ekuitas')
    group by a.id, a.code, a.name, a.account_type, a.report_section, a.system_key
  )
  select
    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount) order by code) filter (where report_section = 'aset_lancar'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'aset_lancar'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount) order by code) filter (where report_section = 'aset_tetap'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'aset_tetap'), 0)::numeric(16, 2),

    coalesce(sum(amount) filter (where account_type = 'aset'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount) order by code) filter (where report_section = 'kewajiban_pendek'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'kewajiban_pendek'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount) order by code) filter (where report_section = 'kewajiban_panjang'), '[]'::jsonb),
    coalesce(sum(amount) filter (where report_section = 'kewajiban_panjang'), 0)::numeric(16, 2),

    coalesce(sum(amount) filter (where account_type = 'kewajiban'), 0)::numeric(16, 2),

    coalesce(jsonb_agg(jsonb_build_object('account_id', account_id, 'code', code, 'name', name, 'amount', amount) order by code) filter (where account_type = 'ekuitas' and coalesce(system_key, '') <> 'current_earnings'), '[]'::jsonb),
    coalesce(sum(amount) filter (where account_type = 'ekuitas' and coalesce(system_key, '') <> 'current_earnings'), 0)::numeric(16, 2)
  into
    v_curr_assets, v_total_curr_assets,
    v_fixed_assets, v_total_fixed_assets,
    v_total_assets,
    v_st_liab, v_total_st_liab,
    v_lt_liab, v_total_lt_liab,
    v_total_liab,
    v_equity_rows, v_total_equity_accounts
  from bal;

  -- Laba (Rugi) Berjalan: akumulasi pendapatan - beban s.d. p_as_of yang belum ditutup
  select coalesce(sum(jl.credit - jl.debit), 0)::numeric(16, 2)
  into v_current_earnings
  from public.journal_lines jl
  join public.journals j on j.id = jl.journal_id
  join public.accounts a on a.id = jl.account_id
  where jl.owner_id = v_user_id
    and j.owner_id = v_user_id
    and j.journal_date <= v_as_of
    and a.owner_id = v_user_id
    and a.account_type in ('pendapatan', 'beban');

  v_total_equity := v_total_equity_accounts + v_current_earnings;
  v_total_liab_equity := v_total_liab + v_total_equity;

  return jsonb_build_object(
    'as_of', v_as_of,
    'current_assets', v_curr_assets,
    'total_current_assets', v_total_curr_assets,
    'fixed_assets', v_fixed_assets,
    'total_fixed_assets', v_total_fixed_assets,
    'total_assets', v_total_assets,
    'short_term_liabilities', v_st_liab,
    'total_short_term_liabilities', v_total_st_liab,
    'long_term_liabilities', v_lt_liab,
    'total_long_term_liabilities', v_total_lt_liab,
    'total_liabilities', v_total_liab,
    'equity_accounts', v_equity_rows,
    'current_earnings', v_current_earnings,
    'total_equity', v_total_equity,
    'total_liabilities_and_equity', v_total_liab_equity,
    'diff', round(v_total_assets - v_total_liab_equity, 2)
  );
end;
$$;

revoke all on function public.get_balance_sheet(date) from public, anon;
grant execute on function public.get_balance_sheet(date) to authenticated;

-- 4. Arus Kas Sederhana (Cash Flow Statement)
create or replace function public.get_cash_flow_statement(
  p_from date default null,
  p_to date default null
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_today date := (now() at time zone 'Asia/Makassar')::date;
  v_from date := coalesce(p_from, date_trunc('month', v_today)::date);
  v_to date := coalesce(p_to, v_today);

  v_opening_cash numeric(16, 2) := 0;
  v_total_inflow numeric(16, 2) := 0;
  v_total_outflow numeric(16, 2) := 0;
  v_net_change numeric(16, 2) := 0;
  v_closing_cash numeric(16, 2) := 0;
  v_cash_accounts_total numeric(16, 2) := 0;
  v_groups jsonb := '[]'::jsonb;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if v_from > v_to then
    raise exception 'Tanggal awal tidak boleh melebihi tanggal akhir.';
  end if;

  -- Saldo awal gabungan semua akun kas & bank sebelum p_from
  select coalesce(sum(jl.debit - jl.credit), 0)::numeric(16, 2)
  into v_opening_cash
  from public.journal_lines jl
  join public.journals j on j.id = jl.journal_id
  where jl.owner_id = v_user_id
    and j.owner_id = v_user_id
    and j.journal_date < v_from
    and jl.account_id in (
      select ca.account_id from public.cash_accounts ca where ca.owner_id = v_user_id
    );

  -- Saldo akhir aktual gabungan semua akun kas & bank s.d. p_to
  select coalesce(sum(jl.debit - jl.credit), 0)::numeric(16, 2)
  into v_cash_accounts_total
  from public.journal_lines jl
  join public.journals j on j.id = jl.journal_id
  where jl.owner_id = v_user_id
    and j.owner_id = v_user_id
    and j.journal_date <= v_to
    and jl.account_id in (
      select ca.account_id from public.cash_accounts ca where ca.owner_id = v_user_id
    );

  -- Kelompokkan penerimaan & pengeluaran per sumber jurnal (transfer antar kas tidak dihitung;
  -- jika transfer punya biaya admin, hanya selisih net keluarnya yang dihitung sebagai pengeluaran)
  with cash_lines as (
    select
      case
        when j.source_type = 'cash_transfer' then 'cash_transfer_fee'
        else j.source_type
      end as group_key,
      jl.debit,
      jl.credit,
      j.id as journal_id
    from public.journal_lines jl
    join public.journals j on j.id = jl.journal_id
    where jl.owner_id = v_user_id
      and j.owner_id = v_user_id
      and j.journal_date >= v_from
      and j.journal_date <= v_to
      and jl.account_id in (
        select ca.account_id from public.cash_accounts ca where ca.owner_id = v_user_id
      )
  ),
  transfer_fees as (
    select
      journal_id,
      sum(debit - credit)::numeric(16, 2) as net_fee
    from cash_lines
    where group_key = 'cash_transfer_fee'
    group by journal_id
    having sum(debit - credit) <> 0
  ),
  grouped as (
    select
      group_key,
      sum(debit)::numeric(16, 2) as inflow,
      sum(credit)::numeric(16, 2) as outflow,
      sum(debit - credit)::numeric(16, 2) as net
    from cash_lines
    where group_key <> 'cash_transfer_fee'
    group by group_key

    union all

    select
      'cash_out'::text as group_key,
      coalesce(sum(greatest(net_fee, 0)), 0)::numeric(16, 2) as inflow,
      coalesce(sum(greatest(-net_fee, 0)), 0)::numeric(16, 2) as outflow,
      coalesce(sum(net_fee), 0)::numeric(16, 2) as net
    from transfer_fees
    having count(*) > 0
  ),
  merged as (
    select
      group_key,
      sum(inflow)::numeric(16, 2) as inflow,
      sum(outflow)::numeric(16, 2) as outflow,
      sum(net)::numeric(16, 2) as net
    from grouped
    group by group_key
  )
  select
    coalesce(jsonb_agg(
      jsonb_build_object(
        'source_type', group_key,
        'inflow', inflow,
        'outflow', outflow,
        'net', net
      )
      order by
        case group_key
          when 'opening_balance' then 1
          when 'sale' then 2
          when 'cash_in' then 3
          when 'supplier_payment' then 4
          when 'cash_out' then 5
          else 6
        end
    ), '[]'::jsonb),
    coalesce(sum(inflow), 0)::numeric(16, 2),
    coalesce(sum(outflow), 0)::numeric(16, 2),
    coalesce(sum(net), 0)::numeric(16, 2)
  into v_groups, v_total_inflow, v_total_outflow, v_net_change
  from merged;

  v_closing_cash := v_opening_cash + v_net_change;

  return jsonb_build_object(
    'from', v_from,
    'to', v_to,
    'opening_balance', v_opening_cash,
    'groups', v_groups,
    'total_inflow', v_total_inflow,
    'total_outflow', v_total_outflow,
    'net_change', v_net_change,
    'closing_balance', v_closing_cash,
    'cash_accounts_total', v_cash_accounts_total,
    'diff', round(v_closing_cash - v_cash_accounts_total, 2)
  );
end;
$$;

revoke all on function public.get_cash_flow_statement(date, date) from public, anon;
grant execute on function public.get_cash_flow_statement(date, date) to authenticated;

-- 5. Tambahkan akses menu /laporan-keuangan ke role Admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/laporan-keuangan')
where role_type = 'admin'
  and not ('/laporan-keuangan' = any(allowed_menus));

