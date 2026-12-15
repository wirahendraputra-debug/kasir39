-- Step 20: Mesin jurnal dan buku besar (journals, journal_lines, journal_counters, post_journal, reverse_journal, create_manual_journal, get_ledger)

create table if not exists public.journals (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  number text not null,
  journal_date date not null,
  period_id uuid not null references public.accounting_periods(id) on delete restrict,
  description text not null default '',
  source_type text not null check (
    source_type in (
      'manual',
      'sale',
      'purchase',
      'supplier_payment',
      'stock_adjustment',
      'cash_in',
      'cash_out',
      'cash_transfer',
      'opening_balance',
      'closing',
      'reversal'
    )
  ),
  source_id text not null default '',
  reverses_journal_id uuid references public.journals(id) on delete restrict,
  is_late boolean not null default false,
  created_by uuid not null default auth.uid(),
  created_at timestamptz not null default now(),
  constraint journals_owner_number_unique unique (owner_id, number)
);

create unique index if not exists journals_reverses_unique_uidx
  on public.journals (reverses_journal_id)
  where reverses_journal_id is not null;

create unique index if not exists journals_source_unique_uidx
  on public.journals (owner_id, source_type, source_id)
  where source_type <> 'reversal' and source_id <> '';

create index if not exists journals_owner_date_idx
  on public.journals (owner_id, journal_date desc, created_at desc);

alter table public.journals enable row level security;

revoke all on table public.journals from anon, public, authenticated;
grant select on table public.journals to authenticated;

drop policy if exists "journals_select_authenticated" on public.journals;
create policy "journals_select_authenticated"
  on public.journals
  for select
  to authenticated
  using (auth.uid() = owner_id);

create table if not exists public.journal_lines (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  journal_id uuid not null references public.journals(id) on delete restrict,
  line_no integer not null check (line_no > 0),
  account_id uuid not null references public.accounts(id) on delete restrict,
  debit numeric(16, 2) not null default 0 check (debit >= 0),
  credit numeric(16, 2) not null default 0 check (credit >= 0),
  memo text not null default '',
  constraint journal_lines_one_side_chk check ((debit = 0 or credit = 0) and (debit + credit > 0)),
  constraint journal_lines_journal_line_no_unique unique (journal_id, line_no)
);

create index if not exists journal_lines_account_idx
  on public.journal_lines (owner_id, account_id, journal_id);

alter table public.journal_lines enable row level security;

revoke all on table public.journal_lines from anon, public, authenticated;
grant select on table public.journal_lines to authenticated;

drop policy if exists "journal_lines_select_authenticated" on public.journal_lines;
create policy "journal_lines_select_authenticated"
  on public.journal_lines
  for select
  to authenticated
  using (auth.uid() = owner_id);

create table if not exists public.journal_counters (
  period_id uuid primary key references public.accounting_periods(id) on delete restrict,
  last_no integer not null default 0
);

alter table public.journal_counters enable row level security;
revoke all on table public.journal_counters from anon, public, authenticated;

-- Constraint trigger deferred: pastikan tiap jurnal minimal 2 baris & total debit = total kredit
create or replace function public.journals_check_balanced_deferred()
returns trigger
language plpgsql
as $$
declare
  v_count integer;
  v_debit numeric(16, 2);
  v_credit numeric(16, 2);
begin
  select
    count(*)::integer,
    coalesce(sum(debit), 0)::numeric(16, 2),
    coalesce(sum(credit), 0)::numeric(16, 2)
  into v_count, v_debit, v_credit
  from public.journal_lines
  where journal_id = new.id;

  if v_count < 2 then
    raise exception 'Jurnal harus memiliki minimal 2 baris.';
  end if;

  if v_debit <> v_credit or v_debit <= 0 then
    raise exception 'Jurnal tidak seimbang: total debit (%) tidak sama dengan total kredit (%).', v_debit, v_credit;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_journals_balanced_deferred on public.journals;
create constraint trigger trg_journals_balanced_deferred
  after insert on public.journals
  deferrable initially deferred
  for each row
  execute function public.journals_check_balanced_deferred();

-- Trigger menolak UPDATE & DELETE pada journals dan journal_lines
create or replace function public.prevent_journal_mutation()
returns trigger
language plpgsql
as $$
begin
  raise exception 'Jurnal tidak boleh diubah atau dihapus. Gunakan fitur Balik Jurnal.';
end;
$$;

drop trigger if exists trg_journals_no_mutation on public.journals;
create trigger trg_journals_no_mutation
  before update or delete on public.journals
  for each row
  execute function public.prevent_journal_mutation();

