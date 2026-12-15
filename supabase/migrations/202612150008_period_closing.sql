-- Step 24: Tutup Buku Bulanan dan Tahunan

-- 1. Tabel period_events (immutable audit log tutup/buka periode & tutup tahun)
create table if not exists public.period_events (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  period_id uuid not null references public.accounting_periods(id) on delete restrict,
  action text not null check (action in ('close', 'reopen', 'year_close')),
  reason text not null default '',
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now()
);

create index if not exists idx_period_events_owner_period
  on public.period_events (owner_id, period_id, created_at desc);

alter table public.period_events enable row level security;

revoke all on table public.period_events from anon;
grant select, insert on table public.period_events to authenticated;

drop policy if exists "period_events_select_authenticated" on public.period_events;
drop policy if exists "period_events_insert_authenticated" on public.period_events;

create policy "period_events_select_authenticated"
  on public.period_events
  for select
  to authenticated
  using (auth.uid() = owner_id);

create policy "period_events_insert_authenticated"
  on public.period_events
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

create or replace function public.period_events_immutable()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Riwayat tutup/buka periode tidak boleh diubah atau dihapus.';
end;
$$;

drop trigger if exists trg_period_events_immutable on public.period_events;
create trigger trg_period_events_immutable
  before update or delete on public.period_events
  for each row
  execute function public.period_events_immutable();

-- 2. Helper internal cek syarat tutup buku dari get_accounting_audit()
create or replace function public._assert_period_closing_ready()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_audit jsonb;
  v_errors text[] := array[]::text[];
begin
  v_audit := public.get_accounting_audit();

  if coalesce((v_audit -> 'inventory' ->> 'diff')::numeric, 0) <> 0 then
    v_errors := array_append(v_errors, format('Saldo persediaan selisih Rp %s', (v_audit -> 'inventory' ->> 'diff')));
  end if;

  if coalesce((v_audit -> 'ap' ->> 'diff')::numeric, 0) <> 0 then
    v_errors := array_append(v_errors, format('Saldo hutang usaha selisih Rp %s', (v_audit -> 'ap' ->> 'diff')));
  end if;

  if coalesce((v_audit -> 'sales' ->> 'diff')::numeric, 0) <> 0 then
    v_errors := array_append(v_errors, format('Mutasi penjualan selisih Rp %s', (v_audit -> 'sales' ->> 'diff')));
  end if;

  if coalesce((v_audit ->> 'unbalanced_journals')::integer, 0) <> 0 then
    v_errors := array_append(v_errors, format('%s jurnal tidak seimbang', (v_audit ->> 'unbalanced_journals')));
  end if;

  if coalesce((v_audit ->> 'unposted_transactions')::integer, 0) <> 0 then
    v_errors := array_append(v_errors, format('%s transaksi belum terjurnal (jalankan Posting Ulang)', (v_audit ->> 'unposted_transactions')));
  end if;

  if coalesce((v_audit ->> 'unresolved_posting_errors')::integer, 0) <> 0 then
    v_errors := array_append(v_errors, format('%s kegagalan posting belum selesai', (v_audit ->> 'unresolved_posting_errors')));
  end if;

  if coalesce(array_length(v_errors, 1), 0) > 0 then
    raise exception 'Periode belum dapat ditutup karena syarat berikut belum terpenuhi: %.', array_to_string(v_errors, '; ');
  end if;
end;
$$;

revoke all on function public._assert_period_closing_ready() from public, anon, authenticated;

-- 3. RPC close_period(period_id)
create or replace function public.close_period(p_period_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_period public.accounting_periods%rowtype;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_period_id is null then
    raise exception 'ID periode wajib diisi.';
  end if;

  select * into v_period
  from public.accounting_periods
  where id = p_period_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Periode pembukuan tidak ditemukan.';
  end if;

  if v_period.status = 'closed' then
    raise exception 'Periode %-% sudah ditutup sebelumnya.', v_period.year, lpad(v_period.month::text, 2, '0');
  end if;

  if exists (
    select 1 from public.accounting_periods ap
    where ap.owner_id = v_user_id
      and ap.status = 'open'
      and (ap.year, ap.month) < (v_period.year, v_period.month)
  ) then
    raise exception 'Hanya periode paling awal yang masih terbuka yang boleh ditutup terlebih dahulu.';
  end if;

  perform public._assert_period_closing_ready();

  update public.accounting_periods
  set
    status = 'closed',
    closed_at = now(),
    closed_by = v_user_id
  where id = p_period_id;

  insert into public.period_events (owner_id, period_id, action, reason, created_by)
  values (v_user_id, p_period_id, 'close', '', v_user_id);

  return jsonb_build_object(
    'period_id', p_period_id,
    'year', v_period.year,
    'month', v_period.month,
    'status', 'closed'
  );
end;
$$;

grant execute on function public.close_period(uuid) to authenticated;

-- 4. RPC reopen_period(period_id, reason)
create or replace function public.reopen_period(
  p_period_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_period public.accounting_periods%rowtype;
  v_reason text := trim(coalesce(p_reason, ''));
  v_has_active_closing boolean;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_period_id is null then
    raise exception 'ID periode wajib diisi.';
  end if;

  if v_reason = '' then
    raise exception 'Alasan membuka kembali periode wajib diisi.';
  end if;

  select * into v_period
  from public.accounting_periods
  where id = p_period_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Periode pembukuan tidak ditemukan.';
  end if;

  if v_period.status <> 'closed' then
    raise exception 'Periode %-% belum ditutup.', v_period.year, lpad(v_period.month::text, 2, '0');
  end if;

  if exists (
    select 1 from public.accounting_periods ap
    where ap.owner_id = v_user_id
      and ap.status = 'closed'
      and (ap.year, ap.month) > (v_period.year, v_period.month)
  ) then
    raise exception 'Hanya periode tertutup paling akhir yang boleh dibuka kembali.';
  end if;

  select exists (
    select 1
    from public.journals j
    join public.accounting_periods ap on ap.id = j.period_id
    where j.owner_id = v_user_id
      and j.source_type = 'closing'
      and ap.year = v_period.year
      and ap.month >= v_period.month
      and not exists (
        select 1 from public.journals r where r.reverses_journal_id = j.id
      )
  ) into v_has_active_closing;

  if v_has_active_closing then
    raise exception 'Periode ini masih memiliki jurnal penutup tahun yang aktif. Balik jurnal penutup tahun di Jurnal Umum terlebih dahulu sebelum membuka kembali periode.';
  end if;

  update public.accounting_periods
  set
    status = 'open',
    closed_at = null,
    closed_by = null
  where id = p_period_id;

  insert into public.period_events (owner_id, period_id, action, reason, created_by)
  values (v_user_id, p_period_id, 'reopen', v_reason, v_user_id);

  return jsonb_build_object(
    'period_id', p_period_id,
    'year', v_period.year,
    'month', v_period.month,
    'status', 'open'
  );
end;
$$;

grant execute on function public.reopen_period(uuid, text) to authenticated;

-- 5. RPC close_year(year)
create or replace function public.close_year(p_year integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_start_date date;
  v_first_month integer;
  v_m integer;
  v_m_status text;
  v_dec_period public.accounting_periods%rowtype;
  v_retained_acc_id uuid;
  v_lines jsonb := '[]'::jsonb;
  v_acc record;
  v_retained_delta numeric(16, 2) := 0;
  v_closing_journal_id uuid := null;
  v_closing_journal_number text := null;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_year is null or p_year < 2000 or p_year > 2100 then
    raise exception 'Tahun tutup buku tidak valid.';
  end if;

  select start_date into v_start_date
  from public.accounting_settings
  where owner_id = v_user_id;

  if v_start_date is null then
    raise exception 'Tanggal mulai pembukuan belum diisi di Pengaturan Akuntansi.';
  end if;

  if p_year < extract(year from v_start_date)::integer then
    raise exception 'Tahun % berada sebelum tanggal mulai pembukuan (%).', p_year, v_start_date;
  end if;

  v_first_month := case
    when extract(year from v_start_date)::integer = p_year then extract(month from v_start_date)::integer
    else 1
  end;

  -- Pastikan semua bulan sebelum Desember di tahun ini sudah tertutup
  for v_m in v_first_month .. 11 loop
    select status into v_m_status
    from public.accounting_periods
    where owner_id = v_user_id and year = p_year and month = v_m;

    if not found or v_m_status <> 'closed' then
      raise exception 'Bulan %-% harus ditutup terlebih dahulu sebelum tutup tahun %.',
        p_year, lpad(v_m::text, 2, '0'), p_year;
    end if;
  end loop;

  -- Pastikan periode bulan Desember tersedia & masih terbuka
  v_dec_period := public.ensure_period(make_date(p_year, 12, 1));
  if v_dec_period.status = 'closed' then
    raise exception 'Periode Desember % sudah ditutup.', p_year;
  end if;

  if exists (
    select 1
    from public.journals j
    join public.accounting_periods ap on ap.id = j.period_id
    where j.owner_id = v_user_id
      and j.source_type = 'closing'
      and ap.year = p_year
      and not exists (
        select 1 from public.journals r where r.reverses_journal_id = j.id
      )
  ) then
    raise exception 'Jurnal penutup tahun % sudah ada dan masih aktif.', p_year;
  end if;

  perform public._assert_period_closing_ready();

  v_retained_acc_id := public.get_mapped_account('retained_earnings');

  -- Kumpulkan saldo akun pendapatan, beban, dan prive s.d. akhir Desember p_year
  for v_acc in
    select
      a.id,
      a.code,
      a.name,
      a.account_type,
      a.system_key,
      coalesce(sum(jl.credit - jl.debit), 0)::numeric(16, 2) as net_credit
    from public.accounts a
    join public.journal_lines jl on jl.account_id = a.id and jl.owner_id = v_user_id
    join public.journals j on j.id = jl.journal_id and j.owner_id = v_user_id
    where a.owner_id = v_user_id
      and a.is_header = false
      and j.journal_date <= v_dec_period.end_date
      and (
        a.account_type in ('pendapatan', 'beban')
        or coalesce(a.system_key, '') = 'owner_drawing'
      )
    group by a.id, a.code, a.name, a.account_type, a.system_key
    having coalesce(sum(jl.credit - jl.debit), 0) <> 0
    order by a.code asc
  loop
    if v_acc.net_credit > 0 then
      -- Saldo kredit -> debit untuk menolkan
      v_lines := v_lines || jsonb_build_array(jsonb_build_object(
        'account_id', v_acc.id,
        'debit', v_acc.net_credit,
        'credit', 0,
        'memo', 'Penutupan ' || v_acc.name
      ));
    else
      -- Saldo debit -> kredit untuk menolkan
      v_lines := v_lines || jsonb_build_array(jsonb_build_object(
        'account_id', v_acc.id,
        'debit', 0,
        'credit', abs(v_acc.net_credit),
        'memo', 'Penutupan ' || v_acc.name
      ));
    end if;

    v_retained_delta := v_retained_delta + v_acc.net_credit;
  end loop;

  if v_retained_delta > 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_retained_acc_id,
      'debit', 0,
      'credit', v_retained_delta,
      'memo', 'Pemindahan laba bersih & prive tahun ' || p_year::text
    ));
  elsif v_retained_delta < 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_retained_acc_id,
      'debit', abs(v_retained_delta),
      'credit', 0,
      'memo', 'Pemindahan rugi bersih & prive tahun ' || p_year::text
    ));
  end if;

  if jsonb_array_length(v_lines) >= 2 then
    v_closing_journal_id := public.post_journal(
      v_dec_period.end_date,
      'Jurnal Penutup Tahun ' || p_year::text,
      'closing',
      'YEAR-' || p_year::text || '-' || gen_random_uuid()::text,
      v_lines,
      false,
      null
    );

    select number into v_closing_journal_number
    from public.journals
    where id = v_closing_journal_id;
  end if;

  update public.accounting_periods
  set
    status = 'closed',
    closed_at = now(),
    closed_by = v_user_id
  where id = v_dec_period.id;

  insert into public.period_events (owner_id, period_id, action, reason, created_by)
  values (v_user_id, v_dec_period.id, 'year_close', 'Tutup buku tahun ' || p_year::text, v_user_id);

  return jsonb_build_object(
    'year', p_year,
    'period_id', v_dec_period.id,
    'journal_id', v_closing_journal_id,
    'journal_number', v_closing_journal_number,
    'retained_delta', v_retained_delta
  );