drop trigger if exists trg_journal_lines_no_mutation on public.journal_lines;
create trigger trg_journal_lines_no_mutation
  before update or delete on public.journal_lines
  for each row
  execute function public.prevent_journal_mutation();

-- Ubah accounting_locked() menjadi true bila sudah ada jurnal
create or replace function public.accounting_locked()
returns boolean
language plpgsql
security invoker
set search_path = public
as $$
begin
  return exists (
    select 1 from public.journals where owner_id = auth.uid()
  );
end;
$$;

-- Fungsi internal post_journal (dicabut dari anon, public, dan authenticated)
create or replace function public.post_journal(
  p_date date,
  p_description text,
  p_source_type text,
  p_source_id text,
  p_lines jsonb,
  p_allow_late boolean default false,
  p_reverses_journal_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing_id uuid;
  v_clean_source_id text;
  v_period public.accounting_periods%rowtype;
  v_open_period public.accounting_periods%rowtype;
  v_journal_date date;
  v_is_late boolean := false;
  v_desc text;
  v_seq integer;
  v_number text;
  v_journal_id uuid;
  v_line jsonb;
  v_line_no integer := 0;
  v_account_id uuid;
  v_acc public.accounts%rowtype;
  v_debit numeric(16, 2);
  v_credit numeric(16, 2);
  v_total_debit numeric(16, 2) := 0;
  v_total_credit numeric(16, 2) := 0;
  v_probe_date date;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_date is null then
    raise exception 'Tanggal jurnal wajib diisi.';
  end if;

  v_desc := trim(coalesce(p_description, ''));
  if v_desc = '' then
    raise exception 'Deskripsi jurnal wajib diisi.';
  end if;

  if p_source_type is null or p_source_type not in (
    'manual','sale','purchase','supplier_payment','stock_adjustment',
    'cash_in','cash_out','cash_transfer','opening_balance','closing','reversal'
  ) then
    raise exception 'Sumber jurnal tidak valid.';
  end if;

  v_clean_source_id := coalesce(trim(p_source_id), '');

  -- Idempotent untuk sumber non-manual dan non-reversal
  if p_source_type <> 'manual' and p_source_type <> 'reversal' and v_clean_source_id <> '' then
    select id into v_existing_id
    from public.journals
    where owner_id = v_user_id
      and source_type = p_source_type
      and source_id = v_clean_source_id;

    if v_existing_id is not null then
      return v_existing_id;
    end if;
  end if;

  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) < 2 then
    raise exception 'Jurnal harus memiliki minimal 2 baris.';
  end if;

  -- Cek periode lewat ensure_period(p_date)
  v_period := public.ensure_period(p_date);
  v_journal_date := p_date;

  if v_period.status = 'closed' then
    if not coalesce(p_allow_late, false) then
      raise exception 'Periode pembukuan % sudah ditutup.', to_char(v_period.start_date, 'YYYY-MM');
    end if;

    -- Cari periode terbuka pertama setelahnya
    select * into v_open_period
    from public.accounting_periods
    where owner_id = v_user_id
      and status = 'open'
      and start_date > v_period.start_date
    order by start_date asc
    limit 1;

    if not found then
      v_probe_date := (v_period.end_date + interval '1 day')::date;
      loop
        v_open_period := public.ensure_period(v_probe_date);
        exit when v_open_period.status = 'open';
        v_probe_date := (v_open_period.end_date + interval '1 day')::date;
      end loop;
    end if;

    v_period := v_open_period;
    v_journal_date := v_period.start_date;
    v_is_late := true;
    v_desc := format('[TERLAMBAT, tgl asli %s] %s', to_char(p_date, 'YYYY-MM-DD'), v_desc);
  end if;

  -- Validasi baris sebelum insert
  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_account_id := (v_line ->> 'account_id')::uuid;
    v_debit := coalesce((v_line ->> 'debit')::numeric(16, 2), 0);
    v_credit := coalesce((v_line ->> 'credit')::numeric(16, 2), 0);

    if v_account_id is null then
      raise exception 'Akun pada baris jurnal wajib dipilih.';
    end if;

    select * into v_acc
    from public.accounts
    where id = v_account_id;

    if not found or v_acc.owner_id <> v_user_id then
      raise exception 'Akun pada baris jurnal tidak ditemukan.';
    end if;

    if not v_acc.is_active then
      raise exception 'Akun "% - %" tidak aktif dan tidak dapat diposting.', v_acc.code, v_acc.name;
    end if;

    if v_acc.is_header then
      raise exception 'Akun header "% - %" tidak boleh diposting jurnal.', v_acc.code, v_acc.name;
    end if;

    if v_acc.system_key = 'current_earnings' then
      raise exception 'Akun "% - %" dihitung otomatis dan tidak boleh diposting.', v_acc.code, v_acc.name;
    end if;

    if v_debit < 0 or v_credit < 0 then
      raise exception 'Nilai debit dan kredit tidak boleh negatif.';
    end if;

    if not ((v_debit = 0 or v_credit = 0) and (v_debit + v_credit > 0)) then
      raise exception 'Setiap baris harus mengisi salah satu antara debit atau kredit (> 0).';
    end if;

    v_total_debit := v_total_debit + v_debit;
    v_total_credit := v_total_credit + v_credit;
  end loop;

  if v_total_debit <> v_total_credit then
    raise exception 'Total debit (%) harus sama persis dengan total kredit (%).', v_total_debit, v_total_credit;
  end if;

  -- Generate nomor jurnal aman dari duplikat per periode
  insert into public.journal_counters (period_id, last_no)
  values (v_period.id, 1)
  on conflict (period_id) do update
    set last_no = public.journal_counters.last_no + 1
  returning last_no into v_seq;

  v_number := 'JU-' || to_char(v_period.start_date, 'YYYYMM') || '-' || lpad(v_seq::text, 4, '0');

  insert into public.journals (
    owner_id,
    number,
    journal_date,
    period_id,
    description,
    source_type,
    source_id,
    reverses_journal_id,
    is_late,
    created_by
  )
  values (
    v_user_id,
    v_number,
    v_journal_date,
    v_period.id,
    v_desc,
    p_source_type,
    v_clean_source_id,
    p_reverses_journal_id,
    v_is_late,
    v_user_id
  )
  returning id into v_journal_id;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_line_no := v_line_no + 1;
    insert into public.journal_lines (
      owner_id,
      journal_id,
      line_no,
      account_id,
      debit,
      credit,
      memo
    )
    values (
      v_user_id,
      v_journal_id,
      v_line_no,
      (v_line ->> 'account_id')::uuid,
      coalesce((v_line ->> 'debit')::numeric(16, 2), 0),
      coalesce((v_line ->> 'credit')::numeric(16, 2), 0),
      coalesce(trim(v_line ->> 'memo'), '')
    );
  end loop;

  return v_journal_id;