end;
$$;

grant execute on function public.close_year(integer) to authenticated;

-- 6. RPC Dashboard Tutup Buku
create or replace function public.get_closing_dashboard()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_periods jsonb := '[]'::jsonb;
  v_audit jsonb;
  v_late_journals jsonb := '[]'::jsonb;
  v_events jsonb := '[]'::jsonb;
  v_active_closing_years jsonb := '[]'::jsonb;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', ap.id,
      'year', ap.year,
      'month', ap.month,
      'start_date', ap.start_date,
      'end_date', ap.end_date,
      'status', ap.status,
      'closed_at', ap.closed_at
    ) order by ap.year desc, ap.month desc
  ), '[]'::jsonb)
  into v_periods
  from public.accounting_periods ap
  where ap.owner_id = v_user_id;

  v_audit := public.get_accounting_audit();

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', j.id,
      'number', j.number,
      'journal_date', j.journal_date,
      'source_type', j.source_type,
      'source_id', j.source_id,
      'description', j.description,
      'original_date', substring(j.description from '\[TERLAMBAT, tgl asli (\d{4}-\d{2}-\d{2})\]'),
      'created_at', j.created_at
    ) order by j.journal_date desc, j.number desc
  ), '[]'::jsonb)
  into v_late_journals
  from public.journals j
  where j.owner_id = v_user_id
    and j.is_late = true;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', pe.id,
      'period_id', pe.period_id,
      'year', ap.year,
      'month', ap.month,
      'action', pe.action,
      'reason', pe.reason,
      'created_at', pe.created_at
    ) order by pe.created_at desc
  ), '[]'::jsonb)
  into v_events
  from public.period_events pe
  join public.accounting_periods ap on ap.id = pe.period_id
  where pe.owner_id = v_user_id;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'year', ap.year,
      'journal_id', j.id,
      'journal_number', j.number
    ) order by ap.year desc
  ), '[]'::jsonb)
  into v_active_closing_years
  from public.journals j
  join public.accounting_periods ap on ap.id = j.period_id
  where j.owner_id = v_user_id
    and j.source_type = 'closing'
    and not exists (
      select 1 from public.journals r where r.reverses_journal_id = j.id
    );

  return jsonb_build_object(
    'periods', v_periods,
    'audit', v_audit,
    'late_journals', v_late_journals,
    'events', v_events,
    'active_closing_years', v_active_closing_years
  );
end;
$$;

grant execute on function public.get_closing_dashboard() to authenticated;

-- 7. RPC Paket Tutup Buku (ambil Jurnal Umum, Neraca Saldo, Laba Rugi, dan Neraca periode)
create or replace function public.get_closing_package(p_period_id uuid)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_period public.accounting_periods%rowtype;
  v_journals jsonb := '[]'::jsonb;
begin
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  select * into v_period
  from public.accounting_periods
  where id = p_period_id and owner_id = v_user_id;

  if not found then
    raise exception 'Periode tidak ditemukan.';
  end if;

  select coalesce(jsonb_agg(
    jsonb_build_object(
      'number', j.number,
      'journal_date', j.journal_date,
      'source_type', j.source_type,
      'description', j.description,
      'is_late', j.is_late,
      'line_no', jl.line_no,
      'account_code', a.code,
      'account_name', a.name,
      'debit', jl.debit,
      'credit', jl.credit,
      'memo', jl.memo
    ) order by j.journal_date asc, j.number asc, jl.line_no asc
  ), '[]'::jsonb)
  into v_journals
  from public.journals j
  join public.journal_lines jl on jl.journal_id = j.id
  join public.accounts a on a.id = jl.account_id
  where j.owner_id = v_user_id
    and j.journal_date >= v_period.start_date
    and j.journal_date <= v_period.end_date;

  return jsonb_build_object(
    'period', jsonb_build_object(
      'id', v_period.id,
      'year', v_period.year,
      'month', v_period.month,
      'start_date', v_period.start_date,
      'end_date', v_period.end_date,
      'status', v_period.status
    ),
    'journals', v_journals,
    'trial_balance', public.get_trial_balance(v_period.start_date, v_period.end_date),
    'income_statement', public.get_income_statement(v_period.start_date, v_period.end_date, null, null),
    'balance_sheet', public.get_balance_sheet(v_period.end_date)
  );
end;
$$;

revoke all on function public.get_closing_package(uuid) from public, anon;
grant execute on function public.get_closing_package(uuid) to authenticated;