end;
$$;

revoke all on function public.post_journal(date, text, text, text, jsonb, boolean, uuid) from public, anon, authenticated;

-- RPC untuk membuat jurnal manual (UI hanya memanggil ini dan reverse_journal)
create or replace function public.create_manual_journal(
  p_date date,
  p_description text,
  p_lines jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_journal_id uuid;
  v_number text;
  v_journal_date date;
begin
  v_journal_id := public.post_journal(
    p_date,
    p_description,
    'manual',
    '',
    p_lines,
    false,
    null
  );

  select number, journal_date into v_number, v_journal_date
  from public.journals
  where id = v_journal_id;

  return jsonb_build_object(
    'journal_id', v_journal_id,
    'number', v_number,
    'journal_date', v_journal_date
  );
end;
$$;

revoke all on function public.create_manual_journal(date, text, jsonb) from public, anon;
grant execute on function public.create_manual_journal(date, text, jsonb) to authenticated;

-- RPC untuk membalik jurnal (alasan wajib, tidak bisa membalik 2x atau membalik reversal)
create or replace function public.reverse_journal(
  p_journal_id uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_reason text;
  v_orig public.journals%rowtype;
  v_rev_lines jsonb;
  v_rev_id uuid;
  v_rev_number text;
  v_rev_date date;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_journal_id is null then
    raise exception 'ID jurnal tidak valid.';
  end if;

  v_reason := trim(coalesce(p_reason, ''));
  if v_reason = '' then
    raise exception 'Alasan pembalikan jurnal wajib diisi.';
  end if;

  perform pg_advisory_xact_lock(hashtext('reverse_journal_' || p_journal_id::text));

  select * into v_orig
  from public.journals
  where id = p_journal_id and owner_id = v_user_id;

  if not found then
    raise exception 'Jurnal tidak ditemukan.';
  end if;

  if v_orig.source_type = 'reversal' then
    raise exception 'Jurnal pembalik (reversal) tidak boleh dibalik lagi.';
  end if;

  if exists (
    select 1 from public.journals where reverses_journal_id = p_journal_id
  ) then
    raise exception 'Jurnal % sudah pernah dibalik sebelumnya.', v_orig.number;
  end if;

  select jsonb_agg(
    jsonb_build_object(
      'account_id', jl.account_id,
      'debit', jl.credit,
      'credit', jl.debit,
      'memo', coalesce(nullif(jl.memo, ''), 'Balik ' || v_orig.number)
    )
    order by jl.line_no
  )
  into v_rev_lines
  from public.journal_lines jl
  where jl.journal_id = p_journal_id;

  v_rev_id := public.post_journal(
    v_orig.journal_date,
    format('Pembalikan %s: %s', v_orig.number, v_reason),
    'reversal',
    p_journal_id::text,
    v_rev_lines,
    true,
    p_journal_id
  );

  select number, journal_date into v_rev_number, v_rev_date
  from public.journals
  where id = v_rev_id;

  return jsonb_build_object(
    'journal_id', v_rev_id,
    'number', v_rev_number,
    'journal_date', v_rev_date
  );
end;
$$;

revoke all on function public.reverse_journal(uuid, text) from public, anon;
grant execute on function public.reverse_journal(uuid, text) to authenticated;

-- Fungsi Buku Besar (get_ledger): hitung saldo awal & saldo berjalan di server
create or replace function public.get_ledger(
  p_account_id uuid,
  p_from date,
  p_to date
)
returns jsonb
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid;
  v_acc public.accounts%rowtype;
  v_sign numeric;
  v_opening numeric(16, 2) := 0;
  v_closing numeric(16, 2) := 0;
  v_rows jsonb := '[]'::jsonb;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_account_id is null then
    raise exception 'Akun wajib dipilih.';
  end if;

  if p_from is null or p_to is null then
    raise exception 'Rentang tanggal buku besar wajib diisi.';
  end if;

  if p_from > p_to then
    raise exception 'Tanggal awal tidak boleh melebihi tanggal akhir.';
  end if;

  select * into v_acc
  from public.accounts
  where id = p_account_id and owner_id = v_user_id;

  if not found then
    raise exception 'Akun tidak ditemukan.';
  end if;

  v_sign := case when v_acc.normal_balance = 'D' then 1 else -1 end;

  select coalesce(sum((jl.debit - jl.credit) * v_sign), 0)::numeric(16, 2)
  into v_opening
  from public.journal_lines jl
  join public.journals j on j.id = jl.journal_id
  where jl.owner_id = v_user_id
    and jl.account_id = p_account_id
    and j.journal_date < p_from;

  with ordered_lines as (
    select
      jl.id as line_id,
      j.id as journal_id,
      j.number as journal_number,
      j.journal_date,
      j.description,
      j.source_type,
      jl.line_no,
      jl.memo,
      jl.debit,
      jl.credit,
      (v_opening + sum((jl.debit - jl.credit) * v_sign) over (
        order by j.journal_date asc, j.number asc, jl.line_no asc
      ))::numeric(16, 2) as running_balance
    from public.journal_lines jl
    join public.journals j on j.id = jl.journal_id
    where jl.owner_id = v_user_id
      and jl.account_id = p_account_id
      and j.journal_date >= p_from
      and j.journal_date <= p_to
  )
  select
    coalesce(
      jsonb_agg(
        jsonb_build_object(
          'line_id', line_id,
          'journal_id', journal_id,
          'journal_number', journal_number,
          'journal_date', journal_date,
          'description', description,
          'source_type', source_type,
          'line_no', line_no,
          'memo', memo,
          'debit', debit,
          'credit', credit,
          'running_balance', running_balance
        )
        order by journal_date asc, journal_number asc, line_no asc
      ),
      '[]'::jsonb
    )
  into v_rows
  from ordered_lines;

  select coalesce(
    (
      select (v_opening + sum((jl.debit - jl.credit) * v_sign))::numeric(16, 2)
      from public.journal_lines jl
      join public.journals j on j.id = jl.journal_id
      where jl.owner_id = v_user_id
        and jl.account_id = p_account_id
        and j.journal_date >= p_from
        and j.journal_date <= p_to
    ),
    v_opening
  ) into v_closing;

  return jsonb_build_object(
    'account', jsonb_build_object(
      'id', v_acc.id,
      'code', v_acc.code,
      'name', v_acc.name,
      'account_type', v_acc.account_type,
      'normal_balance', v_acc.normal_balance
    ),
    'opening_balance', v_opening,
    'closing_balance', v_closing,
    'rows', v_rows
  );
end;
$$;

revoke all on function public.get_ledger(uuid, date, date) from public, anon;
grant execute on function public.get_ledger(uuid, date, date) to authenticated;

-- Tambahkan akses menu /jurnal-umum, /jurnal-manual, /buku-besar untuk role admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/jurnal-umum')
where role_type = 'admin' and not ('/jurnal-umum' = any(allowed_menus));

update public.app_roles
set allowed_menus = array_append(allowed_menus, '/jurnal-manual')
where role_type = 'admin' and not ('/jurnal-manual' = any(allowed_menus));

update public.app_roles
set allowed_menus = array_append(allowed_menus, '/buku-besar')
where role_type = 'admin' and not ('/buku-besar' = any(allowed_menus));