-- 8. Pastikan get_accounting_audit mengecualikan jurnal penutup (closing) saat membandingkan mutasi penjualan
create or replace function public.get_accounting_audit()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_start_date date;
  v_inv_acc_id uuid;
  v_ap_acc_id uuid;
  v_sales_acc_id uuid;

  v_inv_ledger numeric(18, 2) := 0;
  v_inv_products numeric(18, 2) := 0;

  v_ap_ledger numeric(18, 2) := 0;
  v_ap_outstanding numeric(18, 2) := 0;

  v_sales_ledger numeric(18, 2) := 0;
  v_sales_active numeric(18, 2) := 0;

  v_unbalanced_journals integer := 0;
  v_unposted_preview jsonb;
  v_unposted_count integer := 0;
  v_late_journals integer := 0;
  v_posting_errors integer := 0;
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  v_start_date := public._get_accounting_start_date(v_user_id);

  select account_id into v_inv_acc_id
  from public.account_mappings where owner_id = v_user_id and key = 'inventory';

  select account_id into v_ap_acc_id
  from public.account_mappings where owner_id = v_user_id and key = 'ap';

  select account_id into v_sales_acc_id
  from public.account_mappings where owner_id = v_user_id and key = 'sales';

  if v_inv_acc_id is not null then
    select coalesce(sum(jl.debit - jl.credit), 0)::numeric(18, 2)
    into v_inv_ledger
    from public.journal_lines jl
    where jl.owner_id = v_user_id and jl.account_id = v_inv_acc_id;
  end if;

  select coalesce(sum(p.inventory_value), 0)::numeric(18, 2)
  into v_inv_products
  from public.products p
  where p.owner_id = v_user_id;

  if v_ap_acc_id is not null then
    select coalesce(sum(jl.credit - jl.debit), 0)::numeric(18, 2)
    into v_ap_ledger
    from public.journal_lines jl
    where jl.owner_id = v_user_id and jl.account_id = v_ap_acc_id;
  end if;

  select coalesce(sum(pb.outstanding), 0)::numeric(18, 2)
  into v_ap_outstanding
  from public.purchase_balances pb
  where pb.owner_id = v_user_id;

  if v_sales_acc_id is not null and v_start_date is not null then
    select coalesce(sum(jl.credit - jl.debit), 0)::numeric(18, 2)
    into v_sales_ledger
    from public.journal_lines jl
    join public.journals j on j.id = jl.journal_id
    where jl.owner_id = v_user_id
      and jl.account_id = v_sales_acc_id
      and j.journal_date >= v_start_date
      and j.source_type <> 'closing';
  end if;

  if v_start_date is not null then
    select coalesce(sum(s.total), 0)::numeric(18, 2)
    into v_sales_active
    from public.sales s
    where s.owner_id = v_user_id
      and s.status <> 'void'
      and coalesce(s.transaction_date, (s.created_at at time zone 'Asia/Makassar')::date) >= v_start_date;
  end if;

  select count(*) into v_unbalanced_journals
  from (
    select j.id
    from public.journals j
    join public.journal_lines jl on jl.journal_id = j.id
    where j.owner_id = v_user_id
    group by j.id
    having sum(jl.debit) <> sum(jl.credit)
  ) ub;

  v_unposted_preview := public.preview_repost_transactions();
  v_unposted_count := coalesce((v_unposted_preview ->> 'total')::integer, 0);

  select count(*) into v_late_journals
  from public.journals j
  where j.owner_id = v_user_id and j.is_late = true;

  select count(*) into v_posting_errors
  from public.accounting_posting_errors ape
  where ape.owner_id = v_user_id and ape.resolved_at is null;

  return jsonb_build_object(
    'start_date', v_start_date,
    'inventory', jsonb_build_object(
      'ledger', v_inv_ledger,
      'source', v_inv_products,
      'diff', round(v_inv_ledger - v_inv_products, 2)
    ),
    'ap', jsonb_build_object(
      'ledger', v_ap_ledger,
      'source', v_ap_outstanding,
      'diff', round(v_ap_ledger - v_ap_outstanding, 2)
    ),
    'sales', jsonb_build_object(
      'ledger', v_sales_ledger,
      'source', v_sales_active,
      'diff', round(v_sales_ledger - v_sales_active, 2)
    ),
    'unbalanced_journals', v_unbalanced_journals,
    'unposted_transactions', v_unposted_count,
    'late_journals', v_late_journals,
    'unresolved_posting_errors', v_posting_errors
  );
end;
$$;

grant execute on function public.get_accounting_audit() to authenticated;

-- 9. Tambahkan akses menu /tutup-buku ke role Admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/tutup-buku')
where role_type = 'admin'
  and not ('/tutup-buku' = any(allowed_menus));

